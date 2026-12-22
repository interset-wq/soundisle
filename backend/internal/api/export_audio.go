package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	"github.com/interset-wq/soundisle/backend/internal/mediaexec"
)

// exportAudioInfo is the ffprobe view of one source file used to choose the
// cheapest correct export path.
type exportAudioInfo struct {
	Ext         string
	Codec       string
	SampleRate  int
	Channels    int
	BitrateKbps int
	DurationMs  int64
	Title       string
	Artist      string
	Album       string
	HasCover    bool
	ID3Version  int
	FileSize    int64
	IsCBR       bool
}

func probeExportAudio(path string) (exportAudioInfo, error) {
	info := exportAudioInfo{Ext: strings.TrimPrefix(audioKind(path), ".")}
	if stat, err := os.Stat(path); err == nil {
		info.FileSize = stat.Size()
	}
	probe, err := mediaexec.FFprobe()
	if err != nil {
		// Fall back to the extension/size if ffprobe is not installed. The
		// decision then conservatively chooses transcode for non-matching
		// containers; same-container passthrough can still work.
		if statErr := checkExportFile(path); statErr != nil {
			return info, statErr
		}
		info.Codec = info.Ext
		info.ID3Version = readID3Version(path)
		return info, nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, probe.Path,
		"-v", "error", "-print_format", "json",
		"-show_format", "-show_streams", path)
	out, err := cmd.Output()
	if err != nil {
		return info, fmt.Errorf("ffprobe failed: %w", err)
	}
	var payload struct {
		Format struct {
			FormatName string            `json:"format_name"`
			Duration   string            `json:"duration"`
			BitRate    string            `json:"bit_rate"`
			Size       string            `json:"size"`
			Tags       map[string]string `json:"tags"`
		} `json:"format"`
		Streams []struct {
			CodecType   string            `json:"codec_type"`
			CodecName   string            `json:"codec_name"`
			SampleRate  string            `json:"sample_rate"`
			Channels    int               `json:"channels"`
			BitRate     string            `json:"bit_rate"`
			Disposition map[string]int    `json:"disposition"`
			Tags        map[string]string `json:"tags"`
		} `json:"streams"`
	}
	if err := json.Unmarshal(out, &payload); err != nil {
		return info, fmt.Errorf("decode ffprobe output: %w", err)
	}
	info.Title = tagValue(payload.Format.Tags, "title")
	info.Artist = tagValue(payload.Format.Tags, "artist")
	info.Album = tagValue(payload.Format.Tags, "album")
	if duration, err := strconv.ParseFloat(strings.TrimSpace(payload.Format.Duration), 64); err == nil && duration > 0 {
		info.DurationMs = int64(duration * 1000)
	}
	if size, err := strconv.ParseInt(strings.TrimSpace(payload.Format.Size), 10, 64); err == nil && size > 0 {
		info.FileSize = size
	}
	if rate, err := strconv.ParseInt(strings.TrimSpace(payload.Format.BitRate), 10, 64); err == nil && rate > 0 {
		info.BitrateKbps = int((rate + 500) / 1000)
	}
	for _, stream := range payload.Streams {
		switch strings.ToLower(stream.CodecType) {
		case "audio":
			if info.Codec == "" {
				info.Codec = strings.ToLower(stream.CodecName)
				if sr, err := strconv.Atoi(strings.TrimSpace(stream.SampleRate)); err == nil {
					info.SampleRate = sr
				}
				info.Channels = stream.Channels
				if rate, err := strconv.ParseInt(strings.TrimSpace(stream.BitRate), 10, 64); err == nil && rate > 0 {
					if info.BitrateKbps == 0 {
						info.BitrateKbps = int((rate + 500) / 1000)
					}
				}
			}
		case "video":
			if stream.Disposition["attached_pic"] == 1 ||
				strings.EqualFold(stream.CodecName, "mjpeg") ||
				strings.EqualFold(stream.CodecName, "png") {
				info.HasCover = true
			}
		}
	}
	if info.Codec == "" {
		info.Codec = info.Ext
	}
	if info.SampleRate == 0 || info.Channels == 0 {
		// Some containers expose stream values via format tags; fall back to
		// the lightweight header probe when ffprobe leaves them blank.
		duration, bitrate := probeAudioInfo(path, info.FileSize)
		if info.DurationMs == 0 && duration > 0 {
			info.DurationMs = int64(duration) * 1000
		}
		if info.BitrateKbps == 0 && bitrate > 0 {
			info.BitrateKbps = bitrate
		}
	}
	if info.Ext == "mp3" {
		info.ID3Version = readID3Version(path)
		info.IsCBR = info.Codec == "mp3" && info.BitrateKbps > 0
	}
	return info, nil
}

