package api

import (
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func TestInferiorVersion(t *testing.T) {
	cases := []struct {
		want      string
		candidate string
		marker    string
	}{
		{"七里香", "七里香", ""},
		{"七里香", "七里香 (Live)", "live"},
		{"七里香", "七里香 DJ版", "dj"},
		{"七里香", "七里香 铃声", "铃声"},
		{"七里香 Live", "七里香 Live", ""},
	}
	for _, tc := range cases {
		if got := inferiorVersion(normalizeTitle(tc.want), normalizeTitle(tc.candidate)); got != tc.marker {
			t.Errorf("inferiorVersion(%q, %q) = %q, want %q", tc.want, tc.candidate, got, tc.marker)
		}
	}
}

func TestScoreCandidateStrict(t *testing.T) {
	want := model.Song{Name: "七里香", Artist: "周杰伦", Duration: 299}

	exact := model.Song{ID: "1", Name: "七里香", Artist: "周杰伦", Duration: 299, Source: "qq"}
	if _, ok := scoreCandidate(want, exact, true); !ok {
		t.Fatal("exact studio match should pass strict scoring")
	}

	wrongArtist := model.Song{ID: "2", Name: "七里香", Artist: "刘瑞琦", Duration: 275, Source: "qq"}
	if _, ok := scoreCandidate(want, wrongArtist, true); ok {
		t.Fatal("a cover by another artist must not pass strict scoring")
	}

	live := model.Song{ID: "3", Name: "七里香 (Live)", Artist: "周杰伦", Duration: 320, Source: "qq"}
	if _, ok := scoreCandidate(want, live, true); ok {
		t.Fatal("a live version must not pass strict scoring")
	}

	preview := model.Song{ID: "4", Name: "七里香", Artist: "周杰伦", Duration: 299, Source: "qq",
		Extra: map[string]string{"preview_only": "true"}}
	if _, ok := scoreCandidate(want, preview, true); ok {
		t.Fatal("a preview must not pass strict scoring")
	}

	wrongDuration := model.Song{ID: "5", Name: "七里香", Artist: "周杰伦", Duration: 180, Source: "qq"}
	if _, ok := scoreCandidate(want, wrongDuration, true); ok {
		t.Fatal("a very different duration must not pass strict scoring")
	}

	// Playback stays lenient: the same live version may be used so audio
	// still plays, but it ranks below the studio recording.
	if _, ok := scoreCandidate(want, live, false); !ok {
		t.Fatal("playback scoring should still accept a live version")
	}
}

func TestRankSongsPrefersArtistAndStudio(t *testing.T) {
	songs := []model.Song{
		{ID: "1", Name: "七里香", Artist: "刘瑞琦", Source: "qq"},
		{ID: "2", Name: "七里香 (Live)", Artist: "周杰伦", Source: "qq"},
		{ID: "3", Name: "七里香", Artist: "周杰伦", Source: "qq", Bitrate: 320},
		{ID: "4", Name: "七里香", Artist: "周杰伦", Source: "kugou"},
	}
	ranked := rankSongs("周杰伦 七里香", songs, "")
	if len(ranked) != 4 {
		t.Fatalf("got %d songs, want 4", len(ranked))
	}
	if ranked[0].Artist != "周杰伦" || ranked[0].Name != "七里香" {
		t.Fatalf("studio match should be first, got %s - %s", ranked[0].Artist, ranked[0].Name)
	}
	// A live version by the requested artist should still rank above a cover
	// by a different artist, but below the studio recording.
	liveIndex, coverIndex := -1, -1
	for i, song := range ranked {
		switch song.Name {
		case "七里香 (Live)":
			liveIndex = i
		}
		if song.Artist == "刘瑞琦" {
			coverIndex = i
		}
	}
	if liveIndex <= 0 || coverIndex <= liveIndex {
		t.Fatalf("unexpected order: live=%d cover=%d (%#v)", liveIndex, coverIndex, ranked)
	}
}

func TestRankSongsStudioFilter(t *testing.T) {
	songs := []model.Song{
		{ID: "1", Name: "山海 (DJ Bo版)", Artist: "草东没有派对", Source: "qq"},
		{ID: "2", Name: "山海", Artist: "草东没有派对", Source: "qq"},
	}
	ranked := rankSongs("山海", songs, "studio")
	if len(ranked) != 1 || ranked[0].Name != "山海" {
		t.Fatalf("studio filter should keep only the studio version, got %#v", ranked)
	}
}

func TestRankSongsDeterministicTieBreak(t *testing.T) {
	songs := []model.Song{
		{ID: "b", Name: "山海", Artist: "草东没有派对", Source: "qq"},
		{ID: "a", Name: "山海", Artist: "草东没有派对", Source: "qq"},
	}
	first := rankSongs("山海", songs, "")
	second := rankSongs("山海", songs, "")
	if first[0].ID != second[0].ID || first[0].ID != "a" {
		t.Fatalf("tie break should be stable and prefer the lower id, got %q then %q", first[0].ID, second[0].ID)
	}
}

func TestRankSongsMarksPreviewExplicitly(t *testing.T) {
	// Apple exposes only preview URLs; Spotify flags them itself. The derived
	// display copy surfaces preview=true for CLI/MCP callers while provider
	// extra keys stay untouched.
	songs := []model.Song{
		{ID: "1", Name: "晴天", Artist: "周杰伦", Source: "apple"},
		{ID: "2", Name: "晴天", Artist: "周杰伦", Source: "spotify",
			Extra: map[string]string{"preview_only": "true"}},
		{ID: "3", Name: "晴天", Artist: "周杰伦", Source: "qq"},
	}
	ranked := rankSongs("周杰伦 晴天", songs, "")
	if len(ranked) != 3 {
		t.Fatalf("got %d songs, want 3", len(ranked))
	}
	for _, song := range ranked {
		want := "true"
		if song.Source == "qq" {
			want = "false"
		}
		if got := song.Extra["preview"]; got != want {
			t.Errorf("source %s preview = %q, want %q", song.Source, got, want)
		}
	}
	if _, ok := songs[0].Extra["preview"]; ok {
		t.Error("ranking must not inject preview into the raw apple row")
	}
	if _, ok := songs[2].Extra["preview"]; ok {
		t.Error("ranking must not inject preview into the raw qq row")
	}
}

func TestRankSongsNeverMarksBilibiliPreview(t *testing.T) {
	// Bilibili is a video platform: a video is the full upload, so no
	// Bilibili result may be treated as a trial fragment even if the title
	// says 试听 or an upstream field leaks preview_only. Raw provider keys are
	// preserved; only the derived display copy gets preview=false.
	songs := []model.Song{
		{ID: "1", Name: "七里香", Artist: "周杰伦", Source: "bilibili",
			Extra: map[string]string{"preview_only": "true"}},
	}
	ranked := rankSongs("周杰伦 七里香", songs, "")
	if len(ranked) != 1 {
		t.Fatalf("got %d songs, want 1", len(ranked))
	}
	if got := ranked[0].Extra["preview"]; got != "false" {
		t.Errorf("bilibili preview = %q, want false", got)
	}
	if got := ranked[0].Extra["preview_only"]; got != "true" {
		t.Errorf("bilibili raw preview_only = %q, want preserved true", got)
	}
	if got := songs[0].Extra["preview"]; got != "" {
		t.Errorf("raw provider row was mutated: preview = %q", got)
	}
	if _, ok := scoreCandidate(model.Song{Name: "七里香", Artist: "周杰伦"}, ranked[0], true); !ok {
		t.Error("a bilibili upload must pass strict download scoring")
	}
}

func TestQualityOptions(t *testing.T) {
	opts := QualityOptions{MinBitrate: 320, PreferLossless: true}
	if !opts.allows(model.Song{Bitrate: 320, Ext: "mp3"}) {
		t.Fatal("a candidate exactly at the floor must pass")
	}
	if opts.allows(model.Song{Bitrate: 128, Ext: "mp3"}) {
		t.Fatal("a known bitrate below the floor must be filtered")
	}
	if !opts.allows(model.Song{Ext: "flac"}) {
		t.Fatal("an unknown bitrate must pass so it can be verified after download")
	}
	if opts.scoreSong(model.Song{Bitrate: 320, Ext: "flac"}) <=
		opts.scoreSong(model.Song{Bitrate: 320, Ext: "mp3"}) {
		t.Fatal("lossless must outrank lossy at the same bitrate")
	}
	if !isLosslessExt(".FLAC") || isLosslessExt("mp3") {
		t.Fatal("lossless extension detection is wrong")
	}
}
