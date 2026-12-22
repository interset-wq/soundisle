package api

import (
	"database/sql"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func newTestLibrary(t *testing.T) (*Library, string) {
	t.Helper()
	dataDir := t.TempDir()
	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	settings := store.Settings()
	settings.DownloadDir = filepath.Join(dataDir, "downloads")
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	return NewLibrary(dataDir, store), settings.DownloadDir
}

func TestDeleteManyRemovesFilesAndLyrics(t *testing.T) {
	lib, dir := newTestLibrary(t)
	first := filepath.Join(dir, "Artist - One.mp3")
	second := filepath.Join(dir, "Artist - Two.mp3")
	for _, path := range []string{first, second} {
		if err := os.WriteFile(path, []byte("audio"), 0o644); err != nil {
			t.Fatalf("write %s: %v", path, err)
		}
	}
	lrc := strings.TrimSuffix(first, filepath.Ext(first)) + ".lrc"
	if err := os.WriteFile(lrc, []byte("[00:00.00]hi"), 0o644); err != nil {
		t.Fatalf("write lrc: %v", err)
	}
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}
	if got := lib.Count(); got != 2 {
		t.Fatalf("scanned %d files, want 2", got)
	}

	outside := filepath.Join(t.TempDir(), "outside.mp3")
	if err := os.WriteFile(outside, []byte("keep"), 0o644); err != nil {
		t.Fatalf("write outside: %v", err)
	}
	deleted, failed := lib.DeleteMany([]string{first, outside, filepath.Join(dir, "missing.mp3")})
	if deleted != 1 {
		t.Fatalf("deleted %d, want 1", deleted)
	}
	if len(failed) != 2 {
		t.Fatalf("failed = %v, want 2 entries", failed)
	}
	if _, err := os.Stat(first); !os.IsNotExist(err) {
		t.Fatalf("deleted file still exists: %v", err)
	}
	if _, err := os.Stat(lrc); !os.IsNotExist(err) {
		t.Fatalf("sidecar lyrics were not removed: %v", err)
	}
	if _, err := os.Stat(outside); err != nil {
		t.Fatalf("file outside the download dir was touched: %v", err)
	}
	if _, err := os.Stat(second); err != nil {
		t.Fatalf("unselected file was removed: %v", err)
	}
	if got := lib.Count(); got != 1 {
		t.Fatalf("library has %d entries, want 1", got)
	}
}

func TestDeleteManyRejectsOutsidePathsOnly(t *testing.T) {
	lib, dir := newTestLibrary(t)
	inside := filepath.Join(dir, "Inside.mp3")
	if err := os.WriteFile(inside, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write: %v", err)
	}
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}
	deleted, failed := lib.DeleteMany([]string{filepath.Join(dir, "..", "state.json"), inside})
	if deleted != 1 || len(failed) != 1 {
		t.Fatalf("deleted=%d failed=%v, want 1/1", deleted, failed)
	}
}

