package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
	"github.com/interset-wq/soundisle/backend/internal/corepath"
)

// toolError is the structured error shape returned to MCP clients. The raw
// error text stays readable, while code/hint/nextAction tell an agent what to
// do next without guessing.
type toolError struct {
	Code       string
	Message    string
	Hint       string
	NextAction string
	Details    any
}

func (e *toolError) Error() string { return e.Message }

func newToolError(code, message, hint string) error {
	return &toolError{Code: code, Message: message, Hint: hint, NextAction: hint}
}

func withDetails(err error, details any) error {
	var te *toolError
	if errors.As(err, &te) {
		copy := *te
		copy.Details = details
		return &copy
	}
	return &toolError{Code: "tool_error", Message: err.Error(), Details: details}
}

func mcpToolError(err error) map[string]any {
	var te *toolError
	payload := map[string]any{}
	if errors.As(err, &te) {
		payload["code"] = te.Code
		payload["message"] = te.Message
		if te.Hint != "" {
			payload["hint"] = te.Hint
		}
		if te.NextAction != "" {
			payload["nextAction"] = te.NextAction
		}
	} else {
		payload["code"] = "tool_error"
		payload["message"] = err.Error()
	}
	out := map[string]any{"error": payload}
	if te != nil && te.Details != nil {
		out["details"] = te.Details
	}
	return out
}

// ---------------------------------------------------------------------------
// Refs. A ref is source:id; every song that passes through this MCP server is
// remembered so a later call can use refs:[...] instead of carrying a whole
// song object. The original fields stay untouched in all responses.

func songRef(song model.Song) string {
	if strings.TrimSpace(song.Source) == "" || strings.TrimSpace(song.ID) == "" {
		return ""
	}
	return song.Source + ":" + song.ID
}

func (s *mcpServer) rememberSongs(songs []model.Song) {
	if s.refs == nil {
		s.refs = map[string]model.Song{}
	}
	for _, song := range songs {
		if ref := songRef(song); ref != "" {
			s.refs[ref] = song
		}
	}
}

func (s *mcpServer) resolveRef(ref string) (model.Song, error) {
	ref = strings.TrimSpace(ref)
	if ref == "" {
		return model.Song{}, newToolError("invalid_arguments", "ref cannot be empty", "Pass refs in source:id form, or songs as full objects")
	}
	if s.refs != nil {
		if song, ok := s.refs[ref]; ok {
			return song, nil
		}
	}
	return model.Song{}, newToolError("unknown_ref",
		fmt.Sprintf("unknown song ref %q", ref),
		"Use a ref from a previous find result, or pass the full song object in songs:[...]")
}

// decodeSongList accepts []JSON / single JSON song without rejecting an empty
// array the way the legacy decodeSongs helper does.
func decodeSongList(raw any) ([]model.Song, error) {
	if raw == nil {
		return nil, nil
	}
	payload, err := json.Marshal(raw)
	if err != nil {
		return nil, err
	}
	trimmed := strings.TrimSpace(string(payload))
	if strings.HasPrefix(trimmed, "[") {
		var songs []model.Song
		if err := json.Unmarshal(payload, &songs); err != nil {
			return nil, newToolError("invalid_arguments", "invalid songs array: "+err.Error(), "Pass the song objects returned by find unchanged")
		}
		for _, song := range songs {
			if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
				return nil, newToolError("invalid_arguments", "each song needs at least id and source", "Pass the full song objects returned by find unchanged")
			}
		}
		return songs, nil
	}
	var song model.Song
	if err := json.Unmarshal(payload, &song); err != nil {
		return nil, newToolError("invalid_arguments", "invalid song object: "+err.Error(), "Pass a song object returned by find unchanged")
	}
	if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
		return nil, newToolError("invalid_arguments", "song needs at least id and source", "Pass a song object returned by find unchanged")
	}
	return []model.Song{song}, nil
}

// ---------------------------------------------------------------------------
// Batch input resolution shared by play/download/player/playlists/system.

type batchItem struct {
	Input  string      `json:"input,omitempty"`
	Kind   string      `json:"kind,omitempty"`
	Status string      `json:"status"`
	Song   *model.Song `json:"song,omitempty"`
	Count  int         `json:"count,omitempty"`
	Error  string      `json:"error,omitempty"`
	Hint   string      `json:"hint,omitempty"`
}

type batchResolveOptions struct {
	localFirst      bool
	localOnly       bool
	defaultLimit    int
	defaultQuality  string
	includeCharts   bool
	includePlaylist bool
}

type batchResolved struct {
	Songs []model.Song
	Items []batchItem
}

func (r batchResolved) failedItems() []batchItem {
	out := make([]batchItem, 0)
	for _, item := range r.Items {
		if item.Status == "failed" {
			out = append(out, item)
		}
	}
	return out
}

func batchSummary(r batchResolved) map[string]any {
	failed := len(r.failedItems())
	return map[string]any{
		"requested": len(r.Items),
		"resolved":  len(r.Songs),
		"songs":     len(r.Songs),
		"failed":    failed,
	}
}

