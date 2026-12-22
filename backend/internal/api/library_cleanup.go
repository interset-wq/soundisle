package api

import (
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// LibraryDuplicateFile is one candidate in a duplicate group. Keep marks the
// version the dedupe action would retain.
type LibraryDuplicateFile struct {
	Path     string `json:"path"`
	FileName string `json:"fileName"`
	Ext      string `json:"ext"`
	Size     int64  `json:"size"`
	Lossless bool   `json:"lossless"`
	Keep     bool   `json:"keep"`
}

// LibraryDuplicateGroup groups local files that share the same normalized
// artist and title. Album/duration are not part of the key because older
// downloads often lack them; the dry-run output lets a human inspect first.
type LibraryDuplicateGroup struct {
	Key       string                 `json:"key"`
	Artist    string                 `json:"artist"`
	Name      string                 `json:"name"`
	Files     []LibraryDuplicateFile `json:"files"`
	KeepPath  string                 `json:"keepPath"`
	Remove    []string               `json:"removePaths"`
	KeepBytes int64                  `json:"keepBytes"`
}

// DedupeSkip reports a file that could not be quarantined.
type DedupeSkip struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
}

// DedupeResult is returned by the dry run and by the applied action.
type DedupeResult struct {
	Applied bool                    `json:"applied"`
	Groups  []LibraryDuplicateGroup `json:"groups"`
	Moved   []string                `json:"moved,omitempty"`
	Skipped []DedupeSkip            `json:"skipped,omitempty"`
}

// LibraryDuplicatesResponse is the JSON body of GET /api/v1/library/duplicates.
type LibraryDuplicatesResponse struct {
	Groups []LibraryDuplicateGroup `json:"groups"`
	Count  int                     `json:"count"`
}

type dedupeItem struct {
	path       string
	artist     string
	name       string
	artistNorm string
	nameNorm   string
	ext        string
	size       int64
	lossless   bool
}

// Duplicates returns groups of files that normalize to the same artist/title.
// Only groups with at least two existing files are returned.
func (l *Library) Duplicates() []LibraryDuplicateGroup {
	l.mu.RLock()
	items := make([]dedupeItem, 0, len(l.entries))
	for path, entry := range l.entries {
		artist := strings.TrimSpace(entry.song.Artist)
		name := strings.TrimSpace(entry.song.Name)
		artistNorm := normalizeDedupeText(artist)
		nameNorm := normalizeDedupeText(name)
		if artistNorm == "" || nameNorm == "" {
			continue
		}
		items = append(items, dedupeItem{
			path: path, artist: artist, name: name,
			artistNorm: artistNorm, nameNorm: nameNorm,
			ext: strings.ToLower(entry.song.Ext), size: entry.size,
			lossless: isLosslessExt(entry.song.Ext),
		})
	}
	l.mu.RUnlock()

	grouped := map[string][]dedupeItem{}
	for _, item := range items {
		key := item.artistNorm + "\x00" + item.nameNorm
		grouped[key] = append(grouped[key], item)
	}

	groups := make([]LibraryDuplicateGroup, 0)
	for key, files := range grouped {
		if len(files) < 2 {
			continue
		}
		sort.SliceStable(files, func(i, j int) bool {
			return dedupeBetter(files[i], files[j])
		})
		group := LibraryDuplicateGroup{
			Key:    key,
			Artist: displayDedupeText(files[0].artist),
			Name:   displayDedupeText(files[0].name),
			Files:  make([]LibraryDuplicateFile, 0, len(files)),
		}
		for i, item := range files {
			keep := i == 0
			group.Files = append(group.Files, LibraryDuplicateFile{
				Path: item.path, FileName: filepath.Base(item.path),
				Ext: item.ext, Size: item.size, Lossless: item.lossless, Keep: keep,
			})
			if keep {
				group.KeepPath = item.path
				group.KeepBytes = item.size
			} else {
				group.Remove = append(group.Remove, item.path)
			}
		}
		if len(group.Remove) > 0 {
			groups = append(groups, group)
		}
	}
	sort.Slice(groups, func(i, j int) bool {
		left := strings.ToLower(groups[i].Artist + "\x00" + groups[i].Name)
		right := strings.ToLower(groups[j].Artist + "\x00" + groups[j].Name)
		if left != right {
			return left < right
		}
		return groups[i].KeepPath < groups[j].KeepPath
	})
	return groups
}

// dedupeBetter sorts the preferred copy first: lossless, then larger file
// (a good proxy for bitrate when tags do not carry one), then path for a
// deterministic result across runs.
func dedupeBetter(a, b dedupeItem) bool {
	if a.lossless != b.lossless {
		return a.lossless
	}
	if a.size != b.size {
		return a.size > b.size
	}
	return a.path < b.path
}

