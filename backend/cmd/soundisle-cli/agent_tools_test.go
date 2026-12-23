package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func TestMCPExposesAgentTools(t *testing.T) {
	want := map[string][]string{
		"find":      {"search", "toplists", "toplist_songs", "recommend", "categories", "category", "hot", "user_playlists"},
		"playlists": {"list", "show", "create", "rename", "delete", "add", "remove_song", "import_list", "import_m3u", "export_m3u"},
		"library":   {"list", "scan", "meta", "complete", "duplicates", "dedupe", "trash"},
		"player":    {"status", "queue", "play", "pause", "toggle", "next", "previous", "stop", "seek", "volume", "replace", "append", "insert", "set", "remove", "jump", "shuffle", "clear"},
		"jobs":      {"downloads", "wait", "cancel", "retry", "repair", "repair_all"},
		"export":    {"create", "preview", "list", "status", "cancel", "retry", "presets"},
		"system":    {"status", "doctor", "sources", "settings", "update_settings", "events", "history", "stats", "resolve"},
	}
	tools := map[string]mcpTool{}
	for _, tool := range mcpTools() {
		tools[tool.Name] = tool
	}
	if len(tools) != 10 {
		t.Fatalf("expected 10 task tools, got %d: %+v", len(tools), tools)
	}
	for _, name := range []string{"find", "play", "download", "export", "playlists", "library", "player", "jobs", "tools", "system"} {
		if _, ok := tools[name]; !ok {
			t.Fatalf("%s tool is not exposed", name)
		}
		if len(tools[name].Annotations) == 0 {
			t.Fatalf("%s has no MCP annotations", name)
		}
		if len(tools[name].OutputSchema) == 0 {
			t.Fatalf("%s has no MCP outputSchema", name)
		}
	}
	for name, actions := range want {
		tool, ok := tools[name]
		if !ok {
			t.Fatalf("%s tool is not exposed", name)
		}
		properties, _ := tool.InputSchema["properties"].(map[string]any)
		action, _ := properties["action"].(map[string]any)
		enum, _ := action["enum"].([]string)
		for _, wantAction := range actions {
			found := false
			for _, candidate := range enum {
				if candidate == wantAction {
					found = true
					break
				}
			}
			if !found {
				t.Fatalf("%s is missing action %q", name, wantAction)
			}
		}
	}
	// Batch inputs, idempotency and dry-run are part of the task schemas.
	for _, name := range []string{"play", "download"} {
		properties := tools[name].InputSchema["properties"].(map[string]any)
		for _, key := range []string{"queries", "songs", "refs", "playlist", "toplist", "album", "continueOnError", "idempotencyKey", "profile", "format", "tier", "bitrate"} {
			if _, ok := properties[key]; !ok {
				t.Fatalf("%s is missing batch/quality property %q", name, key)
			}
		}
	}
	if _, ok := tools["download"].InputSchema["properties"].(map[string]any)["dryRun"]; !ok {
		t.Fatal("download is missing dryRun property")
	}
	exportProps := tools["export"].InputSchema["properties"].(map[string]any)
	for _, key := range []string{"preset", "to", "bitrate", "layout", "embedCover", "sidecarLyrics", "playlistFile", "downloadIds", "library", "m3uPaths", "urls", "dryRun", "wait", "allowInsufficientSpace"} {
		if _, ok := exportProps[key]; !ok {
			t.Fatalf("export is missing property %q", key)
		}
	}
}