func TestLibraryServesSidecarCoverAndLyrics(t *testing.T) {
	lib, dir := newTestLibrary(t)
	path := filepath.Join(dir, "Artist - Song.mp3")
	if err := os.WriteFile(path, []byte("not real audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	base := strings.TrimSuffix(path, filepath.Ext(path))
	coverBytes := []byte("\x89PNG\r\n\x1a\nfake-cover")
	if err := os.WriteFile(base+".cover.png", coverBytes, 0o644); err != nil {
		t.Fatalf("write cover: %v", err)
	}
	if err := os.WriteFile(base+".lrc", []byte("\ufeff[00:01.00]第一句\n"), 0o644); err != nil {
		t.Fatalf("write lrc: %v", err)
	}

	songs, err := lib.Scan()
	if err != nil || len(songs) != 1 {
		t.Fatalf("scan = %v, %v", songs, err)
	}

	req := httptest.NewRequest(http.MethodGet, "/api/v1/library/cover?path="+url.QueryEscape(path), nil)
	rec := httptest.NewRecorder()
	lib.ServeCover(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("cover status = %d", rec.Code)
	}
	if got := rec.Header().Get("Content-Type"); got != "image/png" {
		t.Fatalf("cover content-type = %q, want image/png", got)
	}
	if string(rec.Body.Bytes()) != string(coverBytes) {
		t.Fatalf("cover body mismatch")
	}

	lrc, err := lib.Lyrics(path)
	if err != nil {
		t.Fatalf("lyrics: %v", err)
	}
	if lrc != "[00:01.00]第一句\n" {
		t.Fatalf("lyrics = %q", lrc)
	}

	if err := lib.Delete(path); err != nil {
		t.Fatalf("delete: %v", err)
	}
	for _, sidecar := range []string{base + ".cover.png", base + ".lrc"} {
		if _, err := os.Stat(sidecar); !os.IsNotExist(err) {
			t.Fatalf("sidecar %s still exists: %v", sidecar, err)
		}
	}
}

func TestLibraryRejectsLyricsOutsideDownloadDir(t *testing.T) {
	lib, _ := newTestLibrary(t)
	outside := filepath.Join(t.TempDir(), "secret.mp3")
	if err := os.WriteFile(outside, []byte("x"), 0o644); err != nil {
		t.Fatalf("write: %v", err)
	}
	if _, err := lib.Lyrics(outside); err == nil {
		t.Fatal("expected outside path to be rejected")
	}
}

func TestUpdateMetaOverridesAndPersists(t *testing.T) {
	lib, dir := newTestLibrary(t)
	path := filepath.Join(dir, "Artist - Old.mp3")
	if err := os.WriteFile(path, []byte("not real audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}

	song, err := lib.UpdateMeta(path, "新的标题", "新的歌手", "新的专辑")
	if err != nil {
		t.Fatalf("update meta: %v", err)
	}
	if song.Name != "新的标题" || song.Artist != "新的歌手" || song.Album != "新的专辑" {
		t.Fatalf("song after edit = %+v", song)
	}
	var storedMeta int
	if err := lib.store.db.with(func(db *sql.DB) error {
		return db.QueryRow(`SELECT COUNT(*) FROM local_meta WHERE path = ?`, path).Scan(&storedMeta)
	}); err != nil || storedMeta != 1 {
		t.Fatalf("meta override not stored: count=%d err=%v", storedMeta, err)
	}

	// A fresh library (app restart) must apply the stored overrides.
	restarted := NewLibrary(lib.dataDir, lib.store)
	if _, err := restarted.Scan(); err != nil {
		t.Fatalf("rescan: %v", err)
	}
	songs := restarted.Songs("", 0, 0)
	if len(songs) != 1 || songs[0].Name != "新的标题" || songs[0].Album != "新的专辑" {
		t.Fatalf("restored songs = %+v", songs)
	}

	// Empty fields clear the override and fall back to the file name.
	restored, err := restarted.UpdateMeta(path, "", "", "")
	if err != nil {
		t.Fatalf("clear meta: %v", err)
	}
	if restored.Name != "Old" || restored.Artist != "Artist" || restored.Album != "" {
		t.Fatalf("song after clearing = %+v", restored)
	}
}

func TestUpdateMetaRefreshesCollections(t *testing.T) {
	lib, dir := newTestLibrary(t)
	path := filepath.Join(dir, "Artist - Old.mp3")
	if err := os.WriteFile(path, []byte("not real audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	songs, err := lib.Scan()
	if err != nil || len(songs) != 1 {
		t.Fatalf("scan = %v, %v", songs, err)
	}
	if _, err := lib.store.AddSongs("favorites", songs); err != nil {
		t.Fatalf("add favorite: %v", err)
	}
	if _, err := lib.UpdateMeta(path, "新标题", "新歌手", ""); err != nil {
		t.Fatalf("update meta: %v", err)
	}
	for _, collection := range lib.store.Collections() {
		for _, song := range collection.Songs {
			if song.Source != "local" {
				continue
			}
			if song.Name != "新标题" || song.Artist != "新歌手" {
				t.Fatalf("collection %s kept stale song %+v", collection.ID, song)
			}
		}
	}
}

func TestRefreshPicksUpNewCoverVersion(t *testing.T) {
	lib, dir := newTestLibrary(t)
	path := filepath.Join(dir, "Artist - Song.mp3")
	if err := os.WriteFile(path, []byte("not real audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	songs, err := lib.Scan()
	if err != nil || len(songs) != 1 {
		t.Fatalf("scan = %v, %v", songs, err)
	}
	if songs[0].Extra["hasCover"] != "0" {
		t.Fatalf("track without artwork hasCover = %q, want 0", songs[0].Extra["hasCover"])
	}

	base := strings.TrimSuffix(path, filepath.Ext(path))
	cover := base + ".cover.png"
	if err := os.WriteFile(cover, []byte("first"), 0o644); err != nil {
		t.Fatalf("write cover: %v", err)
	}
	first, err := lib.Refresh(path)
	if err != nil {
		t.Fatalf("refresh: %v", err)
	}
	if first.Extra["hasCover"] != "1" || !strings.Contains(first.Cover, "&v=") {
		t.Fatalf("cover after refresh = %q extra=%v", first.Cover, first.Extra)
	}

	later := time.Now().Add(2 * time.Second)
	if err := os.Chtimes(cover, later, later); err != nil {
		t.Fatalf("chtimes: %v", err)
	}
	second, err := lib.Refresh(path)
	if err != nil {
		t.Fatalf("second refresh: %v", err)
	}
	if second.Cover == first.Cover {
		t.Fatalf("cover URL did not change after replacing artwork: %q", second.Cover)
	}
}

func TestScanIncludesPublicMusicDir(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dataDir := t.TempDir()
	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	path := filepath.Join(music, "Artist - Public.mp3")
	if err := os.WriteFile(path, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write music file: %v", err)
	}

	lib := NewLibrary(dataDir, store)
	songs, err := lib.Scan()
	if err != nil {
		t.Fatalf("scan: %v", err)
	}
	if len(songs) != 1 || songs[0].Link != path {
		t.Fatalf("songs = %+v, want the file in %q", songs, music)
	}
	if !lib.Within(path) {
		t.Fatalf("public music file %q should be within the library", path)
	}
}

func TestScanIncludesLegacyPrivateDownloads(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dataDir := t.TempDir()
	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	legacy := filepath.Join(dataDir, "downloads")
	if err := os.MkdirAll(legacy, 0o755); err != nil {
		t.Fatalf("mkdir legacy: %v", err)
	}
	path := filepath.Join(legacy, "Artist - Old.mp3")
	if err := os.WriteFile(path, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write legacy file: %v", err)
	}

	lib := NewLibrary(dataDir, store)
	songs, err := lib.Scan()
	if err != nil {
		t.Fatalf("scan: %v", err)
	}
	if len(songs) != 1 || songs[0].Link != path {
		t.Fatalf("songs = %+v, want the file in %q", songs, legacy)
	}
	if !lib.Within(path) {
		t.Fatalf("legacy file %q should remain playable", path)
	}
}

func TestLibraryRejectsFilesOutsideEveryRoot(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dataDir := t.TempDir()
	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	outside := filepath.Join(t.TempDir(), "secret.mp3")
	if err := os.WriteFile(outside, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write outside file: %v", err)
	}

	lib := NewLibrary(dataDir, store)
	if lib.Within(outside) {
		t.Fatalf("file %q outside every root must be rejected", outside)
	}
}
