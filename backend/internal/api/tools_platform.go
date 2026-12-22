package api

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// ToolRuntimeRequest registers the in-app platform codec engine (Android
// MediaCodec/MediaMuxer or iOS AVFoundation) with the core. The core keeps its
// job queue, persistence and tools.* events; the app worker claims jobs and
// runs them through the native codecs.
type ToolRuntimeRequest struct {
	Engine        string             `json:"engine"`
	Platform      string             `json:"platform"`
	EngineVersion string             `json:"engineVersion"`
	OutputFormats []ToolOutputFormat `json:"outputFormats"`
	InputFormats  []ToolInputFormat  `json:"inputFormats"`
	Message       string             `json:"message,omitempty"`
}

// ToolClaim is returned by POST /api/v1/tools/jobs/next for the external worker.
// OutputPath is the same sanitized, collision-safe target the ffmpeg executor
// would write to, so both engines produce identical file names.
type ToolClaim struct {
	Job        ToolJob `json:"job"`
	OutputPath string  `json:"outputPath"`
}

func cloneToolCapabilities(caps ToolCapabilities) ToolCapabilities {
	clone := caps
	clone.OutputFormats = append([]ToolOutputFormat(nil), caps.OutputFormats...)
	clone.InputFormats = append([]ToolInputFormat(nil), caps.InputFormats...)
	clone.AudioInputs = append([]string(nil), caps.AudioInputs...)
	clone.VideoInputs = append([]string(nil), caps.VideoInputs...)
	clone.ExportPresets = append([]ExportPreset(nil), caps.ExportPresets...)
	return clone
}

// RegisterPlatformRuntime validates the worker capability report, stores it
// as the active capability source and switches the job queue to external
// execution. It never overwrites the ffmpeg probe; if the worker disappears the
// app restarts and registers again.
func (m *ToolJobManager) RegisterPlatformRuntime(req ToolRuntimeRequest) (ToolCapabilities, error) {
	engine := strings.ToLower(strings.TrimSpace(req.Engine))
	if engine != "platform" {
		return ToolCapabilities{}, errors.New("仅支持注册 platform 引擎")
	}
	platform := strings.ToLower(strings.TrimSpace(req.Platform))
	if platform == "" {
		platform = "mobile"
	}
	outByID := map[string]ToolOutputFormat{}
	for _, item := range req.OutputFormats {
		outByID[strings.ToLower(strings.TrimSpace(item.ID))] = item
	}
	inByExt := map[string]ToolInputFormat{}
	for _, item := range req.InputFormats {
		inByExt[strings.ToLower(strings.TrimPrefix(strings.TrimSpace(item.Ext), "."))] = item
	}
	caps := ToolCapabilities{
		Engine:        "platform",
		Platform:      platform,
		EngineVersion: strings.TrimSpace(req.EngineVersion),
		AudioInputs:   append([]string(nil), toolAudioInputs...),
		VideoInputs:   append([]string(nil), toolVideoInputs...),
		Message:       strings.TrimSpace(req.Message),
		ProbedAt:      time.Now().UTC().Format(time.RFC3339),
		OutputFormats: make([]ToolOutputFormat, 0, len(toolOutputFormats)),
		InputFormats:  make([]ToolInputFormat, 0, len(toolAudioInputs)+len(toolVideoInputs)),
	}
	for _, spec := range toolOutputFormats {
		report, ok := outByID[spec.ID]
		item := ToolOutputFormat{
			ID:            spec.ID,
			Label:         spec.Label,
			Encoder:       spec.Encoder,
			Lossy:         spec.Lossy,
			SupportsCover: spec.SupportsCover,
			Available:     false,
			Reason:        "平台编解码器不支持该输出格式",
		}
		if ok {
			if encoder := strings.TrimSpace(report.Encoder); encoder != "" {
				item.Encoder = encoder
			}
			item.Available = report.Available
			if reason := strings.TrimSpace(report.Reason); reason != "" {
				item.Reason = reason
			} else if item.Available {
				item.Reason = ""
			}
			if item.Available {
				caps.Available = true
			}
		}
		caps.OutputFormats = append(caps.OutputFormats, item)
	}
	addInputs := func(exts []string, kind string) {
		for _, ext := range exts {
			report, ok := inByExt[ext]
			item := ToolInputFormat{Ext: ext, Kind: kind, Available: false, Reason: "平台编解码器无法解码该格式"}
			if ok {
				item.Available = report.Available
				if reason := strings.TrimSpace(report.Reason); reason != "" {
					item.Reason = reason
				} else if item.Available {
					item.Reason = ""
				}
			}
			caps.InputFormats = append(caps.InputFormats, item)
		}
	}
	addInputs(toolAudioInputs, "audio")
	addInputs(toolVideoInputs, "video")
	if caps.Message == "" {
		if caps.Available {
			caps.Message = "使用系统平台编解码器；可用的输入/输出格式以能力列表为准。"
		} else {
			caps.Message = "平台编解码器不可用，无法在设备上转码。"
		}
	}
	m.mu.Lock()
	m.platform = &caps
	m.mu.Unlock()
	return m.Capabilities(false), nil
}

