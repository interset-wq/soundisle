package api

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func (s *Service) handleActionFind(w http.ResponseWriter, r *http.Request) {
	var req ActionRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass a JSON body with query or queries"))
		return
	}
	queries := make([]string, 0)
	if q := strings.TrimSpace(req.Query); q != "" {
		queries = append(queries, q)
	}
	seen := map[string]bool{}
	for _, q := range queries {
		seen[q] = true
	}
	for _, raw := range req.Queries {
		if q := strings.TrimSpace(raw); q != "" && !seen[q] {
			seen[q] = true
			queries = append(queries, q)
		}
	}
	if len(queries) == 0 {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments",
			"query or queries is required", "Pass query:\"...\" or queries:[\"...\", \"...\"]"))
		return
	}
	typ := strings.TrimSpace(req.Type)
	if typ == "" {
		typ = "song"
	}
	limit := req.Limit
	if limit <= 0 {
		limit = 20
	}
	items := make([]map[string]any, 0, len(queries))
	failed := 0
	for _, query := range queries {
		resp := s.Search(r.Context(), query, typ, req.Sources, limit, req.Quality)
		s.rememberSongs(resp.Results)
		for _, group := range resp.Groups {
			s.rememberSongs(group.Songs)
		}
		refs := make([]string, 0)
		seenRefs := map[string]bool{}
		for _, group := range resp.Groups {
			for _, song := range group.Songs {
				if ref := SongRef(song); ref != "" && !seenRefs[ref] {
					seenRefs[ref] = true
					refs = append(refs, ref)
				}
			}
		}
		for _, song := range resp.Results {
			if ref := SongRef(song); ref != "" && !seenRefs[ref] {
				seenRefs[ref] = true
				refs = append(refs, ref)
			}
		}
		items = append(items, map[string]any{
			"query": query, "status": "resolved", "result": resp, "refs": refs,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"summary": map[string]any{"queries": len(queries), "failed": failed},
		"items":   items,
	})
}

func (s *Service) handleActionResolve(w http.ResponseWriter, r *http.Request) {
	var req ActionRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass query/queries/songs/refs/playlist/toplist/album selectors"))
		return
	}
	resolved := s.resolveActionInputs(r.Context(), req, actionResolveOptions{
		localFirst:   req.LocalFirst != nil && *req.LocalFirst,
		defaultLimit: 10, defaultQuality: "studio",
		allowPlaylist: true, allowCharts: true, allowAlbum: true,
	})
	if !continueOnError(req.ContinueOnErr) && len(resolved.failedItems()) > 0 {
		writeActionError(w, withActionDetails(newActionError(http.StatusUnprocessableEntity, resolved.failedItems()[0].Code,
			resolved.failedItems()[0].Error, resolved.failedItems()[0].Hint),
			map[string]any{"items": resolved.Items}))
		return
	}
	if len(resolved.Songs) == 0 {
		writeActionError(w, actionNoSongsError(resolved))
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"summary": actionSummary(resolved),
		"items":   resolved.Items,
		"songs":   resolved.Songs,
	})
}

