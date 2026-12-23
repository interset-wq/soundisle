package api

import (
	"context"
	"errors"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

func needsQualityTierSelection(opts QualityOptions) bool {
	if strings.TrimSpace(opts.Tier) != "" || strings.TrimSpace(opts.Format) != "" || opts.Bitrate > 0 {
		return true
	}
	if profile, ok := normalizeQualityProfile(opts.Profile); ok && strings.TrimSpace(opts.Profile) != "" && profile != QualityProfileBest {
		return true
	}
	return opts.MinBitrate > 0 || opts.PreferLossless
}

func (m *StreamManager) resolveDirectWithQuality(ctx context.Context, song model.Song, opts QualityOptions) (*streamEntry, string, error) {
	if strings.EqualFold(song.Source, "local") || strings.EqualFold(song.Source, "file") {
		entry, token, err := m.resolveDirect(ctx, song)
		if err == nil {
			annotateLegacyQuality(entry, opts, nil)
		}
		return entry, token, err
	}
	var attempts []string
	if needsQualityTierSelection(opts) {
		p, err := m.provider(song.Source)
		if err == nil && p.downloadURLWithQuality != nil {
			// An explicit tier request is attempted directly even if it is not
			// in the cached account probe.
			if pinned := strings.TrimSpace(opts.Tier); pinned != "" {
				tierValue := pinned
				if normalized, ok := model.NormalizeAudioQuality(pinned); ok {
					tierValue = string(normalized)
				}
				choice := qualityTierChoice{Option: model.AudioQualityOption{Value: model.AudioQuality(tierValue)}, InBand: true}
				entry, token, tierErr := m.resolveWithQualityTier(ctx, p, song, choice, opts)
				if tierErr == nil {
					return entry, token, nil
				}
				attempts = append(attempts, "tier "+tierValue+" unavailable: "+tierErr.Error())
			} else if tiers, terr := m.qualityCatalog().options(song.Source, false); terr == nil && len(tiers) > 0 {
				remaining := append([]model.AudioQualityOption(nil), tiers...)
				for len(remaining) > 0 {
					choice, ok := chooseQualityTier(remaining, opts)
					if !ok {
						break
					}
					entry, token, tierErr := m.resolveWithQualityTier(ctx, p, song, choice, opts)
					if tierErr == nil {
						return entry, token, nil
					}
					attempts = append(attempts, "tier "+string(choice.Option.Value)+" unavailable: "+tierErr.Error())
					remaining = removeQualityOption(remaining, choice.Option)
				}
			} else if terr != nil {
				attempts = append(attempts, "quality probe failed: "+terr.Error())
			}
		}
	}
	entry, token, err := m.resolveDirect(ctx, song)
	if err != nil {
		return nil, "", err
	}
	annotateLegacyQuality(entry, opts, attempts)
	return entry, token, nil
}

func removeQualityOption(options []model.AudioQualityOption, drop model.AudioQualityOption) []model.AudioQualityOption {
	out := make([]model.AudioQualityOption, 0, len(options))
	for _, option := range options {
		if option.Value == drop.Value && option.Format == drop.Format && option.Bitrate == drop.Bitrate {
			continue
		}
		out = append(out, option)
	}
	return out
}

func (m *StreamManager) resolveWithQualityTier(ctx context.Context, p *provider, song model.Song, choice qualityTierChoice, opts QualityOptions) (*streamEntry, string, error) {
	url, err := p.downloadURLWithQuality(&song, string(choice.Option.Value))
	if err != nil {
		return nil, "", err
	}
	if strings.TrimSpace(url) == "" {
		return nil, "", errors.New("provider returned an empty download URL for the selected tier")
	}
	ext := normalizeAudioFormat(choice.Option.Format)
	if ext == "" {
		ext = firstNonEmpty(normalizeAudioFormat(song.Ext), "mp3")
	}
	entry := &streamEntry{
		Song:    song,
		URL:     url,
		Ext:     ext,
		Headers: sourceHeaders(song.Source),
	}
	if cookie := m.store.Cookie(song.Source); cookie != "" {
		entry.Headers.Set("Cookie", cookie)
	}
	if song.Extra != nil && (song.Extra["preview_only"] == "true" || song.Extra["preview"] == "true") {
		entry.Preview = true
	}
	if strings.EqualFold(string(choice.Option.Value), string(model.AudioQualityPreview)) {
		entry.Preview = true
	}
	entry.Song = song
	entry.Song.Ext = ext
	if choice.Option.Bitrate > 0 {
		entry.Song.Bitrate = choice.Option.Bitrate
		entry.Bitrate = choice.Option.Bitrate
	} else {
		entry.Bitrate = entry.Song.Bitrate
	}
	applyChoiceReport(entry, choice, opts)
	token := m.add(entry)
	return entry, token, nil
}

func applyChoiceReport(entry *streamEntry, choice qualityTierChoice, opts QualityOptions) {
	entry.SelectedTier = string(choice.Option.Value)
	entry.SelectedTierLabel = choice.Option.Label
	entry.PlannedExt = entry.Ext
	if choice.TranscodeNeeded {
		if format := opts.targetFormat(); format != "" {
			entry.PlannedExt = format
		}
	}
	entry.Downgraded = choice.Downgraded
	entry.Upgraded = choice.Upgraded
	entry.TranscodeNeeded = choice.TranscodeNeeded
	if entry.SizeBytes == 0 && entry.Song.Duration > 0 && entry.Song.Bitrate > 0 {
		entry.SizeBytes = int64(entry.Song.Duration) * int64(entry.Song.Bitrate) * 1000 / 8
	}
	var reasons []string
	if entry.SelectedTier != "" {
		reasons = append(reasons, "tier="+entry.SelectedTier)
	}
	if choice.TranscodeNeeded {
		reasons = append(reasons, "requested format "+opts.targetFormat()+" not available directly; transcode needed")
	}
	if choice.Downgraded {
		reasons = append(reasons, "lossless tier unavailable; falling back to lossy")
	}
	if choice.Upgraded {
		reasons = append(reasons, "no tier inside compact band; using next available")
	}
	entry.QualityReason = strings.Join(reasons, "; ")
}

func annotateLegacyQuality(entry *streamEntry, opts QualityOptions, attempts []string) {
	if entry == nil {
		return
	}
	entry.FallbackSteps = append(entry.FallbackSteps, attempts...)
	sourceFormat := normalizeAudioFormat(entry.Ext)
	entry.PlannedExt = entry.Ext
	requestedFormat := opts.targetFormat()
	if requestedFormat != "" && sourceFormat != requestedFormat {
		entry.TranscodeNeeded = true
		entry.PlannedExt = requestedFormat
	}
	profile := opts.normalizedProfile()
	if strings.TrimSpace(opts.Profile) != "" && profile == QualityProfileLossless && !isLosslessFormat(sourceFormat) {
		entry.Downgraded = true
	}
	bitrate := entry.Song.Bitrate
	if bitrate == 0 {
		bitrate = entry.Bitrate
	}
	if strings.TrimSpace(opts.Profile) != "" && profile == QualityProfileCompact {
		spec := qualityProfileSpecs()[QualityProfileCompact]
		if bitrate > spec.MaxBitrate && spec.MaxBitrate > 0 {
			entry.Upgraded = true
		}
	}
	if opts.MinBitrate > 0 && bitrate > 0 && bitrate < opts.MinBitrate {
		// Leave rejection to the existing floor checks/download verification.
		entry.FallbackSteps = append(entry.FallbackSteps, "below-min-bitrate")
	}
	if entry.SizeBytes == 0 && entry.Song.Duration > 0 && bitrate > 0 {
		entry.SizeBytes = int64(entry.Song.Duration) * int64(bitrate) * 1000 / 8
	}
	var reasons []string
	switch {
	case entry.TranscodeNeeded:
		reasons = append(reasons, "source format "+sourceFormat+" does not match requested format "+requestedFormat+"; transcode needed")
	case entry.Downgraded:
		reasons = append(reasons, "lossless tier unavailable; using source default")
	case entry.Upgraded:
		reasons = append(reasons, "no tier inside compact band; using source default")
	}
	if len(reasons) == 0 && len(attempts) > 0 {
		reasons = append(reasons, "quality tier probe/selection fallback")
	}
	entry.QualityReason = strings.Join(reasons, "; ")
}

func (m *StreamManager) candidateQualityRank(song model.Song, opts QualityOptions) int {
	if !needsQualityTierSelection(opts) {
		return 0
	}
	tiers, err := m.qualityCatalog().options(song.Source, false)
	if err != nil || len(tiers) == 0 {
		return 4
	}
	choice, ok := chooseQualityTier(tiers, opts)
	if !ok {
		return 4
	}
	rank := 0
	if !choice.ExactFormat {
		rank += 2
	}
	if !choice.InBand {
		rank += 1
	}
	if choice.Downgraded || choice.Upgraded {
		rank += 1
	}
	return rank
}

func entryQualityScore(entry *streamEntry, opts QualityOptions) int {
	if entry == nil {
		return -1
	}
	score := 0
	if opts.targetFormat() != "" && normalizeAudioFormat(entry.Ext) == opts.targetFormat() {
		score += 1_000_000
	}
	profile := opts.normalizedProfile()
	ext := normalizeAudioFormat(entry.Ext)
	bitrate := entry.Song.Bitrate
	if bitrate == 0 {
		bitrate = entry.Bitrate
	}
	if profile == QualityProfileLossless && isLosslessFormat(ext) {
		score += 500_000
	}
	if !entry.Downgraded {
		score += 100_000
	}
	if !entry.Upgraded {
		score += 50_000
	}
	if !entry.TranscodeNeeded {
		score += 25_000
	}
	score += bitrate
	return score
}

// entrySatisfiesQuality reports whether a direct resolution already meets the
// requested profile/format, so no cross-source fallback search is needed.
func entrySatisfiesQuality(entry *streamEntry, opts QualityOptions) bool {
	if entry == nil {
		return false
	}
	if opts.targetFormat() != "" && normalizeAudioFormat(entry.Ext) != opts.targetFormat() {
		return false
	}
	if entry.TranscodeNeeded || entry.Downgraded || entry.Upgraded {
		return false
	}
	ext := normalizeAudioFormat(entry.Ext)
	lossless := isLosslessFormat(ext)
	bitrate := entry.Song.Bitrate
	if bitrate == 0 {
		bitrate = entry.Bitrate
	}
	if opts.MinBitrate > 0 && bitrate > 0 && bitrate < opts.MinBitrate {
		return false
	}
	if opts.PreferLossless && !lossless {
		return false
	}
	spec := opts.spec()
	switch opts.normalizedProfile() {
	case QualityProfileLossless:
		return lossless
	case QualityProfileCompact, QualityProfileStandard, QualityProfileHigh:
		if lossless {
			return false
		}
		if bitrate <= 0 {
			return false
		}
		if spec.MinBitrate > 0 && bitrate < spec.MinBitrate {
			return false
		}
		if spec.MaxBitrate > 0 && bitrate > spec.MaxBitrate {
			return false
		}
		return true
	default:
		return true
	}
}

// effectiveDownloadQuality fills default profile/format from settings when the
// caller did not supply any quality preference. Explicit legacy minBitrate or
// preferLossless inputs keep priority.
func (s *Service) effectiveDownloadQuality(opts QualityOptions) QualityOptions {
	explicit := strings.TrimSpace(opts.Profile) != "" || strings.TrimSpace(opts.Format) != "" ||
		strings.TrimSpace(opts.Tier) != "" || opts.Bitrate > 0 || opts.MinBitrate > 0 || opts.PreferLossless
	if explicit {
		return opts
	}
	if s.Store != nil {
		settings := s.Store.Settings()
		// A remembered exact tier is the user's chosen default download
		// version, so it replaces the generic profile/format policy. The tier
		// carries its own container format.
		if tier := strings.TrimSpace(settings.DownloadTier); tier != "" {
			opts.Tier = tier
			return opts
		}
		profile := strings.TrimSpace(settings.DownloadProfile)
		if profile == "" {
			profile = string(legacyPreferredQualityProfile(settings.PreferredQuality))
		}
		if profile != "" && profile != string(QualityProfileBest) {
			opts.Profile = profile
		}
		if format := normalizeAudioFormat(settings.PreferredFormat); format != "" {
			opts.Format = format
		}
	}
	return opts
}

func (s *Service) effectivePlaybackQuality() QualityOptions {
	if s.Store == nil {
		return QualityOptions{}
	}
	settings := s.Store.Settings()
	profile := strings.TrimSpace(settings.PlaybackQuality)
	if profile == "" {
		profile = "best"
	}
	normalized, ok := normalizeQualityProfile(profile)
	if !ok || normalized == QualityProfileBest {
		return QualityOptions{}
	}
	return QualityOptions{Profile: string(normalized)}
}
