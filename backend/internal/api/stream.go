package api

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/guohuiyuan/music-lib/migu"
	"github.com/guohuiyuan/music-lib/model"
	"github.com/guohuiyuan/music-lib/soda"
)

const (
	commonUA    = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
	mobileUA    = "Mozilla/5.0 (iPhone; CPU iPhone OS 9_1 like Mac OS X) AppleWebKit/601.1.46 (KHTML, like Gecko) Version/9.0 Mobile/13B143 Safari/601.1"
	streamTTL   = 6 * time.Hour
	streamLimit = 512
)

type streamEntry struct {
	Song        model.Song
	URL         string
	Headers     http.Header
	FilePath    string
	Ext         string
	ContentType string
	Preview     bool
	ExpiresAt   time.Time
	// Temp marks FilePath as a stream-owned scratch file. Only temp files may
	// be removed when an entry expires; local library files must never be
	// deleted by stream cleanup.
	Temp bool

	// FallbackSource is set when the requested platform could not provide audio
	// and a matching song from another platform was used instead.
	FallbackSource string
	FallbackName   string
	FallbackArtist string
	FallbackCover  string

	// Quality report fields describe the selected tier/format and any
	// downgrade/transcode/fallback step taken by quality-aware resolution.
	SelectedTier      string
	SelectedTierLabel string
	PlannedExt        string
	Bitrate           int
	SizeBytes         int64
	Downgraded        bool
	Upgraded          bool
	TranscodeNeeded   bool
	FallbackSteps     []string
	QualityReason     string
}

var losslessExtensions = map[string]bool{
	"flac": true, "wav": true, "ape": true, "alac": true,
	"dsf": true, "dff": true, "aiff": true, "aif": true,
}

func isLosslessExt(ext string) bool {
	return losslessExtensions[strings.ToLower(strings.TrimPrefix(strings.TrimSpace(ext), "."))]
}

type StreamManager struct {
	mu           sync.Mutex
	entries      map[string]*streamEntry
	dataDir      string
	store        *Store
	qualities    *QualityCatalog
	providerHook func(source string) (*provider, error)
}

func NewStreamManager(dataDir string, store *Store) *StreamManager {
	return &StreamManager{entries: map[string]*streamEntry{}, dataDir: dataDir, store: store}
}

func (m *StreamManager) SetQualityCatalog(catalog *QualityCatalog) {
	m.qualities = catalog
}

func (m *StreamManager) qualityCatalog() *QualityCatalog {
	if m.qualities == nil {
		m.qualities = NewQualityCatalog(m.provider)
	}
	return m.qualities
}

func token() string {
	buf := make([]byte, 24)
	_, _ = rand.Read(buf)
	return hex.EncodeToString(buf)
}

func sourceHeaders(source string) http.Header {
	h := make(http.Header)
	h.Set("User-Agent", commonUA)
	switch source {
	case "bilibili":
		h.Set("Referer", "https://www.bilibili.com/")
	case "netease":
		h.Set("Referer", "http://music.163.com/")
	case "migu":
		h.Set("User-Agent", mobileUA)
		h.Set("Referer", "http://music.migu.cn/")
	case "qq":
		h.Set("Referer", "http://y.qq.com")
	case "kugou":
		h.Set("Referer", "https://www.kugou.com/")
	case "kuwo":
		h.Set("Referer", "https://www.kuwo.cn/")
	case "soda":
		h.Set("Referer", "https://music.douyin.com/")
	}
	return h
}

func (m *StreamManager) add(entry *streamEntry) string {
	t := token()
	entry.ExpiresAt = time.Now().Add(streamTTL)
	m.mu.Lock()
	defer m.mu.Unlock()
	if len(m.entries) >= streamLimit {
		now := time.Now()
		for key, e := range m.entries {
			if now.After(e.ExpiresAt) {
				removeEntryFile(e)
				delete(m.entries, key)
			}
		}
		if len(m.entries) >= streamLimit {
			for key, e := range m.entries {
				removeEntryFile(e)
				delete(m.entries, key)
				if len(m.entries) < streamLimit-16 {
					break
				}
			}
		}
	}
	m.entries[t] = entry
	return t
}

func removeEntryFile(e *streamEntry) {
	if e != nil && e.Temp && e.FilePath != "" {
		_ = os.Remove(e.FilePath)
	}
}

