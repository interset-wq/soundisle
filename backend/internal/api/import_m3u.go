package api

import (
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// m3uImportRequest is the body of POST /api/v1/import/m3u. Either Path (a playlist
// file on the core machine) or Content (the playlist text) is required; the web
// UI reads the file locally so that only text crosses the wire, while the CLI
// and MCP can point at a path.
type m3uImportRequest struct {
	Path    string `json:"path"`
	Content string `json:"content"`
	// Name overrides the playlist name derived from the file name.
	Name string `json:"name"`
}

// m3uImportResult reports what a playlist turned into. Missing entries are
// listed so the user can see which files were not found in the library instead
// of silently getting a shorter playlist.
type m3uImportResult struct {
	Name    string       `json:"name"`
	Total   int          `json:"total"`
	Matched []model.Song `json:"matched"`
	Missing []string     `json:"missing"`
	Online  int          `json:"online"`
}

// m3uEntries returns the track lines of a playlist, in order. Comment lines
// (including #EXTINF) carry metadata rather than tracks, so they are skipped;
// blank lines and a UTF-8 BOM are dropped as well.
func m3uEntries(content string) []string {
	content = strings.TrimPrefix(content, "\ufeff")
	lines := strings.Split(strings.ReplaceAll(content, "\r\n", "\n"), "\n")
	entries := make([]string, 0, len(lines))
	for _, line := range lines {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		entries = append(entries, line)
	}
	return entries
}

// resolveM3UTrack turns one entry into an absolute path when it is a local file
// reference. Relative entries are resolved against the playlist's own folder,
// which is how playlists written next to the music keep working when the music
// folder is moved.
func resolveM3UTrack(entry, playlistDir string) (string, bool) {
	// Uri schemes (http, https, bilibili://, …) are online references.
	if strings.Contains(entry, "://") {
		return "", false
	}
	path := entry
	if !filepath.IsAbs(path) {
		path = filepath.Join(playlistDir, filepath.FromSlash(path))
	}
	return filepath.Clean(path), true
}

// buildM3UImport matches playlist entries against the scanned library.
func (s *Service) buildM3UImport(name, playlistDir, content string) m3uImportResult {
	result := m3uImportResult{Name: name, Matched: []model.Song{}, Missing: []string{}}
	seen := make(map[string]bool)
	for _, entry := range m3uEntries(content) {
		path, local := resolveM3UTrack(entry, playlistDir)
		if !local {
			result.Online++
			result.Total++
			continue
		}
		song, ok := s.Library.SongByPath(path)
		if !ok {
			result.Missing = append(result.Missing, entry)
			result.Total++
			continue
		}
		key := song.Source + "\x00" + song.ID
		if seen[key] {
			// A playlist may legitimately repeat a track; a library collection
			// cannot, so collapsing it here is the honest conversion.
			continue
		}
		seen[key] = true
		result.Matched = append(result.Matched, song)
		result.Total++
	}
	return result
}

// handleImportM3U reads a playlist and returns the library songs it refers to:
// POST /api/v1/import/m3u
//
// It deliberately does not create a collection: the caller decides whether to
// save the result, and a dry run is the useful default for a file the user just
// picked.
func (s *Service) handleImportM3U(w http.ResponseWriter, r *http.Request) {
	var body m3uImportRequest
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "参数无效")
		return
	}
	content := body.Content
	name := strings.TrimSpace(body.Name)
	if strings.TrimSpace(body.Path) != "" {
		if content != "" {
			writeError(w, http.StatusBadRequest, "path 与 content 只能给一个")
			return
		}
		raw, err := os.ReadFile(body.Path)
		if err != nil {
			writeError(w, http.StatusBadRequest, "读不到这个播放列表文件")
			return
		}
		content = decodeTextBytes(raw)
		if name == "" {
			name = strings.TrimSuffix(filepath.Base(body.Path), filepath.Ext(body.Path))
		}
	}
	if strings.TrimSpace(content) == "" {
		writeError(w, http.StatusBadRequest, "播放列表是空的")
		return
	}
	playlistDir := s.DataDir
	if body.Path != "" {
		playlistDir = filepath.Dir(body.Path)
	}
	if name == "" {
		name = "导入的歌单"
	}
	result := s.buildM3UImport(name, playlistDir, content)
	if result.Total == 0 {
		writeError(w, http.StatusBadRequest, "这个文件里没有可识别的曲目")
		return
	}
	writeJSON(w, http.StatusOK, result)
}
