package api

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/dhowden/tag"
	"github.com/guohuiyuan/music-lib/model"
)

var audioExtensions = map[string]bool{
	".mp3": true, ".flac": true, ".m4a": true, ".aac": true,
	".ogg": true, ".opus": true, ".wav": true, ".wma": true,
}

type localEntry struct {
	song      model.Song
	path      string
	modTime   time.Time
	size      int64
	cover     []byte
	coverMime string

	// A downloaded track may not carry an embedded picture. The downloader
	// writes a `<name>.cover.jpg/png/webp` next to it, so remember which file
	// was used to avoid re-reading every cover on each scan.
	coverPath    string
	coverModTime time.Time
	coverSize    int64
}

var sidecarCoverExts = []string{".jpg", ".jpeg", ".png", ".webp", ".gif"}

// sidecarCover describes an external cover image next to an audio file.
type sidecarCover struct {
	path    string
	mime    string
	modTime time.Time
	size    int64
}

func findSidecarCover(audioPath string) sidecarCover {
	base := strings.TrimSuffix(audioPath, filepath.Ext(audioPath))
	candidates := make([]string, 0, len(sidecarCoverExts)*2)
	for _, ext := range sidecarCoverExts {
		candidates = append(candidates, base+".cover"+ext)
	}
	// Covers written by other tools commonly use `<song>.jpg`; accept those
	// too, but only after our own naming pattern so we never override it.
	for _, ext := range []string{".jpg", ".jpeg", ".png", ".webp"} {
		candidates = append(candidates, base+ext)
	}
	for _, path := range candidates {
		info, err := os.Stat(path)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
		return sidecarCover{
			path: path, mime: imageMimeForExt(filepath.Ext(path)),
			modTime: info.ModTime(), size: info.Size(),
		}
	}
	return sidecarCover{}
}

func imageMimeForExt(ext string) string {
	switch strings.ToLower(strings.TrimPrefix(ext, ".")) {
	case "png":
		return "image/png"
	case "webp":
		return "image/webp"
	case "gif":
		return "image/gif"
	default:
		return "image/jpeg"
	}
}

// lyricSidecarPath returns the conventional `.lrc` path next to an audio file.
func lyricSidecarPath(audioPath string) string {
	return strings.TrimSuffix(audioPath, filepath.Ext(audioPath)) + ".lrc"
}

func readTextSidecar(path string) string {
	raw, err := os.ReadFile(path)
	if err != nil || len(raw) == 0 {
		return ""
	}
	// Many Chinese LRC files are UTF-8 with a BOM; strip it so the Flutter
	// parser does not choke on the first timestamp. Old rips may instead be
	// GBK, so decode those to UTF-8 before they reach the lyric parser.
	return decodeTextBytes(raw)
}

type Library struct {
	mu      sync.RWMutex
	store   *Store
	entries map[string]*localEntry
	dataDir string

	// Manual edits live next to the library instead of inside the audio tags:
	// rewriting tags of arbitrary formats is risky and would change the file
	// the user may have exported. The override map is keyed by absolute path.
	meta map[string]localMeta
}

// localMeta is the user-editable part of a local track. Empty fields fall back
// to the value read from the file tags or the file name.
type localMeta struct {
	Name   string `json:"name,omitempty"`
	Artist string `json:"artist,omitempty"`
	Album  string `json:"album,omitempty"`
}

func NewLibrary(dataDir string, store *Store) *Library {
	lib := &Library{
		store: store, entries: map[string]*localEntry{}, dataDir: dataDir,
		meta: map[string]localMeta{},
	}
	lib.loadMeta()
	return lib
}

// assetRoot resolves the lyric/cover cache, tolerating a library built without
// a store (tests) or an older state file that predates AssetCacheDir.
func (l *Library) assetRoot() string {
	if l.store == nil {
		return filepath.Join(l.dataDir, "assets")
	}
	return assetCacheRoot(l.store.Settings(), l.dataDir)
}

