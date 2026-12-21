package api

import (
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
)

// isDesktopPlatform reports whether the app is running on a desktop OS where
// the user's public Music folder is directly usable.
func isDesktopPlatform() bool {
	switch runtime.GOOS {
	case "linux", "windows", "darwin":
		return true
	default:
		return false
	}
}

// legacyDownloadDir is where desktop builds stored downloads before the public
// Music folder became the default. It stays readable so existing libraries and
// restored queues keep working after the switch.
func legacyDownloadDir(dataDir string) string {
	return filepath.Join(dataDir, "downloads")
}

// publicMusicDir returns the folder desktop builds treat as the system music
// library. SOUNDISLE_MUSIC_DIR overrides it, which also keeps tests isolated
// from the real home directory.
func publicMusicDir() string {
	if custom := strings.TrimSpace(os.Getenv("SOUNDISLE_MUSIC_DIR")); custom != "" {
		return custom
	}
	if !isDesktopPlatform() {
		return ""
	}
	home, err := os.UserHomeDir()
	if err != nil || strings.TrimSpace(home) == "" {
		return ""
	}
	// Prefer an existing folder so localized Linux/Windows installs that use
	// `音乐` instead of `Music` land in the right place.
	for _, name := range []string{"Music", "音乐"} {
		dir := filepath.Join(home, name)
		if info, err := os.Stat(dir); err == nil && info.IsDir() {
			return dir
		}
	}
	return filepath.Join(home, "Music")
}

// publicMusicFolderName is the ASCII folder inside the system Music directory
// that desktop downloads land in. Android exports use the same name.
const publicMusicFolderName = "Soundisle"

// legacyPublicMusicFolderName is the old localized folder name. The Music root
// itself stays a library root, so files left there keep playing after the
// switch, and settings pointing at it are migrated on startup.
const legacyPublicMusicFolderName = "声屿"

// defaultDownloadDir is where new downloads go. Desktop builds share the
// public Music folder instead of hiding files inside app data.
func defaultDownloadDir(dataDir string) string {
	if music := publicMusicDir(); music != "" {
		return filepath.Join(music, publicMusicFolderName)
	}
	return legacyDownloadDir(dataDir)
}

// legacyPublicDownloadDir is the pre-ASCII default folder desktop installs
// used. It is only referenced for migrating existing settings.
func legacyPublicDownloadDir() string {
	if music := publicMusicDir(); music != "" {
		return filepath.Join(music, legacyPublicMusicFolderName)
	}
	return ""
}

// localRoots lists every directory that belongs to the local library: the
// configured download folder, the public Music folder on desktop, and the old
// private downloads folder so existing files remain playable.
//
// Roots that do not exist are skipped and nested roots are dropped so a scan
// never visits the same file twice.
func localRoots(settings Settings, dataDir string) []string {
	candidates := []string{settings.DownloadDir}
	// User-configured library folders come first in priority: the dedupe
	// below keeps the shortest path, so a custom root wins over the system
	// Music folder when both would cover the same files.
	candidates = append(candidates, settings.MusicDirs...)
	if music := publicMusicDir(); music != "" {
		candidates = append(candidates, music)
	}
	if isDesktopPlatform() && strings.TrimSpace(os.Getenv("SOUNDISLE_MUSIC_DIR")) == "" {
		if home, err := os.UserHomeDir(); err == nil && home != "" {
			// Include both common spellings; dedupe drops the nested one.
			candidates = append(
				candidates,
				filepath.Join(home, "Music"),
				filepath.Join(home, "音乐"),
			)
		}
	}
	if isDesktopPlatform() {
		candidates = append(candidates, legacyDownloadDir(dataDir))
	}

	cleaned := make([]string, 0, len(candidates))
	for _, path := range candidates {
		path = strings.TrimSpace(path)
		if path == "" {
			continue
		}
		if abs, err := filepath.Abs(path); err == nil {
			path = abs
		}
		path = filepath.Clean(path)
		if info, err := os.Stat(path); err != nil || !info.IsDir() {
			continue
		}
		cleaned = append(cleaned, path)
	}
	sort.Slice(cleaned, func(i, j int) bool { return len(cleaned[i]) < len(cleaned[j]) })

	roots := make([]string, 0, len(cleaned))
	for _, path := range cleaned {
		nested := false
		for _, root := range roots {
			if pathWithin(root, path) {
				nested = true
				break
			}
		}
		if !nested {
			roots = append(roots, path)
		}
	}
	return roots
}

// validateMusicRoot rejects choices that would make the library scan the whole
// filesystem. Desktop users pick folders with a native dialog, so guarding the
// drive root and the home directory keeps one accidental click from walking
// every file on the machine.
func validateMusicRoot(path string) error {
	if !isDesktopPlatform() {
		return nil
	}
	clean := filepath.Clean(strings.TrimSpace(path))
	if clean == "." || clean == "" {
		return nil
	}
	if filepath.Dir(clean) == clean {
		return errors.New("不能使用磁盘根目录作为音乐目录")
	}
	if home, err := os.UserHomeDir(); err == nil && home != "" &&
		filepath.Clean(home) == clean {
		return errors.New("请选择用户主目录下的具体音乐文件夹")
	}
	return nil
}

// pathWithin reports whether target is root itself or lives below it.
func pathWithin(root, target string) bool {
	rel, err := filepath.Rel(root, target)
	if err != nil {
		return false
	}
	return rel == "." || (rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)))
}

// withinLocalRoots reports whether path belongs to any local library root.
func withinLocalRoots(path string, roots []string) bool {
	abs, err := filepath.Abs(path)
	if err != nil {
		return false
	}
	abs = filepath.Clean(abs)
	for _, root := range roots {
		if pathWithin(root, abs) {
			return true
		}
	}
	return false
}
