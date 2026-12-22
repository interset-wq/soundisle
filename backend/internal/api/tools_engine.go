package api

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Tool job statuses. They match the download task wording so the UI and the
// event stream can share conventions.
const (
	ToolStatusQueued   = "queued"
	ToolStatusRunning  = "running"
	ToolStatusDone     = "done"
	ToolStatusFailed   = "failed"
	ToolStatusCanceled = "canceled"
)

const (
	toolJobHistoryLimit = 300
	toolQueueBuffer     = 4096
	toolJobTimeout      = 30 * time.Minute
	toolProgressPublish = 750 * time.Millisecond
)

// ToolOptions carries the per-kind operation settings. It is stored with each
// job so a retry runs with exactly the same parameters.
type ToolOptions struct {
	Format      string `json:"format,omitempty"`
	BitrateKbps int    `json:"bitrateKbps,omitempty"`
	SampleRate  int    `json:"sampleRate,omitempty"`
	Channels    string `json:"channels,omitempty"` // keep | mono | stereo
	StartMs     int    `json:"startMs,omitempty"`
	EndMs       int    `json:"endMs,omitempty"`
	FadeInMs    int    `json:"fadeInMs,omitempty"`
	FadeOutMs   int    `json:"fadeOutMs,omitempty"`
	Track       int    `json:"track,omitempty"`
	Title       string `json:"title,omitempty"`
}

// ToolJob is one queued media operation on a single input file.
type ToolJob struct {
	ID        string      `json:"id"`
	Kind      string      `json:"kind"` // convert | trim | extract
	Status    string      `json:"status"`
	Progress  float64     `json:"progress"`
	Error     string      `json:"error,omitempty"`
	ErrorKind string      `json:"errorKind,omitempty"`
	Input     string      `json:"input"`
	OutputDir string      `json:"outputDir"`
	Output    string      `json:"output,omitempty"`
	Options   ToolOptions `json:"options"`
	Notes     []string    `json:"notes,omitempty"`
	// CancelRequested is set while a running external (platform codec) job
	// has been asked to stop; the in-app worker polls it and cancels native
	// work before reporting the canceled terminal state.
	CancelRequested bool       `json:"cancelRequested,omitempty"`
	CreatedAt       time.Time  `json:"createdAt"`
	UpdatedAt       time.Time  `json:"updatedAt"`
	FinishedAt      *time.Time `json:"finishedAt,omitempty"`
}

// ToolRejected records an input that was refused before a job was created.
type ToolRejected struct {
	Input  string `json:"input"`
	Reason string `json:"reason"`
}

// ToolEnqueueRequest is the POST /api/v1/tools/jobs body.
type ToolEnqueueRequest struct {
	Kind      string      `json:"kind"`
	Inputs    []string    `json:"inputs"`
	OutputDir string      `json:"outputDir"`
	Options   ToolOptions `json:"options"`
}

// ToolEnqueueResult lists created jobs and refused inputs.
type ToolEnqueueResult struct {
	Jobs     []ToolJob      `json:"jobs"`
	Rejected []ToolRejected `json:"rejected,omitempty"`
}

// ToolJobManager owns the sequential tools queue, its persistence and the
// tools.* events. Progress is kept in memory and only terminal state changes
// are written through to SQLite.
type ToolJobManager struct {
	mu         sync.RWMutex
	jobs       map[string]*ToolJob
	order      []string
	queue      chan string
	db         *dbHandle
	library    *Library
	store      *Store
	events     *EventHub
	prober     *toolProber
	running    map[string]context.CancelFunc
	canceled   map[string]bool
	lastEmit   map[string]time.Time
	jobTimeout time.Duration
	// platform holds capabilities registered by the in-app Android/iOS codec
	// worker. When set, jobs wait in the queue for that worker to claim them
	// instead of running the ffmpeg executor.
	platform *ToolCapabilities
}

func NewToolJobManager(store *Store, library *Library, events *EventHub) *ToolJobManager {
	m := &ToolJobManager{
		jobs:       map[string]*ToolJob{},
		queue:      make(chan string, toolQueueBuffer),
		library:    library,
		store:      store,
		events:     events,
		prober:     &toolProber{},
		running:    map[string]context.CancelFunc{},
		canceled:   map[string]bool{},
		lastEmit:   map[string]time.Time{},
		jobTimeout: toolJobTimeout,
	}
	if store != nil {
		m.db = store.db
	}
	m.load()
	go m.worker()
	return m
}

