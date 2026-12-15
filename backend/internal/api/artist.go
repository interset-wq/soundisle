package api

import (
	"context"
	"errors"
	"regexp"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

const (
	// The artist page shows a short first page; scrolling asks for the next.
	defaultArtistAlbumLimit = 24
	artistHotSongLimit      = 50
)

// ArtistProfile is the header block of the artist page. Sources that cannot
// provide a field leave it empty and the UI hides the corresponding part.
type ArtistProfile struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Source      string `json:"source"`
	Avatar      string `json:"avatar,omitempty"`
	Alias       string `json:"alias,omitempty"`
	Description string `json:"description,omitempty"`
	SongCount   int    `json:"songCount"`
	AlbumCount  int    `json:"albumCount"`
	MVCount     int    `json:"mvCount"`
	Fans        int64  `json:"fans"`
	Link        string `json:"link,omitempty"`
}

// ArtistAlbum is one cell of the album grid and the header of the album page.
// ID is empty when the album was derived from song metadata and the source has
// no album endpoint; the app then opens it with the songs it already has.
type ArtistAlbum struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Source      string `json:"source"`
	Cover       string `json:"cover,omitempty"`
	Artist      string `json:"artist,omitempty"`
	PublishTime string `json:"publishTime,omitempty"`
	TrackCount  int    `json:"trackCount,omitempty"`
	Type        string `json:"type,omitempty"`
	Company     string `json:"company,omitempty"`
	Description string `json:"description,omitempty"`
}

// ArtistDetail is the single response the app needs to paint the page: profile,
// hot songs and the first album page. Later album pages come from
// Service.ArtistAlbums.
type ArtistDetail struct {
	Source        string        `json:"source"`
	Profile       ArtistProfile `json:"profile"`
	Songs         []model.Song  `json:"songs"`
	Albums        []ArtistAlbum `json:"albums"`
	HasMoreAlbums bool          `json:"hasMoreAlbums"`
	// DerivedAlbums marks a source without an album endpoint: the grid was
	// inferred from the album tags of the hot songs and is not exhaustive.
	DerivedAlbums bool `json:"derivedAlbums"`
}

// ArtistAlbumPage is one page of the album grid.
type ArtistAlbumPage struct {
	Albums  []ArtistAlbum `json:"albums"`
	Page    int           `json:"page"`
	HasMore bool          `json:"hasMore"`
}

var errArtistNotFound = errors.New("没找到对应的歌手")

func (s *Service) artistAPI() *neteaseArtistAPI {
	return newNeteaseArtistAPI(s.artistBaseURL, s.artistHTTPClient, s.Store.Cookie("netease"))
}

// Artist loads the profile, hot songs and first album page. NetEase is served
// by its public artist endpoints; every other source degrades to a name-based
// aggregation of the existing search results.
func (s *Service) Artist(ctx context.Context, source, id, name string) (ArtistDetail, error) {
	source = strings.TrimSpace(source)
	id = strings.TrimSpace(id)
	name = strings.TrimSpace(name)
	if source == "" {
		source = "netease"
	}
	if source != "local" {
		if _, ok := sourceInfo(source); !ok {
			return ArtistDetail{}, errors.New("unknown source: " + source)
		}
	}
	if id == "" && name == "" {
		return ArtistDetail{}, errors.New("id or name is required")
	}
	if source == "local" {
		if name == "" {
			name = id
		}
		return s.aggregateLocalArtist(name), nil
	}
	if source == "netease" {
		detail, err := s.neteaseArtist(ctx, id, name, 0, defaultArtistAlbumLimit)
		if err == nil {
			return detail, nil
		}
		// A deleted/renamed artist id or a transient upstream failure should
		// still open something useful when the caller knows the name.
		if name == "" {
			return ArtistDetail{}, err
		}
	}
	if name == "" {
		return ArtistDetail{}, errors.New("该平台不支持按歌手 ID 打开，请提供歌手名")
	}
	return s.aggregateArtist(ctx, source, name)
}

