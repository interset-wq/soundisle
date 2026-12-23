package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"strings"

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
	payload := map[string]any{}
	var te *toolError
	var ae *APIError
	if errors.As(err, &te) {
		payload["code"] = te.Code
		payload["message"] = te.Message
		if te.Hint != "" {
			payload["hint"] = te.Hint
		}
		if te.NextAction != "" {
			payload["nextAction"] = te.NextAction
		}
	} else if errors.As(err, &ae) {
		payload["code"] = ae.Code
		payload["message"] = ae.Message
		if ae.Hint != "" {
			payload["hint"] = ae.Hint
		}
		if ae.NextAction != "" {
			payload["nextAction"] = ae.NextAction
		}
	} else {
		payload["code"] = "tool_error"
		payload["message"] = err.Error()
	}
	out := map[string]any{"error": payload}
	if te != nil && te.Details != nil {
		out["details"] = te.Details
	} else if ae != nil && ae.Details != nil {
		out["details"] = ae.Details
	}
	return out
}

// songRef is the stable source:id handle for a song. The core remembers every
// song returned by search/discovery/actions so later action calls can pass
// refs:[...] without rebuilding the song object.
func songRef(song model.Song) string {
	return coreapi.SongRef(song)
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

// actionError maps a structured core action failure to the MCP toolError.
func actionError(err error) error {
	if err == nil {
		return nil
	}
	var existing *toolError
	if errors.As(err, &existing) {
		return err
	}
	var ae *APIError
	if errors.As(err, &ae) {
		hint := firstNonEmpty(ae.Hint, ae.NextAction)
		next := firstNonEmpty(ae.NextAction, ae.Hint)
		return &toolError{Code: ae.Code, Message: ae.Message, Hint: hint, NextAction: next, Details: ae.Details}
	}
	return err
}

func (s *mcpServer) actionCall(ctx context.Context, name string, body map[string]any) (map[string]any, error) {
	out, err := s.api.Action(ctx, name, body)
	if err != nil {
		return nil, actionError(err)
	}
	return out, nil
}

// actionBody picks the supported action arguments out of MCP tool arguments.
// JSON-compatible arrays/objects pass through; single-source strings are
// normalized to the array fields the HTTP action request expects.
func actionBody(args map[string]any, keys string) map[string]any {
	body := map[string]any{}
	for _, key := range strings.Split(keys, "|") {
		if value, ok := args[key]; ok && value != nil {
			body[key] = value
		}
	}
	if _, ok := body["sources"]; !ok {
		if list := stringListArg(args, "sources", "source"); len(list) > 0 {
			body["sources"] = list
		}
	} else if raw, ok := body["sources"].(string); ok {
		body["sources"] = splitList(raw)
	}
	for _, key := range []string{"query", "playlist", "quality", "mode", "loop", "type", "idempotencyKey", "text", "path", "content", "create", "kind", "profile", "format", "tier"} {
		if raw, ok := body[key]; ok {
			if _, isString := raw.(string); !isString {
				delete(body, key)
			}
		}
	}
	for _, key := range []string{"queries", "refs"} {
		if raw, ok := body[key]; ok {
			if value, isString := raw.(string); isString {
				body[key] = []string{value}
			}
		}
	}
	return body
}

func actionSongs(out map[string]any) ([]model.Song, error) {
	raw, ok := out["songs"]
	if !ok || raw == nil {
		return nil, nil
	}
	data, err := json.Marshal(raw)
	if err != nil {
		return nil, err
	}
	var songs []model.Song
	if err := json.Unmarshal(data, &songs); err != nil {
		return nil, err
	}
	return songs, nil
}

// ---------------------------------------------------------------------------
// find — read-only search + discovery, batch queries supported through the
// shared core action layer.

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
		body := actionBody(args, actionFindKeys)
		body["queries"] = queries
		if len(queries) == 1 {
			delete(body, "query")
		}
		out, err := s.actionCall(ctx, "find", body)
		if err != nil {
			return nil, err
		}
		if len(queries) == 1 {
			if items, ok := out["items"].([]any); ok && len(items) == 1 {
				if item, ok := items[0].(map[string]any); ok {
					if result, ok := item["result"]; ok {
						return result, nil
					}
				}
			}
		}
		return out, nil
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
// play — resolve + queue + start in one core action call.

func (s *mcpServer) playTool(ctx context.Context, args map[string]any) (any, error) {
	out, err := s.actionCall(ctx, "play", actionBody(args, actionPlayKeys))
	if err != nil {
		return nil, err
	}
	return out, nil
}

// ---------------------------------------------------------------------------
// download — batch-first download with optional wait and per-item outcomes.

func (s *mcpServer) downloadTool(ctx context.Context, args map[string]any) (any, error) {
	body := actionBody(args, actionDownloadKeys)
	if !boolArg(args, "wait", false) || boolArg(args, "dryRun", false) {
		return s.actionCall(ctx, "download", body)
	}
	// Enqueue without blocking, then poll locally so MCP can emit progress
	// notifications and react to notifications/cancelled.
	body["wait"] = false
	out, err := s.actionCall(ctx, "download", body)
	if err != nil {
		return nil, err
	}
	tasksRaw, _ := out["tasks"].([]any)
	ids := make([]string, 0, len(tasksRaw))
	wanted := map[string]bool{}
	for _, raw := range tasksRaw {
		task, ok := raw.(map[string]any)
		if !ok {
			continue
		}
		if id, ok := task["id"].(string); ok && id != "" {
			ids = append(ids, id)
			wanted[id] = true
		}
	}
	if len(ids) == 0 {
		return out, nil
	}
	timeout := intArg(args, "timeoutSeconds", 180)
	if timeout <= 0 {
		timeout = 180
	}
	emitProgress(ctx, 0, 100, fmt.Sprintf("waiting for %d download task(s)", len(ids)))
	final, waitErr := s.api.Wait(ctx, ids, timeout, func(snapshot DownloadsResponse) {
		totalBytes, receivedBytes, terminal := 0, 0, 0
		for _, task := range snapshot.Tasks {
			if !wanted[task.ID] {
				continue
			}
			if task.Total > 0 {
				totalBytes += int(task.Total)
			}
			if task.Received > 0 {
				receivedBytes += int(task.Received)
			}
			switch task.Status {
			case "done", "failed", "canceled":
				terminal++
			}
		}
		progress := float64(terminal) / float64(len(ids)) * 100
		if totalBytes > 0 && terminal < len(ids) {
			progress = float64(receivedBytes) / float64(totalBytes) * 100
			if progress >= 100 {
				progress = 99
			}
		}
		emitProgress(ctx, progress, 100, fmt.Sprintf("%d/%d download task(s) finished", terminal, len(ids)))
	})
	if waitErr != nil && waitErr != errTimeout {
		if errors.Is(waitErr, context.Canceled) || errors.Is(ctx.Err(), context.Canceled) {
			return nil, newToolError("canceled",
				"download wait was canceled; queued downloads continue in the core",
				"Call jobs action=wait or jobs action=downloads to inspect progress")
		}
		return nil, waitErr
	}
	timedOut := waitErr == errTimeout
	filtered := make([]coreapi.DownloadTask, 0, len(ids))
	for _, task := range final.Tasks {
		if wanted[task.ID] {
			filtered = append(filtered, task)
		}
	}
	if len(filtered) == 0 {
		if tasks, decodeErr := decodeActionTasks(out["tasks"]); decodeErr == nil {
			filtered = tasks
		}
	}
	done, failedTasks := 0, 0
	for _, task := range filtered {
		switch task.Status {
		case "done":
			done++
		case "failed", "canceled":
			failedTasks++
		}
	}
	summary, _ := out["summary"].(map[string]any)
	if summary == nil {
		summary = map[string]any{}
	}
	summary["done"] = done
	summary["failedTasks"] = failedTasks
	summary["timedOut"] = timedOut
	emitProgress(ctx, 100, 100, fmt.Sprintf("%d/%d download task(s) finished", done+failedTasks, len(ids)))
	return map[string]any{
		"summary":  summary,
		"items":    out["items"],
		"tasks":    filtered,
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
		body := actionBody(args, actionBatchInputKeys)
		if localOnly {
			body["sources"] = []string{"local"}
		} else {
			body["localFirst"] = true
		}
		resolved, err := s.actionCall(ctx, "resolve", body)
		if err != nil {
			if localOnly {
				if te, ok := err.(*toolError); ok {
					copy := *te
					copy.Message += " (a regular playlist only accepts local music; download it first)"
					if copy.Hint != "" {
						copy.Hint += "; download the song first or pass local songs"
					}
					return nil, &copy
				}
			}
			return nil, err
		}
		songs, err := actionSongs(resolved)
		if err != nil || len(songs) == 0 {
			return nil, newToolError("no_match", "no songs resolved", "Try different keywords or pass full song objects")
		}
		updated, err := s.api.AddCollectionSongs(ctx, id, songs)
		if err != nil {
			return nil, err
		}
		return map[string]any{
			"summary":    resolved["summary"],
			"items":      resolved["items"],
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
		body := actionBody(args, actionImportKeys)
		body["kind"] = "list"
		return s.actionCall(ctx, "import", body)
	case "import_m3u":
		body := actionBody(args, actionImportKeys)
		body["kind"] = "m3u"
		return s.actionCall(ctx, "import", body)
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
		body := actionBody(args, actionLibraryKeys)
		body["action"] = "meta"
		return s.actionCall(ctx, "library", body)
	case "complete", "assets":
		body := actionBody(args, actionLibraryKeys)
		body["action"] = "complete"
		return s.actionCall(ctx, "library", body)
	case "duplicates":
		return s.api.LibraryDuplicates(ctx)
	case "dedupe", "deduplicate":
		body := actionBody(args, actionLibraryKeys)
		body["action"] = "dedupe"
		return s.actionCall(ctx, "library", body)
	case "trash", "quarantine":
		body := actionBody(args, actionLibraryKeys)
		body["action"] = "trash"
		return s.actionCall(ctx, "library", body)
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
	var resolved map[string]any
	hasSongs := false
	switch action {
	case "replace", "append", "insert", "set":
		body := actionBody(args, actionBatchInputKeys)
		body["localFirst"] = true
		resolved, err = s.actionCall(ctx, "resolve", body)
		if err != nil {
			return nil, err
		}
		songs, decodeErr := actionSongs(resolved)
		if decodeErr != nil {
			return nil, decodeErr
		}
		if len(songs) == 0 {
			return nil, newToolError("no_match", "no songs resolved", "Try different keywords or pass explicit songs/refs")
		}
		hasSongs = true
		switch action {
		case "replace":
			start := intArg(args, "startIndex", 0)
			if start < 0 {
				return nil, newToolError("invalid_arguments", "startIndex must be zero or greater", "Use a zero-based song position")
			}
			command, err = s.api.QueueCommand(ctx, "queue_replace", songs, &start, stringArg(args, "loop"))
		case "append":
			command, err = s.api.QueueCommand(ctx, "queue_append", songs, nil, "")
		case "insert":
			index := intArg(args, "index", -1)
			command, err = s.api.QueueCommand(ctx, "queue_insert", songs, &index, "")
		case "set":
			if _, present := args["index"]; !present || intArg(args, "index", -1) < 0 {
				return nil, newToolError("invalid_arguments", "index is required and must be zero or greater for set", "Pass index:<zero-based position>")
			}
			if len(songs) != 1 {
				return nil, newToolError("invalid_arguments", fmt.Sprintf("set replaces one entry, got %d songs", len(songs)), "Pass exactly one song/query")
			}
			index := intArg(args, "index", -1)
			command, err = s.api.QueueEdit(ctx, QueueEditRequest{Action: "queue_set", Songs: songs, Index: &index})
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
	if hasSongs && resolved != nil {
		out["summary"] = resolved["summary"]
		out["items"] = resolved["items"]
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
			return s.api.StatsWithDays(ctx, intArg(args, "days", 0))
		}
		return s.api.History(ctx, intArg(args, "limit", 50))
	case "stats":
		return s.api.StatsWithDays(ctx, intArg(args, "days", 0))
	case "resolve":
		return s.resolveTool(ctx, args)
	default:
		return nil, newToolError("invalid_arguments", fmt.Sprintf("unknown system action %q", action),
			"Use status, doctor, sources, settings, update_settings, events, history, stats or resolve")
	}
}

func (s *mcpServer) resolveTool(ctx context.Context, args map[string]any) (any, error) {
	body := actionBody(args, actionStreamKeys)
	out, err := s.actionCall(ctx, "stream", body)
	if err != nil {
		return nil, err
	}
	if items, ok := out["items"].([]any); ok {
		for _, raw := range items {
			item, ok := raw.(map[string]any)
			if !ok {
				continue
			}
			stream, ok := item["stream"].(map[string]any)
			if !ok {
				continue
			}
			if url, ok := stream["url"].(string); ok && strings.HasPrefix(url, "/") {
				stream["url"] = s.client.BaseURL + url
			}
		}
	}
	return out, nil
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
	case "export":
		return s.exportTool(ctx, args)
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