func (l *Library) loadMeta() {
	if l.store == nil || l.store.db == nil {
		return
	}
	stored := map[string]localMeta{}
	_ = l.store.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT path, data FROM local_meta`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var path, raw string
			if err := rows.Scan(&path, &raw); err != nil {
				return err
			}
			var meta localMeta
			if json.Unmarshal([]byte(raw), &meta) == nil {
				stored[path] = meta
			}
		}
		return rows.Err()
	})
	l.mu.Lock()
	l.meta = stored
	l.mu.Unlock()
}

// saveMetaEntry writes or deletes the override for one path. A nil meta
// removes the row, which restores the values read from the file itself.
func (l *Library) saveMetaEntry(path string, meta *localMeta) error {
	if l.store == nil || l.store.db == nil {
		return nil
	}
	if meta == nil {
		return l.store.db.with(func(db *sql.DB) error {
			_, err := db.Exec(`DELETE FROM local_meta WHERE path = ?`, path)
			return err
		})
	}
	raw, err := json.Marshal(*meta)
	if err != nil {
		return err
	}
	return l.store.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO local_meta(path, data) VALUES(?, ?)
			 ON CONFLICT(path) DO UPDATE SET data = excluded.data`,
			path, string(raw),
		)
		return err
	})
}

func (l *Library) metaFor(path string) (localMeta, bool) {
	l.mu.RLock()
	defer l.mu.RUnlock()
	m, ok := l.meta[path]
	return m, ok
}

func (l *Library) Scan() ([]model.Song, error) {
	settings := l.store.Settings()
	root := settings.DownloadDir
	if err := os.MkdirAll(root, 0o755); err != nil {
		return nil, err
	}
	next := map[string]*localEntry{}
	for _, root := range localRoots(settings, l.dataDir) {
		err := filepath.WalkDir(root, func(path string, d os.DirEntry, err error) error {
			if err != nil || d == nil || d.IsDir() {
				return nil
			}
			ext := strings.ToLower(filepath.Ext(path))
			if !audioExtensions[ext] {
				return nil
			}
			info, err := d.Info()
			if err != nil {
				return nil
			}
			entry := l.entryFor(path, info)
			next[path] = entry
			return nil
		})
		if err != nil {
			// A permission error in one library root must not hide the others.
			continue
		}
	}
	l.mu.Lock()
	l.entries = next
	l.mu.Unlock()
	return l.Songs("", 0, 0), nil
}