func checkExportFile(path string) error {
	info, err := os.Stat(path)
	if err != nil {
		return fmt.Errorf("source file is missing: %w", err)
	}
	if info.IsDir() {
		return errors.New("source path is a directory, not an audio file")
	}
	return nil
}

func readID3Version(path string) int {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	head := make([]byte, 10)
	n, _ := f.Read(head)
	if n < 4 || string(head[:3]) != "ID3" {
		return 0
	}
	return int(head[3])
}

func exportAbsInt(value int) int {
	if value < 0 {
		return -value
	}
	return value
}

func exportNormalizeText(value string) string {
	return strings.ToLower(strings.Join(strings.Fields(strings.TrimSpace(value)), " "))
}

func exportTagsMatch(song model.Song, info exportAudioInfo) bool {
	// Require title and artist to be actually present and matching; an empty
	// source tag would be lost by passthrough, so it needs retagging.
	if strings.TrimSpace(info.Title) == "" || strings.TrimSpace(info.Artist) == "" {
		return false
	}
	if exportNormalizeText(info.Title) != exportNormalizeText(exportTitle(song)) {
		return false
	}
	if exportNormalizeText(info.Artist) != exportNormalizeText(exportArtist(song)) {
		return false
	}
	if strings.TrimSpace(song.Album) != "" &&
		exportNormalizeText(info.Album) != exportNormalizeText(song.Album) {
		return false
	}
	return true
}

func mp3BitrateNear(actual, target int) bool {
	if actual <= 0 || target <= 0 {
		return false
	}
	tolerance := target / 20
	if tolerance < 6 {
		tolerance = 6
	}
	return exportAbsInt(actual-target) <= tolerance
}

func readID3TagVersionExpected(opts ExportOptions) int {
	switch strings.ToLower(strings.TrimSpace(opts.TagVersion)) {
	case "id3v2.4":
		return 4
	default:
		return 3
	}
}

// decideExportAudio chooses passthrough (copy bytes), retag (copy audio stream
// while rewriting tags/cover/container metadata) or transcode. coverPath is
// the sidecar/cache/embedded cover that would be embedded when requested.
func decideExportAudio(song model.Song, info exportAudioInfo, opts ExportOptions, coverPath string) (string, string) {
	sourceExt := normalizeAudioFormat(info.Ext)
	targetExt := normalizeAudioFormat(opts.Format)
	if targetExt == "" {
		targetExt = "mp3"
	}
	var reasons []string

	if opts.Lossy {
		if sourceExt == "mp3" && info.SampleRate > 0 && info.SampleRate != opts.SampleRate {
			reasons = append(reasons, fmt.Sprintf("sample rate %d -> %d Hz", info.SampleRate, opts.SampleRate))
		}
		if sourceExt == "mp3" && info.Channels > 0 && opts.Channels == "stereo" && info.Channels != 2 {
			reasons = append(reasons, fmt.Sprintf("channels %d -> 2", info.Channels))
		}
		if sourceExt == "mp3" && opts.Channels == "mono" && info.Channels != 1 {
			reasons = append(reasons, "channels -> mono")
		}
		if (sourceExt == "mp3" || sourceExt == targetExt) && opts.BitrateKbps > 0 &&
			info.BitrateKbps > 0 && !mp3BitrateNear(info.BitrateKbps, opts.BitrateKbps) {
			reasons = append(reasons, fmt.Sprintf("bitrate %d -> %d kbps", info.BitrateKbps, opts.BitrateKbps))
		}
	}
	if sourceExt != targetExt {
		if sourceExt == "" {
			reasons = append(reasons, "source format unknown -> "+targetExt)
		} else {
			reasons = append(reasons, fmt.Sprintf("format %s -> %s", sourceExt, targetExt))
		}
	}
	if len(reasons) > 0 {
		return "transcode", strings.Join(reasons, "; ")
	}

	// Same container and lossless (or already-correct lossy parameters). Only
	// metadata/cover differences can be fixed by a stream-copy retag.
	var tagReasons []string
	if opts.EmbedCover && coverPath != "" && !info.HasCover {
		tagReasons = append(tagReasons, "embed cover art")
	}
	if !opts.EmbedCover && info.HasCover {
		tagReasons = append(tagReasons, "remove embedded cover")
	}
	if targetExt == "mp3" {
		expected := readID3TagVersionExpected(opts)
		if info.ID3Version != expected {
			tagReasons = append(tagReasons, fmt.Sprintf("ID3v2.%d -> %s", info.ID3Version, opts.TagVersion))
		}
		if !exportTagsMatch(song, info) {
			tagReasons = append(tagReasons, "normalize title/artist/album tags")
		}
	} else if targetExt == "m4a" || targetExt == "flac" || targetExt == "ogg" {
		if !exportTagsMatch(song, info) {
			tagReasons = append(tagReasons, "normalize metadata tags")
		}
	}
	if len(tagReasons) > 0 {
		return "retag", "audio parameters already meet target; " + strings.Join(tagReasons, "; ")
	}
	if targetExt == "mp3" {
		return "passthrough", fmt.Sprintf("already MP3 CBR %d kbps, 44.1 kHz stereo, ID3v2.3 with matching tags", opts.BitrateKbps)
	}
	return "passthrough", fmt.Sprintf("already %s with matching parameters and tags", strings.ToUpper(targetExt))
}

