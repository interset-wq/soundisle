package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/interset-wq/soundisle/backend/internal/mediaexec"
)

// Audio and video containers the toolbox accepts. The UI and the HTTP API
// report which of them the current ffmpeg can decode before a job starts.
var (
	toolAudioInputs = []string{"mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "wma", "ape"}
	toolVideoInputs = []string{"mp4", "mkv", "mov", "flv", "webm", "ts"}
)

// toolFormatSpec describes one output format the tools can encode.
type toolFormatSpec struct {
	ID                string
	Label             string
	Encoder           string
	AlternateEncoders []string
	Lossy             bool
	SupportsCover     bool
}

var toolOutputFormats = []toolFormatSpec{
	{ID: "mp3", Label: "MP3", Encoder: "libmp3lame", Lossy: true, SupportsCover: true},
	{ID: "m4a", Label: "M4A (AAC)", Encoder: "aac", Lossy: true, SupportsCover: true},
	{ID: "flac", Label: "FLAC", Encoder: "flac", Lossy: false, SupportsCover: true},
	{ID: "wav", Label: "WAV", Encoder: "pcm_s16le", Lossy: false, SupportsCover: false},
	// Full desktop builds ship libvorbis; the small LGPL audio builds only
	// have FFmpeg's native vorbis encoder, which needs -strict -2.
	{ID: "ogg", Label: "OGG (Vorbis)", Encoder: "libvorbis", AlternateEncoders: []string{"vorbis"}, Lossy: true, SupportsCover: false},
}

// Input decoders that make an extension usable. A container is available when
// at least one candidate decoder exists; a full ffmpeg build has all of them.
var toolInputDecoders = map[string][]string{
	"mp3":  {"mp3float", "mp3"},
	"m4a":  {"aac", "alac"},
	"aac":  {"aac"},
	"flac": {"flac"},
	"wav":  {"pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le", "pcm_u8", "pcm_alaw", "pcm_mulaw"},
	"ogg":  {"vorbis", "opus", "flac", "mp3float", "mp3"},
	"opus": {"opus"},
	"wma":  {"wmav1", "wmav2", "wmapro", "wmalossless"},
	"ape":  {"ape"},
}

var toolVideoDecoders = map[string][]string{
	"mp4":  {"aac", "alac", "mp3float", "mp3", "ac3", "eac3"},
	"mkv":  {"aac", "mp3float", "mp3", "vorbis", "opus", "flac", "ac3", "eac3", "dts"},
	"mov":  {"aac", "alac", "mp3float", "mp3", "pcm_s16le"},
	"flv":  {"aac", "mp3float", "mp3"},
	"webm": {"vorbis", "opus"},
	"ts":   {"aac", "mp3float", "mp3", "ac3", "eac3"},
}

// ToolOutputFormat is one selectable output format with its availability.
type ToolOutputFormat struct {
	ID            string `json:"id"`
	Label         string `json:"label"`
	Encoder       string `json:"encoder"`
	Lossy         bool   `json:"lossy"`
	SupportsCover bool   `json:"supportsCover"`
	Available     bool   `json:"available"`
	Reason        string `json:"reason,omitempty"`
}

// ToolInputFormat reports whether the current ffmpeg can decode a container.
type ToolInputFormat struct {
	Ext       string `json:"ext"`
	Kind      string `json:"kind"` // audio | video
	Available bool   `json:"available"`
	Reason    string `json:"reason,omitempty"`
}

// ToolCapabilities is the result of probing the host for an encoder engine
// (bundled/system ffmpeg on desktop, or the app's registered platform codecs
// on Android/iOS) and its codecs.
type ToolCapabilities struct {
	// Available is true when at least one encode engine is ready for jobs.
	Available bool `json:"available"`
	// Engine is "ffmpeg", "platform" or "none"; EngineVersion/Platform
	// describe the active engine.
	Engine           string             `json:"engine"`
	Platform         string             `json:"platform,omitempty"`
	EngineVersion    string             `json:"engineVersion,omitempty"`
	FFmpegAvailable  bool               `json:"ffmpegAvailable"`
	FFmpegPath       string             `json:"ffmpegPath,omitempty"`
	FFmpegSource     string             `json:"ffmpegSource,omitempty"`
	FFmpegVersion    string             `json:"ffmpegVersion,omitempty"`
	FFprobeAvailable bool               `json:"ffprobeAvailable"`
	FFprobePath      string             `json:"ffprobePath,omitempty"`
	FFprobeSource    string             `json:"ffprobeSource,omitempty"`
	OutputFormats    []ToolOutputFormat `json:"outputFormats"`
	InputFormats     []ToolInputFormat  `json:"inputFormats"`
	AudioInputs      []string           `json:"audioInputs"`
	VideoInputs      []string           `json:"videoInputs"`
	DefaultOutputDir string             `json:"defaultOutputDir"`
	ExportPresets    []ExportPreset     `json:"exportPresets,omitempty"`
	Message          string             `json:"message,omitempty"`
	ProbedAt         string             `json:"probedAt"`
}

// ToolAudioTrack is one selectable audio stream inside a media file.
type ToolAudioTrack struct {
	Index       int    `json:"index"`
	Codec       string `json:"codec,omitempty"`
	Channels    int    `json:"channels,omitempty"`
	BitrateKbps int    `json:"bitrateKbps,omitempty"`
	Language    string `json:"language,omitempty"`
	Title       string `json:"title,omitempty"`
}

// ToolMediaInfo is the ffprobe/ffmpeg inspection result for one input file.
type ToolMediaInfo struct {
	Path        string           `json:"path"`
	Title       string           `json:"title,omitempty"`
	DurationMs  int64            `json:"durationMs"`
	AudioTracks []ToolAudioTrack `json:"audioTracks"`
}

// toolProber caches the ffmpeg probe for a short time so opening the toolbox
// does not spawn ffmpeg on every request, while a freshly installed binary is
// picked up without restarting the core.
type toolProber struct {
	mu     sync.Mutex
	cached *ToolCapabilities
	at     time.Time
}

const toolProbeTTL = 30 * time.Second

func (p *toolProber) capabilities(defaultOutputDir string, refresh bool) ToolCapabilities {
	p.mu.Lock()
	defer p.mu.Unlock()
	if refresh || p.cached == nil || time.Since(p.at) > toolProbeTTL {
		caps := probeToolCapabilities()
		p.cached = &caps
		p.at = time.Now()
	}
	caps := *p.cached
	caps.DefaultOutputDir = defaultOutputDir
	caps.OutputFormats = append([]ToolOutputFormat(nil), caps.OutputFormats...)
	caps.InputFormats = append([]ToolInputFormat(nil), caps.InputFormats...)
	return caps
}

func (p *toolProber) invalidate() {
	p.mu.Lock()
	p.cached = nil
	p.mu.Unlock()
}

// toolOutputDirName is the default subfolder created inside the primary
// library root for tool outputs. ASCII keeps paths portable across archives,
// sync tools and command lines.
const toolOutputDirName = "Toolbox"

func defaultToolOutputDir(settings Settings) string {
	root := strings.TrimSpace(settings.DownloadDir)
	if root == "" {
		root = strings.TrimSpace(publicMusicDir())
	}
	if root == "" {
		root = "."
	}
	return filepath.Join(root, toolOutputDirName)
}

var (
	ffmpegFlagLine = regexp.MustCompile(`^[A-Z.]{6}$`)
	ffmpegDuration = regexp.MustCompile(`Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)`)
	ffmpegChannels = regexp.MustCompile(`(\d+)\s+channels`)
	ffmpegKbitRate = regexp.MustCompile(`(\d+)\s+kb/s`)
	ffmpegLang     = regexp.MustCompile(`\(([A-Za-z]{2,3})\)\s*:`)
	ffmpegAudioRe  = regexp.MustCompile(`Stream #0:(\d+)(?:\[[^\]]*\])?(?:\(([^)]*)\))?:\s*Audio:\s*([^\s,]+)`)
)

// probeToolCapabilities inspects the host ffmpeg without caching.
func probeToolCapabilities() ToolCapabilities {
	caps := ToolCapabilities{
		Engine:        "none",
		AudioInputs:   append([]string(nil), toolAudioInputs...),
		VideoInputs:   append([]string(nil), toolVideoInputs...),
		ProbedAt:      time.Now().UTC().Format(time.RFC3339),
		OutputFormats: make([]ToolOutputFormat, 0, len(toolOutputFormats)),
		InputFormats:  make([]ToolInputFormat, 0, len(toolAudioInputs)+len(toolVideoInputs)),
	}
	ffmpegBin, err := mediaexec.FFmpeg()
	if err != nil {
		caps.Message = "未找到 ffmpeg。桌面安装包应自带内置版本；如果使用的是开发构建，请安装 ffmpeg 并加入 PATH 后再试。格式转换、剪辑和视频转音频需要它，编码修复不受影响。"
		for _, spec := range toolOutputFormats {
			caps.OutputFormats = append(caps.OutputFormats, ToolOutputFormat{
				ID: spec.ID, Label: spec.Label, Encoder: spec.Encoder, Lossy: spec.Lossy,
				SupportsCover: spec.SupportsCover, Available: false, Reason: "未找到 ffmpeg",
			})
		}
		for _, ext := range toolAudioInputs {
			caps.InputFormats = append(caps.InputFormats, ToolInputFormat{Ext: ext, Kind: "audio", Available: false, Reason: "未找到 ffmpeg"})
		}
		for _, ext := range toolVideoInputs {
			caps.InputFormats = append(caps.InputFormats, ToolInputFormat{Ext: ext, Kind: "video", Available: false, Reason: "未找到 ffmpeg"})
		}
		return caps
	}
	caps.Available = true
	caps.Engine = "ffmpeg"
	caps.FFmpegAvailable = true
	caps.FFmpegPath = ffmpegBin.Path
	caps.FFmpegSource = ffmpegBin.Source
	caps.FFmpegVersion = ffmpegVersion(ffmpegBin.Path)
	caps.EngineVersion = caps.FFmpegVersion
	if probeBin, err := mediaexec.FFprobe(); err == nil {
		caps.FFprobeAvailable = true
		caps.FFprobePath = probeBin.Path
		caps.FFprobeSource = probeBin.Source
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	encoders := ffmpegCodecSet(ctx, ffmpegBin.Path, "-encoders")
	decoders := ffmpegCodecSet(ctx, ffmpegBin.Path, "-decoders")

	for _, spec := range toolOutputFormats {
		item := ToolOutputFormat{
			ID: spec.ID, Label: spec.Label, Encoder: spec.Encoder, Lossy: spec.Lossy,
			SupportsCover: spec.SupportsCover,
		}
		if encoder, ok := pickToolEncoder(encoders, spec); ok {
			item.Encoder = encoder
			item.Available = true
		} else {
			item.Reason = fmt.Sprintf("当前 ffmpeg 缺少 %s 编码器", spec.Encoder)
		}
		caps.OutputFormats = append(caps.OutputFormats, item)
	}
	addInputs := func(exts []string, kind string, mapping map[string][]string) {
		for _, ext := range exts {
			item := ToolInputFormat{Ext: ext, Kind: kind}
			candidates := mapping[ext]
			item.Available = false
			for _, codec := range candidates {
				if decoders[codec] {
					item.Available = true
					break
				}
			}
			if !item.Available {
				item.Reason = fmt.Sprintf("当前 ffmpeg 无法解码 .%s 文件", ext)
			}
			caps.InputFormats = append(caps.InputFormats, item)
		}
	}
	addInputs(toolAudioInputs, "audio", toolInputDecoders)
	addInputs(toolVideoInputs, "video", toolVideoDecoders)
	return caps
}

// pickToolEncoder chooses the primary encoder when the build has it, or the
// first documented fallback (the native vorbis encoder on small audio builds).
func pickToolEncoder(available map[string]bool, spec toolFormatSpec) (string, bool) {
	if available[spec.Encoder] {
		return spec.Encoder, true
	}
	for _, candidate := range spec.AlternateEncoders {
		if available[candidate] {
			return candidate, true
		}
	}
	return "", false
}

func ffmpegVersion(path string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, path, "-hide_banner", "-version").Output()
	if err != nil {
		return ""
	}
	line, _, _ := strings.Cut(strings.TrimSpace(string(out)), "\n")
	line = strings.TrimSpace(line)
	line = strings.TrimPrefix(line, "ffmpeg version ")
	if fields := strings.Fields(line); len(fields) > 0 {
		return fields[0]
	}
	return line
}

// ffmpegCodecSet parses the name column of `ffmpeg -encoders` / `-decoders`.
func ffmpegCodecSet(ctx context.Context, ffmpegPath, flag string) map[string]bool {
	set := map[string]bool{}
	out, err := exec.CommandContext(ctx, ffmpegPath, "-hide_banner", flag).Output()
	if err != nil {
		return set
	}
	for _, raw := range strings.Split(string(out), "\n") {
		line := strings.TrimSpace(raw)
		if line == "" || strings.HasPrefix(line, "-") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 2 || !ffmpegFlagLine.MatchString(fields[0]) {
			continue
		}
		set[fields[1]] = true
	}
	return set
}

// formatSpecFor returns the output format description for id.
func formatSpecFor(id string) (toolFormatSpec, bool) {
	id = strings.ToLower(strings.TrimSpace(id))
	for _, spec := range toolOutputFormats {
		if spec.ID == id {
			return spec, true
		}
	}
	return toolFormatSpec{}, false
}

// isToolInputExt reports whether ext belongs to the supported audio or video
// container lists.
func isToolInputExt(ext string, video bool) bool {
	ext = strings.ToLower(strings.TrimPrefix(strings.TrimSpace(ext), "."))
	list := toolAudioInputs
	if video {
		list = toolVideoInputs
	}
	for _, item := range list {
		if item == ext {
			return true
		}
	}
	return false
}

func formatInputState(caps ToolCapabilities, ext string) (ToolInputFormat, bool) {
	ext = strings.ToLower(strings.TrimPrefix(strings.TrimSpace(ext), "."))
	for _, item := range caps.InputFormats {
		if item.Ext == ext {
			return item, true
		}
	}
	return ToolInputFormat{}, false
}

func formatOutputState(caps ToolCapabilities, id string) (ToolOutputFormat, bool) {
	id = strings.ToLower(strings.TrimSpace(id))
	for _, item := range caps.OutputFormats {
		if item.ID == id {
			return item, true
		}
	}
	return ToolOutputFormat{}, false
}

// inspectToolMedia reads duration, container title and audio tracks for a
// local file. It prefers ffprobe and falls back to parsing `ffmpeg -i`.
func inspectToolMedia(path string) (ToolMediaInfo, error) {
	abs, err := filepath.Abs(strings.TrimSpace(path))
	if err != nil {
		return ToolMediaInfo{}, err
	}
	info, err := os.Stat(abs)
	if err != nil || info.IsDir() {
		return ToolMediaInfo{}, errors.New("文件不存在")
	}
	probeBin, probeErr := mediaexec.FFprobe()
	if probeErr == nil {
		if media, err := inspectWithFFprobe(probeBin.Path, abs); err == nil {
			media.Path = abs
			if media.AudioTracks == nil {
				media.AudioTracks = []ToolAudioTrack{}
			}
			return media, nil
		}
	}
	ffmpegBin, ffErr := mediaexec.FFmpeg()
	if ffErr != nil {
		if probeErr != nil {
			return ToolMediaInfo{}, errors.New("未找到 ffmpeg")
		}
		return ToolMediaInfo{}, errors.New("无法读取媒体信息")
	}
	media, err := inspectWithFFmpeg(ffmpegBin.Path, abs)
	if err != nil {
		return ToolMediaInfo{}, err
	}
	media.Path = abs
	return media, nil
}

func inspectWithFFprobe(ffprobePath, path string) (ToolMediaInfo, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, ffprobePath,
		"-v", "error", "-print_format", "json", "-show_format", "-show_streams", path,
	).Output()
	if err != nil {
		return ToolMediaInfo{}, err
	}
	var payload struct {
		Format struct {
			Duration string            `json:"duration"`
			Tags     map[string]string `json:"tags"`
		} `json:"format"`
		Streams []struct {
			CodecType string            `json:"codec_type"`
			CodecName string            `json:"codec_name"`
			Channels  int               `json:"channels"`
			BitRate   string            `json:"bit_rate"`
			Tags      map[string]string `json:"tags"`
		} `json:"streams"`
	}
	if err := json.Unmarshal(out, &payload); err != nil {
		return ToolMediaInfo{}, err
	}
	media := ToolMediaInfo{AudioTracks: []ToolAudioTrack{}}
	if seconds, err := strconv.ParseFloat(strings.TrimSpace(payload.Format.Duration), 64); err == nil && seconds > 0 {
		media.DurationMs = int64(seconds * 1000)
	}
	media.Title = tagValue(payload.Format.Tags, "title")
	for _, stream := range payload.Streams {
		if !strings.EqualFold(stream.CodecType, "audio") {
			continue
		}
		track := ToolAudioTrack{
			Index:    len(media.AudioTracks),
			Codec:    stream.CodecName,
			Channels: stream.Channels,
			Title:    tagValue(stream.Tags, "title"),
			Language: tagValue(stream.Tags, "language"),
		}
		if rate, err := strconv.Atoi(strings.TrimSpace(stream.BitRate)); err == nil && rate > 0 {
			track.BitrateKbps = rate / 1000
		}
		media.AudioTracks = append(media.AudioTracks, track)
	}
	return media, nil
}

