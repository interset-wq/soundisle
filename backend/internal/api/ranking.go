package api

import (
	"sort"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// Version markers that usually mean the candidate is not the studio recording
// the caller asked for. They are only ignored when the requested title itself
// contains the same marker (someone explicitly searching for a live version).
var inferiorMarkers = []string{
	"live", "现场", "演唱会", "remix", "混音", "dj", "demo", "小样",
	"片段", "铃声", "翻唱", "cover", "伴奏", "instrumental", "纯音乐",
	"karaoke", "ktv", "抖音", "加速版", "慢速版", "女声版", "男声版",
	"钢琴版", "吉他版", "8d", "试听", "乐谱", "扒谱", "tab谱",
}

func containsMarker(title string, marker string) bool {
	return strings.Contains(title, marker)
}

// songIsPreview reports whether a provider row is only a preview clip.
// Bilibili is a video platform: the upload is the whole video, so leaked
// preview_only markers are not previews there. Apple exposes preview URLs
// without an extra marker.
func songIsPreview(song model.Song) bool {
	source := strings.ToLower(strings.TrimSpace(song.Source))
	if source == "bilibili" {
		return false
	}
	if song.Extra != nil &&
		(song.Extra["preview"] == "true" || song.Extra["preview_only"] == "true") {
		return true
	}
	return source == "apple"
}

// withDerivedPreview returns a display copy with an additive preview flag for
// callers that look at extra.preview. Existing provider keys win and are never
// overwritten; the raw provider row stays untouched.
func withDerivedPreview(song model.Song) model.Song {
	if song.Extra != nil {
		if _, ok := song.Extra["preview"]; ok {
			return song
		}
	}
	extra := make(map[string]string, len(song.Extra)+1)
	for key, value := range song.Extra {
		extra[key] = value
	}
	extra["preview"] = "false"
	if songIsPreview(song) {
		extra["preview"] = "true"
	}
	song.Extra = extra
	return song
}

// inferiorVersion returns the marker that makes a candidate a lower-quality
// version of the requested track, or "" for a studio/unknown version.
func inferiorVersion(wantTitle, candidateTitle string) string {
	for _, marker := range inferiorMarkers {
		if containsMarker(candidateTitle, marker) && !containsMarker(wantTitle, marker) {
			return marker
		}
	}
	return ""
}

// artistMatch scores how closely a candidate artist matches the requested one.
// Exact matches beat collaborations that merely contain the name.
func artistMatch(want, got string) int {
	switch {
	case want == "" || got == "":
		return 0
	case got == want:
		return 80
	case strings.Contains(got, want):
		return 40
	case strings.Contains(want, got):
		return 30
	default:
		return -1
	}
}

// scoreCandidate is the single ranking rule shared by search and cross-source
// fallback. strict enables the download rules: the artist must match, inferior
// versions are rejected, previews are rejected and the duration must be close.
func scoreCandidate(want model.Song, candidate model.Song, strict bool) (int, bool) {
	wantTitle := normalizeTitle(want.Name)
	title := normalizeTitle(candidate.Name)
	if wantTitle == "" || title == "" {
		return 0, false
	}

	score := 0
	switch {
	case title == wantTitle:
		score += 120
	case strings.Contains(title, wantTitle) || strings.Contains(wantTitle, title):
		score += 60
	default:
		return 0, false
	}

	wantArtist := normalizeTitle(want.Artist)
	gotArtist := normalizeTitle(candidate.Artist)
	artistScore := artistMatch(wantArtist, gotArtist)
	if strict && wantArtist != "" && artistScore <= 0 {
		return 0, false
	}
	if artistScore > 0 {
		score += artistScore
	}

	// Version type: studio beats unknown beats live/remix/ringtone.
	marker := inferiorVersion(wantTitle, title)
	switch {
	case marker != "":
		score -= 70
		if strict {
			return 0, false
		}
	case containsMarker(wantTitle, "live") || containsMarker(wantTitle, "现场"):
		score += 20
	default:
		score += 20
	}

	// Prefer candidates whose duration is close to the request.
	if want.Duration > 0 && candidate.Duration > 0 {
		diff := absInt(candidate.Duration - want.Duration)
		switch {
		case diff <= 3:
			score += 20
		case diff <= 10:
			score += 5
		case diff <= 20:
			score -= 15
		default:
			score -= 50
			if strict {
				return 0, false
			}
		}
	}

	// Audio quality and playability signals.
	if candidate.Bitrate > 0 {
		score += minInt(candidate.Bitrate/32, 12)
	}
	if songIsPreview(candidate) {
		score -= 40
		if strict {
			return 0, false
		}
	}
	if candidate.IsVIP {
		score -= 10
	}
	if candidate.IsInvalid {
		score -= 40
		if strict {
			return 0, false
		}
	}
	return score, true
}

// rankSongs returns a ranked display copy of songs with a deterministic
// tiebreak, so repeated searches return a stable order even if a platform
// shuffles its own response. quality == "studio" drops inferior versions from
// the derived list. Input rows are never reordered or mutated, and any preview
// flag is added only to a private copy when the provider did not supply one.
func rankSongs(query string, songs []model.Song, quality string) []model.Song {
	if len(songs) == 0 {
		return songs
	}
	want := normalizeTitle(query)
	studioOnly := strings.EqualFold(strings.TrimSpace(quality), "studio")

	type scored struct {
		song  model.Song
		score int
	}
	// If any candidate artist appears in the query, the caller probably typed
	// "artist title". Candidates by other artists are then likely covers or
	// uploader-prefixed tracks and should rank below the requested artist.
	artistSignal := false
	for _, song := range songs {
		artist := normalizeTitle(song.Artist)
		if artist != "" && strings.Contains(want, artist) {
			artistSignal = true
			break
		}
	}
	out := make([]scored, 0, len(songs))
	for _, song := range songs {
		title := normalizeTitle(song.Name)
		artist := normalizeTitle(song.Artist)
		album := normalizeTitle(song.Album)
		score := 0
		switch {
		case want == "":
			score = 1
		case title == want:
			score += 120
		case strings.Contains(title, want) || strings.Contains(want, title):
			score += 70
		case artist == want:
			score += 50
		case strings.Contains(artist, want) || strings.Contains(want, artist):
			score += 30
		case strings.Contains(album, want) || strings.Contains(want, album):
			score += 15
		default:
			score = 1
		}
		// When the query contains the candidate's artist (e.g. "周杰伦 七里香"),
		// a matching artist is a much stronger signal than a same-titled cover.
		if artist != "" && strings.Contains(want, artist) {
			score += 80
		}
		if artist != "" && title != "" && strings.Contains(want, artist) && strings.Contains(want, title) {
			score += 40
		}
		if artistSignal && (artist == "" || !strings.Contains(want, artist)) {
			score -= 90
		}
		marker := inferiorVersion(want, title)
		if marker != "" {
			if studioOnly {
				continue
			}
			score -= 70
		} else {
			score += 20
		}
		if song.Duration > 0 {
			// A plausible track length is a weak quality signal.
			score += 2
		}
		if song.Bitrate > 0 {
			score += minInt(song.Bitrate/32, 12)
		}
		if songIsPreview(song) {
			score -= 40
		}
		if song.IsVIP {
			score -= 10
		}
		out = append(out, scored{song: withDerivedPreview(song), score: score})
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].score != out[j].score {
			return out[i].score > out[j].score
		}
		if out[i].song.Source != out[j].song.Source {
			return out[i].song.Source < out[j].song.Source
		}
		if out[i].song.Artist != out[j].song.Artist {
			return out[i].song.Artist < out[j].song.Artist
		}
		if out[i].song.Name != out[j].song.Name {
			return out[i].song.Name < out[j].song.Name
		}
		return out[i].song.ID < out[j].song.ID
	})
	ranked := make([]model.Song, 0, len(out))
	for _, item := range out {
		ranked = append(ranked, item.song)
	}
	return ranked
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}
