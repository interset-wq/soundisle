package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

type ExportJobsResponse struct {
	Jobs  []coreapi.ExportJob `json:"jobs"`
	Total int                 `json:"total"`
}

type ExportPresetsResponse struct {
	Presets []coreapi.ExportPreset `json:"presets"`
	Total   int                    `json:"total"`
}

func (a *API) ExportJobs(ctx context.Context) ([]coreapi.ExportJob, error) {
	var out ExportJobsResponse
	if err := a.client.getJSON(ctx, "/api/v1/exports", nil, &out); err != nil {
		return nil, err
	}
	if out.Jobs == nil {
		out.Jobs = []coreapi.ExportJob{}
	}
	return out.Jobs, nil
}

func (a *API) ExportPresets(ctx context.Context, refresh bool) ([]coreapi.ExportPreset, error) {
	values := url.Values{}
	if refresh {
		values.Set("refresh", "1")
	}
	var out ExportPresetsResponse
	if err := a.client.getJSON(ctx, "/api/v1/exports/presets", values, &out); err != nil {
		return nil, err
	}
	if out.Presets == nil {
		out.Presets = []coreapi.ExportPreset{}
	}
	return out.Presets, nil
}

func (a *API) ExportJob(ctx context.Context, id string) (coreapi.ExportJob, error) {
	var out coreapi.ExportJob
	err := a.client.getJSON(ctx, "/api/v1/exports/"+url.PathEscape(id), nil, &out)
	return out, err
}

func (a *API) CreateExport(ctx context.Context, body map[string]any) (coreapi.ExportJob, error) {
	var out coreapi.ExportJob
	err := a.client.postJSON(ctx, "/api/v1/exports", body, &out)
	return out, err
}

func (a *API) PreviewExport(ctx context.Context, body map[string]any) (coreapi.ExportJob, error) {
	var out coreapi.ExportJob
	err := a.client.postJSON(ctx, "/api/v1/exports/preview", body, &out)
	return out, err
}

func (a *API) CancelExport(ctx context.Context, id string) (coreapi.ExportJob, error) {
	var out coreapi.ExportJob
	err := a.client.postJSON(ctx, "/api/v1/exports/"+url.PathEscape(id)+"/cancel", map[string]any{}, &out)
	return out, err
}

func (a *API) RetryExport(ctx context.Context, id string) (coreapi.ExportJob, error) {
	var out coreapi.ExportJob
	err := a.client.postJSON(ctx, "/api/v1/exports/"+url.PathEscape(id)+"/retry", map[string]any{}, &out)
	return out, err
}

func (a *API) SaveExportPreset(ctx context.Context, preset coreapi.ExportPreset) (coreapi.ExportPreset, error) {
	var out coreapi.ExportPreset
	err := a.client.postJSON(ctx, "/api/v1/exports/presets", preset, &out)
	return out, err
}

func (a *API) DeleteExportPreset(ctx context.Context, id string) error {
	return a.client.sendJSON(ctx, http.MethodDelete, "/api/v1/exports/presets/"+url.PathEscape(id), nil, nil, nil)
}

// decodeExportJobMap converts a typed job into the generic map shape the MCP
// server returns as structuredContent without dropping fields.
func decodeExportJobMap(job coreapi.ExportJob) map[string]any {
	raw, err := json.Marshal(job)
	if err != nil {
		return map[string]any{"id": job.ID, "status": job.Status}
	}
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		return map[string]any{"id": job.ID, "status": job.Status}
	}
	return out
}