func (s *Service) handleActionPlay(w http.ResponseWriter, r *http.Request) {
	var req ActionRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass query/queries/songs/refs/playlist/toplist/album selectors"))
		return
	}
	s.serveActionWithIdempotency(w, r, req.IdempotencyKey, func() (int, any) {
		resolved := s.resolveActionInputs(r.Context(), req, actionResolveOptions{
			localFirst: true, defaultLimit: 10, defaultQuality: "studio",
			allowPlaylist: true, allowCharts: true, allowAlbum: true,
		})
		if failures := resolved.failedItems(); len(failures) > 0 && !continueOnError(req.ContinueOnErr) {
			return http.StatusUnprocessableEntity, actionErrorPayload(withActionDetails(
				newActionError(http.StatusUnprocessableEntity, failures[0].Code, failures[0].Error, failures[0].Hint),
				map[string]any{"items": resolved.Items}))
		}
		if len(resolved.Songs) == 0 {
			return http.StatusUnprocessableEntity, actionErrorPayload(asActionError(actionNoSongsError(resolved)))
		}
		mode := strings.ToLower(strings.TrimSpace(req.Mode))
		if mode == "" {
			mode = "replace"
		}
		var edit QueueEdit
		edit.Songs = resolved.Songs
		switch mode {
		case "replace":
			if req.StartIndex < 0 {
				return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
					"startIndex must be zero or greater", "Use a zero-based song position"))
			}
			edit.Action = "queue_replace"
			edit.Index = req.StartIndex
			edit.Loop = req.Loop
		case "append", "add":
			edit.Action = "queue_append"
		case "insert":
			index := -1
			if req.Index != nil {
				index = *req.Index
			}
			edit.Action = "queue_insert"
			edit.Index = index
		default:
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
				fmt.Sprintf("unknown play mode %q", mode), "Use replace, append or insert"))
		}
		command, err := s.Player.EnqueueEdit(edit)
		if err != nil {
			ae := asActionError(playerActionError(err))
			return ae.Status, actionErrorPayload(ae)
		}
		timeout := 3 * time.Second
		if req.TimeoutSeconds > 0 {
			timeout = time.Duration(req.TimeoutSeconds) * time.Second
		}
		queue, applied := s.waitQueueApplied(r.Context(), command.ID, timeout)
		summary := actionSummary(resolved)
		summary["commandId"] = command.ID
		summary["action"] = command.Action
		summary["applied"] = applied
		payload := map[string]any{
			"summary": summary,
			"items":   resolved.Items,
			"command": command,
			"applied": applied,
		}
		if applied {
			payload["queue"] = queue
		}
		snapshot := s.Player.Snapshot()
		payload["player"] = map[string]any{
			"available": snapshot.Available,
			"playing":   snapshot.Playing,
			"position":  snapshot.Position,
			"duration":  snapshot.Duration,
			"volume":    snapshot.Volume,
			"error":     snapshot.Error,
			"updatedAt": snapshot.UpdatedAt,
		}
		return http.StatusOK, payload
	})
}

