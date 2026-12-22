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
	searches := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/search" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		searches++
		q := r.URL.Query().Get("q")
		if q == "miss" {
			_ = json.NewEncoder(w).Encode(SearchResponse{})
			return
		}
		_ = json.NewEncoder(w).Encode(SearchResponse{Results: []model.Song{{
			ID: "1", Source: "qq", Name: "hit", Artist: "Artist", Extra: map[string]string{"k": "v"},
		}}, Total: 1})
	}))
	defer server.Close()

	code, stdout, _ := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"download", "hit", "miss", "--dry-run",
	})
	if code != 1 {
		t.Fatalf("exit code = %d, want 1 for partial batch failure", code)
	}
	if searches != 2 {
		t.Fatalf("searches = %d, want 2 (one per query, no loop by caller)", searches)
	}
	var result struct {
		DryRun bool                `json:"dryRun"`
		Total  int                 `json:"total"`
		Songs  []model.Song        `json:"songs"`
		Failed []map[string]string `json:"failed"`
	}
	if err := json.Unmarshal([]byte(stdout), &result); err != nil {
		t.Fatalf("parse dry-run JSON: %v\n%s", err, stdout)
	}
	if !result.DryRun || result.Total != 1 || len(result.Songs) != 1 || result.Songs[0].Extra["k"] != "v" {
		t.Fatalf("dry-run result = %+v", result)
	}
	if len(result.Failed) != 1 || result.Failed[0]["query"] != "miss" {
		t.Fatalf("failed = %+v", result.Failed)
	}
}

func TestCLIDownloadBatchPartialFailureContinues(t *testing.T) {
	var downloaded []model.Song
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/settings":
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
		case "/api/search":
			q := r.URL.Query().Get("q")
			if q == "miss" {
				_ = json.NewEncoder(w).Encode(SearchResponse{})
				return
			}
			_ = json.NewEncoder(w).Encode(SearchResponse{Results: []model.Song{{
				ID: "1", Source: "qq", Name: "hit", Artist: "Artist",
			}}})
		case "/api/download":
			var body struct {
				Songs []model.Song `json:"songs"`
			}
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode download: %v", err)
			}
			downloaded = body.Songs
			_ = json.NewEncoder(w).Encode(DownloadResponse{
				Tasks: []coreapi.DownloadTask{{ID: "dl_1", Status: "waiting"}}, Total: len(body.Songs),
			})
		case "/api/downloads":
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{{
				ID: "dl_1", Status: "done", Path: "/music/hit.mp3",
			}}})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	code, _, _ := captureRun(t, []string{
		"--core", server.URL, "--token", "token",
		"download", "hit", "miss", "--wait",
	})
	if code != 1 {
		t.Fatalf("exit code = %d, want 1 because one query failed", code)
	}
	if len(downloaded) != 1 || downloaded[0].Name != "hit" {
		t.Fatalf("downloaded songs = %+v; the matched query must still download", downloaded)
	}
}

func TestCLIDownloadSongsJSONReadsFile(t *testing.T) {
	downloaded := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/settings":
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
		case "/api/download":
			var body struct {
				Songs []model.Song `json:"songs"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			downloaded = len(body.Songs)
			_ = json.NewEncoder(w).Encode(DownloadResponse{
				Tasks: []coreapi.DownloadTask{{ID: "dl_1", Status: "waiting"}}, Total: len(body.Songs),
			})
		default:
			http.NotFound(w, r)
		}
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
	if downloaded != 2 {
		t.Fatalf("downloaded = %d, want 2 songs parsed from the JSON wrapper", downloaded)
	}
	if strings.TrimSpace(stdout) == "" {
		t.Fatal("expected JSON output")
	}
}
