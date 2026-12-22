package api

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	exportJobHistoryLimit = 200
	exportQueueBuffer     = 256
	exportJobTimeout      = 60 * time.Minute
	exportProgressPublish = 600 * time.Millisecond
)

// ExportManager owns the persistent export queue, its custom presets and the
// export.* event stream. Work is processed job-by-job; items inside a job run
// with bounded concurrency.
type ExportManager struct {
	mu          sync.RWMutex
	jobs        map[string]*ExportJob
	order       []string
	queue       chan string
	db          *dbHandle
	dataDir     string
	svc         *Service
	store       *Store
	events      *EventHub
	custom      map[string]ExportPreset
	running     map[string]context.CancelFunc
	canceled    map[string]bool
	emitMu      sync.Mutex
	lastEmit    map[string]time.Time
	freeSpace   func(string) (int64, error)
	jobTimeout  time.Duration
	concurrency int
}

func NewExportManager(s *Service) *ExportManager {
	m := &ExportManager{
		jobs:        map[string]*ExportJob{},
		queue:       make(chan string, exportQueueBuffer),
		svc:         s,
		custom:      map[string]ExportPreset{},
		running:     map[string]context.CancelFunc{},
		canceled:    map[string]bool{},
		lastEmit:    map[string]time.Time{},
		jobTimeout:  exportJobTimeout,
		concurrency: 2,
	}
	if s != nil {
		m.dataDir = s.DataDir
		m.store = s.Store
		m.events = s.Events
		if s.Store != nil {
			m.db = s.Store.db
		}
	}
	m.load()
	go m.worker()
	return m
}

func (m *ExportManager) load() {
	now := time.Now().UTC()
	records := m.loadExportJobRows()
	interrupted := false
	for i := range records {
		job := records[i]
		if job.Status == ExportStatusQueued || job.Status == ExportStatusRunning {
			job.Status = ExportStatusFailed
			job.Error = "export was interrupted by a core restart; retry to resume"
			finished := now
			job.FinishedAt = &finished
			job.UpdatedAt = now
			for j := range job.Items {
				item := &job.Items[j]
				switch item.Status {
				case ExportStatusDone, "skipped", ExportStatusFailed:
				default:
					item.Status = ExportStatusFailed
					item.Code = "interrupted"
					item.Error = "export was interrupted before this item finished"
					item.Hint = "Call exports retry to resume unfinished items"
					item.Progress = 1
				}
			}
			recomputeExportSummary(&job)
			interrupted = true
		}
		if job.ID == "" {
			continue
		}
		m.jobs[job.ID] = copyExportJob(&job)
		m.order = append(m.order, job.ID)
	}
	if interrupted {
		for i, id := range m.order {
			if job := m.jobs[id]; job != nil {
				m.writeExportJobRow(job, i)
			}
		}
	}
	for _, preset := range m.loadExportPresetRows() {
		if validated, err := validateExportPreset(preset); err == nil {
			validated.ID = preset.ID
			validated.Custom = true
			m.custom[preset.ID] = validated
		}
	}
}

func (m *ExportManager) worker() {
	for id := range m.queue {
		m.process(id)
	}
}

func (m *ExportManager) presetByID(id string) (ExportPreset, bool) {
	id = strings.ToLower(strings.TrimSpace(id))
	if id == "" {
		id = "tf-card-mp3"
	}
	m.mu.RLock()
	custom, ok := m.custom[id]
	m.mu.RUnlock()
	if ok {
		return custom, true
	}
	return findBuiltinExportPreset(id)
}

