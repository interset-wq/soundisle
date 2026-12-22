package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func captureRun(t *testing.T, args []string) (int, string, string) {
	t.Helper()
	oldOut, oldErr := os.Stdout, os.Stderr
	outR, outW, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	errR, errW, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	os.Stdout, os.Stderr = outW, errW
	code := run(args)
	_ = outW.Close()
	_ = errW.Close()
	os.Stdout, os.Stderr = oldOut, oldErr
	outBytes, _ := io.ReadAll(outR)
	errBytes, _ := io.ReadAll(errR)
	_ = outR.Close()
	_ = errR.Close()
	return code, string(outBytes), string(errBytes)
}

func TestCLIDownloadDryRunBatchPartialResolution(t *testing.T) {
	actionCalls := 0
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/actions/download" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		actionCalls++
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode action body: %v", err)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{"requested": 2, "resolved": 1, "failed": 1, "duplicates": 0, "queued": 0, "skipped": 0},
			"items": []map[string]any{
				{"input": "hit", "kind": "query", "status": "resolved", "ref": "qq:1"},
				{"input": "miss", "kind": "query", "status": "failed", "code": "no_match", "error": "no match for \"miss\""},
			},
			"songs": []model.Song{{
				ID: "1", Source: "qq", Name: "hit", Artist: "Artist",
				Extra: map[string]string{"k": "v"},
			}},
			"dryRun": true,
		})
	}))
	defer server.Close()

	code, stdout, _ := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"download", "hit", "miss", "--dry-run",
	})
	if code != 1 {
		t.Fatalf("exit code = %d, want 1 for partial batch failure", code)
	}
	if actionCalls != 1 {
		t.Fatalf("action calls = %d, want a single batch call", actionCalls)
	}
	queries, _ := body["queries"].([]any)
	if len(queries) != 2 || queries[0] != "hit" || queries[1] != "miss" {
		t.Fatalf("body queries = %#v", body["queries"])
	}
	if body["dryRun"] != true || body["continueOnError"] != true {
		t.Fatalf("body = %+v", body)
	}
	var result struct {
		DryRun  bool             `json:"dryRun"`
		Total   int              `json:"total"`
		Songs   []model.Song     `json:"songs"`
		Failed  []map[string]any `json:"failed"`
		Summary map[string]any   `json:"summary"`
	}
	if err := json.Unmarshal([]byte(stdout), &result); err != nil {
		t.Fatalf("parse dry-run JSON: %v\n%s", err, stdout)
	}
	if !result.DryRun || result.Total != 1 || len(result.Songs) != 1 || result.Songs[0].Extra["k"] != "v" {
		t.Fatalf("dry-run result = %+v", result)
	}
	if len(result.Failed) != 1 || result.Failed[0]["query"] != "miss" || result.Failed[0]["code"] != "no_match" {
		t.Fatalf("failed = %+v", result.Failed)
	}
}

func TestCLIDownloadBatchPartialFailureContinues(t *testing.T) {
	actionCalls := 0
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/actions/download" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		actionCalls++
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode action body: %v", err)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{
				"requested": 2, "resolved": 1, "failed": 1, "queued": 1,
				"skipped": 0, "done": 1, "failedTasks": 0, "timedOut": false,
			},
			"items": []map[string]any{
				{"input": "hit", "kind": "query", "status": "resolved"},
				{"input": "miss", "kind": "query", "status": "failed", "code": "no_match", "error": "no match for \"miss\""},
			},
			"tasks": []coreapi.DownloadTask{{
				ID: "dl_1", Status: "done", Path: "/music/hit.mp3",
			}},
			"timedOut": false,
		})
	}))
	defer server.Close()

	code, _, _ := captureRun(t, []string{
		"--core", server.URL, "--token", "token",
		"download", "hit", "miss", "--wait",
	})
	if code != 1 {
		t.Fatalf("exit code = %d, want 1 because one query failed", code)
	}
	if actionCalls != 1 {
		t.Fatalf("action calls = %d, want 1", actionCalls)
	}
	queries, _ := body["queries"].([]any)
	if len(queries) != 2 || queries[0] != "hit" || queries[1] != "miss" {
		t.Fatalf("body queries = %#v", body["queries"])
	}
	if body["wait"] != true {
		t.Fatalf("body wait = %v", body["wait"])
	}
}

func TestCLIDownloadSongsJSONReadsFile(t *testing.T) {
	actionCalls := 0
	var downloaded int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/actions/download" {
			http.NotFound(w, r)
			return
		}
		actionCalls++
		var body struct {
			Songs []model.Song `json:"songs"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		downloaded = len(body.Songs)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{"requested": 2, "resolved": 2, "failed": 0, "queued": 2, "skipped": 0},
			"items":   []map[string]any{{"status": "resolved"}, {"status": "resolved"}},
			"tasks": []coreapi.DownloadTask{
				{ID: "dl_1", Status: "waiting"}, {ID: "dl_2", Status: "waiting"},
			},
			"timedOut": false,
		})
	}))
	defer server.Close()

	path := t.TempDir() + "/songs.json"
	data := `{"results":[{"id":"1","source":"qq","name":"a","artist":"x"},{"id":"2","source":"qq","name":"b","artist":"y"}]}`
	if err := os.WriteFile(path, []byte(data), 0o644); err != nil {
		t.Fatal(err)
	}
	code, stdout, _ := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"download", "--songs-json", path,
	})
	if code != 0 {
		t.Fatalf("exit code = %d stdout=%s", code, stdout)
	}
	if actionCalls != 1 || downloaded != 2 {
		t.Fatalf("actionCalls=%d downloaded=%d, want 1 and 2", actionCalls, downloaded)
	}
	var out struct {
		Tasks   []coreapi.DownloadTask `json:"tasks"`
		Summary map[string]any         `json:"summary"`
	}
	if err := json.Unmarshal([]byte(stdout), &out); err != nil {
		t.Fatalf("parse output: %v\n%s", err, stdout)
	}
	if len(out.Tasks) != 2 || strings.TrimSpace(stdout) == "" {
		t.Fatalf("output = %+v", out)
	}
}
