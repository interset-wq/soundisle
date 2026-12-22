package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func TestHistoryRecordsSongTransitions(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	songA := &model.Song{ID: "a1", Source: "qq", Name: "晴天", Artist: "周杰伦"}
	songB := &model.Song{ID: "b2", Source: "kugou", Name: "Lemon", Artist: "米津玄師"}

	put := func(song *model.Song, playing bool) {
		state := PlayerSnapshot{Playing: playing, Song: song}
		raw, _ := json.Marshal(state)
		resp, err := http.NewRequest(http.MethodPut, "/api/v1/player", bytes.NewReader(raw))
		if err != nil {
			t.Fatal(err)
		}
		resp.Header.Set("X-Music-Token", "test-token")
		resp.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		service.Handler().ServeHTTP(w, resp)
		if w.Code != http.StatusOK {
			t.Fatalf("PUT /api/v1/player = %d: %s", w.Code, w.Body.String())
		}
	}

	put(songA, true)
	put(songA, true) // 同一首歌的进度刷新不应重复记录
	put(songB, true)
	put(songB, false) // 暂停不记录
	put(nil, true)    // 无歌曲不记录

	history := service.History.List(0)
	if len(history) != 2 {
		t.Fatalf("expected 2 history entries, got %d", len(history))
	}
	if history[0].Song.Name != "Lemon" || history[1].Song.Name != "晴天" {
		t.Fatalf("unexpected order: newest first, got %q then %q", history[0].Song.Name, history[1].Song.Name)
	}
}

func TestHistoryStatsAndPersistence(t *testing.T) {
	dir := t.TempDir()
	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	songA := &model.Song{ID: "a1", Source: "qq", Name: "晴天", Artist: "周杰伦"}
	songB := &model.Song{ID: "b2", Source: "kugou", Name: "Lemon", Artist: "米津玄師"}
	// A→B→A：同一首歌隔开重复播放应分别计数，连续刷新才去重。
	service.History.Record(songA, time.Now())
	service.History.Record(songB, time.Now().Add(time.Minute))
	service.History.Record(songA, time.Now().Add(2*time.Minute))

	stats := service.History.Stats()
	if stats["totalPlays"] != 3 {
		t.Fatalf("totalPlays = %v", stats["totalPlays"])
	}
	top := stats["top"].([]HistoryStat)
	if len(top) != 2 || top[0].Name != "晴天" || top[0].PlayCount != 2 {
		t.Fatalf("unexpected top stats: %+v", top)
	}

	// 重启后历史仍在（SQLite 持久化）
	reopened := NewHistoryStore(dir)
	entries := reopened.List(0)
	if len(entries) != 3 {
		t.Fatalf("persisted history = %d entries, want 3", len(entries))
	}
}

func TestHistoryHTTP(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	service.History.Record(&model.Song{ID: "a1", Source: "qq", Name: "晴天", Artist: "周杰伦"}, time.Now())

	server := httptest.NewServer(service.Handler())
	defer server.Close()
	for _, path := range []string{"/api/v1/history", "/api/v1/history", "/api/v1/stats", "/api/v1/stats"} {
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
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s = %d", path, resp.StatusCode)
		}
	}
	// 未带 token 应被拒绝
	resp, err := http.Get(server.URL + "/api/v1/history")
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated /api/v1/history = %d", resp.StatusCode)
	}
}
