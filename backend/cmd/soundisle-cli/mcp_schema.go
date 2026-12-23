package main

import "encoding/json"

func mcpTools() []mcpTool {
	batchInputProps := func() map[string]any {
		return map[string]any{
			"query":    stringProp("Single search phrase to resolve and play/download"),
			"queries":  arrayProp("Batch search phrases; each is resolved once in the same call"),
			"songs":    songArrayProp("Explicit song objects returned by search; passed unchanged"),
			"refs":     arrayProp("Song refs in source:id form collected from a previous find result"),
			"playlist": stringProp("Local collection id or unique name"),
			"toplist": map[string]any{
				"type":        "object",
				"description": "Chart selector {source, id}",
				"properties": map[string]any{
					"source": stringProp("Source id such as qq or kugou"),
					"id":     stringProp("Chart id from find action=toplists"),
				},
			},
			"album": map[string]any{
				"type":        "object",
				"description": "Album selector {source, id}",
				"properties": map[string]any{
					"source": stringProp("Source id"),
					"id":     stringProp("Album id"),
				},
			},
			"sources":         arrayProp("Source ids used when resolving query/queries"),
			"limit":           numberProp("Candidates per query or playlist/chart limit"),
			"profile":         enumProp("Quality profile: compact, standard, high, lossless or best (source default)", "compact", "standard", "high", "lossless", "best"),
			"format":          stringProp("Required target format for direct compatible tier selection, for example mp3"),
			"tier":            stringProp("Explicit source tier value such as lossless, hires, high, standard or low"),
			"bitrate":         numberProp("Optional target bitrate cap in kbps for lossy profiles"),
			"continueOnError": boolProp("Continue past failed items in a batch (default true)"),
			"idempotencyKey":  stringProp("Stable key so retried play/download calls do not enqueue duplicates"),
		}
	}
	merge := func(base map[string]any, extra map[string]any) map[string]any {
		out := make(map[string]any, len(base)+len(extra))
		for k, v := range base {
			out[k] = v
		}
		for k, v := range extra {
			out[k] = v
		}
		return out
	}

	tools := []mcpTool{
		{
			Name:  "find",
			Title: "Find music",
			Description: "Read-only music discovery: search songs/playlists/albums across sources, list charts, chart songs, recommendations, categories, category playlists, hot songs or a signed-in user's playlists. " +
				"Pass queries:[...] to search several phrases in one call; pass query for a single search. Result groups keep raw music-lib rows in provider order and count.",
			Annotations: readOnlyAnnotations(true),
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("Search (default) or a discovery surface", "search", "toplists", "toplist_songs", "recommend", "categories", "category", "hot", "user_playlists"),
				"query":   stringProp("Single search phrase"),
				"queries": arrayProp("Batch search phrases; returns one search result per phrase"),
				"type":    enumProp("Search kind for action=search", "song", "playlist", "album"),
				"sources": arrayProp("Source ids such as qq, kugou, netease; defaults to the configured sources"),
				"source":  stringProp("Source id for discovery actions"),
				"id":      stringProp("Chart id for toplist_songs or category id for category"),
				"limit":   numberProp("Maximum ranked results or songs/playlists"),
				"page":    numberProp("Category page (1-based)"),
				"quality": stringProp("studio to drop live/remix/ringtone versions; omit for every version"),
			}),
		},
		{
			Name:  "play",
			Title: "Play music",
			Description: "Play or enqueue music in one call: resolve a query, batch queries, explicit songs, refs, a local playlist, a chart or an album, then replace/append/insert the player queue and return the applied queue state. " +
				"The desktop app or a --headless core must be running. Batch inputs are processed in one call; partial matches are reported in items.",
			Annotations: actionAnnotations(false, false, false),
			InputSchema: objectSchema(merge(batchInputProps(), map[string]any{
				"quality":    stringProp("studio (default) or any for query resolution"),
				"mode":       enumProp("Queue mode: replace (default), append or insert", "replace", "append", "insert"),
				"startIndex": numberProp("Start position for mode=replace (default 0)"),
				"index":      numberProp("Insert position for mode=insert (-1 or omitted means after the current track)"),
				"loop":       enumProp("Repeat mode for mode=replace", "none", "playlist", "track"),
			})),
		},
		{
			Name:  "download",
			Title: "Download music",
			Description: "Download one or many songs in one call. Provide explicit song objects/refs, a local playlist, a chart, an album, a query, or a batch of queries. " +
				"Strict matching rejects live/remix/unrelated substitutes; batch queries continue past individual misses and return summary + per-item results. " +
				"Pass wait:true to block until the queued tasks finish and receive final paths, actual bitrate and fallback flags.",
			Annotations: actionAnnotations(false, false, true),
			InputSchema: objectSchema(merge(batchInputProps(), map[string]any{
				"quality":        stringProp("studio (default) or any for query resolution"),
				"minBitrate":     numberProp("Hard floor in kbps; versions below it fail instead of being saved"),
				"preferLossless": boolProp("Prefer flac/wav/ape when available (lossy is still used as fallback)"),
				"wait":           boolProp("Wait for completion before returning"),
				"timeoutSeconds": numberProp("Wait timeout (default 180)"),
				"dryRun":         boolProp("Resolve the batch and report songs without enqueueing downloads"),
			})),
		},
		{
			Name:  "export",
			Title: "Export device folder",
			Description: "Plan or create a copy-ready TF-card/car/offline-player export folder in one call. Batch selectors cover local library songs, local playlists/collections, downloads, queue/history, pasted lists, M3U files/URLs, charts, albums, online playlists and search queries. " +
				"Presets: tf-card-mp3 (universal MP3 CBR 44.1 kHz stereo ID3v2.3, 128/192/256/320 kbps), tf-card-compact, mp3-hifi, plus non-universal m4a-advanced and flac-lossless which return explicit warnings. " +
				"MP3 targets prefer direct MP3 tiers before downloading OGG/FLAC; one download and at most one transcode per track. Use action=preview or dryRun:true to check count, estimated size, free space and warnings before writing; wait:true returns final per-item outputs, sizes, lyrics/cover/playlist/manifest paths. " +
				"Existing destination files are never overwritten (collision suffixes are added). Actions list/status/cancel/retry/presets manage persistent export jobs; cancel keeps completed files and retry resumes unfinished items.",
			Annotations: actionAnnotations(false, false, true),
			InputSchema: objectSchema(map[string]any{
				"action":                 enumProp("Export action", "create", "preview", "list", "status", "cancel", "retry", "presets"),
				"id":                     stringProp("Export job id for status/cancel/retry"),
				"preset":                 stringProp("Export preset id (default tf-card-mp3), including saved custom presets"),
				"target":                 stringProp("Alias for preset"),
				"to":                     stringProp("Destination folder / TF card folder"),
				"destination":            stringProp("Alias for to"),
				"name":                   stringProp("Export name used for manifest/playlist files and playlist layout"),
				"bitrate":                numberProp("Lossy target bitrate in kbps (preset options; MP3 supports 128/192/256/320)"),
				"layout":                 enumProp("Folder layout", "flat", "artist_album", "playlist"),
				"embedCover":             boolProp("Embed JPEG cover art when available (default true)"),
				"sidecarLyrics":          boolProp("Write .lrc lyrics sidecar when available (default true)"),
				"playlistFile":           boolProp("Write relative .m3u8 playlist (default true)"),
				"asciiFilenames":         boolProp("Use ASCII-safe filenames for devices with limited menus"),
				"filenameTemplate":       stringProp("Filename template with {index}, {artist}, {title}, {album}"),
				"query":                  stringProp("Single search query to resolve"),
				"queries":                arrayProp("Batch search queries to resolve in the same export call"),
				"songs":                  songArrayProp("Explicit local/online song objects; passed unchanged"),
				"refs":                   arrayProp("Song refs in source:id form remembered from earlier find results"),
				"playlist":               stringProp("Local playlist/collection id or unique name"),
				"playlists":              arrayProp("Multiple local playlist/collection ids or names"),
				"toplist":                objectProp("Chart selector {source, id}"),
				"toplists":               arrayProp("Batch chart selectors {source, id}"),
				"album":                  objectProp("Online album selector {source, id}"),
				"albums":                 arrayProp("Batch online album selectors {source, id}"),
				"onlinePlaylists":        arrayProp("Online playlist selectors {source, id}"),
				"sources":                arrayProp("Sources used for query resolution"),
				"quality":                stringProp("Search quality for query resolution: studio (default) or any"),
				"limit":                  numberProp("Candidates per query (default 10)"),
				"continueOnError":        boolProp("Continue past failed selector items (default true)"),
				"library":                boolProp("Export the whole local library (optionally filtered by libraryQuery)"),
				"libraryQuery":           stringProp("Local filter query when library:true"),
				"localPaths":             arrayProp("Absolute local audio paths or local: song ids"),
				"downloadIds":            arrayProp("Finished download task ids to export"),
				"downloads":              boolProp("Export every finished download whose file still exists"),
				"queue":                  boolProp("Export the current playback queue"),
				"history":                boolProp("Export recent play history"),
				"historyLimit":           numberProp("Maximum history entries (default 50)"),
				"text":                   stringProp("Pasted song list, one 'artist - title' or title per line"),
				"m3uPath":                stringProp("M3U/M3U8 file path on the core machine"),
				"m3uPaths":               arrayProp("Multiple M3U/M3U8 file paths"),
				"m3uContent":             stringProp("Literal M3U/M3U8 playlist content"),
				"urls":                   arrayProp("Share links / supported music URLs to parse and export"),
				"dryRun":                 boolProp("Return the plan with count, size estimate, free space and warnings without writing files"),
				"wait":                   boolProp("Wait for completion with progress notifications and return final per-item results"),
				"timeoutSeconds":         numberProp("Wait timeout (default 1800)"),
				"allowInsufficientSpace": boolProp("Start even when the destination free-space check reports insufficient space"),
				"idempotencyKey":         stringProp("Stable key so retried export calls replay instead of creating duplicate jobs"),
				"refresh":                boolProp("For action=presets: bypass cached encoder capability probe"),
			}),
		},
		{
			Name:  "playlists",
			Title: "Manage playlists",
			Description: "Manage local playlists (collections) and import/export playlists. Regular playlists only hold local songs; favorites may hold online songs. " +
				"Import actions are dry runs unless create is supplied. Deleting a playlist requires confirm:true after the user agrees.",
			Annotations: actionAnnotations(false, true, false),
			InputSchema: objectSchema(map[string]any{
				"action":          enumProp("Playlist action", "list", "show", "create", "rename", "delete", "add", "remove_song", "import_list", "import_m3u", "export_m3u"),
				"id":              stringProp("Playlist id from action=list"),
				"name":            stringProp("Playlist name for create/rename"),
				"query":           stringProp("Single search phrase for action=add"),
				"queries":         arrayProp("Batch search phrases for action=add"),
				"songs":           songArrayProp("Explicit song objects for action=add"),
				"refs":            arrayProp("Song refs for action=add"),
				"sources":         arrayProp("Sources used for action=add search"),
				"quality":         stringProp("studio (default) or any for add search"),
				"limit":           numberProp("Candidates to search per query (default 10)"),
				"songId":          stringProp("Song id to remove with remove_song"),
				"source":          stringProp("Song source for remove_song; inferred when unambiguous"),
				"text":            stringProp("Pasted song list for import_list: one 'artist - title' or title per line"),
				"path":            stringProp("M3U/M3U8 file path on the core machine for import_m3u"),
				"create":          stringProp("Import into a new playlist with this name; omit for a dry run"),
				"collection":      stringProp("Collection id or unique name for export_m3u"),
				"queue":           boolProp("Export the current queue with export_m3u"),
				"confirm":         boolProp("Required true for destructive delete after user confirmation"),
				"continueOnError": boolProp("Continue past failed lines/items (default true)"),
				"idempotencyKey":  stringProp("Stable key for retried imports"),
			}, "action"),
		},
		{
			Name:  "library",
			Title: "Local library",
			Description: "Search the local music library, rescan roots, edit local metadata overrides, fill missing cover/lyrics from an online match, find duplicates, or quarantine duplicates/files. " +
				"Audio bytes are never rewritten; dedupe and trash are dry runs unless apply:true, and trash renames to *.trash instead of deleting. Batch completion accepts paths:[...].",
			Annotations: actionAnnotations(false, true, false),
			InputSchema: objectSchema(map[string]any{
				"action":          enumProp("Library action", "list", "scan", "meta", "complete", "duplicates", "dedupe", "trash"),
				"query":           stringProp("Filter local songs for action=list"),
				"offset":          numberProp("Pagination offset"),
				"limit":           numberProp("Maximum songs (default 50)"),
				"path":            stringProp("Absolute local path or local: song id for meta/complete"),
				"paths":           arrayProp("Local paths for complete (batch), dedupe or trash"),
				"songId":          stringProp("Alias for path"),
				"name":            stringProp("New title for action=meta"),
				"artist":          stringProp("New artist for action=meta"),
				"album":           stringProp("New album for action=meta"),
				"sources":         arrayProp("Sources for complete online search"),
				"quality":         stringProp("studio (default) or any for complete search"),
				"song":            objectProp("Explicit online song object for complete"),
				"apply":           boolProp("With dedupe/trash, actually quarantine instead of dry run"),
				"continueOnError": boolProp("Continue past failed paths (default true)"),
				"idempotencyKey":  stringProp("Stable key for retried library writes"),
			}, "action"),
		},
		{
			Name:  "player",
			Title: "Player and queue",
			Description: "Inspect or control the running player and edit its queue. Actions status/queue read state; play/pause/toggle/next/previous/stop/seek/volume send transport commands; " +
				"replace/append/insert/set/remove/jump/shuffle/clear edit the queue and return command + applied + resulting queue so no follow-up read is needed. Queue indices are zero-based.",
			Annotations: actionAnnotations(false, false, false),
			InputSchema: objectSchema(map[string]any{
				"action":        enumProp("Player action", "status", "queue", "play", "pause", "toggle", "next", "previous", "stop", "seek", "volume", "replace", "append", "insert", "set", "remove", "jump", "shuffle", "clear"),
				"position":      numberProp("Seek target in seconds"),
				"volumePercent": numberProp("Volume percentage 0-100"),
				"query":         stringProp("Single search phrase for replace/append/insert/set"),
				"queries":       arrayProp("Batch queries for queue edits"),
				"songs":         songArrayProp("Explicit song objects for queue edits"),
				"refs":          arrayProp("Song refs for queue edits"),
				"sources":       arrayProp("Sources for query resolution"),
				"quality":       stringProp("studio (default) or any for query resolution"),
				"index":         numberProp("Zero-based position for set/remove/jump or start position for replace"),
				"indices":       numberArrayProp("Zero-based positions to remove in one command"),
				"startIndex":    numberProp("Start position for replace (default 0)"),
				"loop":          enumProp("Repeat mode for replace", "none", "playlist", "track"),
				"enabled":       boolProp("For shuffle: true/false; omit to toggle"),
			}, "action"),
		},
		{
			Name:  "jobs",
			Title: "Download jobs",
			Description: "Inspect download tasks, wait for completion, or manage tasks without polling: action=wait blocks until the given task ids finish (or all active downloads when ids are omitted). " +
				"cancel removes a task from the list without deleting audio files; retry re-queues failed/interrupted tasks; repair fills missing lyrics/cover.",
			Annotations: actionAnnotations(false, true, false),
			InputSchema: objectSchema(map[string]any{
				"action":         enumProp("Download job action", "downloads", "wait", "cancel", "retry", "repair", "repair_all"),
				"status":         stringProp("Filter downloads by status: waiting, downloading, done, failed or canceled"),
				"ids":            arrayProp("Download task ids to wait for; omit to wait for all active tasks"),
				"id":             stringProp("Download task id for cancel/retry/repair"),
				"timeoutSeconds": numberProp("Wait timeout (default 180)"),
				"confirm":        boolProp("Required true for destructive cancel/remove after user confirmation"),
			}, "action"),
		},
		{
			Name:  "tools",
			Title: "Media toolbox",
			Description: "Desktop media toolbox: convert audio, trim clips, extract audio from video, and repair mojibake names/.lrc/local_meta. " +
				"Use action=capabilities first to check ffmpeg and output formats, then convert/trim/extract with an inputs array and wait:true. " +
				"Repair is preview-first and never rewrites audio bytes: repair_preview shows planned changes, repair_apply writes them and returns a rollback record, repair_rollback restores it. " +
				"Originals are never overwritten; outputs go to outputDir or the library's Soundisle/Toolbox folder.",
			Annotations: actionAnnotations(false, true, false),
			InputSchema: objectSchema(map[string]any{
				"action": enumProp(
					"Tool action",
					"capabilities", "inspect", "jobs", "convert", "trim", "extract",
					"repair_preview", "repair_apply", "repairs", "repair_rollback",
					"cancel", "retry", "remove", "clear",
				),
				"inputs":         arrayProp("Input file paths for convert, trim and extract (batch supported)"),
				"paths":          arrayProp("Local file paths for inspect or repair_*; accepts local: song ids"),
				"path":           stringProp("Single input path for inspect"),
				"outputDir":      stringProp("Output folder; defaults to the library's Soundisle/Toolbox"),
				"format":         enumProp("Output format", "mp3", "m4a", "flac", "wav", "ogg"),
				"bitrateKbps":    numberProp("Lossy bitrate in kbps (32-320); ignored for lossless formats"),
				"sampleRate":     numberProp("Sample rate in Hz, or 0 to keep the source rate"),
				"channels":       enumProp("Channel layout", "keep", "mono", "stereo"),
				"start":          stringProp("Trim start as mm:ss.mmm (or use startMs)"),
				"end":            stringProp("Trim end as mm:ss.mmm (or use endMs)"),
				"startMs":        numberProp("Trim start in milliseconds"),
				"endMs":          numberProp("Trim end in milliseconds"),
				"fadeInMs":       numberProp("Fade-in duration in milliseconds (0-5000)"),
				"fadeOutMs":      numberProp("Fade-out duration in milliseconds (0-5000)"),
				"track":          numberProp("Zero-based audio track index for extract (default 0)"),
				"title":          stringProp("Output title for extract; defaults to the container title or file name"),
				"ops":            arrayProp("Repair ops: rename, lrc, meta (default all)"),
				"conflict":       enumProp("Repair conflict policy when a rename target exists", "skip", "number", "abort"),
				"id":             stringProp("Job id for cancel/retry/remove, or repair record id for repair_rollback"),
				"status":         stringProp("Filter jobs by status: queued, running, done, failed or canceled"),
				"refresh":        boolProp("For capabilities: bypass the probe cache"),
				"wait":           boolProp("Wait until queued jobs finish before returning"),
				"timeoutSeconds": numberProp("Wait timeout (default 600)"),
			}, "action"),
		},
		{
			Name:  "system",
			Title: "System and settings",
			Description: "Read status/doctor/sources/settings, update settings (merges onto current values), read events or history/stats, and resolve stream URLs for one or many songs. " +
				"Settings are shared with the desktop app; events support a since cursor and long-poll waitSeconds; resolve accepts queries/queries[]/songs/refs in one batch call.",
			Annotations: actionAnnotations(false, false, false),
			InputSchema: objectSchema(map[string]any{
				"action":                   enumProp("System action", "status", "doctor", "sources", "settings", "update_settings", "events", "history", "stats", "resolve"),
				"since":                    numberProp("Event sequence to resume after"),
				"types":                    arrayProp("Event type filter, e.g. download.done or a bare prefix like download"),
				"waitSeconds":              numberProp("Event long-poll seconds (0-25)"),
				"limit":                    numberProp("Limit for history/resolution candidates"),
				"days":                     numberProp("For stats: recent-day window (0 = all retained history)"),
				"mode":                     enumProp("For history: recent (default) or stats", "recent", "stats"),
				"query":                    stringProp("Single search phrase for resolve"),
				"queries":                  arrayProp("Batch search phrases for resolve"),
				"songs":                    songArrayProp("Explicit song objects for resolve"),
				"refs":                     arrayProp("Song refs for resolve"),
				"sources":                  arrayProp("Sources for resolve query search"),
				"downloadDir":              stringProp("Folder new downloads are written to"),
				"filenameTemplate":         stringProp("File name pattern such as {artist} - {name}"),
				"embedLyrics":              boolProp("Download and cache lyrics/cover art"),
				"exportAssetsToSongFolder": boolProp("Also write .lrc/.cover files next to downloaded audio"),
				"assetCacheDir":            stringProp("Folder for cached lyrics/cover art"),
				"loudnessMode":             enumProp("Loudness normalisation", "off", "track", "queue", "album"),
				"loudnessTargetLufs":       numberProp("Target loudness in LUFS (-18..-12)"),
				"preferredQuality":         stringProp("Legacy quality alias: best, high or lossless"),
				"downloadProfile":          enumProp("Download quality profile", "compact", "standard", "high", "lossless", "best"),
				"downloadTier":             stringProp("Remembered exact download tier such as ultra or lossless; empty keeps the profile policy"),
				"preferredFormat":          stringProp("Optional target format preference such as mp3; empty means any"),
				"playbackQuality":          enumProp("Independent playback quality profile", "compact", "standard", "high", "lossless", "best"),
				"themeMode":                enumProp("Theme", "system", "light", "dark"),
				"continueOnError":          boolProp("For resolve: continue past failed items (default true)"),
			}, "action"),
		},
	}
	for i := range tools {
		tools[i].OutputSchema = actionOutputSchema(tools[i].Name)
	}
	return tools
}

