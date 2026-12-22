package api

import (
	"errors"

	"github.com/guohuiyuan/music-lib/apple"
	"github.com/guohuiyuan/music-lib/bilibili"
	"github.com/guohuiyuan/music-lib/fivesing"
	"github.com/guohuiyuan/music-lib/jamendo"
	"github.com/guohuiyuan/music-lib/joox"
	"github.com/guohuiyuan/music-lib/kugou"
	"github.com/guohuiyuan/music-lib/kuwo"
	"github.com/guohuiyuan/music-lib/migu"
	"github.com/guohuiyuan/music-lib/model"
	"github.com/guohuiyuan/music-lib/netease"
	mlprovider "github.com/guohuiyuan/music-lib/provider"
	"github.com/guohuiyuan/music-lib/qianqian"
	"github.com/guohuiyuan/music-lib/qq"
	"github.com/guohuiyuan/music-lib/soda"
	"github.com/guohuiyuan/music-lib/spotify"
)

// SourceInfo describes one upstream music provider and the detailed
// capabilities the UI and agents can rely on. The support booleans are derived
// from the pinned music-lib provider implementation (newProvider) instead of a
// hand-maintained table, so unsupported features are never advertised.
type SourceInfo struct {
	ID             string   `json:"id"`
	Name           string   `json:"name"`
	Search         bool     `json:"search"`
	Playlist       bool     `json:"playlist"`
	Album          bool     `json:"album"`
	TopList        bool     `json:"topList"`
	Category       bool     `json:"category"`
	Recommend      bool     `json:"recommend"`
	UserPlaylist   bool     `json:"userPlaylist"`
	QRLogin        bool     `json:"qrLogin"`
	Note           string   `json:"note,omitempty"`
	SearchSong     bool     `json:"searchSong"`
	SearchPlaylist bool     `json:"searchPlaylist"`
	SearchAlbum    bool     `json:"searchAlbum"`
	TopLists       bool     `json:"topLists"`
	TopListSongs   bool     `json:"topListSongs"`
	HotSongs       bool     `json:"hotSongs"`
	Categories     bool     `json:"categories"`
	CategoryLists  bool     `json:"categoryPlaylists"`
	ParseLink      bool     `json:"parseLink"`
	Lyrics         bool     `json:"lyrics"`
	QualityTiers   bool     `json:"qualityTiers"`
	QualitySummary string   `json:"qualitySummary"`
	PreviewOnly    bool     `json:"previewOnly"`
	NeedsConfig    bool     `json:"needsConfig"`
	CookieLogin    bool     `json:"cookieLogin"`
	QRLoginTypes   []string `json:"qrLoginTypes,omitempty"`
	CredentialHint string   `json:"credentialHint,omitempty"`
	Caveats        []string `json:"caveats,omitempty"`
}

// sourceCatalog carries the human-facing metadata and runtime caveats that are
// not discoverable from the provider function table.
type sourceCatalogEntry struct {
	ID             string
	Name           string
	Note           string
	PreviewOnly    bool
	NeedsConfig    bool
	CookieLogin    bool
	QRLoginTypes   []string
	CredentialHint string
	Caveats        []string
}

var sourceCatalog = []sourceCatalogEntry{
	{ID: "netease", Name: "网易云音乐", CookieLogin: true, QRLoginTypes: []string{"qr"}, CredentialHint: "VIP/高音质与部分版权歌曲需要登录或 Cookie", Caveats: []string{"部分高音质/无损档位需要 VIP 登录；未登录仍可搜索与试听可用曲目"}},
	{ID: "qq", Name: "QQ 音乐", CookieLogin: true, QRLoginTypes: []string{"qq", "wx"}, CredentialHint: "支持 QQ / 微信扫码；VIP/高音质需要对应账号权益", Caveats: []string{"支持 QQ / 微信扫码登录；高码率/无损需要 VIP 权益"}},
	{ID: "kugou", Name: "酷狗音乐", CookieLogin: true, QRLoginTypes: []string{"qr"}, CredentialHint: "高音质/VIP 曲目需要登录或 Cookie", Caveats: []string{"部分高码率/无损档位需要登录或 VIP"}},
	{ID: "kuwo", Name: "酷我音乐", CookieLogin: true, CredentialHint: "Cookie 可改善登录/VIP 曲目可用性", Caveats: []string{"部分高音质/VIP 曲目需要 Cookie 或会员权益"}},
	{ID: "migu", Name: "咪咕音乐", CookieLogin: true, CredentialHint: "Cookie 可改善登录/VIP 曲目可用性", Caveats: []string{"部分高音质/VIP 曲目需要登录或 Cookie"}},
	{ID: "qianqian", Name: "千千音乐", Note: "歌单搜索可能为空", CredentialHint: "公开接口；不提供榜单与热门，部分歌单/分类接口可能为空", Caveats: []string{"不提供榜单与热门；歌单搜索或分类列表可能为空"}},
	{ID: "soda", Name: "汽水音乐", CookieLogin: true, CredentialHint: "会员整曲需 Cookie 与本机签名器", Caveats: []string{"会员整曲需 Cookie 与本机签名器；部分能力受区域/登录状态影响"}},
	{ID: "bilibili", Name: "哔哩哔哩", CookieLogin: true, QRLoginTypes: []string{"qr"}, CredentialHint: "扫码/Cookie 可获取登录后内容", Caveats: []string{"下载前必须确认真实歌名/歌手并设置 extra.meta_confirmed=true；不提供专辑/榜单/分类"}},
	{ID: "joox", Name: "JOOX", CredentialHint: "公开接口；部分内容可能受地区/登录限制", Caveats: []string{"不提供榜单/推荐/个人歌单；部分内容受地区或登录限制"}},
	{ID: "jamendo", Name: "Jamendo", Note: "CC 授权音乐", Caveats: []string{"仅 CC 授权音乐；不提供榜单/热门/分类/推荐"}},
	{ID: "fivesing", Name: "5sing", Caveats: []string{"仅支持歌曲与歌单；不提供专辑/榜单/热门/分类"}},
	{ID: "apple", Name: "Apple Music", Note: "仅提供试听片段", PreviewOnly: true, NeedsConfig: true, CookieLogin: true, CredentialHint: "需要 Apple Music 凭据/订阅；未配置时仅返回试听片段", Caveats: []string{"仅提供试听片段，不能作为完整下载来源；完整播放需凭据/订阅"}},
	{ID: "spotify", Name: "Spotify", Note: "未配置凭据时使用匿名接口，仅试听", PreviewOnly: true, NeedsConfig: true, CookieLogin: true, CredentialHint: "需要 Spotify 凭据；未配置时仅返回试听片段", Caveats: []string{"仅提供试听片段；部分能力需凭据，不能承诺完整音质"}},
}