func normalizeDedupeText(value string) string {
	return strings.Join(strings.Fields(strings.ToLower(strings.TrimSpace(value))), " ")
}

// displayDedupeText keeps the original case but folds stray whitespace, so the
// group header matches what a person expects without exposing tag noise.
func displayDedupeText(value string) string {
	return strings.Join(strings.Fields(value), " ")
}

// Dedupe groups duplicates and, when apply is true, renames every extra file to
// "<name>.<ext>.dup". Renaming in place avoids cross-device moves and keeps the
// files recoverable; the library scanner ignores the new extension.
func (l *Library) Dedupe(apply bool) DedupeResult {
	groups := l.Duplicates()
	result := DedupeResult{Applied: apply, Groups: groups}
	if !apply {
		return result
	}
	for _, group := range groups {
		if _, err := os.Stat(group.KeepPath); err != nil {
			for _, path := range group.Remove {
				result.Skipped = append(result.Skipped, DedupeSkip{Path: path, Reason: "保留文件不存在，已跳过整组"})
			}
			continue
		}
		for _, path := range group.Remove {
			target := path + ".dup"
			for i := 2; ; i++ {
				if _, err := os.Stat(target); os.IsNotExist(err) {
					break
				}
				target = fmt.Sprintf("%s.dup%d", path, i)
			}
			if err := os.Rename(path, target); err != nil {
				result.Skipped = append(result.Skipped, DedupeSkip{Path: path, Reason: err.Error()})
				continue
			}
			result.Moved = append(result.Moved, target)
			l.mu.Lock()
			delete(l.entries, path)
			_, hadMeta := l.meta[path]
			delete(l.meta, path)
			l.mu.Unlock()
			if hadMeta {
				_ = l.saveMetaEntry(path, nil)
			}
		}
	}
	return result
}

// LibraryTrashItem is one file selected for quarantine. Target is the name it
// will get (or got) on disk; the audio itself is never rewritten.
type LibraryTrashItem struct {
	Path   string `json:"path"`
	Target string `json:"target"`
	Name   string `json:"name,omitempty"`
	Artist string `json:"artist,omitempty"`
	Size   int64  `json:"size,omitempty"`
	// Sidecars lists the lyric/cover files quarantined together with the audio,
	// so `library trash` never leaves orphaned sidecars behind.
	Sidecars []string `json:"sidecars,omitempty"`
}

// TrashResult is returned by both the dry run and the applied action.
type TrashResult struct {
	Applied bool               `json:"applied"`
	Items   []LibraryTrashItem `json:"items"`
	Moved   []string           `json:"moved,omitempty"`
	Skipped []DedupeSkip       `json:"skipped,omitempty"`
}

// Trash quarantines explicit local files by renaming them to "<name>.trash".
// Unlike DeleteMany it never removes data: the file stays next to the original
// so a user or agent can restore it. Paths outside the managed music roots are
// skipped, and non-audio files are rejected so a bad argument cannot rename
// state.json or other app data. apply=false only reports the plan.
func (l *Library) Trash(paths []string, apply bool) TrashResult {
	result := TrashResult{Applied: apply, Items: []LibraryTrashItem{}}
	seen := map[string]bool{}
	for _, raw := range paths {
		path := strings.TrimSpace(raw)
		if strings.HasPrefix(path, "local:") {
			path = strings.TrimPrefix(path, "local:")
		}
		if path == "" {
			continue
		}
		path = filepath.Clean(path)
		if seen[path] {
			continue
		}
		seen[path] = true
		if !l.within(path) {
			result.Skipped = append(result.Skipped, DedupeSkip{Path: raw, Reason: "只能处理音乐目录内的文件"})
			continue
		}
		if !audioExtensions[strings.ToLower(filepath.Ext(path))] {
			result.Skipped = append(result.Skipped, DedupeSkip{Path: path, Reason: "不是受支持的音乐文件"})
			continue
		}
		info, err := os.Stat(path)
		if err != nil {
			result.Skipped = append(result.Skipped, DedupeSkip{Path: path, Reason: "文件不存在"})
			continue
		}
		if info.IsDir() {
			result.Skipped = append(result.Skipped, DedupeSkip{Path: path, Reason: "不是文件"})
			continue
		}
		target := path + ".trash"
		for i := 2; ; i++ {
			if _, err := os.Stat(target); os.IsNotExist(err) {
				break
			}
			target = fmt.Sprintf("%s.trash%d", path, i)
		}
		item := LibraryTrashItem{Path: path, Target: target, Size: info.Size()}
		sidecars := sidecarTrashPlan(path)
		for _, pair := range sidecars {
			item.Sidecars = append(item.Sidecars, pair[1])
		}
		l.mu.RLock()
		if entry := l.entries[path]; entry != nil {
			item.Name = entry.song.Name
			item.Artist = entry.song.Artist
		}
		l.mu.RUnlock()
		if !apply {
			result.Items = append(result.Items, item)
			continue
		}
		if err := os.Rename(path, target); err != nil {
			result.Skipped = append(result.Skipped, DedupeSkip{Path: path, Reason: err.Error()})
			continue
		}
		// Quarantine the matching .lrc/.cover.* too, otherwise the scanner (or a
		// user) keeps seeing assets for a track that is no longer playable.
		for _, pair := range sidecars {
			if err := os.Rename(pair[0], pair[1]); err != nil {
				result.Skipped = append(result.Skipped, DedupeSkip{Path: pair[0], Reason: err.Error()})
				continue
			}
			result.Moved = append(result.Moved, pair[1])
		}
		// The app-private asset cache follows the audio; drop it so a later
		// download of the same path does not inherit stale lyrics or art.
		removeCachedAssets(l.assetRoot(), path)
		result.Items = append(result.Items, item)
		result.Moved = append(result.Moved, target)
		l.mu.Lock()
		delete(l.entries, path)
		_, hadMeta := l.meta[path]
		delete(l.meta, path)
		l.mu.Unlock()
		if hadMeta {
			_ = l.saveMetaEntry(path, nil)
		}
	}
	return result
}