// Presets returns built-in presets followed by saved custom presets with live
// encoder availability applied.
func (m *ExportManager) Presets(caps ToolCapabilities) []ExportPreset {
	out := make([]ExportPreset, 0)
	for _, preset := range builtinExportPresets() {
		out = append(out, applyExportPresetAvailability(preset, caps))
	}
	m.mu.RLock()
	customIDs := make([]string, 0, len(m.custom))
	for id := range m.custom {
		customIDs = append(customIDs, id)
	}
	sort.Strings(customIDs)
	custom := make([]ExportPreset, 0, len(customIDs))
	for _, id := range customIDs {
		custom = append(custom, m.custom[id])
	}
	m.mu.RUnlock()
	for _, preset := range custom {
		out = append(out, applyExportPresetAvailability(preset, caps))
	}
	return out
}

// SaveCustomPreset validates and persists a user export preset.
func (m *ExportManager) SaveCustomPreset(input ExportPreset) (ExportPreset, error) {
	id := strings.ToLower(strings.TrimSpace(input.ID))
	if id == "" {
		id = newToolID("custom-")
	} else if _, ok := findBuiltinExportPreset(id); ok && !strings.HasPrefix(id, "custom-") {
		return ExportPreset{}, errors.New("built-in export presets cannot be overwritten; use a new custom preset id")
	} else if !strings.HasPrefix(id, "custom-") {
		id = "custom-" + id
	}
	input.ID = id
	input.Custom = true
	input.Available = true
	input.Reason = ""
	validated, err := validateExportPreset(input)
	if err != nil {
		return ExportPreset{}, err
	}
	validated.ID = id
	validated.Custom = true
	validated.Available = true
	m.mu.Lock()
	m.custom[id] = validated
	m.mu.Unlock()
	if err := m.saveExportPresetRow(&validated); err != nil {
		return ExportPreset{}, err
	}
	return validated, nil
}

func (m *ExportManager) DeleteCustomPreset(id string) error {
	id = strings.ToLower(strings.TrimSpace(id))
	m.mu.Lock()
	_, ok := m.custom[id]
	if ok {
		delete(m.custom, id)
	}
	m.mu.Unlock()
	if !ok {
		return errors.New("custom export preset not found")
	}
	return m.deleteExportPresetRow(id)
}

// diskFree reports free bytes for the destination or its nearest existing
// ancestor. A nil/error result means the filesystem could not be queried.
func (m *ExportManager) diskFree(destination string) (int64, error) {
	if m.freeSpace != nil {
		return m.freeSpace(destination)
	}
	dir := findExistingAncestorDir(destination)
	if dir == "" {
		return 0, errors.New("no existing ancestor directory for destination")
	}
	return diskFreeBytes(dir)
}

func findExistingAncestorDir(path string) string {
	current := filepath.Clean(path)
	for {
		if info, err := os.Stat(current); err == nil && info.IsDir() {
			return current
		}
		parent := filepath.Dir(current)
		if parent == current {
			return ""
		}
		current = parent
	}
}

func exportTerminal(status string) bool {
	switch status {
	case ExportStatusDone, ExportStatusPartial, ExportStatusFailed, ExportStatusCanceled:
		return true
	default:
		return false
	}
}

func (m *ExportManager) saveExportJob(job *ExportJob) {
	if job == nil {
		return
	}
	position := 0
	m.mu.RLock()
	for i, id := range m.order {
		if id == job.ID {
			position = i
			break
		}
	}
	m.mu.RUnlock()
	m.writeExportJobRow(job, position)
}

func (m *ExportManager) emitExport(typ string, job *ExportJob) {
	if m.events == nil || job == nil {
		return
	}
	m.events.Publish(typ, map[string]any{
		"job":      job,
		"id":       job.ID,
		"status":   job.Status,
		"progress": job.Progress,
		"summary":  job.Summary,
	})
}

func (m *ExportManager) emitExportThrottled(job *ExportJob) {
	if job == nil {
		return
	}
	m.emitMu.Lock()
	last := m.lastEmit[job.ID]
	emit := time.Since(last) >= exportProgressPublish
	if emit {
		m.lastEmit[job.ID] = time.Now()
	}
	m.emitMu.Unlock()
	if emit {
		m.emitExport("export.progress", job)
	}
}

