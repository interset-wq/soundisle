package api

import (
	"html"
	"regexp"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// Bilibili is a video platform: Name is the video title and Artist is the
// uploader (UP主), not song metadata. Uploaders format titles inconsistently,
// so guessing which half is the song and which is the artist produces
// plausible-looking but often wrong metadata. Keep the original fields and let
// the user fill in the real song name/artist before downloading.
//
// The download endpoint rejects bilibili songs until the user confirms edited
// metadata (Extra["meta_confirmed"] == "true"), because the raw video title
// also makes an unusably long file name.
var bilibiliTagRE = regexp.MustCompile(`<[^>]*>`)

// cleanBilibiliSongs normalises every Bilibili entry in place.
func cleanBilibiliSongs(songs []model.Song, _ string) []model.Song {
	for i := range songs {
		cleanBilibiliSong(&songs[i])
	}
	return songs
}

// cleanBilibiliSong adds additive display metadata for Bilibili entries while
// keeping every raw provider field (Name, Artist, Album and Extra keys)
// unchanged. Display fields live in Extra and never overwrite provider keys.
func cleanBilibiliSong(song *model.Song) {
	if song == nil {
		return
	}
	cleanBilibiliSongFor(song, song.Source)
}

// cleanBilibiliSongFor is cleanBilibiliSong with an explicit provider source so
// relay endpoints can decorate rows whose raw Source field is empty without
// rewriting that field.
func cleanBilibiliSongFor(song *model.Song, source string) {
	if song == nil || source != "bilibili" {
		return
	}
	if song.Extra != nil && song.Extra["meta_cleaned"] == "true" {
		return
	}
	// A user-confirmed name/artist must survive any later normalisation pass.
	if song.Extra != nil && song.Extra[bilibiliMetaConfirmedKey] == "true" {
		return
	}

	rawTitle := cleanBilibiliText(song.Name)
	uploader := cleanBilibiliText(song.Artist)

	extra := make(map[string]string, len(song.Extra)+8)
	for key, value := range song.Extra {
		extra[key] = value
	}
	setIfMissing := func(key, value string) {
		if value == "" {
			return
		}
		if _, exists := extra[key]; exists {
			return
		}
		extra[key] = value
	}
	setIfMissing("raw_title", rawTitle)
	setIfMissing("display_name", rawTitle)
	setIfMissing("uploader", uploader)
	setIfMissing("display_artist", uploader)
	if uploader != "" {
		setIfMissing("artist_is_uploader", "true")
	}
	setIfMissing("meta_cleaned", "true")
	setIfMissing("needs_metadata", "true")
	song.Extra = extra
}

// cleanBilibiliText strips search-result markup and collapses newlines/extra
// spaces without trying to interpret the title.
func cleanBilibiliText(value string) string {
	value = bilibiliTagRE.ReplaceAllString(value, " ")
	value = html.UnescapeString(value)
	return strings.Join(strings.Fields(value), " ")
}

// bilibiliMetaConfirmedKey marks a Bilibili song whose song name and artist
// were filled in by the user instead of guessed from the video title.
const bilibiliMetaConfirmedKey = "meta_confirmed"

// bilibiliDownloadReady reports whether a song may be written to disk. Bilibili
// video titles are long and are not real song metadata, so they are blocked
// until the user confirms an edited name and artist.
func bilibiliDownloadReady(song model.Song) bool {
	if song.Source != "bilibili" {
		return true
	}
	return song.Extra != nil && song.Extra[bilibiliMetaConfirmedKey] == "true"
}
