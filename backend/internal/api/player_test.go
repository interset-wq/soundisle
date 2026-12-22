package api

import (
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

func TestPlayerBrokerTracksAvailability(t *testing.T) {
	broker := NewPlayerBroker()
	if broker.Available() {
		t.Fatal("a fresh broker must not report a connected player")
	}

	state := broker.UpdateState(PlayerSnapshot{
		Playing:  true,
		Position: -3,
		Duration: 200,
		Volume:   1.7,
		Song:     &model.Song{ID: "1", Name: "稻香", Artist: "周杰伦", Source: "kugou"},
	})
	if !state.Available || !state.Playing {
		t.Fatalf("unexpected state: %+v", state)
	}
	if state.Position != 0 {
		t.Fatalf("position must be clamped to zero, got %v", state.Position)
	}
	if state.Volume != 1 {
		t.Fatalf("volume must be clamped to one, got %v", state.Volume)
	}
	if state.ClientID != "" {
		t.Fatal("client id is internal and must not be echoed")
	}
	if !broker.Available() {
		t.Fatal("player should be available right after a report")
	}

	// Age the report past the connection window without waiting 15 seconds.
	broker.mu.Lock()
	broker.stateAt = time.Now().Add(-playerConnectedWindow - time.Second)
	broker.mu.Unlock()
	if broker.Available() {
		t.Fatal("stale reports must report the player as disconnected")
	}
	if snapshot := broker.Snapshot(); snapshot.Available {
		t.Fatalf("snapshot should be unavailable: %+v", snapshot)
	}
}

func TestPlayerBrokerRejectsInvalidCommands(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{Playing: true, ClientID: "app-1", Song: &model.Song{ID: "1", Name: "稻香", Source: "kugou"}})

	cases := []struct {
		name     string
		action   string
		position float64
		volume   float64
	}{
		{"unknown", "explode", 0, 0},
		{"negative seek", "seek", -1, 0},
		{"volume high", "volume", 0, 1.2},
		{"volume low", "volume", 0, -0.1},
	}
	for _, tc := range cases {
		if _, err := broker.Enqueue(tc.action, tc.position, tc.volume); err == nil {
			t.Errorf("%s: expected an error", tc.name)
		}
	}

	if _, err := broker.Enqueue("volume", 0, 0.35); err != nil {
		t.Fatalf("valid volume rejected: %v", err)
	}
	if _, err := broker.Enqueue("Seek", 12.5, 0); err != nil {
		t.Fatalf("seek should be case-insensitive: %v", err)
	}
}

func TestPlayerBrokerRefusesCommandsWithoutApp(t *testing.T) {
	broker := NewPlayerBroker()
	if _, err := broker.Enqueue("play", 0, 0); err != errPlayerNotConnected {
		t.Fatalf("expected not-connected error, got %v", err)
	}
}

func TestPlayerBrokerRefusesTransportWithoutSong(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{Playing: false, ClientID: "app-1"})
	if _, err := broker.Enqueue("play", 0, 0); err != errPlayerIdle {
		t.Fatalf("expected idle error, got %v", err)
	}
	if _, err := broker.Enqueue("stop", 0, 0); err != nil {
		t.Fatalf("stop should still be allowed when idle: %v", err)
	}
	if _, err := broker.Enqueue("volume", 0, 0.5); err != nil {
		t.Fatalf("volume should still be allowed when idle: %v", err)
	}
}

