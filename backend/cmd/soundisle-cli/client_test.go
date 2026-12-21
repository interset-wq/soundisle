package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestFindCoreBinaryAcceptsHostSidecar(t *testing.T) {
	path := filepath.Join(t.TempDir(), hostCoreBinaryName())
	if err := os.WriteFile(path, []byte("stub"), 0o755); err != nil {
		t.Fatalf("write stub core: %v", err)
	}
	t.Setenv("SOUNDISLE_CORE_BIN", path)

	got, err := findCoreBinary("")
	if err != nil {
		t.Fatalf("findCoreBinary: %v", err)
	}
	if got != path {
		t.Fatalf("findCoreBinary = %q, want %q", got, path)
	}
}
