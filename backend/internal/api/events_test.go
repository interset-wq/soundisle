package api

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func TestEventHubReplayAndFilter(t *testing.T) {
	hub := NewEventHub(10)
	if got := hub.Cursor(); got != 0 {
		t.Fatalf("fresh cursor = %d, want 0", got)
	}
	hub.Publish("download.started", map[string]any{"id": "dl-1"})
	hub.Publish("playback.changed", map[string]any{"playing": true})
	hub.Publish("download.done", map[string]any{"id": "dl-1"})
	if hub.Cursor() != 3 {
		t.Fatalf("cursor = %d, want 3", hub.Cursor())
	}

	all := hub.Since(0, nil, 0)
	if len(all) != 3 {
		t.Fatalf("replayed %d events, want 3", len(all))
	}
	if all[0].Seq != 1 || all[2].Seq != 3 {
		t.Fatalf("unexpected sequence numbers: %+v", all)
	}

	downloads := hub.Since(0, eventMatcher("download"), 0)
	if len(downloads) != 2 || downloads[0].Type != "download.started" || downloads[1].Type != "download.done" {
		t.Fatalf("download prefix filter = %+v", downloads)
	}
	exact := hub.Since(1, eventMatcher("playback.changed,download.done"), 0)
	if len(exact) != 2 || exact[0].Type != "playback.changed" {
		t.Fatalf("exact filter after seq 1 = %+v", exact)
	}
	if limited := hub.Since(0, nil, 1); len(limited) != 1 {
		t.Fatalf("limit = %d events, want 1", len(limited))
	}
}

func TestEventHubBufferIsBounded(t *testing.T) {
	hub := NewEventHub(3)
	for i := 0; i < 5; i++ {
		hub.Publish("download.progress", nil)
	}
	events := hub.Since(0, nil, 0)
	if len(events) != 3 {
		t.Fatalf("buffer kept %d events, want 3", len(events))
	}
	if events[0].Seq != 3 || events[2].Seq != 5 {
		t.Fatalf("oldest kept seq = %d, want 3", events[0].Seq)
	}
}

func TestEventHubWaitWakesOnPublish(t *testing.T) {
	hub := NewEventHub(10)
	cursor := hub.Cursor()
	go func() {
		time.Sleep(30 * time.Millisecond)
		hub.Publish("download.done", map[string]any{"id": "dl-9"})
	}()
	events, next, timedOut := hub.Wait(context.Background(), cursor, eventMatcher("download.done"), 2*time.Second)
	if timedOut || len(events) != 1 || events[0].Type != "download.done" {
		t.Fatalf("Wait = %+v timedOut=%v, want one download.done", events, timedOut)
	}
	if next != events[0].Seq {
		t.Fatalf("cursor = %d, want %d", next, events[0].Seq)
	}

	events, _, timedOut = hub.Wait(context.Background(), next, nil, 30*time.Millisecond)
	if !timedOut || len(events) != 0 {
		t.Fatalf("empty Wait = %+v timedOut=%v, want timeout", events, timedOut)
	}
}

func TestEventHubWaitReturnsBufferedEvents(t *testing.T) {
	hub := NewEventHub(10)
	hub.Publish("download.done", nil)
	events, _, timedOut := hub.Wait(context.Background(), 0, nil, time.Second)
	if timedOut || len(events) != 1 {
		t.Fatalf("buffered Wait = %+v timedOut=%v", events, timedOut)
	}
}

