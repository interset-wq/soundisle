package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func num(value any) int {
	switch v := value.(type) {
	case float64:
		return int(v)
	case int:
		return v
	}
	return 0
}

func anyList(t *testing.T, value any) []any {
	t.Helper()
	if list, ok := value.([]any); ok {
		return list
	}
	raw, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	var list []any
	if err := json.Unmarshal(raw, &list); err != nil {
		t.Fatal(err)
	}
	return list
}

func TestMCPFindBatchQueriesViaActionAndDownloadRefs(t *testing.T) {
	findCalls := 0
	downloadCalls := 0
	var findBody map[string]any
	var downloadBody map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/actions/find":
			findCalls++
			if err := json.NewDecoder(r.Body).Decode(&findBody); err != nil {
				t.Errorf("decode find body: %v", err)
			}
			items := []map[string]any{}
			for _, q := range []string{"one", "two"} {
				song := model.Song{
					ID: "song-" + q, Source: "qq", Name: q + " title", Artist: "Artist",
					Bitrate: 320, IsVIP: true, IsInvalid: false,
					Extra: map[string]string{"custom": "keep-me", "album": "raw"},
				}
				items = append(items, map[string]any{
					"query": q, "status": "resolved", "refs": []string{"qq:song-" + q},
					"result": SearchResponse{Results: []model.Song{song}, Total: 1},
				})
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"queries": 2, "failed": 0},
				"items":   items,
			})
		case "/api/v1/actions/download":
			downloadCalls++
			if err := json.NewDecoder(r.Body).Decode(&downloadBody); err != nil {
				t.Errorf("decode download body: %v", err)
			}
			tasks := []coreapi.DownloadTask{{
				ID: "dl_1", Name: "one title", Source: "qq", Status: "waiting",
			}}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary":  map[string]any{"requested": 1, "resolved": 1, "failed": 0, "queued": 1, "done": 0},
				"items":    []map[string]any{{"input": "qq:song-one", "kind": "ref", "status": "resolved"}},
				"tasks":    tasks,
				"timedOut": false,
			})
		case "/api/v1/downloads":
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
	if findCalls != 1 {
		t.Fatalf("find action calls = %d, want 1", findCalls)
	}
	queries, _ := findBody["queries"].([]any)
	if len(queries) != 2 {
		t.Fatalf("find body queries = %#v", findBody["queries"])
	}
	batch := found.(map[string]any)
	summary := batch["summary"].(map[string]any)
	if num(summary["queries"]) != 2 || num(summary["failed"]) != 0 {
		t.Fatalf("find summary = %+v", summary)
	}
	items := batch["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("find items = %+v", items)
	}
	firstItem := items[0].(map[string]any)
	firstResult := firstItem["result"].(map[string]any)
	results := firstResult["results"].([]any)
	songMap := results[0].(map[string]any)
	extra := songMap["extra"].(map[string]any)
	if extra["custom"] != "keep-me" || songMap["is_vip"] != true {
		t.Fatalf("raw search fields dropped: %+v", songMap)
	}

	// The ref source:id returned by find is passed straight to the download action.
	out, err := srv.callTool(context.Background(), "download", map[string]any{
		"refs": []any{"qq:song-one"},
		"wait": true,
	})
	if err != nil {
		t.Fatalf("download ref: %v", err)
	}
	if downloadCalls != 1 {
		t.Fatalf("download action calls = %d, want 1", downloadCalls)
	}
	refs, _ := downloadBody["refs"].([]any)
	if len(refs) != 1 || refs[0] != "qq:song-one" || downloadBody["wait"] != false {
		t.Fatalf("download body = %+v", downloadBody)
	}
	result := out.(map[string]any)
	resultSummary := result["summary"].(map[string]any)
	if num(resultSummary["resolved"]) != 1 || num(resultSummary["queued"]) != 1 || num(resultSummary["done"]) != 1 {
		t.Fatalf("download summary = %+v", resultSummary)
	}
	tasks := anyList(t, result["tasks"])
	task := tasks[0].(map[string]any)
	if task["status"] != "done" || task["path"] != "/music/one.mp3" || num(task["actualBitrate"]) != 320 {
		t.Fatalf("download tasks = %+v", tasks)
	}
}

