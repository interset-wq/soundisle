package api

import (
	"crypto/sha1"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"
)

// localAssetKey derives a stable cache key from an audio file path. The
// downloader and the library scanner compute the same value, so cached lyrics
// and covers follow the track without putting sidecar files into the user's
// music folder.
func localAssetKey(audioPath string) string {
	cleaned := filepath.Clean(strings.TrimSpace(audioPath))
	sum := sha1.Sum([]byte(cleaned))
	return hex.EncodeToString(sum[:])
}

// assetCacheRoot resolves the configured asset cache, falling back to
// <dataDir>/assets for older state files.
func assetCacheRoot(settings Settings, dataDir string) string {
	if dir := strings.TrimSpace(settings.AssetCacheDir); dir != "" {
		return dir
	}
	return filepath.Join(dataDir, "assets")
}

func cachedLyricPath(root, audioPath string) string {
	return filepath.Join(root, "lyrics", localAssetKey(audioPath)+".lrc")
}

func cachedCoverPath(root, audioPath, ext string) string {
	return filepath.Join(root, "covers", localAssetKey(audioPath)+ext)
}

// findCachedCover returns the first cached cover written for audioPath, or a
// zero value when none exists.
func findCachedCover(root, audioPath string) sidecarCover {
	for _, ext := range sidecarCoverExts {
		path := cachedCoverPath(root, audioPath, ext)
		info, err := os.Stat(path)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		return sidecarCover{
			path: path, mime: imageMimeForExt(ext),
			modTime: info.ModTime(), size: info.Size(),
		}
	}
	return sidecarCover{}
}

// removeCachedAssets drops the cached lyrics/cover for a deleted track.
func removeCachedAssets(root, audioPath string) {
	if root == "" {
		return
	}
	_ = os.Remove(cachedLyricPath(root, audioPath))
	for _, ext := range sidecarCoverExts {
		_ = os.Remove(cachedCoverPath(root, audioPath, ext))
	}
}
