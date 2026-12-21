package main

import "encoding/json"

func mcpTools() []mcpTool {
	return []mcpTool{
		{
			Name:        "search",
			Description: "Search songs across music sources. Results are ranked with studio recordings first; pass quality=studio to drop live/remix/ringtone versions.",
			InputSchema: objectSchema(map[string]any{
				"query":   stringProp("Search keywords, e.g. 周杰伦 七里香"),
				"sources": arrayProp("Source ids such as qq, kugou, netease. Defaults to the configured sources."),
				"type":    stringProp("song (default), playlist or album"),
				"limit":   numberProp("Maximum results (default 20)"),
				"quality": stringProp("studio to drop inferior versions"),
			}, "query"),
		},
		{
			Name:        "download",
			Description: "Download one or more songs. Provide query to pick the best studio match, or songs with explicit song objects from search. Strict matching prevents silently substituting a live/remix/unrelated track.",
			InputSchema: objectSchema(map[string]any{
				"query":          stringProp("Search keywords when songs is not supplied"),
				"songs":          songArrayProp("Explicit song objects returned by search"),
				"sources":        arrayProp("Source ids used for query search"),
				"limit":          numberProp("Candidates to search (default 10)"),
				"quality":        stringProp("studio (default) or any"),
				"minBitrate":     numberProp("Hard floor in kbps; versions below it fail instead of being saved"),
				"preferLossless": boolProp("Prefer flac/wav/ape when available (lossy is still used as fallback)"),
				"wait":           boolProp("Wait for completion before returning"),
				"timeoutSeconds": numberProp("Wait timeout (default 180)"),
			}),
		},
		{
			Name:        "downloads",
			Description: "List download tasks and whether the audio came from another source via fallback.",
			InputSchema: objectSchema(map[string]any{
				"status": stringProp("done, failed, waiting or downloading"),
			}),
		},
		{
			Name:        "download_manage",
			Description: "Manage download tasks without deleting audio files: cancel removes a task from the list, retry re-queues a failed or interrupted task, repair fetches missing lyrics/cover for one task, repair_all does it for every finished task that needs it.",
			InputSchema: objectSchema(map[string]any{
				"action": enumProp("cancel, retry, repair or repair_all", "cancel", "retry", "repair", "repair_all"),
				"id":     stringProp("Download task id from downloads"),
			}, "action"),
		},
		{
			Name:        "settings",
			Description: "Read or update installation preferences shared with the desktop app: download folder, filename template, asset caching, default search sources, preferred quality and theme. Updates merge onto the current values. Lyrics and covers live in the app's asset cache by default; exportAssetsToSongFolder writes .lrc/.cover files next to audio for other players.",
			InputSchema: objectSchema(map[string]any{
				"action":           enumProp("get (default) or update", "get", "update"),
				"downloadDir":      stringProp("Folder new downloads are written to"),
				"filenameTemplate": stringProp("File name pattern such as {artist} - {name}"),
				"embedLyrics":      boolProp("Download and cache lyrics/cover art"),
				"exportAssetsToSongFolder": boolProp(
					"Also write .lrc/.cover files next to downloaded audio",
				),
				"assetCacheDir": stringProp("Folder for cached lyrics/cover art"),
				"loudnessMode": enumProp(
					"Loudness normalisation: off, track or album",
					"off", "track", "album",
				),
				"loudnessTargetLufs": numberProp("Target loudness in LUFS (-18..-12)"),
				"sources":            arrayProp("Default search sources, e.g. qq, kugou, netease"),
				"preferredQuality":   stringProp("Preferred download quality, e.g. best or studio"),
				"themeMode":          enumProp("system, light or dark", "system", "light", "dark"),
			}),
		},
		{
			Name:        "discover",
			Description: "Browse like the desktop home page instead of only searching: recommendations, charts, chart songs, categories, category playlists, hot songs and the signed-in user's playlists. Combine with playlist/add or download using the returned objects.",
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("recommend (default), toplists, categories, category, hot or user", "recommend", "toplists", "categories", "category", "hot", "user"),
				"source":  stringProp("Source id such as netease, qq or kugou"),
				"sources": arrayProp("Sources for toplists/categories; defaults to the configured set"),
				"id":      stringProp("Chart id for toplists, or category id for category"),
				"page":    numberProp("Category page"),
				"limit":   numberProp("Maximum songs or playlists"),
			}),
		},
		{
			Name:        "library",
			Description: "List the local music library, or rescan the configured folders.",
			InputSchema: objectSchema(map[string]any{
				"query":  stringProp("Filter local songs"),
				"offset": numberProp("Pagination offset"),
				"limit":  numberProp("Maximum songs (default 50)"),
				"scan":   boolProp("Rescan the music folders first"),
			}),
		},
		{
			Name:        "playlists",
			Description: "Manage the app's local playlists (collections). Use action=list to find ids, action=add with a query or explicit songs, and action=remove_song to take one song out. favorites is the built-in liked-songs playlist.",
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("list, show, create, rename, delete, add or remove_song", "list", "show", "create", "rename", "delete", "add", "remove_song"),
				"id":      stringProp("Playlist id from action=list"),
				"name":    stringProp("Playlist name for create or rename"),
				"query":   stringProp("Search keywords for add when songs is not supplied"),
				"songs":   songArrayProp("Explicit song objects from search for add"),
				"sources": arrayProp("Source ids used for add search"),
				"limit":   numberProp("Candidates to search (default 10)"),
				"quality": stringProp("studio (default) or any, for add search"),
				"songId":  stringProp("Song id to remove with remove_song"),
				"source":  stringProp("Song source for remove_song; inferred when unambiguous"),
			}, "action"),
		},
		{
			Name:        "history",
			Description: "Recent plays and play-count stats from the desktop player. Use mode=recent (default) for the latest entries and mode=stats for aggregated counts, e.g. to ground recommendations in what the user actually plays.",
			InputSchema: objectSchema(map[string]any{
				"mode":  enumProp("recent (default) or stats", "recent", "stats"),
				"limit": numberProp("Maximum recent entries (default 50)"),
			}),
		},
		{
			Name:        "export_m3u",
			Description: "Write a song list as an extended .m3u8 playlist that other players (foobar2000, VLC, MusicPlayer2) can open. Pick exactly one source: collection (id or unique name), queue, or songs (a JSON array, either inline or a path on the core machine). The file lands in the core data directory under exports/ and the returned path is absolute.",
			InputSchema: objectSchema(map[string]any{
				"collection": stringProp("Collection id or unique name to export"),
				"queue":      boolProp("Export the current play queue"),
				"songs":      stringProp("JSON array of song objects to export"),
				"songsFile":  stringProp("Path on the core machine to a JSON song array file"),
				"name":       stringProp("Playlist name; defaults to the collection name or 播放队列"),
			}),
		},
		{
			Name:        "import_m3u",
			Description: "Read an .m3u/.m3u8 playlist file on the core machine and match its entries against the local library. Returns matched songs plus the entries that were not found, so the user can see what is missing. Nothing is saved unless create is passed, and only local files can match: online links are skipped and counted separately.",
			InputSchema: objectSchema(map[string]any{
				"path":   stringProp("Absolute path of the playlist file on the core machine"),
				"create": stringProp("Name of a new playlist to save the matched songs into; omit for a dry run"),
			}),
		},
		{
			Name:        "import_list",
			Description: "Import a pasted text list of songs into a new playlist: one song per line as 'artist - title' or a bare title. Each line is searched online and the first result wins, so keep lines specific. The default is a dry run returning the per-line match report; pass create to save the matched songs into a new playlist.",
			InputSchema: objectSchema(map[string]any{
				"text":   stringProp("The list content, one song per line; '#' or '//' lines are ignored"),
				"create": stringProp("Name of a new playlist to save the matched songs into; omit for a dry run"),
				"limit":  numberProp("Search candidates considered per line (default 3)"),
			}),
		},
		{
			Name:        "status",
			Description: "Show the core version, base URL, data directory and discovery file.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "doctor",
			Description: "Diagnose why a request may fail: core health, discovery file, data/download directory write access, library, desktop-app connection, available sources and login cookies. Failures are reported as checks instead of aborting the whole report.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "sources",
			Description: "List available music sources and the default search set.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "resolve",
			Description: "Resolve a song to a temporary playable stream URL and report whether another source was used.",
			InputSchema: objectSchema(map[string]any{
				"query":   stringProp("Search keywords when song is not supplied"),
				"song":    objectProp("Explicit song object from search"),
				"sources": arrayProp("Source ids used for query search"),
				"limit":   numberProp("Candidates to search (default 10)"),
			}),
		},
		{
			Name:        "player_status",
			Description: "Show what the running player (the desktop app, or a core started with --headless) is playing: current song, play/pause, position, duration, volume and queue position.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "player_control",
			Description: "Control playback in the running player (the desktop app, or a core started with --headless). Use player_status first to check whether it is connected.",
			InputSchema: objectSchema(map[string]any{
				"action":        enumProp("play, pause, toggle, next, previous, stop, seek or volume", "play", "pause", "toggle", "next", "previous", "stop", "seek", "volume"),
				"position":      numberProp("Seek target in seconds (only for seek)"),
				"volumePercent": numberProp("Volume percentage 0-100 (only for volume)"),
			}, "action"),
		},
		{
			Name:        "library_cleanup",
			Description: "Find duplicates or quarantine explicit local files. action=dedupe keeps the lossless/largest copy and renames extras to *.dup; action=trash renames the given paths to *.trash. Both default to a dry run; pass apply=true only after the user agrees. Trash never hard-deletes audio and rejects files outside the music roots.",
			InputSchema: objectSchema(map[string]any{
				"action": enumProp("duplicates (default), dedupe or trash", "duplicates", "dedupe", "trash"),
				"apply":  boolProp("With action=dedupe/trash, actually rename instead of dry run"),
				"paths":  arrayProp("Local paths or local: song ids for action=trash"),
			}),
		},
		{
			Name:        "library_edit",
			Description: "Edit one local track without rewriting audio: action=meta overrides artist/title/album in the library, action=complete fetches missing cover and lyrics from an online match. Accepts a filesystem path or the local: song id from library.",
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("meta (default) or complete", "meta", "complete"),
				"path":    stringProp("Absolute path or local: song id from library"),
				"songId":  stringProp("Alias for path"),
				"name":    stringProp("New title for action=meta"),
				"artist":  stringProp("New artist for action=meta"),
				"album":   stringProp("New album for action=meta"),
				"query":   stringProp("Online search keywords for action=complete; inferred from the local tags when omitted"),
				"sources": arrayProp("Sources for the complete search"),
				"song":    objectProp("Explicit online song object for action=complete"),
				"quality": stringProp("studio (default) or any, for the complete search"),
				"limit":   numberProp("Candidates to search (default 10)"),
			}),
		},
		{
			Name:        "wait_downloads",
			Description: "Wait until the given download ids finish, or until no download is active when ids is empty. Returns the final tasks and timedOut instead of making the agent poll.",
			InputSchema: objectSchema(map[string]any{
				"ids":            arrayProp("Download task ids to wait for; omit to wait for all active tasks"),
				"timeoutSeconds": numberProp("Wait timeout (default 180)"),
			}),
		},
		{
			Name:        "events",
			Description: "Read recent core events, or long-poll for new ones. Types are download.queued/started/progress/done/failed/canceled, tools.queued/started/progress/done/failed/canceled, playback.changed, settings.changed and collection.changed. Pass the returned cursor back as since so nothing is missed.",
			InputSchema: objectSchema(map[string]any{
				"since":       numberProp("Sequence number to resume after; omit for live-only"),
				"types":       arrayProp("Filter, e.g. download.done or a bare prefix like download"),
				"waitSeconds": numberProp("Long-poll seconds (0-25, default 0)"),
				"limit":       numberProp("Maximum events to return (default 200)"),
			}),
		},
		{
			Name:        "queue_status",
			Description: "Show the running player's playback queue: songs, current index, loop mode and shuffle. queue_control already returns the resulting queue, so use this only when you need a fresh read.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "queue_control",
			Description: "Edit the running player's queue and get the result back. action=replace with songs or query starts playing from scratch; append/insert add songs; set replaces one entry in place; remove takes index or indices; jump uses a zero-based index. Indexes are zero-based and match the queue array. Returns {command, applied, queue} so no follow-up queue_status is needed. Works even when nothing is playing.",
			InputSchema: objectSchema(map[string]any{
				"action":     enumProp("replace, append, insert, set, remove, jump, next, previous, shuffle or clear", "replace", "append", "insert", "set", "remove", "jump", "next", "previous", "shuffle", "clear"),
				"songs":      songArrayProp("Explicit song objects from search; batch replace/append/insert/set"),
				"query":      stringProp("Search keywords when songs is not supplied"),
				"sources":    arrayProp("Source ids for query search"),
				"limit":      numberProp("Candidates to search (default 10)"),
				"quality":    stringProp("studio (default) or any, for query search"),
				"index":      numberProp("Zero-based position for set/remove/jump, or insert position for insert"),
				"indices":    numberArrayProp("Remove several zero-based positions in one atomic edit"),
				"startIndex": numberProp("Start position for replace (default 0)"),
				"loop":       enumProp("Repeat mode applied with replace", "none", "playlist", "track"),
				"enabled":    boolProp("For shuffle: true to enable, false to disable; omit to toggle"),
			}, "action"),
		},
		{
			Name: "tools",
			Description: "Desktop media toolbox: convert audio, trim clips, extract audio from video, and repair mojibake names/.lrc/local_meta. " +
				"Use action=capabilities first to check ffmpeg and output formats, then convert/trim/extract with wait=true to get finished jobs and output paths. " +
				"Jobs list shows id/status/progress/error/input/output; cancel/retry/remove/clear manage them. " +
				"Repair is preview-first and never rewrites audio bytes: repair_preview shows planned changes, repair_apply writes them and returns a rollback record, repair_rollback restores it. " +
				"Originals are never overwritten; outputs go to outputDir or the library's Soundisle/Toolbox folder.",
			InputSchema: objectSchema(map[string]any{
				"action": enumProp(
					"capabilities, inspect, jobs, convert, trim, extract, repair_preview, repair_apply, repairs, repair_rollback, cancel, retry, remove or clear",
					"capabilities", "inspect", "jobs", "convert", "trim", "extract",
					"repair_preview", "repair_apply", "repairs", "repair_rollback",
					"cancel", "retry", "remove", "clear",
				),
				"inputs":         arrayProp("Input file paths for convert, trim and extract"),
				"paths":          arrayProp("Local file paths for inspect or repair_*; accepts local: song ids"),
				"path":           stringProp("Single input path for inspect"),
				"outputDir":      stringProp("Output folder; defaults to the library's Soundisle/Toolbox"),
				"format":         enumProp("Output format: mp3, m4a, flac, wav or ogg (extract: mp3, m4a, flac, wav)", "mp3", "m4a", "flac", "wav", "ogg"),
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

// intListArg reads a numeric array such as queue_control indices, accepting the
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