func TestSettingsToolMergesCurrentValues(t *testing.T) {
	current := coreapi.Settings{
		DownloadDir:      "/music",
		FilenameTemplate: "{artist} - {name}",
		EmbedLyrics:      true,
		DefaultSearch:    []string{"qq"},
		PreferredQuality: "best",
		ThemeMode:        "dark",
	}
	var saved coreapi.Settings
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/settings":
			_ = json.NewEncoder(w).Encode(current)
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

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	_, err := s.settingsTool(context.Background(), map[string]any{
		"action":          "update",
		"downloadDir":     "/new-music",
		"themeMode":       "light",
		"embedLyrics":     false,
		"downloadProfile": "high",
		"downloadTier":    "ultra",
		"preferredFormat": "mp3",
		"playbackQuality": "standard",
	})
	if err != nil {
		t.Fatalf("settings update: %v", err)
	}
	if saved.DownloadDir != "/new-music" || saved.ThemeMode != "light" || saved.EmbedLyrics {
		t.Fatalf("saved settings = %+v", saved)
	}
	if saved.DownloadProfile != "high" || saved.DownloadTier != "ultra" || saved.PreferredFormat != "mp3" || saved.PlaybackQuality != "standard" {
		t.Fatalf("saved quality settings = %+v", saved)
	}
	if _, err := s.settingsTool(context.Background(), map[string]any{
		"action":       "update",
		"downloadTier": "bogus-tier",
	}); err == nil {
		t.Fatal("invalid downloadTier should be rejected")
	}
	if saved.FilenameTemplate != current.FilenameTemplate || saved.PreferredQuality != current.PreferredQuality {
		t.Fatalf("unsupplied fields were not preserved: %+v", saved)
	}
	if len(saved.DefaultSearch) != 1 || saved.DefaultSearch[0] != "qq" {
		t.Fatalf("default sources = %v", saved.DefaultSearch)
	}
}

func TestDownloadManageRetryAndRepairAll(t *testing.T) {
	var paths []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		paths = append(paths, r.Method+" "+r.URL.Path)
		switch r.URL.Path {
		case "/api/v1/downloads/dl_1/retry":
			_ = json.NewEncoder(w).Encode(coreapi.DownloadTask{ID: "dl_1", Status: "waiting"})
		case "/api/v1/downloads/repair":
			_ = json.NewEncoder(w).Encode(map[string]int{"queued": 3})
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	task, err := s.callTool(context.Background(), "jobs", map[string]any{"action": "retry", "id": "dl_1"})
	if err != nil {
		t.Fatalf("retry: %v", err)
	}
	if task.(coreapi.DownloadTask).Status != "waiting" {
		t.Fatalf("retry task = %+v", task)
	}
	queued, err := s.callTool(context.Background(), "jobs", map[string]any{"action": "repair_all"})
	if err != nil {
		t.Fatalf("repair all: %v", err)
	}
	if queued.(map[string]any)["queued"] != 3 {
		t.Fatalf("repair all = %+v", queued)
	}
	if len(paths) != 2 || paths[0] != "POST /api/v1/downloads/dl_1/retry" || paths[1] != "POST /api/v1/downloads/repair" {
		t.Fatalf("paths = %v", paths)
	}
}

func TestDownloadManageCancelFailsWhenMissing(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/downloads" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{}})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.callTool(context.Background(), "jobs", map[string]any{
		"action": "cancel", "id": "missing", "confirm": true,
	}); err == nil || !strings.Contains(err.Error(), "not found") {
		t.Fatalf("cancel missing = %v, want a clear not-found error", err)
	}
}

func TestDiscoverTopListsPassesSources(t *testing.T) {
	var got []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/toplists" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		got = r.URL.Query()["sources"]
		_ = json.NewEncoder(w).Encode(map[string]any{"groups": []coreapi.TopListGroup{}})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.callTool(context.Background(), "find", map[string]any{
		"action":  "toplists",
		"sources": []any{"qq", "kugou"},
	}); err != nil {
		t.Fatalf("toplists: %v", err)
	}
	if len(got) != 2 || got[0] != "qq" || got[1] != "kugou" {
		t.Fatalf("sources = %v", got)
	}
}

func TestLibraryEditMetaPreservesOtherFields(t *testing.T) {
	path := filepath.Join(t.TempDir(), "Artist - Song.mp3")
	var saved map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/library":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"songs": []map[string]any{{
					"id": "local:" + path, "name": "Song", "artist": "Artist", "album": "Album",
					"source": "local", "extra": map[string]string{"path": path},
				}},
				"total": 1,
			})
		case r.Method == http.MethodPatch && r.URL.Path == "/api/v1/library/meta":
			if err := json.NewDecoder(r.Body).Decode(&saved); err != nil {
				t.Errorf("decode meta: %v", err)
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"song": map[string]any{
				"name": saved["name"], "artist": saved["artist"], "album": saved["album"],
			}})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.libraryEditTool(context.Background(), map[string]any{
		"action": "meta", "path": path, "artist": "New Artist",
	}); err != nil {
		t.Fatalf("library meta: %v", err)
	}
	if saved["name"] != "Song" || saved["album"] != "Album" || saved["artist"] != "New Artist" {
		t.Fatalf("saved meta = %+v", saved)
	}
}

