package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	coreapi "github.com/interset/music-app/backend/internal/api"
)

func TestMCPExposesAgentTools(t *testing.T) {
	want := map[string][]string{
		"download_manage": {"cancel", "retry", "repair", "repair_all"},
		"settings":        {"get", "update"},
		"discover":        {"recommend", "toplists", "categories", "category", "hot", "user"},
	}
	tools := map[string]mcpTool{}
	for _, tool := range mcpTools() {
		tools[tool.Name] = tool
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
		case r.Method == http.MethodGet && r.URL.Path == "/api/settings":
			_ = json.NewEncoder(w).Encode(current)
		case r.Method == http.MethodPut && r.URL.Path == "/api/settings":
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
		"action":      "update",
		"downloadDir": "/new-music",
		"themeMode":   "light",
		"embedLyrics": false,
	})
	if err != nil {
		t.Fatalf("settings update: %v", err)
	}
	if saved.DownloadDir != "/new-music" || saved.ThemeMode != "light" || saved.EmbedLyrics {
		t.Fatalf("saved settings = %+v", saved)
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
		case "/api/downloads/dl_1/retry":
			_ = json.NewEncoder(w).Encode(coreapi.DownloadTask{ID: "dl_1", Status: "waiting"})
		case "/api/downloads/repair":
			_ = json.NewEncoder(w).Encode(map[string]int{"queued": 3})
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	task, err := s.downloadManageTool(context.Background(), map[string]any{"action": "retry", "id": "dl_1"})
	if err != nil {
		t.Fatalf("retry: %v", err)
	}
	if task.(coreapi.DownloadTask).Status != "waiting" {
		t.Fatalf("retry task = %+v", task)
	}
	queued, err := s.downloadManageTool(context.Background(), map[string]any{"action": "repair_all"})
	if err != nil {
		t.Fatalf("repair all: %v", err)
	}
	if queued.(map[string]any)["queued"] != 3 {
		t.Fatalf("repair all = %+v", queued)
	}
	if len(paths) != 2 || paths[0] != "POST /api/downloads/dl_1/retry" || paths[1] != "POST /api/downloads/repair" {
		t.Fatalf("paths = %v", paths)
	}
}

func TestDownloadManageCancelFailsWhenMissing(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/downloads" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{}})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.downloadManageTool(context.Background(), map[string]any{
		"action": "cancel", "id": "missing",
	}); err == nil || !strings.Contains(err.Error(), "not found") {
		t.Fatalf("cancel missing = %v, want a clear not-found error", err)
	}
}

func TestDiscoverTopListsPassesSources(t *testing.T) {
	var got []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/toplists" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		got = r.URL.Query()["sources"]
		_ = json.NewEncoder(w).Encode(map[string]any{"groups": []coreapi.TopListGroup{}})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	s := &mcpServer{api: newAPI(client), client: client}
	if _, err := s.discoverTool(context.Background(), map[string]any{
		"action":  "toplists",
		"sources": []any{"qq", "kugou"},
	}); err != nil {
		t.Fatalf("toplists: %v", err)
	}
	if len(got) != 2 || got[0] != "qq" || got[1] != "kugou" {
		t.Fatalf("sources = %v", got)
	}
}