func TestRecentEventsHTTP(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	call := func(path string) (*http.Response, []byte) {
		t.Helper()
		req, err := http.NewRequest(http.MethodGet, server.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		raw, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		return resp, raw
	}

	// A player report marks the app as connected and must publish exactly the
	// fields agents need to react to a track change.
	req, _ := http.NewRequest(http.MethodPut, server.URL+"/api/v1/player", strings.NewReader(
		`{"clientId":"app-1","playing":true,"song":{"id":"1","name":"稻香","source":"kugou"},"queueLength":2,"index":0}`))
	req.Header.Set("X-Music-Token", "test-token")
	req.Header.Set("Content-Type", "application/json")
	putResp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	putResp.Body.Close()
	if putResp.StatusCode != http.StatusOK {
		t.Fatalf("PUT /api/v1/player = %d", putResp.StatusCode)
	}

	resp, raw := call("/api/v1/events/recent?since=0&type=playback.changed")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET recent events = %d, body %s", resp.StatusCode, raw)
	}
	var payload struct {
		Events []Event `json:"events"`
		Cursor int64   `json:"cursor"`
	}
	if err := json.Unmarshal(raw, &payload); err != nil {
		t.Fatalf("decode events: %v", err)
	}
	if len(payload.Events) != 1 || payload.Events[0].Type != "playback.changed" {
		t.Fatalf("events = %+v", payload.Events)
	}
	data, ok := payload.Events[0].Data.(map[string]any)
	if !ok {
		t.Fatalf("data = %#v, want an object", payload.Events[0].Data)
	}
	player, ok := data["player"].(map[string]any)
	if !ok || player["playing"] != true {
		t.Fatalf("player data = %#v", data["player"])
	}
	if payload.Cursor != payload.Events[0].Seq {
		t.Fatalf("cursor = %d, want %d", payload.Cursor, payload.Events[0].Seq)
	}

	// Live-only reads (no since) must not replay the old event.
	_, raw = call("/api/v1/events/recent?type=playback.changed")
	if err := json.Unmarshal(raw, &payload); err != nil {
		t.Fatalf("decode live events: %v", err)
	}
	if len(payload.Events) != 0 {
		t.Fatalf("live read replayed %d events", len(payload.Events))
	}
}

func TestEventsSSEStream(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	service.Events.Publish("download.done", map[string]any{"task": map[string]any{"id": "dl-1", "status": "done"}})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, server.URL+"/api/v1/events?since=0&limit=1", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Music-Token", "test-token")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("SSE status = %d", resp.StatusCode)
	}
	if got := resp.Header.Get("Content-Type"); !strings.HasPrefix(got, "text/event-stream") {
		t.Fatalf("content type = %q", got)
	}

	scanner := bufio.NewScanner(resp.Body)
	var id, eventType, dataLine string
	for scanner.Scan() {
		line := scanner.Text()
		switch {
		case strings.HasPrefix(line, "id: "):
			id = strings.TrimPrefix(line, "id: ")
		case strings.HasPrefix(line, "event: "):
			eventType = strings.TrimPrefix(line, "event: ")
		case strings.HasPrefix(line, "data: "):
			dataLine = strings.TrimPrefix(line, "data: ")
		}
		if id != "" && eventType != "" && dataLine != "" {
			break
		}
	}
	if id != "1" || eventType != "download.done" {
		t.Fatalf("SSE id=%q type=%q", id, eventType)
	}
	var event Event
	if err := json.Unmarshal([]byte(dataLine), &event); err != nil {
		t.Fatalf("decode SSE data: %v", err)
	}
	if event.Type != "download.done" || event.Seq != 1 {
		t.Fatalf("SSE event = %+v", event)
	}
}

func TestDownloadChangesEmitEvents(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	hub := NewEventHub(50)
	publisher := newDownloadEventPublisher(hub)
	m := newTestDownloadManager(t, dir, store)
	m.SetNotifier(publisher.handle)

	m.tasks["dl-1"] = &DownloadTask{
		ID: "dl-1", Name: "Low", Artist: "Tester", Status: "waiting",
		CreatedAt: time.Now(), Total: 1000, Song: model.Song{ID: "1", Source: "local", Name: "Low"},
	}
	m.order = []string{"dl-1"}

	m.Update("dl-1", func(task *DownloadTask) { task.Status = "downloading" })
	m.Update("dl-1", func(task *DownloadTask) { task.Received = 100 })
	// The second progress update lands inside the throttle window and is not
	// published separately.
	m.Update("dl-1", func(task *DownloadTask) { task.Received = 200 })
	m.Update("dl-1", func(task *DownloadTask) {
		task.Status = "done"
		task.Received = 1000
	})
	m.Remove("dl-1")

	events := hub.Since(0, nil, 0)
	var types []string
	for _, event := range events {
		types = append(types, event.Type)
	}
	want := []string{"download.started", "download.progress", "download.done", "download.canceled"}
	if strings.Join(types, ",") != strings.Join(want, ",") {
		t.Fatalf("event types = %v, want %v", types, want)
	}
	progress := events[1].Data.(map[string]any)
	if progress["progress"].(float64) != 0.1 {
		t.Fatalf("progress = %#v, want 0.1", progress["progress"])
	}
}