func (m *ExportManager) pruneLocked() {
	for len(m.order) > exportJobHistoryLimit {
		removed := false
		for i, id := range m.order {
			job := m.jobs[id]
			if job == nil || exportTerminal(job.Status) {
				delete(m.jobs, id)
				m.order = append(m.order[:i], m.order[i+1:]...)
				m.deleteExportJobRow(id)
				removed = true
				break
			}
		}
		if !removed {
			return
		}
	}
}

// PreviewExport resolves selectors and returns a write plan without creating a
// job or touching the destination.
func (m *ExportManager) PreviewExport(ctx context.Context, req ExportRequest) (*ExportJob, error) {
	req.DryRun = true
	return m.BuildExportPlan(ctx, req, true)
}

// CreateExport plans and queues an export job, or returns the preview when
// DryRun is set. Waiting is handled by polling the job to terminal state.
func (m *ExportManager) CreateExport(ctx context.Context, req ExportRequest) (*ExportJob, error) {
	plan, err := m.BuildExportPlan(ctx, req, false)
	if err != nil {
		return nil, err
	}
	if req.DryRun {
		return previewExportJob(plan), nil
	}
	if plan.Blocked && !req.AllowInsufficientSpace {
		ae := newActionError(http.StatusInsufficientStorage, "insufficient_space",
			fmt.Sprintf("insufficient free space at %s: estimated %s, free %s",
				plan.Destination, formatExportBytes(plan.EstimatedBytes), formatExportBytes(plan.FreeSpaceBytes)),
			"Free space on the destination/TF card, choose another folder, pick a smaller preset, or pass allowInsufficientSpace:true to override")
		ae.Details = map[string]any{"plan": previewExportJob(plan)}
		return nil, ae
	}
	if countExportItems(plan.Items, "pending") == 0 {
		ae := newActionError(http.StatusUnprocessableEntity, "no_songs",
			"no songs are ready to export",
			"Fix the failed selector/track items and retry")
		ae.Details = map[string]any{"items": plan.Items, "summary": plan.Summary}
		return nil, ae
	}
	id := newToolID("exp_")
	now := time.Now().UTC()
	plan.ID = id
	plan.Status = ExportStatusQueued
	plan.CreatedAt = now
	plan.UpdatedAt = now
	plan.FinishedAt = nil
	plan.DryRun = false
	plan.Error = ""
	recomputeExportSummary(plan)
	m.mu.Lock()
	m.jobs[id] = copyExportJob(plan)
	m.order = append(m.order, id)
	m.pruneLocked()
	m.mu.Unlock()
	m.saveExportJob(plan)
	m.emitExport("export.queued", plan)
	select {
	case m.queue <- id:
	default:
		go func() { m.queue <- id }()
	}
	if req.Wait {
		timeout := req.TimeoutSeconds
		if timeout <= 0 {
			timeout = 1800
		}
		waitCtx, cancel := context.WithTimeout(ctx, time.Duration(timeout)*time.Second)
		defer cancel()
		job, timedOut := m.waitExport(waitCtx, id)
		job.TimedOut = timedOut
		return job, nil
	}
	return copyExportJob(plan), nil
}

func (m *ExportManager) waitExport(ctx context.Context, id string) (*ExportJob, bool) {
	for {
		job, ok := m.Get(id)
		if ok && exportTerminal(job.Status) {
			return &job, false
		}
		select {
		case <-ctx.Done():
			if cur, ok := m.Get(id); ok {
				return &cur, true
			}
			return &ExportJob{ID: id}, true
		case <-time.After(100 * time.Millisecond):
		}
	}
}

func (m *ExportManager) Get(id string) (ExportJob, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	job, ok := m.jobs[id]
	if !ok {
		return ExportJob{}, false
	}
	return *copyExportJob(job), true
}

