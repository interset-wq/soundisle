package appversion

import (
	"os"
	"path/filepath"
	"regexp"
	"testing"
)

// TestCoreVersionMatchesApp keeps the core/CLI version equal to the single
// version source in app/pubspec.yaml.
func TestCoreVersionMatchesApp(t *testing.T) {
	pubspec := filepath.Join("..", "..", "..", "app", "pubspec.yaml")
	raw, err := os.ReadFile(pubspec)
	if err != nil {
		t.Fatalf("read %s: %v", pubspec, err)
	}
	match := regexp.MustCompile(`(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+\s*$`).FindSubmatch(raw)
	if match == nil {
		t.Fatalf("%s has no version: X.Y.Z+N line", pubspec)
	}
	want := string(match[1])
	if Version != want {
		t.Fatalf("core version %q does not match %s version %q; run scripts/sync_version.sh", Version, pubspec, want)
	}
}
