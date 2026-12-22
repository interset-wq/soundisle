package api

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// FetchAssets writes a `.lrc` and a cover sidecar next to an existing local
// file, using an online song as the metadata source. It is used when a local
// track has no artwork or lyrics and the user picks a matching online result.
func (m *DownloadManager) FetchAssets(target string, song model.Song) (string, string) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	var lyricPath, coverPath string
	var jobs sync.WaitGroup
	jobs.Add(2)
	go func() {
		defer jobs.Done()
		lyricPath = m.saveLyric(target, song)
	}()
	go func() {
		defer jobs.Done()
		coverPath = m.saveCover(ctx, target, song)
	}()
	jobs.Wait()
	return lyricPath, coverPath
}

// saveLyric writes the lyrics into the app-private asset cache. The music
// folder stays audio-only unless the user explicitly enabled sidecar export.
func (m *DownloadManager) saveLyric(target string, song model.Song) string {
	settings := m.store.Settings()
	if !settings.EmbedLyrics {
		return ""
	}
	lrc := m.findLyric(song)
	if strings.TrimSpace(lrc) == "" {
		return ""
	}
	root := assetCacheRoot(settings, m.store.DataDir())
	cachePath := cachedLyricPath(root, target)
	if err := os.MkdirAll(filepath.Dir(cachePath), 0o755); err != nil {
		return ""
	}
	if err := writeFileAtomic(cachePath, []byte(lrc)); err != nil {
		return ""
	}
	if settings.ExportAssetsToSongFolder {
		_ = writeFileAtomic(lyricSidecarPath(target), []byte(lrc))
	}
	return cachePath
}

func (m *DownloadManager) findLyric(song model.Song) string {
	if p, err := m.streams.provider(song.Source); err == nil && p.lyric != nil {
		if lrc, err := p.lyric(&song); err == nil && strings.TrimSpace(lrc) != "" {
			return lrc
		}
	}
	// Cross-source fallback: reuse the search used for playback, but only read
	// lyrics and never resolve/download the other platform's audio.
	candidates := m.streams.searchSimilar(song)
	for i, candidate := range candidates {
		if i >= 6 {
			break
		}
		if candidate.Source == song.Source && candidate.ID == song.ID {
			continue
		}
		p, err := m.streams.provider(candidate.Source)
		if err != nil || p.lyric == nil {
			continue
		}
		if lrc, err := p.lyric(&candidate); err == nil && strings.TrimSpace(lrc) != "" {
			return lrc
		}
	}
	return ""
}

const maxCoverBytes = 12 << 20

// saveCover downloads the platform's cover art and stores it next to the audio
// file. Without this, local playback only had artwork when the audio file
// happened to carry an embedded picture.
func (m *DownloadManager) saveCover(ctx context.Context, target string, song model.Song) string {
	raw := strings.TrimSpace(song.Cover)
	if raw == "" {
		return ""
	}
	if strings.HasPrefix(raw, "//") {
		raw = "https:" + raw
	}
	parsed, err := url.Parse(raw)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") {
		return ""
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, raw, nil)
	if err != nil {
		return ""
	}
	for key, values := range sourceHeaders(song.Source) {
		for _, value := range values {
			req.Header.Add(key, value)
		}
	}
	if cookie := m.store.Cookie(song.Source); cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	client := &http.Client{Timeout: 30 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return ""
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return ""
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxCoverBytes+1))
	if err != nil || len(data) == 0 || len(data) > maxCoverBytes {
		return ""
	}
	mime := strings.TrimSpace(strings.Split(resp.Header.Get("Content-Type"), ";")[0])
	if mime == "" || mime == "application/octet-stream" {
		mime = http.DetectContentType(data)
	}
	if !strings.HasPrefix(mime, "image/") {
		return ""
	}
	ext := ".jpg"
	switch mime {
	case "image/png":
		ext = ".png"
	case "image/webp":
		ext = ".webp"
	case "image/gif":
		ext = ".gif"
	case "image/jpeg", "image/jpg":
		ext = ".jpg"
	}
	settings := m.store.Settings()
	root := assetCacheRoot(settings, m.store.DataDir())
	cachePath := cachedCoverPath(root, target, ext)
	if err := os.MkdirAll(filepath.Dir(cachePath), 0o755); err != nil {
		return ""
	}
	for _, old := range sidecarCoverExts {
		_ = os.Remove(cachedCoverPath(root, target, old))
	}
	if err := writeFileAtomic(cachePath, data); err != nil {
		return ""
	}
	if settings.ExportAssetsToSongFolder {
		base := strings.TrimSuffix(target, filepath.Ext(target))
		for _, old := range sidecarCoverExts {
			_ = os.Remove(base + ".cover" + old)
		}
		_ = writeFileAtomic(base+".cover"+ext, data)
	}
	return cachePath
}

