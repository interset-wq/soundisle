package api

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// The NetEase endpoints below are the public web APIs the desktop client uses
// for its artist page. music-lib does not expose artist endpoints, so the core
// speaks to them directly: no encryption is required for these three routes as
// long as the browser headers are present.
const (
	defaultNeteaseArtistBase = "https://music.163.com"
	neteaseArtistUserAgent   = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
)

type neteaseArtistAPI struct {
	base   string
	client *http.Client
	cookie string
}

func newNeteaseArtistAPI(base string, client *http.Client, cookie string) *neteaseArtistAPI {
	if strings.TrimSpace(base) == "" {
		base = defaultNeteaseArtistBase
	}
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second}
	}
	return &neteaseArtistAPI{
		base:   strings.TrimRight(base, "/"),
		client: client,
		cookie: strings.TrimSpace(cookie),
	}
}

func (n *neteaseArtistAPI) get(ctx context.Context, path string, query url.Values, out any) error {
	endpoint := n.base + path
	if len(query) > 0 {
		endpoint += "?" + query.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", neteaseArtistUserAgent)
	req.Header.Set("Referer", "https://music.163.com/")
	req.Header.Set("Accept", "application/json")
	if n.cookie != "" {
		req.Header.Set("Cookie", n.cookie)
	}
	resp, err := n.client.Do(req)
	if err != nil {
		return fmt.Errorf("网易云歌手接口请求失败: %w", err)
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return fmt.Errorf("网易云歌手接口读取失败: %w", err)
	}
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("网易云歌手接口返回 %s", resp.Status)
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return fmt.Errorf("网易云歌手接口解析失败: %w", err)
	}
	return nil
}

type neteaseArtistHit struct {
	ID         string
	Name       string
	Avatar     string
	Alias      []string
	SongCount  int
	AlbumCount int
	MVCount    int
	Fans       int64
}

// searchArtist resolves a display name to a NetEase artist entry. The caller
// must pick a match; an unrelated first hit is worse than falling back to
// name-based aggregation.
func (n *neteaseArtistAPI) searchArtist(ctx context.Context, name string) (neteaseArtistHit, bool, error) {
	var resp struct {
		Code   int `json:"code"`
		Result struct {
			Artists []struct {
				ID        int64    `json:"id"`
				Name      string   `json:"name"`
				PicURL    string   `json:"picUrl"`
				Img1v1URL string   `json:"img1v1Url"`
				Alias     []string `json:"alias"`
				AlbumSize int      `json:"albumSize"`
				MusicSize int      `json:"musicSize"`
				MVSize    int      `json:"mvSize"`
				FansSize  int64    `json:"fansSize"`
			} `json:"artists"`
		} `json:"result"`
	}
	query := url.Values{}
	query.Set("s", name)
	query.Set("type", "100")
	query.Set("limit", "10")
	query.Set("offset", "0")
	if err := n.get(ctx, "/api/search/get", query, &resp); err != nil {
		return neteaseArtistHit{}, false, err
	}
	if resp.Code != http.StatusOK {
		return neteaseArtistHit{}, false, fmt.Errorf("网易云歌手搜索返回 code %d", resp.Code)
	}
	hits := make([]neteaseArtistHit, 0, len(resp.Result.Artists))
	for _, item := range resp.Result.Artists {
		avatar := strings.TrimSpace(item.PicURL)
		if avatar == "" {
			avatar = strings.TrimSpace(item.Img1v1URL)
		}
		hits = append(hits, neteaseArtistHit{
			ID:         strconv.FormatInt(item.ID, 10),
			Name:       item.Name,
			Avatar:     avatar,
			Alias:      item.Alias,
			SongCount:  item.MusicSize,
			AlbumCount: item.AlbumSize,
			MVCount:    item.MVSize,
			Fans:       item.FansSize,
		})
	}
	hit, ok := pickNeteaseArtist(hits, name)
	return hit, ok, nil
}