func buildSourceInfos() []SourceInfo {
	out := make([]SourceInfo, 0, len(sourceCatalog))
	for _, entry := range sourceCatalog {
		p, err := newProvider(entry.ID, "")
		if err != nil {
			continue
		}
		info := SourceInfo{
			ID: entry.ID, Name: entry.Name, Note: entry.Note,
			PreviewOnly: entry.PreviewOnly, NeedsConfig: entry.NeedsConfig,
			CookieLogin: entry.CookieLogin, CredentialHint: entry.CredentialHint,
			QRLoginTypes: append([]string(nil), entry.QRLoginTypes...),
			Caveats:      append([]string(nil), entry.Caveats...),
		}
		info.SearchSong = p.search != nil
		info.SearchPlaylist = p.searchList != nil
		info.SearchAlbum = p.searchAlbum != nil
		info.Search = info.SearchSong
		info.Playlist = p.listSongs != nil
		info.Album = p.albumSongs != nil
		info.TopLists = p.topLists != nil
		info.TopListSongs = p.topListSongs != nil
		info.TopList = info.TopLists && info.TopListSongs
		info.HotSongs = p.hotSongs != nil
		info.Categories = p.categories != nil
		info.CategoryLists = p.catPlaylists != nil
		info.Category = info.Categories && info.CategoryLists
		info.Recommend = p.recommend != nil
		info.UserPlaylist = p.userPlaylists != nil
		info.QRLogin = len(entry.QRLoginTypes) > 0
		info.Lyrics = p.lyric != nil
		info.QualityTiers = p.availableQualities != nil
		if entry.PreviewOnly {
			info.QualitySummary = "preview_only"
		} else if info.QualityTiers {
			info.QualitySummary = "selectable_tiers"
		} else {
			info.QualitySummary = "source_default"
		}
		info.ParseLink = sourceSupportsLinkParse(p.instance)
		out = append(out, info)
	}
	return out
}

func sourceSupportsLinkParse(instance any) bool {
	if instance == nil {
		return false
	}
	if _, ok := instance.(interface {
		ParsePlaylist(string) (*model.Playlist, []model.Song, error)
	}); ok {
		return true
	}
	if _, ok := instance.(interface {
		ParseAlbum(string) (*model.Playlist, []model.Song, error)
	}); ok {
		return true
	}
	if _, ok := instance.(interface {
		Parse(string) (*model.Song, error)
	}); ok {
		return true
	}
	return false
}

var sourceInfos = buildSourceInfos()

func SourceInfos() []SourceInfo {
	out := make([]SourceInfo, len(sourceInfos))
	for i, info := range sourceInfos {
		info.QRLoginTypes = append([]string(nil), info.QRLoginTypes...)
		info.Caveats = append([]string(nil), info.Caveats...)
		out[i] = info
	}
	return out
}

func sourceInfo(id string) (SourceInfo, bool) {
	for _, s := range sourceInfos {
		if s.ID == id {
			s.QRLoginTypes = append([]string(nil), s.QRLoginTypes...)
			s.Caveats = append([]string(nil), s.Caveats...)
			return s, true
		}
	}
	return SourceInfo{}, false
}

var defaultSearchSources = []string{"netease", "qq", "kugou", "kuwo", "migu"}