func noSongsError(r batchResolved) error {
	failures := r.failedItems()
	hint := "Try different keywords, or call find first and pass the chosen song object unchanged"
	if len(failures) > 0 && failures[0].Hint != "" {
		hint = failures[0].Hint
	}
	message := "no songs resolved"
	if len(failures) > 0 {
		message = fmt.Sprintf("no songs resolved (%d input(s) failed: %s)", len(failures), failures[0].Error)
	}
	err := &toolError{
		Code:       "no_match",
		Message:    message,
		Hint:       hint,
		NextAction: hint,
	}
	if len(failures) > 0 {
		err.Details = map[string]any{"items": failures}
	}
	return err
}

func mapArg(args map[string]any, key string) map[string]any {
	if args == nil {
		return nil
	}
	raw, ok := args[key]
	if !ok || raw == nil {
		return nil
	}
	switch value := raw.(type) {
	case map[string]any:
		return value
	case map[string]string:
		out := make(map[string]any, len(value))
		for k, v := range value {
			out[k] = v
		}
		return out
	}
	return nil
}

func (s *mcpServer) resolveBatchInputs(ctx context.Context, args map[string]any, opts batchResolveOptions) (batchResolved, error) {
	if opts.defaultLimit <= 0 {
		opts.defaultLimit = 10
	}
	if opts.defaultQuality == "" {
		opts.defaultQuality = "studio"
	}
	result := batchResolved{
		Songs: make([]model.Song, 0),
		Items: make([]batchItem, 0),
	}
	sources := stringListArg(args, "sources", "source")
	limit := intArg(args, "limit", opts.defaultLimit)
	if limit <= 0 {
		limit = opts.defaultLimit
	}
	quality := firstNonEmpty(stringArg(args, "quality"), opts.defaultQuality)

	// Explicit songs.
	if raw, ok := args["songs"]; ok && raw != nil {
		songs, err := decodeSongList(raw)
		if err != nil {
			return result, err
		}
		s.rememberSongs(songs)
		for i := range songs {
			song := songs[i]
			result.Songs = append(result.Songs, song)
			result.Items = append(result.Items, batchItem{
				Input: songRef(song), Kind: "song", Status: "resolved", Song: &song,
			})
		}
	}

	// Refs returned by earlier find calls.
	for _, ref := range stringListArg(args, "refs", "ref") {
		song, err := s.resolveRef(ref)
		if err != nil {
			item := batchItem{Input: ref, Kind: "ref", Status: "failed", Error: err.Error()}
			var te *toolError
			if errors.As(err, &te) {
				item.Hint = te.Hint
			}
			result.Items = append(result.Items, item)
			continue
		}
		result.Songs = append(result.Songs, song)
		result.Items = append(result.Items, batchItem{
			Input: ref, Kind: "ref", Status: "resolved", Song: &song,
		})
	}

	// Local playlist selector.
	if selector := strings.TrimSpace(stringArg(args, "playlist")); selector != "" {
		collection, err := findCollection(ctx, s.api, selector)
		if err != nil {
			result.Items = append(result.Items, batchItem{
				Input: selector, Kind: "playlist", Status: "failed", Error: err.Error(),
				Hint: "Use playlists action=list to get a valid playlist id or name",
			})
		} else if len(collection.Songs) == 0 {
			result.Items = append(result.Items, batchItem{
				Input: selector, Kind: "playlist", Status: "failed", Error: "playlist has no songs",
				Hint: "Add local songs to the playlist first",
			})
		} else {
			s.rememberSongs(collection.Songs)
			result.Songs = append(result.Songs, collection.Songs...)
			result.Items = append(result.Items, batchItem{
				Input: selector, Kind: "playlist", Status: "resolved", Count: len(collection.Songs),
			})
		}
	}

	// Chart selector.
	if chart := mapArg(args, "toplist"); chart != nil {
		source := strings.TrimSpace(stringArg(chart, "source"))
		id := strings.TrimSpace(stringArg(chart, "id"))
		if source == "" || id == "" {
			result.Items = append(result.Items, batchItem{
				Input: fmt.Sprintf("%s/%s", source, id), Kind: "toplist", Status: "failed",
				Error: "toplist needs source and id", Hint: "Call find action=toplists to list chart ids",
			})
		} else if songs, err := s.api.TopListSongs(ctx, source, id); err != nil {
			result.Items = append(result.Items, batchItem{
				Input: source + "/" + id, Kind: "toplist", Status: "failed", Error: err.Error(),
				Hint: "Call find action=toplists to list valid chart ids for this source",
			})
		} else if len(songs) == 0 {
			result.Items = append(result.Items, batchItem{
				Input: source + "/" + id, Kind: "toplist", Status: "failed", Error: "chart has no songs",
			})
		} else {
			s.rememberSongs(songs)
			result.Songs = append(result.Songs, songs...)
			result.Items = append(result.Items, batchItem{
				Input: source + "/" + id, Kind: "toplist", Status: "resolved", Count: len(songs),
			})
		}
	}

	// Album selector.
	if album := mapArg(args, "album"); album != nil {
		source := strings.TrimSpace(stringArg(album, "source"))
		id := strings.TrimSpace(stringArg(album, "id"))
		if source == "" || id == "" {
			result.Items = append(result.Items, batchItem{
				Input: fmt.Sprintf("%s/%s", source, id), Kind: "album", Status: "failed",
				Error: "album needs source and id", Hint: "Use find action=search type=album to list album ids",
			})
		} else if songs, err := s.api.AlbumSongs(ctx, source, id); err != nil {
			result.Items = append(result.Items, batchItem{
				Input: source + "/" + id, Kind: "album", Status: "failed", Error: err.Error(),
				Hint: "Use find action=search type=album to list valid album ids",
			})
		} else if len(songs) == 0 {
			result.Items = append(result.Items, batchItem{
				Input: source + "/" + id, Kind: "album", Status: "failed", Error: "album has no songs",
			})
		} else {
			s.rememberSongs(songs)
			result.Songs = append(result.Songs, songs...)
			result.Items = append(result.Items, batchItem{
				Input: source + "/" + id, Kind: "album", Status: "resolved", Count: len(songs),
			})
		}
	}

	// Queries: single query plus batch queries.
	queries := make([]string, 0)
	if q := strings.TrimSpace(stringArg(args, "query")); q != "" {
		queries = append(queries, q)
	}
	seenQueries := map[string]bool{}
	for _, q := range queries {
		seenQueries[q] = true
	}
	for _, q := range stringListArg(args, "queries") {
		if trimmed := strings.TrimSpace(q); trimmed != "" && !seenQueries[trimmed] {
			seenQueries[trimmed] = true
			queries = append(queries, trimmed)
		}
	}

	for _, query := range queries {
		var song model.Song
		var err error
		switch {
		case opts.localOnly:
			var ok bool
			song, ok, err = findLocalSong(ctx, s.api, query)
			if err == nil && !ok {
				err = newToolError("no_local_match",
					fmt.Sprintf("no local match for %q", query),
					"A regular playlist only holds local music; download the song first or pass local songs")
			}
		case opts.localFirst:
			song, err = resolveQueueSong(ctx, s.api, query, sources, quality, limit)
		default:
			song, err = s.searchTrustworthySong(ctx, query, sources, quality, limit)
		}
		if err != nil {
			item := batchItem{Input: query, Kind: "query", Status: "failed", Error: err.Error()}
			var te *toolError
			if errors.As(err, &te) {
				item.Hint = te.Hint
			} else {
				item.Hint = "Call find first to inspect candidates, or pass the full song object"
			}
			result.Items = append(result.Items, item)
			continue
		}
		s.rememberSongs([]model.Song{song})
		result.Songs = append(result.Songs, song)
		copy := song
		result.Items = append(result.Items, batchItem{
			Input: query, Kind: "query", Status: "resolved", Song: &copy,
		})
	}

	return result, nil
}