// List returns export jobs newest first.
func (m *ExportManager) List() []ExportJob {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]ExportJob, 0, len(m.order))
	for i := len(m.order) - 1; i >= 0; i-- {
		if job := m.jobs[m.order[i]]; job != nil {
			out = append(out, *copyExportJob(job))
		}
	}
	return out
}

// Cancel stops a queued or running export. Completed items keep their files;
// retry can resume unfinished items.
func (m *ExportManager) Cancel(id string) (ExportJob, error) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ExportJob{}, errors.New("export job not found")
	}
	if exportTerminal(job.Status) {
		snap := *copyExportJob(job)
		m.mu.Unlock()
		return snap, nil
	}
	m.canceled[id] = true
	if job.Status == ExportStatusQueued {
		now := time.Now().UTC()
		job.Status = ExportStatusCanceled
		job.Error = "canceled by request"
		job.UpdatedAt = now
		job.FinishedAt = &now
		for i := range job.Items {
			item := &job.Items[i]
			if item.Status == "pending" || item.Status == ExportStatusPlanned {
				item.Status = ExportStatusCanceled
				item.Code = "canceled"
				item.Error = "canceled before export started"
				item.Progress = 1
			}
		}
		delete(m.canceled, id)
		recomputeExportSummary(job)
		snap := *copyExportJob(job)
		m.mu.Unlock()
		m.saveExportJob(&snap)
		m.emitExport("export.canceled", &snap)
		return snap, nil
	}
	cancel := m.running[id]
	m.mu.Unlock()
	if cancel != nil {
		cancel()
	}
	for i := 0; i < 30; i++ {
		if snap, ok := m.Get(id); ok && exportTerminal(snap.Status) {
			return snap, nil
		}
		time.Sleep(100 * time.Millisecond)
	}
	snap, _ := m.Get(id)
	return snap, nil
}

// Retry resets failed/canceled/skipped-by-interruption items with song
// metadata and re-queues the job. Already exported files are kept.
func (m *ExportManager) Retry(id string) (ExportJob, error) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return ExportJob{}, errors.New("export job not found")
	}
	if job.Status == ExportStatusQueued || job.Status == ExportStatusRunning {
		m.mu.Unlock()
		return ExportJob{}, errors.New("export is still active")
	}
	reset := 0
	used := map[string]bool{}
	for i := range job.Items {
		item := &job.Items[i]
		if item.Status == ExportStatusDone && item.OutputRel != "" {
			key := strings.ToLower(filepath.ToSlash(item.OutputRel))
			used[key] = true
			if job.Options.SidecarLyrics {
				used[key+".lrc"] = true
			}
		}
	}
	for i := range job.Items {
		item := &job.Items[i]
		if (item.Status == ExportStatusFailed || item.Status == ExportStatusCanceled) &&
			item.Song != nil && item.Index > 0 {
			item.Status = "pending"
			item.Error = ""
			item.Code = ""
			item.Hint = ""
			item.Progress = 0
			item.Attempts++
			item.OutputRel = ""
			item.OutputPath = ""
			item.OutputBytes = 0
			item.LyricsRel = ""
			item.LyricsBytes = 0
			item.CoverEmbedded = false
			item.DownloadTaskID = ""
			item.DownloadQuality = nil
			item.Decision = ""
			item.DecisionReason = ""
			reset++
		}
	}
	if reset == 0 {
		m.mu.Unlock()
		return ExportJob{}, errors.New("export has no failed or canceled items to retry")
	}
	for i := range job.Items {
		item := &job.Items[i]
		if item.Status == "pending" && item.OutputRel == "" {
			item.OutputRel = planExportTrackPath(job.Destination, job.Name, job.Options, item, used)
			item.OutputPath = filepath.Join(job.Destination, filepath.FromSlash(item.OutputRel))
		}
	}
	job.Status = ExportStatusQueued
	job.Error = ""
	job.Error = ""
	job.FinishedAt = nil
	job.TimedOut = false
	job.ManifestPath, job.ManifestRel = "", ""
	job.ManifestTxtPath, job.ManifestTxtRel = "", ""
	job.PlaylistPath, job.PlaylistRel = "", ""
	job.UpdatedAt = time.Now().UTC()
	delete(m.canceled, id)
	delete(m.lastEmit, id)
	recomputeExportSummary(job)
	snap := *copyExportJob(job)
	m.mu.Unlock()
	m.saveExportJob(&snap)
	m.emitExport("export.queued", &snap)
	select {
	case m.queue <- id:
	default:
		go func() { m.queue <- id }()
	}
	return snap, nil
}

