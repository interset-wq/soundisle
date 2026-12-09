package corepath

import (
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestDiscoveryRoundTrip(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("SOUNDISLE_STATE_DIR", dir)

	want := Discovery{
		Port:      40123,
		Token:     "secret-token",
		PID:       os.Getpid(),
		BaseURL:   "http://127.0.0.1:40123",
		DataDir:   "/tmp/data",
		Version:   "0.1.0",
		ManagedBy: "cli",
	}
	path, err := WriteDiscovery(want)
	if err != nil {
		t.Fatalf("write discovery: %v", err)
	}
	if path != filepath.Join(dir, "core.json") {
		t.Fatalf("unexpected path %q", path)
	}
	info, err := os.Stat(path)
	if err != nil {
		t.Fatalf("stat: %v", err)
	}
	// Windows has no POSIX permission bits; the 0600 write is best-effort there.
	if runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Fatalf("discovery permissions = %o, want 600", info.Mode().Perm())
	}

	got, err := ReadDiscovery()
	if err != nil {
		t.Fatalf("read discovery: %v", err)
	}
	if got.Token != want.Token || got.BaseURL != want.BaseURL || got.ManagedBy != "cli" {
		t.Fatalf("round trip mismatch: %#v", got)
	}

	RemoveDiscovery(os.Getpid() + 1)
	if _, err := ReadDiscovery(); err != nil {
		t.Fatal("a stale pid must not remove the current discovery file")
	}
	RemoveDiscovery(os.Getpid())
	if _, err := ReadDiscovery(); err == nil {
		t.Fatal("the matching pid should remove the discovery file")
	}
}
