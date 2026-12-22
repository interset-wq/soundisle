package api

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func writeFakeAudio(t *testing.T, path string, size int) {
	t.Helper()
	if err := os.WriteFile(path, []byte(strings.Repeat("a", size)), 0o644); err != nil {
		t.Fatalf("write %s: %v", path, err)
	}
}

func TestLibraryDedupeKeepsLosslessCopy(t *testing.T) {
	lib, dir := newTestLibrary(t)
	mp3 := filepath.Join(dir, "Artist - Song.mp3")
	flac := filepath.Join(dir, "Artist - Song.flac")
	other := filepath.Join(dir, "Artist - Other.mp3")
	writeFakeAudio(t, mp3, 16)
	writeFakeAudio(t, flac, 4096)
	writeFakeAudio(t, other, 32)
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}

	groups := lib.Duplicates()
	if len(groups) != 1 {
		t.Fatalf("groups = %d, want 1: %+v", len(groups), groups)
	}
	group := groups[0]
	if group.KeepPath != flac {
		t.Fatalf("keep = %q, want the lossless flac", group.KeepPath)
	}
	if len(group.Remove) != 1 || group.Remove[0] != mp3 {
		t.Fatalf("remove = %v, want [%s]", group.Remove, mp3)
	}
	if !group.Files[0].Lossless || group.Files[1].Lossless {
		t.Fatalf("lossless flags = %+v", group.Files)
	}

	dry := lib.Dedupe(false)
	if dry.Applied || len(dry.Groups) != 1 {
		t.Fatalf("dry run = %+v", dry)
	}
	if _, err := os.Stat(mp3); err != nil {
		t.Fatalf("dry run must not move files: %v", err)
	}

	result := lib.Dedupe(true)
	if !result.Applied || len(result.Moved) != 1 || len(result.Skipped) != 0 {
		t.Fatalf("apply = %+v", result)
	}
	if _, err := os.Stat(mp3); !os.IsNotExist(err) {
		t.Fatalf("duplicate still exists at its old path")
	}
	if _, err := os.Stat(mp3 + ".dup"); err != nil {
		t.Fatalf("duplicate was not quarantined as .dup: %v", err)
	}
	if _, err := os.Stat(flac); err != nil {
		t.Fatalf("kept file disappeared: %v", err)
	}

	// The .dup extension is ignored by the scanner, so the library now has the
	// kept copy and the unrelated song only.
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("rescan: %v", err)
	}
	if got := lib.Count(); got != 2 {
		t.Fatalf("library count after dedupe = %d, want 2", got)
	}
	if groups := lib.Duplicates(); len(groups) != 0 {
		t.Fatalf("duplicates remain after apply: %+v", groups)
	}
}

func TestLibraryDedupeKeepsLargerLossyCopy(t *testing.T) {
	lib, dir := newTestLibrary(t)
	small := filepath.Join(dir, "Band - Track.mp3")
	large := filepath.Join(dir, "Band - Track (1).mp3")
	writeFakeAudio(t, small, 10)
	writeFakeAudio(t, large, 300)
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}

	// The file name adds a "(1)" suffix, but tags are absent, so the inferred
	// titles differ. Rename both entries' display metadata to model two copies
	// of the same song that came from different sources.
	lib.mu.Lock()
	for _, entry := range lib.entries {
		entry.song.Artist = "Band"
		entry.song.Name = "Track"
	}
	lib.mu.Unlock()

	groups := lib.Duplicates()
	if len(groups) != 1 || groups[0].KeepPath != large {
		t.Fatalf("groups = %+v, want the larger mp3 kept", groups)
	}
}

func TestLibraryDedupeNormalizesCaseAndWhitespace(t *testing.T) {
	lib, dir := newTestLibrary(t)
	first := filepath.Join(dir, "A - One.mp3")
	second := filepath.Join(dir, "B - Two.flac")
	writeFakeAudio(t, first, 10)
	writeFakeAudio(t, second, 10)
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}
	lib.mu.Lock()
	lib.entries[first].song.Artist = "The  Band"
	lib.entries[first].song.Name = "Song Name"
	lib.entries[second].song.Artist = "the band"
	lib.entries[second].song.Name = " song   name "
	lib.mu.Unlock()

	groups := lib.Duplicates()
	if len(groups) != 1 {
		t.Fatalf("groups = %d, want 1", len(groups))
	}
	if groups[0].Artist != "the band" || groups[0].Name != "song name" {
		t.Fatalf("group display = %q - %q", groups[0].Artist, groups[0].Name)
	}
	if groups[0].KeepPath != second {
		t.Fatalf("keep = %q, want the flac", groups[0].KeepPath)
	}
}

