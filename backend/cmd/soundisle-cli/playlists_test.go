package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func TestLookupSongSource(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/collections/pl_1" {
			t.Errorf("unexpected path %s", r.URL.Path)
		}
		_ = json.NewEncoder(w).Encode(coreapi.Collection{
			ID: "pl_1",
			Songs: []model.Song{
				{ID: "dup", Source: "qq"},
				{ID: "dup", Source: "kugou"},
				{ID: "unique", Source: "netease"},
			},
		})
	}))
	defer server.Close()

	api := newAPI(&Client{BaseURL: server.URL, Token: "token"})
	source, err := lookupSongSource(context.Background(), api, "pl_1", "unique")
	if err != nil {
		t.Fatalf("lookup unique: %v", err)
	}
	if source != "netease" {
		t.Fatalf("source = %q, want netease", source)
	}

	if _, err := lookupSongSource(context.Background(), api, "pl_1", "dup"); err == nil ||
		!strings.Contains(err.Error(), "--source") {
		t.Fatalf("ambiguous id should ask for --source, got %v", err)
	}
	if _, err := lookupSongSource(context.Background(), api, "pl_1", "missing"); err == nil ||
		!strings.Contains(err.Error(), "not in playlist") {
		t.Fatalf("missing id should fail clearly, got %v", err)
	}
}

func TestMCPExposesPlaylistsTool(t *testing.T) {
	for _, tool := range mcpTools() {
		if tool.Name != "playlists" {
			continue
		}
		actions, ok := tool.InputSchema["properties"].(map[string]any)["action"].(map[string]any)["enum"].([]string)
		if !ok {
			t.Fatal("playlists action enum is missing")
		}
		for _, want := range []string{"list", "show", "create", "rename", "delete", "add", "remove_song"} {
			found := false
			for _, action := range actions {
				if action == want {
					found = true
					break
				}
			}
			if !found {
				t.Fatalf("playlists is missing action %q", want)
			}
		}
		return
	}
	t.Fatal("playlists tool is not exposed")
}
