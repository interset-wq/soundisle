package api

import (
	"errors"
	"fmt"
	"strings"
)

// ExportPreset describes one device/offline export target. Built-in presets
// cover the universal TF-card/car MP3 profile plus advanced containers that
// are explicitly marked non-universal.
type ExportPreset struct {
	ID               string `json:"id"`
	Name             string `json:"name"`
	Description      string `json:"description,omitempty"`
	Format           string `json:"format"`
	Lossy            bool   `json:"lossy"`
	QualityProfile   string `json:"qualityProfile,omitempty"`
	BitrateDefault   int    `json:"bitrateDefault,omitempty"`
	BitrateOptions   []int  `json:"bitrateOptions,omitempty"`
	SampleRate       int    `json:"sampleRate,omitempty"`
	Channels         string `json:"channels,omitempty"`
	TagVersion       string `json:"tagVersion,omitempty"`
	EmbedCover       bool   `json:"embedCover"`
	SidecarLyrics    bool   `json:"sidecarLyrics"`
	PlaylistFile     bool   `json:"playlistFile"`
	Layout           string `json:"layout,omitempty"`
	FilenameTemplate string `json:"filenameTemplate,omitempty"`
	Universal        bool   `json:"universal"`
	Warning          string `json:"warning,omitempty"`
	Custom           bool   `json:"custom,omitempty"`
	Available        bool   `json:"available"`
	Reason           string `json:"reason,omitempty"`
}

var builtinExportPresetList = []ExportPreset{
	{
		ID:               "tf-card-mp3",
		Name:             "通用 MP3（TF 卡 / 车载）",
		Description:      "CBR MP3、44.1 kHz、立体声、ID3v2.3；适合 TF 卡、车载、MP3/MP4 播放器。",
		Format:           "mp3",
		Lossy:            true,
		QualityProfile:   "high",
		BitrateDefault:   192,
		BitrateOptions:   []int{128, 192, 256, 320},
		SampleRate:       44100,
		Channels:         "stereo",
		TagVersion:       "ID3v2.3",
		EmbedCover:       true,
		SidecarLyrics:    true,
		PlaylistFile:     true,
		Layout:           "flat",
		FilenameTemplate: "{index} - {artist} - {title}",
		Universal:        true,
	},
	{
		ID:               "tf-card-compact",
		Name:             "紧凑 MP3（小容量 TF 卡）",
		Description:      "更小的 MP3 体积，默认 128 kbps；适合容量紧张的 TF 卡，仍保持通用兼容。",
		Format:           "mp3",
		Lossy:            true,
		QualityProfile:   "compact",
		BitrateDefault:   128,
		BitrateOptions:   []int{64, 96, 128, 160, 192},
		SampleRate:       44100,
		Channels:         "stereo",
		TagVersion:       "ID3v2.3",
		EmbedCover:       true,
		SidecarLyrics:    true,
		PlaylistFile:     true,
		Layout:           "flat",
		FilenameTemplate: "{index} - {artist} - {title}",
		Universal:        true,
	},
	{
		ID:               "mp3-hifi",
		Name:             "高保真 MP3（256/320）",
		Description:      "320 kbps CBR MP3、44.1 kHz、立体声、ID3v2.3；高音质且仍保持通用 MP3 兼容。",
		Format:           "mp3",
		Lossy:            true,
		QualityProfile:   "high",
		BitrateDefault:   320,
		BitrateOptions:   []int{256, 320},
		SampleRate:       44100,
		Channels:         "stereo",
		TagVersion:       "ID3v2.3",
		EmbedCover:       true,
		SidecarLyrics:    true,
		PlaylistFile:     true,
		Layout:           "flat",
		FilenameTemplate: "{index} - {artist} - {title}",
		Universal:        true,
	},
	{
		ID:               "m4a-advanced",
		Name:             "M4A / AAC（进阶）",
		Description:      "AAC/M4A 压缩音频；部分车载、MP3/MP4 播放器与 TF 卡设备不识别 M4A。",
		Format:           "m4a",
		Lossy:            true,
		QualityProfile:   "high",
		BitrateDefault:   256,
		BitrateOptions:   []int{128, 192, 256, 320},
		SampleRate:       44100,
		Channels:         "stereo",
		EmbedCover:       true,
		SidecarLyrics:    true,
		PlaylistFile:     true,
		Layout:           "flat",
		FilenameTemplate: "{index} - {artist} - {title}",
		Universal:        false,
		Warning:          "M4A/AAC 不是通用格式：请先确认车载、MP3/MP4 播放器或 TF 卡设备支持 AAC；不确定时请选择通用 MP3 预设。",
	},
	{
		ID:               "flac-lossless",
		Name:             "FLAC 无损（进阶）",
		Description:      "无损 FLAC；多数车载、MP3/MP4 播放器和普通 TF 卡播放器不原生支持。",
		Format:           "flac",
		Lossy:            false,
		QualityProfile:   "lossless",
		SampleRate:       0,
		Channels:         "keep",
		EmbedCover:       true,
		SidecarLyrics:    true,
		PlaylistFile:     true,
		Layout:           "flat",
		FilenameTemplate: "{index} - {artist} - {title}",
		Universal:        false,
		Warning:          "FLAC 是无损格式，但并非通用格式：多数车载/MP3 播放器与部分 TF 卡设备无法播放 FLAC；设备只支持 MP3 时请选择通用 MP3 预设。",
	},
}

