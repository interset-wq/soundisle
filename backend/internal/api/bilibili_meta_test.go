package api

import (
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func bilibiliTestSong(title, uploader string) model.Song {
	return model.Song{
		ID:     "BV1xx411c7mD",
		Name:   title,
		Artist: uploader,
		Album:  "BV1xx411c7mD",
		Source: "bilibili",
	}
}

// Bilibili titles are video titles, not song metadata. The cleaner must stop
// guessing an artist from them and instead mark the entry for manual editing.
func TestCleanBilibiliSongKeepsVideoMetadata(t *testing.T) {
	cases := []struct {
		title    string
		uploader string
	}{
		{"【4K Hi-Res】稻香-周杰伦", "如歌如梦"},
		{"周杰伦《稻香》｜魔杰座", "浪乘画舸忆蟾蜍"},
		{"【私藏馆】周杰伦《稻香》超治愈神作！希望疫情早点过去", "音乐私藏馆"},
		{"Aimer - カタオモイ", "某搬运"},
		{"<em class=\"keyword\">稻香</em> &amp; 现场版", "某个UP主"},
	}
	for _, tc := range cases {
		song := bilibiliTestSong(tc.title, tc.uploader)
		cleanBilibiliSong(&song)

		if song.Name != tc.title {
			t.Errorf("%q: raw Name = %q, must stay unchanged", tc.title, song.Name)
		}
		if song.Artist != tc.uploader {
			t.Errorf("%q: raw Artist = %q, want uploader %q", tc.title, song.Artist, tc.uploader)
		}
		if song.Album != "BV1xx411c7mD" {
			t.Errorf("%q: raw Album = %q, must stay unchanged", tc.title, song.Album)
		}
		if song.Extra["needs_metadata"] != "true" {
			t.Errorf("%q: needs_metadata = %q, want true", tc.title, song.Extra["needs_metadata"])
		}
		if song.Extra["artist_from_title"] != "" {
			t.Errorf("%q: must not report an artist parsed from the title", tc.title)
		}
		if song.Extra["uploader"] != tc.uploader {
			t.Errorf("%q: uploader = %q, want %q", tc.title, song.Extra["uploader"], tc.uploader)
		}
		if want := cleanBilibiliText(tc.title); song.Extra["display_name"] != want {
			t.Errorf("%q: display_name = %q, want %q", tc.title, song.Extra["display_name"], want)
		}
	}
}

func TestCleanBilibiliSongStripsMarkupOnly(t *testing.T) {
	song := bilibiliTestSong("<em class=\"keyword\">稻香</em> &amp; 现场版", "某个UP主")
	cleanBilibiliSong(&song)

	if got, want := song.Name, "<em class=\"keyword\">稻香</em> &amp; 现场版"; got != want {
		t.Fatalf("raw Name = %q, want %q", got, want)
	}
	if got, want := song.Extra["display_name"], "稻香 & 现场版"; got != want {
		t.Fatalf("display_name = %q, want %q", got, want)
	}
}

func TestCleanBilibiliSongPreservesProviderExtraKeys(t *testing.T) {
	song := bilibiliTestSong("稻香", "某个UP主")
	song.Extra = map[string]string{"uploader": "provider-uploader", "custom": "kept"}
	cleanBilibiliSong(&song)

	if song.Extra["uploader"] != "provider-uploader" {
		t.Fatalf("provider uploader was overwritten: %q", song.Extra["uploader"])
	}
	if song.Extra["custom"] != "kept" {
		t.Fatalf("provider extra key was dropped: %#v", song.Extra)
	}
}

func TestCleanBilibiliSongIsIdempotent(t *testing.T) {
	song := bilibiliTestSong("【4K修复】周杰伦 - 稻香", "G_Callen")
	cleanBilibiliSong(&song)
	song.Name = "用户改好的歌名"
	cleanBilibiliSong(&song)

	if song.Name != "用户改好的歌名" {
		t.Fatalf("second clean overwrote edited name: %q", song.Name)
	}

	confirmed := bilibiliTestSong("【4K修复】周杰伦 - 稻香", "G_Callen")
	confirmed.Name = "稻香"
	confirmed.Artist = "周杰伦"
	confirmed.Extra = map[string]string{"meta_confirmed": "true"}
	cleanBilibiliSong(&confirmed)
	if confirmed.Name != "稻香" || confirmed.Artist != "周杰伦" {
		t.Fatalf("clean overwrote confirmed metadata: %#v", confirmed)
	}
}

func TestCleanBilibiliSongsLeavesOtherSourcesAlone(t *testing.T) {
	song := model.Song{ID: "1", Name: "稻香", Artist: "周杰伦", Source: "kugou"}
	cleanBilibiliSongs([]model.Song{song}, "周杰伦 稻香")
	if song.Artist != "周杰伦" || song.Extra != nil {
		t.Fatalf("non-bilibili song must not be touched: %#v", song)
	}
}

func TestBilibiliDownloadRequiresConfirmedMetadata(t *testing.T) {
	video := bilibiliTestSong("【4K Hi-Res】稻香-周杰伦", "如歌如梦")
	cleanBilibiliSong(&video)
	if bilibiliDownloadReady(video) {
		t.Fatal("an unedited Bilibili video must not download")
	}

	edited := video
	edited.Name = "稻香"
	edited.Artist = "周杰伦"
	edited.Extra = map[string]string{"meta_confirmed": "true"}
	if !bilibiliDownloadReady(edited) {
		t.Fatal("confirmed metadata must download")
	}

	other := model.Song{ID: "1", Source: "kugou"}
	if !bilibiliDownloadReady(other) {
		t.Fatal("other sources must not be gated")
	}
}