func (s *mcpServer) searchTrustworthySong(ctx context.Context, query string, sources []string, quality string, limit int) (model.Song, error) {
	resp, err := s.api.Search(ctx, query, sources, "song", limit, quality)
	if err != nil {
		return model.Song{}, err
	}
	if len(resp.Results) == 0 {
		return model.Song{}, newToolError("no_match", fmt.Sprintf("no match for %q", query),
			"Try different keywords or call find to inspect candidates")
	}
	song, ok := trustworthySong(resp.Results, query)
	if !ok {
		return model.Song{}, newToolError("no_trustworthy_match",
			fmt.Sprintf("no trustworthy match for %q: results do not contain all query words; pass the full song object returned by find instead", query),
			"Call find, pick the exact version, then pass the full song object or its source:id ref")
	}
	return song, nil
}

// ---------------------------------------------------------------------------
// find — read-only search + discovery, batch queries supported.

func (s *mcpServer) findTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "action")), "search"))
	switch action {
	case "search":
		queries := make([]string, 0)
		if q := strings.TrimSpace(stringArg(args, "query")); q != "" {
			queries = append(queries, q)
		}
		seen := map[string]bool{}
		for _, q := range queries {
			seen[q] = true
		}
		for _, q := range stringListArg(args, "queries") {
			if trimmed := strings.TrimSpace(q); trimmed != "" && !seen[trimmed] {
				seen[trimmed] = true
				queries = append(queries, trimmed)
			}
		}
		if len(queries) == 0 {
			return nil, newToolError("invalid_arguments", "query or queries is required", "Pass query:\"...\" or queries:[\"...\", \"...\"]")
		}
		sources := stringListArg(args, "sources", "source")
		typ := firstNonEmpty(stringArg(args, "type"), "song")
		limit := intArg(args, "limit", 20)
		quality := stringArg(args, "quality")
		if len(queries) == 1 {
			resp, err := s.api.Search(ctx, queries[0], sources, typ, limit, quality)
			if err != nil {
				return nil, err
			}
			s.rememberSongs(resp.Results)
			for _, group := range resp.Groups {
				s.rememberSongs(group.Songs)
			}
			return resp, nil
		}
		items := make([]map[string]any, 0, len(queries))
		failed := 0
		for _, query := range queries {
			resp, err := s.api.Search(ctx, query, sources, typ, limit, quality)
			if err != nil {
				failed++
				items = append(items, map[string]any{
					"query": query, "status": "failed", "error": err.Error(),
				})
				continue
			}
			s.rememberSongs(resp.Results)
			for _, group := range resp.Groups {
				s.rememberSongs(group.Songs)
			}
			items = append(items, map[string]any{
				"query": query, "status": "resolved", "result": resp,
			})
		}
		return map[string]any{
			"summary": map[string]any{"queries": len(queries), "failed": failed},
			"items":   items,
		}, nil

	case "toplists", "charts":
		groups, err := s.api.TopLists(ctx, stringListArg(args, "sources", "source"))
		if err != nil {
			return nil, err
		}
		return map[string]any{"groups": groups}, nil
	case "toplist_songs":
		source := strings.TrimSpace(stringArg(args, "source"))
		id := strings.TrimSpace(stringArg(args, "id"))
		if source == "" || id == "" {
			return nil, newToolError("invalid_arguments", "source and id are required for toplist_songs", "Call find action=toplists first")
		}
		songs, err := s.api.TopListSongs(ctx, source, id)
		if err != nil {
			return nil, err
		}
		s.rememberSongs(songs)
		return map[string]any{"songs": songs, "total": len(songs)}, nil
	case "recommend", "recommendations":
		playlists, err := s.api.Recommend(ctx, firstNonEmpty(stringArg(args, "source"), "netease"))
		if err != nil {
			return nil, err
		}
		return map[string]any{"playlists": playlists, "total": len(playlists)}, nil
	case "categories":
		groups, err := s.api.Categories(ctx, stringListArg(args, "sources", "source"))
		if err != nil {
			return nil, err
		}
		return map[string]any{"groups": groups}, nil
	case "category":
		source := strings.TrimSpace(stringArg(args, "source"))
		if source == "" {
			return nil, newToolError("invalid_arguments", "source is required for category", "Call find action=categories first")
		}
		playlists, err := s.api.CategoryPlaylists(ctx, source, stringArg(args, "id"),
			intArg(args, "page", 0), intArg(args, "limit", 0))
		if err != nil {
			return nil, err
		}
		return map[string]any{"playlists": playlists, "total": len(playlists)}, nil
	case "hot", "hotsongs":
		songs, err := s.api.HotSongs(ctx, stringArg(args, "source"), intArg(args, "limit", 0))
		if err != nil {
			return nil, err
		}
		s.rememberSongs(songs)
		return map[string]any{"songs": songs}, nil
	case "user_playlists":
		playlists, err := s.api.UserPlaylists(ctx, stringArg(args, "source"))
		if err != nil {
			return nil, err
		}
		return map[string]any{"playlists": playlists}, nil
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown find action %q", action),
			"Use search, toplists, toplist_songs, recommend, categories, category, hot or user_playlists")
	}
}

