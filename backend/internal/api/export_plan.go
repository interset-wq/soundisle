package api

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

func formatExportBytes(bytes int64) string {
	const unit = 1024
	if bytes < unit {
		return fmt.Sprintf("%d B", bytes)
	}
	div, exp := int64(unit), 0
	for n := bytes / unit; n >= unit; n /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %ciB", float64(bytes)/float64(div), "KMGTPE"[exp])
}

func exportMetaEstimate(job *ExportJob) int64 {
	if job == nil {
		return 0
	}
	// Manifest JSON/text always; playlist only when enabled.
	estimate := int64(4096 + 384*len(job.Items))
	if job.Options.PlaylistFile {
		estimate += int64(512 + 160*len(job.Items))
	}
	return estimate
}

// recomputeExportSummary derives item counts, sizes and progress from the
// current item states while keeping the planned requested/duplicate/resolved
// counts stable across retries.
func recomputeExportSummary(job *ExportJob) {
	if job == nil {
		return
	}
	summary := job.Summary
	summary.Planned, summary.Pending, summary.Active = 0, 0, 0
	summary.Done, summary.Skipped, summary.Failed, summary.Canceled = 0, 0, 0, 0
	summary.EstimatedBytes, summary.OutputBytes = 0, 0
	totalProgress := 0.0
	progressItems := 0
	var lyricsBytes int64
	for i := range job.Items {
		item := &job.Items[i]
		switch item.Status {
		case ExportStatusPlanned:
			summary.Planned++
			progressItems++
		case "pending":
			summary.Pending++
			progressItems++
		case "resolving", "downloading", "transcoding", "writing":
			summary.Active++
			progressItems++
			totalProgress += clamp01(item.Progress)
		case ExportStatusDone:
			summary.Done++
			progressItems++
			totalProgress += 1
		case "skipped":
			summary.Skipped++
		case ExportStatusFailed:
			summary.Failed++
			progressItems++
			totalProgress += 1
		case ExportStatusCanceled:
			summary.Canceled++
			progressItems++
			totalProgress += 1
		default:
			summary.Pending++
			progressItems++
		}
		summary.EstimatedBytes += item.EstimatedBytes
		summary.OutputBytes += item.OutputBytes
		lyricsBytes += item.LyricsBytes
	}
	job.Summary = summary
	job.EstimatedBytes = summary.EstimatedBytes + exportMetaEstimate(job)
	actual := summary.OutputBytes + lyricsBytes
	for _, path := range []string{job.ManifestPath, job.ManifestTxtPath, job.PlaylistPath} {
		if path != "" {
			if info, err := os.Stat(path); err == nil && info.Size() > 0 {
				actual += info.Size()
			}
		}
	}
	job.ActualBytes = actual
	if progressItems == 0 {
		job.Progress = 1
	} else {
		job.Progress = clamp01(totalProgress / float64(progressItems))
	}
	if job.Status == ExportStatusDone || job.Status == ExportStatusPartial || job.Status == ExportStatusFailed || job.Status == ExportStatusCanceled {
		if job.Status == ExportStatusDone || job.Status == ExportStatusPartial || job.Status == ExportStatusFailed {
			job.Progress = 1
		}
	}
	// Track progress counts failed resolution items as completed only in
	// progress math above; keep resolved count as the planned actionable count.
}

func clamp01(value float64) float64 {
	if value < 0 {
		return 0
	}
	if value > 1 {
		return 1
	}
	return value
}

func previewExportJob(job *ExportJob) *ExportJob {
	preview := copyExportJob(job)
	if preview == nil {
		return nil
	}
	preview.DryRun = true
	preview.Status = ExportStatusPlanned
	preview.TimedOut = false
	for i := range preview.Items {
		if preview.Items[i].Status == "pending" {
			preview.Items[i].Status = ExportStatusPlanned
		}
	}
	recomputeExportSummary(preview)
	preview.Status = ExportStatusPlanned
	preview.Progress = 0
	return preview
}

