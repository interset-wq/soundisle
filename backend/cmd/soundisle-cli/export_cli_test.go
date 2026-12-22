package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func exportTestJob(status string) coreapi.ExportJob {
	return coreapi.ExportJob{
		ID:     "exp_cli_1",
		Status: status,
		Options: coreapi.ExportOptions{
			Preset: "tf-card-mp3", PresetName: "通用 MP3", Format: "mp3", Lossy: true,
			BitrateKbps: 192, SampleRate: 44100, Channels: "stereo", TagVersion: "ID3v2.3",
			Layout: "flat", Universal: true,
		},
		Destination: `/tmp/out`,
		Summary:     coreapi.ExportSummary{Requested: 1, Resolved: 1, Done: 1},
		Items: []coreapi.ExportItem{{
			Index: 1, Input: "周杰伦 晴天", Kind: "query", Status: coreapi.ExportStatusDone,
			Decision: "transcode", DecisionReason: "format ogg -> mp3",
			SourceFormat: "ogg", TargetFormat: "mp3",
			OutputRel: "01 - 周杰伦 - 晴天.mp3", OutputPath: `/tmp/out/01 - 周杰伦 - 晴天.mp3`,
			OutputBytes: 123456, EstimatedBytes: 140000, LyricsRel: "01 - 周杰伦 - 晴天.lrc",
		}},
		EstimatedBytes: 150000, ActualBytes: 130000,
		FreeSpaceKnown: true, FreeSpaceBytes: 1 << 30, SufficientSpace: true,
		ManifestRel: "soundisle-export-manifest.json", PlaylistRel: "soundisle-export.m3u8",
		Warnings: []string{"1 local file will be transcoded"},
	}
}

