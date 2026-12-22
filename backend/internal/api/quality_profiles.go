package api

import (
	"errors"
	"fmt"
	"sort"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// QualityProfile is a product-level download/export preference. Sources expose
// different tiers and formats, so profiles define bands, format rules and a
// deterministic fallback ladder instead of one raw bitrate number.
type QualityProfile string

const (
	QualityProfileCompact  QualityProfile = "compact"
	QualityProfileStandard QualityProfile = "standard"
	QualityProfileHigh     QualityProfile = "high"
	QualityProfileLossless QualityProfile = "lossless"
	QualityProfileBest     QualityProfile = "best"
)

var qualityProfileOrder = []QualityProfile{
	QualityProfileCompact,
	QualityProfileStandard,
	QualityProfileHigh,
	QualityProfileLossless,
	QualityProfileBest,
}

var losslessAudioFormats = map[string]bool{
	"flac": true, "wav": true, "ape": true, "alac": true,
	"aiff": true, "aif": true, "dsf": true, "dff": true,
}

var lossyAudioFormats = map[string]bool{
	"mp3": true, "m4a": true, "aac": true, "ogg": true,
	"opus": true, "wma": true,
}

type qualityProfileSpec struct {
	ID             QualityProfile
	Label          string
	Description    string
	AllowedFormats []string
	MinBitrate     int
	MaxBitrate     int
	LosslessOnly   bool
	PreferLossless bool
	FormatOrder    []string
}

func normalizeQualityProfile(value string) (QualityProfile, bool) {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "compact", "small", "low":
		return QualityProfileCompact, true
	case "standard", "normal", "medium":
		return QualityProfileStandard, true
	case "high", "hq":
		return QualityProfileHigh, true
	case "lossless", "flac":
		return QualityProfileLossless, true
	case "best", "auto", "":
		return QualityProfileBest, true
	default:
		return "", false
	}
}

func legacyPreferredQualityProfile(value string) QualityProfile {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "high":
		return QualityProfileHigh
	case "lossless":
		return QualityProfileLossless
	default:
		// best and studio both keep the legacy "take the source's best" path.
		return QualityProfileBest
	}
}

func profileForLegacySetting(value QualityProfile) string {
	switch value {
	case QualityProfileHigh:
		return "high"
	case QualityProfileLossless:
		return "lossless"
	default:
		return "best"
	}
}

func qualityProfileSpecs() map[QualityProfile]qualityProfileSpec {
	return map[QualityProfile]qualityProfileSpec{
		QualityProfileCompact: {
			ID:             QualityProfileCompact,
			Label:          "Compact",
			Description:    "Smallest lossy stream, typically 64-128 kbps. Good for tight storage and casual listening.",
			AllowedFormats: []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"},
			MinBitrate:     32,
			MaxBitrate:     128,
			FormatOrder:    []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"},
		},
		QualityProfileStandard: {
			ID:             QualityProfileStandard,
			Label:          "Standard",
			Description:    "Balanced lossy quality, typically 128-192 kbps.",
			AllowedFormats: []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"},
			MinBitrate:     128,
			MaxBitrate:     192,
			FormatOrder:    []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"},
		},
		QualityProfileHigh: {
			ID:             QualityProfileHigh,
			Label:          "High",
			Description:    "High-quality lossy stream, typically 256-320 kbps.",
			AllowedFormats: []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"},
			MinBitrate:     256,
			MaxBitrate:     320,
			FormatOrder:    []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"},
		},
		QualityProfileLossless: {
			ID:             QualityProfileLossless,
			Label:          "Lossless",
			Description:    "FLAC/WAV/ALAC and hi-res when the account is entitled. Falls back to high-quality lossy with a downgrade flag.",
			AllowedFormats: []string{"flac", "wav", "ape", "alac", "aiff", "aif", "dsf", "dff"},
			LosslessOnly:   true,
			PreferLossless: true,
			FormatOrder:    []string{"flac", "wav", "alac", "ape", "aiff", "aif", "dsf", "dff"},
		},
		QualityProfileBest: {
			ID:             QualityProfileBest,
			Label:          "Best",
			Description:    "Source default: prefer lossless and the highest available bitrate. Keeps legacy behaviour.",
			AllowedFormats: []string{"flac", "wav", "ape", "alac", "aiff", "aif", "dsf", "dff", "mp3", "m4a", "aac", "ogg", "opus", "wma"},
			PreferLossless: true,
			FormatOrder:    []string{"flac", "wav", "alac", "ape", "aiff", "aif", "dsf", "dff", "mp3", "m4a", "aac", "ogg", "opus", "wma"},
		},
	}
}

