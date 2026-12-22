package api

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// PlaybackFile resolves a song to a local file that the headless player can
// decode. Provider songs are copied into a cache directory first because the
// decoders need random access for seeking. temp=true means the caller owns the
// file and must remove it once playback moves on.
func (s *Service) PlaybackFile(ctx context.Context, song model.Song) (path string, temp bool, err error) {
	entry, _, err := s.Streams.ResolveWithOptions(ctx, song, s.effectivePlaybackQuality())
	if err != nil {
		return "", false, err
	}
	if entry.FilePath != "" {
		return entry.FilePath, entry.Temp, nil
	}
	if strings.TrimSpace(entry.URL) == "" {
		return "", false, errors.New("平台没有返回播放地址")
	}
	path, err = s.Streams.cacheRemote(ctx, entry)
	if err != nil {
		return "", false, err
	}
	return path, true, nil
}

// cacheRemote downloads a resolved stream URL so decoders can seek in it.
func (m *StreamManager) cacheRemote(ctx context.Context, entry *streamEntry) (string, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, entry.URL, nil)
	if err != nil {
		return "", err
	}
	for key, values := range entry.Headers {
		for _, v := range values {
			req.Header.Add(key, v)
		}
	}
	client := &http.Client{Timeout: 5 * time.Minute}
	resp, err := client.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("audio server returned HTTP %d", resp.StatusCode)
	}
	dir := filepath.Join(m.dataDir, "playback_cache")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	ext := firstNonEmpty(entry.Ext, extForContentType(resp.Header.Get("Content-Type")), "mp3")
	path := filepath.Join(dir, token()+"."+strings.TrimPrefix(strings.ToLower(ext), "."))
	file, err := os.Create(path)
	if err != nil {
		return "", err
	}
	if _, err := io.Copy(file, io.LimitReader(resp.Body, 512<<20)); err != nil {
		file.Close()
		_ = os.Remove(path)
		return "", err
	}
	if err := file.Close(); err != nil {
		_ = os.Remove(path)
		return "", err
	}
	return path, nil
}

func extForContentType(value string) string {
	switch strings.ToLower(strings.TrimSpace(strings.Split(value, ";")[0])) {
	case "audio/mp4", "audio/aac", "audio/x-m4a":
		return "m4a"
	case "audio/flac", "audio/x-flac":
		return "flac"
	case "audio/ogg", "application/ogg":
		return "ogg"
	case "audio/wav", "audio/x-wav":
		return "wav"
	case "audio/mpeg":
		return "mp3"
	default:
		return ""
	}
}

// CleanupPlaybackCache drops cached playback files that outlived their track,
// for example after the core was killed while a song was playing.
func (s *Service) CleanupPlaybackCache(maxAge time.Duration) {
	dir := filepath.Join(s.DataDir, "playback_cache")
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-maxAge)
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		info, err := entry.Info()
		if err != nil || info.ModTime().After(cutoff) {
			continue
		}
		_ = os.Remove(filepath.Join(dir, entry.Name()))
	}
}