func actionOutputSchema(name string) map[string]any {
	properties := map[string]any{
		"summary": map[string]any{"type": "object", "description": "Batch counts: requested, resolved, failed and action-specific fields."},
		"items":   arrayProp("Per-item status, song/ref, error code and hint"),
		"error":   objectProp("Structured error with code, hint and nextAction"),
	}
	for _, key := range []string{"songs", "tasks", "command", "queue", "player", "applied", "timedOut", "dryRun", "jobs", "presets", "job", "options"} {
		properties[key] = map[string]any{"description": "Action-specific result field " + key}
	}
	return map[string]any{
		"type":                 "object",
		"properties":           properties,
		"additionalProperties": true,
	}
}

func readOnlyAnnotations(openWorld bool) map[string]any {
	return map[string]any{
		"readOnlyHint":    true,
		"destructiveHint": false,
		"idempotentHint":  true,
		"openWorldHint":   openWorld,
	}
}

func actionAnnotations(readOnly, destructive, openWorld bool) map[string]any {
	return map[string]any{
		"readOnlyHint":    readOnly,
		"destructiveHint": destructive,
		"idempotentHint":  false,
		"openWorldHint":   openWorld,
	}
}

func objectSchema(properties map[string]any, required ...string) map[string]any {
	schema := map[string]any{
		"type":       "object",
		"properties": properties,
	}
	if len(required) > 0 {
		schema["required"] = required
	}
	return schema
}

