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