func TestCLIExportBatchFlagsSingleCall(t *testing.T) {
	calls := 0
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		if r.URL.Path != "/api/v1/exports" || r.Method != http.MethodPost {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		calls++
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode export body: %v", err)
		}
		_ = json.NewEncoder(w).Encode(exportTestJob(coreapi.ExportStatusDone))
	}))
	defer server.Close()

	code, stdout, stderr := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"export", "--target", "tf-card-mp3", "--to", `D:\Music`, "--bitrate", "192",
		"--name", "TF 卡", "--layout", "artist_album", "--filename-template", "{index} - {title}",
		"--playlist", "pl_local", "--playlist", "我的收藏",
		"--online-playlist", "qq:pl_online", "--toplist", "netease:top_1", "--album", "kugou:al_1",
		"--download-id", "dl_1", "--downloads", "--queue", "--history", "--history-limit", "20",
		"--library", "--library-query", "周杰伦", "--local-path", `D:\a.flac`,
		"--m3u", `D:\list.m3u8`, "--m3u-content", "#EXTM3U\nD:\\a.flac", "--url", "https://music.163.com/song?id=1",
		"--text", "周杰伦 - 晴天\n林俊杰 - 江南", "--source", "qq,netease", "--quality", "any", "--limit", "5",
		"--embed-cover=false", "--sidecar-lyrics=false", "--playlist-file=false", "--ascii",
		"--wait", "--timeout", "90", "--continue-on-error=false", "--idempotency-key", "export-key",
		"周杰伦 晴天", "林俊杰 江南",
	})
	if code != 0 {
		t.Fatalf("exit code = %d stderr=%s stdout=%s", code, stderr, stdout)
	}
	if calls != 1 {
		t.Fatalf("export calls = %d, want 1", calls)
	}
	wantStrings := map[string]string{
		"preset": "tf-card-mp3", "to": `D:\Music`, "name": "TF 卡", "layout": "artist_album",
		"filenameTemplate": "{index} - {title}", "libraryQuery": "周杰伦", "m3uContent": "#EXTM3U\nD:\\a.flac",
		"text": "周杰伦 - 晴天\n林俊杰 - 江南", "quality": "any", "idempotencyKey": "export-key",
	}
	for key, want := range wantStrings {
		if body[key] != want {
			t.Fatalf("body[%s] = %#v, want %q (body=%+v)", key, body[key], want, body)
		}
	}
	if body["wait"] != true || num(body["bitrate"]) != 192 || num(body["timeoutSeconds"]) != 90 ||
		num(body["limit"]) != 5 || num(body["historyLimit"]) != 20 {
		t.Fatalf("body numeric/flag fields = %+v", body)
	}
	if body["embedCover"] != false || body["sidecarLyrics"] != false || body["playlistFile"] != false ||
		body["asciiFilenames"] != true || body["continueOnError"] != false ||
		body["downloads"] != true || body["queue"] != true || body["history"] != true || body["library"] != true {
		t.Fatalf("body booleans = %+v", body)
	}
	// 25+ items in one selector batch are sent in one call.
	queries, _ := body["queries"].([]any)
	if len(queries) != 2 || queries[0] != "周杰伦 晴天" || queries[1] != "林俊杰 江南" {
		t.Fatalf("queries = %#v", body["queries"])
	}
	for _, key := range []string{"playlists", "downloadIds", "localPaths", "m3uPaths", "urls", "sources"} {
		list, _ := body[key].([]any)
		if len(list) == 0 {
			t.Fatalf("body[%s] missing: %+v", key, body)
		}
	}
	playlists := body["playlists"].([]any)
	if len(playlists) != 2 || playlists[0] != "pl_local" || playlists[1] != "我的收藏" {
		t.Fatalf("playlists = %#v", playlists)
	}
	online := body["onlinePlaylists"].([]any)
	if len(online) != 1 || online[0].(map[string]any)["source"] != "qq" || online[0].(map[string]any)["id"] != "pl_online" {
		t.Fatalf("onlinePlaylists = %#v", body["onlinePlaylists"])
	}
	var out coreapi.ExportJob
	if err := json.Unmarshal([]byte(stdout), &out); err != nil {
		t.Fatalf("parse CLI JSON: %v\n%s", err, stdout)
	}
	if out.ID != "exp_cli_1" || out.Status != coreapi.ExportStatusDone || out.Summary.Done != 1 ||
		len(out.Items) != 1 || out.Items[0].OutputRel != "01 - 周杰伦 - 晴天.mp3" {
		t.Fatalf("CLI output = %+v", out)
	}
}

func TestCLIExportDryRunPreviewAndPartialExit(t *testing.T) {
	var previewBody map[string]any
	previewCalls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		switch r.URL.Path {
		case "/api/v1/exports/preview":
			previewCalls++
			_ = json.NewDecoder(r.Body).Decode(&previewBody)
			job := exportTestJob(coreapi.ExportStatusPlanned)
			job.DryRun = true
			job.Blocked = true
			job.Warnings = []string{"insufficient space: estimated 1.0 MiB, free 10 KiB"}
			_ = json.NewEncoder(w).Encode(job)
		case "/api/v1/exports":
			job := exportTestJob(coreapi.ExportStatusPartial)
			job.Summary.Done = 1
			job.Summary.Failed = 1
			job.Items = append(job.Items, coreapi.ExportItem{
				Index: 2, Input: "missing", Kind: "query", Status: coreapi.ExportStatusFailed,
				Code: "no_match", Error: "no match",
			})
			_ = json.NewEncoder(w).Encode(job)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	code, stdout, stderr := captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"export", "--preset", "tf-card-mp3", "--bitrate", "192", "--to", `/tmp/out`,
		"--songs-json", `[{"id":"1","source":"qq","name":"A","artist":"B"}]`,
		"--dry-run",
	})
	if code != 0 {
		t.Fatalf("dry-run code = %d stderr=%s", code, stderr)
	}
	if previewCalls != 1 || previewBody["dryRun"] != true || previewBody["preset"] != "tf-card-mp3" || previewBody["to"] != `/tmp/out` {
		t.Fatalf("preview calls=%d body=%+v", previewCalls, previewBody)
	}
	var plan coreapi.ExportJob
	if err := json.Unmarshal([]byte(stdout), &plan); err != nil || !plan.DryRun || !plan.Blocked {
		t.Fatalf("preview output = %+v err=%v", plan, err)
	}

	// A partial/failed export still prints the JSON job but exits 1.
	code, stdout, _ = captureRun(t, []string{
		"--core", server.URL, "--token", "token", "--json",
		"export", "--target", "tf-card-mp3", "--to", `/tmp/out`, "query one",
	})
	if code != 1 {
		t.Fatalf("partial export exit code = %d, want 1", code)
	}
	if !strings.Contains(stdout, `"partial"`) || !strings.Contains(stdout, `"no_match"`) {
		t.Fatalf("partial output = %s", stdout)
	}
}

