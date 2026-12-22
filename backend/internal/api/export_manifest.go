package api

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type exportManifest struct {
	JobID          string        `json:"jobId"`
	Name           string        `json:"name,omitempty"`
	Preset         string        `json:"preset"`
	Options        ExportOptions `json:"options"`
	Destination    string        `json:"destination"`
	GeneratedAt    time.Time     `json:"generatedAt"`
	FinishedAt     *time.Time    `json:"finishedAt,omitempty"`
	Summary        ExportSummary `json:"summary"`
	EstimatedBytes int64         `json:"estimatedBytes"`
	ActualBytes    int64         `json:"actualBytes"`
	Warnings       []string      `json:"warnings,omitempty"`
	Playlist       string        `json:"playlist,omitempty"`
	PlaylistRel    string        `json:"playlistRel,omitempty"`
	Items          []ExportItem  `json:"items"`
}

func writeNewExportFile(path string, data []byte) error {
	if _, err := os.Stat(path); err == nil {
		return os.ErrExist
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return err
	}
	file, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
	if err != nil {
		return err
	}
	if _, err := file.Write(data); err != nil {
		_ = file.Close()
		_ = os.Remove(path)
		return err
	}
	return file.Close()
}

func writeNewExportMetaFile(destination, baseName, ext, content string, used map[string]bool) (rel, abs string, size int64, err error) {
	rel = planExportMetaPath(destination, baseName, ext, used)
	for attempt := 0; attempt < 10; attempt++ {
		abs = filepath.Join(destination, filepath.FromSlash(rel))
		err = writeNewExportFile(abs, []byte(content))
		if err == nil {
			if stat, statErr := os.Stat(abs); statErr == nil {
				size = stat.Size()
			}
			return rel, abs, size, nil
		}
		if !os.IsExist(err) {
			return "", "", 0, err
		}
		rel = planExportMetaPath(destination, baseName, ext, used)
	}
	return "", "", 0, fmt.Errorf("could not reserve a unique file name for %s%s", baseName, ext)
}

func m3uCleanText(value string) string {
	value = strings.ReplaceAll(value, "\r", " ")
	value = strings.ReplaceAll(value, "\n", " ")
	return strings.TrimSpace(value)
}

