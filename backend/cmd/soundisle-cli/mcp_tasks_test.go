package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func TestMCPFindBatchQueriesExposeRefsAndPreserveFields(t *testing.T) {
	searches := 0
	var downloadBody struct {
		Songs []model.Song `json:"songs"`
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/search":
			searches++
			q := r.URL.Query().Get("q")
			song := model.Song{
				ID: "song-" + q, Source: "qq", Name: q + " title", Artist: "Artist",
				Bitrate: 320, IsVIP: true, IsInvalid: false,
				Extra: map[string]string{"custom": "keep-me", "album": "raw"},
			}
			_ = json.NewEncoder(w).Encode(SearchResponse{Results: []model.Song{song}, Total: 1})
		case "/api/download":
			if err := json.NewDecoder(r.Body).Decode(&downloadBody); err != nil {
				t.Errorf("decode download: %v", err)
			}
			_ = json.NewEncoder(w).Encode(DownloadResponse{
				Tasks: []coreapi.DownloadTask{{ID: "dl_1", Name: "one title", Status: "waiting"}},
				Total: 1,
			})
		case "/api/downloads":
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{{
				ID: "dl_1", Name: "one title", Source: "qq", Status: "done",
				Path: "/music/one.mp3", ActualBitrate: 320,
			}}})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}

	found, err := srv.callTool(context.Background(), "find", map[string]any{
		"queries": []any{"one", "two"},
	})
	if err != nil {
		t.Fatalf("find batch: %v", err)
	}
	batch := found.(map[string]any)
	summary := batch["summary"].(map[string]any)
	if summary["queries"] != 2 || summary["failed"] != 0 {
		t.Fatalf("find summary = %+v", summary)
	}
	items := batch["items"].([]map[string]any)
	if len(items) != 2 || items[0]["status"] != "resolved" || items[1]["status"] != "resolved" {
		t.Fatalf("find items = %+v", items)
	}
	firstResult := items[0]["result"].(SearchResponse)
	if len(firstResult.Results) != 1 || firstResult.Results[0].Extra["custom"] != "keep-me" || !firstResult.Results[0].IsVIP {
		t.Fatalf("raw search fields dropped: %+v", firstResult)
	}
	if searches != 2 {
		t.Fatalf("searches = %d, want 2", searches)
	}

	// The ref source:id returned by find can be passed straight to download.
	out, err := srv.callTool(context.Background(), "download", map[string]any{
		"refs": []any{"qq:song-one"},
		"wait": true,
	})
	if err != nil {
		t.Fatalf("download ref: %v", err)
	}
	if len(downloadBody.Songs) != 1 || downloadBody.Songs[0].Extra["custom"] != "keep-me" ||
		downloadBody.Songs[0].Source != "qq" || downloadBody.Songs[0].ID != "song-one" {
		t.Fatalf("download song = %+v", downloadBody.Songs)
	}
	result := out.(map[string]any)
	resultSummary := result["summary"].(map[string]any)
	if resultSummary["resolved"] != 1 || resultSummary["queued"] != 1 || resultSummary["done"] != 1 {
		t.Fatalf("download summary = %+v", resultSummary)
	}
	tasks := result["tasks"].([]coreapi.DownloadTask)
	if len(tasks) != 1 || tasks[0].Status != "done" || tasks[0].ActualBitrate != 320 || tasks[0].Path != "/music/one.mp3" {
		t.Fatalf("download tasks = %+v", tasks)
	}
}