func (m *ExportManager) process(id string) {
	m.mu.Lock()
	job, ok := m.jobs[id]
	if !ok || job.Status != ExportStatusQueued {
		m.mu.Unlock()
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), m.jobTimeout)
	m.running[id] = cancel
	job.Status = ExportStatusRunning
	job.Progress = 0
	job.Error = ""
	started := time.Now().UTC()
	job.UpdatedAt = started
	delete(m.canceled, id)
	snap := *copyExportJob(job)
	m.mu.Unlock()
	defer cancel()

	m.saveExportJob(&snap)
	m.emitExport("export.started", &snap)

	if err := os.MkdirAll(snap.Destination, 0o755); err != nil {
		m.failExportJob(id, "destination", err)
		m.finishProcess(id)
		return
	}

	// Items with pending status run with bounded concurrency. Resolution
	// failures stay in the report.
	var wg sync.WaitGroup
	sem := make(chan struct{}, maxInt(m.concurrency, 1))
	var usedMu sync.Mutex
	used := map[string]bool{}
	for i := range snap.Items {
		item := snap.Items[i]
		if item.Status != "pending" {
			continue
		}
		if ctx.Err() != nil || m.isCanceled(id) {
			break
		}
		sem <- struct{}{}
		wg.Add(1)
		go func(index int) {
			defer wg.Done()
			defer func() { <-sem }()
			if ctx.Err() != nil || m.isCanceled(id) {
				m.markItemCanceled(id, index)
				return
			}
			m.processExportItem(ctx, id, index, &usedMu, used)
		}(i)
	}
	wg.Wait()

	// Any items that never started because of cancellation/timeout are closed
	// out honestly instead of remaining pending.
	if ctx.Err() != nil || m.isCanceled(id) {
		canceledByUser := m.isCanceled(id)
		m.mu.Lock()
		if live := m.jobs[id]; live != nil {
			for i := range live.Items {
				item := &live.Items[i]
				if item.Status != "pending" {
					continue
				}
				if canceledByUser {
					item.Status = ExportStatusCanceled
					item.Code = "canceled"
					item.Error = "canceled before export started"
					item.Hint = "Call exports retry to resume unfinished items"
				} else {
					item.Status = ExportStatusFailed
					item.Code = "timeout"
					item.Error = "export timed out before this item started"
					item.Hint = "Call exports retry to resume unfinished items"
				}
				item.Progress = 1
			}
			recomputeExportSummary(live)
		}
		m.mu.Unlock()
	}

	// Decide the terminal status while keeping the job marked running until
	// the manifest/playlist files are finished, so wait:true never observes a
	// terminal job whose manifest fields are still empty.
	m.mu.Lock()
	job = m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		m.finishProcess(id)
		return
	}
	recomputeExportSummary(job)
	finalStatus := ExportStatusFailed
	finalError := ""
	switch {
	case m.canceled[id]:
		finalStatus = ExportStatusCanceled
		finalError = "canceled by request"
	case job.Summary.Done > 0 && job.Summary.Failed == 0 && job.Summary.Canceled == 0:
		finalStatus = ExportStatusDone
	case job.Summary.Done > 0:
		finalStatus = ExportStatusPartial
		if job.Summary.Failed > 0 {
			finalError = fmt.Sprintf("%d item(s) failed", job.Summary.Failed)
		} else if job.Summary.Canceled > 0 {
			finalError = fmt.Sprintf("%d item(s) canceled", job.Summary.Canceled)
		}
	case job.Summary.Canceled > 0 && job.Summary.Failed == 0:
		finalStatus = ExportStatusCanceled
		finalError = "canceled by request"
	default:
		for _, item := range job.Items {
			if item.Status == ExportStatusFailed && item.Error != "" {
				finalError = item.Error
				break
			}
		}
		if finalError == "" {
			finalError = "export failed"
		}
	}
	finished := time.Now().UTC()
	job.FinishedAt = &finished
	job.UpdatedAt = finished
	m.mu.Unlock()

	if finalStatus == ExportStatusDone || finalStatus == ExportStatusPartial {
		m.writeExportManifestNow(id)
	}

	m.mu.Lock()
	job = m.jobs[id]
	if job != nil {
		job.Status = finalStatus
		job.Error = finalError
		job.FinishedAt = &finished
		job.UpdatedAt = time.Now().UTC()
		recomputeExportSummary(job)
		snap := *copyExportJob(job)
		m.mu.Unlock()
		m.saveExportJob(&snap)
		eventType := "export.done"
		switch finalStatus {
		case ExportStatusPartial:
			eventType = "export.partial"
		case ExportStatusFailed:
			eventType = "export.failed"
		case ExportStatusCanceled:
			eventType = "export.canceled"
		}
		m.emitExport(eventType, &snap)
	} else {
		m.mu.Unlock()
	}
	m.finishProcess(id)
}

