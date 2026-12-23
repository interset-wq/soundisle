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

func TestHistoryTracksListeningTimeCompletionAndPersistence(t *testing.T) {
	dir := t.TempDir()
	history := NewHistoryStore(dir)
	songA := &model.Song{ID: "a1", Source: "qq", Name: "晴天", Artist: "周杰伦", Album: "叶惠美"}
	songB := &model.Song{ID: "b2", Source: "kugou", Name: "Lemon", Artist: "米津玄师", Album: "BOOTLEG"}
	songC := &model.Song{ID: "c3", Source: "netease", Name: "夜曲", Artist: "周杰伦"}
	base := time.Date(2026, 12, 20, 21, 0, 0, 0, time.UTC)

	// A: 10s + 90s + 80s progress + 1s before the switch = 181s listened, and
	// the last position (180/200) marks it completed.
	history.TrackPlayback(songA, true, 0, 200, base)
	history.TrackPlayback(songA, true, 10, 200, base.Add(10*time.Second))
	history.TrackPlayback(songA, true, 100, 200, base.Add(100*time.Second))
	history.TrackPlayback(songA, true, 180, 200, base.Add(180*time.Second))
	// Pausing preserves the session; pausing again does not add time.
	history.TrackPlayback(songA, false, 180, 200, base.Add(181*time.Second))
	history.TrackPlayback(songA, false, 180, 200, base.Add(190*time.Second))
	// B starts: A is finalised as completed, B only reaches 6/100s (skipped).
	history.TrackPlayback(songB, true, 0, 100, base.Add(191*time.Second))
	history.TrackPlayback(songB, true, 5, 100, base.Add(196*time.Second))
	history.TrackPlayback(songB, false, 5, 100, base.Add(197*time.Second))
	// C starts: B is finalised as skipped; then playback disconnects at 0s.
	history.TrackPlayback(songC, true, 0, 120, base.Add(200*time.Second))
	history.FinishPlayback(base.Add(201 * time.Second))

	entries := history.List(0)
	if len(entries) != 3 {
		t.Fatalf("entries = %d, want 3", len(entries))
	}
	newest, middle, oldest := entries[0], entries[1], entries[2]
	if newest.Song.Name != "夜曲" || middle.Song.Name != "Lemon" || oldest.Song.Name != "晴天" {
		t.Fatalf("unexpected order: %q, %q, %q", newest.Song.Name, middle.Song.Name, oldest.Song.Name)
	}
	if !oldest.Completed || oldest.Skipped || oldest.DurationSeconds != 200 {
		t.Fatalf("song A completion = %+v", oldest)
	}
	if got := oldest.ListenedSeconds; got < 178 || got > 184 {
		t.Fatalf("song A listened = %.1fs, want ~181s", got)
	}
	if middle.Completed || !middle.Skipped {
		t.Fatalf("song B should be skipped: %+v", middle)
	}
	if got := middle.ListenedSeconds; got < 5 || got > 8 {
		t.Fatalf("song B listened = %.1fs, want ~6s", got)
	}
	if newest.Completed || !newest.Skipped {
		t.Fatalf("song C should be skipped at disconnect: %+v", newest)
	}

	// Listening metadata survives a restart.
	reopened := NewHistoryStore(dir)
	persisted := reopened.List(0)
	if len(persisted) != 3 {
		t.Fatalf("persisted entries = %d, want 3", len(persisted))
	}
	var persistedA HistoryEntry
	for _, entry := range persisted {
		if entry.Song.Name == "晴天" {
			persistedA = entry
		}
	}
	if !persistedA.Completed || persistedA.ListenedSeconds < 178 || persistedA.DurationSeconds != 200 {
		t.Fatalf("persisted song A = %+v", persistedA)
	}
}