func (m *ToolJobManager) load() {
	if m.db == nil {
		return
	}
	records := m.loadJobRows()
	now := time.Now()
	interrupted := false
	for i := range records {
		job := records[i]
		if job.Status == ToolStatusRunning || job.Status == ToolStatusQueued {
			finished := now
			job.Status = ToolStatusFailed
			job.ErrorKind = "interrupted"
			job.Error = "应用已退出，任务已中断"
			job.FinishedAt = &finished
			job.UpdatedAt = now
			interrupted = true
		}
		if job.ID == "" {
			continue
		}
		m.jobs[job.ID] = copyToolJob(&job)
		m.order = append(m.order, job.ID)
	}
	if interrupted {
		m.flushAll()
	}
}

func (m *ToolJobManager) worker() {
	for id := range m.queue {
		m.process(id)
	}
}

// Capabilities probes (or returns cached) ffmpeg capabilities with the current
// default output directory filled in.
func (m *ToolJobManager) Capabilities(refresh bool) ToolCapabilities {
	settings := Settings{}
	if m.store != nil {
		settings = m.store.Settings()
	}
	m.mu.RLock()
	platform := m.platform
	m.mu.RUnlock()
	if platform != nil {
		caps := cloneToolCapabilities(*platform)
		caps.DefaultOutputDir = defaultToolOutputDir(settings)
		return caps
	}
	return m.prober.capabilities(defaultToolOutputDir(settings), refresh)
}

func (m *ToolJobManager) usesExternalExecutor() bool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.platform != nil
}

// Inspect reports duration, title and audio tracks for a media file.
func (m *ToolJobManager) Inspect(path string) (ToolMediaInfo, error) {
	return inspectToolMedia(path)
}

// Enqueue validates inputs and options and creates one job per accepted file.
// Validation errors on a single input become rejected entries instead of
// failing the whole batch.
func (m *ToolJobManager) Enqueue(req ToolEnqueueRequest) (ToolEnqueueResult, error) {
	kind := strings.ToLower(strings.TrimSpace(req.Kind))
	if kind != "convert" && kind != "trim" && kind != "extract" {
		return ToolEnqueueResult{}, errors.New("不支持的工具类型")
	}
	if len(req.Inputs) == 0 {
		return ToolEnqueueResult{}, errors.New("请先选择文件")
	}
	caps := m.Capabilities(false)
	settings := Settings{}
	if m.store != nil {
		settings = m.store.Settings()
	}
	outputDir := strings.TrimSpace(req.OutputDir)
	if outputDir == "" {
		outputDir = defaultToolOutputDir(settings)
	}
	absOut, err := filepath.Abs(outputDir)
	if err != nil {
		return ToolEnqueueResult{}, fmt.Errorf("输出目录无效：%w", err)
	}
	if info, statErr := os.Stat(absOut); statErr == nil && !info.IsDir() {
		return ToolEnqueueResult{}, errors.New("输出目录不是文件夹")
	}
	if err := os.MkdirAll(absOut, 0o755); err != nil {
		return ToolEnqueueResult{}, fmt.Errorf("无法创建输出目录：%w", err)
	}

	baseOpts, err := normalizeToolOptions(kind, req.Options, caps)
	if err != nil {
		return ToolEnqueueResult{}, err
	}

	result := ToolEnqueueResult{Jobs: []ToolJob{}, Rejected: []ToolRejected{}}
	seen := map[string]bool{}
	now := time.Now()
	for _, rawInput := range req.Inputs {
		input := strings.TrimSpace(rawInput)
		if input == "" {
			continue
		}
		absIn, err := filepath.Abs(input)
		if err != nil {
			result.Rejected = append(result.Rejected, ToolRejected{Input: input, Reason: "路径无效"})
			continue
		}
		key := strings.ToLower(filepath.Clean(absIn))
		if seen[key] {
			continue
		}
		seen[key] = true
		opts := baseOpts
		if reason := validateToolInput(kind, absIn, &opts, caps); reason != "" {
			result.Rejected = append(result.Rejected, ToolRejected{Input: input, Reason: reason})
			continue
		}
		job := &ToolJob{
			ID:        newToolID("tool-"),
			Kind:      kind,
			Status:    ToolStatusQueued,
			Input:     absIn,
			OutputDir: absOut,
			Options:   opts,
			CreatedAt: now,
			UpdatedAt: now,
		}
		m.mu.Lock()
		m.jobs[job.ID] = job
		m.order = append(m.order, job.ID)
		m.pruneLocked()
		snap := copyToolJob(job)
		m.mu.Unlock()
		m.saveJob(snap)
		m.publish("tools.queued", snap)
		result.Jobs = append(result.Jobs, *snap)
	}
	if !m.usesExternalExecutor() {
		for _, job := range result.Jobs {
			select {
			case m.queue <- job.ID:
			default:
				go func(id string) { m.queue <- id }(job.ID)
			}
		}
	}
	if len(result.Rejected) == 0 {
		result.Rejected = nil
	}
	return result, nil
}