func (s *Service) handleActionDownload(w http.ResponseWriter, r *http.Request) {
	var req ActionRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass query/queries/songs/refs/playlist/toplist/album selectors"))
		return
	}
	if req.MinBitrate < 0 || req.MinBitrate > 10000 {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments",
			"minBitrate must be between 0 and 10000 kbps", "Pass a bitrate floor in kbps, or omit it"))
		return
	}
	quality, qErr := validateQualityOptions(QualityOptions{
		MinBitrate: req.MinBitrate, PreferLossless: req.PreferLossless,
		Profile: req.Profile, Format: req.Format, Tier: req.Tier, Bitrate: req.Bitrate,
	})
	if qErr != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments",
			qErr.Error(), "Use profile compact/standard/high/lossless/best and a supported format such as mp3"))
		return
	}
	quality = s.effectiveDownloadQuality(quality)
	s.serveActionWithIdempotency(w, r, req.IdempotencyKey, func() (int, any) {
		resolved := s.resolveActionInputs(r.Context(), req, actionResolveOptions{
			localFirst: false, defaultLimit: 10, defaultQuality: "studio",
			allowPlaylist: true, allowCharts: true, allowAlbum: true,
		})
		if failures := resolved.failedItems(); len(failures) > 0 && !continueOnError(req.ContinueOnErr) {
			return http.StatusUnprocessableEntity, actionErrorPayload(withActionDetails(
				newActionError(http.StatusUnprocessableEntity, failures[0].Code, failures[0].Error, failures[0].Hint),
				map[string]any{"items": resolved.Items}))
		}
		if len(resolved.Songs) == 0 {
			return http.StatusUnprocessableEntity, actionErrorPayload(asActionError(actionNoSongsError(resolved)))
		}
		accepted := make([]model.Song, 0, len(resolved.Songs))
		needsMetadata := 0
		readyByRef := map[string]bool{}
		for _, song := range resolved.Songs {
			if bilibiliDownloadReady(song) {
				accepted = append(accepted, song)
				readyByRef[SongRef(song)] = true
			} else {
				needsMetadata++
				readyByRef[SongRef(song)] = false
			}
		}
		for i := range resolved.Items {
			item := &resolved.Items[i]
			if item.Song == nil {
				continue
			}
			if ready, checked := readyByRef[SongRef(*item.Song)]; checked && !ready {
				item.Status = "failed"
				item.Code = "needs_metadata"
				item.Error = "Bilibili video metadata is not reliable song info; fill in the real title and artist and set extra.meta_confirmed=true before downloading"
				item.Hint = "Edit extra.name/extra.artist (or display fields) to the real values and set extra.meta_confirmed=true"
			}
		}
		if len(accepted) == 0 && needsMetadata > 0 {
			return http.StatusUnprocessableEntity, actionErrorPayload(withActionDetails(
				newActionError(http.StatusUnprocessableEntity, "needs_metadata",
					"Bilibili video metadata is not reliable song info; fill in the real title and artist before downloading",
					"Set the real title/artist and extra.meta_confirmed=true on the song object, then retry"),
				map[string]any{"items": resolved.Items}))
		}
		if len(accepted) == 0 {
			return http.StatusUnprocessableEntity, actionErrorPayload(asActionError(actionNoSongsError(resolved)))
		}
		profileName := string(quality.normalizedProfile())
		if req.DryRun {
			summary := actionSummary(resolved)
			summary["qualityProfile"] = profileName
			if quality.targetFormat() != "" {
				summary["requestedFormat"] = quality.targetFormat()
			}
			if quality.Tier != "" {
				summary["requestedTier"] = quality.Tier
			}
			if quality.Bitrate > 0 {
				summary["targetBitrate"] = quality.Bitrate
			}
			summary["queued"] = 0
			summary["skipped"] = 0
			summary["needsMetadata"] = needsMetadata
			summary["timedOut"] = false
			summary["dryRun"] = true
			return http.StatusOK, map[string]any{
				"summary":  summary,
				"items":    resolved.Items,
				"songs":    accepted,
				"tasks":    []DownloadTask{},
				"timedOut": false,
				"dryRun":   true,
			}
		}
		queued := s.Downloads.EnqueueWithOptions(accepted, quality)
		tasks := queued
		timedOut := false
		if req.Wait && len(tasks) > 0 {
			timeout := req.TimeoutSeconds
			if timeout <= 0 {
				timeout = 180
			}
			tasks, timedOut = s.waitDownloads(r.Context(), tasks, time.Duration(timeout)*time.Second)
		}
		summary := actionSummary(resolved)
		summary["qualityProfile"] = profileName
		if quality.targetFormat() != "" {
			summary["requestedFormat"] = quality.targetFormat()
		}
		if quality.Tier != "" {
			summary["requestedTier"] = quality.Tier
		}
		if quality.Bitrate > 0 {
			summary["targetBitrate"] = quality.Bitrate
		}
		summary["queued"] = len(queued)
		summary["skipped"] = len(accepted) - len(queued)
		summary["needsMetadata"] = needsMetadata
		summary["timedOut"] = timedOut
		done, failedTasks := 0, 0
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
		return http.StatusOK, map[string]any{
			"summary":  summary,
			"items":    resolved.Items,
			"tasks":    tasks,
			"timedOut": timedOut,
		}
	})
}

func (s *Service) waitDownloads(ctx context.Context, queued []DownloadTask, timeout time.Duration) ([]DownloadTask, bool) {
	wanted := make(map[string]bool, len(queued))
	for _, task := range queued {
		wanted[task.ID] = true
	}
	deadline := time.Now().Add(timeout)
	for {
		all := s.Downloads.List()
		filtered := make([]DownloadTask, 0, len(wanted))
		pending := false
		for _, task := range all {
			if wanted[task.ID] {
				filtered = append(filtered, task)
				switch task.Status {
				case "done", "failed", "canceled":
				default:
					pending = true
				}
			}
		}
		if !pending {
			if len(filtered) == 0 {
				filtered = queued
			}
			return filtered, false
		}
		if time.Now().After(deadline) {
			return filtered, true
		}
		select {
		case <-ctx.Done():
			return filtered, true
		case <-time.After(250 * time.Millisecond):
		}
	}
}