func TestMCPDownloadBatchQueriesOneCallPartialFailure(t *testing.T) {
	searches := 0
	downloadCalls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/search":
			searches++
			if r.URL.Query().Get("q") == "missing track" {
				_ = json.NewEncoder(w).Encode(SearchResponse{})
				return
			}
			_ = json.NewEncoder(w).Encode(SearchResponse{Results: []model.Song{{
				ID: "1", Source: "kugou", Name: "晴天", Artist: "周杰伦",
			}}})
		case "/api/download":
			downloadCalls++
			_ = json.NewEncoder(w).Encode(DownloadResponse{
				Tasks: []coreapi.DownloadTask{{ID: "dl_1", Status: "waiting"}}, Total: 1,
			})
		case "/api/downloads":
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{{
				ID: "dl_1", Status: "done", Path: "/music/qingtian.mp3",
			}}})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	out, err := srv.callTool(context.Background(), "download", map[string]any{
		"queries": []any{"晴天 周杰伦", "missing track"},
		"wait":    true,
	})
	if err != nil {
		t.Fatalf("batch download: %v", err)
	}
	if searches != 2 || downloadCalls != 1 {
		t.Fatalf("searches=%d downloadCalls=%d, want 2 and 1", searches, downloadCalls)
	}
	payload := out.(map[string]any)
	summary := payload["summary"].(map[string]any)
	if summary["requested"] != 2 || summary["resolved"] != 1 || summary["failed"] != 1 ||
		summary["queued"] != 1 || summary["done"] != 1 {
		t.Fatalf("summary = %+v", summary)
	}
	items := payload["items"].([]batchItem)
	if len(items) != 2 || items[0].Status != "resolved" || items[1].Status != "failed" {
		t.Fatalf("items = %+v", items)
	}
	if items[1].Input != "missing track" || !strings.Contains(items[1].Error, "no match") {
		t.Fatalf("failed item = %+v", items[1])
	}
}

func TestMCPDownloadNoMatchReturnsStructuredError(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/search" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
		}
		_ = json.NewEncoder(w).Encode(SearchResponse{})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	_, err := srv.callTool(context.Background(), "download", map[string]any{"query": "nothing"})
	var te *toolError
	if !errors.As(err, &te) || te.Code != "no_match" || te.Hint == "" {
		t.Fatalf("error = %#v, want structured no_match with hint", err)
	}
	structured := mcpToolError(err)
	body := structured["error"].(map[string]any)
	if body["code"] != "no_match" || body["nextAction"] == "" {
		t.Fatalf("structured error = %+v", structured)
	}

	// The JSON-RPC response carries the same structured error.
	params, _ := json.Marshal(map[string]any{
		"name": "download", "arguments": map[string]any{"query": "nothing"},
	})
	raw, rpcErr := srv.handle(context.Background(), rpcRequest{
		JSONRPC: "2.0", Method: "tools/call", Params: params,
	})
	if rpcErr != nil {
		t.Fatalf("handle: %+v", rpcErr)
	}
	result := raw.(map[string]any)
	if result["isError"] != true {
		t.Fatalf("isError = %v", result["isError"])
	}
	content := result["structuredContent"].(map[string]any)
	if content["error"].(map[string]any)["code"] != "no_match" {
		t.Fatalf("structuredContent = %+v", content)
	}
}

func TestMCPPlayBatchQueriesInOneCall(t *testing.T) {
	var commandBody map[string]any
	commands := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/library":
			_ = json.NewEncoder(w).Encode(LibraryResponse{Songs: []model.Song{}, Total: 0})
		case "/api/search":
			q := r.URL.Query().Get("q")
			_ = json.NewEncoder(w).Encode(SearchResponse{Results: []model.Song{{
				ID: "id-" + q, Source: "qq", Name: q, Artist: "Artist",
			}}})
		case "/api/player/commands":
			commands++
			if err := json.NewDecoder(r.Body).Decode(&commandBody); err != nil {
				t.Errorf("decode command: %v", err)
			}
			_ = json.NewEncoder(w).Encode(coreapi.PlayerCommand{ID: 5, Action: "queue_replace"})
		case "/api/queue":
			_ = json.NewEncoder(w).Encode(QueueState{
				Available: true, QueueLength: 2, LastCommandID: 5,
				Queue: []model.Song{
					{ID: "id-first", Source: "qq", Name: "first", Artist: "Artist"},
					{ID: "id-second", Source: "qq", Name: "second", Artist: "Artist"},
				},
			})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	out, err := srv.callTool(context.Background(), "play", map[string]any{
		"queries": []any{"first", "second"},
		"mode":    "replace",
		"loop":    "playlist",
	})
	if err != nil {
		t.Fatalf("play batch: %v", err)
	}
	if commands != 1 {
		t.Fatalf("commands = %d, want a single queue command", commands)
	}
	if commandBody["action"] != "queue_replace" || commandBody["loop"] != "playlist" {
		t.Fatalf("command body = %+v", commandBody)
	}
	songs, _ := commandBody["songs"].([]any)
	if len(songs) != 2 {
		t.Fatalf("songs = %#v", commandBody["songs"])
	}
	payload := out.(map[string]any)
	summary := payload["summary"].(map[string]any)
	if summary["resolved"] != 2 || summary["applied"] != true || summary["action"] != "queue_replace" {
		t.Fatalf("summary = %+v", summary)
	}
	if payload["applied"] != true {
		t.Fatalf("applied = %v", payload["applied"])
	}
	queue := payload["queue"].(QueueState)
	if queue.QueueLength != 2 || len(queue.Queue) != 2 {
		t.Fatalf("queue = %+v", queue)
	}
}