func (l *Library) entryFor(path string, info os.FileInfo) *localEntry {
	l.mu.RLock()
	existing := l.entries[path]
	l.mu.RUnlock()
	side := findCachedCover(l.assetRoot(), path)
	if side.path == "" {
		// Compatibility: covers downloaded before the asset cache existed (or
		// exported for other players) still live next to the audio.
		side = findSidecarCover(path)
	}
	if existing != nil &&
		existing.modTime.Equal(info.ModTime()) &&
		existing.size == info.Size() &&
		existing.coverPath == side.path &&
		existing.coverModTime.Equal(side.modTime) &&
		existing.coverSize == side.size {
		// 老扫描缓存里可能存着误读的时长（假 Xing 帧头导致 200:43 这类值）。
		// 用文件大小反推平均码率，超出 MPEG Layer III 合理范围就重新探测；
		// 扩展名与实际容器不符（如 FLAC 改名 .mp3）的条目同样重探，让修复
		// 过后的解析自动纠正旧缓存。
		kindMatchesExt := audioKind(path) == strings.ToLower(filepath.Ext(path))
		if d := existing.song.Duration; kindMatchesExt && (d <= 0 ||
			plausibleDuration(float64(d), float64(info.Size()))) {
			return existing
		}
	}
	entry := &localEntry{
		path: path, modTime: info.ModTime(), size: info.Size(),
		coverPath: side.path, coverModTime: side.modTime, coverSize: side.size,
	}
	song := model.Song{
		ID:     "local:" + path,
		Source: "local",
		Ext:    strings.TrimPrefix(strings.ToLower(filepath.Ext(path)), "."),
		Size:   info.Size(),
		Link:   path,
		URL:    "/api/v1/library/stream?path=" + url.QueryEscape(path),
		Extra: map[string]string{
			"path": path, "fileName": filepath.Base(path), "hasCover": "0",
		},
	}
	base := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
	if parts := strings.SplitN(base, " - ", 2); len(parts) == 2 {
		song.Artist = fixMojibakeText(parts[0])
		song.Name = fixMojibakeText(parts[1])
	} else {
		song.Name = fixMojibakeText(base)
		song.Artist = "未知歌手"
	}
	if f, err := os.Open(path); err == nil {
		defer f.Close()
		if meta, err := tag.ReadFrom(f); err == nil {
			if v := fixMojibakeText(meta.Title()); v != "" {
				song.Name = v
			}
			if v := fixMojibakeText(meta.Artist()); v != "" {
				song.Artist = v
			}
			if v := fixMojibakeText(meta.Album()); v != "" {
				song.Album = v
			}
			if pic := meta.Picture(); pic != nil {
				entry.cover = pic.Data
				entry.coverMime = pic.MIMEType
			}
		}
	}
	// Manual edits win over tags and the file name. They are stored separately
	// so the audio file itself is never rewritten.
	if override, ok := l.metaFor(path); ok {
		if v := strings.TrimSpace(override.Name); v != "" {
			song.Name = v
		}
		if v := strings.TrimSpace(override.Artist); v != "" {
			song.Artist = v
		}
		if v := strings.TrimSpace(override.Album); v != "" {
			song.Album = v
		}
	}
	// Embedded artwork wins because it travels with the file when exported.
	// Otherwise use the downloaded sidecar image.
	if len(entry.cover) == 0 && side.path != "" {
		if data, err := os.ReadFile(side.path); err == nil && len(data) > 0 {
			entry.cover = data
			entry.coverMime = side.mime
		}
	}
	coverURL := "/api/v1/library/cover?path=" + url.QueryEscape(path)
	if len(entry.cover) > 0 {
		song.Extra["hasCover"] = "1"
		// Bump the URL whenever the artwork changes so the app's image cache
		// does not keep showing the old picture after a repair.
		version := info.ModTime()
		if side.modTime.After(version) {
			version = side.modTime
		}
		coverURL += "&v=" + strconv.FormatInt(version.UnixNano(), 10)
	}
	song.Cover = coverURL
	// Agents and the song list use duration/bitrate to spot wrong versions;
	// both are read from the container header during the scan.
	song.Duration, song.Bitrate = probeAudioInfo(path, info.Size())
	entry.song = song
	return entry
}

func (l *Library) Songs(query string, offset, limit int) []model.Song {
	l.mu.RLock()
	defer l.mu.RUnlock()
	query = strings.ToLower(strings.TrimSpace(query))
	all := make([]model.Song, 0, len(l.entries))
	for _, e := range l.entries {
		if query != "" {
			haystack := strings.ToLower(e.song.Name + " " + e.song.Artist + " " + e.song.Album)
			if !strings.Contains(haystack, query) {
				continue
			}
		}
		all = append(all, e.song)
	}
	sort.SliceStable(all, func(i, j int) bool {
		if all[i].Artist == all[j].Artist {
			return all[i].Name < all[j].Name
		}
		return all[i].Artist < all[j].Artist
	})
	if offset < 0 {
		offset = 0
	}
	if limit > 0 {
		if offset >= len(all) {
			return []model.Song{}
		}
		end := offset + limit
		if end > len(all) {
			end = len(all)
		}
		return all[offset:end]
	}
	if offset > 0 {
		if offset >= len(all) {
			return []model.Song{}
		}
		return all[offset:]
	}
	return all
}