func TestMCPDownloadBatchQueriesOneCallPartialFailure(t *testing.T) {
	actionCalls := 0
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/actions/download":
			actionCalls++
			_ = json.NewDecoder(r.Body).Decode(&body)
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"requested": 2, "resolved": 1, "failed": 1, "queued": 1, "done": 0},
				"items": []map[string]any{
					{"input": "晴天 周杰伦", "kind": "query", "status": "resolved"},
					{"input": "missing track", "kind": "query", "status": "failed", "code": "no_match", "error": "no match for \"missing track\""},
				},
				"tasks":    []coreapi.DownloadTask{{ID: "dl_1", Status: "waiting"}},
				"timedOut": false,
			})
		case "/api/v1/downloads":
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
	if actionCalls != 1 {
		t.Fatalf("action calls = %d, want one batch call", actionCalls)
	}
	queries, _ := body["queries"].([]any)
	if len(queries) != 2 || body["wait"] != false {
		t.Fatalf("body = %+v", body)
	}
	payload := out.(map[string]any)
	summary := payload["summary"].(map[string]any)
	if num(summary["requested"]) != 2 || num(summary["resolved"]) != 1 || num(summary["failed"]) != 1 ||
		num(summary["queued"]) != 1 || num(summary["done"]) != 1 {
		t.Fatalf("summary = %+v", summary)
	}
	items := payload["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("items = %+v", items)
	}
	failed := items[1].(map[string]any)
	if failed["status"] != "failed" || failed["input"] != "missing track" || failed["code"] != "no_match" {
		t.Fatalf("failed item = %+v", failed)
	}
}

func TestMCPDownloadQualityPolicyForwardedAndReported(t *testing.T) {
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/actions/download" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{"requested": 1, "resolved": 1, "failed": 0, "queued": 1},
			"items":   []map[string]any{{"input": "hit", "kind": "query", "status": "resolved"}},
			"tasks": []coreapi.DownloadTask{{
				ID: "dl_1", Status: "waiting", Profile: "high", RequestedFormat: "mp3",
				RequestedTier: "high", TargetBitrate: 192,
				ChosenTier: "high", SourceFormat: "mp3", OutputFormat: "mp3",
				TranscodeNeeded: true, QualityReason: "direct mp3 tier unavailable",
			}},
			"timedOut": false,
		})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	out, err := srv.callTool(context.Background(), "download", map[string]any{
		"query": "hit", "profile": "high", "format": "mp3", "tier": "high",
		"bitrate": 192, "minBitrate": 128, "preferLossless": true,
	})
	if err != nil {
		t.Fatalf("download quality policy: %v", err)
	}
	if body["profile"] != "high" || body["format"] != "mp3" || body["tier"] != "high" {
		t.Fatalf("body quality fields = %+v", body)
	}
	if num(body["bitrate"]) != 192 || num(body["minBitrate"]) != 128 || body["preferLossless"] != true {
		t.Fatalf("body quality options = %+v", body)
	}
	tasks := anyList(t, out.(map[string]any)["tasks"])
	task := tasks[0].(map[string]any)
	if task["profile"] != "high" || task["requestedFormat"] != "mp3" || task["chosenTier"] != "high" ||
		task["sourceFormat"] != "mp3" || task["outputFormat"] != "mp3" ||
		task["transcodeNeeded"] != true || task["qualityReason"] == "" {
		t.Fatalf("task quality report = %+v", task)
	}
}