// ---------------------------------------------------------------------------
// play — resolve + queue + start in one call.

func (s *mcpServer) playTool(ctx context.Context, args map[string]any) (any, error) {
	resolved, err := s.resolveBatchInputs(ctx, args, batchResolveOptions{
		localFirst: true, defaultLimit: 10, defaultQuality: "studio",
	})
	if err != nil {
		return nil, err
	}
	if len(resolved.Songs) == 0 {
		return nil, noSongsError(resolved)
	}
	mode := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "mode")), "replace"))
	var command coreapi.PlayerCommand
	switch mode {
	case "replace":
		start := intArg(args, "startIndex", 0)
		if start < 0 {
			return nil, newToolError("invalid_arguments", "startIndex must be zero or greater", "Use a zero-based song position")
		}
		command, err = s.api.QueueCommand(ctx, "queue_replace", resolved.Songs, &start, stringArg(args, "loop"))
	case "append", "add":
		command, err = s.api.QueueCommand(ctx, "queue_append", resolved.Songs, nil, "")
	case "insert":
		index := intArg(args, "index", -1)
		command, err = s.api.QueueCommand(ctx, "queue_insert", resolved.Songs, &index, "")
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown play mode %q", mode), "Use replace, append or insert")
	}
	if err != nil {
		return nil, err
	}
	state, applied := s.api.WaitQueueApplied(ctx, command.ID, 3*time.Second)
	summary := batchSummary(resolved)
	summary["commandId"] = command.ID
	summary["action"] = command.Action
	summary["applied"] = applied
	out := map[string]any{
		"summary": summary,
		"items":   resolved.Items,
		"command": command,
		"applied": applied,
	}
	if applied {
		out["queue"] = state
	}
	return out, nil
}

// ---------------------------------------------------------------------------
// download — batch-first download with optional wait and per-item outcomes.

func (s *mcpServer) downloadTool(ctx context.Context, args map[string]any) (any, error) {
	resolved, err := s.resolveBatchInputs(ctx, args, batchResolveOptions{
		localFirst: false, defaultLimit: 10, defaultQuality: "studio",
	})
	if err != nil {
		return nil, err
	}
	if len(resolved.Songs) == 0 {
		return nil, noSongsError(resolved)
	}
	queued, err := s.api.Download(ctx, resolved.Songs, DownloadOptions{
		MinBitrate:     intArg(args, "minBitrate", 0),
		PreferLossless: boolArg(args, "preferLossless", false),
	})
	if err != nil {
		return nil, err
	}
	tasks := queued.Tasks
	timedOut := false
	if boolArg(args, "wait", false) && len(tasks) > 0 {
		ids := make([]string, 0, len(tasks))
		for _, task := range tasks {
			ids = append(ids, task.ID)
		}
		final, waitErr := s.api.Wait(ctx, ids, intArg(args, "timeoutSeconds", 180), nil)
		if waitErr == errTimeout {
			timedOut = true
		} else if waitErr != nil {
			return nil, waitErr
		} else {
			wanted := make(map[string]bool, len(ids))
			for _, id := range ids {
				wanted[id] = true
			}
			filtered := make([]coreapi.DownloadTask, 0, len(ids))
			for _, task := range final.Tasks {
				if wanted[task.ID] {
					filtered = append(filtered, task)
				}
			}
			tasks = filtered
			if len(tasks) == 0 {
				tasks = queued.Tasks
			}
		}
	}
	summary := batchSummary(resolved)
	summary["queued"] = len(queued.Tasks)
	summary["skipped"] = queued.Skipped
	summary["needsMetadata"] = queued.NeedsMetadata
	summary["timedOut"] = timedOut
	done := 0
	failedTasks := 0
	for _, task := range tasks {
		switch task.Status {
		case "done":
			done++
		case "failed", "canceled":
			failedTasks++
		}
	}
	summary["done"] = done
	summary["failedTasks"] = failedTasks
	return map[string]any{
		"summary":  summary,
		"items":    resolved.Items,
		"tasks":    tasks,
		"timedOut": timedOut,
	}, nil
}