// ArtistAlbums pages through the album grid. Aggregated sources have no
// server-side paging, so their (short) derived list is sliced locally.
func (s *Service) ArtistAlbums(ctx context.Context, source, id, name string, page, limit int) (ArtistAlbumPage, error) {
	source = strings.TrimSpace(source)
	id = strings.TrimSpace(id)
	name = strings.TrimSpace(name)
	if source == "" {
		source = "netease"
	}
	if page < 1 {
		page = 1
	}
	if limit <= 0 || limit > 100 {
		limit = defaultArtistAlbumLimit
	}
	if source == "local" {
		if name == "" {
			name = id
		}
		if name == "" {
			return ArtistAlbumPage{}, errors.New("id or name is required")
		}
		detail := s.aggregateLocalArtist(name)
		return sliceArtistAlbums(detail.Albums, page, limit), nil
	}
	if _, ok := sourceInfo(source); !ok {
		return ArtistAlbumPage{}, errors.New("unknown source: " + source)
	}
	if source == "netease" {
		result, err := s.neteaseArtistAlbums(ctx, id, name, page, limit)
		if err == nil {
			return result, nil
		}
		if name == "" {
			return ArtistAlbumPage{}, err
		}
	}
	if name == "" {
		return ArtistAlbumPage{}, errors.New("该平台不支持按歌手 ID 打开，请提供歌手名")
	}
	detail, err := s.aggregateArtist(ctx, source, name)
	if err != nil {
		return ArtistAlbumPage{}, err
	}
	return sliceArtistAlbums(detail.Albums, page, limit), nil
}

func (s *Service) neteaseArtist(ctx context.Context, id, name string, offset, limit int) (ArtistDetail, error) {
	api := s.artistAPI()
	hit := neteaseArtistHit{}
	if id == "" {
		resolved, ok, err := api.searchArtist(ctx, name)
		if err != nil {
			return ArtistDetail{}, err
		}
		if !ok {
			return ArtistDetail{}, errArtistNotFound
		}
		hit, id = resolved, resolved.ID
	}
	profile, songs, err := api.artistDetail(ctx, id)
	if err != nil {
		return ArtistDetail{}, err
	}
	if hit.Fans > 0 {
		profile.Fans = hit.Fans
	}
	albums, more, albumErr := api.artistAlbums(ctx, id, offset, limit)
	if albumErr != nil {
		albums, more = nil, false
	}
	normalizeSongSources(songs, "netease")
	if albums == nil {
		albums = []ArtistAlbum{}
	}
	return ArtistDetail{
		Source:        "netease",
		Profile:       profile,
		Songs:         songs,
		Albums:        albums,
		HasMoreAlbums: more,
	}, nil
}

func (s *Service) neteaseArtistAlbums(ctx context.Context, id, name string, page, limit int) (ArtistAlbumPage, error) {
	api := s.artistAPI()
	if id == "" {
		resolved, ok, err := api.searchArtist(ctx, name)
		if err != nil {
			return ArtistAlbumPage{}, err
		}
		if !ok {
			return ArtistAlbumPage{}, errArtistNotFound
		}
		id = resolved.ID
	}
	albums, more, err := api.artistAlbums(ctx, id, (page-1)*limit, limit)
	if err != nil {
		return ArtistAlbumPage{}, err
	}
	if albums == nil {
		albums = []ArtistAlbum{}
	}
	return ArtistAlbumPage{Albums: albums, Page: page, HasMore: more}, nil
}

// aggregateArtist fills the page from the source's song search. Only tracks
// crediting the requested artist survive, then albums are inferred from their
// tags. The profile has no photo or bio because the search response has none.
func (s *Service) aggregateArtist(ctx context.Context, source, name string) (ArtistDetail, error) {
	resp := s.Search(ctx, name, "song", []string{source}, artistHotSongLimit, "")
	var songs []model.Song
	lastErr := ""
	for _, group := range resp.Groups {
		songs = append(songs, group.Songs...)
		if group.Error != "" {
			lastErr = group.Error
		}
	}
	matched := make([]model.Song, 0, len(songs))
	for _, song := range songs {
		if songByArtist(song.Artist, name) {
			matched = append(matched, song)
		}
	}
	if len(matched) == 0 && lastErr != "" {
		return ArtistDetail{}, errors.New(lastErr)
	}
	if len(matched) > artistHotSongLimit {
		matched = matched[:artistHotSongLimit]
	}
	return buildAggregatedArtist(source, name, matched), nil
}

func (s *Service) aggregateLocalArtist(name string) ArtistDetail {
	all := s.Library.Songs(name, 0, 0)
	matched := make([]model.Song, 0, len(all))
	for _, song := range all {
		if songByArtist(song.Artist, name) {
			matched = append(matched, song)
		}
	}
	return buildAggregatedArtist("local", name, matched)
}

