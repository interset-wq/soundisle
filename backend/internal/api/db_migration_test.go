package api

import (
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func writeLegacyJSONFile(t *testing.T, dir, name string, value any) {
	t.Helper()
	raw, err := json.MarshalIndent(value, "", "  ")
	if err != nil {
		t.Fatalf("marshal %s: %v", name, err)
	}
	if err := os.WriteFile(filepath.Join(dir, name), raw, 0o600); err != nil {
		t.Fatalf("write %s: %v", name, err)
	}
}

func TestLegacyJSONMigrationImportsAllDomains(t *testing.T) {
	dir := t.TempDir()
	now := time.Now().UTC().Truncate(time.Second)
	musicDir := filepath.Join(dir, "Music")
	if err := os.MkdirAll(musicDir, 0o755); err != nil {
		t.Fatal(err)
	}
	audioPath := filepath.Join(dir, "Artist - Legacy.mp3")
	if err := os.WriteFile(audioPath, []byte("audio"), 0o644); err != nil {
		t.Fatal(err)
	}
	localPath := filepath.Join(dir, "Artist - Local.mp3")
	if err := os.WriteFile(localPath, []byte("audio"), 0o644); err != nil {
		t.Fatal(err)
	}

	state := persistedState{
		Cookies: map[string]string{"qq": "uin=1; qm_keyst=abc"},
		Settings: Settings{
			DownloadDir:              musicDir,
			FilenameTemplate:         "{name}",
			EmbedLyrics:              false,
			DefaultSearch:            []string{"qq"},
			PreferredQuality:         "studio",
			ThemeMode:                "dark",
			EnabledSources:           []string{"qq"},
			ExportAssetsToSongFolder: true,
			AssetCacheDir:            filepath.Join(dir, "assets"),
			LoudnessMode:             "album",
			LoudnessTarget:           -16,
		},
		Collections: []Collection{{
			ID:        "pl_legacy",
			Name:      "Legacy",
			Cover:     "cover.jpg",
			Songs:     []model.Song{{ID: "local:" + localPath, Source: "local", Name: "Local Song"}},
			CreatedAt: now,
			UpdatedAt: now,
		}},
	}
	writeLegacyJSONFile(t, dir, "state.json", state)

	song := model.Song{ID: "s1", Source: "qq", Name: "Legacy Song", Artist: "Singer"}
	task := DownloadTask{
		ID: "dl-legacy", Name: "Legacy Song", Artist: "Singer", Source: "qq",
		Status: "done", Path: audioPath, Total: 10, Received: 10,
		CreatedAt: now, UpdatedAt: now, Song: song,
	}
	writeLegacyJSONFile(t, dir, "downloads.json", []DownloadTask{task})
	writeLegacyJSONFile(t, dir, "download_index.json", map[string]string{songIdentity(song): audioPath})
	writeLegacyJSONFile(t, dir, "history.json", []HistoryEntry{{Song: &song, PlayedAt: now}})
	writeLegacyJSONFile(t, dir, "local_meta.json", map[string]localMeta{
		localPath: {Name: "Override Name", Artist: "Override Artist", Album: "Override Album"},
	})
	loudPath := filepath.Join(dir, "loud.wav")
	writeLegacyJSONFile(t, dir, "loudness.json", loudnessCache{
		Version: 1,
		Tracks: map[string]loudnessTrack{
			loudPath: {Size: 1234, Mod: 5678, Integrated: -12.5, Peak: -1.2},
		},
	})
	writeLegacyJSONFile(t, dir, "ratings.json", map[string]int{"qq\x00s1": 4, "invalid": 9})

	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatalf("NewService after legacy data: %v", err)
	}

	if got := service.Store.Cookies()["qq"]; got != "uin=1; qm_keyst=abc" {
		t.Fatalf("cookie = %q", got)
	}
	settings := service.Store.Settings()
	if settings.ThemeMode != "dark" || settings.PreferredQuality != "studio" ||
		settings.FilenameTemplate != "{name}" || settings.LoudnessMode != "album" ||
		settings.LoudnessTarget != -16 || !settings.ExportAssetsToSongFolder || settings.EmbedLyrics {
		t.Fatalf("settings not migrated: %+v", settings)
	}
	collection, ok := service.Store.Collection("pl_legacy")
	if !ok || collection.Name != "Legacy" || len(collection.Songs) != 1 ||
		collection.Songs[0].Name != "Local Song" || !collection.CreatedAt.Equal(now) {
		t.Fatalf("collection not migrated: %+v ok=%v", collection, ok)
	}

	var metaCount int
	if err := service.Store.db.with(func(db *sql.DB) error {
		return db.QueryRow(`SELECT COUNT(*) FROM local_meta WHERE path = ?`, localPath).Scan(&metaCount)
	}); err != nil || metaCount != 1 {
		t.Fatalf("local_meta rows = %d err=%v", metaCount, err)
	}
	if entry, ok := service.Loudness.cache.Tracks[loudPath]; !ok ||
		entry.Size != 1234 || entry.Mod != 5678 || entry.Integrated != -12.5 {
		t.Fatalf("loudness cache not migrated: %+v ok=%v", entry, ok)
	}
	// The rating feature was removed; legacy ratings.json rows must still be
	// imported into the dormant ratings table.
	if err := service.Store.db.with(func(db *sql.DB) error {
		var rated int
		if err := db.QueryRow(
			`SELECT COUNT(*) FROM ratings WHERE key = ? AND value = 4`,
			"qq\x00s1",
		).Scan(&rated); err != nil {
			return err
		}
		if rated != 1 {
			t.Fatalf("legacy rating not migrated: count=%d", rated)
		}
		return nil
	}); err != nil {
		t.Fatalf("ratings table check: %v", err)
	}
	history := service.History.List(0)
	if len(history) != 1 || history[0].Song == nil || history[0].Song.Name != "Legacy Song" {
		t.Fatalf("history not migrated: %+v", history)
	}
	tasks := service.Downloads.List()
	if len(tasks) != 1 || tasks[0].ID != "dl-legacy" || tasks[0].Status != "done" {
		t.Fatalf("downloads not migrated: %+v", tasks)
	}
	if keys := service.Downloads.DownloadedKeys(); len(keys) != 1 || keys[0] != songIdentity(song) {
		t.Fatalf("download index not migrated: %v", keys)
	}

	// Every legacy file is kept as a backup and never read again.
	for _, name := range legacyJSONFiles {
		if _, err := os.Stat(filepath.Join(dir, name)); !os.IsNotExist(err) {
			t.Fatalf("%s should have been renamed away, stat err=%v", name, err)
		}
		if _, err := os.Stat(filepath.Join(dir, name+".bak")); err != nil {
			t.Fatalf("%s.bak missing: %v", name, err)
		}
	}
	if _, err := os.Stat(filepath.Join(dir, databaseFileName)); err != nil {
		t.Fatalf("database file missing: %v", err)
	}

	// A second start loads from SQLite without re-importing anything.
	restarted, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	if got := restarted.Cookies()["qq"]; got != "uin=1; qm_keyst=abc" {
		t.Fatalf("cookie lost after restart: %q", got)
	}
	if c, ok := restarted.Collection("pl_legacy"); !ok || len(c.Songs) != 1 {
		t.Fatalf("collection lost after restart: %+v ok=%v", c, ok)
	}
}