// QualityProfileInfo is the public description of a product quality profile.
type QualityProfileInfo struct {
	ID             string   `json:"id"`
	Label          string   `json:"label"`
	Description    string   `json:"description"`
	MinBitrate     int      `json:"minBitrate,omitempty"`
	MaxBitrate     int      `json:"maxBitrate,omitempty"`
	LosslessOnly   bool     `json:"losslessOnly,omitempty"`
	PreferLossless bool     `json:"preferLossless,omitempty"`
	AllowedFormats []string `json:"allowedFormats"`
	FormatOrder    []string `json:"formatOrder,omitempty"`
}

func qualityProfilesInfo() []QualityProfileInfo {
	specs := qualityProfileSpecs()
	out := make([]QualityProfileInfo, 0, len(qualityProfileOrder))
	for _, id := range qualityProfileOrder {
		spec := specs[id]
		out = append(out, QualityProfileInfo{
			ID: string(spec.ID), Label: spec.Label, Description: spec.Description,
			MinBitrate: spec.MinBitrate, MaxBitrate: spec.MaxBitrate,
			LosslessOnly: spec.LosslessOnly, PreferLossless: spec.PreferLossless,
			AllowedFormats: append([]string(nil), spec.AllowedFormats...),
			FormatOrder:    append([]string(nil), spec.FormatOrder...),
		})
	}
	return out
}

func normalizeAudioFormat(value string) string {
	format := strings.ToLower(strings.TrimSpace(value))
	format = strings.TrimPrefix(format, ".")
	switch format {
	case "mpeg", "mp3":
		return "mp3"
	case "m4a", "mp4", "aac", "alac":
		if format == "mp4" {
			return "m4a"
		}
		return format
	case "vorbis", "oga":
		return "ogg"
	case "wave":
		return "wav"
	default:
		return format
	}
}

func isLosslessFormat(format string) bool {
	return losslessAudioFormats[normalizeAudioFormat(format)]
}

func isAllowedAudioFormat(format string, allowed []string) bool {
	normalized := normalizeAudioFormat(format)
	if normalized == "" {
		return true
	}
	for _, candidate := range allowed {
		if normalizeAudioFormat(candidate) == normalized {
			return true
		}
	}
	return false
}

func formatRank(format string, order []string) int {
	normalized := normalizeAudioFormat(format)
	for i, candidate := range order {
		if normalizeAudioFormat(candidate) == normalized {
			return i
		}
	}
	return len(order) + 1
}

// QualityOptions is a download/stream-time preference. Profile selects a
// product quality policy; MinBitrate/PreferLossless remain supported legacy
// aliases. Format optionally requires a target container, and Tier pins one
// source tier value (for example highs/lossless/hires) when valid.
type QualityOptions struct {
	MinBitrate     int    `json:"minBitrate,omitempty"`
	PreferLossless bool   `json:"preferLossless,omitempty"`
	Profile        string `json:"profile,omitempty"`
	Format         string `json:"format,omitempty"`
	Tier           string `json:"tier,omitempty"`
	Bitrate        int    `json:"bitrate,omitempty"`
}

func (q QualityOptions) enabled() bool {
	return q.MinBitrate > 0 || q.PreferLossless || strings.TrimSpace(q.Profile) != "" ||
		strings.TrimSpace(q.Format) != "" || strings.TrimSpace(q.Tier) != "" || q.Bitrate > 0
}

func (q QualityOptions) normalizedProfile() QualityProfile {
	if profile, ok := normalizeQualityProfile(q.Profile); ok && strings.TrimSpace(q.Profile) != "" {
		return profile
	}
	return QualityProfileBest
}

func (q QualityOptions) spec() qualityProfileSpec {
	return qualityProfileSpecs()[q.normalizedProfile()]
}

func (q QualityOptions) targetFormat() string {
	if format := normalizeAudioFormat(q.Format); format != "" {
		return format
	}
	return ""
}

// scoreSong keeps the legacy ordering signal: lossless first, then bitrate.
func (q QualityOptions) scoreSong(song model.Song) int {
	score := song.Bitrate
	if (q.PreferLossless || q.spec().PreferLossless) && isLosslessExt(song.Ext) {
		score += 100000
	}
	return score
}

// allows keeps legacy candidate filtering: known bitrate below the floor is
// rejected; unknown bitrates pass and are verified after download.
func (q QualityOptions) allows(song model.Song) bool {
	if q.MinBitrate <= 0 || song.Bitrate <= 0 {
		return true
	}
	return song.Bitrate >= q.MinBitrate
}

func isKnownAudioFormat(format string) bool {
	normalized := normalizeAudioFormat(format)
	if normalized == "" {
		return false
	}
	if isLosslessFormat(normalized) {
		return true
	}
	return isAllowedAudioFormat(normalized, []string{"mp3", "m4a", "aac", "ogg", "opus", "wma"})
}