func tagValue(tags map[string]string, key string) string {
	for k, v := range tags {
		if strings.EqualFold(k, key) {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

func inspectWithFFmpeg(ffmpegPath, path string) (ToolMediaInfo, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, ffmpegPath, "-hide_banner", "-nostdin", "-i", path).CombinedOutput()
	// ffmpeg exits 1 when no output target is given; the banner is still useful.
	text := string(out)
	if len(text) == 0 && err != nil {
		return ToolMediaInfo{}, err
	}
	media := ToolMediaInfo{AudioTracks: []ToolAudioTrack{}}
	if match := ffmpegDuration.FindStringSubmatch(text); len(match) == 4 {
		hours, _ := strconv.Atoi(match[1])
		minutes, _ := strconv.Atoi(match[2])
		seconds, _ := strconv.ParseFloat(match[3], 64)
		total := float64(hours*3600+minutes*60) + seconds
		if total > 0 {
			media.DurationMs = int64(total * 1000)
		}
	}
	for _, raw := range strings.Split(text, "\n") {
		line := strings.TrimSpace(raw)
		if strings.HasPrefix(strings.ToLower(line), "title") {
			if _, value, ok := strings.Cut(line, ":"); ok && media.Title == "" {
				media.Title = strings.TrimSpace(value)
			}
			continue
		}
		match := ffmpegAudioRe.FindStringSubmatch(line)
		if len(match) != 4 {
			continue
		}
		track := ToolAudioTrack{
			Index:    len(media.AudioTracks),
			Codec:    match[3],
			Language: strings.TrimSpace(match[2]),
		}
		if ch := ffmpegChannels.FindStringSubmatch(line); len(ch) == 2 {
			track.Channels, _ = strconv.Atoi(ch[1])
		} else if strings.Contains(line, "mono") {
			track.Channels = 1
		} else if strings.Contains(line, "stereo") {
			track.Channels = 2
		}
		if br := ffmpegKbitRate.FindStringSubmatch(line); len(br) == 2 {
			track.BitrateKbps, _ = strconv.Atoi(br[1])
		}
		media.AudioTracks = append(media.AudioTracks, track)
	}
	if media.DurationMs == 0 && len(media.AudioTracks) == 0 {
		return ToolMediaInfo{}, errors.New("无法读取媒体信息")
	}
	return media, nil
}

// probeDurationMs returns the duration of a media file in milliseconds, or 0
// when it cannot be determined.
func probeDurationMs(path string) int64 {
	media, err := inspectToolMedia(path)
	if err != nil {
		return 0
	}
	return media.DurationMs
}
