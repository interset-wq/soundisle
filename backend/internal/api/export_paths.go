package api

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/guohuiyuan/music-lib/model"
)

const (
	maxExportNameRunes   = 96
	maxExportFolderRunes = 64
	exportStemTemplate   = "{index} - {artist} - {title}"
)

var fatReservedNames = map[string]bool{
	"CON": true, "PRN": true, "AUX": true, "NUL": true,
	"COM1": true, "COM2": true, "COM3": true, "COM4": true,
	"COM5": true, "COM6": true, "COM7": true, "COM8": true, "COM9": true,
	"LPT1": true, "LPT2": true, "LPT3": true, "LPT4": true,
	"LPT5": true, "LPT6": true, "LPT7": true, "LPT8": true, "LPT9": true,
}

func normalizeExportDestination(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	if value == "" {
		return "", errors.New("destination folder is required (pass to/destination)")
	}
	abs, err := filepath.Abs(value)
	if err != nil {
		return "", fmt.Errorf("invalid destination folder: %w", err)
	}
	abs = filepath.Clean(abs)
	if info, statErr := os.Stat(abs); statErr == nil && !info.IsDir() {
		return "", errors.New("destination is an existing file, not a folder")
	}
	return abs, nil
}

// truncateExportRunes keeps at most max runes (and therefore stays well below
// FAT32's 255 UTF-16 code-unit limit even for emoji/surrogate pairs).
func truncateExportRunes(value string, max int) string {
	if max <= 0 {
		return ""
	}
	runes := []rune(value)
	if len(runes) <= max {
		return value
	}
	return strings.TrimRight(string(runes[:max]), " .")
}

func isFATReservedName(value string) bool {
	base := value
	if dot := strings.IndexByte(base, '.'); dot >= 0 {
		base = base[:dot]
	}
	return fatReservedNames[strings.ToUpper(strings.TrimSpace(base))]
}