func validateQualityOptions(opts QualityOptions) (QualityOptions, error) {
	if strings.TrimSpace(opts.Profile) != "" {
		profile, ok := normalizeQualityProfile(opts.Profile)
		if !ok {
			return QualityOptions{}, errors.New("profile must be compact, standard, high, lossless or best")
		}
		opts.Profile = string(profile)
	}
	if format := normalizeAudioFormat(opts.Format); format != "" {
		if !isKnownAudioFormat(format) {
			return QualityOptions{}, errors.New("format must be a supported audio format such as mp3, m4a, ogg, flac or wav")
		}
		opts.Format = format
	}
	if strings.TrimSpace(opts.Tier) != "" {
		tier, ok := model.NormalizeAudioQuality(opts.Tier)
		if !ok {
			return QualityOptions{}, errors.New("tier is not a recognized source quality value")
		}
		opts.Tier = string(tier)
	}
	if opts.MinBitrate < 0 || opts.MinBitrate > 10000 {
		return QualityOptions{}, errors.New("minBitrate must be between 0 and 10000 kbps")
	}
	if opts.Bitrate < 0 || opts.Bitrate > 10000 {
		return QualityOptions{}, errors.New("bitrate must be between 0 and 10000 kbps")
	}
	return opts, nil
}

// qualityTierChoice describes how a source tier matches a policy.
type qualityTierChoice struct {
	Option          model.AudioQualityOption
	ExactFormat     bool
	InBand          bool
	Downgraded      bool
	Upgraded        bool
	TranscodeNeeded bool
}

// chooseQualityTier selects one available source tier for a policy. It prefers
// tiers that fit the profile band and requested format, then falls back
// deterministically (nearest band, then format mismatch marked for transcoding).
func qualityTierValueRank(value string) int {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "master":
		return 0
	case "atmos_51":
		return 1
	case "atmos":
		return 2
	case "spatial":
		return 3
	case "hires":
		return 4
	case "vivid":
		return 5
	case "lossless":
		return 6
	case "ultra":
		return 7
	case "high":
		return 8
	case "higher":
		return 9
	case "standard":
		return 10
	case "low":
		return 11
	default:
		return 20
	}
}

func chooseQualityTier(options []model.AudioQualityOption, opts QualityOptions) (qualityTierChoice, bool) {
	if len(options) == 0 {
		return qualityTierChoice{}, false
	}
	profile := opts.normalizedProfile()
	spec := qualityProfileSpecs()[profile]
	requestedFormat := opts.targetFormat()
	targetBitrate := opts.Bitrate
	pinnedTier := strings.ToLower(strings.TrimSpace(opts.Tier))

	type candidate struct {
		choice  qualityTierChoice
		sortKey string
	}
	candidates := make([]candidate, 0, len(options))
	for _, option := range options {
		value := strings.ToLower(string(osTrim(option.Value)))
		if value == "auto" || value == "preview" {
			// Preview options are never selected for downloads or full playback.
			if value == "preview" && (profile == QualityProfileBest || requestedFormat == "preview") {
				continue
			}
			continue
		}
		format := normalizeAudioFormat(option.Format)
		if format == "" && option.Value == "lossless" {
			format = "flac"
		}
		lossless := isLosslessFormat(format)
		if pinnedTier != "" && value != pinnedTier {
			continue
		}
		bitrate := option.Bitrate
		if bitrate == 0 && targetBitrate > 0 {
			bitrate = targetBitrate
		}
		inBand := true
		if spec.LosslessOnly {
			inBand = lossless
		} else if profile != QualityProfileBest {
			if lossless {
				inBand = false
			} else if spec.MinBitrate > 0 && bitrate > 0 && bitrate < spec.MinBitrate {
				inBand = false
			} else if spec.MaxBitrate > 0 && bitrate > spec.MaxBitrate {
				inBand = false
			}
		}
		if targetBitrate > 0 && !spec.LosslessOnly && bitrate > 0 {
			// An explicit bitrate behaves as a soft cap for lossy profiles.
			if bitrate > targetBitrate {
				inBand = false
			}
		}
		exactFormat := requestedFormat == "" || format == requestedFormat
		downgraded := profile == QualityProfileLossless && !lossless
		upgraded := profile == QualityProfileCompact && bitrate > spec.MaxBitrate && spec.MaxBitrate > 0
		transcode := requestedFormat != "" && format != requestedFormat
		if pinnedTier != "" {
			// An explicit tier override is taken as requested; only an
			// incompatible requested container still needs transcoding.
			inBand = true
			downgraded = false
			upgraded = false
		}
		choice := qualityTierChoice{
			Option: option, ExactFormat: exactFormat, InBand: inBand,
			Downgraded: downgraded, Upgraded: upgraded, TranscodeNeeded: transcode,
		}
		// Deterministic sort key encoded as a comparable string:
		// exact format first, then in-band, then appropriate bitrate/format order.
		rankBucket := 0
		if !exactFormat {
			rankBucket += 8
		}
		if !inBand {
			rankBucket += 4
		}
		if downgraded || upgraded {
			rankBucket += 2
		}
		if profile == QualityProfileBest && spec.PreferLossless && !lossless {
			// Best prefers lossless over a higher-bitrate lossy tier (for
			// example QQ's 640 kbps OGG) as documented.
			rankBucket++
		}
		bitrateOrder := 0
		switch profile {
		case QualityProfileCompact:
			// Smaller is better; unknown last.
			if bitrate > 0 {
				bitrateOrder = bitrate
			} else {
				bitrateOrder = 9999
			}
		default:
			// Higher is better; unknown last.
			if bitrate > 0 {
				bitrateOrder = 10000 - bitrate
			} else {
				bitrateOrder = 9999
			}
		}
		formatOrder := formatRank(format, spec.FormatOrder)
		tierOrder := qualityTierValueRank(value)
		sortKey := fmt.Sprintf("%02d-%05d-%02d-%02d-%s", rankBucket, bitrateOrder, formatOrder, tierOrder, value)
		candidates = append(candidates, candidate{choice: choice, sortKey: sortKey})
	}
	if len(candidates) == 0 {
		return qualityTierChoice{}, false
	}
	sort.SliceStable(candidates, func(i, j int) bool { return candidates[i].sortKey < candidates[j].sortKey })
	return candidates[0].choice, true
}