func (m *StreamManager) get(t string) (*streamEntry, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	e, ok := m.entries[t]
	if !ok {
		return nil, false
	}
	if time.Now().After(e.ExpiresAt) {
		removeEntryFile(e)
		delete(m.entries, t)
		return nil, false
	}
	return e, true
}

// Resolve turns song metadata into a local stream token for playback. When the
// requested platform cannot provide audio (VIP-only, removed, geo-blocked...)
// it may use a matching track from another platform so playback keeps working.
// Downloads must use ResolveForDownload, which rejects loose matches.
func (m *StreamManager) Resolve(ctx context.Context, song model.Song) (*streamEntry, string, error) {
	return m.resolve(ctx, song, false, QualityOptions{})
}

// ResolveWithOptions resolves a playable stream under a quality profile or
// explicit format/tier policy. Preview fragments are never treated as full.
func (m *StreamManager) ResolveWithOptions(ctx context.Context, song model.Song, opts QualityOptions) (*streamEntry, string, error) {
	return m.resolve(ctx, song, false, opts)
}

// ResolveForDownload is the strict variant used when audio is written to the
// user's library. A wrong version used to be silently persisted, so a loose
// title match or a missing artist is not acceptable here: fail instead.
func (m *StreamManager) ResolveForDownload(ctx context.Context, song model.Song) (*streamEntry, string, error) {
	return m.resolve(ctx, song, true, QualityOptions{})
}

// ResolveForDownloadWithOptions also applies a quality floor/preference. The
// strict matching rules stay the same; quality only changes which trusted
// version is chosen.
func (m *StreamManager) ResolveForDownloadWithOptions(ctx context.Context, song model.Song, opts QualityOptions) (*streamEntry, string, error) {
	return m.resolve(ctx, song, true, opts)
}

func (m *StreamManager) resolve(ctx context.Context, song model.Song, strict bool, opts QualityOptions) (*streamEntry, string, error) {
	entry, token, err := m.resolveDirectWithQuality(ctx, song, opts)
	primaryErr := err
	previewOnly := err == nil && entry.Preview
	local := strings.EqualFold(strings.TrimSpace(song.Source), "local") ||
		strings.EqualFold(strings.TrimSpace(song.Source), "file")
	qualityActive := needsQualityTierSelection(opts)

	// A usable, non-preview direct match is the default result. Quality
	// options only look elsewhere when another platform might offer a better
	// version, and a local file can never be improved by cross-source search.
	if err == nil && !previewOnly {
		if !qualityActive || local || entrySatisfiesQuality(entry, opts) {
			if opts.MinBitrate > 0 && song.Bitrate > 0 && song.Bitrate < opts.MinBitrate {
				return nil, "", fmt.Errorf("没有找到满足至少 %d kbps 的版本（当前 %d kbps）", opts.MinBitrate, song.Bitrate)
			}
			return entry, token, nil
		}
	}

	if local || strings.TrimSpace(song.Name) == "" {
		if previewOnly {
			if strict {
				return nil, "", errors.New("目标音源仅提供试听片段，已停止下载（避免写入不完整文件）")
			}
			return entry, token, nil
		}
		if err != nil {
			return nil, "", err
		}
		return entry, token, nil
	}

	altEntry, altToken, _, altErr := m.resolveFromOtherSources(ctx, song, strict, opts)
	if altErr == nil && altEntry != nil {
		// Prefer the better of the direct and fallback versions. Quality rules
		// compare format matching, profile band and lossless/bitrate signals.
		preferDirect := false
		if err == nil && !previewOnly {
			if qualityActive {
				preferDirect = entryQualityScore(entry, opts) >= entryQualityScore(altEntry, opts)
			} else {
				preferDirect = opts.scoreSong(entry.Song) >= opts.scoreSong(altEntry.Song)
			}
		}
		if preferDirect {
			return entry, token, nil
		}
		altEntry.FallbackSteps = append([]string{"source-fallback:" + altEntry.FallbackSource}, altEntry.FallbackSteps...)
		return altEntry, altToken, nil
	}
	if err == nil && !previewOnly {
		if opts.MinBitrate > 0 && song.Bitrate > 0 && song.Bitrate < opts.MinBitrate {
			return nil, "", fmt.Errorf("没有找到满足至少 %d kbps 的版本（当前 %d kbps）", opts.MinBitrate, song.Bitrate)
		}
		return entry, token, nil
	}
	if previewOnly {
		if strict {
			return nil, "", errors.New("仅找到试听片段，已停止下载（避免写入不完整文件）")
		}
		return entry, token, nil
	}
	if strict {
		return nil, "", fmt.Errorf("%s；未找到可信的其他音源版本，已停止下载（避免写入错误版本）", primaryErr.Error())
	}
	return nil, "", fmt.Errorf("%s；已尝试其他音源，仍未找到可播放版本", primaryErr.Error())
}