func (s *Service) handleActionStream(w http.ResponseWriter, r *http.Request) {
	var req ActionRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass query/queries/songs/refs/playlist/toplist/album selectors"))
		return
	}
	quality, qErr := validateQualityOptions(QualityOptions{
		MinBitrate: req.MinBitrate, PreferLossless: req.PreferLossless,
		Profile: req.Profile, Format: req.Format, Tier: req.Tier, Bitrate: req.Bitrate,
	})
	if qErr != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", qErr.Error(),
			"Use profile compact/standard/high/lossless/best and a supported format such as mp3"))
		return
	}
	if !quality.enabled() {
		quality = s.effectivePlaybackQuality()
	}
	resolved := s.resolveActionInputs(r.Context(), req, actionResolveOptions{
		localFirst: false, defaultLimit: 10, defaultQuality: "studio",
		allowPlaylist: true, allowCharts: true, allowAlbum: true,
	})
	items := make([]map[string]any, 0, len(resolved.Songs)+len(resolved.failedItems()))
	for _, failed := range resolved.failedItems() {
		items = append(items, map[string]any{
			"input": failed.Input, "kind": failed.Kind, "status": "failed",
			"code": failed.Code, "error": failed.Error, "hint": failed.Hint,
		})
	}
	resolvedCount, failedCount := 0, 0
	for _, song := range resolved.Songs {
		item := map[string]any{"input": SongRef(song), "kind": "song", "ref": SongRef(song), "song": song}
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Minute)
		entry, streamToken, err := s.Streams.ResolveWithOptions(ctx, song, quality)
		cancel()
		if err != nil {
			failedCount++
			item["status"] = "failed"
			item["code"] = "stream_failed"
			item["error"] = err.Error()
			item["hint"] = "Try another source or verify login/cookies with system doctor"
		} else {
			resolvedCount++
			item["status"] = "resolved"
			item["stream"] = map[string]any{
				"url":            "/api/v1/stream/" + streamToken,
				"ext":            entry.Ext,
				"preview":        entry.Preview,
				"expiresIn":      int(streamTTL.Seconds()),
				"source":         song.Source,
				"fallback":       entry.FallbackSource != "",
				"resolvedSource": entry.FallbackSource,
				"resolvedName":   entry.FallbackName,
				"resolvedArtist": entry.FallbackArtist,
				"resolvedCover":  entry.FallbackCover,
				"quality":        reportFromEntry(entry, quality),
			}
		}
		items = append(items, item)
	}
	if len(resolved.Songs) == 0 && len(resolved.failedItems()) > 0 {
		writeActionError(w, actionNoSongsError(resolved))
		return
	}
	summary := actionSummary(resolved)
	summary["resolvedStreams"] = resolvedCount
	summary["failedStreams"] = failedCount
	writeJSON(w, http.StatusOK, map[string]any{"summary": summary, "items": items})
}

// ---------------------------------------------------------------------------
// Playlist import: pasted line lists and M3U files. Dry run unless create names
// the playlist to write.

type actionImportRequest struct {
	Kind           string   `json:"kind,omitempty"`
	Text           string   `json:"text,omitempty"`
	Path           string   `json:"path,omitempty"`
	Content        string   `json:"content,omitempty"`
	Name           string   `json:"name,omitempty"`
	Create         string   `json:"create,omitempty"`
	Sources        []string `json:"sources,omitempty"`
	Quality        string   `json:"quality,omitempty"`
	Limit          int      `json:"limit,omitempty"`
	IdempotencyKey string   `json:"idempotencyKey,omitempty"`
	ContinueOnErr  *bool    `json:"continueOnError,omitempty"`
}

func (s *Service) handleActionImport(w http.ResponseWriter, r *http.Request) {
	var req actionImportRequest
	if err := decodeJSON(r, &req); err != nil {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass text for a pasted line list or path/content for an M3U playlist"))
		return
	}
	s.serveActionWithIdempotency(w, r, req.IdempotencyKey, func() (int, any) {
		kind := strings.ToLower(strings.TrimSpace(req.Kind))
		if kind == "" {
			if strings.TrimSpace(req.Text) != "" {
				kind = "list"
			} else if strings.TrimSpace(req.Path) != "" || strings.TrimSpace(req.Content) != "" {
				kind = "m3u"
			} else {
				kind = "list"
			}
		}
		switch kind {
		case "list", "lines", "text":
			if strings.TrimSpace(req.Text) == "" {
				return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
					"text is required", "Pass one song per line, for example artist - title"))
			}
			return s.actionImportList(r.Context(), req)
		case "m3u", "m3u8":
			return s.actionImportM3U(req)
		default:
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
				fmt.Sprintf("unknown import kind %q", kind), "Use kind=list with text, or kind=m3u with path/content"))
		}
	})
}

