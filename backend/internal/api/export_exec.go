package api

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	"github.com/interset-wq/soundisle/backend/internal/mediaexec"
)

func (m *ExportManager) mutateExportItem(jobID string, index int, persist bool, fn func(*ExportJob, *ExportItem)) *ExportJob {
	m.mu.Lock()
	job := m.jobs[jobID]
	if job == nil || index < 0 || index >= len(job.Items) {
		m.mu.Unlock()
		return nil
	}
	fn(job, &job.Items[index])
	job.UpdatedAt = time.Now().UTC()
	recomputeExportSummary(job)
	snap := copyExportJob(job)
	m.mu.Unlock()
	if persist {
		m.saveExportJob(snap)
	}
	return snap
}

func (m *ExportManager) progressItem(jobID string, index int, status string, progress float64) {
	snap := m.mutateExportItem(jobID, index, false, func(_ *ExportJob, item *ExportItem) {
		if status != "" {
			item.Status = status
		}
		if progress > 0.99 && status != "writing" && status != "transcoding" && status != "downloading" && status != "resolving" {
			progress = 0.99
		}
		item.Progress = clamp01(progress)
	})
	if snap != nil {
		m.emitExportThrottled(snap)
	}
}

func (m *ExportManager) finishExportItem(jobID string, index int, status string, fn func(*ExportJob, *ExportItem)) {
	snap := m.mutateExportItem(jobID, index, true, func(job *ExportJob, item *ExportItem) {
		item.Status = status
		item.Progress = 1
		fn(job, item)
	})
	if snap != nil {
		m.emitExport("export.item", snap)
	}
}

func (m *ExportManager) failExportItem(jobID string, index int, code, message, hint, decision, reason string) {
	m.finishExportItem(jobID, index, ExportStatusFailed, func(_ *ExportJob, item *ExportItem) {
		item.Code = code
		item.Error = message
		item.Hint = hint
		if decision != "" {
			item.Decision = decision
		}
		if reason != "" {
			item.DecisionReason = reason
		}
	})
}

func (m *ExportManager) cancelExportItem(jobID string, index int, reason string) {
	m.finishExportItem(jobID, index, ExportStatusCanceled, func(_ *ExportJob, item *ExportItem) {
		item.Code = "canceled"
		item.Error = firstNonEmpty(reason, "canceled by request")
		if item.Hint == "" {
			item.Hint = "Call exports retry to resume unfinished items"
		}
	})
}

func (m *ExportManager) contextItemError(ctx context.Context, jobID string, index int) {
	if m.isCanceled(jobID) || errors.Is(ctx.Err(), context.Canceled) {
		m.cancelExportItem(jobID, index, "canceled by request")
		return
	}
	if errors.Is(ctx.Err(), context.DeadlineExceeded) {
		m.failExportItem(jobID, index, "timeout", "export item timed out", "Retry the export; long jobs can be resumed", "", "")
		return
	}
	m.failExportItem(jobID, index, "io", firstNonEmpty(errString(ctx.Err()), "export canceled"), "Retry the export", "", "")
}

func errString(err error) string {
	if err == nil {
		return ""
	}
	return err.Error()
}

func (m *ExportManager) waitDownloadTask(ctx context.Context, taskID string) (DownloadTask, error) {
	for {
		task, ok := m.svc.Downloads.get(taskID)
		if ok {
			switch task.Status {
			case "done":
				return *task, nil
			case "failed":
				return *task, errors.New(firstNonEmpty(task.Error, "download failed"))
			case "canceled":
				return *task, context.Canceled
			}
		} else {
			return DownloadTask{}, errors.New("download task was removed before export could read it")
		}
		select {
		case <-ctx.Done():
			if cur, ok := m.svc.Downloads.get(taskID); ok &&
				(cur.Status == "waiting" || cur.Status == "downloading") {
				m.svc.Downloads.Remove(taskID)
			}
			return DownloadTask{}, ctx.Err()
		case <-time.After(200 * time.Millisecond):
		}
	}
}