type neteaseHotSong struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Fee       int    `json:"fee"`
	Dt        int64  `json:"dt"`
	Ar        []struct {
		Name string `json:"name"`
	} `json:"ar"`
	Al struct {
		ID     int64  `json:"id"`
		Name   string `json:"name"`
		PicURL string `json:"picUrl"`
	} `json:"al"`
	H struct {
		Size int64 `json:"size"`
	} `json:"h"`
	M struct {
		Size int64 `json:"size"`
	} `json:"m"`
	L struct {
		Size int64 `json:"size"`
	} `json:"l"`
	Privilege struct {
		Fl int `json:"fl"`
	} `json:"privilege"`
}

func (s neteaseHotSong) toModel() model.Song {
	names := make([]string, 0, len(s.Ar))
	for _, artist := range s.Ar {
		if name := strings.TrimSpace(artist.Name); name != "" {
			names = append(names, name)
		}
	}
	duration := int(s.Dt / 1000)
	var size int64
	switch {
	case s.Privilege.Fl >= 320000 && s.H.Size > 0:
		size = s.H.Size
	case s.Privilege.Fl >= 192000 && s.M.Size > 0:
		size = s.M.Size
	default:
		size = s.L.Size
	}
	bitrate := 128
	if duration > 0 && size > 0 {
		bitrate = int(size * 8 / 1000 / int64(duration))
	}
	return model.Song{
		ID:       strconv.FormatInt(s.ID, 10),
		Name:     s.Name,
		Artist:   strings.Join(names, " / "),
		Album:    s.Al.Name,
		AlbumID:  strconv.FormatInt(s.Al.ID, 10),
		Duration: duration,
		Size:     size,
		Bitrate:  bitrate,
		Source:   "netease",
		Cover:    s.Al.PicURL,
		Link:     fmt.Sprintf("https://music.163.com/#/song?id=%d", s.ID),
		IsVIP:    s.Fee == 1,
	}
}

// artistDetail returns the profile and the platform's "hot songs" list, which
// the detail endpoint ships in the same response (usually 50 tracks).
func (n *neteaseArtistAPI) artistDetail(ctx context.Context, id string) (ArtistProfile, []model.Song, error) {
	var resp struct {
		Code   int `json:"code"`
		Artist struct {
			ID        int64    `json:"id"`
			Name      string   `json:"name"`
			PicURL    string   `json:"picUrl"`
			Img1v1URL string   `json:"img1v1Url"`
			BriefDesc string   `json:"briefDesc"`
			Alias     []string `json:"alias"`
			MusicSize int      `json:"musicSize"`
			AlbumSize int      `json:"albumSize"`
			MVSize    int      `json:"mvSize"`
		} `json:"artist"`
		HotSongs []neteaseHotSong `json:"hotSongs"`
	}
	if err := n.get(ctx, "/api/v1/artist/"+url.PathEscape(id), nil, &resp); err != nil {
		return ArtistProfile{}, nil, err
	}
	if resp.Code != http.StatusOK {
		return ArtistProfile{}, nil, fmt.Errorf("网易云歌手详情返回 code %d", resp.Code)
	}
	artistID := strconv.FormatInt(resp.Artist.ID, 10)
	if artistID == "0" {
		artistID = id
	}
	avatar := strings.TrimSpace(resp.Artist.PicURL)
	if avatar == "" {
		avatar = strings.TrimSpace(resp.Artist.Img1v1URL)
	}
	songs := make([]model.Song, 0, len(resp.HotSongs))
	for _, item := range resp.HotSongs {
		songs = append(songs, item.toModel())
	}
	profile := ArtistProfile{
		ID:          artistID,
		Name:        resp.Artist.Name,
		Source:      "netease",
		Avatar:      avatar,
		Alias:       strings.Join(resp.Artist.Alias, " / "),
		Description: strings.TrimSpace(resp.Artist.BriefDesc),
		SongCount:   resp.Artist.MusicSize,
		AlbumCount:  resp.Artist.AlbumSize,
		MVCount:     resp.Artist.MVSize,
		Link:        "https://music.163.com/#/artist?id=" + artistID,
	}
	return profile, songs, nil
}