func TestHistoryStatsBreakdownsRangeAndTimezone(t *testing.T) {
	history := NewHistoryStore(t.TempDir())
	loc := time.FixedZone("test", 8*3600)
	now := time.Now().In(loc)
	day := time.Date(now.Year(), now.Month(), now.Day(), 21, 0, 0, 0, loc)
	older := day.AddDate(0, 0, -10).Add(-11 * time.Hour) // 10:00 local
	songA := &model.Song{ID: "a1", Source: "qq", Name: "晴天", Artist: "周杰伦", Album: "叶惠美"}
	songB := &model.Song{ID: "b2", Source: "kugou", Name: "Lemon", Artist: "米津玄师", Album: "BOOTLEG"}
	songC := &model.Song{ID: "c3", Source: "qq", Name: "夜曲", Artist: "周杰伦", Album: "十一月的萧邦"}

	// Today 21:00: A completes (~181s), then B is skipped (~6s).
	history.TrackPlayback(songA, true, 0, 200, day)
	history.TrackPlayback(songA, true, 100, 200, day.Add(100*time.Second))
	history.TrackPlayback(songA, true, 180, 200, day.Add(180*time.Second))
	history.TrackPlayback(songB, true, 0, 100, day.Add(181*time.Second))
	history.TrackPlayback(songB, true, 5, 100, day.Add(186*time.Second))
	history.TrackPlayback(songB, false, 5, 100, day.Add(187*time.Second))
	history.FinishPlayback(day.Add(190 * time.Second))
	// Ten days ago: legacy entry without listening metadata.
	history.Record(songC, older)

	all := history.StatsFor(StatsOptions{Location: loc})
	if all["totalPlays"] != 3 || all["uniqueSongs"] != 3 {
		t.Fatalf("all totals = %v / %v", all["totalPlays"], all["uniqueSongs"])
	}
	if all["completedPlays"] != 1 || all["skippedPlays"] != 1 {
		t.Fatalf("completion counts = completed %v, skipped %v", all["completedPlays"], all["skippedPlays"])
	}
	if rate := all["completionRate"].(float64); rate != 0.5 {
		t.Fatalf("completionRate = %v, want 0.5", rate)
	}
	if total := all["totalListenedSeconds"].(float64); total < 184 || total > 190 {
		t.Fatalf("totalListenedSeconds = %v, want ~187", total)
	}
	if all["activeDays"] != 2 {
		t.Fatalf("activeDays = %v, want 2", all["activeDays"])
	}
	if all["todayPlays"] != 2 || all["weekPlays"] != 2 {
		t.Fatalf("today/week plays = %v/%v", all["todayPlays"], all["weekPlays"])
	}
	top := all["top"].([]HistoryStat)
	if len(top) != 3 {
		t.Fatalf("top songs = %+v", top)
	}
	var topSunny HistoryStat
	for _, item := range top {
		if item.Name == "晴天" {
			topSunny = item
		}
	}
	if topSunny.PlayCount != 1 || topSunny.Album != "叶惠美" || topSunny.ListenedSeconds != 181 || topSunny.CompletedPlays != 1 {
		t.Fatalf("top song 晴天 = %+v", topSunny)
	}
	artists := all["topArtists"].([]HistoryArtistStat)
	if len(artists) != 2 || artists[0].Name != "周杰伦" || artists[0].PlayCount != 2 || artists[0].UniqueSongs != 2 {
		t.Fatalf("top artists = %+v", artists)
	}
	sources := all["topSources"].([]HistorySourceStat)
	if len(sources) != 2 || sources[0].Source != "qq" || sources[0].PlayCount != 2 {
		t.Fatalf("top sources = %+v", sources)
	}
	hours := all["hourly"].([]HistoryHourStat)
	if hours[21].Plays != 2 || hours[21].ListenedSeconds <= 0 {
		t.Fatalf("hour 21 = %+v", hours[21])
	}
	daily := all["daily"].([]HistoryDayStat)
	if len(daily) != historyDailyDays {
		t.Fatalf("daily buckets = %d, want %d", len(daily), historyDailyDays)
	}
	todayKey := day.Format("2006-01-02")
	var today HistoryDayStat
	for _, item := range daily {
		if item.Date == todayKey {
			today = item
		}
	}
	if today.Plays != 2 || today.ListenedSeconds <= 0 {
		t.Fatalf("today bucket = %+v (key %s)", today, todayKey)
	}

	recent := history.StatsFor(StatsOptions{Days: 7, Location: loc})
	if recent["totalPlays"] != 2 || recent["uniqueSongs"] != 2 {
		t.Fatalf("7-day totals = %v / %v", recent["totalPlays"], recent["uniqueSongs"])
	}
	if recent["activeDays"] != 1 {
		t.Fatalf("7-day activeDays = %v, want 1", recent["activeDays"])
	}
}

func TestHistoryStatsHTTPRangeAndTimezone(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	song := &model.Song{ID: "a1", Source: "qq", Name: "晴天", Artist: "周杰伦"}
	service.History.Record(song, time.Now())

	req, _ := http.NewRequest(http.MethodGet, "/api/v1/stats?days=7&tzOffset=480", nil)
	req.Header.Set("X-Music-Token", "test-token")
	w := httptest.NewRecorder()
	service.Handler().ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("GET stats = %d: %s", w.Code, w.Body.String())
	}
	var body map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if body["totalPlays"] != float64(1) {
		t.Fatalf("stats body = %v", body)
	}
	if _, ok := body["topArtists"]; !ok {
		t.Fatalf("stats missing topArtists: %v", body)
	}
	if hourly, ok := body["hourly"].([]any); !ok || len(hourly) != 24 {
		t.Fatalf("stats hourly = %v", body["hourly"])
	}
}