func (m *ToolJobManager) pruneLocked() {
	for len(m.order) > toolJobHistoryLimit {
		removed := false
		for i, id := range m.order {
			job := m.jobs[id]
			if job == nil || job.Status == ToolStatusDone || job.Status == ToolStatusFailed || job.Status == ToolStatusCanceled {
				delete(m.jobs, id)
				m.order = append(m.order[:i], m.order[i+1:]...)
				m.deleteJobRow(id)
				removed = true
				break
			}
		}
		if !removed {
			return
		}
	}
}

// List returns jobs newest first.
func (m *ToolJobManager) List() []ToolJob {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]ToolJob, 0, len(m.order))
	for i := len(m.order) - 1; i >= 0; i-- {
		if job := m.jobs[m.order[i]]; job != nil {
			out = append(out, *copyToolJob(job))
		}
	}
	return out
}

func (m *ToolJobManager) process(id string) {
	m.mu.Lock()
	job, ok := m.jobs[id]
	if !ok || job.Status != ToolStatusQueued {
		m.mu.Unlock()
		return
	}
	if m.platform != nil {
		// An external codec worker owns the queue; leave queued jobs for it.
		m.mu.Unlock()
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), m.jobTimeout)
	m.running[id] = cancel
	job.Status = ToolStatusRunning
	job.Progress = 0
	job.Error = ""
	job.ErrorKind = ""
	job.Notes = nil
	started := time.Now()
	job.UpdatedAt = started
	delete(m.canceled, id)
	snap := copyToolJob(job)
	m.mu.Unlock()

	m.saveJob(snap)
	m.publish("tools.started", snap)

	res, err := m.execute(ctx, *snap, func(progress float64) {
		m.setProgress(id, progress)
	})
	ctxErr := ctx.Err()
	cancel()

	m.mu.Lock()
	delete(m.running, id)
	wasCanceled := m.canceled[id]
	delete(m.canceled, id)
	live := m.jobs[id]
	if live == nil {
		m.mu.Unlock()
		return
	}
	finished := time.Now()
	live.UpdatedAt = finished
	live.FinishedAt = &finished
	live.CancelRequested = false
	typ := "tools.done"
	switch {
	case err == nil:
		live.Status = ToolStatusDone
		live.Progress = 1
		live.Output = res.Output
		live.Notes = res.Notes
		live.Error = ""
		live.ErrorKind = ""
	case wasCanceled || errors.Is(ctxErr, context.Canceled):
		live.Status = ToolStatusCanceled
		live.ErrorKind = "canceled"
		live.Error = "已取消"
		typ = "tools.canceled"
	default:
		live.Status = ToolStatusFailed
		var te *toolError
		if errors.As(err, &te) {
			live.ErrorKind = te.kind
			live.Error = te.message
		} else {
			live.ErrorKind = "io"
			live.Error = err.Error()
		}
		if live.ErrorKind == "canceled" {
			typ = "tools.canceled"
		} else {
			typ = "tools.failed"
		}
	}
	delete(m.lastEmit, id)
	final := copyToolJob(live)
	m.writeJobRow(final, m.positionLocked(id))
	m.mu.Unlock()

	m.publish(typ, final)
}

func (m *ToolJobManager) setProgress(id string, progress float64) {
	if progress < 0 {
		progress = 0
	}
	if progress > 0.99 {
		progress = 0.99
	}
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil || job.Status != ToolStatusRunning {
		m.mu.Unlock()
		return
	}
	job.Progress = progress
	job.UpdatedAt = time.Now()
	last := m.lastEmit[id]
	emit := time.Since(last) >= toolProgressPublish
	var snap *ToolJob
	if emit {
		m.lastEmit[id] = time.Now()
		snap = copyToolJob(job)
	}
	m.mu.Unlock()
	if emit && snap != nil {
		m.publish("tools.progress", snap)
	}
}

