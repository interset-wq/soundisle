package main

import (
	"context"
	"errors"
	"strings"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// toolsTool exposes the desktop media toolbox to MCP clients through one tool
// with an action enum, matching the HTTP /api/v1/tools/* surface one to one.
func (s *mcpServer) toolsTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(strings.TrimSpace(stringArg(args, "action")))
	if action == "" {
		return nil, errors.New("action is required")
	}
	switch action {
	case "capabilities":
		return s.api.ToolCapabilities(ctx, boolArg(args, "refresh", false))
	case "inspect":
		path := strings.TrimSpace(stringArg(args, "path"))
		if path == "" {
			return nil, errors.New("path is required")
		}
		return s.api.InspectToolMedia(ctx, path)
	case "jobs":
		out, err := s.api.ToolJobs(ctx)
		if err != nil {
			return nil, err
		}
		if status := strings.TrimSpace(stringArg(args, "status")); status != "" {
			filtered := ToolJobsResponse{Jobs: []coreapi.ToolJob{}}
			for _, job := range out.Jobs {
				if job.Status == status {
					filtered.Jobs = append(filtered.Jobs, job)
				}
			}
			return filtered, nil
		}
		return out, nil
	case "convert", "trim", "extract":
		return s.toolsEnqueue(ctx, args, action)
	case "repair_preview":
		req, err := toolRepairRequest(args)
		if err != nil {
			return nil, err
		}
		return s.api.ToolRepairPreview(ctx, req)
	case "repair_apply":
		req, err := toolRepairRequest(args)
		if err != nil {
			return nil, err
		}
		record, plan, err := s.api.ToolRepairApply(ctx, req)
		if err != nil {
			return nil, err
		}
		return map[string]any{"record": record, "plan": plan}, nil
	case "repairs":
		records, err := s.api.ToolRepairRecords(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"records": records}, nil
	case "repair_rollback":
		id := strings.TrimSpace(stringArg(args, "id"))
		if id == "" {
			return nil, errors.New("id is required")
		}
		record, err := s.api.ToolRepairRollback(ctx, id)
		if err != nil {
			return nil, err
		}
		return map[string]any{"record": record}, nil
	case "cancel", "retry", "remove":
		id := strings.TrimSpace(stringArg(args, "id"))
		if id == "" {
			return nil, errors.New("id is required")
		}
		if action == "remove" {
			if err := s.api.RemoveToolJob(ctx, id); err != nil {
				return nil, err
			}
			return map[string]any{"removed": true}, nil
		}
		if action == "cancel" {
			return s.api.CancelToolJob(ctx, id)
		}
		return s.api.RetryToolJob(ctx, id)
	case "clear":
		removed, err := s.api.ClearFinishedToolJobs(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"removed": removed}, nil
	default:
		return nil, errors.New("unknown tools action: " + action)
	}
}

func toolRepairRequest(args map[string]any) (coreapi.RepairRequest, error) {
	paths := stringListArg(args, "paths", "path", "inputs")
	if len(paths) == 0 {
		return coreapi.RepairRequest{}, errors.New("paths is required")
	}
	return coreapi.RepairRequest{
		Paths:    paths,
		Ops:      stringListArg(args, "ops", "op"),
		Conflict: stringArg(args, "conflict"),
	}, nil
}

func toolEnqueueRequest(args map[string]any, kind string) (coreapi.ToolEnqueueRequest, error) {
	inputs := stringListArg(args, "inputs", "input", "paths", "path")
	if len(inputs) == 0 {
		return coreapi.ToolEnqueueRequest{}, errors.New("inputs is required")
	}
	opts := coreapi.ToolOptions{
		Format:      strings.TrimSpace(stringArg(args, "format")),
		BitrateKbps: intArg(args, "bitrateKbps", 0),
		SampleRate:  intArg(args, "sampleRate", 0),
		Channels:    strings.TrimSpace(stringArg(args, "channels")),
		FadeInMs:    intArg(args, "fadeInMs", 0),
		FadeOutMs:   intArg(args, "fadeOutMs", 0),
		Track:       intArg(args, "track", 0),
		Title:       strings.TrimSpace(stringArg(args, "title")),
	}
	switch kind {
	case "convert":
		if opts.Format == "" {
			return coreapi.ToolEnqueueRequest{}, errors.New("format is required (mp3, m4a, flac, wav or ogg)")
		}
	case "trim":
		startMs, hasStart, err := toolClockArg(args, "startMs", "start")
		if err != nil {
			return coreapi.ToolEnqueueRequest{}, err
		}
		endMs, hasEnd, err := toolClockArg(args, "endMs", "end")
		if err != nil {
			return coreapi.ToolEnqueueRequest{}, err
		}
		if !hasStart || !hasEnd {
			return coreapi.ToolEnqueueRequest{}, errors.New("startMs/endMs or start/end (mm:ss.mmm) are required")
		}
		opts.StartMs = startMs
		opts.EndMs = endMs
	}
	return coreapi.ToolEnqueueRequest{
		Kind:      kind,
		Inputs:    inputs,
		OutputDir: strings.TrimSpace(stringArg(args, "outputDir")),
		Options:   opts,
	}, nil
}

func toolClockArg(args map[string]any, msKey, clockKey string) (int, bool, error) {
	if value, ok := numberArg(args, msKey); ok {
		if value < 0 {
			return 0, false, errors.New(msKey + " must not be negative")
		}
		return int(value), true, nil
	}
	text := strings.TrimSpace(stringArg(args, clockKey))
	if text == "" {
		return 0, false, nil
	}
	ms, ok := parseClockMs(text)
	if !ok {
		return 0, false, errors.New("invalid " + clockKey + ": use mm:ss.mmm")
	}
	return ms, true, nil
}

func (s *mcpServer) toolsEnqueue(ctx context.Context, args map[string]any, kind string) (any, error) {
	req, err := toolEnqueueRequest(args, kind)
	if err != nil {
		return nil, err
	}
	result, err := s.api.EnqueueTools(ctx, req)
	if err != nil {
		return nil, err
	}
	if !boolArg(args, "wait", false) || len(result.Jobs) == 0 {
		return result, nil
	}
	ids := make([]string, 0, len(result.Jobs))
	for _, job := range result.Jobs {
		ids = append(ids, job.ID)
	}
	final, waitErr := s.api.WaitToolJobs(ctx, ids, intArg(args, "timeoutSeconds", 600), nil)
	out := map[string]any{"queued": result, "final": final}
	if waitErr == errTimeout {
		out["timedOut"] = true
	} else if waitErr != nil {
		return nil, waitErr
	}
	return out, nil
}