// plannedToolOutputPath computes the final output path for a job using the
// same naming rules as the ffmpeg executor.
func plannedToolOutputPath(job *ToolJob) (string, error) {
	if job == nil {
		return "", errors.New("任务不存在")
	}
	spec, ok := formatSpecFor(job.Options.Format)
	if !ok {
		return "", errors.New("不支持的输出格式")
	}
	stem := strings.TrimSuffix(filepath.Base(job.Input), filepath.Ext(job.Input))
	baseName := ""
	switch job.Kind {
	case "convert":
		baseName = sanitizeFilename(stem) + "." + spec.ID
	case "trim":
		baseName = sanitizeFilename(stem) + " - 剪辑." + spec.ID
	case "extract":
		title := strings.TrimSpace(job.Options.Title)
		if title == "" {
			title = stem
		}
		baseName = sanitizeFilename(title) + "." + spec.ID
	default:
		return "", errors.New("不支持的工具类型")
	}
	outDir := filepath.Clean(job.OutputDir)
	if outDir == "" || outDir == "." {
		return "", errors.New("输出目录无效")
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		return "", errors.New("无法创建输出目录：" + err.Error())
	}
	finalPath := uniquePath(filepath.Join(outDir, baseName))
	if filepath.Clean(filepath.Dir(finalPath)) != outDir {
		return "", errors.New("输出路径超出输出目录")
	}
	return finalPath, nil
}

// ClaimNext hands the oldest queued job to the registered platform worker and
// marks it running. It returns (nil, nil) when the queue is empty or a broken
// job was failed during planning.
func (m *ToolJobManager) ClaimNext() (*ToolClaim, error) {
	m.mu.Lock()
	if m.platform == nil {
		m.mu.Unlock()
		return nil, errors.New("未注册平台编解码器")
	}
	id := ""
	for _, candidate := range m.order {
		if job := m.jobs[candidate]; job != nil && job.Status == ToolStatusQueued {
			id = candidate
			break
		}
	}
	if id == "" {
		m.mu.Unlock()
		return nil, nil
	}
	job := m.jobs[id]
	outputPath, err := plannedToolOutputPath(job)
	if err != nil {
		finished := time.Now()
		job.Status = ToolStatusFailed
		job.ErrorKind = "io"
		job.Error = err.Error()
		job.CancelRequested = false
		job.UpdatedAt = finished
		job.FinishedAt = &finished
		snap := copyToolJob(job)
		m.writeJobRow(snap, m.positionLocked(id))
		delete(m.lastEmit, id)
		m.mu.Unlock()
		m.publish("tools.failed", snap)
		return nil, nil
	}
	now := time.Now()
	job.Status = ToolStatusRunning
	job.Progress = 0
	job.Error = ""
	job.ErrorKind = ""
	job.Notes = nil
	job.Output = ""
	job.CancelRequested = false
	job.UpdatedAt = now
	delete(m.canceled, id)
	delete(m.lastEmit, id)
	snap := copyToolJob(job)
	m.mu.Unlock()
	m.saveJob(snap)
	m.publish("tools.started", snap)
	return &ToolClaim{Job: *snap, OutputPath: outputPath}, nil
}