// sidecarTrashPlan pairs every existing lyric/cover sidecar of [audio] with a
// free ".trash" target, so quarantining a track takes its assets along.
//
// A lossless file and its lossy twin (`song.flac` + `song.mp3`) share one
// sidecar base name, so assets are left untouched when another playable file
// with the same base name survives — otherwise deduping would rob the copy we
// keep of its lyrics and cover.
func sidecarTrashPlan(audio string) [][2]string {
	base := strings.TrimSuffix(audio, filepath.Ext(audio))
	if siblingAudioExists(audio) {
		return nil
	}
	candidates := []string{lyricSidecarPath(audio)}
	for _, ext := range sidecarCoverExts {
		candidates = append(candidates, base+".cover"+ext)
	}
	plan := make([][2]string, 0, len(candidates))
	for _, src := range candidates {
		if !fileExists(src) {
			continue
		}
		plan = append(plan, [2]string{src, uniqueTrashTarget(src)})
	}
	return plan
}

// siblingAudioExists reports whether a playable file other than [audio] shares
// its base name in the same folder.
func siblingAudioExists(audio string) bool {
	ext := strings.ToLower(filepath.Ext(audio))
	base := strings.TrimSuffix(audio, filepath.Ext(audio))
	for candidate := range audioExtensions {
		if candidate == ext {
			continue
		}
		if fileExists(base + candidate) {
			return true
		}
	}
	return false
}

// uniqueTrashTarget returns "<path>.trash" or a numbered variant when that name
// is already taken.
func uniqueTrashTarget(path string) string {
	target := path + ".trash"
	for i := 2; ; i++ {
		if _, err := os.Stat(target); os.IsNotExist(err) {
			return target
		}
		target = fmt.Sprintf("%s.trash%d", path, i)
	}
}

// handleLibraryTrash quarantines selected local files. It defaults to a dry
// run; only {"apply":true} renames anything.
func (s *Service) handleLibraryTrash(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Paths []string `json:"paths"`
		Apply bool     `json:"apply"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if len(payload.Paths) == 0 {
		writeError(w, http.StatusBadRequest, "paths is required")
		return
	}
	if len(payload.Paths) > 500 {
		writeError(w, http.StatusBadRequest, "一次最多处理 500 首")
		return
	}
	_, _ = s.Library.Scan()
	writeJSON(w, http.StatusOK, s.Library.Trash(payload.Paths, payload.Apply))
}

// handleLibraryDuplicates lists duplicate groups after a fresh scan so newly
// downloaded files are included.
func (s *Service) handleLibraryDuplicates(w http.ResponseWriter, r *http.Request) {
	_, _ = s.Library.Scan()
	groups := s.Library.Duplicates()
	writeJSON(w, http.StatusOK, LibraryDuplicatesResponse{Groups: groups, Count: len(groups)})
}

// handleLibraryDedupe defaults to a dry run; only {"apply":true} moves files.
func (s *Service) handleLibraryDedupe(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Apply bool `json:"apply"`
	}
	if err := decodeJSON(r, &payload); err != nil && !errors.Is(err, io.EOF) {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	_, _ = s.Library.Scan()
	writeJSON(w, http.StatusOK, s.Library.Dedupe(payload.Apply))
}