func builtinExportPresets() []ExportPreset {
	out := make([]ExportPreset, len(builtinExportPresetList))
	for i, preset := range builtinExportPresetList {
		preset.BitrateOptions = append([]int(nil), preset.BitrateOptions...)
		preset.Available = true
		out[i] = preset
	}
	return out
}

func findBuiltinExportPreset(id string) (ExportPreset, bool) {
	id = strings.ToLower(strings.TrimSpace(id))
	if id == "" {
		id = "tf-card-mp3"
	}
	if id == "mp3" || id == "tf-card" {
		id = "tf-card-mp3"
	}
	if id == "compact" || id == "tf-compact" {
		id = "tf-card-compact"
	}
	for _, preset := range builtinExportPresets() {
		if preset.ID == id {
			return preset, true
		}
	}
	return ExportPreset{}, false
}

func normalizeExportLayout(value string) (string, bool) {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "", "flat":
		return "flat", true
	case "artist_album", "artist-album", "artist/album", "artist_album_folder":
		return "artist_album", true
	case "playlist", "playlists", "collection":
		return "playlist", true
	default:
		return "", false
	}
}

func normalizeExportChannels(value string) (string, bool) {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "", "keep", "source":
		return "keep", true
	case "stereo", "2":
		return "stereo", true
	case "mono", "1":
		return "mono", true
	default:
		return "", false
	}
}

func normalizeExportTagVersion(value string) string {
	value = strings.ToUpper(strings.TrimSpace(value))
	switch value {
	case "", "NONE", "NONE/":
		return ""
	case "ID3V2.3", "ID3V23", "ID3V2.3.0", "2.3", "3":
		return "ID3v2.3"
	case "ID3V2.4", "ID3V24", "ID3V2.4.0", "2.4", "4":
		return "ID3v2.4"
	default:
		return strings.TrimSpace(value)
	}
}

func exportBitrateAllowed(preset ExportPreset, bitrate int) bool {
	for _, option := range preset.BitrateOptions {
		if option == bitrate {
			return true
		}
	}
	return false
}

func exportBitrateOptionsText(options []int) string {
	if len(options) == 0 {
		return "no bitrate option"
	}
	parts := make([]string, len(options))
	for i, option := range options {
		parts[i] = fmt.Sprintf("%d", option)
	}
	return strings.Join(parts, "/")
}