func exportOverheadBytes(opts ExportOptions, coverPresent bool) int64 {
	var overhead int64 = 16 * 1024
	if opts.EmbedCover && coverPresent {
		overhead += 96 * 1024
	}
	if opts.SidecarLyrics {
		overhead += 8 * 1024
	}
	return overhead
}

// estimateExportItemBytes estimates one output file from duration and target
// bitrate with conservative tag/cover/lyrics overhead.
func estimateExportItemBytes(song model.Song, info *exportAudioInfo, opts ExportOptions, coverPresent bool) (int64, bool) {
	duration := song.Duration
	if duration <= 0 && info != nil && info.DurationMs > 0 {
		duration = int((info.DurationMs + 999) / 1000)
	}
	known := duration > 0
	if !known {
		// Conservative fallback for an unknown-duration track: about 4 minutes
		// at the target/expected bitrate.
		duration = 240
	}
	targetBitrate := opts.BitrateKbps
	if !opts.Lossy {
		switch normalizeAudioFormat(opts.Format) {
		case "wav":
			targetBitrate = 1411
		default:
			if info != nil && info.BitrateKbps > 0 {
				targetBitrate = info.BitrateKbps
			} else if song.Bitrate > 0 && isLosslessExt(song.Ext) {
				targetBitrate = song.Bitrate
			} else {
				targetBitrate = 900
			}
		}
	}
	if targetBitrate <= 0 {
		targetBitrate = 192
	}
	bytes := int64(duration) * int64(targetBitrate) * 1000 / 8
	bytes += exportOverheadBytes(opts, coverPresent)
	return bytes, known
}

func maxInt64(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}

// prepareExportCover returns a JPEG path for embedding. Non-JPEG covers are
// converted once through ffmpeg into the job temp directory.
func prepareExportCover(ctx context.Context, ffmpegPath, coverPath, tempDir string) (string, error) {
	coverPath = strings.TrimSpace(coverPath)
	if coverPath == "" {
		return "", nil
	}
	ext := strings.ToLower(filepath.Ext(coverPath))
	if ext == ".jpg" || ext == ".jpeg" {
		if _, err := os.Stat(coverPath); err == nil {
			return coverPath, nil
		}
	}
	if ffmpegPath == "" {
		return "", errors.New("ffmpeg is required to convert cover art to JPEG")
	}
	if err := os.MkdirAll(tempDir, 0o755); err != nil {
		return "", err
	}
	outPath := filepath.Join(tempDir, "export-cover-"+newToolID("")+".jpg")
	cmd := exec.CommandContext(ctx, ffmpegPath, "-nostdin", "-y", "-hide_banner", "-loglevel", "error",
		"-i", coverPath, "-frames:v", "1", "-q:v", "2", outPath)
	if out, err := cmd.CombinedOutput(); err != nil {
		_ = os.Remove(outPath)
		detail := strings.TrimSpace(string(out))
		if len(detail) > 300 {
			detail = detail[:300]
		}
		return "", fmt.Errorf("cannot convert cover to JPEG: %v %s", err, detail)
	}
	return outPath, nil
}