// ---------------------------------------------------------------------------
// playlists — local collections + imports/exports.

func (s *mcpServer) playlistsMcpTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "action")), "list"))
	id := strings.TrimSpace(stringArg(args, "id"))
	requireID := func() error {
		if id == "" {
			return newToolError("invalid_arguments", "id is required", "Call playlists action=list to get playlist ids")
		}
		return nil
	}
	switch action {
	case "list", "ls":
		collections, err := s.api.Collections(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"collections": collections}, nil
	case "show", "get":
		if err := requireID(); err != nil {
			return nil, err
		}
		return s.api.Collection(ctx, id)
	case "create":
		name := strings.TrimSpace(stringArg(args, "name"))
		if name == "" {
			return nil, newToolError("invalid_arguments", "name is required", "Pass name:\"playlist name\"")
		}
		return s.api.CreateCollection(ctx, name)
	case "rename":
		if err := requireID(); err != nil {
			return nil, err
		}
		name := strings.TrimSpace(stringArg(args, "name"))
		if name == "" {
			return nil, newToolError("invalid_arguments", "name is required", "Pass the new playlist name")
		}
		return s.api.RenameCollection(ctx, id, name)
	case "delete", "rm":
		if err := requireID(); err != nil {
			return nil, err
		}
		if !boolArg(args, "confirm", false) {
			return nil, newToolError("confirm_required",
				"deleting a playlist requires explicit confirmation",
				"Show the playlist id/name to the user; retry with confirm:true only after the user agrees")
		}
		if err := s.api.DeleteCollection(ctx, id); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "id": id}, nil
	case "add":
		if err := requireID(); err != nil {
			return nil, err
		}
		collection, err := s.api.Collection(ctx, id)
		if err != nil {
			return nil, err
		}
		localOnly := !collection.IsFav
		resolved, err := s.resolveBatchInputs(ctx, args, batchResolveOptions{
			localFirst: true, localOnly: localOnly, defaultLimit: 10, defaultQuality: "studio",
		})
		if err != nil {
			return nil, err
		}
		if len(resolved.Songs) == 0 {
			err := noSongsError(resolved)
			if localOnly {
				var te *toolError
				if errors.As(err, &te) {
					copy := *te
					copy.Message += " (a regular playlist only accepts local music; download it first)"
					return nil, &copy
				}
			}
			return nil, err
		}
		updated, err := s.api.AddCollectionSongs(ctx, id, resolved.Songs)
		if err != nil {
			return nil, err
		}
		return map[string]any{
			"summary":    batchSummary(resolved),
			"items":      resolved.Items,
			"collection": updated,
		}, nil
	case "remove_song":
		if err := requireID(); err != nil {
			return nil, err
		}
		songID := strings.TrimSpace(firstNonEmpty(stringArg(args, "songId"), stringArg(args, "songID")))
		if songID == "" {
			return nil, newToolError("invalid_arguments", "songId is required", "Call playlists action=show id=... to inspect song ids")
		}
		source := strings.TrimSpace(firstNonEmpty(stringArg(args, "source"), firstListArg(args, "sources")))
		if source == "" {
			resolved, err := lookupSongSource(ctx, s.api, id, songID)
			if err != nil {
				return nil, err
			}
			source = resolved
		}
		return s.api.RemoveCollectionSong(ctx, id, source, songID)
	case "import_list":
		return s.importListTool(ctx, args)
	case "import_m3u":
		return s.importM3UTool(ctx, args)
	case "export_m3u":
		return s.playlistsExportM3U(ctx, args)
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown playlists action %q", action),
			"Use list, show, create, rename, delete, add, remove_song, import_list, import_m3u or export_m3u")
	}
}

