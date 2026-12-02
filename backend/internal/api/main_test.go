package api

import (
	"fmt"
	"os"
	"testing"
)

// TestMain points the public music folder at a throwaway directory so tests
// never scan or write the developer's real ~/Music library.
func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "soundisle-test-music-*")
	if err != nil {
		fmt.Fprintf(os.Stderr, "create test music dir: %v\n", err)
		os.Exit(1)
	}
	if err := os.Setenv("SOUNDISLE_MUSIC_DIR", dir); err != nil {
		fmt.Fprintf(os.Stderr, "set SOUNDISLE_MUSIC_DIR: %v\n", err)
		_ = os.RemoveAll(dir)
		os.Exit(1)
	}
	code := m.Run()
	_ = os.RemoveAll(dir)
	os.Exit(code)
}