// localPathFromFileURL converts a file:// URL into a native path. Windows
// agents and MPRIS clients may send file:///C:/... or file:C:%5C...; both must
// resolve to the same file the library scanner indexed.
func localPathFromFileURL(raw string) string {
	raw = strings.TrimSpace(raw)
	parsed, err := url.Parse(raw)
	var path string
	if err == nil && strings.EqualFold(parsed.Scheme, "file") {
		path = parsed.Path
		if path == "" {
			path = parsed.Opaque
		}
	} else {
		// Some clients hand over `file:E:\Music\a.mp3`, which is not a valid
		// URL but still clearly names a local file.
		lower := strings.ToLower(raw)
		if !strings.HasPrefix(lower, "file:") {
			return ""
		}
		path = raw[len("file:"):]
	}
	if path == "" {
		return ""
	}
	if unescaped, err := url.PathUnescape(path); err == nil {
		path = unescaped
	}
	if runtime.GOOS == "windows" {
		// file:///C:/Music/a.mp3 leaves a leading slash before the drive.
		if len(path) >= 3 && path[0] == '/' && path[2] == ':' {
			path = path[1:]
		}
		path = filepath.FromSlash(path)
	}
	return path
}

// resolveDirect resolves audio on the song's own platform.
func (m *StreamManager) resolveDirect(ctx context.Context, song model.Song) (*streamEntry, string, error) {
	if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
		return nil, "", errors.New("missing song id or source")
	}
	source := song.Source
	cookie := m.store.Cookie(source)
	entry := &streamEntry{
		Song:    song,
		Headers: sourceHeaders(source),
		Ext:     strings.TrimSpace(song.Ext),
	}
	if cookie != "" {
		entry.Headers.Set("Cookie", cookie)
	}
	if song.Extra != nil {
		if song.Extra["preview_only"] == "true" || song.Extra["preview"] == "true" {
			entry.Preview = true
		}
	}
	if entry.Ext == "" {
		entry.Ext = "mp3"
	}

	switch source {
	case "local", "file":
		// Local library entries carry their absolute path in Link/Extra and are
		// served straight from disk. Direct file URLs from MPRIS/agents use the
		// same path but arrive as file:// URLs. Neither is ever fetched from an
		// upstream platform or allowed to trigger cross-source fallback.
		path := strings.TrimSpace(song.Link)
		if path == "" && song.Extra != nil {
			path = strings.TrimSpace(song.Extra["path"])
		}
		if path == "" && strings.EqualFold(source, "file") {
			path = localPathFromFileURL(song.URL)
		}
		if path == "" {
			return nil, "", errors.New("本地文件路径缺失，请重新扫描音乐库")
		}
		abs, err := filepath.Abs(path)
		if err != nil {
			return nil, "", err
		}
		if !withinLocalRoots(abs, localRoots(m.store.Settings(), m.dataDir)) {
			return nil, "", errors.New("本地文件不在音乐目录中")
		}
		info, err := os.Stat(abs)
		if err != nil || info.IsDir() {
			return nil, "", errors.New("本地文件不存在，请重新扫描音乐库")
		}
		entry.FilePath = abs
		entry.Ext = firstNonEmpty(strings.TrimPrefix(strings.ToLower(filepath.Ext(abs)), "."), entry.Ext)
	case "soda":
		info, err := soda.New(cookie).GetDownloadInfo(&song)
		if err != nil {
			return nil, "", err
		}
		if strings.TrimSpace(info.PlayAuth) != "" {
			data, err := m.fetchBytes(ctx, info.URL, entry.Headers)
			if err != nil {
				return nil, "", err
			}
			data, err = soda.DecryptAudio(data, info.PlayAuth)
			if err != nil {
				return nil, "", err
			}
			ext := detectAudioExt(data)
			if ext == "" {
				ext = firstNonEmpty(info.Format, entry.Ext, "m4a")
			}
			path, err := m.writeTemp(data, ext)
			if err != nil {
				return nil, "", err
			}
			entry.FilePath, entry.Ext, entry.Preview = path, ext, info.Preview
			entry.Temp = true
		} else {
			entry.URL = info.URL
			entry.Ext = firstNonEmpty(info.Format, entry.Ext)
			entry.Preview = info.Preview
		}
	case "migu":
		info, err := migu.New(cookie).GetDownloadInfo(&song)
		if err != nil {
			return nil, "", err
		}
		if info.Encrypted {
			data, err := m.fetchBytes(ctx, info.URL, entry.Headers)
			if err != nil {
				return nil, "", err
			}
			data, err = migu.DecryptAudio(data, info.FileKey)
			if err != nil {
				return nil, "", err
			}
			ext := detectAudioExt(data)
			if ext == "" {
				ext = firstNonEmpty(info.Ext, info.Format, entry.Ext)
			}
			path, err := m.writeTemp(data, ext)
			if err != nil {
				return nil, "", err
			}
			entry.FilePath, entry.Ext = path, ext
			entry.Temp = true
		} else {
			entry.URL = info.URL
			entry.Ext = firstNonEmpty(info.Ext, info.Format, entry.Ext)
		}
	default:
		p, err := m.provider(source)
		if err != nil {
			return nil, "", err
		}
		if p.downloadURL == nil {
			return nil, "", errors.New("该平台不支持在线播放")
		}
		url, err := p.downloadURL(&song)
		if err != nil {
			return nil, "", err
		}
		if strings.TrimSpace(url) == "" {
			return nil, "", errors.New("平台没有返回播放地址")
		}
		entry.URL = url
	}
	if entry.ContentType == "" {
		entry.ContentType = mimeForExt(entry.Ext)
	}
	t := m.add(entry)
	return entry, t, nil
}