func extractEmbeddedExportCover(ctx context.Context, ffmpegPath, sourcePath, tempDir string) (string, error) {
	if ffmpegPath == "" {
		return "", errors.New("ffmpeg is required to extract embedded cover")
	}
	if err := os.MkdirAll(tempDir, 0o755); err != nil {
		return "", err
	}
	outPath := filepath.Join(tempDir, "export-embedded-"+newToolID("")+".jpg")
	cmd := exec.CommandContext(ctx, ffmpegPath, "-nostdin", "-y", "-hide_banner", "-loglevel", "error",
		"-i", sourcePath, "-map", "0:v:0", "-frames:v", "1", "-c:v", "mjpeg", "-q:v", "2", outPath)
	if out, err := cmd.CombinedOutput(); err != nil {
		_ = os.Remove(outPath)
		detail := strings.TrimSpace(string(out))
		if len(detail) > 300 {
			detail = detail[:300]
		}
		return "", fmt.Errorf("cannot extract embedded cover: %v %s", err, detail)
	}
	return outPath, nil
}

// buildExportFFmpegArgs creates the transcode/retag command for one item.
func buildExportFFmpegArgs(sourcePath, coverPath, outputTmp string, song model.Song, opts ExportOptions, retag bool) []string {
	args := []string{"-nostdin", "-y", "-hide_banner", "-loglevel", "error", "-i", sourcePath}
	if opts.EmbedCover && strings.TrimSpace(coverPath) != "" {
		args = append(args, "-i", coverPath)
	}
	args = append(args, "-map", "0:a:0")
	if opts.EmbedCover && strings.TrimSpace(coverPath) != "" {
		args = append(args, "-map", "1:v:0", "-c:v", "mjpeg", "-disposition:v", "attached_pic",
			"-metadata:s:v", "title=Album cover", "-metadata:s:v", "comment=Cover (front)")
	}
	args = append(args, "-map_metadata", "-1")
	args = append(args,
		"-metadata", "title="+exportTitle(song),
		"-metadata", "artist="+exportArtist(song),
	)
	if strings.TrimSpace(song.Album) != "" {
		args = append(args, "-metadata", "album="+strings.TrimSpace(song.Album))
	}
	if strings.TrimSpace(song.Source) != "" {
		args = append(args, "-metadata", "comment=Exported by Soundisle from "+strings.TrimSpace(song.Source))
	}
	if retag {
		args = append(args, "-c:a", "copy")
	} else {
		switch normalizeAudioFormat(opts.Format) {
		case "mp3":
			args = append(args, "-c:a", "libmp3lame", "-b:a", fmt.Sprintf("%dk", opts.BitrateKbps))
		case "m4a":
			args = append(args, "-c:a", "aac", "-b:a", fmt.Sprintf("%dk", opts.BitrateKbps))
		case "flac":
			args = append(args, "-c:a", "flac")
		case "wav":
			args = append(args, "-c:a", "pcm_s16le")
		case "ogg":
			args = append(args, "-c:a", "libvorbis", "-b:a", fmt.Sprintf("%dk", opts.BitrateKbps))
		default:
			args = append(args, "-c:a", "libmp3lame", "-b:a", fmt.Sprintf("%dk", opts.BitrateKbps))
		}
		if opts.SampleRate > 0 {
			args = append(args, "-ar", strconv.Itoa(opts.SampleRate))
		}
		switch opts.Channels {
		case "stereo":
			args = append(args, "-ac", "2")
		case "mono":
			args = append(args, "-ac", "1")
		}
	}
	if opts.Format == "mp3" {
		args = append(args, "-id3v2_version", strconv.Itoa(readID3TagVersionExpected(opts)), "-write_id3v1", "0")
	}
	args = append(args, "-f", opts.Format, outputTmp)
	return args
}