func (m *ExportManager) finishProcess(id string) {
	m.mu.Lock()
	delete(m.running, id)
	delete(m.canceled, id)
	m.mu.Unlock()
	m.emitMu.Lock()
	delete(m.lastEmit, id)
	m.emitMu.Unlock()
}

func (m *ExportManager) isCanceled(id string) bool {
	m.mu.RLock()
	defer m.mu.RUnlock()
	return m.canceled[id]
}

func (m *ExportManager) markItemCanceled(id string, index int) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil || index < 0 || index >= len(job.Items) {
		m.mu.Unlock()
		return
	}
	item := &job.Items[index]
	if item.Status == "pending" || item.Status == ExportStatusPlanned {
		item.Status = ExportStatusCanceled
		item.Code = "canceled"
		item.Error = "canceled before item started"
		item.Progress = 1
	}
	recomputeExportSummary(job)
	snap := *copyExportJob(job)
	m.mu.Unlock()
	m.saveExportJob(&snap)
	m.emitExport("export.item", &snap)
}

func (m *ExportManager) failExportJob(id, code string, err error) {
	m.mu.Lock()
	job := m.jobs[id]
	if job == nil {
		m.mu.Unlock()
		return
	}
	for i := range job.Items {
		item := &job.Items[i]
		if item.Status == "pending" || item.Status == "resolving" || item.Status == "downloading" ||
			item.Status == "transcoding" || item.Status == "writing" {
			item.Status = ExportStatusFailed
			item.Code = code
			item.Error = err.Error()
			item.Hint = "Check destination permissions and disk space, then retry"
			item.Progress = 1
		}
	}
	now := time.Now().UTC()
	job.Status = ExportStatusFailed
	job.Error = err.Error()
	job.FinishedAt = &now
	job.UpdatedAt = now
	recomputeExportSummary(job)
	snap := *copyExportJob(job)
	m.mu.Unlock()
	m.saveExportJob(&snap)
	m.emitExport("export.failed", &snap)
}

func maxInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

// exportedSnapshot is used by tests to assert persisted rows round-trip.
func (m *ExportManager) exportedSnapshot(id string) (ExportJob, bool) {
	return m.Get(id)
}