func writeFileAtomic(path string, data []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.Mode().IsRegular()
}

func (m *DownloadManager) fail(id string, err error) {
	now := time.Now()
	m.Update(id, func(t *DownloadTask) {
		t.Status = "failed"
		t.Error = err.Error()
		t.Finished = &now
	})
}

// errDownloadCanceled signals that the user removed the task while bytes were
// still arriving; the caller deletes the part file.
var errDownloadCanceled = errors.New("下载已取消")

// httpStatusError marks a definitive server-side rejection, which is not worth
// resuming.
type httpStatusError struct{ code int }

func (e httpStatusError) Error() string { return fmt.Sprintf("音频服务器返回 HTTP %d", e.code) }

// fetchToFile streams rawURL into path and resumes from the current file size
// when the server answers a Range request with 206. Servers that ignore Range
// simply restart the file from zero.
func fetchToFile(ctx context.Context, rawURL string, headers http.Header, path string,
	onProgress func(received, total int64), canceled func() bool) (int64, error) {
	var offset int64
	if stat, err := os.Stat(path); err == nil && stat.Mode().IsRegular() {
		offset = stat.Size()
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return offset, err
	}
	for key, values := range headers {
		for _, value := range values {
			req.Header.Add(key, value)
		}
	}
	if offset > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
	}

	resp, err := (&http.Client{}).Do(req)
	if err != nil {
		return offset, err
	}
	defer resp.Body.Close()

	total := resp.ContentLength
	switch resp.StatusCode {
	case http.StatusPartialContent:
		if resp.ContentLength >= 0 {
			total = offset + resp.ContentLength
		}
	case http.StatusOK:
		// Range ignored: rewrite from the beginning.
		offset = 0
	default:
		return offset, httpStatusError{code: resp.StatusCode}
	}

	flags := os.O_CREATE | os.O_WRONLY | os.O_TRUNC
	if offset > 0 {
		flags = os.O_CREATE | os.O_WRONLY | os.O_APPEND
	}
	file, err := os.OpenFile(path, flags, 0o644)
	if err != nil {
		return offset, err
	}

	written := offset
	if onProgress != nil {
		onProgress(written, total)
	}
	buf := make([]byte, 64<<10)
	for {
		if canceled != nil && canceled() {
			file.Close()
			return written, errDownloadCanceled
		}
		n, readErr := resp.Body.Read(buf)
		if n > 0 {
			if _, writeErr := file.Write(buf[:n]); writeErr != nil {
				file.Close()
				return written, writeErr
			}
			written += int64(n)
			if onProgress != nil {
				onProgress(written, total)
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			file.Close()
			return written, readErr
		}
	}
	if err := file.Close(); err != nil {
		return written, err
	}
	if total > 0 && written < total {
		return written, fmt.Errorf("下载不完整：%d/%d 字节", written, total)
	}
	return written, nil
}