func TestMCPDownloadNoMatchReturnsStructuredError(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/actions/download" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusUnprocessableEntity)
		_ = json.NewEncoder(w).Encode(map[string]any{
			"error": map[string]any{
				"code": "no_match", "message": "no match for \"nothing\"",
				"hint": "Try different keywords or call find", "nextAction": "Call find and pass the full song object",
			},
			"details": map[string]any{"items": []map[string]any{{
				"input": "nothing", "kind": "query", "status": "failed", "code": "no_match",
			}}},
		})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	_, err := srv.callTool(context.Background(), "download", map[string]any{"query": "nothing"})
	var te *toolError
	if !errors.As(err, &te) || te.Code != "no_match" || te.Hint == "" || te.Details == nil {
		t.Fatalf("error = %#v, want structured no_match with hint/details", err)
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
	var playBody map[string]any
	calls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/actions/play" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
			return
		}
		calls++
		if err := json.NewDecoder(r.Body).Decode(&playBody); err != nil {
			t.Errorf("decode play body: %v", err)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{
				"requested": 2, "resolved": 2, "failed": 0, "commandId": 5,
				"action": "queue_replace", "applied": true,
			},
			"items": []map[string]any{
				{"input": "first", "kind": "query", "status": "resolved", "ref": "qq:1"},
				{"input": "second", "kind": "query", "status": "resolved", "ref": "qq:2"},
			},
			"command": coreapi.PlayerCommand{ID: 5, Action: "queue_replace", Loop: "playlist"},
			"applied": true,
			"queue": map[string]any{
				"available": true, "queueLength": 2, "lastCommandId": 5,
				"queue": []model.Song{
					{ID: "id-first", Source: "qq", Name: "first", Artist: "Artist"},
					{ID: "id-second", Source: "qq", Name: "second", Artist: "Artist"},
				},
			},
		})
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
	if calls != 1 {
		t.Fatalf("action calls = %d, want 1", calls)
	}
	if playBody["mode"] != "replace" || playBody["loop"] != "playlist" {
		t.Fatalf("play body = %+v", playBody)
	}
	queries, _ := playBody["queries"].([]any)
	if len(queries) != 2 {
		t.Fatalf("play queries = %#v", playBody["queries"])
	}
	payload := out.(map[string]any)
	summary := payload["summary"].(map[string]any)
	if num(summary["resolved"]) != 2 || summary["applied"] != true || summary["action"] != "queue_replace" {
		t.Fatalf("summary = %+v", summary)
	}
	if payload["applied"] != true {
		t.Fatalf("applied = %v", payload["applied"])
	}
	queue := payload["queue"].(map[string]any)
	if num(queue["queueLength"]) != 2 || len(queue["queue"].([]any)) != 2 {
		t.Fatalf("queue = %+v", queue)
	}
}

func TestMCPPlaylistDeleteNeedsConfirmation(t *testing.T) {
	deleteCalls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodDelete && len(r.URL.Path) > len("/api/v1/collections/") && r.URL.Path[:len("/api/v1/collections/")] == "/api/v1/collections/" {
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

func TestMCPPlaylistAddUsesResolveAction(t *testing.T) {
	resolveCalls := 0
	var addBody map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/collections/pl_1":
			_ = json.NewEncoder(w).Encode(coreapi.Collection{ID: "pl_1", Name: "Local"})
		case "/api/v1/actions/resolve":
			resolveCalls++
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			sources, _ := body["sources"].([]any)
			if len(sources) != 1 || sources[0] != "local" {
				t.Errorf("resolve sources = %#v, want [local]", body["sources"])
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"requested": 1, "resolved": 1, "failed": 0},
				"items":   []map[string]any{{"input": "晴天", "status": "resolved"}},
				"songs": []model.Song{{
					ID: "local:/music/qingtian.mp3", Source: "local", Name: "晴天", Artist: "周杰伦",
				}},
			})
		case "/api/v1/collections/pl_1/songs":
			if err := json.NewDecoder(r.Body).Decode(&addBody); err != nil {
				t.Errorf("decode add body: %v", err)
			}
			_ = json.NewEncoder(w).Encode(coreapi.Collection{
				ID: "pl_1", Name: "Local", Songs: []model.Song{{
					ID: "local:/music/qingtian.mp3", Source: "local", Name: "晴天", Artist: "周杰伦",
				}},
			})
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	out, err := srv.callTool(context.Background(), "playlists", map[string]any{
		"action": "add", "id": "pl_1", "query": "晴天",
	})
	if err != nil {
		t.Fatalf("playlists add: %v", err)
	}
	if resolveCalls != 1 {
		t.Fatalf("resolve calls = %d, want 1", resolveCalls)
	}
	songs, _ := addBody["songs"].([]any)
	if len(songs) != 1 || songs[0].(map[string]any)["source"] != "local" {
		t.Fatalf("add body = %+v", addBody)
	}
	payload := out.(map[string]any)
	if payload["summary"] == nil || payload["collection"] == nil {
		t.Fatalf("playlists add result = %+v", payload)
	}
}