// BuildExportPlan resolves selectors and computes the complete write plan
// without creating a persistent job or touching the destination.
func (m *ExportManager) BuildExportPlan(ctx context.Context, req ExportRequest, preview bool) (*ExportJob, error) {
	presetID := firstNonEmpty(strings.TrimSpace(req.Preset), strings.TrimSpace(req.Target), "tf-card-mp3")
	preset, ok := m.presetByID(presetID)
	if !ok {
		return nil, newActionError(http.StatusBadRequest, "invalid_arguments",
			fmt.Sprintf("unknown export preset %q", presetID),
			"Use tf-card-mp3, tf-card-compact, mp3-hifi, m4a-advanced or flac-lossless (or list GET /api/v1/exports/presets)")
	}
	opts, err := resolveExportOptions(preset, req)
	if err != nil {
		return nil, newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(),
			"Check preset/bitrate/layout options or list GET /api/v1/exports/presets")
	}
	destination, err := normalizeExportDestination(firstNonEmpty(strings.TrimSpace(req.To), strings.TrimSpace(req.Destination)))
	if err != nil {
		return nil, newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(),
			"Pass an existing folder or a new folder path in to/destination")
	}
	caps := m.svc.Tools.Capabilities(false)
	available, reason := exportPresetAvailability(preset, caps)
	if !available {
		code := "unsupported_format"
		if !caps.FFmpegAvailable {
			code = "ffmpeg_unavailable"
		}
		return nil, newActionError(http.StatusConflict, code,
			fmt.Sprintf("export preset %s is unavailable: %s", preset.ID, reason),
			"Install or bundle ffmpeg with the target encoder, or choose an available preset from /api/v1/tools/capabilities")
	}
	resolver := m.svc.resolveExportSelectors(ctx, req)
	items := resolver.items
	trackNo := 0
	for i := range items {
		if items[i].Status == "pending" {
			trackNo++
			items[i].Index = trackNo
		} else {
			items[i].Index = 0
		}
	}
	now := time.Now().UTC()
	job := &ExportJob{
		Status:      ExportStatusPlanned,
		Options:     opts,
		Destination: destination,
		Name:        strings.TrimSpace(req.Name),
		Items:       items,
		Summary: ExportSummary{
			Requested:  len(items),
			Resolved:   trackNo,
			Duplicates: resolver.duplicates,
		},
		FreeSpaceKnown:  false,
		SufficientSpace: true,
		CreatedAt:       now,
		UpdatedAt:       now,
	}
	warnings := make([]string, 0)
	if strings.TrimSpace(opts.Warning) != "" {
		warnings = append(warnings, opts.Warning)
	}
	used := map[string]bool{}
	transcodeLocal, needsDownload, unknownDuration := 0, 0, 0
	for i := range job.Items {
		item := &job.Items[i]
		if item.Status != "pending" {
			continue
		}
		if item.Song == nil {
			item.Status = ExportStatusFailed
			item.Code = "invalid_arguments"
			item.Error = "resolved item has no song metadata"
			continue
		}
		song := *item.Song
		sourcePath := strings.TrimSpace(item.SourcePath)
		if sourcePath == "" && strings.EqualFold(song.Source, "local") {
			sourcePath = exportSongPath(song)
			item.SourcePath = sourcePath
		}
		item.TargetFormat = opts.Format
		if sourcePath != "" {
			if err := checkExportFile(sourcePath); err != nil {
				item.Status = ExportStatusFailed
				item.Code = "file_missing"
				item.Error = err.Error()
				item.Hint = "Run library scan or retry the download before exporting"
				continue
			}
			info, err := probeExportAudio(sourcePath)
			if err != nil {
				item.Status = ExportStatusFailed
				item.Code = "unreadable"
				item.Error = err.Error()
				item.Hint = "Verify the file is a valid audio file and ffprobe/ffmpeg is available"
				continue
			}
			item.SourceFormat = info.Ext
			item.SourceBitrate = info.BitrateKbps
			coverPath := m.findExportCover(song, sourcePath, item.DownloadTaskID)
			decision, reason := decideExportAudio(song, info, opts, coverPath)
			if opts.EmbedCover && coverPath == "" && !info.HasCover {
				reason = strings.TrimSuffix(reason, ";") + "; no cover art available for embedding"
			}
			item.Decision = decision
			item.DecisionReason = reason
			if decision == "transcode" {
				transcodeLocal++
			}
			est, known := estimateExportItemBytes(song, &info, opts, coverPath != "" || info.HasCover)
			if decision == "passthrough" && info.FileSize > 0 {
				est = info.FileSize
				if opts.SidecarLyrics {
					est += 8 * 1024
				}
			}
			if !known {
				unknownDuration++
			}
			item.EstimatedBytes = est
		} else {
			needsDownload++
			item.Decision = "pending"
			item.SourceFormat = normalizeAudioFormat(song.Ext)
			item.DecisionReason = fmt.Sprintf("download one source candidate first: prefer a direct %s tier fitting %d kbps; transcode once only if no compatible tier exists", opts.Format, opts.BitrateKbps)
			est, known := estimateExportItemBytes(song, nil, opts, opts.EmbedCover)
			if !known {
				unknownDuration++
			}
			item.EstimatedBytes = est
		}
		item.OutputRel = planExportTrackPath(destination, job.Name, opts, item, used)
		item.OutputPath = filepath.Join(destination, filepath.FromSlash(item.OutputRel))
	}
	if summaryFailed := countExportItems(job.Items, ExportStatusFailed); summaryFailed > 0 {
		warnings = append(warnings, fmt.Sprintf("%d selector/track item(s) failed to resolve or are unreadable", summaryFailed))
	}
	if resolver.duplicates > 0 {
		warnings = append(warnings, fmt.Sprintf("%d duplicate track(s) skipped", resolver.duplicates))
	}
	if transcodeLocal > 0 {
		warnings = append(warnings, fmt.Sprintf("%d local file(s) will be transcoded to %s", transcodeLocal, strings.ToUpper(opts.Format)))
	}
	if needsDownload > 0 {
		warnings = append(warnings, fmt.Sprintf("%d online track(s) will be downloaded before writing", needsDownload))
	}
	if unknownDuration > 0 {
		warnings = append(warnings, fmt.Sprintf("%d track(s) have unknown duration; size estimate uses a 4-minute fallback", unknownDuration))
	}
	job.Warnings = warnings
	recomputeExportSummary(job)
	// Free-space check uses the closest existing ancestor of the destination.
	if free, err := m.diskFree(destination); err == nil && free >= 0 {
		job.FreeSpaceKnown = true
		job.FreeSpaceBytes = free
		job.SufficientSpace = free >= job.EstimatedBytes
		if !job.SufficientSpace {
			job.Blocked = true
			job.Warnings = append(job.Warnings, fmt.Sprintf(
				"insufficient space: estimated %s, free %s", formatExportBytes(job.EstimatedBytes), formatExportBytes(free)))
		}
	}
	if trackNo == 0 {
		failures := make([]ExportItem, 0)
		for _, item := range job.Items {
			if item.Status == ExportStatusFailed {
				failures = append(failures, item)
			}
		}
		ae := newActionError(http.StatusUnprocessableEntity, "no_songs",
			"no songs resolved for export",
			"Pass valid songs/playlist/downloads/query selectors or run library scan first")
		ae.Details = map[string]any{"summary": job.Summary, "items": job.Items, "warnings": job.Warnings}
		return nil, ae
	}
	if preview {
		return previewExportJob(job), nil
	}
	return job, nil
}

func countExportItems(items []ExportItem, status string) int {
	count := 0
	for _, item := range items {
		if item.Status == status {
			count++
		}
	}
	return count
}