// sniffAudioExt identifies common audio containers from their magic bytes.
// Providers frequently declare mp3 for Ogg or MP4 streams, so trusting the
// declared extension produced files that no other player could open. The bool
// reports lossless audio in a non-lossless container (FLAC inside MP4).
func sniffAudioExt(path string) (string, bool) {
	f, err := os.Open(path)
	if err != nil {
		return "", false
	}
	defer f.Close()
	head := make([]byte, 16)
	n, err := io.ReadFull(f, head)
	if err != nil && n < 8 {
		return "", false
	}
	head = head[:n]
	switch {
	case len(head) >= 4 && string(head[:4]) == "OggS":
		return "ogg", false
	case len(head) >= 4 && string(head[:4]) == "fLaC":
		return "flac", false
	case len(head) >= 12 && string(head[:4]) == "RIFF" && string(head[8:12]) == "WAVE":
		return "wav", false
	case len(head) >= 4 && string(head[:4]) == "MAC ":
		return "ape", false
	case len(head) >= 4 && string(head[:4]) == "wvpk":
		return "wv", false
	case len(head) >= 12 && string(head[4:8]) == "ftyp":
		brand := string(head[8:12])
		if brand == "fLaC" || brand == "FLAC" {
			return "m4a", true
		}
		if _, err := f.Seek(0, io.SeekStart); err == nil {
			buf := make([]byte, 2<<20)
			read, _ := io.ReadFull(f, buf)
			if strings.Contains(string(buf[:read]), "fLaC") {
				return "m4a", true
			}
		}
		return "m4a", false
	}
	return "", false
}

func buildFilename(template string, song model.Song, ext string) string {
	if strings.TrimSpace(template) == "" {
		template = "{artist} - {name}"
	}
	name := strings.TrimSpace(song.Name)
	if name == "" {
		name = "Unknown"
	}
	artist := strings.TrimSpace(song.Artist)
	if artist == "" {
		artist = "Unknown"
	}
	replacer := strings.NewReplacer(
		"{name}", sanitizeFilename(name),
		"{artist}", sanitizeFilename(artist),
		"{album}", sanitizeFilename(song.Album),
		"{source}", sanitizeFilename(song.Source),
		"{id}", sanitizeFilename(song.ID),
		"{ext}", ext,
	)
	base := strings.TrimSpace(replacer.Replace(template))
	base = strings.Trim(base, " .-_")
	if base == "" {
		base = sanitizeFilename(artist + " - " + name)
	}
	if !strings.HasSuffix(strings.ToLower(base), "."+strings.ToLower(ext)) {
		base += "." + ext
	}
	if len(base) > 180 {
		base = base[len(base)-180:]
	}
	return base
}

func sanitizeFilename(value string) string {
	value = strings.TrimSpace(value)
	replacer := strings.NewReplacer(
		"/", "／", "\\", "＼", ":", "：", "*", "＊", "?", "？",
		`"`, "＂", "<", "＜", ">", "＞", "|", "｜", "\x00", "",
	)
	value = replacer.Replace(value)
	value = strings.Trim(value, " .")
	if value == "" {
		return "Unknown"
	}
	return value
}

func uniquePath(path string) string {
	if _, err := os.Stat(path); errors.Is(err, os.ErrNotExist) {
		return path
	}
	ext := filepath.Ext(path)
	base := strings.TrimSuffix(path, ext)
	for i := 1; i < 1000; i++ {
		candidate := fmt.Sprintf("%s (%d)%s", base, i, ext)
		if _, err := os.Stat(candidate); errors.Is(err, os.ErrNotExist) {
			return candidate
		}
	}
	return path
}

func copyFile(src, dst string, progress func(int64), canceled func() bool) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(dst)
	if err != nil {
		return err
	}
	buf := make([]byte, 128<<10)
	var total int64
	for {
		if canceled != nil && canceled() {
			out.Close()
			os.Remove(dst)
			return errors.New("已取消")
		}
		n, readErr := in.Read(buf)
		if n > 0 {
			if _, err := out.Write(buf[:n]); err != nil {
				out.Close()
				return err
			}
			total += int64(n)
			if progress != nil {
				progress(total)
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			out.Close()
			os.Remove(dst)
			return readErr
		}
	}
	return out.Close()
}