func (s *Service) actionImportList(ctx context.Context, req actionImportRequest) (int, any) {
	limit := req.Limit
	if limit <= 0 {
		limit = 3
	}
	quality := strings.TrimSpace(req.Quality)
	if quality == "" {
		quality = "studio"
	}
	lines := strings.Split(req.Text, "\n")
	items := make([]map[string]any, 0, len(lines))
	matched := make([]model.Song, 0, len(lines))
	localMatched := make([]model.Song, 0, len(lines))
	missing := make([]string, 0)
	needsDownload := make([]string, 0)
	seen := map[string]bool{}
	failed := 0
	create := strings.TrimSpace(req.Create)
	for _, raw := range lines {
		line := strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		var song model.Song
		var err error
		if local, ok := s.findLocalSong(line); ok {
			song = local
		} else {
			song, err = s.searchTrustworthySong(ctx, line, req.Sources, quality, limit)
		}
		if err != nil {
			failed++
			ae := asActionError(err)
			missing = append(missing, line)
			items = append(items, map[string]any{
				"line": line, "input": line, "kind": "line", "status": "failed", "failed": true,
				"code": ae.Code, "error": ae.Message, "hint": ae.Hint,
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		key := song.Source + "\x00" + song.ID
		if seen[key] {
			items = append(items, map[string]any{
				"line": line, "input": line, "kind": "line", "status": "skipped", "failed": false,
				"code": "duplicate", "error": "duplicate of an earlier line", "song": song, "ref": SongRef(song),
				"local": song.Source == "local",
			})
			continue
		}
		seen[key] = true
		s.rememberSongs([]model.Song{song})
		isLocal := song.Source == "local"
		matched = append(matched, song)
		if isLocal {
			localMatched = append(localMatched, song)
		} else if create != "" {
			needsDownload = append(needsDownload, line)
		}
		item := map[string]any{
			"line": line, "input": line, "kind": "line", "status": "resolved", "failed": false,
			"song": song, "ref": SongRef(song), "local": isLocal,
		}
		if create != "" && !isLocal {
			failed++
			item["status"] = "failed"
			item["failed"] = true
			item["code"] = "not_local"
			item["previousStatus"] = "resolved"
			item["error"] = "a regular playlist only holds local music; this track is not in the local library"
			item["hint"] = "Download matched tracks first, then run import_list create again"
		}
		items = append(items, item)
	}
	payload := map[string]any{
		"total":         len(items),
		"matched":       matched,
		"localMatched":  localMatched,
		"needsDownload": needsDownload,
		"missing":       missing,
		"results":       items,
		"items":         items,
		"summary": map[string]any{
			"requested": len(items), "matched": len(matched),
			"localMatched": len(localMatched), "needsDownload": len(needsDownload), "failed": failed,
		},
		"playlist": nil,
	}
	if create != "" {
		if len(localMatched) == 0 {
			message := "no local songs matched; nothing was created"
			code := "no_local_match"
			if len(needsDownload) > 0 {
				message = fmt.Sprintf("no local songs matched (%d need download first); nothing was created", len(needsDownload))
			}
			return http.StatusUnprocessableEntity, map[string]any{
				"error": map[string]any{
					"code": code, "message": message,
					"hint": "Download matched tracks or add local files first, then rerun playlist import with create",
				},
				"details": map[string]any{"items": items},
			}
		}
		collection, err := s.Store.CreateCollection(create)
		if err != nil {
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(),
				"Choose a non-empty playlist name"))
		}
		if _, err := s.Store.AddSongs(collection.ID, localMatched); err != nil {
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(), ""))
		}
		s.notifyCollectionChanged(collection.ID)
		payload["playlist"] = map[string]any{"id": collection.ID, "name": create, "songs": len(localMatched)}
	}
	return http.StatusOK, payload
}

