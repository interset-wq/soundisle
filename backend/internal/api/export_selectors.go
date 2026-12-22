package api

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

type exportResolver struct {
	s           *Service
	ctx         context.Context
	req         *ExportRequest
	quality     string
	limit       int
	continueAll bool
	plan        actionSourcePlan
	items       []ExportItem
	seen        map[string]bool
	duplicates  int
}

func exportDedupeKey(song model.Song, input, kind string) string {
	if strings.TrimSpace(song.Source) != "" && strings.TrimSpace(song.ID) != "" {
		return "song\x00" + strings.ToLower(strings.TrimSpace(song.Source)) + "\x00" + strings.TrimSpace(song.ID)
	}
	if strings.EqualFold(song.Source, "local") {
		if path := exportSongPath(song); path != "" {
			return "path\x00" + strings.ToLower(filepath.Clean(path))
		}
	}
	if strings.TrimSpace(input) != "" {
		return "input\x00" + strings.ToLower(kind) + "\x00" + strings.TrimSpace(input)
	}
	return "meta\x00" + strings.ToLower(song.Name) + "\x00" + strings.ToLower(song.Artist)
}

func (r *exportResolver) fail(input, kind, code, message, hint string) {
	r.items = append(r.items, ExportItem{
		Input: input, Kind: kind, Status: "failed", Code: code, Error: message, Hint: hint,
	})
}

func (r *exportResolver) failErr(input, kind string, err error) {
	ae := asActionError(err)
	r.fail(input, kind, ae.Code, ae.Message, ae.Hint)
}

func (r *exportResolver) addSong(input, kind, folder string, song model.Song, sourcePath, taskID string) {
	songCopy := song
	r.s.rememberSongs([]model.Song{songCopy})
	key := exportDedupeKey(songCopy, input, kind)
	if key != "" && r.seen[key] {
		r.duplicates++
		ref := SongRef(songCopy)
		r.items = append(r.items, ExportItem{
			Input: input, Kind: kind, Ref: ref, Song: &songCopy, Folder: folder,
			SourcePath: sourcePath, DownloadTaskID: taskID,
			Status: "skipped", Code: "duplicate",
			Error: "duplicate of an earlier item in this export",
			Hint:  "Remove duplicate selectors or tracks; the first copy is kept",
		})
		return
	}
	if key != "" {
		r.seen[key] = true
	}
	r.items = append(r.items, ExportItem{
		Input: input, Kind: kind, Ref: SongRef(songCopy), Song: &songCopy, Folder: folder,
		SourcePath: sourcePath, DownloadTaskID: taskID, Status: "pending",
	})
}

func (r *exportResolver) addSongs(input, kind, folder string, songs []model.Song) {
	if len(songs) == 0 {
		r.fail(input, kind, "no_match", "selector returned no songs", "Choose a source/playlist/chart with tracks")
		return
	}
	for _, song := range songs {
		r.addSong(input, kind, folder, song, "", "")
	}
}

func validateExportSong(song model.Song) error {
	if strings.EqualFold(strings.TrimSpace(song.Source), "local") {
		if exportSongPath(song) == "" {
			return fmt.Errorf("local song %q has no file path", song.Name)
		}
		return nil
	}
	if strings.TrimSpace(song.Source) == "" || strings.TrimSpace(song.ID) == "" {
		return fmt.Errorf("each song needs at least source and id")
	}
	return nil
}

func exportSongPath(song model.Song) string {
	if song.Extra != nil {
		for _, key := range []string{"path", "filePath", "localPath"} {
			if path := strings.TrimSpace(song.Extra[key]); path != "" {
				return path
			}
		}
	}
	link := strings.TrimSpace(song.Link)
	if link == "" {
		link = strings.TrimSpace(song.URL)
	}
	if strings.HasPrefix(strings.ToLower(link), "local:") {
		return strings.TrimSpace(link[len("local:"):])
	}
	if strings.EqualFold(song.Source, "local") && link != "" &&
		!strings.HasPrefix(strings.ToLower(link), "http://") &&
		!strings.HasPrefix(strings.ToLower(link), "https://") &&
		!strings.HasPrefix(link, "/api/v1/") {
		return link
	}
	if strings.HasPrefix(strings.TrimSpace(song.ID), "local:") {
		return strings.TrimSpace(song.ID[len("local:"):])
	}
	return ""
}

