package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/guohuiyuan/music-lib/model"
)

// SongRefStore remembers songs seen through search, discovery and actions so a
// later call can refer to them as "<source>:<id>" without carrying the whole
// object. The stored Song keeps every original music-lib field.
type SongRefStore struct {
	mu    sync.RWMutex
	songs map[string]model.Song
}

func NewSongRefStore() *SongRefStore {
	return &SongRefStore{songs: map[string]model.Song{}}
}

// SongRef returns the stable handle for a song, or "" when id/source are
// missing. It is deterministic and safe to expose to agents.
func SongRef(song model.Song) string {
	source := strings.TrimSpace(song.Source)
	id := strings.TrimSpace(song.ID)
	if source == "" || id == "" {
		return ""
	}
	return source + ":" + id
}

func (r *SongRefStore) Remember(songs []model.Song) {
	if r == nil || len(songs) == 0 {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, song := range songs {
		if ref := SongRef(song); ref != "" {
			r.songs[ref] = song
		}
	}
}

func (r *SongRefStore) Get(ref string) (model.Song, bool) {
	if r == nil {
		return model.Song{}, false
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	song, ok := r.songs[strings.TrimSpace(ref)]
	return song, ok
}

func (s *Service) rememberSongs(songs []model.Song) {
	if s.Refs == nil {
		s.Refs = NewSongRefStore()
	}
	s.Refs.Remember(songs)
}

// ActionError is the structured failure shape for /api/v1/actions/*. Raw
// endpoints keep their string error contract.
type ActionError struct {
	Status     int
	Code       string
	Message    string
	Hint       string
	NextAction string
	Details    any
}

func (e *ActionError) Error() string { return e.Message }

func newActionError(status int, code, message, hint string) *ActionError {
	return &ActionError{Status: status, Code: code, Message: message, Hint: hint, NextAction: hint}
}

func withActionDetails(err error, details any) *ActionError {
	var ae *ActionError
	if errors.As(err, &ae) {
		copy := *ae
		copy.Details = details
		return &copy
	}
	out := newActionError(http.StatusInternalServerError, "tool_error", err.Error(), "")
	out.Details = details
	return out
}

func actionErrorPayload(ae *ActionError) map[string]any {
	if ae == nil {
		return map[string]any{"error": map[string]any{"code": "tool_error", "message": "unknown error"}}
	}
	body := map[string]any{"code": ae.Code, "message": ae.Message}
	if ae.Hint != "" {
		body["hint"] = ae.Hint
	}
	if ae.NextAction != "" {
		body["nextAction"] = ae.NextAction
	}
	out := map[string]any{"error": body}
	if ae.Details != nil {
		out["details"] = ae.Details
	}
	return out
}

func writeActionError(w http.ResponseWriter, err error) {
	var ae *ActionError
	if !errors.As(err, &ae) {
		ae = newActionError(http.StatusInternalServerError, "tool_error", err.Error(), "")
	}
	status := ae.Status
	if status == 0 {
		status = http.StatusInternalServerError
	}
	writeJSON(w, status, actionErrorPayload(ae))
}

func playerActionError(err error) error {
	switch {
	case errors.Is(err, errPlayerNotConnected):
		return newActionError(http.StatusConflict, "player_unavailable",
			err.Error(), "Open the Soundisle desktop app or start the core with --headless, then retry")
	case errors.Is(err, errPlayerIdle):
		return newActionError(http.StatusConflict, "player_idle",
			err.Error(), "Queue a song with action=play first")
	default:
		return newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(),
			"Check queue index, loop mode and song objects")
	}
}

// actionCacheEntry stores a completed mutating response for idempotency keys.
type actionCacheEntry struct {
	expires time.Time
	status  int
	body    []byte
}

const actionCacheTTL = 10 * time.Minute

func (s *Service) serveActionWithIdempotency(w http.ResponseWriter, r *http.Request, key string, run func() (int, any)) {
	key = strings.TrimSpace(key)
	if key == "" {
		key = strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	}
	cacheKey := r.URL.Path + "\x00" + key
	if key != "" {
		s.actionCacheMu.Lock()
		entry, ok := s.actionCache[cacheKey]
		if ok && time.Now().Before(entry.expires) {
			s.actionCacheMu.Unlock()
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.Header().Set("Idempotency-Replayed", "true")
			w.WriteHeader(entry.status)
			_, _ = w.Write(entry.body)
			return
		}
		if ok {
			delete(s.actionCache, cacheKey)
		}
		s.actionCacheMu.Unlock()
	}
	status, payload := run()
	raw, err := json.Marshal(payload)
	if err != nil {
		writeActionError(w, newActionError(http.StatusInternalServerError, "tool_error", err.Error(), ""))
		return
	}
	if key != "" && status >= 200 && status < 300 {
		s.actionCacheMu.Lock()
		if s.actionCache == nil {
			s.actionCache = map[string]actionCacheEntry{}
		}
		// Bound the map: drop expired entries, then oldest if still large.
		now := time.Now()
		for k, entry := range s.actionCache {
			if !now.Before(entry.expires) {
				delete(s.actionCache, k)
			}
		}
		if len(s.actionCache) >= 256 {
			var oldestKey string
			var oldest time.Time
			for k, entry := range s.actionCache {
				if oldestKey == "" || entry.expires.Before(oldest) {
					oldestKey, oldest = k, entry.expires
				}
			}
			if oldestKey != "" {
				delete(s.actionCache, oldestKey)
			}
		}
		s.actionCache[cacheKey] = actionCacheEntry{expires: now.Add(actionCacheTTL), status: status, body: raw}
		s.actionCacheMu.Unlock()
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = w.Write(raw)
}

// ActionItem is one resolved or failed item in a batch action response.
type ActionItem struct {
	Input  string      `json:"input,omitempty"`
	Kind   string      `json:"kind,omitempty"`
	Status string      `json:"status"`
	Song   *model.Song `json:"song,omitempty"`
	Ref    string      `json:"ref,omitempty"`
	Count  int         `json:"count,omitempty"`
	Code   string      `json:"code,omitempty"`
	Error  string      `json:"error,omitempty"`
	Hint   string      `json:"hint,omitempty"`
}

type ActionSelector struct {
	Source string `json:"source"`
	ID     string `json:"id"`
}

// ActionRequest covers the batch inputs shared by resolve, play, download and
// stream actions. Find and import/library use their own request structs.
type ActionRequest struct {
	Action         string          `json:"action,omitempty"`
	Query          string          `json:"query,omitempty"`
	Queries        []string        `json:"queries,omitempty"`
	Songs          []model.Song    `json:"songs,omitempty"`
	Refs           []string        `json:"refs,omitempty"`
	Playlist       string          `json:"playlist,omitempty"`
	Toplist        *ActionSelector `json:"toplist,omitempty"`
	Album          *ActionSelector `json:"album,omitempty"`
	Sources        []string        `json:"sources,omitempty"`
	Type           string          `json:"type,omitempty"`
	Quality        string          `json:"quality,omitempty"`
	Limit          int             `json:"limit,omitempty"`
	Mode           string          `json:"mode,omitempty"`
	StartIndex     int             `json:"startIndex,omitempty"`
	Index          *int            `json:"index,omitempty"`
	Loop           string          `json:"loop,omitempty"`
	MinBitrate     int             `json:"minBitrate,omitempty"`
	PreferLossless bool            `json:"preferLossless,omitempty"`
	Profile        string          `json:"profile,omitempty"`
	Format         string          `json:"format,omitempty"`
	Tier           string          `json:"tier,omitempty"`
	Bitrate        int             `json:"bitrate,omitempty"`
	Wait           bool            `json:"wait,omitempty"`
	TimeoutSeconds int             `json:"timeoutSeconds,omitempty"`
	DryRun         bool            `json:"dryRun,omitempty"`
	LocalFirst     *bool           `json:"localFirst,omitempty"`
	IdempotencyKey string          `json:"idempotencyKey,omitempty"`
	ContinueOnErr  *bool           `json:"continueOnError,omitempty"`
}

type actionResolveOptions struct {
	localFirst     bool
	defaultLimit   int
	defaultQuality string
	allowPlaylist  bool
	allowCharts    bool
	allowAlbum     bool
}

type actionResolveResult struct {
	Songs      []model.Song
	Items      []ActionItem
	Duplicates int
	Stopped    bool
}

func (r actionResolveResult) failedItems() []ActionItem {
	out := make([]ActionItem, 0)
	for _, item := range r.Items {
		if item.Status == "failed" {
			out = append(out, item)
		}
	}
	return out
}

func actionSummary(r actionResolveResult) map[string]any {
	return map[string]any{
		"requested":  len(r.Items),
		"resolved":   len(r.Songs),
		"failed":     len(r.failedItems()),
		"duplicates": r.Duplicates,
	}
}

func actionNoSongsError(r actionResolveResult) error {
	failures := r.failedItems()
	code := "no_match"
	message := "no songs resolved"
	hint := "Try different keywords, or call find first and pass the chosen song object unchanged"
	if len(failures) > 0 {
		message = fmt.Sprintf("no songs resolved (%d input(s) failed: %s)", len(failures), failures[0].Error)
		if failures[0].Code != "" {
			code = failures[0].Code
		}
		if failures[0].Hint != "" {
			hint = failures[0].Hint
		}
	}
	ae := newActionError(http.StatusUnprocessableEntity, code, message, hint)
	if len(failures) > 0 {
		ae.Details = map[string]any{"items": failures}
	}
	return ae
}

type actionSourcePlan struct {
	allowLocal bool
	localOnly  bool
	online     []string
}

// parseActionSources understands "local", "online" and normal provider ids,
// matching the CLI queue-source semantics.
func parseActionSources(raw []string, localFirst bool) actionSourcePlan {
	plan := actionSourcePlan{}
	if len(raw) == 0 {
		plan.allowLocal = localFirst
		return plan
	}
	requestedLocal, requestedOnline := false, false
	var online []string
	for _, entry := range raw {
		for _, part := range strings.FieldsFunc(entry, func(r rune) bool { return r == ',' }) {
			source := strings.TrimSpace(part)
			if source == "" {
				continue
			}
			switch strings.ToLower(source) {
			case "local":
				requestedLocal = true
			case "online":
				requestedOnline = true
			default:
				online = append(online, source)
			}
		}
	}
	plan.online = online
	plan.allowLocal = requestedLocal
	plan.localOnly = requestedLocal && !requestedOnline && len(online) == 0
	if len(online) > 0 || requestedOnline {
		plan.allowLocal = requestedLocal
	}
	return plan
}

func continueOnError(req *bool) bool {
	if req == nil {
		return true
	}
	return *req
}

func (s *Service) findCollectionByIdentifier(selector string) (Collection, error) {
	selector = strings.TrimSpace(selector)
	if selector == "" {
		return Collection{}, newActionError(http.StatusBadRequest, "invalid_arguments",
			"playlist selector is empty", "Use the playlists endpoint to list valid ids or names")
	}
	collections := s.Store.Collections()
	for _, col := range collections {
		if col.ID == selector {
			if full, ok := s.Store.Collection(col.ID); ok {
				return full, nil
			}
		}
	}
	var matches []Collection
	for _, col := range collections {
		if strings.EqualFold(strings.TrimSpace(col.Name), selector) {
			matches = append(matches, col)
		}
	}
	if len(matches) == 0 {
		return Collection{}, newActionError(http.StatusUnprocessableEntity, "not_found",
			fmt.Sprintf("no playlist with id or name %q", selector),
			"List local playlists first and pass a valid id or unique name")
	}
	if len(matches) > 1 {
		return Collection{}, newActionError(http.StatusUnprocessableEntity, "invalid_arguments",
			fmt.Sprintf("playlist name %q matches %d playlists; pass the id", selector, len(matches)),
			"Pass the playlist id instead of its name")
	}
	full, ok := s.Store.Collection(matches[0].ID)
	if !ok {
		return Collection{}, newActionError(http.StatusUnprocessableEntity, "not_found",
			fmt.Sprintf("playlist %q not found", selector), "List local playlists first")
	}
	return full, nil
}

// normalizeActionPath resolves a local path or "local:" song id to an absolute
// path. It does not require the file to exist so callers can report per-item
// failures instead of failing the whole batch.
func normalizeActionPath(raw string) (string, error) {
	value := strings.TrimSpace(raw)
	value = strings.TrimPrefix(value, "local:")
	if value == "" {
		return "", errors.New("a local path or local: song id is required")
	}
	absolute, err := filepath.Abs(value)
	if err != nil {
		return "", err
	}
	return absolute, nil
}

func (s *Service) localSongForPath(path string) (model.Song, bool) {
	if song, ok := s.Library.SongByPath(path); ok {
		return song, true
	}
	for _, song := range s.Library.Songs("", 0, 0) {
		if song.Extra != nil && song.Extra["path"] == path {
			return song, true
		}
		if song.ID == "local:"+path {
			return song, true
		}
	}
	return model.Song{}, false
}

// trustworthySong returns the first result covering every normalized query
// token in name, artist or album. Ambiguous/mismatched results are rejected
// rather than silently substituted with a live/cover/unrelated track.
func trustworthySong(songs []model.Song, query string) (model.Song, bool) {
	tokens := actionSearchTokens(query)
	if len(tokens) == 0 {
		return model.Song{}, false
	}
	for _, song := range songs {
		haystack := actionNormalizeText(song.Name + " " + song.Artist + " " + song.Album)
		matched := true
		for _, token := range tokens {
			if !strings.Contains(haystack, token) {
				matched = false
				break
			}
		}
		if matched {
			return song, true
		}
	}
	return model.Song{}, false
}

// rankLocalSongs keeps songs whose name, artist and album cover every query
// token, best match first. It mirrors the CLI's queue selection.
func rankLocalSongs(songs []model.Song, query string) []model.Song {
	tokens := actionSearchTokens(query)
	if len(tokens) == 0 {
		return nil
	}
	normalized := actionNormalizeText(query)
	type scored struct {
		song  model.Song
		score int
	}
	matches := make([]scored, 0, 8)
	for _, song := range songs {
		name := actionNormalizeText(song.Name)
		artist := actionNormalizeText(song.Artist)
		album := actionNormalizeText(song.Album)
		haystack := name + " " + artist + " " + album
		score := 0
		matched := true
		for _, token := range tokens {
			if !strings.Contains(haystack, token) {
				matched = false
				break
			}
			switch {
			case token == name:
				score += 12
			case strings.Contains(name, token):
				score += 4
			case token == artist:
				score += 6
			case strings.Contains(artist, token):
				score += 2
			case strings.Contains(album, token):
				score++
			}
		}
		if !matched {
			continue
		}
		if name == normalized {
			score += 20
		}
		if actionNormalizeText(song.Name+" "+song.Artist) == normalized {
			score += 20
		}
		matches = append(matches, scored{song: song, score: score})
	}
	sort.SliceStable(matches, func(i, j int) bool {
		if matches[i].score != matches[j].score {
			return matches[i].score > matches[j].score
		}
		return matches[i].song.Name < matches[j].song.Name
	})
	out := make([]model.Song, len(matches))
	for i, match := range matches {
		out[i] = match.song
	}
	return out
}

func actionSearchTokens(query string) []string {
	fields := strings.FieldsFunc(actionNormalizeText(query), unicode.IsSpace)
	out := make([]string, 0, len(fields))
	for _, field := range fields {
		if field != "" {
			out = append(out, field)
		}
	}
	return out
}

func actionNormalizeText(value string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(value) {
		if actionIsSeparator(r) {
			b.WriteRune(' ')
			continue
		}
		b.WriteRune(r)
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

func actionIsSeparator(r rune) bool {
	switch r {
	case '-', '–', '—', '_', '/', '\\', '|', '·', '•',
		',', '，', '。', '、', '&', '+', ':', '：', ';', '；',
		'(', ')', '[', ']', '{', '}', '（', '）', '【', '】',
		'《', '》', '〈', '〉', '"', '\'', '“', '”', '‘', '’':
		return true
	}
	return unicode.IsSpace(r)
}

func (s *Service) searchTrustworthySong(ctx context.Context, query string, sources []string, quality string, limit int) (model.Song, error) {
	resp := s.Search(ctx, query, "song", sources, limit, quality)
	if len(resp.Results) == 0 {
		return model.Song{}, newActionError(http.StatusUnprocessableEntity, "no_match",
			fmt.Sprintf("no match for %q", query),
			"Try different keywords or call find to inspect candidates")
	}
	song, ok := trustworthySong(resp.Results, query)
	if !ok {
		return model.Song{}, newActionError(http.StatusUnprocessableEntity, "no_trustworthy_match",
			fmt.Sprintf("no trustworthy match for %q: results do not contain all query words; pass the full song object returned by find instead", query),
			"Call find, pick the exact version, then pass the full song object or its source:id ref")
	}
	return song, nil
}

func (s *Service) resolveActionInputs(ctx context.Context, req ActionRequest, opts actionResolveOptions) actionResolveResult {
	if opts.defaultLimit <= 0 {
		opts.defaultLimit = 10
	}
	if opts.defaultQuality == "" {
		opts.defaultQuality = "studio"
	}
	result := actionResolveResult{Songs: make([]model.Song, 0), Items: make([]ActionItem, 0)}
	limit := req.Limit
	if limit <= 0 {
		limit = opts.defaultLimit
	}
	quality := strings.TrimSpace(req.Quality)
	if quality == "" {
		quality = opts.defaultQuality
	}
	plan := parseActionSources(req.Sources, opts.localFirst)
	continueAll := continueOnError(req.ContinueOnErr)
	seen := map[string]bool{}

	addSongs := func(input, kind, code, message, hint string, songs []model.Song) bool {
		s.rememberSongs(songs)
		added := 0
		for _, song := range songs {
			key := song.Source + "\x00" + song.ID
			if strings.TrimSpace(song.Source) != "" && strings.TrimSpace(song.ID) != "" {
				if seen[key] {
					result.Duplicates++
					continue
				}
				seen[key] = true
			}
			result.Songs = append(result.Songs, song)
			added++
		}
		if added == 0 && len(songs) > 0 {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: kind, Status: "skipped", Code: "duplicate",
				Error: "duplicate of an earlier item in this batch", Hint: "Remove duplicate inputs; the first copy was kept",
			})
			return true
		}
		songCopy := songs[0]
		item := ActionItem{Input: input, Kind: kind, Status: "resolved", Song: &songCopy, Ref: SongRef(songCopy), Count: added}
		if len(songs) > 1 {
			item.Song = nil
			item.Ref = ""
		}
		result.Items = append(result.Items, item)
		return true
	}

	// Explicit song objects.
	for _, song := range req.Songs {
		if result.Stopped {
			break
		}
		if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
			item := ActionItem{
				Input: SongRef(song), Kind: "song", Status: "failed", Code: "invalid_arguments",
				Error: "each song needs at least id and source",
				Hint:  "Pass the full song objects returned by find/search unchanged",
			}
			result.Items = append(result.Items, item)
			if !continueAll {
				result.Stopped = true
			}
			continue
		}
		addSongs(SongRef(song), "song", "", "", "", []model.Song{song})
	}

	// Refs remembered from earlier search/discovery/action results.
	for _, raw := range req.Refs {
		if result.Stopped {
			break
		}
		ref := strings.TrimSpace(raw)
		song, ok := s.lookupSongRef(ref)
		if !ok {
			result.Items = append(result.Items, ActionItem{
				Input: ref, Kind: "ref", Status: "failed", Code: "unknown_ref",
				Error: fmt.Sprintf("unknown song ref %q", ref),
				Hint:  "Use a ref from a previous find/search result, or pass the full song object in songs:[...]",
			})
			if !continueAll {
				result.Stopped = true
			}
			continue
		}
		addSongs(ref, "ref", "", "", "", []model.Song{song})
	}

	// Local playlist selector.
	if opts.allowPlaylist && strings.TrimSpace(req.Playlist) != "" && !result.Stopped {
		selector := strings.TrimSpace(req.Playlist)
		collection, err := s.findCollectionByIdentifier(selector)
		if err != nil {
			ae := asActionError(err)
			result.Items = append(result.Items, ActionItem{
				Input: selector, Kind: "playlist", Status: "failed", Code: ae.Code,
				Error: ae.Message, Hint: ae.Hint,
			})
			if !continueAll {
				result.Stopped = true
			}
		} else if len(collection.Songs) == 0 {
			result.Items = append(result.Items, ActionItem{
				Input: selector, Kind: "playlist", Status: "failed", Code: "no_match",
				Error: "playlist has no songs", Hint: "Add local songs to the playlist first",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else {
			addSongs(selector, "playlist", "", "", "", collection.Songs)
		}
	}

	// Chart selector.
	if opts.allowCharts && req.Toplist != nil && !result.Stopped {
		selector := req.Toplist
		input := selector.Source + "/" + selector.ID
		if strings.TrimSpace(selector.Source) == "" || strings.TrimSpace(selector.ID) == "" {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: "toplist", Status: "failed", Code: "invalid_arguments",
				Error: "toplist needs source and id", Hint: "List chart ids from find action=toplists first",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else if songs, err := s.TopListSongs(selector.Source, selector.ID); err != nil {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: "toplist", Status: "failed", Code: "provider_error",
				Error: err.Error(), Hint: "List valid chart ids for this source and retry",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else if len(songs) == 0 {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: "toplist", Status: "failed", Code: "no_match",
				Error: "chart has no songs", Hint: "Choose a different chart",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else {
			addSongs(input, "toplist", "", "", "", songs)
		}
	}

	// Album selector.
	if opts.allowAlbum && req.Album != nil && !result.Stopped {
		selector := req.Album
		input := selector.Source + "/" + selector.ID
		if strings.TrimSpace(selector.Source) == "" || strings.TrimSpace(selector.ID) == "" {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: "album", Status: "failed", Code: "invalid_arguments",
				Error: "album needs source and id", Hint: "Search type=album to list album ids first",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else if detail, err := s.AlbumSongs(selector.Source, selector.ID); err != nil {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: "album", Status: "failed", Code: "provider_error",
				Error: err.Error(), Hint: "Search type=album to list valid album ids",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else if len(detail.Songs) == 0 {
			result.Items = append(result.Items, ActionItem{
				Input: input, Kind: "album", Status: "failed", Code: "no_match",
				Error: "album has no songs", Hint: "Choose a different album",
			})
			if !continueAll {
				result.Stopped = true
			}
		} else {
			addSongs(input, "album", "", "", "", detail.Songs)
		}
	}

	// Queries: single query plus batch queries.
	queries := make([]string, 0)
	if q := strings.TrimSpace(req.Query); q != "" {
		queries = append(queries, q)
	}
	seenQueries := map[string]bool{}
	for _, q := range queries {
		seenQueries[q] = true
	}
	for _, raw := range req.Queries {
		if q := strings.TrimSpace(raw); q != "" && !seenQueries[q] {
			seenQueries[q] = true
			queries = append(queries, q)
		}
	}
	for _, query := range queries {
		if result.Stopped {
			break
		}
		var song model.Song
		var err error
		if plan.allowLocal {
			if local, ok := s.findLocalSong(query); ok {
				song = local
			} else if plan.localOnly {
				err = newActionError(http.StatusUnprocessableEntity, "no_local_match",
					fmt.Sprintf("no local match for %q", query),
					"A regular playlist only holds local music; download the song first or pass local songs")
			}
		}
		if err == nil && strings.TrimSpace(song.ID) == "" {
			if plan.localOnly {
				if err == nil {
					err = newActionError(http.StatusUnprocessableEntity, "no_local_match",
						fmt.Sprintf("no local match for %q", query),
						"A regular playlist only holds local music; download the song first or pass local songs")
				}
			} else {
				song, err = s.searchTrustworthySong(ctx, query, plan.online, quality, limit)
			}
		}
		if err != nil {
			ae := asActionError(err)
			result.Items = append(result.Items, ActionItem{
				Input: query, Kind: "query", Status: "failed", Code: ae.Code,
				Error: ae.Message, Hint: ae.Hint,
			})
			if !continueAll {
				result.Stopped = true
			}
			continue
		}
		addSongs(query, "query", "", "", "", []model.Song{song})
	}
	return result
}

func (s *Service) lookupSongRef(ref string) (model.Song, bool) {
	ref = strings.TrimSpace(ref)
	if ref == "" {
		return model.Song{}, false
	}
	if s.Refs != nil {
		if song, ok := s.Refs.Get(ref); ok {
			return song, true
		}
	}
	return model.Song{}, false
}

func (s *Service) findLocalSong(query string) (model.Song, bool) {
	if s.Library == nil {
		return model.Song{}, false
	}
	ranked := rankLocalSongs(s.Library.Songs("", 0, 0), query)
	if len(ranked) == 0 {
		return model.Song{}, false
	}
	return ranked[0], true
}

func asActionError(err error) *ActionError {
	var ae *ActionError
	if errors.As(err, &ae) {
		return ae
	}
	return newActionError(http.StatusInternalServerError, "tool_error", err.Error(), "")
}

// ActionQueueState is the queue/player summary returned by play and used to
// confirm that a queued command was applied.
type ActionQueueState struct {
	Available     bool         `json:"available"`
	Playing       bool         `json:"playing"`
	Index         int          `json:"index"`
	Loop          string       `json:"loop"`
	Shuffle       bool         `json:"shuffle"`
	QueueLength   int          `json:"queueLength"`
	Queue         []model.Song `json:"queue"`
	Song          *model.Song  `json:"song,omitempty"`
	LastCommandID int64        `json:"lastCommandId"`
}

func (s *Service) actionQueueState() ActionQueueState {
	snapshot := s.Player.Snapshot()
	queue := snapshot.Queue
	if queue == nil {
		queue = []model.Song{}
	}
	return ActionQueueState{
		Available:     snapshot.Available,
		Playing:       snapshot.Playing,
		Index:         snapshot.Index,
		Loop:          snapshot.Loop,
		Shuffle:       snapshot.Shuffle,
		QueueLength:   len(queue),
		Queue:         queue,
		Song:          snapshot.Song,
		LastCommandID: snapshot.LastCommandID,
	}
}

func (s *Service) waitQueueApplied(ctx context.Context, commandID int64, timeout time.Duration) (ActionQueueState, bool) {
	if timeout <= 0 {
		timeout = 3 * time.Second
	}
	deadline := time.Now().Add(timeout)
	for {
		state := s.actionQueueState()
		if state.LastCommandID >= commandID {
			return state, true
		}
		if time.Now().After(deadline) {
			return state, false
		}
		select {
		case <-ctx.Done():
			return state, false
		case <-time.After(80 * time.Millisecond):
		}
	}
}