func TestLibraryDedupeHTTPDryRunAndApply(t *testing.T) {
	dataDir := t.TempDir()
	service, err := NewService(dataDir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	downloadDir := filepath.Join(dataDir, "library")
	if err := os.MkdirAll(downloadDir, 0o755); err != nil {
		t.Fatal(err)
	}
	settings := service.Store.Settings()
	settings.DownloadDir = downloadDir
	if _, err := service.Store.UpdateSettings(settings); err != nil {
		t.Fatal(err)
	}
	mp3 := filepath.Join(downloadDir, "Artist - Song.mp3")
	flac := filepath.Join(downloadDir, "Artist - Song.flac")
	writeFakeAudio(t, mp3, 12)
	writeFakeAudio(t, flac, 4096)

	server := httptest.NewServer(service.Handler())
	defer server.Close()

	call := func(method, path, body string) []byte {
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
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s %s = %d: %s", method, path, resp.StatusCode, raw)
		}
		return raw
	}

	var listed LibraryDuplicatesResponse
	if err := json.Unmarshal(call(http.MethodGet, "/api/v1/library/duplicates", ""), &listed); err != nil {
		t.Fatal(err)
	}
	if listed.Count != 1 || len(listed.Groups) != 1 || listed.Groups[0].KeepPath != flac {
		t.Fatalf("duplicates = %+v", listed)
	}

	var dry DedupeResult
	if err := json.Unmarshal(call(http.MethodPost, "/api/v1/library/dedupe", ""), &dry); err != nil {
		t.Fatal(err)
	}
	if dry.Applied || len(dry.Moved) != 0 {
		t.Fatalf("empty body must stay a dry run: %+v", dry)
	}
	if _, err := os.Stat(mp3); err != nil {
		t.Fatalf("dry run moved the file: %v", err)
	}

	var applied DedupeResult
	if err := json.Unmarshal(call(http.MethodPost, "/api/v1/library/dedupe", `{"apply":true}`), &applied); err != nil {
		t.Fatal(err)
	}
	if !applied.Applied || len(applied.Moved) != 1 {
		t.Fatalf("apply = %+v", applied)
	}
	if _, err := os.Stat(mp3 + ".dup"); err != nil {
		t.Fatalf("duplicate not quarantined: %v", err)
	}
	if _, err := os.Stat(flac); err != nil {
		t.Fatalf("kept file disappeared: %v", err)
	}
}

func TestLibraryTrashDryRunThenApply(t *testing.T) {
	lib, dir := newTestLibrary(t)
	song := filepath.Join(dir, "Artist - Song.mp3")
	keep := filepath.Join(dir, "Artist - Keep.mp3")
	writeFakeAudio(t, song, 32)
	writeFakeAudio(t, keep, 32)
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}

	dry := lib.Trash([]string{"local:" + song}, false)
	if dry.Applied || len(dry.Items) != 1 || len(dry.Moved) != 0 {
		t.Fatalf("dry run = %+v", dry)
	}
	if dry.Items[0].Target != song+".trash" {
		t.Fatalf("target = %q, want %q", dry.Items[0].Target, song+".trash")
	}
	if dry.Items[0].Artist != "Artist" || dry.Items[0].Name != "Song" {
		t.Fatalf("metadata not reported: %+v", dry.Items[0])
	}
	if _, err := os.Stat(song); err != nil {
		t.Fatalf("dry run renamed the file: %v", err)
	}

	applied := lib.Trash([]string{song}, true)
	if !applied.Applied || len(applied.Moved) != 1 || len(applied.Skipped) != 0 {
		t.Fatalf("apply = %+v", applied)
	}
	if _, err := os.Stat(song); !os.IsNotExist(err) {
		t.Fatalf("original path still exists")
	}
	if _, err := os.Stat(song + ".trash"); err != nil {
		t.Fatalf("file was not quarantined: %v", err)
	}
	if _, err := os.Stat(keep); err != nil {
		t.Fatalf("unselected file disappeared: %v", err)
	}
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("rescan: %v", err)
	}
	if got := lib.Count(); got != 1 {
		t.Fatalf("library count after trash = %d, want 1", got)
	}
}

