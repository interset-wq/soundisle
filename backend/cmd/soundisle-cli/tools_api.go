package main

import (
	"context"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// ToolJobsResponse mirrors GET /api/v1/tools/jobs.
type ToolJobsResponse struct {
	Jobs []coreapi.ToolJob `json:"jobs"`
}

// ToolCapabilities probes (or reads the cached) ffmpeg capabilities.
func (a *API) ToolCapabilities(ctx context.Context, refresh bool) (coreapi.ToolCapabilities, error) {
	values := url.Values{}
	if refresh {
		values.Set("refresh", "1")
	}
	var out coreapi.ToolCapabilities
	err := a.client.getJSON(ctx, "/api/v1/tools/capabilities", values, &out)
	return out, err
}

// InspectToolMedia reads duration, title and audio tracks for one input file.
func (a *API) InspectToolMedia(ctx context.Context, path string) (coreapi.ToolMediaInfo, error) {
	var out coreapi.ToolMediaInfo
	err := a.client.postJSON(ctx, "/api/v1/tools/inspect", map[string]any{"path": path}, &out)
	return out, err
}

// ToolJobs lists queued, running and finished media jobs newest first.
func (a *API) ToolJobs(ctx context.Context) (ToolJobsResponse, error) {
	var out ToolJobsResponse
	err := a.client.getJSON(ctx, "/api/v1/tools/jobs", nil, &out)
	return out, err
}

// EnqueueTools creates one job per accepted input.
func (a *API) EnqueueTools(ctx context.Context, req coreapi.ToolEnqueueRequest) (coreapi.ToolEnqueueResult, error) {
	var out coreapi.ToolEnqueueResult
	err := a.client.postJSON(ctx, "/api/v1/tools/jobs", req, &out)
	return out, err
}

func toolJobPath(id string) string {
	return "/api/v1/tools/jobs/" + url.PathEscape(id)
}

// CancelToolJob cancels a running job or removes a queued one.
func (a *API) CancelToolJob(ctx context.Context, id string) (coreapi.ToolJob, error) {
	var out coreapi.ToolJob
	err := a.client.sendJSON(ctx, http.MethodPost, toolJobPath(id)+"/cancel", nil, nil, &out)
	return out, err
}

// RetryToolJob re-queues a failed or canceled job with its original options.
func (a *API) RetryToolJob(ctx context.Context, id string) (coreapi.ToolJob, error) {
	var out coreapi.ToolJob
	err := a.client.sendJSON(ctx, http.MethodPost, toolJobPath(id)+"/retry", nil, nil, &out)
	return out, err
}

// RemoveToolJob drops a job record without touching files on disk.
func (a *API) RemoveToolJob(ctx context.Context, id string) error {
	return a.client.sendJSON(ctx, http.MethodDelete, toolJobPath(id), nil, nil, nil)
}

// ClearFinishedToolJobs removes done, failed and canceled jobs.
func (a *API) ClearFinishedToolJobs(ctx context.Context) (int, error) {
	var out struct {
		Removed int `json:"removed"`
	}
	err := a.client.postJSON(ctx, "/api/v1/tools/jobs/clear", nil, &out)
	return out.Removed, err
}

// ToolRepairPreview plans renames, .lrc rewrites and local_meta corrections
// without writing anything.
func (a *API) ToolRepairPreview(ctx context.Context, req coreapi.RepairRequest) (coreapi.RepairPlan, error) {
	var out coreapi.RepairPlan
	err := a.client.postJSON(ctx, "/api/v1/tools/repair/preview", req, &out)
	return out, err
}

// ToolRepairApply applies the planned repair and returns the rollback record.
func (a *API) ToolRepairApply(ctx context.Context, req coreapi.RepairRequest) (coreapi.ToolRepairRecord, coreapi.RepairPlan, error) {
	var out struct {
		Record coreapi.ToolRepairRecord `json:"record"`
		Plan   coreapi.RepairPlan       `json:"plan"`
	}
	err := a.client.postJSON(ctx, "/api/v1/tools/repair/apply", req, &out)
	return out.Record, out.Plan, err
}

// ToolRepairRecords lists applied repair batches newest first.
func (a *API) ToolRepairRecords(ctx context.Context) ([]coreapi.ToolRepairRecord, error) {
	var out struct {
		Records []coreapi.ToolRepairRecord `json:"records"`
	}
	err := a.client.getJSON(ctx, "/api/v1/tools/repairs", nil, &out)
	return out.Records, err
}

// ToolRepairRollback reverses one applied repair record.
func (a *API) ToolRepairRollback(ctx context.Context, id string) (coreapi.ToolRepairRecord, error) {
	var out struct {
		Record coreapi.ToolRepairRecord `json:"record"`
	}
	err := a.client.postJSON(ctx, "/api/v1/tools/repairs/"+url.PathEscape(id)+"/rollback", nil, &out)
	return out.Record, err
}

// WaitToolJobs blocks until every requested job reaches a terminal state or the
// timeout expires. With no ids it waits until the queue is empty.
func (a *API) WaitToolJobs(ctx context.Context, ids []string, timeout int, progress func(ToolJobsResponse)) (ToolJobsResponse, error) {
	if timeout <= 0 {
		timeout = 600
	}
	deadline := time.Now().Add(time.Duration(timeout) * time.Second)
	wanted := map[string]bool{}
	for _, id := range ids {
		wanted[id] = true
	}
	for {
		out, err := a.ToolJobs(ctx)
		if err != nil {
			return out, err
		}
		if progress != nil {
			progress(out)
		}
		pending := false
		for _, job := range out.Jobs {
			if len(wanted) > 0 && !wanted[job.ID] {
				continue
			}
			switch job.Status {
			case coreapi.ToolStatusDone, coreapi.ToolStatusFailed, coreapi.ToolStatusCanceled:
			default:
				pending = true
			}
		}
		if !pending {
			return out, nil
		}
		if time.Now().After(deadline) {
			return out, errTimeout
		}
		select {
		case <-ctx.Done():
			return out, ctx.Err()
		case <-time.After(500 * time.Millisecond):
		}
	}
}

// parseClockMs parses mm:ss.mmm (or plain seconds) into milliseconds.
func parseClockMs(text string) (int, bool) {
	value := strings.TrimSpace(text)
	if len(value) == 0 {
		return 0, false
	}
	minutes := 0
	secondsText := value
	if idx := lastColon(value); idx >= 0 {
		parsedMinutes, err := strconv.Atoi(value[:idx])
		if err != nil || parsedMinutes < 0 {
			return 0, false
		}
		minutes = parsedMinutes
		secondsText = value[idx+1:]
	}
	seconds, err := strconv.ParseFloat(secondsText, 64)
	if err != nil || seconds < 0 {
		return 0, false
	}
	total := seconds*1000 + float64(minutes)*60000
	return int(total + 0.5), true
}

func lastColon(value string) int {
	for i := len(value) - 1; i >= 0; i-- {
		if value[i] == ':' {
			return i
		}
	}
	return -1
}