func (m *ExportManager) acquireExportSource(ctx context.Context, jobID string, index int, song model.Song, plannedSource, plannedTask string) (string, DownloadTask, error) {
	sourcePath := strings.TrimSpace(plannedSource)
	taskID := strings.TrimSpace(plannedTask)
	if sourcePath != "" && fileExists(sourcePath) {
		var task DownloadTask
		if taskID != "" {
			if t, ok := m.svc.Downloads.get(taskID); ok {
				task = *t
			}
		}
		return sourcePath, task, nil
	}
	if strings.EqualFold(song.Source, "local") {
		path := exportSongPath(song)
		if path == "" || !fileExists(path) {
			return "", DownloadTask{}, errors.New("local source file is missing")
		}
		return path, DownloadTask{}, nil
	}
	if task, ok := m.svc.Downloads.CompletedTaskForSong(song); ok && fileExists(task.Path) {
		return task.Path, task, nil
	}
	m.progressItem(jobID, index, "downloading", 0.05)
	qopts := exportDownloadQuality(m.ExportOptionsForJob(jobID))
	tasks := m.svc.Downloads.EnqueueWithOptions([]model.Song{song}, qopts)
	taskID = ""
	if len(tasks) > 0 {
		taskID = tasks[0].ID
	} else if task, ok := m.svc.Downloads.CompletedTaskForSong(song); ok && fileExists(task.Path) {
		return task.Path, task, nil
	} else {
		return "", DownloadTask{}, errors.New("download was not queued (task may already be active)")
	}
	// Save the task id as soon as it is known so cancel/retry can report it.
	m.mutateExportItem(jobID, index, false, func(_ *ExportJob, item *ExportItem) {
		item.DownloadTaskID = taskID
	})
	task, err := m.waitDownloadTask(ctx, taskID)
	if err != nil {
		return "", task, err
	}
	if task.Status != "done" || task.Path == "" || !fileExists(task.Path) {
		return "", task, errors.New(firstNonEmpty(task.Error, "download did not produce a file"))
	}
	return task.Path, task, nil
}

func (m *ExportManager) ExportOptionsForJob(jobID string) ExportOptions {
	m.mu.RLock()
	defer m.mu.RUnlock()
	if job := m.jobs[jobID]; job != nil {
		return job.Options
	}
	return ExportOptions{}
}

func runExportFFmpeg(ctx context.Context, ffmpegPath string, args []string) (string, error) {
	cmd := exec.CommandContext(ctx, ffmpegPath, args...)
	var stderr strings.Builder
	cmd.Stderr = &stderr
	err := cmd.Run()
	return stderr.String(), err
}

func verifyExportOutput(info exportAudioInfo, opts ExportOptions, coverRequested bool) error {
	target := normalizeAudioFormat(opts.Format)
	if normalizeAudioFormat(info.Ext) != target {
		return fmt.Errorf("output container is %q, expected %q", info.Ext, target)
	}
	if opts.SampleRate > 0 && info.SampleRate > 0 && info.SampleRate != opts.SampleRate {
		return fmt.Errorf("output sample rate is %d Hz, expected %d Hz", info.SampleRate, opts.SampleRate)
	}
	if opts.Channels == "stereo" && info.Channels > 0 && info.Channels != 2 {
		return fmt.Errorf("output has %d channels, expected stereo", info.Channels)
	}
	if opts.Channels == "mono" && info.Channels > 0 && info.Channels != 1 {
		return fmt.Errorf("output has %d channels, expected mono", info.Channels)
	}
	if opts.Lossy && opts.BitrateKbps > 0 && info.BitrateKbps > 0 {
		tolerance := opts.BitrateKbps / 5
		if tolerance < 16 {
			tolerance = 16
		}
		if exportAbsInt(info.BitrateKbps-opts.BitrateKbps) > tolerance {
			return fmt.Errorf("output bitrate is %d kbps, expected about %d kbps", info.BitrateKbps, opts.BitrateKbps)
		}
	}
	if target == "mp3" {
		if !strings.EqualFold(info.Codec, "mp3") {
			return fmt.Errorf("output codec is %q, expected mp3", info.Codec)
		}
		expectedID3 := readID3TagVersionExpected(opts)
		if info.ID3Version != expectedID3 {
			return fmt.Errorf("output ID3 version is 2.%d, expected %s", info.ID3Version, opts.TagVersion)
		}
	}
	if coverRequested && info.HasCover == false {
		return errors.New("cover art was requested but is not embedded in the output")
	}
	return nil
}