// validateExportPreset normalizes and validates a built-in or custom preset.
func validateExportPreset(preset ExportPreset) (ExportPreset, error) {
	preset.Name = strings.TrimSpace(preset.Name)
	if preset.Name == "" {
		return ExportPreset{}, errors.New("preset name is required")
	}
	preset.Format = normalizeAudioFormat(preset.Format)
	if preset.Format == "" {
		return ExportPreset{}, errors.New("preset format is required (mp3, m4a, flac, wav or ogg)")
	}
	if _, ok := formatSpecFor(preset.Format); !ok {
		return ExportPreset{}, fmt.Errorf("preset format %q is not supported by the export engine", preset.Format)
	}
	preset.Lossy = isLossyFormat(preset.Format)
	preset.QualityProfile = strings.ToLower(strings.TrimSpace(preset.QualityProfile))
	if preset.QualityProfile == "" {
		if preset.Lossy {
			preset.QualityProfile = "high"
		} else {
			preset.QualityProfile = "lossless"
		}
	}
	if _, ok := normalizeQualityProfile(preset.QualityProfile); !ok {
		return ExportPreset{}, errors.New("qualityProfile must be compact, standard, high, lossless or best")
	}
	layout, ok := normalizeExportLayout(preset.Layout)
	if !ok {
		return ExportPreset{}, errors.New("layout must be flat, artist_album or playlist")
	}
	preset.Layout = layout
	channels, ok := normalizeExportChannels(preset.Channels)
	if !ok {
		return ExportPreset{}, errors.New("channels must be keep, stereo or mono")
	}
	preset.Channels = channels
	if preset.SampleRate < 0 || (preset.SampleRate != 0 && (preset.SampleRate < 8000 || preset.SampleRate > 192000)) {
		return ExportPreset{}, errors.New("sampleRate must be 0 or between 8000 and 192000 Hz")
	}
	preset.TagVersion = normalizeExportTagVersion(preset.TagVersion)
	if preset.TagVersion != "" && preset.TagVersion != "ID3v2.3" && preset.TagVersion != "ID3v2.4" {
		return ExportPreset{}, errors.New("tagVersion supports ID3v2.3, ID3v2.4 or empty")
	}
	if preset.Format != "mp3" && preset.TagVersion != "" {
		return ExportPreset{}, errors.New("tagVersion is only supported for MP3 presets")
	}
	if preset.Format == "mp3" && preset.TagVersion == "" {
		preset.TagVersion = "ID3v2.3"
	}
	if preset.Lossy {
		options := make([]int, 0, len(preset.BitrateOptions))
		seen := map[int]bool{}
		for _, raw := range preset.BitrateOptions {
			if raw < 32 || raw > 320 {
				return ExportPreset{}, fmt.Errorf("bitrate option %d must be between 32 and 320 kbps", raw)
			}
			if seen[raw] {
				continue
			}
			seen[raw] = true
			options = append(options, raw)
		}
		preset.BitrateOptions = options
		if preset.BitrateDefault == 0 {
			if len(options) > 0 {
				preset.BitrateDefault = options[0]
			} else {
				preset.BitrateDefault = 192
			}
		}
		if preset.BitrateDefault < 32 || preset.BitrateDefault > 320 {
			return ExportPreset{}, errors.New("bitrateDefault must be between 32 and 320 kbps")
		}
		if len(options) > 0 && !exportBitrateAllowed(preset, preset.BitrateDefault) {
			preset.BitrateOptions = append([]int{preset.BitrateDefault}, options...)
		}
	} else {
		preset.BitrateDefault = 0
		preset.BitrateOptions = nil
	}
	if strings.TrimSpace(preset.FilenameTemplate) == "" {
		preset.FilenameTemplate = "{index} - {artist} - {title}"
	}
	// Universal compatibility is derived from the actual container/rate/tag
	// rule rather than trusting an explicit claim.
	preset.Universal = preset.Format == "mp3" && preset.Lossy &&
		preset.SampleRate == 44100 && preset.Channels == "stereo" &&
		preset.TagVersion == "ID3v2.3"
	if preset.Format == "mp3" && !preset.Universal {
		preset.Warning = firstNonEmpty(preset.Warning,
			"此 MP3 预设不是 44.1 kHz 立体声 CBR + ID3v2.3 的通用组合；部分老旧设备可能不兼容。")
	}
	if preset.Format != "mp3" && strings.TrimSpace(preset.Warning) == "" {
		preset.Warning = fmt.Sprintf("%s 不是通用 MP3 格式；请确认目标设备支持该格式，否则请选择通用 MP3 预设。",
			strings.ToUpper(preset.Format))
	}
	preset.Available = true
	preset.Reason = ""
	return preset, nil
}