// SongByPath returns the scanned song for an absolute audio file path. Paths
// are compared case-insensitively on Windows, where the same file can be
// spelled two ways and a playlist exported elsewhere may differ in case.
func (l *Library) SongByPath(path string) (model.Song, bool) {
	path = strings.TrimSpace(path)
	if path == "" {
		return model.Song{}, false
	}
	l.mu.RLock()
	defer l.mu.RUnlock()
	if entry, ok := l.entries[path]; ok && entry != nil {
		return entry.song, true
	}
	if runtime.GOOS == "windows" {
		for key, entry := range l.entries {
			if entry != nil && strings.EqualFold(key, path) {
				return entry.song, true
			}
		}
	}
	return model.Song{}, false
}

func (l *Library) Count() int {
	l.mu.RLock()
	defer l.mu.RUnlock()
	return len(l.entries)
}

func (l *Library) ServeFile(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Query().Get("path")
	if path == "" {
		http.Error(w, "path is required", http.StatusBadRequest)
		return
	}
	if !l.within(path) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	f, err := os.Open(path)
	if err != nil {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	defer f.Close()
	stat, err := f.Stat()
	if err != nil || stat.IsDir() {
		http.Error(w, "not found", http.StatusNotFound)
		return
	}
	w.Header().Set("Content-Type", mimeForExt(filepath.Ext(path)))
	w.Header().Set("Accept-Ranges", "bytes")
	http.ServeContent(w, r, filepath.Base(path), stat.ModTime(), f)
}

func (l *Library) ServeCover(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Query().Get("path")
	if path == "" || !l.within(path) {
		http.NotFound(w, r)
		return
	}
	l.mu.RLock()
	entry := l.entries[path]
	l.mu.RUnlock()
	if entry == nil || len(entry.cover) == 0 {
		info, err := os.Stat(path)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		entry = l.entryFor(path, info)
	}
	if len(entry.cover) == 0 {
		http.NotFound(w, r)
		return
	}
	mime := entry.coverMime
	if mime == "" {
		mime = "image/jpeg"
	}
	w.Header().Set("Content-Type", mime)
	w.Header().Set("Cache-Control", "public, max-age=86400")
	_, _ = w.Write(entry.cover)
}

func (l *Library) within(path string) bool {
	return withinLocalRoots(path, localRoots(l.store.Settings(), l.dataDir))
}

// Within reports whether path belongs to the managed local library. Handlers
// use it before writing sidecar assets.
func (l *Library) Within(path string) bool {
	return l.within(path)
}

// Refresh rebuilds one entry after its sidecar files changed and returns the
// updated song. Cached entries are dropped first because entryFor normally
// reuses them while the audio file itself is unchanged.
func (l *Library) Refresh(path string) (model.Song, error) {
	if !l.within(path) {
		return model.Song{}, errors.New("只能读取音乐目录内的文件")
	}
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return model.Song{}, errors.New("本地文件不存在")
	}
	l.mu.Lock()
	delete(l.entries, path)
	l.mu.Unlock()
	entry := l.entryFor(path, info)
	l.mu.Lock()
	l.entries[path] = entry
	l.mu.Unlock()
	if l.store != nil {
		l.store.ReplaceSong(entry.song)
	}
	return entry.song, nil
}

// Inspect reads metadata for one audio file without adding it to the library.
// MPRIS OpenUri uses it so an ad-hoc file shows the same artist, title and
// cover as a scanned track instead of a raw file name.
func (l *Library) Inspect(path string) (model.Song, error) {
	abs, err := filepath.Abs(strings.TrimSpace(path))
	if err != nil {
		return model.Song{}, err
	}
	info, err := os.Stat(abs)
	if err != nil || info.IsDir() {
		return model.Song{}, errors.New("本地文件不存在")
	}
	if !audioExtensions[strings.ToLower(filepath.Ext(abs))] {
		return model.Song{}, errors.New("不是支持的音频文件")
	}
	song := l.entryFor(abs, info).song
	if !l.within(abs) {
		// The cover endpoint only serves files under a library root.
		song.Cover = ""
	}
	return song, nil
}