func (s *mcpServer) playlistsExportM3U(ctx context.Context, args map[string]any) (any, error) {
	collection := stringArg(args, "collection")
	fromQueue := boolArg(args, "queue", false)
	rawSongs, hasSongs := args["songs"]
	name := stringArg(args, "name")
	var songs []model.Song
	chosen := 0
	if collection != "" {
		chosen++
		col, err := findCollection(ctx, s.api, collection)
		if err != nil {
			return nil, err
		}
		songs = col.Songs
		if name == "" {
			name = col.Name
		}
	}
	if fromQueue {
		chosen++
		state, err := s.api.Queue(ctx)
		if err != nil {
			return nil, err
		}
		songs = state.Queue
		if name == "" {
			name = "播放队列"
		}
	}
	if hasSongs && rawSongs != nil {
		decoded, err := decodeSongList(rawSongs)
		if err != nil {
			return nil, err
		}
		if len(decoded) > 0 {
			chosen++
			songs = decoded
		}
	}
	if chosen != 1 {
		return nil, newToolError("invalid_arguments",
			"exactly one of collection, queue or songs is required",
			"Pass collection:\"id\" / queue:true / songs:[...]")
	}
	if len(songs) == 0 {
		return nil, newToolError("invalid_arguments", "the chosen source has no songs", "Choose a playlist or song list with at least one song")
	}
	if name == "" {
		name = "歌单"
	}
	out, err := s.api.ExportM3U(ctx, name, songs)
	if err != nil {
		return nil, err
	}
	return map[string]any{
		"path": out.Path, "dir": out.Dir, "written": out.Written, "skipped": out.Skipped,
	}, nil
}

// ---------------------------------------------------------------------------
// library — local list/scan/edit/cleanup.

func (s *mcpServer) libraryMcpTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "action")), "list"))
	switch action {
	case "list", "search":
		return s.api.Library(ctx, stringArg(args, "query"),
			intArg(args, "offset", 0), intArg(args, "limit", 50))
	case "scan", "rescan":
		return s.api.ScanLibrary(ctx)
	case "meta", "edit":
		return s.libraryEditTool(ctx, args)
	case "complete", "assets":
		paths := stringListArg(args, "paths")
		single := strings.TrimSpace(firstNonEmpty(stringArg(args, "path"), stringArg(args, "songId"), stringArg(args, "songID")))
		if len(paths) == 0 {
			if single == "" {
				return nil, newToolError("invalid_arguments", "path or paths is required", "Pass path:\"...\" or paths:[\"...\"] from library list")
			}
			child := copyArgs(args)
			child["action"] = "complete"
			child["path"] = single
			return s.libraryEditTool(ctx, child)
		}
		items := make([]map[string]any, 0, len(paths))
		done, failed := 0, 0
		for _, path := range paths {
			child := copyArgs(args)
			child["action"] = "complete"
			child["path"] = path
			delete(child, "paths")
			result, err := s.libraryEditTool(ctx, child)
			if err != nil {
				failed++
				items = append(items, map[string]any{"path": path, "status": "failed", "error": err.Error()})
				continue
			}
			done++
			item := map[string]any{"path": path, "status": "resolved"}
			for key, value := range result.(map[string]any) {
				item[key] = value
			}
			items = append(items, item)
		}
		return map[string]any{
			"summary": map[string]any{"requested": len(paths), "done": done, "failed": failed},
			"items":   items,
		}, nil
	case "duplicates":
		return s.api.LibraryDuplicates(ctx)
	case "dedupe", "deduplicate":
		return s.api.LibraryDedupe(ctx, boolArg(args, "apply", false))
	case "trash", "quarantine":
		paths := stringListArg(args, "paths", "path")
		if len(paths) == 0 {
			return nil, newToolError("invalid_arguments", "paths is required for trash", "Pass paths from library list or the local: song id")
		}
		return s.api.LibraryTrash(ctx, paths, boolArg(args, "apply", false))
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown library action %q", action),
			"Use list, scan, meta, complete, duplicates, dedupe or trash")
	}
}

func copyArgs(args map[string]any) map[string]any {
	out := make(map[string]any, len(args)+2)
	for key, value := range args {
		out[key] = value
	}
	return out
}

// ---------------------------------------------------------------------------
// player — transport + queue edits through the brokered player commands.