func (s *Service) actionImportM3U(req actionImportRequest) (int, any) {
	content := req.Content
	path := strings.TrimSpace(req.Path)
	name := strings.TrimSpace(req.Name)
	if path != "" {
		if content != "" {
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
				"path and content cannot both be set", "Pass either path or content"))
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
				"cannot read the M3U file: "+err.Error(), "Check the path on the core machine"))
		}
		content = decodeTextBytes(raw)
		if name == "" {
			name = strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
		}
	}
	if strings.TrimSpace(content) == "" {
		return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
			"playlist content is empty", "Pass non-empty path or content"))
	}
	playlistDir := s.DataDir
	if path != "" {
		playlistDir = filepath.Dir(path)
	}
	if name == "" {
		name = "Imported playlist"
	}
	result := s.buildM3UImport(name, playlistDir, content)
	if result.Total == 0 {
		return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
			"no recognizable tracks in the playlist file", "Check that the M3U contains audio paths or links"))
	}
	items := make([]map[string]any, 0, result.Total)
	for _, song := range result.Matched {
		s.rememberSongs([]model.Song{song})
		items = append(items, map[string]any{
			"input": m3uTrackPath(song), "kind": "matched", "status": "resolved", "song": song, "ref": SongRef(song),
		})
	}
	for _, entry := range result.Missing {
		items = append(items, map[string]any{
			"input": entry, "kind": "missing", "status": "failed", "code": "no_local_match",
			"error": "file was not found in the local library", "hint": "Run library scan or check the file path",
		})
	}
	failed := len(result.Missing)
	payload := map[string]any{
		"name":     result.Name,
		"total":    result.Total,
		"matched":  result.Matched,
		"missing":  result.Missing,
		"online":   result.Online,
		"items":    items,
		"summary":  map[string]any{"requested": result.Total, "matched": len(result.Matched), "failed": failed, "online": result.Online},
		"playlist": nil,
	}
	create := strings.TrimSpace(req.Create)
	if create != "" {
		if len(result.Matched) == 0 {
			return http.StatusUnprocessableEntity, map[string]any{
				"error": map[string]any{
					"code": "no_local_match", "message": "no local songs matched; nothing was created",
					"hint": "Scan the local library and verify the M3U paths before creating a playlist",
				},
				"details": map[string]any{"items": items},
			}
		}
		collection, err := s.Store.CreateCollection(create)
		if err != nil {
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(), ""))
		}
		if _, err := s.Store.AddSongs(collection.ID, result.Matched); err != nil {
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments", err.Error(), ""))
		}
		s.notifyCollectionChanged(collection.ID)
		payload["playlist"] = map[string]any{"id": collection.ID, "name": create, "songs": len(result.Matched)}
	}
	return http.StatusOK, payload
}

// ---------------------------------------------------------------------------
// Local library edits and cleanup.

type actionLibraryRequest struct {
	Action         string      `json:"action"`
	Path           string      `json:"path,omitempty"`
	Paths          []string    `json:"paths,omitempty"`
	Name           *string     `json:"name,omitempty"`
	Artist         *string     `json:"artist,omitempty"`
	Album          *string     `json:"album,omitempty"`
	Song           *model.Song `json:"song,omitempty"`
	Query          string      `json:"query,omitempty"`
	Sources        []string    `json:"sources,omitempty"`
	Quality        string      `json:"quality,omitempty"`
	Limit          int         `json:"limit,omitempty"`
	Apply          bool        `json:"apply,omitempty"`
	IdempotencyKey string      `json:"idempotencyKey,omitempty"`
	ContinueOnErr  *bool       `json:"continueOnError,omitempty"`
}