func TestPlayerBrokerWaitAndCursor(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{Playing: true, ClientID: "app-1", Song: &model.Song{ID: "1", Name: "稻香", Source: "kugou"}})

	first, err := broker.Enqueue("play", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	second, err := broker.Enqueue("next", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	if first.ID >= second.ID {
		t.Fatalf("command ids must increase: %d then %d", first.ID, second.ID)
	}

	commands, cursor := broker.Wait(context.Background(), 0, 0)
	if len(commands) != 2 || commands[0].ID != first.ID || commands[1].ID != second.ID {
		t.Fatalf("unexpected commands: %+v", commands)
	}
	if cursor != second.ID {
		t.Fatalf("cursor should be the latest id %d, got %d", second.ID, cursor)
	}

	// Nothing new: the same cursor returns no commands.
	commands, cursor = broker.Wait(context.Background(), cursor, 0)
	if len(commands) != 0 || cursor != second.ID {
		t.Fatalf("expected no new commands, got %+v cursor %d", commands, cursor)
	}

	third, err := broker.Enqueue("pause", 0, 0)
	if err != nil {
		t.Fatal(err)
	}
	commands, _ = broker.Wait(context.Background(), cursor, 0)
	if len(commands) != 1 || commands[0].ID != third.ID {
		t.Fatalf("expected only the new command, got %+v", commands)
	}
}

func TestPlayerBrokerWaitWakesForNewCommand(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{Playing: true, ClientID: "app-1", Song: &model.Song{ID: "1", Name: "稻香", Source: "kugou"}})

	result := make(chan []PlayerCommand, 1)
	go func() {
		commands, _ := broker.Wait(context.Background(), 0, time.Second)
		result <- commands
	}()

	time.Sleep(30 * time.Millisecond)
	if _, err := broker.Enqueue("toggle", 0, 0); err != nil {
		t.Fatal(err)
	}

	select {
	case commands := <-result:
		if len(commands) != 1 || commands[0].Action != "toggle" {
			t.Fatalf("unexpected wake result: %+v", commands)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("Wait did not wake up for a queued command")
	}
}

func TestPlayerBrokerWaitTimeout(t *testing.T) {
	broker := NewPlayerBroker()
	start := time.Now()
	commands, cursor := broker.Wait(context.Background(), 0, 40*time.Millisecond)
	if len(commands) != 0 {
		t.Fatalf("expected no commands, got %+v", commands)
	}
	if cursor != 0 {
		t.Fatalf("expected zero cursor, got %d", cursor)
	}
	if elapsed := time.Since(start); elapsed < 30*time.Millisecond {
		t.Fatalf("Wait returned before the timeout: %v", elapsed)
	}
}

func TestPlayerBrokerDropsExpiredAndRestartedCommands(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{Playing: true, ClientID: "app-1", Song: &model.Song{ID: "1", Name: "稻香", Source: "kugou"}})
	if _, err := broker.Enqueue("pause", 0, 0); err != nil {
		t.Fatal(err)
	}
	broker.mu.Lock()
	broker.commands[0].CreatedAt = time.Now().Add(-playerCommandTTL - time.Second).UTC().Format(time.RFC3339)
	broker.mu.Unlock()
	commands, _ := broker.Wait(context.Background(), 0, 0)
	if len(commands) != 0 {
		t.Fatalf("expired command must not be delivered: %+v", commands)
	}

	if _, err := broker.Enqueue("next", 0, 0); err != nil {
		t.Fatal(err)
	}
	// A new client id means the app restarted; the queued command is gone.
	broker.UpdateState(PlayerSnapshot{Playing: false, ClientID: "app-2"})
	commands, _ = broker.Wait(context.Background(), 0, 0)
	if len(commands) != 0 {
		t.Fatalf("commands from the previous app session must be dropped: %+v", commands)
	}
}

func TestPlayerBrokerDisconnectGuardsClientID(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{Playing: true, ClientID: "app-1", Song: &model.Song{ID: "1", Name: "稻香", Source: "kugou"}})
	broker.Disconnect("app-2")
	if !broker.Available() {
		t.Fatal("an old client must not disconnect the current app")
	}
	broker.Disconnect("app-1")
	if broker.Available() {
		t.Fatal("the owning client must be able to disconnect")
	}
}

