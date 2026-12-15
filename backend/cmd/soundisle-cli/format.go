package main

import (
	"fmt"
	"sort"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func formatDuration(seconds int) string {
	if seconds <= 0 {
		return "--:--"
	}
	return fmt.Sprintf("%02d:%02d", seconds/60, seconds%60)
}

func formatSong(index int, song model.Song) string {
	prefix := ""
	if index > 0 {
		prefix = fmt.Sprintf("%2d. ", index)
	}
	source := song.Source
	if source == "" {
		source = "?"
	}
	extra := ""
	if song.Bitrate > 0 {
		extra += fmt.Sprintf(" %dkbps", song.Bitrate)
	}
	if song.IsVIP {
		extra += " VIP"
	}
	if song.Extra != nil && (song.Extra["preview"] == "true" || song.Extra["preview_only"] == "true") {
		extra += " 试听"
	}
	album := ""
	if song.Album != "" {
		album = " · " + song.Album
	}
	return fmt.Sprintf("%s%s - %s [%s] %s%s%s", prefix, song.Artist, song.Name, source, formatDuration(song.Duration), album, extra)
}

func printSearch(resp SearchResponse) {
	if len(resp.Results) > 0 {
		for i, song := range resp.Results {
			fmt.Println(formatSong(i+1, song))
		}
		if resp.Total > len(resp.Results) {
			fmt.Printf("... %d more results\n", resp.Total-len(resp.Results))
		}
		return
	}
	empty := true
	for _, group := range resp.Groups {
		if group.Error != "" {
			fmt.Printf("[%s] error: %s\n", group.Source, group.Error)
			continue
		}
		for i, song := range group.Songs {
			empty = false
			fmt.Println(formatSong(i+1, song))
		}
		for i, list := range group.Playlists {
			empty = false
			fmt.Printf("%2d. %s [%s] %d tracks\n", i+1, list.Name, group.Source, list.TrackCount)
		}
	}
	if empty {
		fmt.Println("no results")
	}
}

func printDownloadQueued(resp DownloadResponse) {
	if len(resp.Tasks) == 0 {
		fmt.Println("nothing queued (already downloaded)")
		return
	}
	for _, task := range resp.Tasks {
		fmt.Printf("queued %s  %s - %s  [%s]\n", shortID(task.ID), task.Artist, task.Name, task.Status)
	}
	if dir := downloadTargetDir(resp.Tasks); dir != "" {
		fmt.Printf("saving to: %s\n", dir)
	}
	if resp.Skipped > 0 {
		fmt.Printf("%d already downloaded, skipped\n", resp.Skipped)
	}
	fmt.Println("check with: soundisle downloads")
}

// downloadTargetDir reports the folder the queued tasks will be written to. The
// user can change it in the app UI, so spelling it out keeps an agent from
// looking in the old default folder and reporting a false failure.
func downloadTargetDir(tasks []coreapi.DownloadTask) string {
	for _, task := range tasks {
		if task.Dir != "" {
			return task.Dir
		}
	}
	return ""
}

type progressTracker struct {
	last map[string]string
}

func (p *progressTracker) print(snapshot DownloadsResponse, ids []string) {
	if p.last == nil {
		p.last = map[string]string{}
	}
	wanted := map[string]bool{}
	for _, id := range ids {
		wanted[id] = true
	}
	for _, task := range snapshot.Tasks {
		if !wanted[task.ID] {
			continue
		}
		line := task.Status
		if task.Status == "downloading" && task.Total > 0 {
			line = fmt.Sprintf("downloading %d%%", task.Received*100/task.Total)
		}
		if task.Error != "" {
			line += ": " + task.Error
		}
		if p.last[task.ID] == line {
			continue
		}
		p.last[task.ID] = line
		fmt.Printf("  %s %s - %s: %s\n", shortID(task.ID), task.Artist, task.Name, line)
	}
}

func printDownloads(resp DownloadsResponse, status string) {
	tasks := resp.Tasks
	if status != "" {
		filtered := tasks[:0]
		for _, task := range tasks {
			if task.Status == status {
				filtered = append(filtered, task)
			}
		}
		tasks = filtered
	}
	if len(tasks) == 0 {
		if status != "" {
			fmt.Printf("no %s downloads\n", status)
		} else {
			fmt.Println("no downloads")
		}
		return
	}
	// Newest first, matching the app's download centre.
	sort.SliceStable(tasks, func(i, j int) bool {
		return tasks[i].CreatedAt.After(tasks[j].CreatedAt)
	})
	for _, task := range tasks {
		progress := ""
		if task.Total > 0 && task.Status == "downloading" {
			progress = fmt.Sprintf(" %d%%", task.Received*100/task.Total)
		}
		note := ""
		if task.Fallback {
			note = fmt.Sprintf(" (from %s: %s)", firstNonEmpty(task.ActualSource, "other"), firstNonEmpty(task.ActualArtist, "?"))
		}
		if task.Lossless {
			note += " lossless"
		} else if task.ActualBitrate > 0 {
			note += fmt.Sprintf(" %dkbps", task.ActualBitrate)
		}
		if task.Preview {
			note += " preview"
		}
		if task.Reused {
			// No bytes were fetched; the earlier download already held this
			// exact track, so its lyrics and cover were left alone.
			note += " reused existing file"
		}
		errorText := ""
		if task.Error != "" {
			errorText = "  " + task.Error
		}
		fmt.Printf("%s  %-11s %s - %s%s%s%s\n",
			shortID(task.ID), task.Status, task.Artist, task.Name, progress, note, errorText)
	}
	if len(resp.Downloaded) > 0 {
		fmt.Printf("%d tracks already on disk\n", len(resp.Downloaded))
	}
}

func printLibrary(resp LibraryResponse) {
	if len(resp.Songs) == 0 {
		fmt.Println("no local songs")
		return
	}
	for i, song := range resp.Songs {
		fmt.Println(formatSong(i+1, song))
	}
	if resp.Total > len(resp.Songs) {
		fmt.Printf("... %d more\n", resp.Total-len(resp.Songs))
	}
}

func printArtist(detail coreapi.ArtistDetail) {
	profile := detail.Profile
	title := firstNonEmpty(profile.Name, "unknown artist")
	if profile.Alias != "" {
		title += " (" + profile.Alias + ")"
	}
	if profile.Source != "" {
		title += "  [" + profile.Source + "]"
	}
	fmt.Println(title)
	counts := make([]string, 0, 4)
	if profile.SongCount > 0 {
		counts = append(counts, fmt.Sprintf("%d songs", profile.SongCount))
	}
	if profile.AlbumCount > 0 {
		counts = append(counts, fmt.Sprintf("%d albums", profile.AlbumCount))
	}
	if profile.MVCount > 0 {
		counts = append(counts, fmt.Sprintf("%d MV", profile.MVCount))
	}
	if profile.Fans > 0 {
		counts = append(counts, fmt.Sprintf("%d fans", profile.Fans))
	}
	if len(counts) > 0 {
		fmt.Println(strings.Join(counts, " · "))
	}
	if profile.Link != "" {
		fmt.Println(profile.Link)
	}
	for i, song := range detail.Songs {
		fmt.Println(formatSong(i+1, song))
	}
	if len(detail.Songs) == 0 {
		fmt.Println("no hot songs")
	}
	switch {
	case len(detail.Albums) == 0:
	case detail.DerivedAlbums:
		fmt.Printf("%d albums inferred from these songs (soundisle artist %q --albums)\n", len(detail.Albums), profile.Name)
	default:
		more := ""
		if detail.HasMoreAlbums {
			more = ", more available"
		}
		fmt.Printf("%d albums shown%s (soundisle artist %q --albums)\n", len(detail.Albums), more, profile.Name)
	}
}

func printArtistAlbums(page coreapi.ArtistAlbumPage) {
	if len(page.Albums) == 0 {
		fmt.Println("no albums")
		return
	}
	for i, album := range page.Albums {
		parts := make([]string, 0, 3)
		if album.PublishTime != "" {
			parts = append(parts, album.PublishTime)
		}
		if album.TrackCount > 0 {
			parts = append(parts, fmt.Sprintf("%d tracks", album.TrackCount))
		}
		if album.Type != "" {
			parts = append(parts, album.Type)
		}
		extra := ""
		if len(parts) > 0 {
			extra = "  " + strings.Join(parts, " · ")
		}
		fmt.Printf("%2d. %s [%s]%s\n", i+1, album.Name, firstNonEmpty(album.Source, album.Artist), extra)
	}
	fmt.Printf("page %d", page.Page)
	if page.HasMore {
		fmt.Print(" · more available with --page")
	}
	fmt.Println()
}

func printSources(resp SourcesResponse) {
	defaults := map[string]bool{}
	for _, id := range resp.Defaults {
		defaults[id] = true
	}
	for _, source := range resp.Sources {
		marker := ""
		if defaults[source.ID] {
			marker = " *default"
		}
		note := ""
		if source.Note != "" {
			note = "  " + source.Note
		}
		fmt.Printf("%-10s %s%s%s\n", source.ID, source.Name, marker, note)
	}
}

func shortID(id string) string {
	if len(id) <= 8 {
		return id
	}
	return id[:8]
}