// Cancel stops a queued or running job. Finished jobs are untouched.
func (m *ToolJobManager) Cancel(id string) (ToolJob, error) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不存在")
	}
	switch job.Status {
	case ToolStatusQueued:
		finished := time.Now()
		job.Status = ToolStatusCanceled
		job.ErrorKind = "canceled"
		job.Error = "已取消"
		job.UpdatedAt = finished
		job.FinishedAt = &finished
		snap := copyToolJob(job)
		m.writeJobRow(snap, m.positionLocked(id))
		m.mu.Unlock()
		m.publish("tools.canceled", snap)
		return *snap, nil
	case ToolStatusRunning:
		m.canceled[id] = true
		if m.platform != nil {
			job.CancelRequested = true
		}
		job.UpdatedAt = time.Now()
		snap := *copyToolJob(job)
		cancel := m.running[id]
		m.mu.Unlock()
		if m.platform == nil && cancel != nil {
			cancel()
		}
		return snap, nil
	default:
		snap := *copyToolJob(job)
		m.mu.Unlock()
		return snap, nil
	}
}

// Remove deletes a job record, canceling it first when it is still active.
func (m *ToolJobManager) Remove(id string) bool {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return false
	}
	active := job.Status == ToolStatusRunning || job.Status == ToolStatusQueued
	var snap ToolJob
	if active {
		m.canceled[id] = true
		finished := time.Now()
		snap = *copyToolJob(job)
		snap.Status = ToolStatusCanceled
		snap.ErrorKind = "canceled"
		snap.Error = "已取消"
		snap.UpdatedAt = finished
		snap.FinishedAt = &finished
		if cancel := m.running[id]; cancel != nil {
			cancel()
		}
	}
	delete(m.jobs, id)
	m.order = removeString(m.order, id)
	delete(m.lastEmit, id)
	// Keep canceled[id] for a running job so process() knows why it stopped;
	// it is cleared there when the worker returns.
	m.mu.Unlock()

	if m.db != nil {
		m.deleteJobRow(id)
	}
	if active {
		m.publish("tools.canceled", &snap)
	}
	return true
}

// ClearFinished removes every done, failed or canceled job record.
func (m *ToolJobManager) ClearFinished() int {
	m.mu.Lock()
	removed := make([]string, 0)
	kept := m.order[:0]
	for _, id := range m.order {
		job := m.jobs[id]
		if job == nil {
			continue
		}
		switch job.Status {
		case ToolStatusDone, ToolStatusFailed, ToolStatusCanceled:
			removed = append(removed, id)
			delete(m.jobs, id)
			delete(m.lastEmit, id)
		default:
			kept = append(kept, id)
		}
	}
	m.order = kept
	m.mu.Unlock()
	for _, id := range removed {
		m.deleteJobRow(id)
	}
	return len(removed)
}

// Retry re-queues a failed or canceled job with the same input and options.
func (m *ToolJobManager) Retry(id string) (ToolJob, error) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不存在")
	}
	if job.Status != ToolStatusFailed && job.Status != ToolStatusCanceled {
		m.mu.Unlock()
		return ToolJob{}, errors.New("只有失败或已取消的任务可以重试")
	}
	job.Status = ToolStatusQueued
	job.Progress = 0
	job.Error = ""
	job.ErrorKind = ""
	job.Output = ""
	job.Notes = nil
	job.CancelRequested = false
	job.FinishedAt = nil
	job.UpdatedAt = time.Now()
	delete(m.canceled, id)
	delete(m.lastEmit, id)
	snap := copyToolJob(job)
	external := m.platform != nil
	m.mu.Unlock()

	m.saveJob(snap)
	m.publish("tools.queued", snap)
	if !external {
		select {
		case m.queue <- id:
		default:
			go func() { m.queue <- id }()
		}
	}
	return *snap, nil
}

func (m *ToolJobManager) publish(typ string, job *ToolJob) {
	if m.events == nil || job == nil {
		return
	}
	data := map[string]any{
		"job":      *job,
		"id":       job.ID,
		"status":   job.Status,
		"progress": job.Progress,
		"kind":     job.Kind,
		"input":    job.Input,
	}
	if job.Output != "" {
		data["output"] = job.Output
	}
	if job.Error != "" {
		data["error"] = job.Error
	}
	m.events.Publish(typ, data)
}