func stringProp(description string) map[string]any {
	return map[string]any{"type": "string", "description": description}
}

func numberProp(description string) map[string]any {
	return map[string]any{"type": "number", "description": description}
}

func enumProp(description string, values ...string) map[string]any {
	return map[string]any{
		"type":        "string",
		"description": description,
		"enum":        values,
	}
}

func boolProp(description string) map[string]any {
	return map[string]any{"type": "boolean", "description": description}
}

func arrayProp(description string) map[string]any {
	return map[string]any{
		"type":        "array",
		"description": description,
		"items":       map[string]any{"type": "string"},
	}
}

func songArrayProp(description string) map[string]any {
	return map[string]any{
		"type":        "array",
		"description": description,
		"items":       map[string]any{"type": "object"},
	}
}

func numberArrayProp(description string) map[string]any {
	return map[string]any{
		"type":        "array",
		"description": description,
		"items":       map[string]any{"type": "number"},
	}
}

func objectProp(description string) map[string]any {
	return map[string]any{"type": "object", "description": description}
}

func stringArg(args map[string]any, key string) string {
	if args == nil {
		return ""
	}
	if value, ok := args[key].(string); ok {
		return value
	}
	return ""
}

func intArg(args map[string]any, key string, fallback int) int {
	if args == nil {
		return fallback
	}
	switch value := args[key].(type) {
	case float64:
		return int(value)
	case int:
		return value
	case json.Number:
		if parsed, err := value.Int64(); err == nil {
			return int(parsed)
		}
	}
	return fallback
}