func (m *ExportManager) processExportItem(ctx context.Context, jobID string, index int, usedMu *sync.Mutex, used map[string]bool) {
	m.mu.RLock()
	job := m.jobs[jobID]
	if job == nil || index < 0 || index >= len(job.Items) {
		m.mu.RUnlock()
		return
	}
	opts := job.Options
	destination := job.Destination
	exportName := job.Name
	itemCopy := job.Items[index]
	m.mu.RUnlock()
	if itemCopy.Song == nil {
		m.failExportItem(jobID, index, "invalid_arguments", "resolved item has no song metadata", "Pass full song objects or retry the export", "", "")
		return
	}
	song := *itemCopy.Song

	sourcePath, task, err := m.acquireExportSource(ctx, jobID, index, song, itemCopy.SourcePath, itemCopy.DownloadTaskID)
	if err != nil {
		if ctx.Err() != nil {
			m.contextItemError(ctx, jobID, index)
			return
		}
		m.failExportItem(jobID, index, "download_failed", err.Error(),
			"Check source login/cookies with system doctor, or download the song first and export from downloads", "", "")
		return
	}
	if downloadQuality := exportQualityFromTask(task); downloadQuality != nil {
		m.mutateExportItem(jobID, index, false, func(_ *ExportJob, item *ExportItem) {
			item.SourcePath = sourcePath
			item.DownloadTaskID = task.ID
			item.DownloadQuality = downloadQuality
		})
	} else {
		m.mutateExportItem(jobID, index, false, func(_ *ExportJob, item *ExportItem) {
			item.SourcePath = sourcePath
		})
	}

	m.progressItem(jobID, index, "resolving", 0.15)
	info, err := probeExportAudio(sourcePath)
	if err != nil {
		m.failExportItem(jobID, index, "unreadable", err.Error(),
			"Verify the source audio file is valid and ffprobe/ffmpeg is available", "", "")
		return
	}

	workDir, err := os.MkdirTemp("", "soundisle-export-*")
	if err != nil {
		m.failExportItem(jobID, index, "io", "cannot create export temp directory: "+err.Error(),
			"Check the system temp directory permissions", "", "")
		return
	}
	defer os.RemoveAll(workDir)

	ffmpegPath := ""
	if bin, ffErr := mediaexec.FFmpeg(); ffErr == nil {
		ffmpegPath = bin.Path
	}
	coverPath := ""
	coverNote := ""
	if opts.EmbedCover {
		coverPath = m.findExportCover(song, sourcePath, task.ID)
		if coverPath == "" && info.HasCover {
			if extracted, extErr := extractEmbeddedExportCover(ctx, ffmpegPath, sourcePath, workDir); extErr == nil {
				coverPath = extracted
			} else if ctx.Err() == nil {
				coverNote = "embedded cover could not be extracted: " + extErr.Error()
			}
		}
		if coverPath != "" {
			if jpg, prepErr := prepareExportCover(ctx, ffmpegPath, coverPath, workDir); prepErr == nil {
				coverPath = jpg
			} else if ctx.Err() == nil {
				coverNote = "cover art could not be prepared as JPEG: " + prepErr.Error()
				coverPath = ""
			}
		}
	}
	if ctx.Err() != nil {
		m.contextItemError(ctx, jobID, index)
		return
	}

	lyrics := ""
	if opts.SidecarLyrics {
		lyrics = m.findExportLyrics(sourcePath, task.ID)
	}

	decision, reason := decideExportAudio(song, info, opts, coverPath)
	if coverNote != "" {
		reason = strings.TrimSuffix(reason, ";") + "; " + coverNote
	}
	if ctx.Err() != nil {
		m.contextItemError(ctx, jobID, index)
		return
	}

	rel := itemCopy.OutputRel
	if strings.TrimSpace(rel) == "" {
		rel = planExportTrackPath(destination, exportName, opts, &itemCopy, map[string]bool{})
	}
	usedMu.Lock()
	rel = reserveExportRelPath(destination, rel, used, opts.SidecarLyrics)
	usedMu.Unlock()
	finalPath := filepath.Join(destination, filepath.FromSlash(rel))
	m.mutateExportItem(jobID, index, false, func(_ *ExportJob, item *ExportItem) {
		item.OutputRel = rel
		item.OutputPath = finalPath
		item.TargetFormat = opts.Format
		item.SourceFormat = info.Ext
		item.SourceBitrate = info.BitrateKbps
		item.Decision = decision
		item.DecisionReason = reason
	})
	if err := os.MkdirAll(filepath.Dir(finalPath), 0o755); err != nil {
		m.failExportItem(jobID, index, "io", "cannot create output folder: "+err.Error(), "Check destination permissions and free space", decision, reason)
		return
	}
	staging := filepath.Join(filepath.Dir(finalPath),
		fmt.Sprintf(".soundisle-export-%s-%d-%s.part", jobID, index, newToolID("")))
	defer os.Remove(staging)

	effectiveDecision := decision
	effectiveReason := reason
	if effectiveDecision == "passthrough" {
		m.progressItem(jobID, index, "writing", 0.25)
		totalBytes := info.FileSize
		if totalBytes <= 0 {
			totalBytes = 1
		}
		last := time.Now()
		err = copyFile(sourcePath, staging, func(n int64) {
			if time.Since(last) < 150*time.Millisecond {
				return
			}
			last = time.Now()
			p := 0.25 + 0.55*float64(n)/float64(totalBytes)
			m.progressItem(jobID, index, "writing", clamp01(p))
		}, func() bool { return ctx.Err() != nil || m.isCanceled(jobID) })
		if err != nil {
			if ctx.Err() != nil || errors.Is(err, context.Canceled) || m.isCanceled(jobID) {
				m.contextItemError(ctx, jobID, index)
				return
			}
			m.failExportItem(jobID, index, "io", "copy failed: "+err.Error(), "Check source file permissions and destination free space", decision, reason)
			return
		}
	} else {
		if ffmpegPath == "" {
			m.failExportItem(jobID, index, "missing_ffmpeg",
				"ffmpeg is required to transcode or retag this track but was not found",
				"Install/bundle ffmpeg for the core, or export from files that already meet the preset", decision, reason)
			return
		}
		m.progressItem(jobID, index, "transcoding", 0.3)
		args := buildExportFFmpegArgs(sourcePath, coverPath, staging, song, opts, decision == "retag")
		stderr, runErr := runExportFFmpeg(ctx, ffmpegPath, args)
		if runErr != nil && ctx.Err() == nil && decision == "retag" {
			// Stream-copy retagging is not supported for every container/cover
			// combination; fall back to one transcode rather than failing.
			_ = os.Remove(staging)
			m.progressItem(jobID, index, "transcoding", 0.45)
			stderr, runErr = runExportFFmpeg(ctx, ffmpegPath,
				buildExportFFmpegArgs(sourcePath, coverPath, staging, song, opts, false))
			if runErr == nil {
				effectiveDecision = "transcode"
				effectiveReason = strings.TrimSuffix(reason, ";") + "; stream-copy retag failed, transcoded once"
			}
		}
		if runErr != nil {
			if ctx.Err() != nil || m.isCanceled(jobID) {
				m.contextItemError(ctx, jobID, index)
				return
			}
			kind, message := classifyFFmpegFailure(stderr, runErr)
			code := "ffmpeg_failed"
			hint := "Try a different preset/bitrate or inspect the source file"
			if kind == "unsupported" {
				code = "unsupported"
				hint = "The current ffmpeg cannot encode the selected preset correctly; choose another preset/capability"
			} else if kind == "corrupt" {
				code = "corrupt"
				hint = "The source audio appears damaged; try another source file or download"
			}
			m.failExportItem(jobID, index, code, message, hint, decision, reason)
			return
		}
		if ctx.Err() != nil || m.isCanceled(jobID) {
			m.contextItemError(ctx, jobID, index)
			return
		}
	}

	// Verify the written output before publishing it to the destination.
	m.progressItem(jobID, index, "writing", 0.85)
	coverRequested := opts.EmbedCover && coverPath != ""
	if coverPath != "" {
		if spec, ok := formatSpecFor(opts.Format); ok && !spec.SupportsCover {
			coverRequested = false
			effectiveReason = strings.TrimSuffix(effectiveReason, ";") + "; output format cannot embed cover art"
		}
	}
	outInfo, verifyErr := probeExportAudio(staging)
	if verifyErr == nil {
		verifyErr = verifyExportOutput(outInfo, opts, coverRequested)
	}
	if verifyErr != nil {
		m.failExportItem(jobID, index, "verify_failed", "export verification failed: "+verifyErr.Error(),
			"Check ffmpeg output and destination permissions, then retry", effectiveDecision, effectiveReason)
		return
	}
	coverEmbedded := opts.EmbedCover && outInfo.HasCover
	if !opts.EmbedCover {
		coverEmbedded = false
	}

	// Re-check the destination right before the atomic rename so existing
	// files are never overwritten, even if another item/process raced us.
	usedMu.Lock()
	rel = exportUniqueExistingPath(destination, rel, opts.SidecarLyrics)
	usedMu.Unlock()
	finalPath = filepath.Join(destination, filepath.FromSlash(rel))
	if err := os.MkdirAll(filepath.Dir(finalPath), 0o755); err != nil {
		m.failExportItem(jobID, index, "io", "cannot create output folder: "+err.Error(), "Check destination permissions and free space", effectiveDecision, effectiveReason)
		return
	}
	if err := os.Rename(staging, finalPath); err != nil {
		m.failExportItem(jobID, index, "io", "cannot write final file: "+err.Error(), "Check destination permissions and free space", effectiveDecision, effectiveReason)
		return
	}
	_ = os.Remove(staging)

	lyricsRel := ""
	var lyricsBytes int64
	if opts.SidecarLyrics && strings.TrimSpace(lyrics) != "" {
		base := strings.TrimSuffix(finalPath, filepath.Ext(finalPath))
		lrcPath := base + ".lrc"
		if _, statErr := os.Stat(lrcPath); statErr == nil {
			lrcPath = uniquePath(lrcPath)
		}
		if writeErr := writeFileAtomic(lrcPath, []byte(strings.TrimRight(lyrics, "\n")+"\n")); writeErr == nil {
			if relLrc, relErr := filepath.Rel(destination, lrcPath); relErr == nil {
				lyricsRel = filepath.ToSlash(relLrc)
			}
			if stat, statErr := os.Stat(lrcPath); statErr == nil {
				lyricsBytes = stat.Size()
			}
		} else {
			effectiveReason = strings.TrimSuffix(effectiveReason, ";") + "; lyrics sidecar could not be written: " + writeErr.Error()
		}
	}
	var outputBytes int64
	if stat, statErr := os.Stat(finalPath); statErr == nil {
		outputBytes = stat.Size()
	}
	m.finishExportItem(jobID, index, ExportStatusDone, func(_ *ExportJob, item *ExportItem) {
		item.Decision = effectiveDecision
		item.DecisionReason = effectiveReason
		item.SourceFormat = info.Ext
		item.SourceBitrate = info.BitrateKbps
		item.TargetFormat = opts.Format
		item.OutputRel = rel
		item.OutputPath = finalPath
		item.OutputBytes = outputBytes
		item.LyricsRel = lyricsRel
		item.LyricsBytes = lyricsBytes
		item.CoverEmbedded = coverEmbedded
		item.Error = ""
		item.Code = ""
		item.Hint = ""
	})
}