func (s *Service) resolveExportSelectors(ctx context.Context, req ExportRequest) exportResolver {
	r := exportResolver{
		s: s, ctx: ctx, req: &req,
		seen:  map[string]bool{},
		items: make([]ExportItem, 0),
	}
	r.continueAll = continueOnError(req.ContinueOnErr)
	r.quality = strings.TrimSpace(req.Quality)
	if r.quality == "" {
		r.quality = "studio"
	}
	r.limit = req.Limit
	if r.limit <= 0 {
		r.limit = 10
	}
	r.plan = parseActionSources(req.Sources, true)
	if s.Library != nil {
		_, _ = s.Library.Scan()
	}

	// Explicit song objects.
	for _, song := range req.Songs {
		if err := validateExportSong(song); err != nil {
			ref := SongRef(song)
			r.fail(ref, "song", "invalid_arguments", err.Error(), "Pass the full song objects returned by search/find unchanged")
			if !r.continueAll {
				return r
			}
			continue
		}
		path := ""
		if strings.EqualFold(song.Source, "local") {
			path = exportSongPath(song)
		}
		r.addSong(SongRef(song), "song", req.Name, song, path, "")
	}

	// Refs remembered from earlier search/discovery/action results.
	for _, raw := range req.Refs {
		ref := strings.TrimSpace(raw)
		song, ok := s.lookupSongRef(ref)
		if !ok {
			r.fail(ref, "ref", "unknown_ref", fmt.Sprintf("unknown song ref %q", ref),
				"Use a ref from a previous search/find result, or pass the full song object in songs")
			if !r.continueAll {
				return r
			}
			continue
		}
		path := ""
		if strings.EqualFold(song.Source, "local") {
			path = exportSongPath(song)
		}
		r.addSong(ref, "ref", req.Name, song, path, "")
	}

	// Explicit local paths.
	for _, raw := range req.LocalPaths {
		path, err := normalizeActionPath(raw)
		if err != nil {
			r.fail(raw, "local_path", "invalid_arguments", err.Error(), "Pass an absolute local path or local: song id")
			if !r.continueAll {
				return r
			}
			continue
		}
		song, ok := s.localSongForPath(path)
		if !ok {
			r.fail(raw, "local_path", "no_local_match", "file was not found in the local library",
				"Run library scan or pass the exact path of an existing local audio file")
			if !r.continueAll {
				return r
			}
			continue
		}
		r.addSong(raw, "local_path", firstNonEmpty(req.Name, "Local Library"), song, path, "")
	}

	// Local playlists/collections.
	playlistSelectors := append([]string{}, req.Playlists...)
	if strings.TrimSpace(req.Playlist) != "" {
		playlistSelectors = append([]string{req.Playlist}, playlistSelectors...)
	}
	for _, selector := range playlistSelectors {
		selector = strings.TrimSpace(selector)
		if selector == "" {
			continue
		}
		collection, err := s.findCollectionByIdentifier(selector)
		if err != nil {
			r.failErr(selector, "playlist", err)
			if !r.continueAll {
				return r
			}
			continue
		}
		if len(collection.Songs) == 0 {
			r.fail(selector, "playlist", "no_match", "playlist has no songs", "Add local songs to the playlist first")
			if !r.continueAll {
				return r
			}
			continue
		}
		folder := firstNonEmpty(req.Name, collection.Name)
		for _, song := range collection.Songs {
			path := ""
			if strings.EqualFold(song.Source, "local") {
				path = exportSongPath(song)
			}
			r.addSong(selector, "playlist", folder, song, path, "")
		}
	}

	// Online playlists (source + id).
	for _, selector := range req.OnlinePlaylists {
		input := strings.TrimSpace(selector.Source) + "/" + strings.TrimSpace(selector.ID)
		if strings.TrimSpace(selector.Source) == "" || strings.TrimSpace(selector.ID) == "" {
			r.fail(input, "online_playlist", "invalid_arguments", "online playlist needs source and id",
				"Search or find playlists first, then pass {source, id}")
			if !r.continueAll {
				return r
			}
			continue
		}
		detail, err := s.PlaylistSongs(selector.Source, selector.ID)
		if err != nil {
			r.fail(input, "online_playlist", "provider_error", err.Error(),
				"Check the source/id or try refreshing the playlist")
			if !r.continueAll {
				return r
			}
			continue
		}
		folder := selector.ID
		if detail.Playlist != nil && strings.TrimSpace(detail.Playlist.Name) != "" {
			folder = detail.Playlist.Name
		}
		folder = firstNonEmpty(req.Name, folder)
		r.addSongs(input, "online_playlist", folder, detail.Songs)
	}

	// Charts.
	toplists := append([]ActionSelector{}, req.Toplists...)
	if req.Toplist != nil {
		toplists = append([]ActionSelector{*req.Toplist}, toplists...)
	}
	for _, selector := range toplists {
		input := strings.TrimSpace(selector.Source) + "/" + strings.TrimSpace(selector.ID)
		if strings.TrimSpace(selector.Source) == "" || strings.TrimSpace(selector.ID) == "" {
			r.fail(input, "toplist", "invalid_arguments", "toplist needs source and id",
				"List chart ids from find action=toplists first")
			if !r.continueAll {
				return r
			}
			continue
		}
		songs, err := s.TopListSongs(selector.Source, selector.ID)
		if err != nil {
			r.fail(input, "toplist", "provider_error", err.Error(),
				"List valid chart ids for this source and retry")
			if !r.continueAll {
				return r
			}
			continue
		}
		r.addSongs(input, "toplist", firstNonEmpty(req.Name, selector.ID), songs)
	}

	// Albums.
	albums := append([]ActionSelector{}, req.Albums...)
	if req.Album != nil {
		albums = append([]ActionSelector{*req.Album}, albums...)
	}
	for _, selector := range albums {
		input := strings.TrimSpace(selector.Source) + "/" + strings.TrimSpace(selector.ID)
		if strings.TrimSpace(selector.Source) == "" || strings.TrimSpace(selector.ID) == "" {
			r.fail(input, "album", "invalid_arguments", "album needs source and id",
				"Search type=album to list album ids first")
			if !r.continueAll {
				return r
			}
			continue
		}
		detail, err := s.AlbumSongs(selector.Source, selector.ID)
		if err != nil {
			r.fail(input, "album", "provider_error", err.Error(),
				"Search type=album to list valid album ids")
			if !r.continueAll {
				return r
			}
			continue
		}
		folder := selector.ID
		if detail.Playlist != nil && strings.TrimSpace(detail.Playlist.Name) != "" {
			folder = detail.Playlist.Name
		}
		folder = firstNonEmpty(req.Name, folder)
		r.addSongs(input, "album", folder, detail.Songs)
	}

	// Finished downloads by id, plus optionally every finished download.
	downloadTasks := s.Downloads.List()
	byID := make(map[string]DownloadTask, len(downloadTasks))
	for _, task := range downloadTasks {
		byID[task.ID] = task
	}
	for _, raw := range req.DownloadIDs {
		id := strings.TrimSpace(raw)
		task, ok := byID[id]
		if !ok {
			r.fail(id, "download", "not_found", fmt.Sprintf("download task %q not found", id),
				"Call jobs action=downloads to list task ids")
			if !r.continueAll {
				return r
			}
			continue
		}
		if task.Status != "done" || task.Path == "" || !fileExists(task.Path) {
			code := "not_ready"
			message := fmt.Sprintf("download task %q is %s", id, task.Status)
			if task.Status == "done" {
				code = "file_missing"
				message = fmt.Sprintf("downloaded file for task %q no longer exists", id)
			}
			r.fail(id, "download", code, message, "Wait for the download to finish or run jobs action=retry before exporting")
			if !r.continueAll {
				return r
			}
			continue
		}
		r.addSong(id, "download", firstNonEmpty(req.Name, "Downloads"), task.Song, task.Path, task.ID)
	}
	if req.Downloads {
		added := 0
		for _, task := range downloadTasks {
			if task.Status != "done" || task.Path == "" || !fileExists(task.Path) {
				continue
			}
			r.addSong(task.ID, "download", firstNonEmpty(req.Name, "Downloads"), task.Song, task.Path, task.ID)
			added++
		}
		if added == 0 {
			r.fail("downloads", "downloads", "no_match", "no finished downloads with files on disk",
				"Download tracks first or pass downloadIds")
		}
	}

	// Current playback queue.
	if req.Queue {
		snapshot := s.Player.Snapshot()
		folder := firstNonEmpty(req.Name, "Queue")
		if len(snapshot.Queue) == 0 {
			r.fail("queue", "queue", "no_match", "playback queue is empty", "Play or queue songs first")
		} else {
			for _, song := range snapshot.Queue {
				path := ""
				if strings.EqualFold(song.Source, "local") {
					path = exportSongPath(song)
				}
				r.addSong("queue", "queue", folder, song, path, "")
			}
		}
	}

	// Play history.
	if req.History {
		limit := req.HistoryLimit
		if limit <= 0 {
			limit = 50
		}
		entries := s.History.List(limit)
		added := 0
		for _, entry := range entries {
			if entry.Song == nil {
				continue
			}
			path := ""
			if strings.EqualFold(entry.Song.Source, "local") {
				path = exportSongPath(*entry.Song)
			}
			r.addSong("history", "history", firstNonEmpty(req.Name, "History"), *entry.Song, path, "")
			added++
		}
		if added == 0 {
			r.fail("history", "history", "no_match", "play history is empty", "No history yet; play some songs first")
		}
	}

	// Entire local library, optionally filtered by a local query.
	if req.Library {
		songs := s.Library.Songs("", 0, 0)
		if strings.TrimSpace(req.LibraryQuery) != "" {
			songs = rankLocalSongs(songs, req.LibraryQuery)
		}
		if len(songs) == 0 {
			r.fail("library", "library", "no_local_match", "no local library songs matched",
				"Run library scan or change libraryQuery")
		} else {
			folder := firstNonEmpty(req.Name, "Local Library")
			for _, song := range songs {
				r.addSong(firstNonEmpty(exportSongPath(song), SongRef(song)), "library", folder, song, exportSongPath(song), "")
			}
		}
	}

	// Share links / URLs.
	for _, raw := range req.URLs {
		urlValue := strings.TrimSpace(raw)
		if urlValue == "" {
			continue
		}
		detail, err := s.ParseLink(urlValue)
		if err != nil {
			r.fail(urlValue, "url", "parse_failed", err.Error(),
				"Verify the share link or pass the song objects returned by find")
			if !r.continueAll {
				return r
			}
			continue
		}
		folder := firstNonEmpty(req.Name, "URL")
		if detail.Playlist != nil && strings.TrimSpace(detail.Playlist.Name) != "" {
			folder = firstNonEmpty(req.Name, detail.Playlist.Name)
		}
		r.addSongs(urlValue, "url", folder, detail.Songs)
	}

	// M3U/M3U8 files and literal M3U content.
	m3uSources := make([]struct{ label, content, dir string }, 0)
	paths := append([]string{}, req.M3UPaths...)
	if strings.TrimSpace(req.M3UPath) != "" {
		paths = append([]string{req.M3UPath}, paths...)
	}
	for _, rawPath := range paths {
		path := strings.TrimSpace(rawPath)
		if path == "" {
			continue
		}
		raw, err := os.ReadFile(path)
		if err != nil {
			r.fail(path, "m3u", "invalid_arguments", "cannot read the M3U file: "+err.Error(),
				"Check the path on the core machine")
			if !r.continueAll {
				return r
			}
			continue
		}
		abs, _ := filepath.Abs(path)
		name := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
		m3uSources = append(m3uSources, struct{ label, content, dir string }{name, decodeTextBytes(raw), filepath.Dir(abs)})
	}
	if strings.TrimSpace(req.M3UContent) != "" {
		label := firstNonEmpty(req.Name, "M3U")
		m3uSources = append(m3uSources, struct{ label, content, dir string }{label, req.M3UContent, s.DataDir})
	}
	for _, source := range m3uSources {
		entries := m3uEntries(source.content)
		if len(entries) == 0 {
			r.fail(source.label, "m3u", "invalid_arguments", "no recognizable tracks in the M3U content",
				"Check that the playlist contains audio paths or share links")
			if !r.continueAll {
				return r
			}
			continue
		}
		folder := firstNonEmpty(req.Name, source.label)
		for _, entry := range entries {
			if path, local := resolveM3UTrack(entry, source.dir); local {
				song, ok := s.Library.SongByPath(path)
				if !ok {
					song, ok = s.localSongForPath(path)
				}
				if !ok {
					r.fail(entry, "m3u", "no_local_match", "file was not found in the local library",
						"Run library scan or fix the path in the M3U file")
					if !r.continueAll {
						return r
					}
					continue
				}
				r.addSong(entry, "m3u", folder, song, path, "")
				continue
			}
			if DetectSource(entry) == "" {
				r.fail(entry, "m3u", "unsupported_url", "M3U entry is not a supported music link",
					"Use local audio paths or share links that Soundisle can parse")
				if !r.continueAll {
					return r
				}
				continue
			}
			detail, err := s.ParseLink(entry)
			if err != nil {
				r.fail(entry, "m3u", "parse_failed", err.Error(),
					"Verify the share link or replace it with a local path")
				if !r.continueAll {
					return r
				}
				continue
			}
			for _, song := range detail.Songs {
				r.addSong(entry, "m3u", folder, song, "", "")
			}
		}
	}

	// Pasted song list: one "artist - title" or title per line.
	if strings.TrimSpace(req.Text) != "" {
		folder := firstNonEmpty(req.Name, "Pasted List")
		for _, raw := range strings.Split(req.Text, "\n") {
			line := strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
			if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
				continue
			}
			var song model.Song
			var err error
			if local, ok := s.findLocalSong(line); ok {
				song = local
			} else if r.plan.localOnly {
				err = newActionError(422, "no_local_match", fmt.Sprintf("no local match for %q", line),
					"Download the track or add a local file, or allow online sources")
			} else {
				song, err = s.searchTrustworthySong(ctx, line, r.plan.online, r.quality, r.limit)
			}
			if err != nil {
				r.failErr(line, "text", err)
				if !r.continueAll {
					return r
				}
				continue
			}
			path := ""
			if strings.EqualFold(song.Source, "local") {
				path = exportSongPath(song)
			}
			r.addSong(line, "text", folder, song, path, "")
		}
	}

	// Search queries: resolve local-first (or online when sources exclude local).
	queries := make([]string, 0)
	if q := strings.TrimSpace(req.Query); q != "" {
		queries = append(queries, q)
	}
	seenQuery := map[string]bool{}
	for _, q := range queries {
		seenQuery[q] = true
	}
	for _, raw := range req.Queries {
		q := strings.TrimSpace(raw)
		if q != "" && !seenQuery[q] {
			seenQuery[q] = true
			queries = append(queries, q)
		}
	}
	for _, query := range queries {
		folder := firstNonEmpty(req.Name, "Search")
		var song model.Song
		var err error
		if r.plan.allowLocal {
			if local, ok := s.findLocalSong(query); ok {
				song = local
			} else if r.plan.localOnly {
				err = newActionError(422, "no_local_match", fmt.Sprintf("no local match for %q", query),
					"Download the song first or remove the local-only source filter")
			}
		}
		if strings.TrimSpace(song.ID) == "" && err == nil {
			if r.plan.localOnly {
				err = newActionError(422, "no_local_match", fmt.Sprintf("no local match for %q", query),
					"Download the song first or remove the local-only source filter")
			} else {
				song, err = s.searchTrustworthySong(ctx, query, r.plan.online, r.quality, r.limit)
			}
		}
		if err != nil {
			r.failErr(query, "query", err)
			if !r.continueAll {
				return r
			}
			continue
		}
		path := ""
		if strings.EqualFold(song.Source, "local") {
			path = exportSongPath(song)
		}
		r.addSong(query, "query", folder, song, path, "")
	}
	return r
}

func (r exportResolver) summary() ExportSummary {
	summary := ExportSummary{Requested: len(r.items), Duplicates: r.duplicates}
	for _, item := range r.items {
		switch item.Status {
		case "pending":
			summary.Resolved++
		case "failed":
			summary.Failed++
		case "skipped":
			summary.Skipped++
		}
	}
	return summary
}