func buildAggregatedArtist(source, name string, songs []model.Song) ArtistDetail {
	normalizeSongSources(songs, source)
	albums := deriveAlbums(source, name, songs)
	profile := ArtistProfile{
		Name:       name,
		Source:     source,
		SongCount:  len(songs),
		AlbumCount: len(albums),
	}
	return ArtistDetail{
		Source:        source,
		Profile:       profile,
		Songs:         songs,
		Albums:        albums,
		DerivedAlbums: true,
	}
}

// deriveAlbums groups songs by album while keeping the hot-song order, so the
// newest/most popular album stays first in the grid.
func deriveAlbums(source, artistName string, songs []model.Song) []ArtistAlbum {
	order := make([]string, 0, len(songs))
	groups := map[string]*ArtistAlbum{}
	for _, song := range songs {
		albumName := strings.TrimSpace(song.Album)
		if albumName == "" {
			continue
		}
		key := ""
		if albumID := strings.TrimSpace(song.AlbumID); albumID != "" && albumID != "0" {
			key = "id:" + albumID
		} else {
			key = "name:" + normalizeTitle(albumName)
		}
		if existing, ok := groups[key]; ok {
			existing.TrackCount++
			if existing.Cover == "" && song.Cover != "" {
				existing.Cover = song.Cover
			}
			continue
		}
		order = append(order, key)
		groups[key] = &ArtistAlbum{
			ID:         strings.TrimSpace(song.AlbumID),
			Name:       albumName,
			Source:     source,
			Cover:      song.Cover,
			Artist:     artistName,
			TrackCount: 1,
		}
	}
	albums := make([]ArtistAlbum, 0, len(order))
	for _, key := range order {
		album := *groups[key]
		if album.ID == "0" {
			album.ID = ""
		}
		albums = append(albums, album)
	}
	return albums
}

func sliceArtistAlbums(albums []ArtistAlbum, page, limit int) ArtistAlbumPage {
	offset := (page - 1) * limit
	if offset >= len(albums) {
		return ArtistAlbumPage{Albums: []ArtistAlbum{}, Page: page, HasMore: false}
	}
	end := offset + limit
	if end > len(albums) {
		end = len(albums)
	}
	return ArtistAlbumPage{
		Albums:  albums[offset:end],
		Page:    page,
		HasMore: end < len(albums),
	}
}

// artistSeparators matches the punctuation providers use to join collaborators.
var artistSeparators = strings.NewReplacer(
	";", "\x00", "；", "\x00", "/", "\x00", "／", "\x00",
	"、", "\x00", ",", "\x00", "，", "\x00", "|", "\x00", "｜", "\x00",
)

// compactAmpersand only splits an "&" without surrounding spaces, which keeps
// band names such as "Simon & Garfunkel" in one piece.
var compactAmpersand = regexp.MustCompile(`(\S)[&＆](\S)`)

func splitArtistCredits(value string) []string {
	marked := compactAmpersand.ReplaceAllString(value, "$1\x00$2")
	return strings.Split(artistSeparators.Replace(marked), "\x00")
}

// songByArtist reports whether song credits the requested artist, either as the
// sole name or as one collaborator.
func songByArtist(songArtist, want string) bool {
	target := normalizeTitle(want)
	if target == "" {
		return false
	}
	whole := normalizeTitle(songArtist)
	if whole == "" {
		return false
	}
	if whole == target {
		return true
	}
	for _, part := range splitArtistCredits(songArtist) {
		key := normalizeTitle(part)
		if key == "" {
			continue
		}
		if key == target || strings.Contains(key, target) || strings.Contains(target, key) {
			return true
		}
	}
	return false
}

// formatPublishTime normalises a platform timestamp to yyyy-MM-dd. NetEase
// reports milliseconds; seconds are accepted too. Dates use UTC+8 because
// Chinese platforms publish at Beijing midnight.
func formatPublishTime(raw int64) string {
	if raw <= 0 {
		return ""
	}
	millis := raw
	if raw < 100_000_000_000 {
		millis = raw * 1000
	}
	return time.UnixMilli(millis).In(time.FixedZone("CST", 8*3600)).Format("2006-01-02")
}