func isLossyFormat(format string) bool {
	return lossyAudioFormats[normalizeAudioFormat(format)]
}

// resolveExportOptions applies request overrides on top of a preset.
func resolveExportOptions(preset ExportPreset, req ExportRequest) (ExportOptions, error) {
	normalized, err := validateExportPreset(preset)
	if err != nil {
		return ExportOptions{}, err
	}
	layout := normalized.Layout
	if strings.TrimSpace(req.Layout) != "" {
		var ok bool
		layout, ok = normalizeExportLayout(req.Layout)
		if !ok {
			return ExportOptions{}, errors.New("layout must be flat, artist_album or playlist")
		}
	}
	bitrate := req.Bitrate
	if normalized.Lossy {
		if bitrate == 0 {
			bitrate = normalized.BitrateDefault
		}
		if bitrate < 32 || bitrate > 320 {
			return ExportOptions{}, errors.New("bitrate must be between 32 and 320 kbps")
		}
		if len(normalized.BitrateOptions) > 0 && !exportBitrateAllowed(normalized, bitrate) {
			return ExportOptions{}, fmt.Errorf("bitrate %d is not offered by preset %s (choose %s)",
				bitrate, normalized.ID, exportBitrateOptionsText(normalized.BitrateOptions))
		}
	} else if bitrate != 0 {
		return ExportOptions{}, fmt.Errorf("preset %s is lossless and does not use a bitrate option", normalized.ID)
	}
	embedCover := normalized.EmbedCover
	if req.EmbedCover != nil {
		embedCover = *req.EmbedCover
	}
	sidecarLyrics := normalized.SidecarLyrics
	if req.SidecarLyrics != nil {
		sidecarLyrics = *req.SidecarLyrics
	}
	playlistFile := normalized.PlaylistFile
	if req.PlaylistFile != nil {
		playlistFile = *req.PlaylistFile
	}
	template := normalized.FilenameTemplate
	if strings.TrimSpace(req.FilenameTempl) != "" {
		template = strings.TrimSpace(req.FilenameTempl)
	}
	return ExportOptions{
		Preset:           normalized.ID,
		PresetName:       normalized.Name,
		Format:           normalized.Format,
		Lossy:            normalized.Lossy,
		QualityProfile:   normalized.QualityProfile,
		BitrateKbps:      bitrate,
		SampleRate:       normalized.SampleRate,
		Channels:         normalized.Channels,
		TagVersion:       normalized.TagVersion,
		EmbedCover:       embedCover,
		SidecarLyrics:    sidecarLyrics,
		PlaylistFile:     playlistFile,
		Layout:           layout,
		FilenameTemplate: template,
		AsciiFilenames:   req.AsciiFilenames != nil && *req.AsciiFilenames,
		Universal:        normalized.Universal,
		Warning:          normalized.Warning,
	}, nil
}

func exportPresetAvailability(preset ExportPreset, caps ToolCapabilities) (bool, string) {
	if !caps.FFmpegAvailable {
		return false, firstNonEmpty(caps.Message, "ffmpeg is not available")
	}
	state, ok := formatOutputState(caps, preset.Format)
	if !ok || !state.Available {
		if ok && state.Reason != "" {
			return false, state.Reason
		}
		return false, fmt.Sprintf("ffmpeg cannot encode %s", preset.Format)
	}
	return true, ""
}

func applyExportPresetAvailability(preset ExportPreset, caps ToolCapabilities) ExportPreset {
	available, reason := exportPresetAvailability(preset, caps)
	preset.Available = available
	preset.Reason = reason
	return preset
}
