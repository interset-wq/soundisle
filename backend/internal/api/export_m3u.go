package api

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// m3uExportRequest is the body of POST /api/v1/export/m3u.
type m3uExportRequest struct {
	// Name is the file stem; the extension is always .m3u8 (UTF-8 playlist).
	Name string `json:"name"`
	// Songs keep the caller's order: an exported playlist is a sequence, not a
	// set, so it must not be re-sorted on the way out.
	Songs []model.Song `json:"songs"`
}

// m3uFilename turns a display name into a portable file name. Windows forbids
// nine characters and most players tripping over them is worse than a plain
// name, so they are replaced rather than escaped.
func m3uFilename(name string) string {
	if strings.TrimSpace(name) == "" {
		name = "声屿导出"
	}
	replacer := strings.NewReplacer(
		"\\", "-", "/", "-", ":", "-", "*", "-", "?", "-",
		`"`, "-", "<", "-", ">", "-", "|", "-", "\n", " ", "\t", " ",
	)
	cleaned := strings.TrimSpace(replacer.Replace(name))
	if cleaned == "" {
		cleaned = "声屿导出"
	}
	if len([]rune(cleaned)) > 80 {
		cleaned = string([]rune(cleaned)[:80])
	}
	return cleaned
}

// m3uTrackPath returns the address to write for one song. Local files are
// absolute paths, which is what every desktop player expects in an m3u next to
// the audio files; online songs fall back to their share link, and a song with
// neither is skipped instead of writing an empty line.
func m3uTrackPath(song model.Song) string {
	if path := strings.TrimSpace(song.Link); path != "" {
		return path
	}
	if song.Extra != nil {
		if path := strings.TrimSpace(song.Extra["path"]); path != "" {
			return path
		}
	}
	return strings.TrimSpace(song.URL)
}

// buildM3U renders an extended M3U. `#EXTINF:<seconds>,<artist> - <title>` is
// the one line every player reads, so a file without it would open as a bare
// list of paths in some players.
func buildM3U(songs []model.Song) (string, int) {
	var b strings.Builder
	b.WriteString("#EXTM3U\n")
	written := 0
	for _, song := range songs {
		path := m3uTrackPath(song)
		if path == "" {
			continue
		}
		title := strings.TrimSpace(song.Name)
		if title == "" {
			title = filepath.Base(path)
		}
		artist := strings.TrimSpace(song.Artist)
		label := title
		if artist != "" {
			label = artist + " - " + title
		}
		fmt.Fprintf(&b, "#EXTINF:%d,%s\n%s\n", song.Duration, label, path)
		written++
	}
	return b.String(), written
}

// fillM3UDurations fills in missing track lengths from the scanned library.
// Playlist entries that were collected before the entry carried a duration (or
// that came from an online source without one) would otherwise export as
// `#EXTINF:0`, which every player shows as an unknown length. Matching is by
// file path, so nothing is guessed from the title.
func (s *Service) fillM3UDurations(songs []model.Song) {
	missing := false
	for _, song := range songs {
		if song.Duration <= 0 {
			missing = true
			break
		}
	}
	if !missing || s.Library == nil {
		return
	}
	byPath := make(map[string]int)
	for _, local := range s.Library.Songs("", 0, 0) {
		if local.Duration > 0 && strings.TrimSpace(local.Link) != "" {
			byPath[strings.ToLower(local.Link)] = local.Duration
		}
	}
	if len(byPath) == 0 {
		return
	}
	for i := range songs {
		if songs[i].Duration > 0 {
			continue
		}
		if duration, ok := byPath[strings.ToLower(m3uTrackPath(songs[i]))]; ok {
			songs[i].Duration = duration
		}
	}
}

// handleExportM3U writes the posted songs as a UTF-8 playlist under the data
// directory: POST /api/v1/export/m3u
//
// The file lands in `<dataDir>/exports` rather than next to the music, because
// the app has to be able to answer "where did it go" on every platform, and the
// music folder is not always writable (Android scoped storage).
func (s *Service) handleExportM3U(w http.ResponseWriter, r *http.Request) {
	var body m3uExportRequest
	if err := decodeJSON(r, &body); err != nil {
		writeError(w, http.StatusBadRequest, "参数无效")
		return
	}
	if len(body.Songs) == 0 {
		writeError(w, http.StatusBadRequest, "没有可导出的歌曲")
		return
	}
	s.fillM3UDurations(body.Songs)
	content, written := buildM3U(body.Songs)
	if written == 0 {
		writeError(w, http.StatusBadRequest, "这些歌曲没有可写入的文件路径")
		return
	}
	dir := filepath.Join(s.DataDir, "exports")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		writeError(w, http.StatusInternalServerError, "无法创建导出目录")
		return
	}
	path := filepath.Join(dir, m3uFilename(body.Name)+".m3u8")
	// Same-name exports replace the previous one: the user asked for "this list
	// as a playlist", and piling up copies is noise they then have to clean up.
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, []byte(content), 0o644); err != nil {
		writeError(w, http.StatusInternalServerError, "写入播放列表失败")
		return
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		writeError(w, http.StatusInternalServerError, "写入播放列表失败")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"path":       path,
		"dir":        dir,
		"written":    written,
		"skipped":    len(body.Songs) - written,
		"exportedAt": time.Now().UTC(),
	})
}