func TestLegacyCorruptJSONIsSkipped(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "state.json"), []byte("{broken"), 0o600); err != nil {
		t.Fatal(err)
	}
	writeLegacyJSONFile(t, dir, "ratings.json", map[string]int{"qq\x00a": 2})

	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("corrupt state.json must not block startup: %v", err)
	}
	if got := store.Settings().ThemeMode; got != "system" {
		t.Fatalf("default theme after skipped state.json = %q", got)
	}
	if got := store.db; got == nil {
		t.Fatal("database handle missing")
	}
	if _, err := os.Stat(filepath.Join(dir, "state.json.bak")); err != nil {
		t.Fatalf("corrupt state backup missing: %v", err)
	}
}

func TestCollectionSongMutationsPersistAcrossRestart(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	collection, err := store.CreateCollection("Road Trip")
	if err != nil {
		t.Fatalf("create collection: %v", err)
	}
	songs := []model.Song{
		{ID: "local:/a.mp3", Source: "local", Name: "A"},
		{ID: "local:/b.mp3", Source: "local", Name: "B"},
		{ID: "local:/c.mp3", Source: "local", Name: "C"},
	}
	if _, err := store.AddSongs(collection.ID, songs); err != nil {
		t.Fatalf("add songs: %v", err)
	}
	if _, err := store.RemoveSong(collection.ID, "local", "local:/b.mp3"); err != nil {
		t.Fatalf("remove song: %v", err)
	}
	store.ReplaceSong(model.Song{ID: "local:/c.mp3", Source: "local", Name: "C Renamed"})
	if _, err := store.AddSongs(collection.ID, []model.Song{{ID: "local:/d.mp3", Source: "local", Name: "D"}}); err != nil {
		t.Fatalf("add song after remove: %v", err)
	}
	if _, err := store.RenameCollection(collection.ID, "Roadtrip"); err != nil {
		t.Fatalf("rename: %v", err)
	}
	if err := store.SetCookie("qq", "cookie"); err != nil {
		t.Fatalf("set cookie: %v", err)
	}

	reopened, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	got, ok := reopened.Collection(collection.ID)
	if !ok {
		t.Fatalf("collection %q missing after restart", collection.ID)
	}
	if got.Name != "Roadtrip" {
		t.Fatalf("name = %q", got.Name)
	}
	if len(got.Songs) != 3 || got.Songs[0].Name != "A" || got.Songs[1].Name != "C Renamed" || got.Songs[2].Name != "D" {
		t.Fatalf("songs after restart = %+v", got.Songs)
	}
	if reopened.Cookies()["qq"] != "cookie" {
		t.Fatal("cookie was not persisted")
	}
	if err := reopened.DeleteCollection(collection.ID); err != nil {
		t.Fatalf("delete: %v", err)
	}
	third, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("reopen after delete: %v", err)
	}
	if _, ok := third.Collection(collection.ID); ok {
		t.Fatal("deleted collection came back after restart")
	}
}

func TestFavoritesPersistAcrossRestart(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	song := model.Song{ID: "qq\x00f1", Source: "qq", Name: "Fav"}
	if _, err := store.AddSongs("favorites", []model.Song{song}); err != nil {
		t.Fatalf("add favorite: %v", err)
	}
	reopened, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	if !reopened.IsFavorite(song.Source, song.ID) {
		t.Fatal("favorite was not persisted")
	}
	if _, err := reopened.RemoveSong("favorites", song.Source, song.ID); err != nil {
		t.Fatalf("remove favorite: %v", err)
	}
	third, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("reopen store again: %v", err)
	}
	if third.IsFavorite(song.Source, song.ID) {
		t.Fatal("removed favorite came back after restart")
	}
}