// ExternalToolProgress records progress for a running platform job and returns
// the latest snapshot so the worker can observe cancelRequested.
func (m *ToolJobManager) ExternalToolProgress(id string, progress float64) (ToolJob, error) {
	if progress < 0 {
		progress = 0
	}
	if progress > 0.99 {
		progress = 0.99
	}
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不存在")
	}
	if job.Status != ToolStatusRunning {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不在运行中")
	}
	job.Progress = progress
	job.UpdatedAt = time.Now()
	last := m.lastEmit[id]
	emit := time.Since(last) >= toolProgressPublish
	var publishSnap *ToolJob
	if emit {
		m.lastEmit[id] = time.Now()
		publishSnap = copyToolJob(job)
	}
	snap := *copyToolJob(job)
	m.mu.Unlock()
	if publishSnap != nil {
		m.publish("tools.progress", publishSnap)
	}
	return snap, nil
}

// ExternalToolComplete finalizes a platform job after the worker wrote the
// output file. A cancel request that raced completion wins and cancels the job.
func (m *ToolJobManager) ExternalToolComplete(id, output string, notes []string) (ToolJob, error) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不存在")
	}
	if job.Status != ToolStatusRunning {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不在运行中")
	}
	finished := time.Now()
	failMsg := ""
	if m.canceled[id] || job.CancelRequested {
		job.Status = ToolStatusCanceled
		job.ErrorKind = "canceled"
		job.Error = "已取消"
		job.CancelRequested = false
		job.UpdatedAt = finished
		job.FinishedAt = &finished
	} else {
		output = strings.TrimSpace(output)
		absOut := filepath.Clean(job.OutputDir)
		absPath, err := filepath.Abs(output)
		if output == "" || err != nil || filepath.Clean(filepath.Dir(absPath)) != absOut {
			failMsg = "输出文件不在任务输出目录内"
		} else if info, statErr := os.Stat(absPath); statErr != nil || info.IsDir() {
			failMsg = "输出文件不存在"
		}
		if failMsg != "" {
			job.Status = ToolStatusFailed
			job.ErrorKind = "io"
			job.Error = failMsg
			job.CancelRequested = false
			job.UpdatedAt = finished
			job.FinishedAt = &finished
		} else {
			job.Status = ToolStatusDone
			job.Progress = 1
			job.Output = absPath
			job.Notes = append([]string(nil), notes...)
			job.Error = ""
			job.ErrorKind = ""
			job.CancelRequested = false
			job.UpdatedAt = finished
			job.FinishedAt = &finished
		}
	}
	delete(m.canceled, id)
	delete(m.lastEmit, id)
	final := copyToolJob(job)
	m.writeJobRow(final, m.positionLocked(id))
	m.mu.Unlock()
	typ := "tools.done"
	switch final.Status {
	case ToolStatusCanceled:
		typ = "tools.canceled"
	case ToolStatusFailed:
		typ = "tools.failed"
	}
	m.publish(typ, final)
	return *final, nil
}

// ExternalToolFail finalizes a platform job with a structured error. Canceled
// jobs (requested before or during execution) end as canceled.
func (m *ToolJobManager) ExternalToolFail(id, kind, message string) (ToolJob, error) {
	kind = strings.ToLower(strings.TrimSpace(kind))
	message = strings.TrimSpace(message)
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不存在")
	}
	if job.Status != ToolStatusRunning {
		m.mu.Unlock()
		return ToolJob{}, errors.New("任务不在运行中")
	}
	finished := time.Now()
	canceled := kind == "canceled" || m.canceled[id] || job.CancelRequested
	if canceled {
		job.Status = ToolStatusCanceled
		job.ErrorKind = "canceled"
		if message == "" {
			message = "已取消"
		}
		job.Error = message
	} else {
		if kind == "" {
			kind = "io"
		}
		if message == "" {
			message = "处理失败"
		}
		job.Status = ToolStatusFailed
		job.ErrorKind = kind
		job.Error = message
	}
	job.CancelRequested = false
	job.UpdatedAt = finished
	job.FinishedAt = &finished
	delete(m.canceled, id)
	delete(m.lastEmit, id)
	final := copyToolJob(job)
	m.writeJobRow(final, m.positionLocked(id))
	m.mu.Unlock()
	typ := "tools.failed"
	if final.Status == ToolStatusCanceled {
		typ = "tools.canceled"
	}
	m.publish(typ, final)
	return *final, nil
}

// Job returns one tool job snapshot by id.
func (m *ToolJobManager) Job(id string) (ToolJob, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	job := m.jobs[id]
	if job == nil {
		return ToolJob{}, false
	}
	return *copyToolJob(job), true
}