func copyToolJob(job *ToolJob) *ToolJob {
	if job == nil {
		return nil
	}
	clone := *job
	if job.Notes != nil {
		clone.Notes = append([]string(nil), job.Notes...)
	}
	if job.FinishedAt != nil {
		t := *job.FinishedAt
		clone.FinishedAt = &t
	}
	return &clone
}

func newToolID(prefix string) string {
	raw := make([]byte, 8)
	if _, err := rand.Read(raw); err != nil {
		return fmt.Sprintf("%s%d", prefix, time.Now().UnixNano())
	}
	return prefix + hex.EncodeToString(raw)
}

func removeString(list []string, target string) []string {
	for i, item := range list {
		if item == target {
			return append(list[:i], list[i+1:]...)
		}
	}
	return list
}
func defaultTrimFormat(inputExt string) string {
	switch strings.ToLower(strings.TrimPrefix(inputExt, ".")) {
	case "mp3":
		return "mp3"
	case "m4a", "aac":
		return "m4a"
	case "flac":
		return "flac"
	case "wav":
		return "wav"
	case "ogg", "opus":
		return "ogg"
	default:
		return "flac"
	}
}

// preferredTrimFormats lists the default output for a container first, then
// compatible fallbacks used when the active engine (for example a phone's
// platform codecs) cannot encode that container.
func preferredTrimFormats(inputExt string) []string {
	first := defaultTrimFormat(inputExt)
	all := []string{"mp3", "m4a", "flac", "wav", "ogg"}
	out := []string{first}
	for _, id := range all {
		if id != first {
			out = append(out, id)
		}
	}
	return out
}

func firstAvailableOutput(caps ToolCapabilities, candidates []string) string {
	for _, id := range candidates {
		if state, found := formatOutputState(caps, id); found && state.Available {
			return id
		}
	}
	return ""
}

// normalizeToolOptions validates request-level options and fills defaults.
func normalizeToolOptions(kind string, opts ToolOptions, caps ToolCapabilities) (ToolOptions, error) {
	opts.Format = strings.ToLower(strings.TrimSpace(opts.Format))
	opts.Channels = strings.ToLower(strings.TrimSpace(opts.Channels))
	opts.Title = strings.TrimSpace(opts.Title)
	switch kind {
	case "convert":
		if opts.Format == "" {
			return opts, errors.New("请选择输出格式")
		}
		spec, ok := formatSpecFor(opts.Format)
		if !ok {
			return opts, errors.New("不支持的输出格式")
		}
		if state, found := formatOutputState(caps, opts.Format); !found || !state.Available {
			reason := "当前编码器不支持该输出格式"
			if found && state.Reason != "" {
				reason = state.Reason
			}
			return opts, errors.New(reason)
		}
		if spec.Lossy {
			if opts.BitrateKbps == 0 {
				opts.BitrateKbps = 192
			}
			if opts.BitrateKbps < 32 || opts.BitrateKbps > 320 {
				return opts, errors.New("码率需在 32–320 kbps 之间")
			}
		} else {
			opts.BitrateKbps = 0
		}
		if opts.SampleRate != 0 && (opts.SampleRate < 8000 || opts.SampleRate > 192000) {
			return opts, errors.New("采样率需在 8000–192000 Hz 之间")
		}
		if opts.Channels == "" {
			opts.Channels = "keep"
		}
		if opts.Channels != "keep" && opts.Channels != "mono" && opts.Channels != "stereo" {
			return opts, errors.New("声道选项无效")
		}
	case "trim":
		if opts.EndMs <= opts.StartMs || opts.StartMs < 0 {
			return opts, errors.New("结束时间必须大于开始时间")
		}
		if opts.FadeInMs < 0 || opts.FadeInMs > 5000 || opts.FadeOutMs < 0 || opts.FadeOutMs > 5000 {
			return opts, errors.New("淡入淡出时长需在 0–5 秒之间")
		}
		if opts.Format != "" {
			spec, ok := formatSpecFor(opts.Format)
			if !ok {
				return opts, errors.New("不支持的输出格式")
			}
			if state, found := formatOutputState(caps, opts.Format); !found || !state.Available {
				reason := "当前编码器不支持该输出格式"
				if found && state.Reason != "" {
					reason = state.Reason
				}
				return opts, errors.New(reason)
			}
			if !spec.Lossy {
				opts.BitrateKbps = 0
			}
		}
	case "extract":
		if opts.Format == "" {
			opts.Format = firstAvailableOutput(caps, []string{"mp3", "m4a", "flac", "wav"})
			if opts.Format == "" {
				return opts, errors.New("当前编码器没有可用的音频输出格式")
			}
		}
		switch opts.Format {
		case "mp3", "m4a", "flac", "wav":
		default:
			return opts, errors.New("视频转音频仅支持 MP3、M4A、FLAC、WAV")
		}
		spec, _ := formatSpecFor(opts.Format)
		if state, found := formatOutputState(caps, opts.Format); !found || !state.Available {
			reason := "当前编码器不支持该输出格式"
			if found && state.Reason != "" {
				reason = state.Reason
			}
			return opts, errors.New(reason)
		}
		if spec.Lossy {
			if opts.BitrateKbps == 0 {
				opts.BitrateKbps = 192
			}
			if opts.BitrateKbps < 32 || opts.BitrateKbps > 320 {
				return opts, errors.New("码率需在 32–320 kbps 之间")
			}
		} else {
			opts.BitrateKbps = 0
		}
		if opts.Track < 0 {
			return opts, errors.New("音轨序号无效")
		}
	}
	return opts, nil
}

