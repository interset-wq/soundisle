package api

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func actionTestService(t *testing.T) *Service {
	t.Helper()
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	return service
}

func actionRequest(t *testing.T, server *httptest.Server, path string, body any, headers map[string]string) (int, map[string]any) {
	t.Helper()
	raw, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	req, err := http.NewRequest(http.MethodPost, server.URL+path, bytes.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Music-Token", "test-token")
	req.Header.Set("Content-Type", "application/json")
	for key, value := range headers {
		req.Header.Set(key, value)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	payload, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(payload, &decoded); err != nil {
		t.Fatalf("%s returned non-JSON %d: %s: %v", path, resp.StatusCode, payload, err)
	}
	return resp.StatusCode, decoded
}

func TestActionResolveBatchRefsAndFidelity(t *testing.T) {
	service := actionTestService(t)
	searched := 0
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "QQ",
			search: func(query string) ([]model.Song, error) {
				searched++
				if query == "missing track" {
					return nil, nil
				}
				return []model.Song{
					{ID: "unrelated", Source: "qq", Name: "Other", Artist: "Nobody"},
					{
						ID: "song-1", Source: "qq", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
						Duration: 269, Bitrate: 320, IsVIP: true,
						Extra: map[string]string{"provider_only": "keep-me", "preview": "false"},
					},
				}, nil
			},
		}, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status, out := actionRequest(t, server, "/api/v1/actions/resolve", map[string]any{
		"queries": []string{"周杰伦 晴天", "missing track"},
		"sources": []string{"qq"},
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("resolve status = %d body = %v", status, out)
	}
	summary := out["summary"].(map[string]any)
	if summary["requested"].(float64) != 2 || summary["resolved"].(float64) != 1 || summary["failed"].(float64) != 1 {
		t.Fatalf("summary = %+v", summary)
	}
	items := out["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("items = %+v", items)
	}
	first := items[0].(map[string]any)
	if first["status"] != "resolved" || first["ref"] != "qq:song-1" {
		t.Fatalf("first item = %+v", first)
	}
	song := first["song"].(map[string]any)
	extra := song["extra"].(map[string]any)
	if extra["provider_only"] != "keep-me" || song["is_vip"] != true || song["album"] != "叶惠美" {
		t.Fatalf("raw fields lost: %+v", song)
	}
	second := items[1].(map[string]any)
	if second["status"] != "failed" || second["code"] != "no_match" || second["input"] != "missing track" {
		t.Fatalf("failed item = %+v", second)
	}
	if searched != 2 {
		t.Fatalf("searched = %d, want 2", searched)
	}
	if stored, ok := service.Refs.Get("qq:song-1"); !ok || stored.Extra["provider_only"] != "keep-me" {
		t.Fatalf("ref not stored: %+v %v", stored, ok)
	}

	// The ref resolves without carrying the song object again.
	status, out = actionRequest(t, server, "/api/v1/actions/resolve", map[string]any{
		"refs": []string{"qq:song-1"},
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("resolve ref status = %d body = %v", status, out)
	}
	songs := out["songs"].([]any)
	if len(songs) != 1 || songs[0].(map[string]any)["extra"].(map[string]any)["provider_only"] != "keep-me" {
		t.Fatalf("ref songs = %+v", songs)
	}
}

func TestActionResolveListsChartsAlbumsAndContinueOnError(t *testing.T) {
	service := actionTestService(t)
	songs := []model.Song{
		{ID: "1", Source: "qq", Name: "A", Artist: "X"},
		{ID: "2", Source: "qq", Name: "B", Artist: "Y"},
	}
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "QQ",
			topListSongs: func(string) ([]model.Song, error) { return songs, nil },
			albumSongs:   func(string) ([]model.Song, error) { return songs, nil },
		}, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status, out := actionRequest(t, server, "/api/v1/actions/resolve", map[string]any{
		"toplist": map[string]any{"source": "qq", "id": "26"},
		"album":   map[string]any{"source": "qq", "id": "alb-1"},
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("resolve selectors = %d %v", status, out)
	}
	// Same source/id songs collapse as duplicates instead of queuing twice.
	summary := out["summary"].(map[string]any)
	if summary["resolved"].(float64) != 2 || summary["duplicates"].(float64) != 2 {
		t.Fatalf("summary = %+v", summary)
	}

	// continueOnError=false aborts on the first failed input.
	status, out = actionRequest(t, server, "/api/v1/actions/resolve", map[string]any{
		"refs":            []string{"qq:missing", "qq:1"},
		"continueOnError": false,
	}, nil)
	if status != http.StatusUnprocessableEntity {
		t.Fatalf("status = %d body = %v", status, out)
	}
	errBody := out["error"].(map[string]any)
	if errBody["code"] != "unknown_ref" {
		t.Fatalf("error = %+v", errBody)
	}
}

func TestActionPlayOneCallIdempotencyAndQueueState(t *testing.T) {
	service := actionTestService(t)
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "QQ",
			search: func(query string) ([]model.Song, error) {
				return []model.Song{{ID: query, Source: "qq", Name: query, Artist: "Artist", Extra: map[string]string{"k": "v-" + query}}}, nil
			},
		}, nil
	}
	service.ApplyPlayerState(PlayerSnapshot{ClientID: "test-app", QueueLength: 0})
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go func() {
		var cursor int64
		for ctx.Err() == nil {
			commands, next := service.Player.Wait(ctx, cursor, 100*time.Millisecond)
			cursor = next
			if len(commands) == 0 {
				continue
			}
			snapshot := PlayerSnapshot{ClientID: "test-app", Playing: true, LastCommandID: cursor}
			for _, command := range commands {
				if command.Action == "queue_replace" {
					snapshot.Queue = command.Songs
					snapshot.QueueLength = len(command.Songs)
					if len(command.Songs) > 0 {
						song := command.Songs[0]
						snapshot.Song = &song
					}
				}
			}
			service.ApplyPlayerState(snapshot)
		}
	}()
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	body := map[string]any{
		"queries": []string{"one", "two"}, "sources": []string{"qq"},
		"mode": "replace", "loop": "playlist", "timeoutSeconds": 2,
		"idempotencyKey": "play-batch-1",
	}
	status, out := actionRequest(t, server, "/api/v1/actions/play", body, nil)
	if status != http.StatusOK {
		t.Fatalf("play status = %d body = %v", status, out)
	}
	summary := out["summary"].(map[string]any)
	if summary["resolved"].(float64) != 2 || summary["applied"] != true || summary["action"] != "queue_replace" {
		t.Fatalf("summary = %+v", summary)
	}
	queue := out["queue"].(map[string]any)
	if queue["queueLength"].(float64) != 2 {
		t.Fatalf("queue = %+v", queue)
	}
	queueSongs := queue["queue"].([]any)
	if queueSongs[0].(map[string]any)["extra"].(map[string]any)["k"] != "v-one" {
		t.Fatalf("queue songs lost fields: %+v", queueSongs)
	}
	if summary["commandId"].(float64) <= 0 {
		t.Fatalf("commandId = %v", summary["commandId"])
	}
	commandID := summary["commandId"].(float64)

	// Idempotent replay returns the cached response and does not enqueue another command.
	status, replay := actionRequest(t, server, "/api/v1/actions/play", body, nil)
	if status != http.StatusOK {
		t.Fatalf("replay status = %d body = %v", status, replay)
	}
	if replay["summary"].(map[string]any)["commandId"].(float64) != commandID {
		t.Fatalf("replay commandId = %v, want %v", replay["summary"], commandID)
	}
	service.Player.mu.Lock()
	nextID := service.Player.nextID
	service.Player.mu.Unlock()
	if nextID != int64(commandID) {
		t.Fatalf("replay enqueued a new command: nextID=%d commandID=%v", nextID, commandID)
	}

	// Header idempotency key is accepted too.
	status, _ = actionRequest(t, server, "/api/v1/actions/play", map[string]any{
		"queries": []string{"one"}, "sources": []string{"qq"}, "timeoutSeconds": 2,
	}, map[string]string{"Idempotency-Key": "play-one-1"})
	if status != http.StatusOK {
		t.Fatalf("header idempotency first status = %d", status)
	}
	status, _ = actionRequest(t, server, "/api/v1/actions/play", map[string]any{
		"queries": []string{"one"}, "sources": []string{"qq"}, "timeoutSeconds": 2,
	}, map[string]string{"Idempotency-Key": "play-one-1"})
	if status != http.StatusOK {
		t.Fatalf("header idempotency replay status = %d", status)
	}
}

func TestActionPlayPlayerUnavailableStructured(t *testing.T) {
	service := actionTestService(t)
	service.providerHook = func(source string) (*provider, error) {
		return &provider{id: source, name: "QQ", search: func(query string) ([]model.Song, error) {
			return []model.Song{{ID: "1", Source: "qq", Name: query, Artist: "Artist"}}, nil
		}}, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()
	status, out := actionRequest(t, server, "/api/v1/actions/play", map[string]any{
		"query": "one", "sources": []string{"qq"},
	}, nil)
	if status != http.StatusConflict {
		t.Fatalf("status = %d body = %v", status, out)
	}
	errBody := out["error"].(map[string]any)
	if errBody["code"] != "player_unavailable" || errBody["nextAction"] == "" {
		t.Fatalf("error = %+v", errBody)
	}
}

func TestActionDownloadDryRunBatchAndMetadataRules(t *testing.T) {
	service := actionTestService(t)
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "QQ",
			search: func(query string) ([]model.Song, error) {
				if query == "missing" {
					return nil, nil
				}
				return []model.Song{{
					ID: query, Source: "qq", Name: query, Artist: "Artist",
					Bitrate: 320, Extra: map[string]string{"custom": "keep"},
				}}, nil
			},
		}, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status, out := actionRequest(t, server, "/api/v1/actions/download", map[string]any{
		"queries": []string{"a", "missing", "b"}, "sources": []string{"qq"}, "dryRun": true,
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("dry run status = %d body = %v", status, out)
	}
	summary := out["summary"].(map[string]any)
	if summary["requested"].(float64) != 3 || summary["resolved"].(float64) != 2 ||
		summary["failed"].(float64) != 1 || summary["queued"].(float64) != 0 || out["dryRun"] != true {
		t.Fatalf("dry run = %+v", out)
	}
	if len(service.Downloads.List()) != 0 {
		t.Fatalf("dry run queued downloads: %+v", service.Downloads.List())
	}
	songs := out["songs"].([]any)
	if len(songs) != 2 || songs[0].(map[string]any)["extra"].(map[string]any)["custom"] != "keep" {
		t.Fatalf("dry run songs = %+v", songs)
	}

	// Bilibili videos require confirmed metadata before download.
	status, out = actionRequest(t, server, "/api/v1/actions/download", map[string]any{
		"songs": []model.Song{{
			ID: "bv1", Source: "bilibili", Name: "video title", Artist: "uploader",
			Extra: map[string]string{"needs_metadata": "true"},
		}},
	}, nil)
	if status != http.StatusUnprocessableEntity {
		t.Fatalf("bilibili status = %d body = %v", status, out)
	}
	if out["error"].(map[string]any)["code"] != "needs_metadata" {
		t.Fatalf("bilibili error = %+v", out)
	}
}

func TestActionImportPreviewCreateAndIdempotency(t *testing.T) {
	service := actionTestService(t)
	searches := 0
	musicDir := t.TempDir()
	pathOne := filepath.Join(musicDir, "one.mp3")
	pathTwo := filepath.Join(musicDir, "two.mp3")
	service.Library.entries[pathOne] = &localEntry{
		path: pathOne, song: model.Song{ID: "local:" + pathOne, Source: "local", Name: "One", Artist: "Artist", Link: pathOne},
	}
	service.Library.entries[pathTwo] = &localEntry{
		path: pathTwo, song: model.Song{ID: "local:" + pathTwo, Source: "local", Name: "Two", Artist: "Artist", Link: pathTwo},
	}
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "QQ",
			search: func(query string) ([]model.Song, error) {
				searches++
				if strings.Contains(query, "Nothing Here") {
					return nil, nil
				}
				parts := strings.SplitN(query, " - ", 2)
				name, artist := query, "Artist"
				if len(parts) == 2 {
					artist, name = parts[0], parts[1]
				}
				return []model.Song{{ID: query, Source: "qq", Name: name, Artist: artist}}, nil
			},
		}, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()
	before := len(service.Store.Collections())

	// Dry run default: no playlist is created.
	status, preview := actionRequest(t, server, "/api/v1/actions/import", map[string]any{
		"kind": "list", "text": "Artist - One\nArtist - Two\nNothing Here", "limit": 3,
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("preview status = %d body = %v", status, preview)
	}
	if preview["playlist"] != nil || len(service.Store.Collections()) != before {
		t.Fatalf("dry run created a playlist: %v", preview["playlist"])
	}
	summary := preview["summary"].(map[string]any)
	if summary["matched"].(float64) != 2 || summary["failed"].(float64) != 1 {
		t.Fatalf("preview summary = %+v", summary)
	}

	// Same idempotency key creates one collection and replays the response.
	createBody := map[string]any{
		"kind": "list", "text": "Artist - One\nArtist - Two\nNothing Here",
		"create": "Imported List", "idempotencyKey": "import-list-1",
	}
	status, created := actionRequest(t, server, "/api/v1/actions/import", createBody, nil)
	if status != http.StatusOK {
		t.Fatalf("create status = %d body = %v", status, created)
	}
	playlist := created["playlist"].(map[string]any)
	playlistID := playlist["id"].(string)
	if playlist["songs"].(float64) != 2 || len(service.Store.Collections()) != before+1 {
		t.Fatalf("created = %+v collections=%d", created, len(service.Store.Collections()))
	}
	status, replay := actionRequest(t, server, "/api/v1/actions/import", createBody, nil)
	if status != http.StatusOK {
		t.Fatalf("replay status = %d body = %v", status, replay)
	}
	if replay["playlist"].(map[string]any)["id"].(string) != playlistID ||
		len(service.Store.Collections()) != before+1 {
		t.Fatalf("replay created another playlist: %+v", replay)
	}
	if searches < 1 {
		t.Fatalf("searches = %d, want the unmatched line searched", searches)
	}
}

func TestActionLibraryMetaBatchAndDryRunTrash(t *testing.T) {
	service := actionTestService(t)
	musicDir := filepath.Join(t.TempDir(), "Music")
	if err := os.MkdirAll(musicDir, 0o755); err != nil {
		t.Fatal(err)
	}
	settings := service.Store.Settings()
	settings.DownloadDir = musicDir
	if _, err := service.Store.UpdateSettings(settings); err != nil {
		t.Fatal(err)
	}
	pathA := filepath.Join(musicDir, "a.mp3")
	pathB := filepath.Join(musicDir, "b.mp3")
	for _, path := range []string{pathA, pathB} {
		if err := os.WriteFile(path, []byte("not real audio"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	service.Library.entries[pathA] = &localEntry{
		path: pathA, song: model.Song{ID: "local:" + pathA, Source: "local", Name: "Old A", Artist: "Artist A", Extra: map[string]string{"path": pathA}},
	}
	service.Library.entries[pathB] = &localEntry{
		path: pathB, song: model.Song{ID: "local:" + pathB, Source: "local", Name: "Old B", Artist: "Artist B", Extra: map[string]string{"path": pathB}},
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status, out := actionRequest(t, server, "/api/v1/actions/library", map[string]any{
		"action": "meta", "paths": []string{pathA, pathB}, "artist": "New Artist",
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("meta status = %d body = %v", status, out)
	}
	summary := out["summary"].(map[string]any)
	if summary["done"].(float64) != 2 || summary["failed"].(float64) != 0 {
		t.Fatalf("meta summary = %+v", summary)
	}
	songA, _ := service.Library.SongByPath(pathA)
	songB, _ := service.Library.SongByPath(pathB)
	if songA.Name != "Old A" || songA.Artist != "New Artist" || songB.Name != "Old B" || songB.Artist != "New Artist" {
		t.Fatalf("meta result A=%+v B=%+v", songA, songB)
	}

	// Trash defaults to dry run and leaves the file in place.
	status, out = actionRequest(t, server, "/api/v1/actions/library", map[string]any{
		"action": "trash", "paths": []string{pathA},
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("trash status = %d body = %v", status, out)
	}
	if out["applied"] != false {
		t.Fatalf("trash defaulted to apply: %+v", out)
	}
	if _, err := os.Stat(pathA); err != nil {
		t.Fatalf("dry-run trash moved the file: %v", err)
	}

	// Apply quarantines the file.
	status, out = actionRequest(t, server, "/api/v1/actions/library", map[string]any{
		"action": "trash", "paths": []string{pathA}, "apply": true,
		"idempotencyKey": "trash-a",
	}, nil)
	if status != http.StatusOK || out["applied"] != true {
		t.Fatalf("trash apply status=%d body=%v", status, out)
	}
	if _, err := os.Stat(pathA); !os.IsNotExist(err) {
		t.Fatalf("file still exists after trash: %v", err)
	}
	if _, err := os.Stat(pathA + ".trash"); err != nil {
		t.Fatalf("quarantined file missing: %v", err)
	}
}

func TestActionBatchTwentyFiveItemsOneHTTPCall(t *testing.T) {
	service := actionTestService(t)
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "QQ",
			search: func(query string) ([]model.Song, error) {
				if query == "item-7" {
					return nil, nil
				}
				return []model.Song{{ID: query, Source: "qq", Name: query, Artist: "Artist"}}, nil
			},
		}, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()
	queries := make([]string, 0, 25)
	for i := 0; i < 25; i++ {
		queries = append(queries, fmt.Sprintf("item-%d", i))
	}
	status, out := actionRequest(t, server, "/api/v1/actions/download", map[string]any{
		"queries": queries, "sources": []string{"qq"}, "dryRun": true,
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("status = %d body = %v", status, out)
	}
	summary := out["summary"].(map[string]any)
	if summary["requested"].(float64) != 25 || summary["resolved"].(float64) != 24 || summary["failed"].(float64) != 1 {
		t.Fatalf("summary = %+v", summary)
	}
	if len(out["items"].([]any)) != 25 || len(out["songs"].([]any)) != 24 {
		t.Fatalf("items=%d songs=%d", len(out["items"].([]any)), len(out["songs"].([]any)))
	}
}
