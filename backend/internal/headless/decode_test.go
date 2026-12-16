package headless

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestDetectKindPrefersExtension(t *testing.T) {
	cases := map[string]string{
		"song.mp3":  "mp3",
		"song.flac": "flac",
		"song.wav":  "wav",
		"song.ogg":  "ogg",
		"song.m4a":  "",
		"song.opus": "",
	}
	for name, want := range cases {
		if got := detectKind(name); got != want {
			t.Fatalf("detectKind(%q)=%q, want %q", name, got, want)
		}
	}
}

func TestDetectKindFallsBackToMagic(t *testing.T) {
	dir := t.TempDir()
	cases := []struct {
		name  string
		bytes []byte
		want  string
	}{
		{"id3", append([]byte("ID3"), make([]byte, 9)...), "mp3"},
		{"mpeg", append([]byte{0xFF, 0xFB}, make([]byte, 10)...), "mp3"},
		{"flac", append([]byte("fLaC"), make([]byte, 8)...), "flac"},
		{"ogg", append([]byte("OggS"), make([]byte, 8)...), "ogg"},
		{"wav", append([]byte("RIFF"), make([]byte, 8)...), "wav"},
		{"mp4", append([]byte{0, 0, 0, 0, 'f', 't', 'y', 'p'}, make([]byte, 4)...), ""},
	}
	for _, tc := range cases {
		path := filepath.Join(dir, tc.name)
		if err := os.WriteFile(path, tc.bytes, 0o644); err != nil {
			t.Fatal(err)
		}
		if got := detectKind(path); got != tc.want {
			t.Fatalf("detectKind(%s)=%q, want %q", tc.name, got, tc.want)
		}
	}
}

func TestDetectKindMissingFile(t *testing.T) {
	if got := detectKind(filepath.Join(t.TempDir(), "missing")); got != "" {
		t.Fatalf("detectKind(missing)=%q, want empty", got)
	}
}

func TestEndAction(t *testing.T) {
	cases := []struct {
		loop    string
		hasNext bool
		want    int
	}{
		{"none", true, endAdvance},
		{"none", false, endPause},
		{"playlist", true, endAdvance},
		{"playlist", false, endAdvance},
		{"track", true, endReplay},
		{"track", false, endReplay},
	}
	for _, tc := range cases {
		if got := endAction(tc.loop, tc.hasNext); got != tc.want {
			t.Fatalf("endAction(%q, %v)=%d, want %d", tc.loop, tc.hasNext, got, tc.want)
		}
	}
}

func TestNormalizeLoop(t *testing.T) {
	if got := normalizeLoop(" PLAYLIST "); got != "playlist" {
		t.Fatalf("normalizeLoop=%q", got)
	}
	if got := normalizeLoop("bogus"); got != "" {
		t.Fatalf("normalizeLoop(bogus)=%q, want empty", got)
	}
}

// ffmpeg covers the containers beep cannot decode. The test skips on machines
// without ffmpeg, which is a supported setup: those tracks fail with a hint
// instead of taking the whole player down.
func TestDecodePathTranscodesWithFFmpeg(t *testing.T) {
	ffmpeg, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg is not installed")
	}
	dir := t.TempDir()
	source := filepath.Join(dir, "tone.m4a")
	cmd := exec.Command(ffmpeg, "-nostdin", "-y", "-f", "lavfi",
		"-i", "sine=frequency=440:duration=2", "-c:a", "aac", source)
	if output, err := cmd.CombinedOutput(); err != nil {
		t.Skipf("ffmpeg cannot encode aac here: %v: %s", err, lastLine(string(output)))
	}

	streamer, format, err := decodePath(source, dir)
	if err != nil {
		t.Fatalf("decodePath(m4a): %v", err)
	}
	defer streamer.Close()
	if format.SampleRate != outputSampleRate {
		t.Fatalf("sample rate=%v, want %v", format.SampleRate, outputSampleRate)
	}
	seconds := float64(streamer.Len()) / float64(format.SampleRate)
	if seconds < 1.5 || seconds > 2.5 {
		t.Fatalf("decoded %v seconds, want about 2", seconds)
	}
	cache, err := os.Stat(filepath.Join(dir, "playback_cache"))
	if err != nil || !cache.IsDir() {
		t.Fatalf("expected the PCM cache in the data dir: %v", err)
	}
}

func TestDecodePathExplainsMissingFFmpeg(t *testing.T) {
	dir := t.TempDir()
	source := filepath.Join(dir, "tone.m4a")
	if err := os.WriteFile(source, []byte("not really audio"), 0o644); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", "")
	_, _, err := decodePath(source, dir)
	if err == nil {
		t.Fatal("expected an error without ffmpeg")
	}
	if !strings.Contains(err.Error(), "ffmpeg") {
		t.Fatalf("error %q should mention ffmpeg", err)
	}
}
