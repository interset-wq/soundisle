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
		if r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/v1/actions/download" {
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
		if r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/v1/actions/download" {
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

func TestCLIDownloadQualityPolicyForwardedAndReported(t *testing.T) {
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/v1/actions/download" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode action body: %v", err)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{"requested": 1, "resolved": 1, "failed": 0, "queued": 1, "done": 1},
			"items":   []map[string]any{{"input": "hit", "kind": "query", "status": "resolved"}},
			"tasks": []coreapi.DownloadTask{{
				ID: "dl_1", Status: "done", Path: "/music/hit.mp3",
				Profile: "high", RequestedFormat: "mp3", ChosenTier: "high",
				ChosenTierLabel: "高品质", SourceFormat: "mp3", OutputFormat: "mp3",
				Upgraded: true, QualityReason: "selected direct compatible tier",
			}},
			"timedOut": false,
		})
	}))
	defer server.Close()

	code, stdout, stderr := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"download", "hit", "--profile", "high", "--format", "mp3",
		"--tier", "high", "--bitrate", "192", "--min-bitrate", "128",
		"--prefer-lossless", "--wait",
	})
	if code != 0 {
		t.Fatalf("exit code = %d stderr=%s stdout=%s", code, stderr, stdout)
	}
	if body["profile"] != "high" || body["format"] != "mp3" || body["tier"] != "high" {
		t.Fatalf("body quality fields = %+v", body)
	}
	if num(body["bitrate"]) != 192 || num(body["minBitrate"]) != 128 || body["preferLossless"] != true {
		t.Fatalf("body quality options = %+v", body)
	}
	var out struct {
		Tasks []coreapi.DownloadTask `json:"tasks"`
	}
	if err := json.Unmarshal([]byte(stdout), &out); err != nil {
		t.Fatalf("parse output: %v\n%s", err, stdout)
	}
	if len(out.Tasks) != 1 {
		t.Fatalf("tasks = %+v", out.Tasks)
	}
	task := out.Tasks[0]
	if task.Profile != "high" || task.RequestedFormat != "mp3" || task.ChosenTier != "high" ||
		task.SourceFormat != "mp3" || task.OutputFormat != "mp3" || !task.Upgraded ||
		task.QualityReason == "" {
		t.Fatalf("task quality report = %+v", task)
	}
}

func TestCLISettingsQualityFieldsForwarded(t *testing.T) {
	var saved coreapi.Settings
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/settings":
			_ = json.NewEncoder(w).Encode(coreapi.Settings{
				DownloadDir: "/music", PreferredQuality: "best",
				DownloadProfile: "best", PlaybackQuality: "best", ThemeMode: "dark",
			})
		case r.Method == http.MethodPut && r.URL.Path == "/api/v1/settings":
			if err := json.NewDecoder(r.Body).Decode(&saved); err != nil {
				t.Errorf("decode settings: %v", err)
			}
			_ = json.NewEncoder(w).Encode(saved)
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	code, stdout, stderr := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"settings", "--download-profile", "high", "--preferred-format", "mp3",
		"--playback-quality", "standard",
	})
	if code != 0 {
		t.Fatalf("exit code = %d stderr=%s stdout=%s", code, stderr, stdout)
	}
	if saved.DownloadProfile != "high" || saved.PreferredFormat != "mp3" || saved.PlaybackQuality != "standard" {
		t.Fatalf("saved settings = %+v", saved)
	}
	if saved.DownloadDir != "/music" || saved.ThemeMode != "dark" {
		t.Fatalf("unsupplied settings were not preserved: %+v", saved)
	}
}

func TestCLIDownloadSongsJSONReadsFile(t *testing.T) {
	actionCalls := 0
	var downloaded int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/v1/actions/download" {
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