func (m *ExportManager) writeExportManifestNow(jobID string) {
	m.mu.RLock()
	original := m.jobs[jobID]
	if original == nil {
		m.mu.RUnlock()
		return
	}
	job := copyExportJob(original)
	m.mu.RUnlock()
	if job == nil || job.Destination == "" {
		return
	}
	used := map[string]bool{}
	for i := range job.Items {
		item := &job.Items[i]
		if item.Status == ExportStatusDone && item.OutputRel != "" {
			key := strings.ToLower(filepath.ToSlash(item.OutputRel))
			used[key] = true
			if item.LyricsRel != "" {
				used[strings.ToLower(filepath.ToSlash(item.LyricsRel))] = true
			}
		}
	}
	baseName := strings.TrimSpace(job.Name)
	if baseName == "" {
		baseName = "soundisle-export"
	}
	playlistRel, playlistPath := "", ""
	if job.Options.PlaylistFile {
		var b strings.Builder
		b.WriteString("#EXTM3U\n")
		for _, item := range job.Items {
			if item.Status != ExportStatusDone || item.OutputRel == "" || item.Song == nil {
				continue
			}
			title := m3uCleanText(exportTitle(*item.Song))
			artist := m3uCleanText(exportArtist(*item.Song))
			fmt.Fprintf(&b, "#EXTINF:%d,%s - %s\n%s\n",
				item.Song.Duration, artist, title, filepath.ToSlash(item.OutputRel))
		}
		if strings.Count(b.String(), "\n") > 1 {
			if rel, abs, _, err := writeNewExportMetaFile(job.Destination, baseName, ".m3u8", b.String(), used); err == nil {
				playlistRel, playlistPath = rel, abs
			}
		}
	}

	manifest := exportManifest{
		JobID:          job.ID,
		Name:           job.Name,
		Preset:         job.Options.Preset,
		Options:        job.Options,
		Destination:    job.Destination,
		GeneratedAt:    time.Now().UTC(),
		FinishedAt:     job.FinishedAt,
		Summary:        job.Summary,
		EstimatedBytes: job.EstimatedBytes,
		ActualBytes:    job.ActualBytes,
		Warnings:       append([]string(nil), job.Warnings...),
		Playlist:       playlistPath,
		PlaylistRel:    playlistRel,
		Items:          job.Items,
	}
	raw, err := json.MarshalIndent(manifest, "", "  ")
	if err != nil {
		raw = []byte("{}")
	}
	raw = append(raw, '\n')
	manifestRel, manifestPath, manifestSize, manifestErr := writeNewExportMetaFile(
		job.Destination, baseName+"-manifest", ".json", string(raw), used)

	var text strings.Builder
	fmt.Fprintf(&text, "Soundisle export manifest\n")
	fmt.Fprintf(&text, "Job: %s\n", job.ID)
	if job.Name != "" {
		fmt.Fprintf(&text, "Name: %s\n", job.Name)
	}
	fmt.Fprintf(&text, "Preset: %s (%s)\n", job.Options.Preset, job.Options.PresetName)
	fmt.Fprintf(&text, "Format: %s", strings.ToUpper(job.Options.Format))
	if job.Options.BitrateKbps > 0 {
		fmt.Fprintf(&text, " %d kbps CBR", job.Options.BitrateKbps)
	}
	if job.Options.SampleRate > 0 {
		fmt.Fprintf(&text, ", %d Hz", job.Options.SampleRate)
	}
	if job.Options.Channels != "" && job.Options.Channels != "keep" {
		fmt.Fprintf(&text, ", %s", job.Options.Channels)
	}
	if job.Options.TagVersion != "" {
		fmt.Fprintf(&text, ", %s", job.Options.TagVersion)
	}
	fmt.Fprintf(&text, "\nDestination: %s\n", job.Destination)
	fmt.Fprintf(&text, "Summary: %d done, %d skipped, %d failed, %d canceled, %d total\n",
		job.Summary.Done, job.Summary.Skipped, job.Summary.Failed, job.Summary.Canceled, job.Summary.Requested)
	fmt.Fprintf(&text, "Bytes: estimated %d, actual %d\n", job.EstimatedBytes, job.ActualBytes)
	if job.Options.Warning != "" {
		fmt.Fprintf(&text, "Warning: %s\n", job.Options.Warning)
	}
	for _, warning := range job.Warnings {
		fmt.Fprintf(&text, "Note: %s\n", warning)
	}
	if playlistRel != "" {
		fmt.Fprintf(&text, "Playlist: %s\n", playlistRel)
	}
	text.WriteString("\nTracks:\n")
	for _, item := range job.Items {
		name := "Unknown"
		if item.Song != nil {
			name = exportArtist(*item.Song) + " - " + exportTitle(*item.Song)
		}
		switch item.Status {
		case ExportStatusDone:
			fmt.Fprintf(&text, "[done] %02d. %s -> %s (%s) [%s: %s]",
				item.Index, name, item.OutputRel, formatExportBytes(item.OutputBytes), item.Decision, item.DecisionReason)
			if item.LyricsRel != "" {
				fmt.Fprintf(&text, " + %s", item.LyricsRel)
			}
			fmt.Fprintln(&text)
		case "skipped":
			fmt.Fprintf(&text, "[skipped] %s -> %s\n", name, firstNonEmpty(item.Error, "duplicate"))
		case ExportStatusFailed:
			fmt.Fprintf(&text, "[failed] %s -> %s (%s)\n", name, firstNonEmpty(item.Error, "failed"), item.Code)
		case ExportStatusCanceled:
			fmt.Fprintf(&text, "[canceled] %s -> %s\n", name, firstNonEmpty(item.Error, "canceled"))
		}
	}
	txtRel, txtPath, txtSize, txtErr := writeNewExportMetaFile(
		job.Destination, baseName+"-manifest", ".txt", text.String(), used)

	m.mu.Lock()
	live := m.jobs[jobID]
	if live != nil {
		if manifestErr == nil {
			live.ManifestRel = manifestRel
			live.ManifestPath = manifestPath
		}
		if txtErr == nil {
			live.ManifestTxtRel = txtRel
			live.ManifestTxtPath = txtPath
		}
		if playlistPath != "" {
			live.PlaylistRel = playlistRel
			live.PlaylistPath = playlistPath
		}
		_ = manifestSize
		_ = txtSize
		recomputeExportSummary(live)
	}
	m.mu.Unlock()
}
