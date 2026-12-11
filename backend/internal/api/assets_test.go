package api

import (
	"os"
	"path/filepath"
	"testing"
)

func TestSniffAudioExt(t *testing.T) {
	cases := []struct {
		name     string
		header   []byte
		wantExt  string
		wantFLAC bool
	}{
		{"ogg", []byte("OggS\x00\x02\x00\x00"), "ogg", false},
		{"flac", []byte("fLaC\x00\x00\x00\x00"), "flac", false},
		{"wav", []byte("RIFF\x00\x00\x00\x00WAVEfmt "), "wav", false},
		{"ape", []byte("MAC \x00\x00\x00\x00"), "ape", false},
		{"wv", []byte("wvpk\x00\x00\x00\x00"), "wv", false},
		{"flac in mp4", []byte("\x00\x00\x00 ftypfLaC\x00\x00\x00\x00"), "m4a", true},
		// An ordinary MP4/M4A is not lossless.
		{"m4a", []byte("\x00\x00\x00 ftypM4A \x00\x00\x00\x00"), "m4a", false},
		{"mp3", []byte{0xff, 0xfb, 0x90, 0x00}, "", false},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			path := filepath.Join(t.TempDir(), "sample.bin")
			if err := os.WriteFile(path, tc.header, 0o644); err != nil {
				t.Fatal(err)
			}
			gotExt, gotFLAC := sniffAudioExt(path)
			if gotExt != tc.wantExt || gotFLAC != tc.wantFLAC {
				t.Fatalf("sniff = (%q, %v), want (%q, %v)", gotExt, gotFLAC, tc.wantExt, tc.wantFLAC)
			}
		})
	}
}

// The asset cache keeps lyrics and covers out of the music folder while the
// scanner still discovers them for playback and the UI.
func TestLibraryReadsCachedAssets(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	audio := filepath.Join(store.Settings().DownloadDir, "Artist - Song.mp3")
	if err := os.WriteFile(audio, []byte("not really audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	root := assetCacheRoot(store.Settings(), store.DataDir())
	for _, sub := range []string{"lyrics", "covers"} {
		if err := os.MkdirAll(filepath.Join(root, sub), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(cachedLyricPath(root, audio), []byte("[00:01.00]hello"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(cachedCoverPath(root, audio, ".jpg"), []byte("cover-bytes"), 0o644); err != nil {
		t.Fatal(err)
	}

	library := NewLibrary(dir, store)
	songs, err := library.Scan()
	if err != nil {
		t.Fatalf("scan: %v", err)
	}
	if len(songs) != 1 {
		t.Fatalf("scanned %d songs, want 1", len(songs))
	}
	if songs[0].Extra["hasCover"] != "1" {
		t.Fatalf("cached cover not detected: %v", songs[0].Extra)
	}
	lyrics, err := library.Lyrics(audio)
	if err != nil || lyrics != "[00:01.00]hello" {
		t.Fatalf("lyrics = %q, %v", lyrics, err)
	}
	// Nothing was written next to the audio.
	base := audio[:len(audio)-len(filepath.Ext(audio))]
	for _, ext := range append([]string{".lrc"}, sidecarCoverExts...) {
		if _, err := os.Stat(base + ext); !os.IsNotExist(err) {
			t.Fatalf("sidecar %s leaked into the music folder: %v", ext, err)
		}
	}
}

// Deleting a track must drop its cached assets too, otherwise re-downloading
// the same path would silently reuse stale lyrics/art.
func TestLibraryDeleteRemovesCachedAssets(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	audio := filepath.Join(store.Settings().DownloadDir, "Artist - Song.mp3")
	if err := os.WriteFile(audio, []byte("audio"), 0o644); err != nil {
		t.Fatal(err)
	}
	root := assetCacheRoot(store.Settings(), store.DataDir())
	if err := os.MkdirAll(filepath.Join(root, "lyrics"), 0o755); err != nil {
		t.Fatal(err)
	}
	lyric := cachedLyricPath(root, audio)
	if err := os.WriteFile(lyric, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	library := NewLibrary(dir, store)
	if _, err := library.Scan(); err != nil {
		t.Fatal(err)
	}
	if err := library.Delete(audio); err != nil {
		t.Fatalf("delete: %v", err)
	}
	if _, err := os.Stat(lyric); !os.IsNotExist(err) {
		t.Fatalf("cached lyric still exists: %v", err)
	}
}
