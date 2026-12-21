package api

import (
	"path/filepath"
	"testing"
)

func TestDefaultToolOutputDirUsesToolboxFolder(t *testing.T) {
	root := t.TempDir()
	got := defaultToolOutputDir(Settings{DownloadDir: root})
	want := filepath.Join(root, toolOutputDirName)
	if got != want {
		t.Fatalf("defaultToolOutputDir = %q, want %q", got, want)
	}
	if toolOutputDirName != "Toolbox" {
		t.Fatalf("default folder name = %q, want ASCII Toolbox", toolOutputDirName)
	}
}

func TestPickToolEncoderSupportsNativeVorbisFallback(t *testing.T) {
	spec, ok := formatSpecFor("ogg")
	if !ok {
		t.Fatal("ogg format missing")
	}
	if got, found := pickToolEncoder(map[string]bool{"libvorbis": true}, spec); !found || got != "libvorbis" {
		t.Fatalf("preferred encoder = %q (%v), want libvorbis", got, found)
	}
	if got, found := pickToolEncoder(map[string]bool{"vorbis": true}, spec); !found || got != "vorbis" {
		t.Fatalf("fallback encoder = %q (%v), want vorbis", got, found)
	}
	if _, found := pickToolEncoder(map[string]bool{"opus": true}, spec); found {
		t.Fatal("ogg should not accept unrelated encoders")
	}
}

func TestToolCodecArgsForNativeVorbisAddsExperimentalFlag(t *testing.T) {
	spec, _ := formatSpecFor("ogg")
	args := toolCodecArgs(spec, "vorbis", 192)
	want := []string{"-c:a", "vorbis", "-strict", "-2", "-b:a", "192k"}
	if len(args) != len(want) {
		t.Fatalf("args = %v, want %v", args, want)
	}
	for i := range want {
		if args[i] != want[i] {
			t.Fatalf("args = %v, want %v", args, want)
		}
	}
	args = toolCodecArgs(spec, "libvorbis", 192)
	if args[1] != "libvorbis" {
		t.Fatalf("libvorbis args = %v", args)
	}
}