func TestPlayerHTTPEndpoints(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	call := func(method, path, body string) (*http.Response, []byte) {
		t.Helper()
		req, err := http.NewRequest(method, server.URL+path, strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		if body != "" {
			req.Header.Set("Content-Type", "application/json")
		}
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

	resp, _ := call(http.MethodGet, "/api/v1/player", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /api/v1/player: %d", resp.StatusCode)
	}

	// No app state yet: commands must fail clearly instead of being dropped.
	resp, raw := call(http.MethodPost, "/api/v1/player/commands", `{"action":"play"}`)
	if resp.StatusCode != http.StatusConflict {
		t.Fatalf("POST command without app = %d, body %s", resp.StatusCode, raw)
	}

	resp, raw = call(http.MethodPut, "/api/v1/player", `{"clientId":"app-1","playing":true,"song":{"id":"1","name":"稻香","source":"kugou"},"volume":0.5}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT state = %d, body %s", resp.StatusCode, raw)
	}

	resp, raw = call(http.MethodPost, "/api/v1/player/commands", `{"action":"pause"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST command = %d, body %s", resp.StatusCode, raw)
	}

	resp, raw = call(http.MethodGet, "/api/v1/player/commands?since=0&timeout=0", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET commands = %d, body %s", resp.StatusCode, raw)
	}
	var pending struct {
		Commands []PlayerCommand `json:"commands"`
		Cursor   int64           `json:"cursor"`
	}
	if err := json.Unmarshal(raw, &pending); err != nil {
		t.Fatal(err)
	}
	if len(pending.Commands) != 1 || pending.Commands[0].Action != "pause" || pending.Cursor != pending.Commands[0].ID {
		t.Fatalf("unexpected pending commands: %+v cursor %d", pending.Commands, pending.Cursor)
	}

	// An unauthenticated request must not be able to drive the player.
	req, _ := http.NewRequest(http.MethodGet, server.URL+"/api/v1/player", nil)
	unauthorized, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer unauthorized.Body.Close()
	if unauthorized.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated GET /api/v1/player = %d", unauthorized.StatusCode)
	}
}

func TestPlayerBrokerQueueCommands(t *testing.T) {
	broker := NewPlayerBroker()
	if _, err := broker.EnqueueShuffle(true); err == nil {
		t.Fatal("shuffle must require a connected app")
	}
	broker.UpdateState(PlayerSnapshot{ClientID: "app-1"})

	songs := []model.Song{
		{ID: "1", Source: "kugou", Name: "稻香", Artist: "周杰伦"},
		{ID: "2", Source: "kugou", Name: "七里香", Artist: "周杰伦"},
	}
	// Replacing the queue must work while the app is idle; that is how an agent
	// starts playback without the user picking a song first.
	command, err := broker.EnqueueQueue("queue_replace", songs, 1, "playlist")
	if err != nil {
		t.Fatalf("replace: %v", err)
	}
	if command.Action != "queue_replace" || command.index() != 1 || len(command.Songs) != 2 || command.Loop != "playlist" {
		t.Fatalf("unexpected command: %+v", command)
	}

	if _, err := broker.EnqueueQueue("queue_append", songs, 0, ""); err != nil {
		t.Fatalf("append: %v", err)
	}
	inserted, err := broker.EnqueueQueue("queue_insert", songs[:1], -1, "")
	if err != nil {
		t.Fatalf("insert after current: %v", err)
	}
	if inserted.index() != -1 {
		t.Fatalf("insert without an index must keep -1, got %d", inserted.index())
	}

	// An empty replace clears the queue; no start index applies.
	cleared, err := broker.EnqueueQueue("queue_replace", nil, -1, "")
	if err != nil {
		t.Fatalf("clear: %v", err)
	}
	if len(cleared.Songs) != 0 || cleared.index() != -1 {
		t.Fatalf("unexpected clear command: %+v", cleared)
	}

	// Once the app reports the queue, out-of-range indexes must fail clearly
	// instead of silently doing nothing on the other side.
	broker.UpdateState(PlayerSnapshot{ClientID: "app-1", Queue: songs})
	if _, err := broker.EnqueueQueue("queue_jump", nil, 5, ""); err == nil {
		t.Fatal("jump beyond the reported queue should fail")
	}
	if _, err := broker.EnqueueQueue("queue_remove", nil, 1, ""); err != nil {
		t.Fatalf("remove in range: %v", err)
	}

	shuffle, err := broker.EnqueueShuffle(true)
	if err != nil {
		t.Fatalf("shuffle on: %v", err)
	}
	if shuffle.Action != "queue_shuffle" || shuffle.Shuffle == nil || !*shuffle.Shuffle {
		t.Fatalf("unexpected shuffle command: %+v", shuffle)
	}
	off, err := broker.EnqueueShuffle(false)
	if err != nil {
		t.Fatalf("shuffle off: %v", err)
	}
	if off.Shuffle == nil || *off.Shuffle {
		t.Fatalf("unexpected shuffle-off command: %+v", off)
	}

	cases := []struct {
		name   string
		action string
		songs  []model.Song
		index  int
		loop   string
	}{
		{"unknown", "queue_explode", nil, 0, ""},
		{"append without songs", "queue_append", nil, 0, ""},
		{"insert without songs", "queue_insert", nil, 0, ""},
		{"negative jump", "queue_jump", nil, -1, ""},
		{"bad loop", "queue_replace", songs, 0, "forever"},
		{"start out of range", "queue_replace", songs, 3, ""},
		{"song without source", "queue_append", []model.Song{{ID: "x"}}, 0, ""},
	}
	for _, tc := range cases {
		if _, err := broker.EnqueueQueue(tc.action, tc.songs, tc.index, tc.loop); err == nil {
			t.Errorf("%s: expected an error", tc.name)
		}
	}
}

func TestPlayerBrokerQueueSetAndBatchRemove(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{ClientID: "app-1", Queue: []model.Song{
		{ID: "1", Source: "kugou"},
		{ID: "2", Source: "kugou"},
		{ID: "3", Source: "kugou"},
	}})

	song := model.Song{ID: "9", Source: "qq", Name: "晴天"}
	set, err := broker.EnqueueEdit(QueueEdit{Action: "queue_set", Songs: []model.Song{song}, Index: 1})
	if err != nil {
		t.Fatalf("set: %v", err)
	}
	if set.Action != "queue_set" || set.index() != 1 || len(set.Songs) != 1 {
		t.Fatalf("unexpected set command: %+v", set)
	}
	if _, err := broker.EnqueueEdit(QueueEdit{Action: "queue_set", Songs: []model.Song{song, song}, Index: 1}); err == nil {
		t.Fatal("set must accept exactly one song")
	}
	if _, err := broker.EnqueueEdit(QueueEdit{Action: "queue_set", Songs: []model.Song{song}, Index: 9}); err == nil {
		t.Fatal("set beyond the reported queue should fail")
	}

	removed, err := broker.EnqueueEdit(QueueEdit{Action: "queue_remove", Indices: []int{0, 2}})
	if err != nil {
		t.Fatalf("batch remove: %v", err)
	}
	if len(removed.Indices) != 2 || removed.Index != nil {
		t.Fatalf("unexpected batch remove: %+v", removed)
	}
	if _, err := broker.EnqueueEdit(QueueEdit{Action: "queue_remove", Indices: []int{0, 9}}); err == nil {
		t.Fatal("batch remove beyond the reported queue should fail")
	}
	if _, err := broker.EnqueueEdit(QueueEdit{Action: "queue_remove", Indices: []int{-1}}); err == nil {
		t.Fatal("negative batch index should fail")
	}

	empty := NewPlayerBroker()
	empty.UpdateState(PlayerSnapshot{ClientID: "app-2"})
	if _, err := empty.EnqueueEdit(QueueEdit{Action: "queue_set", Songs: []model.Song{song}, Index: 0}); err == nil {
		t.Fatal("set on an empty queue should fail")
	}
}

func TestQueueHTTP(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	type result struct {
		code int
		body []byte
	}
	doJSON := func(path, method string, body any) result {
		t.Helper()
		var reader io.Reader
		if body != nil {
			raw, err := json.Marshal(body)
			if err != nil {
				t.Fatal(err)
			}
			reader = strings.NewReader(string(raw))
		}
		req, err := http.NewRequest(method, server.URL+path, reader)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		if body != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		raw, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		return result{code: resp.StatusCode, body: raw}
	}

	// No app yet: queue reads are available but empty, and writes return 409.
	if got := doJSON("/api/v1/queue", http.MethodGet, nil); got.code != http.StatusOK {
		t.Fatalf("empty queue GET = %d", got.code)
	}
	if got := doJSON("/api/v1/queue/replace", http.MethodPost, map[string]any{
		"songs": []model.Song{{ID: "1", Source: "kugou", Name: "稻香"}},
	}); got.code != http.StatusConflict {
		t.Fatalf("replace without app = %d", got.code)
	}

	// Simulate the desktop app reporting a queue.
	service.Player.UpdateState(PlayerSnapshot{
		ClientID:      "app-1",
		Playing:       true,
		Index:         0,
		Loop:          "playlist",
		Queue:         []model.Song{{ID: "1", Source: "kugou", Name: "稻香"}},
		Song:          &model.Song{ID: "1", Source: "kugou", Name: "稻香"},
		LastCommandID: 7,
	})
	got := doJSON("/api/v1/queue", http.MethodGet, nil)
	if got.code != http.StatusOK {
		t.Fatalf("queue GET = %d", got.code)
	}
	var queue struct {
		QueueLength   int          `json:"queueLength"`
		Loop          string       `json:"loop"`
		Queue         []model.Song `json:"queue"`
		LastCommandID int64        `json:"lastCommandId"`
	}
	if err := json.Unmarshal(got.body, &queue); err != nil {
		t.Fatal(err)
	}
	if queue.QueueLength != 1 || queue.Loop != "playlist" || len(queue.Queue) != 1 {
		t.Fatalf("unexpected queue: %+v", queue)
	}
	if queue.LastCommandID != 7 {
		t.Fatalf("lastCommandId = %d, want 7", queue.LastCommandID)
	}

	got = doJSON("/api/v1/queue/replace", http.MethodPost, map[string]any{
		"songs":      []model.Song{{ID: "1", Source: "kugou"}, {ID: "2", Source: "kugou"}},
		"startIndex": 1,
		"loop":       "playlist",
	})
	if got.code != http.StatusOK {
		t.Fatalf("replace = %d: %s", got.code, got.body)
	}
	var command PlayerCommand
	if err := json.Unmarshal(got.body, &command); err != nil {
		t.Fatal(err)
	}
	if command.Action != "queue_replace" || command.index() != 1 || command.Loop != "playlist" {
		t.Fatalf("unexpected command: %+v", command)
	}

	if got := doJSON("/api/v1/queue/append", http.MethodPost, map[string]any{
		"songs": []model.Song{{ID: "3", Source: "kugou"}},
	}); got.code != http.StatusOK {
		t.Fatalf("append = %d", got.code)
	}
	if got := doJSON("/api/v1/queue/jump/0", http.MethodPost, nil); got.code != http.StatusOK {
		t.Fatalf("jump = %d", got.code)
	}
	if got := doJSON("/api/v1/queue/0", http.MethodDelete, nil); got.code != http.StatusOK {
		t.Fatalf("remove = %d", got.code)
	}
	if got := doJSON("/api/v1/queue/next", http.MethodPost, nil); got.code != http.StatusOK {
		t.Fatalf("next = %d", got.code)
	}
}

// index returns the queue position carried by the command, or -1 when the
// action does not use one.
func (c PlayerCommand) index() int {
	if c.Index == nil {
		return -1
	}
	return *c.Index
}

// Queue position 0 is valid. The field used to be an int with `omitempty`, so
// removing the playing track erased the index from the JSON and the app
// silently ignored the command.
func TestQueueRemoveAtIndexZeroSurvivesJSON(t *testing.T) {
	broker := NewPlayerBroker()
	broker.UpdateState(PlayerSnapshot{
		ClientID: "app-1",
		Queue: []model.Song{
			{ID: "a", Source: "local", Name: "晴天"},
			{ID: "b", Source: "local", Name: "稻香"},
		},
	})
	command, err := broker.EnqueueQueue("queue_remove", nil, 0, "")
	if err != nil {
		t.Fatalf("remove 0: %v", err)
	}
	raw, err := json.Marshal(command)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"index":0`) {
		t.Fatalf("command dropped index 0: %s", raw)
	}
}