// defaultEnabledSources are the platforms a fresh install starts with: the
// mainland services that actually work without a proxy and have full catalogues.
// Everything else (Spotify, JOOX, TIDAL, …) is one switch away in 设置 › 音源.
var defaultEnabledSources = []string{"netease", "qq", "kugou", "kuwo"}

// provider is a uniform façade over music-lib's per-platform packages.
type provider struct {
	id       string
	name     string
	cookie   string
	instance any

	search                 func(string) ([]model.Song, error)
	searchAlbum            func(string) ([]model.Playlist, error)
	searchList             func(string) ([]model.Playlist, error)
	albumSongs             func(string) ([]model.Song, error)
	listSongs              func(string) ([]model.Song, error)
	availableQualities     func() ([]model.AudioQualityOption, error)
	downloadURLWithQuality func(*model.Song, string) (string, error)

	downloadURL   func(*model.Song) (string, error)
	lyric         func(*model.Song) (string, error)
	topLists      func() ([]model.TopList, error)
	topListSongs  func(string) ([]model.Song, error)
	hotSongs      func(int) ([]model.Song, error)
	categories    func() ([]model.PlaylistCategory, error)
	catPlaylists  func(string, int, int) ([]model.Playlist, error)
	recommend     func() ([]model.Playlist, error)
	userPlaylists func(int, int) ([]model.Playlist, error)
}

func newProvider(id, cookie string) (*provider, error) {
	p := &provider{id: id, cookie: cookie}
	switch id {
	case "netease":
		v := netease.New(cookie)
		p.name, p.instance = "网易云音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
		p.recommend, p.userPlaylists = v.GetRecommendedPlaylists, v.GetUserPlaylists
	case "qq":
		v := qq.New(cookie)
		p.name, p.instance = "QQ 音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
		p.recommend, p.userPlaylists = v.GetRecommendedPlaylists, v.GetUserPlaylists
	case "kugou":
		v := kugou.New(cookie)
		p.name, p.instance = "酷狗音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
		p.recommend, p.userPlaylists = v.GetRecommendedPlaylists, v.GetUserPlaylists
	case "kuwo":
		v := kuwo.New(cookie)
		p.name, p.instance = "酷我音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
		p.recommend, p.userPlaylists = v.GetRecommendedPlaylists, v.GetUserPlaylists
	case "migu":
		v := migu.New(cookie)
		p.name, p.instance = "咪咕音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
	case "qianqian":
		v := qianqian.New(cookie)
		p.name, p.instance = "千千音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
	case "soda":
		v := soda.New(cookie)
		p.name, p.instance = "汽水音乐", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
		p.recommend, p.userPlaylists = v.GetRecommendedPlaylists, v.GetUserPlaylists
	case "bilibili":
		v := bilibili.New(cookie)
		p.name, p.instance = "哔哩哔哩", v
		// Upstream returns the video title and uploader. Rewrite them into
		// song/artist metadata before they reach the UI or ranking.
		p.search = func(keyword string) ([]model.Song, error) {
			songs, err := v.Search(keyword)
			if err != nil {
				return songs, err
			}
			return cleanBilibiliSongs(songs, keyword), nil
		}
		p.searchList = v.SearchPlaylist
		p.listSongs = func(id string) ([]model.Song, error) {
			songs, err := v.GetPlaylistSongs(id)
			if err != nil {
				return songs, err
			}
			return cleanBilibiliSongs(songs, ""), nil
		}
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
	case "joox":
		v := joox.New(cookie)
		p.name, p.instance = "JOOX", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
	case "jamendo":
		v := jamendo.New(cookie)
		p.name, p.instance = "Jamendo", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
	case "fivesing":
		v := fivesing.New(cookie)
		p.name, p.instance = "5sing", v
		p.search, p.searchList = v.Search, v.SearchPlaylist
		p.listSongs = v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
	case "apple":
		v := apple.New(cookie)
		p.name, p.instance = "Apple Music", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
	case "spotify":
		v := spotify.New(cookie)
		p.name, p.instance = "Spotify", v
		p.search, p.searchAlbum, p.searchList = v.Search, v.SearchAlbum, v.SearchPlaylist
		p.albumSongs, p.listSongs = v.GetAlbumSongs, v.GetPlaylistSongs
		p.downloadURL, p.lyric = v.GetDownloadURL, v.GetLyrics
		p.topLists, p.topListSongs, p.hotSongs = v.GetTopLists, v.GetTopListSongs, v.GetHotSongs
		p.categories, p.catPlaylists = v.GetPlaylistCategories, v.GetCategoryPlaylists
		p.recommend, p.userPlaylists = v.GetRecommendedPlaylists, v.GetUserPlaylists
	default:
		return nil, errors.New("unknown source: " + id)
	}
	if qualityProvider, ok := p.instance.(mlprovider.AudioQualityProvider); ok {
		p.availableQualities = qualityProvider.AvailableQualityOptions
		p.downloadURLWithQuality = qualityProvider.GetDownloadURLWithQuality
	}
	return p, nil
}