// numberArg differs from intArg by reporting whether the key was present, so
// callers can distinguish "0" from "not supplied".
func numberArg(args map[string]any, key string) (float64, bool) {
	if args == nil {
		return 0, false
	}
	switch value := args[key].(type) {
	case float64:
		return value, true
	case int:
		return float64(value), true
	case json.Number:
		if parsed, err := value.Float64(); err == nil {
			return parsed, true
		}
	}
	return 0, false
}

func boolArg(args map[string]any, key string, fallback bool) bool {
	if args == nil {
		return fallback
	}
	if value, ok := args[key].(bool); ok {
		return value
	}
	return fallback
}

func stringListArg(args map[string]any, keys ...string) []string {
	if args == nil {
		return nil
	}
	var out []string
	for _, key := range keys {
		switch value := args[key].(type) {
		case string:
			out = append(out, splitList(value)...)
		case []any:
			for _, item := range value {
				if text, ok := item.(string); ok && text != "" {
					out = append(out, text)
				}
			}
		case []string:
			out = append(out, value...)
		}
	}
	return out
}

// intListArg reads a numeric array such as queue indices, accepting the
// float64 and json.Number shapes a JSON-RPC client may produce.
func intListArg(args map[string]any, key string) []int {
	if args == nil {
		return nil
	}
	raw, ok := args[key].([]any)
	if !ok {
		return nil
	}
	out := make([]int, 0, len(raw))
	for _, item := range raw {
		switch value := item.(type) {
		case float64:
			out = append(out, int(value))
		case int:
			out = append(out, value)
		case json.Number:
			if parsed, err := value.Int64(); err == nil {
				out = append(out, int(parsed))
			}
		}
	}
	return out
}
