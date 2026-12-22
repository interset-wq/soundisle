package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func TestM3UEntriesSkipsCommentsAndBOM(t *testing.T) {
	content := "\ufeff#EXTM3U\r\n#EXTINF:10,X - A\r\nD:\\Music\\a.mp3\r\n\r\n  \r\n#EXTINF:20,X - B\r\nD:\\Music\\b.flac\r\n"
	got := m3uEntries(content)
	want := []string{`D:\Music\a.mp3`, `D:\Music\b.flac`}
	if len(got) != len(want) {
		t.Fatalf("entries = %q", got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("entry %d = %q, want %q", i, got[i], want[i])
		}
	}
}

func TestResolveM3UTrack(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "playlist")
	absolute := filepath.Join(dir, "music", "song.mp3")

	if path, local := resolveM3UTrack(absolute, dir); !local || path != absolute {
		t.Fatalf("absolute path = %q, local = %v", path, local)
	}
	// Relative entries are resolved against the playlist folder, and forward
	// slashes (the common form in playlists written on other systems) work.
	if path, local := resolveM3UTrack("music/song.mp3", dir); !local || path != absolute {
		t.Fatalf("relative path = %q, local = %v", path, local)
	}
	if _, local := resolveM3UTrack("https://music.163.com/#/song?id=1", dir); local {
		t.Fatal("online entry should not resolve to a local path")
	}
}

func TestBuildM3UImportMatchesLibrary(t *testing.T) {
	dir := t.TempDir()
	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	track := filepath.Join(dir, "Music", "晴天.mp3")
	song := model.Song{ID: "local:" + track, Source: "local", Name: "晴天", Link: track}
	service.Library.entries[track] = &localEntry{path: track, song: song}

	content := strings.Join([]string{
		"#EXTM3U",
		"#EXTINF:269,周杰伦 - 晴天",
		track,
		// Relative to the playlist folder (the data dir here).
		filepath.Join("Music", "晴天.mp3"),
		// Repeated track: collapsed.
		track,
		`D:\nowhere\missing.mp3`,
		"https://music.163.com/#/song?id=1",
		"",
	}, "\n")

	result := service.buildM3UImport("我的歌单", dir, content)
	if len(result.Matched) != 1 {
		t.Fatalf("matched = %d (%v)", len(result.Matched), result.Matched)
	}
	if result.Matched[0].Name != "晴天" {
		t.Fatalf("matched song = %q", result.Matched[0].Name)
	}
	if len(result.Missing) != 1 {
		t.Fatalf("missing = %v", result.Missing)
	}
	if result.Online != 1 {
		t.Fatalf("online = %d", result.Online)
	}
}

func TestImportM3UHTTP(t *testing.T) {
	dir := t.TempDir()
	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	track := filepath.Join(dir, "Music", "a.mp3")
	song := model.Song{ID: "local:" + track, Source: "local", Name: "A", Link: track}
	service.Library.entries[track] = &localEntry{path: track, song: song}

	playlist := filepath.Join(dir, "in.m3u8")
	if err := os.WriteFile(playlist, []byte("#EXTM3U\n"+track+"\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	server := httptest.NewServer(service.Handler())
	defer server.Close()

	post := func(body map[string]any) *http.Response {
		raw, _ := json.Marshal(body)
		req, err := http.NewRequest(http.MethodPost, server.URL+"/api/v1/import/m3u", bytes.NewReader(raw))
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		req.Header.Set("Content-Type", "application/json")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		return resp
	}

	resp := post(map[string]any{"path": playlist})
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d", resp.StatusCode)
	}
	var payload struct {
		Name    string       `json:"name"`
		Matched []model.Song `json:"matched"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&payload); err != nil {
		t.Fatal(err)
	}
	if len(payload.Matched) != 1 {
		t.Fatalf("matched = %d", len(payload.Matched))
	}
	// The name comes from the file name when the caller did not pass one.
	if payload.Name != "in" {
		t.Fatalf("name = %q", payload.Name)
	}

	if resp2 := post(map[string]any{"path": playlist, "content": "#EXTM3U\n"}); resp2.StatusCode != http.StatusBadRequest {
		t.Fatalf("both sources status = %d", resp2.StatusCode)
	} else {
		resp2.Body.Close()
	}
	if resp3 := post(map[string]any{"content": "#EXTM3U\n#EXTINF:1,x\n"}); resp3.StatusCode != http.StatusBadRequest {
		t.Fatalf("empty playlist status = %d", resp3.StatusCode)
	} else {
		resp3.Body.Close()
	}
}

func TestSongByPathMatchesCaseOnWindows(t *testing.T) {
	dir := t.TempDir()
	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	track := filepath.Join(dir, "Music", "Abc.mp3")
	song := model.Song{ID: "local:" + track, Source: "local", Name: "Abc", Link: track}
	service.Library.entries[track] = &localEntry{path: track, song: song}

	if _, ok := service.Library.SongByPath(track); !ok {
		t.Fatal("exact path should match")
	}
	_, ok := service.Library.SongByPath(strings.ToLower(track))
	if runtime.GOOS == "windows" && !ok {
		t.Fatal("case-insensitive match expected on windows")
	}
	if runtime.GOOS != "windows" && ok {
		t.Fatal("case-insensitive match should be windows-only")
	}
}