func isAsciiAlphaNum(r rune) bool {
	return (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9')
}

func hasAsciiAlphaNum(value string) bool {
	for _, r := range value {
		if isAsciiAlphaNum(r) {
			return true
		}
	}
	return false
}

// sanitizeExportSegment makes one path segment safe for FAT32/exFAT and
// Windows while optionally stripping non-ASCII characters for ASCII-only
// device menus. Illegals are replaced, trailing dots/spaces are removed and
// reserved DOS device names are prefixed.
func sanitizeExportSegment(value, fallback string, ascii bool) string {
	value = strings.TrimSpace(value)
	if value == "" {
		value = fallback
	}
	var b strings.Builder
	lastSpace := false
	for _, r := range value {
		if r == utf8.RuneError || r == 0 || unicode.IsControl(r) {
			continue
		}
		if ascii && r > 127 {
			if !lastSpace {
				b.WriteByte(' ')
				lastSpace = true
			}
			continue
		}
		switch r {
		case '<', '>', ':', '"', '/', '\\', '|', '?', '*':
			if !lastSpace {
				b.WriteByte('_')
				lastSpace = false
			}
			continue
		}
		if unicode.IsSpace(r) {
			if !lastSpace {
				b.WriteByte(' ')
				lastSpace = true
			}
			continue
		}
		b.WriteRune(r)
		lastSpace = false
	}
	out := strings.TrimSpace(b.String())
	out = strings.Trim(out, " .")
	if out == "" {
		if ascii {
			out = fallback
		} else {
			out = fallback
		}
	}
	if out == "" {
		out = "Unknown"
	}
	if isFATReservedName(out) {
		out = "_" + out
	}
	return out
}

func exportSanitize(value string, fallback string, opts ExportOptions, folder bool) string {
	ascii := opts.AsciiFilenames
	limit := maxExportNameRunes
	if folder {
		limit = maxExportFolderRunes
	}
	out := sanitizeExportSegment(value, fallback, ascii)
	out = truncateExportRunes(out, limit)
	out = strings.Trim(out, " .")
	if out == "" {
		out = sanitizeExportSegment(fallback, "Unknown", ascii)
		out = truncateExportRunes(out, limit)
	}
	if isFATReservedName(out) {
		out = "_" + out
		out = truncateExportRunes(out, limit)
	}
	return out
}

func exportArtist(song model.Song) string {
	if value := strings.TrimSpace(song.Artist); value != "" {
		return value
	}
	return "Unknown Artist"
}

func exportTitle(song model.Song) string {
	if value := strings.TrimSpace(song.Name); value != "" {
		return value
	}
	return "Unknown"
}

func exportAlbum(song model.Song) string {
	if value := strings.TrimSpace(song.Album); value != "" {
		return value
	}
	return "Unknown Album"
}

// formatExportStem expands the filename template and applies FAT-safe rules.
func formatExportStem(template string, index int, song model.Song, opts ExportOptions) string {
	if strings.TrimSpace(template) == "" {
		template = exportStemTemplate
	}
	ascii := opts.AsciiFilenames
	artist := exportSanitize(exportArtist(song), "Unknown Artist", opts, false)
	title := exportSanitize(exportTitle(song), "Unknown", opts, false)
	album := exportSanitize(exportAlbum(song), "Unknown Album", opts, false)
	number := fmt.Sprintf("%02d", index)
	replacer := strings.NewReplacer(
		"{index}", number,
		"{artist}", artist,
		"{title}", title,
		"{name}", title,
		"{album}", album,
	)
	expanded := replacer.Replace(template)
	stem := sanitizeExportSegment(expanded, "Track "+number, ascii)
	if ascii && !hasAsciiAlphaNum(stem) {
		stem = "Track " + number
	}
	// Sanitizing the expanded template can leave empty placeholder artifacts
	// when a value was stripped (for example "01 -  - "). Collapse whitespace
	// and trim spaces/dots, but never strip a leading "_" that protects a
	// reserved DOS device name.
	stem = strings.Join(strings.Fields(stem), " ")
	stem = strings.Trim(stem, " .")
	if stem == "" {
		stem = "Track " + number
	}
	if isFATReservedName(stem) {
		stem = "_" + stem
	}
	return truncateExportRunes(stem, maxExportNameRunes)
}

func exportFolderRel(item ExportItem, opts ExportOptions, exportName string) string {
	switch opts.Layout {
	case "artist_album":
		if item.Song == nil {
			return ""
		}
		artist := exportSanitize(exportArtist(*item.Song), "Unknown Artist", opts, true)
		album := exportSanitize(exportAlbum(*item.Song), "Unknown Album", opts, true)
		return filepath.ToSlash(filepath.Join(artist, album))
	case "playlist":
		label := strings.TrimSpace(item.Folder)
		if strings.TrimSpace(exportName) != "" {
			label = strings.TrimSpace(exportName)
		}
		if label == "" {
			label = "Soundisle Export"
		}
		return exportSanitize(label, "Soundisle Export", opts, true)
	default:
		return ""
	}
}

func exportRelPathCollides(destination, rel string, used map[string]bool, sidecar bool) bool {
	key := strings.ToLower(filepath.ToSlash(rel))
	if used[key] {
		return true
	}
	if sidecar {
		if used[strings.ToLower(filepath.ToSlash(rel)+".lrc")] {
			return true
		}
	}
	if destination == "" {
		return false
	}
	check := func(relPath string) bool {
		_, err := os.Stat(filepath.Join(destination, filepath.FromSlash(relPath)))
		return err == nil
	}
	if check(rel) {
		return true
	}
	if sidecar && check(rel+".lrc") {
		return true
	}
	return false
}

func exportCollisionCandidate(rel string, n int, maxRunes int) string {
	dir := filepath.ToSlash(filepath.Dir(rel))
	base := filepath.Base(rel)
	ext := filepath.Ext(base)
	stem := strings.TrimSuffix(base, ext)
	suffix := fmt.Sprintf(" (%d)", n)
	budget := maxRunes - utf8.RuneCountInString(suffix) - utf8.RuneCountInString(ext)
	if budget < 1 {
		budget = 1
	}
	stem = truncateExportRunes(stem, budget)
	if dir == "." || dir == "/" || dir == "" {
		return stem + suffix + ext
	}
	return dir + "/" + stem + suffix + ext
}

// reserveExportRelPath picks a deterministic non-colliding relative path and
// marks it (plus its sidecar lyric path) as used. Existing destination files
// are never overwritten.
func reserveExportRelPath(destination string, rel string, used map[string]bool, sidecar bool) string {
	if used == nil {
		used = map[string]bool{}
	}
	candidate := filepath.ToSlash(rel)
	for n := 1; n <= 1000; n++ {
		if !exportRelPathCollides(destination, candidate, used, sidecar) {
			break
		}
		candidate = exportCollisionCandidate(rel, n+1, maxExportNameRunes)
	}
	key := strings.ToLower(filepath.ToSlash(candidate))
	used[key] = true
	if sidecar {
		used[key+".lrc"] = true
	}
	return candidate
}

func planExportTrackPath(destination, exportName string, opts ExportOptions, item *ExportItem, used map[string]bool) string {
	index := item.Index
	if index <= 0 {
		index = 1
	}
	song := model.Song{}
	if item.Song != nil {
		song = *item.Song
	}
	folder := exportFolderRel(*item, opts, exportName)
	stem := formatExportStem(opts.FilenameTemplate, index, song, opts)
	file := stem + "." + opts.Format
	rel := file
	if folder != "" {
		rel = folder + "/" + file
	}
	return reserveExportRelPath(destination, rel, used, opts.SidecarLyrics)
}

func planExportMetaPath(destination, baseName, ext string, used map[string]bool) string {
	base := exportSanitize(baseName, "export", ExportOptions{}, false)
	if base == "" {
		base = "export"
	}
	rel := base + ext
	return reserveExportRelPath(destination, rel, used, false)
}

// exportUniqueExistingPath is the final safety net right before an atomic
// rename. It returns a path under the planned relative path that does not yet
// exist so an existing destination file is never overwritten.
func exportUniqueExistingPath(destination, rel string, sidecar bool) string {
	candidate := filepath.ToSlash(rel)
	for n := 1; n <= 1000; n++ {
		full := filepath.Join(destination, filepath.FromSlash(candidate))
		exists := false
		if _, err := os.Stat(full); err == nil {
			exists = true
		}
		if sidecar {
			if _, err := os.Stat(strings.TrimSuffix(full, filepath.Ext(full)) + ".lrc"); err == nil {
				exists = true
			}
		}
		if !exists {
			return candidate
		}
		candidate = exportCollisionCandidate(rel, n+1, maxExportNameRunes)
	}
	return candidate
}
