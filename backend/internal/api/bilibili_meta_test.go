package api

import (
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func bilibiliTestSong(title, uploader string) model.Song {
	return model.Song{
		ID:     "BV1xx411c7mD|123",
		Name:   title,
		Artist: uploader,
		Album:  "BV1xx411c7mD",
		Source: "bilibili",
		Extra: map[string]string{
			"bvid": "BV1xx411c7mD",
			"cid":  "123",
		},
	}
}

func TestCleanBilibiliSong(t *testing.T) {
	cases := []struct {
		name     string
		title    string
		uploader string
		query    string
		wantName string
		wantArt  string
		wantAlbm string
	}{
		{
			name:     "uploader prefix and marketing tail",
			title:    "【私藏馆】周杰伦《稻香》超治愈神作！希望疫情早点过去",
			uploader: "音乐私藏馆",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "周杰伦",
		},
		{
			name:     "title first with quality prefix",
			title:    "【4K Hi-Res】稻香-周杰伦",
			uploader: "如歌如梦",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "周杰伦",
		},
		{
			name:     "artist first with repair prefix",
			title:    "【4K修复】周杰伦 - 稻香",
			uploader: "G_Callen",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "周杰伦",
		},
		{
			name:     "album after separator",
			title:    "周杰伦《稻香》｜魔杰座",
			uploader: "浪乘画舸忆蟾蜍",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "周杰伦",
			wantAlbm: "魔杰座",
		},
		{
			name:     "accompaniment marker",
			title:    "【周杰伦】稻香_纯伴奏",
			uploader: "Lagom-D",
			query:    "周杰伦 稻香",
			wantName: "稻香 (伴奏)",
			wantArt:  "周杰伦",
		},
		{
			name:     "cover marker",
			title:    "【翻唱】《倔强》- 五月天",
			uploader: "某翻唱歌手",
			query:    "五月天 倔强",
			wantName: "倔强 (翻唱)",
			wantArt:  "五月天",
		},
		{
			name:     "foreign title artist",
			title:    "Lemon - 米津玄師",
			uploader: "某搬运",
			query:    "Lemon 米津玄師",
			wantName: "Lemon",
			wantArt:  "米津玄師",
		},
		{
			name:     "foreign slash separator",
			title:    "夜に駆ける / YOASOBI",
			uploader: "某搬运",
			query:    "夜に駆ける YOASOBI",
			wantName: "夜に駆ける",
			wantArt:  "YOASOBI",
		},
		{
			name:     "live chorus marker",
			title:    "【4K60帧】五月天《倔强》我不怕千万人阻挡，就怕自己投降（现场万人合唱）",
			uploader: "Time-音乐时光",
			query:    "五月天 倔强",
			wantName: "倔强 (Live)",
			wantArt:  "五月天",
		},
		{
			name:     "artist first with MV suffix",
			title:    "【高清修复】五月天 - 倔强MV 1080p【字幕重置】",
			uploader: "唯一8090",
			query:    "五月天 倔强",
			wantName: "倔强",
			wantArt:  "五月天",
		},
		{
			name:     "bare song falls back to uploader",
			title:    "稻香",
			uploader: "小小的隐隐",
			query:    "稻香",
			wantName: "稻香",
			wantArt:  "小小的隐隐",
		},
		{
			name:     "ktv prefix",
			title:    "【自制简体KTV / 1080P修复版】Jay 周杰伦 - 稻香",
			uploader: "小陈凡凡",
			query:    "周杰伦 稻香",
			wantName: "稻香 (KTV)",
			wantArt:  "周杰伦",
		},
		{
			name:     "album only in title",
			title:    "周杰伦《稻香》完整版无损音质",
			uploader: "牛马学习视频",
			query:    "稻香",
			wantName: "稻香",
			wantArt:  "周杰伦",
		},
		{
			name:     "accompaniment after title",
			title:    "《稻香》周杰伦伴奏完整版LED背景视频",
			uploader: "宝娟视频看主页",
			query:    "周杰伦 稻香",
			wantName: "稻香 (伴奏)",
			wantArt:  "周杰伦",
		},
		{
			name:     "collaboration before title",
			title:    "五月天х周杰伦《倔强2019》live官方版MV",
			uploader: "依然范特西AD",
			query:    "五月天 倔强",
			wantName: "倔强2019 (Live)",
			wantArt:  "五月天",
		},
		{
			name:     "piano marker",
			title:    "周杰伦- 《稻香》钢琴独奏",
			uploader: "Seashells-",
			query:    "周杰伦 稻香",
			wantName: "稻香 (钢琴版)",
			wantArt:  "周杰伦",
		},
		{
			name:     "no query artist first",
			title:    "周杰伦 - 稻香",
			uploader: "某搬运",
			query:    "",
			wantName: "稻香",
			wantArt:  "周杰伦",
		},
		{
			name:     "lyric before title falls back",
			title:    "“回到最初的美好吧~”—《稻香》",
			uploader: "云端音乐铺",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "云端音乐铺",
		},
		{
			name:     "demonstrative before title falls back",
			title:    "这才是《稻香》原版MV！",
			uploader: "妙手回春杨某人",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "妙手回春杨某人",
		},
		{
			name:     "multiple titles fall back to uploader",
			title:    "《稻香》《十年》《江南》《唯一》",
			uploader: "哈明天早起",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "哈明天早起",
		},
		{
			name:     "compilation keeps the first real song",
			title:    "【无损音乐】周杰伦歌曲音乐合集 - 周杰伦-夜曲",
			uploader: "清影音乐库",
			query:    "周杰伦 稻香",
			wantName: "夜曲",
			wantArt:  "周杰伦",
		},
		{
			name:     "generic original is not an artist",
			title:    "稻香视频背景舞台LED背景视频原创视频",
			uploader: "视频剪辑和制作",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "视频剪辑和制作",
		},
		{
			name:     "lyric after title falls back",
			title:    "【单曲循环】|《稻香》“还记得你说家是唯一的城堡 随着稻香河流继续奔跑”",
			uploader: "jade云朵",
			query:    "周杰伦 稻香",
			wantName: "稻香",
			wantArt:  "jade云朵",
		},
		{
			// Real result. "试听" is uploader marketing, not a preview and
			// not a version marker, so it must not end up in the name.
			name:     "studio audition word is noise",
			title:    "《七里香》周杰伦丨百万级录音棚试听丨【Hi-Res无损】",
			uploader: "十月Free-music",
			query:    "周杰伦 七里香",
			wantName: "七里香",
			wantArt:  "周杰伦",
		},
		{
			name:     "studio room prefix real title",
			title:    "在百万豪装录音棚大声听 五月天《倔强》【Hi-res】",
			uploader: "JLRS-LeoFM",
			query:    "五月天 倔强",
			wantName: "倔强",
			wantArt:  "五月天",
		},
		{
			// The full-width alias must stay balanced; an earlier trim cut
			// the closing ） and produced カタオモイ（单相思.
			name:     "fullwidth alias keeps closing bracket",
			title:    "在百万豪装录音棚大声听Aimer《カタオモイ（单相思）》【Hi-res】",
			uploader: "JLRS-LeoFM",
			query:    "Aimer カタオモイ",
			wantName: "カタオモイ（单相思）",
			wantArt:  "Aimer",
		},
		{
			// Latin artist + CJK song must follow query order, not the
			// script-mix heuristic that used to reverse it.
			name:     "the first take live without reversal",
			title:    "Aimer - カタオモイ (单相思) THE FIRST TAKE 中日字幕",
			uploader: "MILO45",
			query:    "Aimer カタオモイ",
			wantName: "カタオモイ(单相思) (Live)",
			wantArt:  "Aimer",
		},
		{
			name:     "sheet music marker",
			title:    "【扒谱】カタオモイ 乐队改编 | Aimer",
			uploader: "Tsuei_utopia",
			query:    "Aimer カタオモイ",
			wantName: "カタオモイ (乐谱)",
			wantArt:  "Aimer",
		},
		{
			name:     "bass tab sheet marker",
			title:    "【bass TAB谱】Aimer - カタオモイ(Kataomoi)",
			uploader: "西木野飞行场姬",
			query:    "Aimer カタオモイ",
			wantName: "カタオモイ (乐谱)",
			wantArt:  "Aimer",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			song := bilibiliTestSong(tc.title, tc.uploader)
			cleanBilibiliSong(&song, tc.query)
			if song.Name != tc.wantName {
				t.Errorf("Name = %q, want %q", song.Name, tc.wantName)
			}
			if song.Artist != tc.wantArt {
				t.Errorf("Artist = %q, want %q", song.Artist, tc.wantArt)
			}
			if song.Album != tc.wantAlbm {
				t.Errorf("Album = %q, want %q", song.Album, tc.wantAlbm)
			}
			if song.Extra["raw_title"] != tc.title {
				t.Errorf("raw_title = %q, want %q", song.Extra["raw_title"], tc.title)
			}
			if song.Extra["uploader"] != tc.uploader {
				t.Errorf("uploader = %q, want %q", song.Extra["uploader"], tc.uploader)
			}
			if song.Extra["meta_cleaned"] != "true" {
				t.Error("meta_cleaned should be true")
			}
			if song.Extra["bvid"] == "" || song.Extra["cid"] == "" {
				t.Error("bvid/cid must be preserved for streaming")
			}
		})
	}
}