func TestCLIExportManagementCommands(t *testing.T) {
	paths := []string{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodGet && r.URL.Path == "/api/v1/settings" {
			_ = json.NewEncoder(w).Encode(coreapi.Settings{})
			return
		}
		paths = append(paths, r.Method+" "+r.URL.Path)
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports":
			_ = json.NewEncoder(w).Encode(map[string]any{"jobs": []coreapi.ExportJob{exportTestJob(coreapi.ExportStatusDone)}, "total": 1})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports/presets":
			_ = json.NewEncoder(w).Encode(map[string]any{"presets": []coreapi.ExportPreset{{ID: "tf-card-mp3", Name: "通用 MP3", Format: "mp3", Available: true, BitrateDefault: 192}}, "total": 1})
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/exports/exp_cli_1":
			_ = json.NewEncoder(w).Encode(exportTestJob(coreapi.ExportStatusDone))
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports/exp_cli_1/cancel":
			_ = json.NewEncoder(w).Encode(exportTestJob(coreapi.ExportStatusCanceled))
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/exports/exp_cli_1/retry":
			_ = json.NewEncoder(w).Encode(exportTestJob(coreapi.ExportStatusQueued))
		default:
			// Old M3U export remains available.
			if r.Method == http.MethodPost && r.URL.Path == "/api/v1/export/m3u" {
				_ = json.NewEncoder(w).Encode(map[string]any{"path": "/tmp/out.m3u8", "written": 2})
				return
			}
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	run := func(args ...string) (int, string, string) {
		return captureRun(t, append([]string{"--core", server.URL, "--token", "token", "--json"}, args...))
	}
	if code, stdout, stderr := run("export", "list"); code != 0 || !strings.Contains(stdout, "exp_cli_1") {
		t.Fatalf("export list code=%d out=%s err=%s", code, stdout, stderr)
	}
	if code, stdout, stderr := run("export", "presets"); code != 0 || !strings.Contains(stdout, "tf-card-mp3") {
		t.Fatalf("export presets code=%d out=%s err=%s", code, stdout, stderr)
	}
	if code, stdout, stderr := run("export", "show", "exp_cli_1"); code != 0 || !strings.Contains(stdout, "exp_cli_1") {
		t.Fatalf("export show code=%d out=%s err=%s", code, stdout, stderr)
	}
	if code, _, stderr := run("export", "cancel", "exp_cli_1"); code != 0 {
		t.Fatalf("export cancel code=%d err=%s", code, stderr)
	}
	if code, stdout, stderr := run("export", "retry", "exp_cli_1"); code != 0 || !strings.Contains(stdout, "queued") {
		t.Fatalf("export retry code=%d out=%s err=%s", code, stdout, stderr)
	}
	// Legacy export m3u still works.
	if code, stdout, stderr := run("export", "m3u", "--songs", `[{"id":"1","source":"qq","name":"A","artist":"B"}]`); code != 0 || !strings.Contains(stdout, "/tmp/out.m3u8") {
		t.Fatalf("legacy export m3u code=%d out=%s err=%s", code, stdout, stderr)
	}
	if len(paths) < 6 || paths[4] != "POST /api/v1/exports/exp_cli_1/retry" {
		t.Fatalf("request paths = %v", paths)
	}
}