func TestLibraryEditCompleteUsesExplicitSong(t *testing.T) {
	path := filepath.Join(t.TempDir(), "Artist - Song.mp3")
	var received struct {
		Path string     `json:"path"`
		Song model.Song `json:"song"`
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost || r.URL.Path != "/api/v1/library/assets" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		if err := json.NewDecoder(r.Body).Decode(&received); err != nil {
			t.Errorf("decode assets: %v", err)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"song": map[string]any{
			"name": "Song", "artist": "Artist", "cover": "/api/v1/library/cover",
		}})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	result, err := s.libraryEditTool(context.Background(), map[string]any{
		"action": "complete",
		"path":   path,
		"song":   map[string]any{"id": "qq_1", "source": "qq", "name": "Song", "artist": "Artist"},
	})
	if err != nil {
		t.Fatalf("library complete: %v", err)
	}
	if received.Path != path || received.Song.Source != "qq" || received.Song.ID != "qq_1" {
		t.Fatalf("received = %+v", received)
	}
	if result.(map[string]any)["usedOnline"].(model.Song).Source != "qq" {
		t.Fatalf("result = %+v", result)
	}
}

func TestLibraryEditMetaFindsByPathAfterRename(t *testing.T) {
	path := filepath.Join(t.TempDir(), "Artist - Song.mp3")
	var saved map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/library":
			// The renamed entry no longer matches the file name, so the filtered
			// lookup is empty and only the full scan can find it.
			if r.URL.Query().Get("q") != "" {
				_ = json.NewEncoder(w).Encode(map[string]any{"songs": []any{}, "total": 1})
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"songs": []map[string]any{{
					"id": "local:" + path, "name": "Renamed", "artist": "New Artist", "album": "New Album",
					"source": "local", "extra": map[string]string{"path": path},
				}},
				"total": 1,
			})
		case r.Method == http.MethodPatch && r.URL.Path == "/api/v1/library/meta":
			if err := json.NewDecoder(r.Body).Decode(&saved); err != nil {
				t.Errorf("decode meta: %v", err)
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"song": saved})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.libraryEditTool(context.Background(), map[string]any{
		"action": "meta", "path": path, "album": "Third Album",
	}); err != nil {
		t.Fatalf("library meta: %v", err)
	}
	if saved["name"] != "Renamed" || saved["artist"] != "New Artist" || saved["album"] != "Third Album" {
		t.Fatalf("saved meta = %+v", saved)
	}
}

func TestQueueControlShuffleToggles(t *testing.T) {
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodGet && r.URL.Path == "/api/v1/queue":
			_ = json.NewEncoder(w).Encode(map[string]any{"available": true, "shuffle": false, "queue": []any{}, "lastCommandId": 1})
		case r.Method == http.MethodPost && r.URL.Path == "/api/v1/player/commands":
			if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
				t.Errorf("decode command: %v", err)
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"id": 1, "action": "queue_shuffle", "shuffle": body["shuffle"]})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.callTool(context.Background(), "player", map[string]any{"action": "shuffle"}); err != nil {
		t.Fatalf("shuffle toggle: %v", err)
	}
	if body["action"] != "queue_shuffle" || body["shuffle"] != true {
		t.Fatalf("command = %+v", body)
	}
}

