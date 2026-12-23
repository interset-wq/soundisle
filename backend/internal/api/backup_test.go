package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func backupRequest(t *testing.T, service *Service, method, path string, body []byte) (int, []byte) {
	t.Helper()
	req, err := http.NewRequest(method, path, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Music-Token", "test-token")
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	service.Handler().ServeHTTP(w, req)
	return w.Code, w.Body.Bytes()
}

func TestBackupRoundTripRestoresCollectionsSettingsAndHistory(t *testing.T) {
	sourceDir := t.TempDir()
	source, err := NewService(sourceDir, "test-token")
	if err != nil {
		t.Fatal(err)
	}

	// Local playlist with rich raw song fields.
	localSong := model.Song{
		ID: "local-1", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
		AlbumID: "album-1", Duration: 269, Size: 9876543, Bitrate: 320,
		Source: "local", Ext: "mp3", Cover: "cover.jpg", Link: "C:/Music/晴天.mp3",
		Extra: map[string]string{"bitrate_mode": "CBR", "provider_note": "kept"},
		IsVIP: true,
	}
	onlineFav := model.Song{
		ID: "qq-1", Name: "Lemon", Artist: "米津玄師", Source: "qq",
		Extra: map[string]string{"songmid": "001"},
	}
	playlist, err := source.Store.CreateCollection("通勤")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := source.Store.AddSongs(playlist.ID, []model.Song{localSong}); err != nil {
		t.Fatal(err)
	}
	if _, err := source.Store.AddSongs("favorites", []model.Song{onlineFav}); err != nil {
		t.Fatal(err)
	}

	// Portable settings change, machine paths stay local.
	settings := source.Store.Settings()
	settings.FilenameTemplate = "{name} - {artist}"
	settings.EmbedLyrics = false
	settings.DownloadProfile = "high"
	settings.PlaybackQuality = "standard"
	settings.PreferredFormat = "mp3"
	settings.ThemeMode = "dark"
	settings.LoudnessMode = "queue"
	settings.LoudnessTarget = -16
	settings.ExportAssetsToSongFolder = true
	if _, err := source.Store.UpdateSettings(settings); err != nil {
		t.Fatal(err)
	}
	if err := source.Store.SetCookie("qq", "top-secret-cookie"); err != nil {
		t.Fatal(err)
	}

	// One completed play with listening metadata.
	start := time.Now().Add(-2 * time.Hour).UTC().Truncate(time.Second)
	source.History.TrackPlayback(&localSong, true, 0, 200, start)
	source.History.TrackPlayback(&localSong, true, 120, 200, start.Add(120*time.Second))
	source.History.TrackPlayback(&localSong, false, 190, 200, start.Add(190*time.Second))
	source.History.FinishPlayback(start.Add(191 * time.Second))

	status, raw := backupRequest(t, source, http.MethodGet, "/api/v1/backup", nil)
	if status != http.StatusOK {
		t.Fatalf("GET backup = %d: %s", status, raw)
	}
	for _, secret := range []string{"top-secret-cookie", "downloadDir", "assetCacheDir", "musicDirs"} {
		if strings.Contains(string(raw), secret) {
			t.Fatalf("backup must not contain %q: %s", secret, raw)
		}
	}
	var exported BackupBundle
	if err := json.Unmarshal(raw, &exported); err != nil {
		t.Fatalf("decode backup: %v", err)
	}
	if exported.Format != backupFormat || exported.SchemaVersion != backupSchemaVersion {
		t.Fatalf("unexpected backup envelope: %+v", exported)
	}
	if len(exported.Collections) != 2 || len(exported.History) != 1 {
		t.Fatalf("exported %d collections / %d history", len(exported.Collections), len(exported.History))
	}

	// Restore into a fresh install with its own machine paths and cookie.
	targetDir := t.TempDir()
	target, err := NewService(targetDir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	// Give the target its own download folder so a restore must not inherit the
	// source machine's path.
	customDownloadDir := t.TempDir()
	targetSettings := target.Store.Settings()
	targetSettings.DownloadDir = customDownloadDir
	if _, err := target.Store.UpdateSettings(targetSettings); err != nil {
		t.Fatal(err)
	}
	targetDownloadDir := customDownloadDir
	if err := target.Store.SetCookie("kugou", "target-cookie"); err != nil {
		t.Fatal(err)
	}
	status, raw = backupRequest(t, target, http.MethodPost, "/api/v1/backup", raw)
	if status != http.StatusOK {
		t.Fatalf("POST backup = %d: %s", status, raw)
	}
	var summary BackupImportSummary
	if err := json.Unmarshal(raw, &summary); err != nil {
		t.Fatalf("decode summary: %v", err)
	}
	if summary.CollectionsCreated != 2 || summary.SongsAdded != 2 ||
		summary.HistoryAdded != 1 || summary.HistorySkipped != 0 || !summary.SettingsApplied {
		t.Fatalf("unexpected summary: %+v", summary)
	}

	// Playlist and favorite songs survive with every raw field.
	restoredPlaylist := findCollection(t, target.Store.Collections(), "通勤")
	if len(restoredPlaylist.Songs) != 1 {
		t.Fatalf("playlist songs = %d, want 1", len(restoredPlaylist.Songs))
	}
	restoredSong := restoredPlaylist.Songs[0]
	if restoredSong.Source != "local" || restoredSong.Size != localSong.Size ||
		restoredSong.Bitrate != 320 || restoredSong.Ext != "mp3" ||
		!restoredSong.IsVIP || restoredSong.Extra["provider_note"] != "kept" ||
		restoredSong.Extra["bitrate_mode"] != "CBR" || restoredSong.AlbumID != "album-1" {
		t.Fatalf("restored playlist song lost fields: %+v", restoredSong)
	}
	restoredFav := findCollection(t, target.Store.Collections(), "我喜欢的音乐")
	if len(restoredFav.Songs) != 1 || restoredFav.Songs[0].Extra["songmid"] != "001" {
		t.Fatalf("restored favorites = %+v", restoredFav.Songs)
	}

	// Portable settings applied; local paths and cookies untouched.
	restoredSettings := target.Store.Settings()
	if restoredSettings.FilenameTemplate != "{name} - {artist}" ||
		restoredSettings.EmbedLyrics || restoredSettings.DownloadProfile != "high" ||
		restoredSettings.PlaybackQuality != "standard" || restoredSettings.PreferredFormat != "mp3" ||
		restoredSettings.ThemeMode != "dark" || restoredSettings.LoudnessMode != "queue" ||
		restoredSettings.LoudnessTarget != -16 || !restoredSettings.ExportAssetsToSongFolder {
		t.Fatalf("portable settings were not restored: %+v", restoredSettings)
	}
	if restoredSettings.DownloadDir != targetDownloadDir {
		t.Fatalf("downloadDir = %q, want local %q", restoredSettings.DownloadDir, targetDownloadDir)
	}
	if target.Store.Cookies()["kugou"] != "target-cookie" {
		t.Fatalf("local cookies changed: %+v", target.Store.Cookies())
	}
	if _, ok := target.Store.Cookies()["qq"]; ok {
		t.Fatalf("backup cookie leaked into target: %+v", target.Store.Cookies())
	}

	// History metadata must survive a restart (sessions table persisted).
	reopened := NewHistoryStore(targetDir)
	entries := reopened.List(0)
	if len(entries) != 1 {
		t.Fatalf("restored history entries = %d, want 1", len(entries))
	}
	if entries[0].Song.Name != "晴天" || entries[0].ListenedSeconds < 180 ||
		!entries[0].Completed || entries[0].PlayedAt.Sub(start).Abs() > time.Second {
		t.Fatalf("history metadata lost: %+v", entries[0])
	}
	stats := reopened.StatsFor(StatsOptions{Location: time.UTC})
	if stats["totalPlays"] != 1 || stats["completedPlays"] != 1 {
		t.Fatalf("stats after restore = %v", stats)
	}

	// Importing the same bundle again is additive and skips duplicates.
	status, raw = backupRequest(t, target, http.MethodPost, "/api/v1/backup", mustJSON(t, exported))
	if status != http.StatusOK {
		t.Fatalf("second POST backup = %d: %s", status, raw)
	}
	if err := json.Unmarshal(raw, &summary); err != nil {
		t.Fatal(err)
	}
	if summary.CollectionsCreated != 0 || summary.CollectionsMerged != 2 ||
		summary.SongsAdded != 0 || summary.SongsSkipped != 2 ||
		summary.HistoryAdded != 0 || summary.HistorySkipped != 1 {
		t.Fatalf("repeat import summary = %+v", summary)
	}
	if len(target.Store.Collections()) != 2 || len(target.History.List(0)) != 1 {
		t.Fatalf("repeat import changed data: %d collections, %d history",
			len(target.Store.Collections()), len(target.History.List(0)))
	}
}

func TestBackupImportMergesByNameAndFiltersInvalidRows(t *testing.T) {
	dir := t.TempDir()
	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	existing, err := service.Store.CreateCollection("通勤")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := service.Store.AddSongs(existing.ID, []model.Song{
		{ID: "local-1", Name: "晴天", Source: "local"},
	}); err != nil {
		t.Fatal(err)
	}

	// Two identical plays share the same timestamp; Linux's finer clock would
	// otherwise make the two time.Now() calls distinct entries.
	playedAt := time.Now().Add(-time.Hour).UTC().Truncate(time.Second)
	bundle := BackupBundle{
		Format: backupFormat, SchemaVersion: backupSchemaVersion,
		AppVersion: Version, ExportedAt: time.Now().UTC(),
		Settings: backupSettingsFrom(service.Store.Settings()),
		Collections: []Collection{
			{ID: "other-id", Name: "通勤", Songs: []model.Song{
				{ID: "local-1", Name: "晴天", Source: "local"},  // duplicate
				{ID: "local-2", Name: "七里香", Source: "local"}, // new
				{ID: "qq-9", Name: "在线歌", Source: "qq"},       // playlists are local-only
				{ID: "", Name: "缺 id", Source: "local"},       // invalid
			}},
			{ID: "fav-id", IsFav: true, Name: "我喜欢的音乐", Songs: []model.Song{
				{ID: "qq-1", Name: "Lemon", Source: "qq"},
				{ID: "qq-1", Name: "Lemon", Source: "qq"},
			}},
		},
		History: []HistoryEntry{
			{Song: &model.Song{ID: "a1", Source: "qq", Name: "晴天"}, PlayedAt: playedAt},
			{Song: &model.Song{ID: "a1", Source: "qq", Name: "晴天"}, PlayedAt: playedAt},
			{Song: nil, PlayedAt: time.Now()},
		},
	}
	status, raw := backupRequest(t, service, http.MethodPost, "/api/v1/backup", mustJSON(t, bundle))
	if status != http.StatusOK {
		t.Fatalf("POST backup = %d: %s", status, raw)
	}
	var summary BackupImportSummary
	if err := json.Unmarshal(raw, &summary); err != nil {
		t.Fatal(err)
	}
	// The existing playlist is merged by name, favorites created, invalid and
	// non-local playlist rows skipped, duplicate favorite/history rows skipped.
	if summary.CollectionsCreated != 1 || summary.CollectionsMerged != 1 ||
		summary.SongsAdded != 2 || summary.SongsSkipped != 4 ||
		summary.HistoryAdded != 1 || summary.HistorySkipped != 2 {
		t.Fatalf("summary = %+v", summary)
	}
	mine := findCollection(t, service.Store.Collections(), "通勤")
	if mine.ID != existing.ID || len(mine.Songs) != 2 {
		t.Fatalf("merged playlist = %+v", mine)
	}
	fav := findCollection(t, service.Store.Collections(), "我喜欢的音乐")
	if len(fav.Songs) != 1 || fav.Songs[0].Source != "qq" {
		t.Fatalf("favorites = %+v", fav.Songs)
	}
}

func TestBackupRejectsInvalidDocuments(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name   string
		body   string
		status int
		want   string
	}{
		{"malformed", `{`, http.StatusBadRequest, "invalid backup"},
		{"wrong format", `{"format":"other","schemaVersion":1}`, http.StatusBadRequest, "not a Soundisle backup"},
		{"missing version", `{"format":"soundisle-backup","schemaVersion":0}`, http.StatusBadRequest, "invalid"},
		{"newer schema", `{"format":"soundisle-backup","schemaVersion":99}`, http.StatusUnprocessableEntity, "unsupported backup schemaVersion"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			status, raw := backupRequest(t, service, http.MethodPost, "/api/v1/backup", []byte(tc.body))
			if status != tc.status || !strings.Contains(string(raw), tc.want) {
				t.Fatalf("POST backup = %d %s, want %d containing %q", status, raw, tc.status, tc.want)
			}
		})
	}
	if len(service.Store.Collections()) != 0 || len(service.History.List(0)) != 0 {
		t.Fatalf("rejected backups changed state")
	}
}

func TestBackupEndpointRequiresAuth(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	req := httptest.NewRequest(http.MethodGet, "/api/v1/backup", nil)
	w := httptest.NewRecorder()
	service.Handler().ServeHTTP(w, req)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("unauthenticated backup = %d", w.Code)
	}
}

func findCollection(t *testing.T, collections []Collection, name string) Collection {
	t.Helper()
	for _, c := range collections {
		if c.Name == name {
			return c
		}
	}
	t.Fatalf("collection %q not found in %+v", name, collections)
	return Collection{}
}

func mustJSON(t *testing.T, value any) []byte {
	t.Helper()
	raw, err := json.Marshal(value)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}