func TestCleanBilibiliSongIdempotent(t *testing.T) {
	song := bilibiliTestSong("【4K修复】周杰伦 - 稻香", "G_Callen")
	cleanBilibiliSong(&song, "周杰伦 稻香")
	first := song
	cleanBilibiliSong(&song, "周杰伦 稻香")
	if song.Name != first.Name || song.Artist != first.Artist || song.Album != first.Album {
		t.Fatalf("second clean changed metadata: %#v -> %#v", first, song)
	}
}

func TestCleanBilibiliSongIgnoresOtherSources(t *testing.T) {
	song := model.Song{Source: "netease", Name: "【4K】周杰伦 - 稻香", Artist: "周杰伦"}
	cleanBilibiliSong(&song, "周杰伦 稻香")
	if song.Name != "【4K】周杰伦 - 稻香" || song.Artist != "周杰伦" {
		t.Fatalf("non-bilibili song must not be touched: %#v", song)
	}
}

func TestCleanBilibiliSongsQualityStudioDropsAccompaniment(t *testing.T) {
	songs := []model.Song{
		bilibiliTestSong("【周杰伦】稻香_纯伴奏", "Lagom-D"),
		bilibiliTestSong("周杰伦《稻香》", "牛马学习视频"),
	}
	cleanBilibiliSongs(songs, "周杰伦 稻香")

	ranked := rankSongs("周杰伦 稻香", songs, "studio")
	if len(ranked) != 1 {
		t.Fatalf("studio filter should drop the accompaniment, got %#v", ranked)
	}
	if ranked[0].Name != "稻香" {
		t.Fatalf("studio version should remain, got %q", ranked[0].Name)
	}
}

