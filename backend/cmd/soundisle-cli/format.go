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

// songDisplayName/Artist prefer the additive cleaned fields the core adds for
// providers whose raw fields are video metadata (Bilibili), while leaving the
// raw song JSON untouched for agents.
func songDisplayName(song model.Song) string {
	if song.Source == "bilibili" && song.Extra != nil &&
		song.Extra["needs_metadata"] == "true" && song.Extra["meta_confirmed"] != "true" {
		if value := strings.TrimSpace(song.Extra["display_name"]); value != "" {
			return value
		}
	}
	return song.Name
}

func songDisplayArtist(song model.Song) string {
	if song.Source == "bilibili" && song.Extra != nil &&
		song.Extra["needs_metadata"] == "true" && song.Extra["meta_confirmed"] != "true" {
		if value := strings.TrimSpace(song.Extra["display_artist"]); value != "" {
			return value
		}
	}
	return song.Artist
}

func songIsPreview(song model.Song) bool {
	if song.Source == "bilibili" {
		return false
	}
	if song.Extra != nil && (song.Extra["preview"] == "true" || song.Extra["preview_only"] == "true") {
		return true
	}
	return song.Source == "apple"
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
	if songIsPreview(song) {
		extra += " 试听"
	}
	album := ""
	if song.Album != "" {
		album = " · " + song.Album
	}
	return fmt.Sprintf("%s%s - %s [%s] %s%s%s", prefix, songDisplayArtist(song), songDisplayName(song), source, formatDuration(song.Duration), album, extra)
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
		var features []string
		if source.SearchSong {
			features = append(features, "search")
		}
		if source.TopLists && source.TopListSongs {
			features = append(features, "charts")
		}
		if source.HotSongs {
			features = append(features, "hot")
		}
		if source.Categories && source.CategoryLists {
			features = append(features, "categories")
		}
		if source.Recommend {
			features = append(features, "recommend")
		}
		if source.UserPlaylist {
			features = append(features, "account-playlists")
		}
		if source.ParseLink {
			features = append(features, "parse-link")
		}
		if source.Lyrics {
			features = append(features, "lyrics")
		}
		if source.QualityTiers {
			features = append(features, "quality-tiers")
		}
		if source.QRLogin {
			features = append(features, "qr-login")
		}
		if source.CookieLogin {
			features = append(features, "cookie-login")
		}
		if source.PreviewOnly {
			features = append(features, "preview-only")
		}
		note := ""
		for _, candidate := range []string{source.Note, source.CredentialHint} {
			if strings.TrimSpace(candidate) != "" {
				if note != "" {
					note += " · "
				}
				note += strings.TrimSpace(candidate)
			}
		}
		if note != "" {
			note = "  " + note
		}
		fmt.Printf("%-10s %s%s  [%s]%s\n", source.ID, source.Name, marker, strings.Join(features, "/"), note)
	}
}

func shortID(id string) string {
	if len(id) <= 8 {
		return id
	}
	return id[:8]
}