func (s *mcpServer) playerMcpTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "action")), "status"))
	switch action {
	case "status":
		return s.api.PlayerState(ctx)
	case "queue", "queue_status":
		return s.api.Queue(ctx)
	case "play", "pause", "toggle", "next", "previous", "stop", "seek", "volume":
		if action == "prev" {
			action = "previous"
		}
		var position, volume *float64
		if value, ok := numberArg(args, "position"); ok {
			if value < 0 {
				return nil, newToolError("invalid_arguments", "position must be zero or greater", "Pass seek seconds")
			}
			position = &value
		}
		if percent, ok := numberArg(args, "volumePercent"); ok {
			if percent < 0 || percent > 100 {
				return nil, newToolError("invalid_arguments", "volumePercent must be between 0 and 100", "Pass 0-100")
			}
			level := percent / 100
			volume = &level
		}
		return s.api.PlayerCommand(ctx, action, position, volume)
	}

	var command coreapi.PlayerCommand
	var err error
	var resolved batchResolved
	hasSongs := false
	switch action {
	case "replace", "append", "insert", "set":
		resolved, err = s.resolveBatchInputs(ctx, args, batchResolveOptions{
			localFirst: true, defaultLimit: 10, defaultQuality: "studio",
		})
		if err != nil {
			return nil, err
		}
		if len(resolved.Songs) == 0 {
			return nil, noSongsError(resolved)
		}
		hasSongs = true
		switch action {
		case "replace":
			start := intArg(args, "startIndex", 0)
			if start < 0 {
				return nil, newToolError("invalid_arguments", "startIndex must be zero or greater", "Use a zero-based song position")
			}
			command, err = s.api.QueueCommand(ctx, "queue_replace", resolved.Songs, &start, stringArg(args, "loop"))
		case "append":
			command, err = s.api.QueueCommand(ctx, "queue_append", resolved.Songs, nil, "")
		case "insert":
			index := intArg(args, "index", -1)
			command, err = s.api.QueueCommand(ctx, "queue_insert", resolved.Songs, &index, "")
		case "set":
			if _, present := args["index"]; !present || intArg(args, "index", -1) < 0 {
				return nil, newToolError("invalid_arguments", "index is required and must be zero or greater for set", "Pass index:<zero-based position>")
			}
			if len(resolved.Songs) != 1 {
				return nil, newToolError("invalid_arguments", fmt.Sprintf("set replaces one entry, got %d songs", len(resolved.Songs)), "Pass exactly one song/query")
			}
			index := intArg(args, "index", -1)
			command, err = s.api.QueueEdit(ctx, QueueEditRequest{Action: "queue_set", Songs: resolved.Songs, Index: &index})
		}
	case "remove":
		indices := intListArg(args, "indices")
		if len(indices) == 0 {
			if _, present := args["index"]; !present || intArg(args, "index", -1) < 0 {
				return nil, newToolError("invalid_arguments", "index or indices is required for remove", "Queue indices are zero-based")
			}
			indices = []int{intArg(args, "index", -1)}
		}
		if len(indices) == 1 {
			index := indices[0]
			command, err = s.api.QueueCommand(ctx, "queue_remove", nil, &index, "")
		} else {
			command, err = s.api.QueueEdit(ctx, QueueEditRequest{Action: "queue_remove", Indices: indices})
		}
	case "jump", "goto":
		if _, present := args["index"]; !present || intArg(args, "index", -1) < 0 {
			return nil, newToolError("invalid_arguments", "index is required for jump", "Queue indices are zero-based")
		}
		index := intArg(args, "index", -1)
		command, err = s.api.QueueCommand(ctx, "queue_jump", nil, &index, "")
	case "shuffle":
		enabled := true
		if _, present := args["enabled"]; present {
			enabled = boolArg(args, "enabled", true)
		} else {
			state, queueErr := s.api.Queue(ctx)
			if queueErr != nil {
				return nil, queueErr
			}
			enabled = !state.Shuffle
		}
		command, err = s.api.QueueShuffle(ctx, enabled)
	case "clear":
		index := -1
		command, err = s.api.QueueCommand(ctx, "queue_replace", []model.Song{}, &index, "")
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown player action %q", action),
			"Use status, queue, play/pause/next/previous/stop/seek/volume or replace/append/insert/set/remove/jump/shuffle/clear")
	}
	if err != nil {
		return nil, err
	}
	confirmed, err := s.queueConfirm(ctx, command, err)
	if err != nil {
		return nil, err
	}
	out, ok := confirmed.(map[string]any)
	if !ok {
		return confirmed, nil
	}
	if hasSongs {
		out["summary"] = batchSummary(resolved)
		out["items"] = resolved.Items
	}
	return out, nil
}

// ---------------------------------------------------------------------------
// jobs — download task list/wait/manage.

func (s *mcpServer) jobsTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "action")), "downloads"))
	switch action {
	case "downloads", "list":
		out, err := s.api.Downloads(ctx)
		if err != nil {
			return nil, err
		}
		if status := strings.TrimSpace(stringArg(args, "status")); status != "" {
			filtered := out
			filtered.Tasks = make([]coreapi.DownloadTask, 0)
			for _, task := range out.Tasks {
				if task.Status == status {
					filtered.Tasks = append(filtered.Tasks, task)
				}
			}
			out = filtered
		}
		return out, nil
	case "wait", "wait_downloads":
		ids := stringListArg(args, "ids", "id")
		final, err := s.api.Wait(ctx, ids, intArg(args, "timeoutSeconds", 180), nil)
		if err != nil && err != errTimeout {
			return nil, err
		}
		summary := map[string]any{"timedOut": err == errTimeout, "total": len(final.Tasks)}
		done, failed, active := 0, 0, 0
		for _, task := range final.Tasks {
			switch task.Status {
			case "done":
				done++
			case "failed", "canceled":
				failed++
			default:
				active++
			}
		}
		summary["done"] = done
		summary["failed"] = failed
		summary["pending"] = active
		return map[string]any{
			"summary":  summary,
			"tasks":    final.Tasks,
			"timedOut": err == errTimeout,
		}, nil
	case "cancel", "remove", "delete":
		id := strings.TrimSpace(stringArg(args, "id"))
		if id == "" {
			return nil, newToolError("invalid_arguments", "id is required", "Call jobs action=downloads to get task ids")
		}
		if !boolArg(args, "confirm", false) {
			return nil, newToolError("confirm_required", "canceling a download task requires explicit confirmation",
				"Show the task to the user; retry with confirm:true after the user agrees")
		}
		if err := s.api.CancelDownload(ctx, id); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "id": id}, nil
	case "retry":
		id := strings.TrimSpace(stringArg(args, "id"))
		if id == "" {
			return nil, newToolError("invalid_arguments", "id is required", "Call jobs action=downloads status=failed to get task ids")
		}
		return s.api.RetryDownload(ctx, id)
	case "repair":
		id := strings.TrimSpace(stringArg(args, "id"))
		if id == "" {
			return nil, newToolError("invalid_arguments", "id is required; use action=repair_all for every task", "Call jobs action=downloads to get task ids")
		}
		return s.api.RepairDownload(ctx, id)
	case "repair_all":
		queued, err := s.api.RepairDownloads(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"queued": queued}, nil
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown jobs action %q", action),
			"Use downloads, wait, cancel, retry, repair or repair_all")
	}
}