func TestCleanBilibiliSongsQualityStudioDropsSheetMusic(t *testing.T) {
	songs := []model.Song{
		bilibiliTestSong("【扒谱】カタオモイ 乐队改编 | Aimer", "Tsuei_utopia"),
		bilibiliTestSong("Aimer - カタオモイ", "某搬运"),
	}
	cleanBilibiliSongs(songs, "Aimer カタオモイ")

	ranked := rankSongs("Aimer カタオモイ", songs, "studio")
	if len(ranked) != 1 {
		t.Fatalf("studio filter should drop sheet-music videos, got %#v", ranked)
	}
	if ranked[0].Name != "カタオモイ" {
		t.Fatalf("studio version should remain, got %q", ranked[0].Name)
	}
}

func TestCleanBilibiliSongsKeepsRankingOrder(t *testing.T) {
	songs := []model.Song{
		bilibiliTestSong("【4K Hi-Res】稻香-周杰伦", "如歌如梦"),
		bilibiliTestSong("【4K修复】周杰伦 - 稻香", "G_Callen"),
	}
	cleanBilibiliSongs(songs, "周杰伦 稻香")
	ranked := rankSongs("周杰伦 稻香", songs, "")
	if len(ranked) != 2 {
		t.Fatalf("got %d songs, want 2", len(ranked))
	}
	for _, song := range ranked {
		if song.Name != "稻香" || song.Artist != "周杰伦" {
			t.Fatalf("unexpected cleaned metadata: %s - %s", song.Artist, song.Name)
		}
	}
}
