package api

import (
	"os"
	"path/filepath"
	"testing"
)

func TestDefaultDownloadDirUsesPublicMusic(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)

	got := defaultDownloadDir(t.TempDir())
	want := filepath.Join(music, publicMusicFolderName)
	if got != want {
		t.Fatalf("defaultDownloadDir = %q, want %q", got, want)
	}
	if filepath.Base(want) != "Soundisle" {
		t.Fatalf("default folder name = %q, want ASCII Soundisle", filepath.Base(want))
	}
	if publicMusicDir() != music {
		t.Fatalf("publicMusicDir = %q, want %q", publicMusicDir(), music)
	}
}

func TestPublicMusicDirTrimsOverride(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", "  "+music+"\t")
	if got := publicMusicDir(); got != music {
		t.Fatalf("publicMusicDir = %q, want %q", got, music)
	}
}

func TestOpenStoreMigratesLegacyPublicDownloadDir(t *testing.T) {
	if !isDesktopPlatform() {
		t.Skip("desktop-only migration")
	}
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dataDir := t.TempDir()
	old := filepath.Join(music, legacyPublicMusicFolderName)
	if err := os.MkdirAll(old, 0o755); err != nil {
		t.Fatalf("mkdir old music folder: %v", err)
	}

	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	settings := store.Settings()
	settings.DownloadDir = old
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}

	reopened, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("reopen store: %v", err)
	}
	want := filepath.Join(music, publicMusicFolderName)
	if got := reopened.Settings().DownloadDir; got != want {
		t.Fatalf("download dir = %q, want migrated %q", got, want)
	}
}

func TestLocalRootsIncludesMusicAndLegacyDownloads(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dataDir := t.TempDir()

	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	settings := store.Settings()
	// Pretend an old install still downloads into the private folder, while
	// the public Music folder already holds user files.
	legacy := filepath.Join(dataDir, "downloads")
	if err := os.MkdirAll(legacy, 0o755); err != nil {
		t.Fatalf("mkdir legacy: %v", err)
	}
	settings.DownloadDir = legacy
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}

	roots := localRoots(settings, dataDir)
	if !containsPath(roots, music) {
		t.Fatalf("roots = %v, want public music %q", roots, music)
	}
	if !containsPath(roots, legacy) {
		t.Fatalf("roots = %v, want legacy downloads %q", roots, legacy)
	}
}

func TestLocalRootsDropsNestedDownloadDir(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	dataDir := t.TempDir()

	store, err := OpenStore(dataDir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	settings := store.Settings()
	inner := filepath.Join(music, publicMusicFolderName)
	if err := os.MkdirAll(inner, 0o755); err != nil {
		t.Fatalf("mkdir inner: %v", err)
	}
	settings.DownloadDir = inner
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}

	roots := localRoots(settings, dataDir)
	if containsPath(roots, inner) {
		t.Fatalf("roots = %v, nested download dir should be dropped", roots)
	}
	if !containsPath(roots, music) {
		t.Fatalf("roots = %v, want public music %q", roots, music)
	}
}

func TestWithinLocalRoots(t *testing.T) {
	base := t.TempDir()
	root := filepath.Join(base, "Music")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatalf("mkdir root: %v", err)
	}
	inside := filepath.Join(root, "Artist", "Song.mp3")
	outside := filepath.Join(base, "Music2", "Song.mp3")
	sibling := filepath.Join(base, "Other", "Song.mp3")

	if !withinLocalRoots(root, []string{root}) {
		t.Fatal("root itself should be inside")
	}
	if !withinLocalRoots(inside, []string{root}) {
		t.Fatal("nested file should be inside")
	}
	if withinLocalRoots(outside, []string{root}) {
		t.Fatal("prefix-sibling path must not be inside")
	}
	if withinLocalRoots(sibling, []string{root}) {
		t.Fatal("unrelated path must not be inside")
	}
}

func containsPath(paths []string, want string) bool {
	want = filepath.Clean(want)
	for _, path := range paths {
		if filepath.Clean(path) == want {
			return true
		}
	}
	return false
}

func TestValidateMusicRootRejectsRootAndHome(t *testing.T) {
	if !isDesktopPlatform() {
		t.Skip("desktop-only guard")
	}
	if err := validateMusicRoot(filepath.Join(t.TempDir(), "Music")); err != nil {
		t.Fatalf("normal music folder rejected: %v", err)
	}
	if err := validateMusicRoot(string(filepath.Separator)); err == nil {
		t.Fatal("filesystem root should be rejected")
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" {
		if err := validateMusicRoot(home); err == nil {
			t.Fatal("home directory should be rejected")
		}
	}
}

func TestUpdateSettingsRejectsFilesystemRoot(t *testing.T) {
	if !isDesktopPlatform() {
		t.Skip("desktop-only guard")
	}
	store, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	settings := store.Settings()
	before := settings.DownloadDir
	settings.DownloadDir = string(filepath.Separator)
	if _, err := store.UpdateSettings(settings); err == nil {
		t.Fatal("expected the filesystem root to be rejected")
	}
	if got := store.Settings().DownloadDir; got != before {
		t.Fatalf("download dir changed after rejected update: %q", got)
	}
}