func (s *Service) handleActionLibrary(w http.ResponseWriter, r *http.Request) {
	var req actionLibraryRequest
	if err := decodeJSON(r, &req); err != nil && !errors.Is(err, io.EOF) {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "invalid request: "+err.Error(), "Pass action meta/complete/dedupe/trash and its fields"))
		return
	}
	action := strings.ToLower(strings.TrimSpace(req.Action))
	if action == "" {
		writeActionError(w, newActionError(http.StatusBadRequest, "invalid_arguments", "action is required", "Use meta, complete, dedupe or trash"))
		return
	}
	s.serveActionWithIdempotency(w, r, req.IdempotencyKey, func() (int, any) {
		switch action {
		case "meta", "edit":
			return s.actionLibraryMeta(req)
		case "complete", "assets":
			return s.actionLibraryComplete(r.Context(), req)
		case "dedupe", "deduplicate":
			_, _ = s.Library.Scan()
			result := s.Library.Dedupe(req.Apply)
			return http.StatusOK, map[string]any{
				"action": "dedupe", "summary": map[string]any{
					"applied": result.Applied, "groups": len(result.Groups),
					"moved": len(result.Moved), "skipped": len(result.Skipped),
				},
				"applied": result.Applied, "groups": result.Groups, "moved": result.Moved, "skipped": result.Skipped,
			}
		case "trash", "quarantine":
			paths := req.Paths
			if len(paths) == 0 && strings.TrimSpace(req.Path) != "" {
				paths = []string{req.Path}
			}
			if len(paths) == 0 {
				return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
					"paths is required for trash", "Pass paths from library list or the local: song id"))
			}
			if len(paths) > 500 {
				return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
					"at most 500 paths per trash call", "Split the batch into chunks of 500"))
			}
			_, _ = s.Library.Scan()
			result := s.Library.Trash(paths, req.Apply)
			return http.StatusOK, map[string]any{
				"action": "trash", "summary": map[string]any{
					"applied": result.Applied, "items": len(result.Items),
					"moved": len(result.Moved), "skipped": len(result.Skipped),
				},
				"applied": result.Applied, "items": result.Items, "moved": result.Moved, "skipped": result.Skipped,
			}
		default:
			return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
				fmt.Sprintf("unknown library action %q", action), "Use meta, complete, dedupe or trash"))
		}
	})
}

func actionLibraryTargets(req actionLibraryRequest) []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(req.Paths)+1)
	for _, raw := range append([]string{req.Path}, req.Paths...) {
		if strings.TrimSpace(raw) == "" {
			continue
		}
		if seen[raw] {
			continue
		}
		seen[raw] = true
		out = append(out, raw)
	}
	return out
}