func osTrim(value model.AudioQuality) string {
	return strings.TrimSpace(string(value))
}

// ResolutionReport is the additive quality report attached to stream and
// download results.
type ResolutionReport struct {
	Profile         string   `json:"profile,omitempty"`
	RequestedFormat string   `json:"requestedFormat,omitempty"`
	ChosenTier      string   `json:"chosenTier,omitempty"`
	ChosenTierLabel string   `json:"chosenTierLabel,omitempty"`
	SourceFormat    string   `json:"sourceFormat,omitempty"`
	OutputFormat    string   `json:"outputFormat,omitempty"`
	Bitrate         int      `json:"bitrate,omitempty"`
	SizeBytes       int64    `json:"sizeBytes,omitempty"`
	Downgraded      bool     `json:"downgraded,omitempty"`
	Upgraded        bool     `json:"upgraded,omitempty"`
	TranscodeNeeded bool     `json:"transcodeNeeded,omitempty"`
	Fallback        bool     `json:"fallback,omitempty"`
	FallbackSteps   []string `json:"fallbackSteps,omitempty"`
	Reason          string   `json:"reason,omitempty"`
	Preview         bool     `json:"preview"`
}

func reportFromEntry(entry *streamEntry, opts QualityOptions) ResolutionReport {
	report := ResolutionReport{
		Profile:         string(opts.normalizedProfile()),
		RequestedFormat: opts.targetFormat(),
		Preview:         entry.Preview,
		Fallback:        entry.FallbackSource != "",
	}
	if strings.TrimSpace(opts.Profile) == "" && strings.TrimSpace(opts.Tier) == "" &&
		strings.TrimSpace(opts.Format) == "" && opts.MinBitrate == 0 && !opts.PreferLossless {
		report.Profile = ""
	}
	if entry.SelectedTier != "" {
		report.ChosenTier = entry.SelectedTier
		report.ChosenTierLabel = entry.SelectedTierLabel
	}
	report.SourceFormat = normalizeAudioFormat(entry.Ext)
	report.OutputFormat = normalizeAudioFormat(entry.PlannedExt)
	if report.OutputFormat == "" {
		report.OutputFormat = report.SourceFormat
	}
	report.Bitrate = entry.Song.Bitrate
	if report.Bitrate == 0 && entry.Bitrate > 0 {
		report.Bitrate = entry.Bitrate
	}
	report.SizeBytes = entry.SizeBytes
	report.Downgraded = entry.Downgraded
	report.Upgraded = entry.Upgraded
	report.TranscodeNeeded = entry.TranscodeNeeded
	report.FallbackSteps = append([]string(nil), entry.FallbackSteps...)
	report.Reason = entry.QualityReason
	if len(report.FallbackSteps) == 0 && report.Fallback {
		report.FallbackSteps = append(report.FallbackSteps, "source-fallback")
	}
	return report
}