// resolveFromOtherSources searches the mainstream platforms for the same track
// and returns the first candidate that can actually resolve to audio.
func (m *StreamManager) resolveFromOtherSources(ctx context.Context, song model.Song, strict bool, opts QualityOptions) (*streamEntry, string, *model.Song, error) {
	fctx, cancel := context.WithTimeout(ctx, 45*time.Second)
	defer cancel()

	query := strings.TrimSpace(song.Name + " " + song.Artist)
	sourceIDs := make([]string, 0, len(defaultSearchSources)+1)
	seen := map[string]bool{}
	for _, id := range append(append([]string{}, defaultSearchSources...), "soda") {
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		sourceIDs = append(sourceIDs, id)
	}

	type searchResult struct {
		source string
		songs  []model.Song
	}
	results := make(chan searchResult, len(sourceIDs))
	var wg sync.WaitGroup
	for _, id := range sourceIDs {
		wg.Add(1)
		go func(id string) {
			defer wg.Done()
			p, err := m.provider(id)
			if err != nil || p.search == nil {
				results <- searchResult{source: id}
				return
			}
			done := make(chan struct{})
			var songs []model.Song
			go func() {
				defer close(done)
				songs, _ = p.search(query)
			}()
			select {
			case <-done:
			case <-fctx.Done():
			case <-time.After(12 * time.Second):
			}
			results <- searchResult{source: id, songs: songs}
		}(id)
	}
	go func() {
		wg.Wait()
		close(results)
	}()

	type candidate struct {
		song        model.Song
		score       int
		qualityRank int
	}
	candidates := make([]candidate, 0, 32)
	for result := range results {
		for _, found := range result.songs {
			if strings.TrimSpace(found.ID) == "" {
				continue
			}
			if found.Source == "" {
				found.Source = result.source
			}
			if found.Source == song.Source && found.ID == song.ID {
				continue
			}
			score, ok := scoreCandidate(song, found, strict)
			if !ok {
				continue
			}
			if !opts.allows(found) {
				continue
			}
			candidates = append(candidates, candidate{
				song: found, score: score,
				qualityRank: m.candidateQualityRank(found, opts),
			})
		}
	}
	if len(candidates) == 0 {
		if needsQualityTierSelection(opts) {
			return nil, "", nil, errors.New("其他音源没有找到满足音质要求的同名歌曲")
		}
		if strict {
			return nil, "", nil, errors.New("其他音源没有找到可信的同名歌曲")
		}
		return nil, "", nil, errors.New("其他音源没有找到同名歌曲")
	}
	sort.SliceStable(candidates, func(i, j int) bool {
		if candidates[i].score != candidates[j].score {
			return candidates[i].score > candidates[j].score
		}
		if candidates[i].qualityRank != candidates[j].qualityRank {
			return candidates[i].qualityRank < candidates[j].qualityRank
		}
		if qi, qj := opts.scoreSong(candidates[i].song), opts.scoreSong(candidates[j].song); qi != qj {
			return qi > qj
		}
		if candidates[i].song.Source != candidates[j].song.Source {
			return candidates[i].song.Source < candidates[j].song.Source
		}
		return candidates[i].song.ID < candidates[j].song.ID
	})

	var lastErr error
	for i, item := range candidates {
		if i >= 6 || fctx.Err() != nil {
			break
		}
		entry, t, err := m.resolveDirectWithQuality(fctx, item.song, opts)
		if err != nil {
			lastErr = err
			continue
		}
		// A preview fragment must never be persisted by a download.
		if strict && entry.Preview {
			lastErr = errors.New("候选版本仅提供试听片段")
			continue
		}
		entry.FallbackSource = item.song.Source
		entry.FallbackName = item.song.Name
		entry.FallbackArtist = item.song.Artist
		entry.FallbackCover = item.song.Cover
		chosen := item.song
		return entry, t, &chosen, nil
	}
	if lastErr == nil {
		lastErr = errors.New("其他音源均无法提供音频")
	}
	return nil, "", nil, lastErr
}