func TestMCPDownloadBatchTwentyFiveItemsProgressOneToolCall(t *testing.T) {
	actionCalls := 0
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/actions/download":
			actionCalls++
			_ = json.NewDecoder(r.Body).Decode(&body)
			items := make([]map[string]any, 0, 25)
			for i := 0; i < 25; i++ {
				status := "resolved"
				if i == 7 {
					status = "failed"
				}
				items = append(items, map[string]any{"input": "q", "kind": "query", "status": status})
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary":  map[string]any{"requested": 25, "resolved": 24, "failed": 1, "queued": 1},
				"items":    items,
				"tasks":    []coreapi.DownloadTask{{ID: "dl_1", Status: "waiting"}},
				"timedOut": false,
			})
		case "/api/v1/downloads":
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{{
				ID: "dl_1", Status: "done", Path: "/music/x.mp3",
			}}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	queries := make([]any, 0, 25)
	for i := 0; i < 25; i++ {
		queries = append(queries, "q")
	}
	params, _ := json.Marshal(map[string]any{
		"name": "download",
		"arguments": map[string]any{
			"queries": queries, "wait": true,
		},
		"_meta": map[string]any{"progressToken": "p1"},
	})
	line := `{"jsonrpc":"2.0","id":1,"method":"tools/call","params":` + string(params) + `}`
	var out bytes.Buffer
	if err := srv.serve(context.Background(), strings.NewReader(line+"\n"), &out); err != nil {
		t.Fatalf("serve: %v", err)
	}
	if actionCalls != 1 {
		t.Fatalf("action calls = %d, want one batch call", actionCalls)
	}
	bodyQueries, _ := body["queries"].([]any)
	if len(bodyQueries) != 25 {
		t.Fatalf("body queries = %d, want 25", len(bodyQueries))
	}
	sawProgress := false
	var response map[string]any
	for _, raw := range strings.Split(strings.TrimSpace(out.String()), "\n") {
		var msg map[string]any
		if err := json.Unmarshal([]byte(raw), &msg); err != nil {
			t.Fatalf("line is not JSON: %s: %v", raw, err)
		}
		if msg["method"] == "notifications/progress" {
			params := msg["params"].(map[string]any)
			if params["progressToken"] == "p1" && params["total"] == float64(100) {
				sawProgress = true
			}
			continue
		}
		if num(msg["id"]) == 1 {
			response = msg
		}
	}
	if !sawProgress {
		t.Fatalf("no progress notification with token p1 in output:\n%s", out.String())
	}
	if response == nil {
		t.Fatalf("no response in output:\n%s", out.String())
	}
	result := response["result"].(map[string]any)
	if result["isError"] != false {
		t.Fatalf("result = %+v", result)
	}
	structured := result["structuredContent"].(map[string]any)
	summary := structured["summary"].(map[string]any)
	if num(summary["requested"]) != 25 || num(summary["resolved"]) != 24 || num(summary["failed"]) != 1 ||
		num(summary["done"]) != 1 || structured["timedOut"] != false {
		t.Fatalf("structured = %+v", structured)
	}
}