func (s *Service) actionLibraryMeta(req actionLibraryRequest) (int, any) {
	if req.Name == nil && req.Artist == nil && req.Album == nil {
		return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
			"name, artist or album is required", "Pass at least one metadata field to change"))
	}
	targets := actionLibraryTargets(req)
	if len(targets) == 0 {
		return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
			"path or paths is required", "Pass path:\"...\" or paths:[\"...\"] from library list"))
	}
	items := make([]map[string]any, 0, len(targets))
	done, failed := 0, 0
	lastSong := model.Song{}
	for _, raw := range targets {
		path, err := normalizeActionPath(raw)
		if err != nil {
			failed++
			items = append(items, map[string]any{
				"input": raw, "path": raw, "status": "failed", "code": "invalid_arguments",
				"error": err.Error(), "hint": "Pass an absolute local path or local: song id",
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		current, ok := s.localSongForPath(path)
		if !ok {
			failed++
			items = append(items, map[string]any{
				"input": raw, "path": path, "status": "failed", "code": "not_found",
				"error": "local file not found in the library", "hint": "Call library scan or library list to find the current path",
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		name, artist, album := current.Name, current.Artist, current.Album
		if req.Name != nil {
			name = *req.Name
		}
		if req.Artist != nil {
			artist = *req.Artist
		}
		if req.Album != nil {
			album = *req.Album
		}
		song, err := s.UpdateLocalMeta(path, name, artist, album)
		if err != nil {
			failed++
			items = append(items, map[string]any{
				"input": raw, "path": path, "status": "failed", "code": "meta_update_failed",
				"error": err.Error(), "hint": "Verify the file is inside a managed music root and still exists",
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		done++
		lastSong = song
		items = append(items, map[string]any{
			"input": raw, "path": path, "status": "resolved", "song": song, "ref": SongRef(song),
		})
	}
	payload := map[string]any{
		"summary": map[string]any{"requested": len(targets), "done": done, "failed": failed},
		"items":   items,
	}
	if done == 1 && len(targets) == 1 {
		payload["song"] = lastSong
	}
	if done == 0 && failed > 0 {
		payload["error"] = map[string]any{"code": "meta_update_failed", "message": "no local metadata was updated",
			"hint": "Check paths in details and run library scan"}
		payload["details"] = map[string]any{"items": items}
		return http.StatusUnprocessableEntity, payload
	}
	return http.StatusOK, payload
}

func (s *Service) actionLibraryComplete(ctx context.Context, req actionLibraryRequest) (int, any) {
	targets := actionLibraryTargets(req)
	if len(targets) == 0 {
		return http.StatusBadRequest, actionErrorPayload(newActionError(http.StatusBadRequest, "invalid_arguments",
			"path or paths is required", "Pass path:\"...\" or paths:[\"...\"] from library list"))
	}
	quality := strings.TrimSpace(req.Quality)
	if quality == "" {
		quality = "studio"
	}
	limit := req.Limit
	if limit <= 0 {
		limit = 10
	}
	items := make([]map[string]any, 0, len(targets))
	done, failed := 0, 0
	lastSong := model.Song{}
	for _, raw := range targets {
		path, err := normalizeActionPath(raw)
		if err != nil {
			failed++
			items = append(items, map[string]any{
				"input": raw, "path": raw, "status": "failed", "code": "invalid_arguments",
				"error": err.Error(), "hint": "Pass an absolute local path or local: song id",
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		var online model.Song
		if req.Song != nil {
			online = *req.Song
		} else {
			query := strings.TrimSpace(req.Query)
			if query == "" {
				local, ok := s.localSongForPath(path)
				if !ok {
					failed++
					items = append(items, map[string]any{
						"input": raw, "path": path, "status": "failed", "code": "not_found",
						"error": "cannot infer a search query; pass query or song",
						"hint":  "Pass query:\"artist title\" or song:{...}, or run library scan first",
					})
					if !continueOnError(req.ContinueOnErr) {
						break
					}
					continue
				}
				query = strings.TrimSpace(local.Artist + " " + local.Name)
			}
			if query == "" {
				failed++
				items = append(items, map[string]any{
					"input": raw, "path": path, "status": "failed", "code": "invalid_arguments",
					"error": "query cannot be empty", "hint": "Pass query:\"artist title\" or song:{...}",
				})
				if !continueOnError(req.ContinueOnErr) {
					break
				}
				continue
			}
			online, err = s.searchTrustworthySong(ctx, query, req.Sources, quality, limit)
			if err != nil {
				failed++
				ae := asActionError(err)
				items = append(items, map[string]any{
					"input": raw, "path": path, "status": "failed", "code": ae.Code,
					"error": ae.Message, "hint": ae.Hint,
				})
				if !continueOnError(req.ContinueOnErr) {
					break
				}
				continue
			}
		}
		if strings.TrimSpace(online.Source) == "" || strings.EqualFold(online.Source, "local") {
			failed++
			items = append(items, map[string]any{
				"input": raw, "path": path, "status": "failed", "code": "invalid_arguments",
				"error": "song needs an online source", "hint": "Pass a song result returned by find/search",
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		song, err := s.ApplyLocalAssets(path, online)
		if err != nil {
			failed++
			items = append(items, map[string]any{
				"input": raw, "path": path, "status": "failed", "code": "asset_fetch_failed",
				"error": err.Error(), "hint": "Check that the file is inside the music root and has an online match",
				"usedOnline": online,
			})
			if !continueOnError(req.ContinueOnErr) {
				break
			}
			continue
		}
		done++
		lastSong = song
		s.rememberSongs([]model.Song{online})
		items = append(items, map[string]any{
			"input": raw, "path": path, "status": "resolved", "song": song,
			"ref": SongRef(song), "usedOnline": online,
		})
	}
	payload := map[string]any{
		"summary": map[string]any{"requested": len(targets), "done": done, "failed": failed},
		"items":   items,
	}
	if done == 1 && len(targets) == 1 {
		payload["song"] = lastSong
	}
	if done == 0 && failed > 0 {
		payload["error"] = map[string]any{"code": "asset_fetch_failed", "message": "no local assets were completed",
			"hint": "Check items for per-file errors"}
		payload["details"] = map[string]any{"items": items}
		return http.StatusUnprocessableEntity, payload
	}
	return http.StatusOK, payload
}
