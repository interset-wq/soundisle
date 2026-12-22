package main

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

const exportRequestKeys = "preset|target|to|destination|name|bitrate|layout|embedCover|sidecarLyrics|playlistFile|asciiFilenames|filenameTemplate|" +
	"query|queries|songs|refs|playlist|playlists|toplist|toplists|album|albums|onlinePlaylists|sources|quality|limit|continueOnError|" +
	"library|libraryQuery|localPaths|downloadIds|downloads|queue|history|historyLimit|text|m3uPath|m3uPaths|m3uContent|urls|" +
	"allowInsufficientSpace|idempotencyKey"

func exportStatusTerminal(status string) bool {
	switch status {
	case coreapi.ExportStatusDone, coreapi.ExportStatusPartial, coreapi.ExportStatusFailed, coreapi.ExportStatusCanceled:
		return true
	default:
		return false
	}
}

// exportTool is the single batch-first MCP export surface. create/preview use
// the core export API; list/status/cancel/retry/presets manage persistent jobs.
func (s *mcpServer) exportTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(strings.TrimSpace(stringArg(args, "action")))
	if action == "" {
		action = "create"
	}
	id := strings.TrimSpace(stringArg(args, "id"))
	requireID := func() error {
		if id == "" {
			return newToolError("invalid_arguments", "id is required", "Call export action=list to get a job id")
		}
		return nil
	}
	switch action {
	case "list", "jobs":
		jobs, err := s.api.ExportJobs(ctx)
		if err != nil {
			return nil, actionError(err)
		}
		return map[string]any{"jobs": jobs, "total": len(jobs)}, nil
	case "presets":
		presets, err := s.api.ExportPresets(ctx, boolArg(args, "refresh", false))
		if err != nil {
			return nil, actionError(err)
		}
		return map[string]any{"presets": presets, "total": len(presets)}, nil
	case "status", "show", "get":
		if err := requireID(); err != nil {
			return nil, err
		}
		job, err := s.api.ExportJob(ctx, id)
		if err != nil {
			return nil, actionError(err)
		}
		return decodeExportJobMap(job), nil
	case "cancel":
		if err := requireID(); err != nil {
			return nil, err
		}
		job, err := s.api.CancelExport(ctx, id)
		if err != nil {
			return nil, actionError(err)
		}
		return decodeExportJobMap(job), nil
	case "retry":
		if err := requireID(); err != nil {
			return nil, err
		}
		job, err := s.api.RetryExport(ctx, id)
		if err != nil {
			return nil, actionError(err)
		}
		return decodeExportJobMap(job), nil
	case "create", "preview", "export":
		body := actionBody(args, exportRequestKeys)
		if strings.TrimSpace(stringArg(args, "preset")) == "" {
			if target := strings.TrimSpace(stringArg(args, "target")); target != "" {
				body["preset"] = target
			} else if _, ok := body["preset"]; !ok {
				body["preset"] = "tf-card-mp3"
			}
		}
		if _, ok := body["to"]; !ok {
			if dest := strings.TrimSpace(stringArg(args, "destination")); dest != "" {
				body["to"] = dest
			}
		}
		preview := action == "preview" || boolArg(args, "dryRun", false)
		if preview {
			body["dryRun"] = true
			job, err := s.api.PreviewExport(ctx, body)
			if err != nil {
				return nil, actionError(err)
			}
			return decodeExportJobMap(job), nil
		}
		wait := boolArg(args, "wait", false)
		timeout := intArg(args, "timeoutSeconds", 1800)
		if timeout <= 0 {
			timeout = 1800
		}
		if !wait {
			job, err := s.api.CreateExport(ctx, body)
			if err != nil {
				return nil, actionError(err)
			}
			return decodeExportJobMap(job), nil
		}
		// Queue in one call, then poll locally for progress notifications and
		// to react to MCP cancellation instead of blocking a raw HTTP request.
		body["wait"] = false
		body["timeoutSeconds"] = timeout
		job, err := s.api.CreateExport(ctx, body)
		if err != nil {
			return nil, actionError(err)
		}
		if exportStatusTerminal(job.Status) {
			return decodeExportJobMap(job), nil
		}
		timeoutCtx, cancel := context.WithTimeout(ctx, time.Duration(timeout)*time.Second)
		defer cancel()
		emitProgress(ctx, 0, 100, fmt.Sprintf("export %s queued", job.ID))
		for {
			current, err := s.api.ExportJob(timeoutCtx, job.ID)
			if err != nil {
				if errors.Is(timeoutCtx.Err(), context.DeadlineExceeded) {
					job.TimedOut = true
					return decodeExportJobMap(job), nil
				}
				if ctx.Err() != nil || errors.Is(err, context.Canceled) {
					s.cancelExportBestEffort(job.ID)
					return nil, newToolError("canceled",
						"export wait was canceled; the job was asked to cancel and completed files are kept",
						fmt.Sprintf("Call export action=status id:%s, or export action=retry id:%s to resume", job.ID, job.ID))
				}
				return nil, actionError(err)
			}
			job = current
			emitProgress(ctx, job.Progress*100, 100,
				fmt.Sprintf("%s: %d done, %d failed, %d pending", job.Status, job.Summary.Done, job.Summary.Failed, job.Summary.Pending))
			if exportStatusTerminal(job.Status) {
				return decodeExportJobMap(job), nil
			}
			select {
			case <-timeoutCtx.Done():
				if ctx.Err() != nil {
					s.cancelExportBestEffort(job.ID)
					return nil, newToolError("canceled",
						"export wait was canceled; the job was asked to cancel and completed files are kept",
						fmt.Sprintf("Call export action=status id:%s, or export action=retry id:%s to resume", job.ID, job.ID))
				}
				job.TimedOut = true
				return decodeExportJobMap(job), nil
			case <-time.After(200 * time.Millisecond):
			}
		}
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown export action %q", action),
			"Use create, preview, list, status, cancel, retry or presets")
	}
}

func (s *mcpServer) cancelExportBestEffort(id string) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, _ = s.api.CancelExport(ctx, id)
}