// searchSimilar returns title/artist matches across the available platforms,
// best match first. It is used for metadata fallbacks (lyrics) where we must
// not resolve or download the other platform's audio.
func (m *StreamManager) searchSimilar(song model.Song) []model.Song {
	query := strings.TrimSpace(song.Name + " " + song.Artist)
	if query == "" {
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	seen := map[string]bool{}
	sourceIDs := make([]string, 0, len(defaultSearchSources)+1)
	for _, id := range append(append([]string{}, defaultSearchSources...), "soda") {
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		sourceIDs = append(sourceIDs, id)
	}

	type searchResult struct {
		source string
		songs  []model.Song
	}
	results := make(chan searchResult, len(sourceIDs))
	var wg sync.WaitGroup
	for _, id := range sourceIDs {
		wg.Add(1)
		go func(id string) {
			defer wg.Done()
			p, err := m.provider(id)
			if err != nil || p.search == nil {
				results <- searchResult{source: id}
				return
			}
			done := make(chan struct{})
			var songs []model.Song
			go func() {
				defer close(done)
				songs, _ = p.search(query)
			}()
			select {
			case <-done:
			case <-ctx.Done():
			case <-time.After(10 * time.Second):
			}
			results <- searchResult{source: id, songs: songs}
		}(id)
	}
	go func() {
		wg.Wait()
		close(results)
	}()

	type candidate struct {
		song  model.Song
		score int
	}
	candidates := make([]candidate, 0, 16)
	for result := range results {
		for _, found := range result.songs {
			if strings.TrimSpace(found.ID) == "" {
				continue
			}
			if found.Source == "" {
				found.Source = result.source
			}
			if found.Source == song.Source && found.ID == song.ID {
				continue
			}
			score, ok := scoreCandidate(song, found, false)
			if !ok {
				continue
			}
			candidates = append(candidates, candidate{song: found, score: score})
		}
	}
	sort.SliceStable(candidates, func(i, j int) bool {
		if candidates[i].score != candidates[j].score {
			return candidates[i].score > candidates[j].score
		}
		if candidates[i].song.Source != candidates[j].song.Source {
			return candidates[i].song.Source < candidates[j].song.Source
		}
		return candidates[i].song.ID < candidates[j].song.ID
	})
	out := make([]model.Song, 0, len(candidates))
	for _, item := range candidates {
		out = append(out, item.song)
	}
	return out
}

func normalizeTitle(value string) string {
	var builder strings.Builder
	for _, r := range strings.ToLower(value) {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			builder.WriteRune(r)
		}
	}
	return builder.String()
}

func absInt(value int) int {
	if value < 0 {
		return -value
	}
	return value
}

