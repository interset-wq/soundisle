package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func exportMCPJob(id, status string, done int, items []coreapi.ExportItem) coreapi.ExportJob {
	return coreapi.ExportJob{
		ID:     id,
		Status: status,
		Options: coreapi.ExportOptions{
			Preset: "tf-card-mp3", PresetName: "通用 MP3", Format: "mp3", Lossy: true,
			BitrateKbps: 192, SampleRate: 44100, Channels: "stereo", TagVersion: "ID3v2.3",
			Layout: "flat", Universal: true,
		},
		Destination: `/tmp/mcp-out`,
		Items:       items,
		Summary: coreapi.ExportSummary{
			Requested: len(items), Resolved: len(items), Done: done, Pending: len(items) - done,
		},
		Progress: float64(done) / float64(maxTestInt(len(items), 1)),
	}
}

func maxTestInt(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func TestMCPExportPreviewAndBatchWaitOneCall(t *testing.T) {
	var previewBody map[string]any
	previewCalls := 0
	var createBody map[string]any
	createCalls := 0
	pollCalls := 0
	items := make([]coreapi.ExportItem, 22)
	for i := range items {
		items[i] = coreapi.ExportItem{
			Index: i + 1, Input: "query", Kind: "query", Status: "pending",
			OutputRel: "01 - Artist - Track.mp3",
		}
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports/preview":
			previewCalls++
			_ = json.NewDecoder(r.Body).Decode(&previewBody)
			job := exportMCPJob("exp_preview", coreapi.ExportStatusPlanned, 0, []coreapi.ExportItem{{
				Index: 1, Status: coreapi.ExportStatusPlanned, OutputRel: "01 - A - B.mp3",
				EstimatedBytes: 12345, Decision: "transcode", DecisionReason: "format ogg -> mp3",
			}})
			job.DryRun = true
			job.Status = coreapi.ExportStatusPlanned
			job.EstimatedBytes = 12345
			_ = json.NewEncoder(w).Encode(job)
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports":
			createCalls++
			_ = json.NewDecoder(r.Body).Decode(&createBody)
			_ = json.NewEncoder(w).Encode(exportMCPJob("exp_wait", coreapi.ExportStatusQueued, 0, items))
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports/exp_wait":
			pollCalls++
			if pollCalls == 1 {
				running := exportMCPJob("exp_wait", coreapi.ExportStatusRunning, 10, items)
				running.Progress = 0.45
				_ = json.NewEncoder(w).Encode(running)
				return
			}
			for i := range items {
				items[i].Status = coreapi.ExportStatusDone
				items[i].OutputBytes = 1000
				items[i].Decision = "transcode"
			}
			done := exportMCPJob("exp_wait", coreapi.ExportStatusDone, 22, items)
			done.Progress = 1
			done.EstimatedBytes = 30000
			done.ActualBytes = 22000
			done.PlaylistPath = "/tmp/mcp-out/soundisle-export.m3u8"
			done.ManifestPath = "/tmp/mcp-out/soundisle-export-manifest.json"
			_ = json.NewEncoder(w).Encode(done)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}

	out, err := srv.callTool(context.Background(), "export", map[string]any{
		"action": "preview", "preset": "tf-card-mp3", "to": "/tmp/mcp-out", "bitrate": 192,
		"queries": []any{"many"}, "wait": true, "dryRun": true,
	})
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	preview := out.(map[string]any)
	if preview["dryRun"] != true || preview["status"] != "planned" {
		t.Fatalf("preview payload = %+v", preview)
	}
	if previewCalls != 1 || previewBody["preset"] != "tf-card-mp3" || previewBody["to"] != "/tmp/mcp-out" ||
		num(previewBody["bitrate"]) != 192 || previewBody["dryRun"] != true {
		t.Fatalf("preview calls=%d body=%+v", previewCalls, previewBody)
	}

	queries := make([]any, 22)
	for i := range queries {
		queries[i] = "track"
	}
	out, err = srv.callTool(context.Background(), "export", map[string]any{
		"action": "create", "preset": "tf-card-mp3", "bitrate": 192, "to": "/tmp/mcp-out",
		"queries": queries, "wait": true, "timeoutSeconds": 30,
	})
	if err != nil {
		t.Fatalf("wait export: %v", err)
	}
	payload := out.(map[string]any)
	if payload["id"] != "exp_wait" || payload["status"] != "done" {
		t.Fatalf("wait payload = %+v", payload)
	}
	summary := payload["summary"].(map[string]any)
	if num(summary["done"]) != 22 || num(summary["requested"]) != 22 {
		t.Fatalf("summary = %+v", summary)
	}
	if got := len(payload["items"].([]any)); got != 22 {
		t.Fatalf("items = %d, want 22", got)
	}
	if createCalls != 1 || pollCalls < 2 {
		t.Fatalf("createCalls=%d pollCalls=%d, want one create and local polling", createCalls, pollCalls)
	}
	if createBody["wait"] != false || createBody["preset"] != "tf-card-mp3" || createBody["to"] != "/tmp/mcp-out" ||
		num(createBody["bitrate"]) != 192 {
		t.Fatalf("create body = %+v", createBody)
	}
	if got := len(createBody["queries"].([]any)); got != 22 {
		t.Fatalf("create queries = %d, want 22", got)
	}
}

func TestMCPExportStructuredErrorAndManageActions(t *testing.T) {
	paths := []string{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		paths = append(paths, r.Method+" "+r.URL.Path)
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports":
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusInsufficientStorage)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"error": map[string]any{
					"code": "insufficient_space", "message": "insufficient free space",
					"hint": "Free space or choose another folder", "nextAction": "Retry with more space",
				},
				"details": map[string]any{"plan": map[string]any{"blocked": true, "estimatedBytes": 1000}},
			})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports":
			_ = json.NewEncoder(w).Encode(map[string]any{"jobs": []coreapi.ExportJob{exportMCPJob("exp_1", coreapi.ExportStatusDone, 1, nil)}, "total": 1})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports/presets":
			_ = json.NewEncoder(w).Encode(map[string]any{"presets": []coreapi.ExportPreset{{ID: "tf-card-mp3", Name: "通用 MP3", Format: "mp3", Available: true}}, "total": 1})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports/exp_1":
			_ = json.NewEncoder(w).Encode(exportMCPJob("exp_1", coreapi.ExportStatusDone, 1, nil))
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports/exp_1/cancel":
			_ = json.NewEncoder(w).Encode(exportMCPJob("exp_1", coreapi.ExportStatusCanceled, 0, nil))
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports/exp_1/retry":
			_ = json.NewEncoder(w).Encode(exportMCPJob("exp_1", coreapi.ExportStatusQueued, 0, nil))
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}

	_, err := srv.callTool(context.Background(), "export", map[string]any{
		"preset": "tf-card-mp3", "to": "/tmp/out", "queries": []any{"a"},
	})
	var te *toolError
	if !errors.As(err, &te) || te.Code != "insufficient_space" || te.Hint == "" || te.Details == nil {
		t.Fatalf("error = %#v, want structured insufficient_space", err)
	}
	structured := mcpToolError(err)
	if structured["error"].(map[string]any)["code"] != "insufficient_space" ||
		structured["error"].(map[string]any)["nextAction"] == "" {
		t.Fatalf("structured error = %+v", structured)
	}
	if _, ok := structured["details"].(map[string]any)["plan"]; !ok {
		t.Fatalf("details missing plan: %+v", structured)
	}

	list, err := srv.callTool(context.Background(), "export", map[string]any{"action": "list"})
	if err != nil || num(list.(map[string]any)["total"]) != 1 {
		t.Fatalf("list = %+v err=%v", list, err)
	}
	presets, err := srv.callTool(context.Background(), "export", map[string]any{"action": "presets"})
	if err != nil || num(presets.(map[string]any)["total"]) != 1 {
		t.Fatalf("presets = %+v err=%v", presets, err)
	}
	status, err := srv.callTool(context.Background(), "export", map[string]any{"action": "status", "id": "exp_1"})
	if err != nil || status.(map[string]any)["id"] != "exp_1" {
		t.Fatalf("status = %+v err=%v", status, err)
	}
	canceled, err := srv.callTool(context.Background(), "export", map[string]any{"action": "cancel", "id": "exp_1"})
	if err != nil || canceled.(map[string]any)["status"] != coreapi.ExportStatusCanceled {
		t.Fatalf("cancel = %+v err=%v", canceled, err)
	}
	retried, err := srv.callTool(context.Background(), "export", map[string]any{"action": "retry", "id": "exp_1"})
	if err != nil || retried.(map[string]any)["status"] != coreapi.ExportStatusQueued {
		t.Fatalf("retry = %+v err=%v", retried, err)
	}
	joined := strings.Join(paths, " | ")
	for _, want := range []string{"POST /api/v1/exports", "GET /api/v1/exports", "GET /api/v1/exports/presets",
		"GET /api/v1/exports/exp_1", "POST /api/v1/exports/exp_1/cancel", "POST /api/v1/exports/exp_1/retry"} {
		if !strings.Contains(joined, want) {
			t.Fatalf("missing request %q in %s", want, joined)
		}
	}
	if _, err := srv.callTool(context.Background(), "export", map[string]any{"action": "status"}); err == nil {
		t.Fatal("status without id must fail")
	}
}