func TestMCPResourcesExposeEmbeddedSkill(t *testing.T) {
	client := &Client{BaseURL: "http://127.0.0.1:1", Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}

	initResult, rpcErr := s.handle(context.Background(), rpcRequest{
		JSONRPC: "2.0", Method: "initialize", Params: json.RawMessage(`{}`),
	})
	if rpcErr != nil {
		t.Fatalf("initialize: %+v", rpcErr)
	}
	capabilities := initResult.(map[string]any)["capabilities"].(map[string]any)
	if _, ok := capabilities["resources"]; !ok {
		t.Fatalf("initialize capabilities missing resources: %+v", capabilities)
	}
	if _, ok := capabilities["prompts"]; !ok {
		t.Fatalf("initialize capabilities missing prompts: %+v", capabilities)
	}

	listed, rpcErr := s.handle(context.Background(), rpcRequest{JSONRPC: "2.0", Method: "resources/list"})
	if rpcErr != nil {
		t.Fatalf("resources/list: %+v", rpcErr)
	}
	resources := listed.(map[string]any)["resources"].([]map[string]any)
	foundSkill := false
	for _, resource := range resources {
		if resource["uri"] == skillResourceURI {
			foundSkill = true
		}
	}
	if !foundSkill || len(resources) != 5 {
		t.Fatalf("resources = %+v", resources)
	}

	params, _ := json.Marshal(map[string]any{"uri": skillResourceURI})
	read, rpcErr := s.handle(context.Background(), rpcRequest{JSONRPC: "2.0", Method: "resources/read", Params: params})
	if rpcErr != nil {
		t.Fatalf("resources/read: %+v", rpcErr)
	}
	contents := read.(map[string]any)["contents"].([]map[string]any)
	if len(contents) != 1 || contents[0]["text"] != string(skillMarkdown) {
		t.Fatalf("resource text does not match embedded skill")
	}
	if contents[0]["mimeType"] != "text/markdown" {
		t.Fatalf("mimeType = %v", contents[0]["mimeType"])
	}

	if _, rpcErr := s.handle(context.Background(), rpcRequest{
		JSONRPC: "2.0", Method: "resources/read", Params: json.RawMessage(`{"uri":"soundisle://missing"}`),
	}); rpcErr == nil {
		t.Fatal("unknown resource must fail")
	}
}

func TestLibraryCleanupTrashForwardsPaths(t *testing.T) {
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/actions/library" {
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
			return
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			t.Errorf("decode: %v", err)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"action": "trash", "applied": false, "items": []any{},
			"summary": map[string]any{"applied": false, "items": 1},
		})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.callTool(context.Background(), "library", map[string]any{
		"action": "trash",
		"paths":  []any{"/music/Artist - Song.mp3"},
	}); err != nil {
		t.Fatalf("trash: %v", err)
	}
	if body["action"] != "trash" {
		t.Fatalf("action = %#v", body["action"])
	}
	paths, _ := body["paths"].([]any)
	if len(paths) != 1 || paths[0] != "/music/Artist - Song.mp3" {
		t.Fatalf("paths = %#v", body["paths"])
	}
	if apply, _ := body["apply"].(bool); apply {
		t.Fatalf("trash defaulted to apply: %#v", body)
	}
}

func TestDoctorReportsChecksWithoutAborting(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/health":
			_ = json.NewEncoder(w).Encode(HealthResponse{OK: true, Version: "1.0.13", APIVersion: "v1"})
		case "/api/v1/settings":
			_ = json.NewEncoder(w).Encode(coreapi.Settings{DownloadDir: t.TempDir(), PreferredQuality: "best"})
		case "/api/v1/library":
			_ = json.NewEncoder(w).Encode(LibraryResponse{Total: 2})
		case "/api/v1/player":
			_ = json.NewEncoder(w).Encode(coreapi.PlayerSnapshot{Available: false})
		case "/api/v1/sources":
			_ = json.NewEncoder(w).Encode(SourcesResponse{
				Sources:  []coreapi.SourceInfo{{ID: "qq", Name: "QQ"}},
				Defaults: []string{"qq"},
			})
		case "/api/v1/cookies":
			_ = json.NewEncoder(w).Encode(map[string]any{"cookies": map[string]string{}})
		case "/api/v1/tools/capabilities":
			_ = json.NewEncoder(w).Encode(coreapi.ToolCapabilities{
				FFmpegAvailable: true, FFmpegPath: "/usr/bin/ffmpeg", FFmpegSource: "system",
				FFmpegVersion: "ffmpeg version test", FFprobeAvailable: true,
			})
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	out, err := s.callTool(context.Background(), "system", map[string]any{"action": "doctor"})
	if err != nil {
		t.Fatalf("doctor: %v", err)
	}
	report := out.(doctorReport)
	if !report.OK {
		t.Fatalf("warnings should not fail the report: %+v", report)
	}
	names := map[string]string{}
	for _, check := range report.Checks {
		names[check.Name] = check.Status
	}
	if names["health"] != "ok" || names["library"] != "ok" || names["sources"] != "ok" {
		t.Fatalf("checks = %+v", report.Checks)
	}
	if names["player"] != "warn" || names["cookies"] != "warn" {
		t.Fatalf("expected warnings for player/cookies: %+v", report.Checks)
	}
	if names["ffmpeg"] != "ok" || names["mcp"] != "ok" || names["version"] != "warn" {
		t.Fatalf("expected ffmpeg/mcp/version checks: %+v", report.Checks)
	}
}