func TestMCPPlaylistDeleteNeedsConfirmation(t *testing.T) {
	deleteCalls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodDelete && strings.HasPrefix(r.URL.Path, "/api/collections/") {
			deleteCalls++
			_ = json.NewEncoder(w).Encode(map[string]any{"ok": true})
			return
		}
		http.NotFound(w, r)
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	_, err := srv.callTool(context.Background(), "playlists", map[string]any{
		"action": "delete", "id": "pl_1",
	})
	var te *toolError
	if !errors.As(err, &te) || te.Code != "confirm_required" {
		t.Fatalf("delete without confirm error = %#v", err)
	}
	if deleteCalls != 0 {
		t.Fatalf("delete was sent without confirmation")
	}
	out, err := srv.callTool(context.Background(), "playlists", map[string]any{
		"action": "delete", "id": "pl_1", "confirm": true,
	})
	if err != nil {
		t.Fatalf("confirmed delete: %v", err)
	}
	if deleteCalls != 1 || out.(map[string]any)["ok"] != true {
		t.Fatalf("delete result = %+v calls=%d", out, deleteCalls)
	}
}

func TestMCPPlayerBatchQueueRemoveAndJobsWait(t *testing.T) {
	var commandBody map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/player/commands":
			if err := json.NewDecoder(r.Body).Decode(&commandBody); err != nil {
				t.Errorf("decode command: %v", err)
			}
			_ = json.NewEncoder(w).Encode(coreapi.PlayerCommand{ID: 9, Action: "queue_remove"})
		case "/api/queue":
			_ = json.NewEncoder(w).Encode(QueueState{Available: true, LastCommandID: 9})
		case "/api/downloads":
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{
				{ID: "dl_1", Status: "done"}, {ID: "dl_2", Status: "failed"}, {ID: "dl_3", Status: "canceled"},
			}})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	if _, err := srv.callTool(context.Background(), "player", map[string]any{
		"action": "remove", "indices": []any{0, 2},
	}); err != nil {
		t.Fatalf("queue remove: %v", err)
	}
	if commandBody["action"] != "queue_remove" {
		t.Fatalf("command = %+v", commandBody)
	}
	indices, _ := commandBody["indices"].([]any)
	if len(indices) != 2 || indices[0] != 0.0 || indices[1] != 2.0 {
		t.Fatalf("indices = %#v", commandBody["indices"])
	}

	out, err := srv.callTool(context.Background(), "jobs", map[string]any{
		"action": "wait", "timeoutSeconds": 5,
	})
	if err != nil {
		t.Fatalf("jobs wait: %v", err)
	}
	summary := out.(map[string]any)["summary"].(map[string]any)
	if summary["done"] != 1 || summary["failed"] != 2 || summary["timedOut"] != false {
		t.Fatalf("jobs summary = %+v", summary)
	}
}