func (m *StreamManager) provider(source string) (*provider, error) {
	if m.providerHook != nil {
		return m.providerHook(source)
	}
	return newProvider(source, m.store.Cookie(source))
}

func (m *StreamManager) fetchBytes(ctx context.Context, url string, headers http.Header) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	for k, values := range headers {
		for _, v := range values {
			req.Header.Add(k, v)
		}
	}
	client := &http.Client{Timeout: 3 * time.Minute}
	resp, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("audio server returned HTTP %d", resp.StatusCode)
	}
	return io.ReadAll(io.LimitReader(resp.Body, 512<<20))
}

func (m *StreamManager) writeTemp(data []byte, ext string) (string, error) {
	dir := filepath.Join(m.dataDir, "stream_cache")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	if ext == "" {
		ext = "mp3"
	}
	path := filepath.Join(dir, token()+"."+strings.TrimPrefix(ext, "."))
	return path, os.WriteFile(path, data, 0o644)
}

func (m *StreamManager) Serve(w http.ResponseWriter, r *http.Request, t string) {
	entry, ok := m.get(t)
	if !ok {
		http.Error(w, "stream expired", http.StatusNotFound)
		return
	}
	if entry.FilePath != "" {
		f, err := os.Open(entry.FilePath)
		if err != nil {
			http.Error(w, "stream missing", http.StatusNotFound)
			return
		}
		defer f.Close()
		stat, err := f.Stat()
		if err != nil {
			http.Error(w, "stream missing", http.StatusNotFound)
			return
		}
		if entry.ContentType != "" {
			w.Header().Set("Content-Type", entry.ContentType)
		}
		w.Header().Set("Accept-Ranges", "bytes")
		w.Header().Set("Cache-Control", "no-store")
		http.ServeContent(w, r, filepath.Base(entry.FilePath), stat.ModTime(), f)
		return
	}
	req, err := http.NewRequestWithContext(r.Context(), r.Method, entry.URL, nil)
	if err != nil {
		http.Error(w, "invalid upstream url", http.StatusBadGateway)
		return
	}
	for k, values := range entry.Headers {
		for _, v := range values {
			req.Header.Add(k, v)
		}
	}
	if rangeHeader := r.Header.Get("Range"); rangeHeader != "" {
		req.Header.Set("Range", rangeHeader)
	}
	client := &http.Client{Timeout: 0}
	resp, err := client.Do(req)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()
	for _, key := range []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"} {
		if v := resp.Header.Get(key); v != "" {
			w.Header().Set(key, v)
		}
	}
	if w.Header().Get("Content-Type") == "" && entry.ContentType != "" {
		w.Header().Set("Content-Type", entry.ContentType)
	}
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Access-Control-Allow-Origin", "*")
	w.WriteHeader(resp.StatusCode)
	_, _ = io.Copy(w, resp.Body)
}

func (m *StreamManager) Cleanup() {
	m.mu.Lock()
	defer m.mu.Unlock()
	for key, e := range m.entries {
		if time.Now().After(e.ExpiresAt) {
			removeEntryFile(e)
			delete(m.entries, key)
		}
	}
}

func detectAudioExt(data []byte) string {
	if len(data) < 4 {
		return ""
	}
	if len(data) >= 3 && string(data[:3]) == "ID3" {
		return "mp3"
	}
	switch {
	case len(data) >= 4 && string(data[:4]) == "fLaC":
		return "flac"
	case len(data) >= 4 && string(data[:4]) == "OggS":
		return "ogg"
	case len(data) >= 4 && string(data[:4]) == "RIFF":
		return "wav"
	case len(data) >= 8 && string(data[4:8]) == "ftyp":
		return "m4a"
	case len(data) >= 3 && string(data[:3]) == "ID3":
		return "mp3"
	case len(data) >= 2 && data[0] == 0xFF && data[1]&0xE0 == 0xE0:
		return "mp3"
	}
	return ""
}

func mimeForExt(ext string) string {
	switch strings.ToLower(strings.TrimPrefix(ext, ".")) {
	case "flac":
		return "audio/flac"
	case "m4a", "mp4", "aac":
		return "audio/mp4"
	case "ogg", "opus":
		return "audio/ogg"
	case "wav":
		return "audio/wav"
	case "wma":
		return "audio/x-ms-wma"
	default:
		return "audio/mpeg"
	}
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}
