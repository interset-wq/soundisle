package main

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"unicode"

	"github.com/guohuiyuan/music-lib/model"
)

// queueSourcePlan says where a queue query may look for songs. The desktop app
// is a local player first, so a plain query searches the library before any
// online source. Explicit --source values override that order.
type queueSourcePlan struct {
	allowLocal bool
	localOnly  bool
	// online holds explicit source ids. Empty means the core picks its default
	// sources when an online search is allowed.
	online []string
}

// parseQueueSources understands "local", "online" and normal source ids.
//
//	(none)           local first, then the default online sources
//	local            local only
//	online           online only, default sources
//	qq,kugou         online only, those sources
//	local,qq         local first, then qq
func parseQueueSources(sources []string) queueSourcePlan {
	plan := queueSourcePlan{}
	if len(sources) == 0 {
		plan.allowLocal = true
		return plan
	}
	requestedLocal := false
	requestedOnline := false
	var online []string
	for _, raw := range sources {
		for _, source := range splitList(raw) {
			switch strings.ToLower(source) {
			case "local":
				requestedLocal = true
			case "online":
				requestedOnline = true
			default:
				online = append(online, source)
			}
		}
	}
	plan.online = online
	plan.allowLocal = requestedLocal
	// "local,qq" means local first and qq as the fallback. A bare source list
	// ("qq,kugou") keeps the old online-only behaviour.
	plan.localOnly = requestedLocal && !requestedOnline && len(online) == 0
	if len(online) > 0 || requestedOnline {
		plan.allowLocal = requestedLocal
	}
	return plan
}

// resolveQueueSong resolves one keyword query to the song a queue command
// should use. Local files win by default because pulling a lower-bitrate online
// copy of a track the user already owns is almost never what they meant.
func resolveQueueSong(ctx context.Context, api *API, query string, sources []string, quality string, limit int) (model.Song, error) {
	plan := parseQueueSources(sources)
	if plan.allowLocal {
		song, ok, err := findLocalSong(ctx, api, query)
		if err != nil {
			if plan.localOnly {
				return model.Song{}, fmt.Errorf("search local library: %w", err)
			}
			// A broken library index should not block online playback.
		} else if ok {
			return song, nil
		}
		if plan.localOnly {
			return model.Song{}, fmt.Errorf(
				"no local match for %q (use --source online to search online)",
				query,
			)
		}
	}
	resp, err := api.Search(ctx, query, plan.online, "song", limit, quality)
	if err != nil {
		return model.Song{}, fmt.Errorf("search %q: %w", query, err)
	}
	if len(resp.Results) == 0 {
		return model.Song{}, fmt.Errorf("no match for %q", query)
	}
	return resp.Results[0], nil
}

// findLocalSong pages through the library and ranks matches locally. The core's
// ?q= filter is a single substring test, so "artist song" would miss entries
// whose fields are stored separately.
func findLocalSong(ctx context.Context, api *API, query string) (model.Song, bool, error) {
	var all []model.Song
	offset := 0
	for {
		out, err := api.Library(ctx, "", offset, 500)
		if err != nil {
			return model.Song{}, false, err
		}
		all = append(all, out.Songs...)
		if len(out.Songs) == 0 || len(all) >= out.Total || offset >= 20000 {
			break
		}
		offset += len(out.Songs)
	}
	ranked := rankLocalSongs(all, query)
	if len(ranked) == 0 {
		return model.Song{}, false, nil
	}
	return ranked[0], true, nil
}

// rankLocalSongs keeps songs whose name, artist and album cover every query
// token, best match first.
func rankLocalSongs(songs []model.Song, query string) []model.Song {
	tokens := searchTokens(query)
	if len(tokens) == 0 {
		return nil
	}
	normalized := normalizeSearchText(query)
	type scored struct {
		song  model.Song
		score int
	}
	matches := make([]scored, 0, 8)
	for _, song := range songs {
		name := normalizeSearchText(song.Name)
		artist := normalizeSearchText(song.Artist)
		album := normalizeSearchText(song.Album)
		haystack := name + " " + artist + " " + album
		score := 0
		matched := true
		for _, token := range tokens {
			if !strings.Contains(haystack, token) {
				matched = false
				break
			}
			switch {
			case token == name:
				score += 12
			case strings.Contains(name, token):
				score += 4
			case token == artist:
				score += 6
			case strings.Contains(artist, token):
				score += 2
			case strings.Contains(album, token):
				score++
			}
		}
		if !matched {
			continue
		}
		// Prefer the exact song over a karaoke/cover file that also carries
		// the query words.
		if name == normalized {
			score += 20
		}
		if normalizeSearchText(song.Name+" "+song.Artist) == normalized {
			score += 20
		}
		matches = append(matches, scored{song: song, score: score})
	}
	sort.SliceStable(matches, func(i, j int) bool {
		if matches[i].score != matches[j].score {
			return matches[i].score > matches[j].score
		}
		return matches[i].song.Name < matches[j].song.Name
	})
	out := make([]model.Song, len(matches))
	for i, match := range matches {
		out[i] = match.song
	}
	return out
}

// trustworthySong keeps the first result whose name, artist or album covers
// every query token. Playlist inserts used to take results[0] blindly, so a
// misspelled query could add an unrelated track; downloads are verified again
// by the core, but a playlist entry never gets that check.
func trustworthySong(songs []model.Song, query string) (model.Song, bool) {
	tokens := searchTokens(query)
	if len(tokens) == 0 {
		return model.Song{}, false
	}
	for _, song := range songs {
		haystack := normalizeSearchText(
			song.Name + " " + song.Artist + " " + song.Album,
		)
		matched := true
		for _, token := range tokens {
			if !strings.Contains(haystack, token) {
				matched = false
				break
			}
		}
		if matched {
			return song, true
		}
	}
	return model.Song{}, false
}

// searchTokens lowercases the query and splits it on punctuation and spaces so
// "周杰伦 - 稻香" and "周杰伦 稻香" behave the same.
func searchTokens(query string) []string {
	fields := strings.FieldsFunc(normalizeSearchText(query), func(r rune) bool {
		return unicode.IsSpace(r)
	})
	out := make([]string, 0, len(fields))
	for _, field := range fields {
		if field != "" {
			out = append(out, field)
		}
	}
	return out
}

// normalizeSearchText lowercases and turns the separators commonly found in
// file names into spaces.
func normalizeSearchText(value string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(value) {
		if isSearchSeparator(r) {
			b.WriteRune(' ')
			continue
		}
		b.WriteRune(r)
	}
	return strings.Join(strings.Fields(b.String()), " ")
}

func isSearchSeparator(r rune) bool {
	switch r {
	case '-', '–', '—', '_', '/', '\\', '|', '·', '•',
		',', '，', '、', '&', '+', ':', '：', ';', '；',
		'(', ')', '[', ']', '{', '}', '《', '》', '【', '】',
		'「', '」', '『', '』', '"', '\'', '“', '”', '‘', '’':
		return true
	}
	return unicode.IsSpace(r)
}