type neteaseAlbum struct {
	ID          int64  `json:"id"`
	Name        string `json:"name"`
	PicURL      string `json:"picUrl"`
	PublishTime int64  `json:"publishTime"`
	Size        int    `json:"size"`
	Company     string `json:"company"`
	Type        string `json:"type"`
	Description string `json:"description"`
	BriefDesc   string `json:"briefDesc"`
	Artists     []struct {
		Name string `json:"name"`
	} `json:"artists"`
}

func (n *neteaseArtistAPI) artistAlbums(ctx context.Context, id string, offset, limit int) ([]ArtistAlbum, bool, error) {
	if limit <= 0 || limit > 100 {
		limit = defaultArtistAlbumLimit
	}
	if offset < 0 {
		offset = 0
	}
	var resp struct {
		Code      int             `json:"code"`
		More      bool            `json:"more"`
		HotAlbums []neteaseAlbum `json:"hotAlbums"`
	}
	query := url.Values{}
	query.Set("limit", strconv.Itoa(limit))
	query.Set("offset", strconv.Itoa(offset))
	if err := n.get(ctx, "/api/artist/albums/"+url.PathEscape(id), query, &resp); err != nil {
		return nil, false, err
	}
	if resp.Code != http.StatusOK {
		return nil, false, fmt.Errorf("网易云歌手专辑返回 code %d", resp.Code)
	}
	albums := make([]ArtistAlbum, 0, len(resp.HotAlbums))
	for _, item := range resp.HotAlbums {
		names := make([]string, 0, len(item.Artists))
		for _, artist := range item.Artists {
			if name := strings.TrimSpace(artist.Name); name != "" {
				names = append(names, name)
			}
		}
		description := strings.TrimSpace(item.Description)
		if description == "" {
			description = strings.TrimSpace(item.BriefDesc)
		}
		albums = append(albums, ArtistAlbum{
			ID:          strconv.FormatInt(item.ID, 10),
			Name:        item.Name,
			Source:      "netease",
			Cover:       item.PicURL,
			Artist:      strings.Join(names, " / "),
			PublishTime: formatPublishTime(item.PublishTime),
			TrackCount:  item.Size,
			Type:        item.Type,
			Company:     item.Company,
			Description: description,
		})
	}
	return albums, resp.More, nil
}

// pickNeteaseArtist prefers an exact name (ignoring case and spaces), then a
// normalised exact match, then a mutual contains match ("G.E.M.邓紫棋" /
// "邓紫棋"). Anything weaker is treated as no match so an unrelated artist is
// never opened by mistake.
func pickNeteaseArtist(hits []neteaseArtistHit, name string) (neteaseArtistHit, bool) {
	target := normalizeTitle(name)
	if target == "" || len(hits) == 0 {
		return neteaseArtistHit{}, false
	}
	compact := compactName(name)
	candidates := func(hit neteaseArtistHit) []string {
		return append([]string{hit.Name}, hit.Alias...)
	}
	for _, hit := range hits {
		for _, candidate := range candidates(hit) {
			if compactName(candidate) == compact {
				return hit, true
			}
		}
	}
	for _, hit := range hits {
		for _, candidate := range candidates(hit) {
			if normalizeTitle(candidate) == target {
				return hit, true
			}
		}
	}
	for _, hit := range hits {
		for _, candidate := range candidates(hit) {
			key := normalizeTitle(candidate)
			if len(key) >= 2 && len(target) >= 2 && (strings.Contains(key, target) || strings.Contains(target, key)) {
				return hit, true
			}
		}
	}
	return neteaseArtistHit{}, false
}

// compactName keeps punctuation differences meaningful: search results often
// contain "周杰伦。" next to "周杰伦", and only the second one is the artist.
func compactName(value string) string {
	return strings.ToLower(strings.Join(strings.Fields(value), ""))
}