func TestMCPDownloadWaitCancellation(t *testing.T) {
	polled := make(chan struct{}, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/actions/download":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"requested": 1, "resolved": 1, "failed": 0, "queued": 1},
				"items":   []map[string]any{{"input": "x", "status": "resolved"}},
				"tasks":   []coreapi.DownloadTask{{ID: "dl_1", Status: "waiting"}},
			})
		case "/api/v1/downloads":
			select {
			case polled <- struct{}{}:
			default:
			}
			_ = json.NewEncoder(w).Encode(DownloadsResponse{Tasks: []coreapi.DownloadTask{{
				ID: "dl_1", Status: "downloading", Total: 100, Received: 10,
			}}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	reader, writer := io.Pipe()
	var out bytes.Buffer
	done := make(chan error, 1)
	go func() {
		done <- srv.serve(context.Background(), reader, &out)
	}()
	requestLine := `{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"download","arguments":{"query":"x","wait":true,"timeoutSeconds":30}}}` + "\n"
	if _, err := io.WriteString(writer, requestLine); err != nil {
		t.Fatal(err)
	}
	select {
	case <-polled:
	case <-time.After(3 * time.Second):
		t.Fatal("server never polled /api/v1/downloads")
	}
	if _, err := io.WriteString(writer, `{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":7}}`+"\n"); err != nil {
		t.Fatal(err)
	}
	_ = writer.Close()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("serve: %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("canceled wait did not finish")
	}
	foundCanceled := false
	for _, raw := range strings.Split(strings.TrimSpace(out.String()), "\n") {
		var msg map[string]any
		if err := json.Unmarshal([]byte(raw), &msg); err != nil {
			continue
		}
		if num(msg["id"]) != 7 {
			continue
		}
		result := msg["result"].(map[string]any)
		if result["isError"] != true {
			t.Fatalf("result = %+v", result)
		}
		structured := result["structuredContent"].(map[string]any)
		if structured["error"].(map[string]any)["code"] == "canceled" {
			foundCanceled = true
		}
	}
	if !foundCanceled {
		t.Fatalf("expected canceled structured error, output:\n%s", out.String())
	}
}

func TestMCPPromptsResourcesAndPagination(t *testing.T) {
	srv := &mcpServer{}
	listed, rpcErr := srv.handle(context.Background(), rpcRequest{JSONRPC: "2.0", Method: "resources/list"})
	if rpcErr != nil {
		t.Fatalf("resources/list: %+v", rpcErr)
	}
	resources := listed.(map[string]any)["resources"].([]map[string]any)
	if len(resources) != 5 {
		t.Fatalf("resources = %d, want 5", len(resources))
	}
	promptsResult, rpcErr := srv.handle(context.Background(), rpcRequest{JSONRPC: "2.0", Method: "prompts/list"})
	if rpcErr != nil {
		t.Fatalf("prompts/list: %+v", rpcErr)
	}
	prompts := promptsResult.(map[string]any)["prompts"].([]map[string]any)
	if len(prompts) != 6 {
		t.Fatalf("prompts = %d, want 6", len(prompts))
	}
	for _, prompt := range prompts {
		name := prompt["name"].(string)
		params, _ := json.Marshal(map[string]any{
			"name": name, "arguments": map[string]any{"request": "周杰伦 晴天"},
		})
		resp, rpcErr := srv.handle(context.Background(), rpcRequest{
			JSONRPC: "2.0", Method: "prompts/get", Params: params,
		})
		if rpcErr != nil {
			t.Fatalf("prompts/get %s: %+v", name, rpcErr)
		}
		if len(resp.(map[string]any)["messages"].([]map[string]any)) != 1 {
			t.Fatalf("prompts/get %s messages = %v", name, resp)
		}
	}
	page, next, err := paginateMCP(mcpTools(), json.RawMessage(`{"cursor":"7"}`))
	if err != nil || len(page) != 3 || next != "" {
		t.Fatalf("pagination page=%d next=%q err=%v", len(page), next, err)
	}
	if _, _, err := paginateMCP(mcpTools(), json.RawMessage(`{"cursor":"bad"}`)); err == nil {
		t.Fatal("invalid cursor must fail")
	}
}

func TestMCPSystemResolveAndImportAndLibraryUseCoreActions(t *testing.T) {
	seen := map[string]map[string]any{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		seen[r.URL.Path] = body
		switch r.URL.Path {
		case "/api/v1/actions/stream":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"resolved": 1, "resolvedStreams": 1, "failedStreams": 0},
				"items": []map[string]any{{
					"input": "qq:1", "status": "resolved",
					"stream": map[string]any{"url": "/api/v1/stream/tok", "ext": "mp3"},
				}},
			})
		case "/api/v1/actions/import":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary":  map[string]any{"matched": 1, "failed": 0},
				"items":    []map[string]any{{"line": "Artist - One", "status": "resolved"}},
				"total":    1,
				"matched":  []model.Song{{ID: "1", Source: "qq", Name: "One", Artist: "Artist"}},
				"missing":  []string{},
				"results":  []map[string]any{{"line": "Artist - One", "status": "resolved"}},
				"playlist": map[string]any{"id": "pl_new", "name": "Imported", "songs": 1},
			})
		case "/api/v1/actions/library":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"summary": map[string]any{"done": 1, "failed": 0},
				"items":   []map[string]any{{"path": "/music/a.mp3", "status": "resolved"}},
				"song":    model.Song{ID: "local:/music/a.mp3", Source: "local", Name: "A"},
			})
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}

	resolved, err := srv.callTool(context.Background(), "system", map[string]any{
		"action": "resolve", "queries": []any{"晴天"},
	})
	if err != nil {
		t.Fatalf("system resolve: %v", err)
	}
	stream := resolved.(map[string]any)["items"].([]any)[0].(map[string]any)["stream"].(map[string]any)
	if stream["url"] != server.URL+"/api/v1/stream/tok" {
		t.Fatalf("stream url = %v", stream["url"])
	}
	if _, err := srv.callTool(context.Background(), "playlists", map[string]any{
		"action": "import_list", "text": "Artist - One", "create": "Imported",
	}); err != nil {
		t.Fatalf("import_list: %v", err)
	}
	if seen["/api/v1/actions/import"]["kind"] != "list" || seen["/api/v1/actions/import"]["create"] != "Imported" {
		t.Fatalf("import body = %+v", seen["/api/v1/actions/import"])
	}
	if _, err := srv.callTool(context.Background(), "library", map[string]any{
		"action": "meta", "path": "/music/a.mp3", "artist": "New Artist",
	}); err != nil {
		t.Fatalf("library meta: %v", err)
	}
	if seen["/api/v1/actions/library"]["action"] != "meta" || seen["/api/v1/actions/library"]["artist"] != "New Artist" {
		t.Fatalf("library body = %+v", seen["/api/v1/actions/library"])
	}
}

func TestMCPPlayerBatchQueueRemoveAndJobsWait(t *testing.T) {
	var commandBody map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/player/commands":
			if err := json.NewDecoder(r.Body).Decode(&commandBody); err != nil {
				t.Errorf("decode command: %v", err)
			}
			_ = json.NewEncoder(w).Encode(coreapi.PlayerCommand{ID: 9, Action: "queue_remove"})
		case "/api/v1/queue":
			_ = json.NewEncoder(w).Encode(QueueState{Available: true, LastCommandID: 9})
		case "/api/v1/downloads":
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