// UpdateMeta stores user-edited title/artist/album for a local track. Empty
// fields clear the override, falling back to the tags or the file name.
func (l *Library) UpdateMeta(path, name, artist, album string) (model.Song, error) {
	if !l.within(path) {
		return model.Song{}, errors.New("只能编辑音乐目录内的文件")
	}
	if info, err := os.Stat(path); err != nil || info.IsDir() {
		return model.Song{}, errors.New("本地文件不存在")
	}
	override := localMeta{
		Name:   strings.TrimSpace(name),
		Artist: strings.TrimSpace(artist),
		Album:  strings.TrimSpace(album),
	}
	l.mu.Lock()
	previous, hadPrevious := l.meta[path]
	var stored *localMeta
	if override.Name == "" && override.Artist == "" && override.Album == "" {
		delete(l.meta, path)
	} else {
		l.meta[path] = override
		stored = &override
	}
	l.mu.Unlock()
	if err := l.saveMetaEntry(path, stored); err != nil {
		l.mu.Lock()
		if hadPrevious {
			l.meta[path] = previous
		} else {
			delete(l.meta, path)
		}
		l.mu.Unlock()
		return model.Song{}, err
	}
	return l.Refresh(path)
}

func (l *Library) Delete(path string) error {
	if !l.within(path) {
		return errors.New("只能删除音乐目录内的文件")
	}
	if err := os.Remove(path); err != nil {
		return err
	}
	removeSidecars(path)
	removeCachedAssets(l.assetRoot(), path)
	l.mu.Lock()
	delete(l.entries, path)
	_, hadMeta := l.meta[path]
	delete(l.meta, path)
	l.mu.Unlock()
	if hadMeta {
		_ = l.saveMetaEntry(path, nil)
	}
	return nil
}

// Lyrics returns lyrics for a local track. Embedded tags win (they travel with
// the file), then the app-private asset cache, then a legacy sidecar `.lrc`.
func (l *Library) Lyrics(path string) (string, error) {
	if strings.TrimSpace(path) == "" || !l.within(path) {
		return "", errors.New("本地歌词路径无效")
	}
	if f, err := os.Open(path); err == nil {
		defer f.Close()
		if meta, err := tag.ReadFrom(f); err == nil {
			if lrc := fixMojibakeText(meta.Lyrics()); lrc != "" {
				return lrc, nil
			}
		}
	}
	root := l.assetRoot()
	if lrc := readTextSidecar(cachedLyricPath(root, path)); strings.TrimSpace(lrc) != "" {
		return lrc, nil
	}
	if lrc := readTextSidecar(lyricSidecarPath(path)); strings.TrimSpace(lrc) != "" {
		return lrc, nil
	}
	return "", errors.New("本地歌曲暂无歌词")
}

func removeSidecars(audioPath string) {
	base := strings.TrimSuffix(audioPath, filepath.Ext(audioPath))
	_ = os.Remove(base + ".lrc")
	for _, ext := range sidecarCoverExts {
		_ = os.Remove(base + ".cover" + ext)
	}
}

// DeleteMany removes several files from the local library. Paths outside the
// library roots are rejected individually so one bad entry cannot block the
// rest of the batch.
func (l *Library) DeleteMany(paths []string) (int, []string) {
	deleted := 0
	failed := make([]string, 0)
	for _, path := range paths {
		if err := l.Delete(path); err != nil {
			failed = append(failed, filepath.Base(path))
			continue
		}
		deleted++
	}
	return deleted, failed
}

func (l *Library) Export(path string) (*os.File, os.FileInfo, error) {
	if !l.within(path) {
		return nil, nil, errors.New("forbidden")
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, nil, err
	}
	info, err := f.Stat()
	if err != nil {
		f.Close()
		return nil, nil, err
	}
	return f, info, nil
}

func (l *Library) Debug() string {
	return fmt.Sprintf("library: %d files", l.Count())
}

var _ = io.EOF
