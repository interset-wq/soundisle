package api

import (
	"os"
	"path/filepath"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// findExportCover locates a local cover image for embedding. It prefers the
// cover saved by a download task, then sidecar/cached covers for the source
// file, then an explicit local path on the song metadata.
func (m *ExportManager) findExportCover(song model.Song, sourcePath, taskID string) string {
	if taskID != "" && m.svc != nil && m.svc.Downloads != nil {
		if task, ok := m.svc.Downloads.get(taskID); ok && fileExists(task.CoverPath) {
			return task.CoverPath
		}
	}
	if sourcePath != "" {
		if side := findSidecarCover(sourcePath); side.path != "" && fileExists(side.path) {
			return side.path
		}
		root := assetCacheRoot(m.store.Settings(), m.dataDir)
		if side := findCachedCover(root, sourcePath); side.path != "" && fileExists(side.path) {
			return side.path
		}
	}
	raw := strings.TrimSpace(song.Cover)
	if raw == "" {
		return ""
	}
	if strings.HasPrefix(strings.ToLower(raw), "file://") || strings.HasPrefix(strings.ToLower(raw), "file:") {
		if path := localPathFromFileURL(raw); path != "" && fileExists(path) {
			return path
		}
	}
	if filepath.IsAbs(raw) && fileExists(raw) {
		return raw
	}
	return ""
}

// findExportLyrics returns lyrics text from a finished download's cache or the
// source file's embedded/sidecar/cached lyrics.
func (m *ExportManager) findExportLyrics(sourcePath, taskID string) string {
	if taskID != "" && m.svc != nil && m.svc.Downloads != nil {
		if task, ok := m.svc.Downloads.get(taskID); ok && task.LyricPath != "" {
			if raw, err := os.ReadFile(task.LyricPath); err == nil {
				if lrc := decodeTextBytes(raw); strings.TrimSpace(lrc) != "" {
					return lrc
				}
			}
		}
	}
	if sourcePath != "" {
		if m.svc != nil && m.svc.Library != nil {
			if lrc, err := m.svc.Library.Lyrics(sourcePath); err == nil && strings.TrimSpace(lrc) != "" {
				return lrc
			}
		}
		if lrc := readTextSidecar(lyricSidecarPath(sourcePath)); strings.TrimSpace(lrc) != "" {
			return lrc
		}
		root := assetCacheRoot(m.store.Settings(), m.dataDir)
		if lrc := readTextSidecar(cachedLyricPath(root, sourcePath)); strings.TrimSpace(lrc) != "" {
			return lrc
		}
	}
	return ""
}

// exportDownloadQuality maps an export preset/options to the M8 download
// quality policy. MP3/M4A/OGG targets require the matching direct format tier
// so the resolver prefers it over a larger incompatible OGG/FLAC tier.
func exportDownloadQuality(opts ExportOptions) QualityOptions {
	profile := strings.ToLower(strings.TrimSpace(opts.QualityProfile))
	if profile == "" {
		if opts.Lossy {
			profile = "high"
		} else {
			profile = "lossless"
		}
	}
	quality := QualityOptions{Profile: profile}
	switch normalizeAudioFormat(opts.Format) {
	case "mp3":
		quality.Format = "mp3"
		quality.Bitrate = opts.BitrateKbps
	case "m4a":
		quality.Format = "m4a"
		quality.Bitrate = opts.BitrateKbps
	case "ogg":
		quality.Format = "ogg"
		quality.Bitrate = opts.BitrateKbps
	case "wav":
		quality.Profile = "lossless"
	case "flac":
		quality.Profile = "lossless"
	}
	if normalized, err := validateQualityOptions(quality); err == nil {
		return normalized
	}
	return quality
}

func exportQualityFromTask(task DownloadTask) *ResolutionReport {
	if task.ID == "" && task.Profile == "" && task.ChosenTier == "" && task.SourceFormat == "" {
		return nil
	}
	return &ResolutionReport{
		Profile:         task.Profile,
		RequestedFormat: task.RequestedFormat,
		ChosenTier:      task.ChosenTier,
		ChosenTierLabel: task.ChosenTierLabel,
		SourceFormat:    task.SourceFormat,
		OutputFormat:    task.OutputFormat,
		Bitrate:         task.ActualBitrate,
		SizeBytes:       task.Total,
		Downgraded:      task.Downgraded,
		Upgraded:        task.Upgraded,
		TranscodeNeeded: task.TranscodeNeeded,
		Fallback:        task.Fallback,
		FallbackSteps:   append([]string(nil), task.FallbackSteps...),
		Reason:          task.QualityReason,
		Preview:         task.Preview,
	}
}