func TestLibraryTrashKeepsSidecarsSharedWithSiblingAudio(t *testing.T) {
	lib, dir := newTestLibrary(t)
	lossy := filepath.Join(dir, "Artist - Song.mp3")
	lossless := filepath.Join(dir, "Artist - Song.flac")
	writeFakeAudio(t, lossy, 16)
	writeFakeAudio(t, lossless, 32)
	lyric := filepath.Join(dir, "Artist - Song.lrc")
	if err := os.WriteFile(lyric, []byte("[00:00.00]hello"), 0o644); err != nil {
		t.Fatalf("write lyric: %v", err)
	}
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}

	result := lib.Trash([]string{lossy}, true)
	if len(result.Skipped) != 0 {
		t.Fatalf("skipped = %+v", result.Skipped)
	}
	if _, err := os.Stat(lossy + ".trash"); err != nil {
		t.Fatalf("audio was not quarantined: %v", err)
	}
	// The .flac twin still plays from that base name, so its lyrics must stay.
	if _, err := os.Stat(lyric); err != nil {
		t.Fatalf("shared lyric sidecar was moved: %v", err)
	}
	if _, err := os.Stat(lyric + ".trash"); !os.IsNotExist(err) {
		t.Fatalf("unexpected lyric quarantine")
	}
}

func TestLibraryTrashRejectsOutsideAndNonAudio(t *testing.T) {
	lib, dir := newTestLibrary(t)
	inside := filepath.Join(dir, "Artist - Song.mp3")
	writeFakeAudio(t, inside, 8)
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}
	outside := filepath.Join(t.TempDir(), "outside.mp3")
	writeFakeAudio(t, outside, 8)
	state := filepath.Join(dir, "soundisle.db")
	writeFakeAudio(t, state, 8)

	result := lib.Trash([]string{outside, state, filepath.Join(dir, "missing.mp3")}, true)
	if len(result.Items) != 0 || len(result.Moved) != 0 {
		t.Fatalf("unexpected quarantine: %+v", result)
	}
	if len(result.Skipped) != 3 {
		t.Fatalf("skipped = %+v, want 3 entries", result.Skipped)
	}
	if _, err := os.Stat(outside); err != nil {
		t.Fatalf("outside file was touched: %v", err)
	}
	if _, err := os.Stat(state); err != nil {
		t.Fatalf("non-audio file was touched: %v", err)
	}
}

func TestLibraryTrashAvoidsOverwritingExistingQuarantine(t *testing.T) {
	lib, dir := newTestLibrary(t)
	song := filepath.Join(dir, "Artist - Song.mp3")
	writeFakeAudio(t, song, 8)
	if err := os.WriteFile(song+".trash", []byte("older"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := lib.Scan(); err != nil {
		t.Fatalf("scan: %v", err)
	}
	result := lib.Trash([]string{song}, true)
	if len(result.Moved) != 1 || result.Moved[0] != song+".trash2" {
		t.Fatalf("moved = %v, want %s", result.Moved, song+".trash2")
	}
	if raw, err := os.ReadFile(song + ".trash"); err != nil || string(raw) != "older" {
		t.Fatalf("existing quarantine was overwritten: %q, %v", raw, err)
	}
}

func TestLibraryTrashHTTPDryRunAndApply(t *testing.T) {
	dataDir := t.TempDir()
	service, err := NewService(dataDir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	downloadDir := filepath.Join(dataDir, "library")
	if err := os.MkdirAll(downloadDir, 0o755); err != nil {
		t.Fatal(err)
	}
	settings := service.Store.Settings()
	settings.DownloadDir = downloadDir
	if _, err := service.Store.UpdateSettings(settings); err != nil {
		t.Fatal(err)
	}
	song := filepath.Join(downloadDir, "Artist - Song.mp3")
	writeFakeAudio(t, song, 16)
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	call := func(body string) []byte {
		t.Helper()
		req, err := http.NewRequest(http.MethodPost, server.URL+"/api/v1/library/trash", strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		req.Header.Set("Content-Type", "application/json")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		raw, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("POST /api/v1/library/trash = %d: %s", resp.StatusCode, raw)
		}
		return raw
	}

	body, _ := json.Marshal(map[string]any{"paths": []string{song}})
	var dry TrashResult
	if err := json.Unmarshal(call(string(body)), &dry); err != nil {
		t.Fatal(err)
	}
	if dry.Applied || len(dry.Items) != 1 || len(dry.Moved) != 0 {
		t.Fatalf("dry run = %+v", dry)
	}
	if _, err := os.Stat(song); err != nil {
		t.Fatalf("dry run moved the file: %v", err)
	}

	body, _ = json.Marshal(map[string]any{"paths": []string{song}, "apply": true})
	var applied TrashResult
	if err := json.Unmarshal(call(string(body)), &applied); err != nil {
		t.Fatal(err)
	}
	if !applied.Applied || len(applied.Moved) != 1 {
		t.Fatalf("apply = %+v", applied)
	}
	if _, err := os.Stat(song + ".trash"); err != nil {
		t.Fatalf("file was not quarantined: %v", err)
	}
}