func TestAgentMCPFlowSmoke(t *testing.T) {
	song := model.Song{ID: "qq:1", Source: "qq", Name: "七里香", Artist: "周杰伦"}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/actions/find":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"queries": 1, "failed": 0},
				"items": []map[string]any{{
					"query": "周杰伦 七里香", "status": "resolved",
					"result": SearchResponse{Results: []model.Song{song}, Total: 1},
				}},
			})
		case "/api/v1/actions/download":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"requested": 1, "resolved": 1, "failed": 0, "queued": 1, "done": 0},
				"items":   []map[string]any{{"input": "qq:1", "kind": "song", "status": "resolved"}},
				"tasks": []coreapi.DownloadTask{{
					ID: "dl_1", Name: song.Name, Source: song.Source, Status: "waiting",
				}},
				"timedOut": false,
			})
		case "/api/v1/downloads":
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{{
				ID: "dl_1", Name: song.Name, Source: song.Source, Status: "done", Path: "/music/周杰伦 - 七里香.mp3",
			}}})
		case "/api/v1/actions/play":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"requested": 1, "resolved": 1, "failed": 0, "commandId": 1, "action": "queue_replace", "applied": true},
				"items":   []map[string]any{{"input": "qq:1", "kind": "song", "status": "resolved"}},
				"command": coreapi.PlayerCommand{ID: 1, Action: "queue_replace"},
				"applied": true,
				"queue": map[string]any{
					"available": true, "queue": []model.Song{song}, "queueLength": 1, "lastCommandId": 1,
				},
			})
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	songJSON, _ := json.Marshal(song)
	lines := []string{
		`{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}`,
		`{"jsonrpc":"2.0","id":2,"method":"resources/list"}`,
		`{"jsonrpc":"2.0","id":3,"method":"resources/read","params":{"uri":"soundisle://skill"}}`,
		`{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"find","arguments":{"query":"周杰伦 七里香","quality":"studio"}}}`,
		fmt.Sprintf(`{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"download","arguments":{"songs":[%s],"wait":true}}}`, songJSON),
		fmt.Sprintf(`{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"play","arguments":{"songs":[%s],"mode":"replace","startIndex":0,"loop":"playlist"}}}`, songJSON),
	}
	var out strings.Builder
	if err := s.serve(context.Background(), strings.NewReader(strings.Join(lines, "\n")), &out); err != nil {
		t.Fatalf("serve: %v", err)
	}
	responses := strings.Split(strings.TrimSpace(out.String()), "\n")
	if len(responses) != len(lines) {
		t.Fatalf("got %d responses, want %d:\n%s", len(responses), len(lines), out.String())
	}
	for i, raw := range responses {
		var resp struct {
			Error  any             `json:"error"`
			Result json.RawMessage `json:"result"`
		}
		if err := json.Unmarshal([]byte(raw), &resp); err != nil {
			t.Fatalf("response %d: %v", i+1, err)
		}
		if resp.Error != nil {
			t.Fatalf("response %d error: %v", i+1, resp.Error)
		}
		if len(resp.Result) == 0 {
			t.Fatalf("response %d has no result", i+1)
		}
	}
}
