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

	resp, _ := call(http.MethodGet, "/api/player", "")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("GET /api/player: %d", resp.StatusCode)
	}

	// No app state yet: commands must fail clearly instead of being dropped.
	resp, raw := call(http.MethodPost, "/api/player/commands", `{"action":"play"}`)
	if resp.StatusCode != http.StatusConflict {
		t.Fatalf("POST command without app = %d, body %s", resp.StatusCode, raw)
	}

	resp, raw = call(http.MethodPut, "/api/player", `{"clientId":"app-1","playing":true,"song":{"id":"1","name":"稻香","source":"kugou"},"volume":0.5}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT state = %d, body %s", resp.StatusCode, raw)
	}

	resp, raw = call(http.MethodPost, "/api/player/commands", `{"action":"pause"}`)
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("POST command = %d, body %s", resp.StatusCode, raw)
	}

	resp, raw = call(http.MethodGet, "/api/player/commands?since=0&timeout=0", "")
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
	req, _ := http.NewRequest(http.MethodGet, server.URL+"/api/player", nil)
	unauthorized, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer unauthorized.Body.Close()
	if unauthorized.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated GET /api/player = %d", unauthorized.StatusCode)
	}
}