// validateToolInput checks one input file against the capabilities and fills
// per-file option defaults. It returns a user-facing reason or "".
func validateToolInput(kind, input string, opts *ToolOptions, caps ToolCapabilities) string {
	info, err := os.Stat(input)
	if err != nil || info.IsDir() {
		return "文件不存在"
	}
	ext := strings.ToLower(strings.TrimPrefix(filepath.Ext(input), "."))
	if kind == "extract" {
		if !isToolInputExt(ext, true) {
			return "不支持的视频格式"
		}
		state, found := formatInputState(caps, ext)
		if !found || !state.Available {
			return "当前编码器无法解码该视频格式"
		}
		if caps.Engine == "platform" {
			// Metadata and track selection are checked by the native worker;
			// mobile cores have no ffprobe to pre-inspect the video.
			if opts.Title == "" {
				opts.Title = strings.TrimSuffix(filepath.Base(input), filepath.Ext(input))
			}
			return ""
		}
		media, err := inspectToolMedia(input)
		if err != nil {
			return "无法读取视频信息：" + err.Error()
		}
		if len(media.AudioTracks) == 0 {
			return "该视频没有音频轨道"
		}
		if opts.Track >= len(media.AudioTracks) {
			return "所选音轨不存在"
		}
		if opts.Title == "" {
			if media.Title != "" {
				opts.Title = media.Title
			} else {
				opts.Title = strings.TrimSuffix(filepath.Base(input), filepath.Ext(input))
			}
		}
		return ""
	}
	if !isToolInputExt(ext, false) {
		return "不支持的音频格式"
	}
	state, found := formatInputState(caps, ext)
	if !found || !state.Available {
		return "当前编码器无法解码该音频格式"
	}
	if kind == "trim" {
		if opts.Format == "" {
			opts.Format = firstAvailableOutput(caps, preferredTrimFormats(ext))
			if opts.Format == "" {
				return "当前编码器没有可用的音频输出格式"
			}
		}
		if state, found := formatOutputState(caps, opts.Format); !found || !state.Available {
			reason := "当前编码器不支持该输出格式"
			if found && state.Reason != "" {
				reason = state.Reason
			}
			return reason
		}
		if opts.BitrateKbps == 0 {
			switch opts.Format {
			case "mp3":
				opts.BitrateKbps = 320
			case "m4a", "ogg":
				opts.BitrateKbps = 256
			}
		}
		durationMs := int64(0)
		if caps.Engine != "platform" {
			durationMs = probeDurationMs(input)
		}
		if durationMs > 0 {
			if int64(opts.StartMs) >= durationMs {
				return "开始时间超出音频时长"
			}
			if int64(opts.EndMs) > durationMs {
				opts.EndMs = int(durationMs)
			}
		}
		clipMs := opts.EndMs - opts.StartMs
		if clipMs <= 0 {
			return "选区为空"
		}
		if opts.FadeInMs > clipMs || opts.FadeOutMs > clipMs || opts.FadeInMs+opts.FadeOutMs > clipMs {
			return "淡入淡出总时长不能超过选区时长"
		}
	}
	return ""
}

// defaultTrimFormat keeps the input container when it has an encoder, and