// ---------------------------------------------------------------------------
// system — status/doctor/sources/settings/events/history/resolve.

func (s *mcpServer) systemMcpTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(strings.TrimSpace(stringArg(args, "action")), "status"))
	switch action {
	case "status":
		health, err := s.api.Health(ctx)
		if err != nil {
			return nil, err
		}
		out := map[string]any{
			"coreVersion": health.Version,
			"apiVersion":  health.APIVersion,
			"baseUrl":     s.client.BaseURL,
			"dataDir":     s.client.DataDir,
			"managedBy":   s.client.ManagedBy,
			"discovery":   corepath.DiscoveryFile(),
		}
		if d, err := corepath.ReadDiscovery(); err == nil {
			out["pid"] = d.PID
		}
		return out, nil
	case "doctor":
		report := doctorReport{
			OK:        true,
			CLI:       cliVersion,
			BaseURL:   s.client.BaseURL,
			DataDir:   s.client.DataDir,
			Discovery: corepath.DiscoveryFile(),
		}
		if d, err := corepath.ReadDiscovery(); err == nil {
			report.add("discovery", "ok", fmt.Sprintf("%s (pid %d, %s)", d.BaseURL, d.PID, d.ManagedBy), "")
		} else {
			report.add("discovery", "warn", "未发现运行中的 core", "CLI 会在首次需要时启动一个")
		}
		buildDoctor(ctx, &report, s.client, s.api)
		return report, nil
	case "sources":
		return s.api.Sources(ctx)
	case "settings":
		child := copyArgs(args)
		child["action"] = "get"
		return s.settingsTool(ctx, child)
	case "update_settings":
		child := copyArgs(args)
		child["action"] = "update"
		return s.settingsTool(ctx, child)
	case "events":
		var sincePtr *int64
		if value, ok := numberArg(args, "since"); ok {
			since := int64(value)
			sincePtr = &since
		}
		types := stringListArg(args, "types", "type")
		if err := validateEventTypes(types); err != nil {
			return nil, err
		}
		return s.api.Events(ctx, sincePtr, types, intArg(args, "waitSeconds", 0), intArg(args, "limit", 200))
	case "history":
		if strings.EqualFold(stringArg(args, "mode"), "stats") {
			return s.api.Stats(ctx)
		}
		return s.api.History(ctx, intArg(args, "limit", 50))
	case "stats":
		return s.api.Stats(ctx)
	case "resolve":
		return s.resolveTool(ctx, args)
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown system action %q", action),
			"Use status, doctor, sources, settings, update_settings, events, history, stats or resolve")
	}
}

func (s *mcpServer) resolveTool(ctx context.Context, args map[string]any) (any, error) {
	resolved, err := s.resolveBatchInputs(ctx, args, batchResolveOptions{
		localFirst: false, defaultLimit: 10, defaultQuality: "studio",
	})
	if err != nil {
		return nil, err
	}
	if len(resolved.Songs) == 0 {
		return nil, noSongsError(resolved)
	}
	items := make([]map[string]any, 0, len(resolved.Songs))
	resolvedCount, failed := 0, 0
	for i := range resolved.Songs {
		song := resolved.Songs[i]
		item := map[string]any{"ref": songRef(song), "song": song}
		stream, resolveErr := s.api.Resolve(ctx, song)
		if resolveErr != nil {
			failed++
			item["status"] = "failed"
			item["error"] = resolveErr.Error()
		} else {
			if strings.HasPrefix(stream.URL, "/") {
				stream.URL = s.client.BaseURL + stream.URL
			}
			resolvedCount++
			item["status"] = "resolved"
			item["stream"] = stream
		}
		items = append(items, item)
	}
	summary := batchSummary(resolved)
	summary["resolvedStreams"] = resolvedCount
	summary["failedStreams"] = failed
	return map[string]any{
		"summary": summary,
		"items":   items,
	}, nil
}

// ---------------------------------------------------------------------------
// callTool dispatches the task-oriented MCP surface.

func (s *mcpServer) callTool(ctx context.Context, name string, args map[string]any) (any, error) {
	switch name {
	case "find":
		return s.findTool(ctx, args)
	case "play":
		return s.playTool(ctx, args)
	case "download":
		return s.downloadTool(ctx, args)
	case "playlists":
		return s.playlistsMcpTool(ctx, args)
	case "library":
		return s.libraryMcpTool(ctx, args)
	case "player":
		return s.playerMcpTool(ctx, args)
	case "jobs":
		return s.jobsTool(ctx, args)
	case "tools":
		return s.toolsTool(ctx, args)
	case "system":
		return s.systemMcpTool(ctx, args)
	default:
		return nil, newToolError("unknown_tool", fmt.Sprintf("unknown tool %q", name),
			"Call tools/list to see the available task tools: find, play, download, playlists, library, player, jobs, tools, system")
	}
}
