package api

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

type SearchGroup struct {
	Source     string           `json:"source"`
	Name       string           `json:"name"`
	Songs      []model.Song     `json:"songs,omitempty"`
	Playlists  []model.Playlist `json:"playlists,omitempty"`
	Error      string           `json:"error,omitempty"`
	Skipped    bool             `json:"skipped,omitempty"`
	SkipReason string           `json:"skipReason,omitempty"`
	TookMs     int64            `json:"tookMs"`
}

type SearchResponse struct {
	Query   string        `json:"query"`
	Type    string        `json:"type"`
	Quality string        `json:"quality,omitempty"`
	Groups  []SearchGroup `json:"groups"`
	// Results is the cross-source ranking used by the CLI and agents. It is
	// also handy for the UI when it wants "best match" rather than per-source
	// groups. Groups keep their source layout for backwards compatibility.
	Results []model.Song `json:"results,omitempty"`
	Total   int          `json:"total"`
	TookMs  int64        `json:"tookMs"`
}

type DetailResponse struct {
	Type string `json:"type"`
	// Source is additive provider context for clients when a relayed row keeps
	// an empty provider Source field.
	Source   string          `json:"source,omitempty"`
	Playlist *model.Playlist `json:"playlist,omitempty"`
	Song     *model.Song     `json:"song,omitempty"`
	Songs    []model.Song    `json:"songs"`
}

type TopListGroup struct {
	Source     string          `json:"source"`
	Name       string          `json:"name"`
	Lists      []model.TopList `json:"lists"`
	Error      string          `json:"error,omitempty"`
	Skipped    bool            `json:"skipped,omitempty"`
	SkipReason string          `json:"skipReason,omitempty"`
}

type CategoryGroup struct {
	Source     string                   `json:"source"`
	Name       string                   `json:"name"`
	Categories []model.PlaylistCategory `json:"categories"`
	Error      string                   `json:"error,omitempty"`
	Skipped    bool                     `json:"skipped,omitempty"`
	SkipReason string                   `json:"skipReason,omitempty"`
}

func (s *Service) provider(source string) (*provider, error) {
	if _, ok := sourceInfo(source); !ok {
		return nil, errors.New("unknown source: " + source)
	}
	if s.providerHook != nil {
		return s.providerHook(source)
	}
	return newProvider(source, s.Store.Cookie(source))
}

func normalizeSources(requested []string) []string {
	seen := map[string]bool{}
	out := make([]string, 0, len(requested))
	for _, raw := range requested {
		for _, part := range strings.Split(raw, ",") {
			id := strings.TrimSpace(part)
			if id == "" || seen[id] {
				continue
			}
			if _, ok := sourceInfo(id); !ok {
				continue
			}
			seen[id] = true
			out = append(out, id)
		}
	}
	return out
}

func (s *Service) Search(ctx context.Context, query, searchType string, sources []string, limit int, quality string) SearchResponse {
	started := time.Now()
	query = strings.TrimSpace(query)
	searchType = strings.ToLower(strings.TrimSpace(searchType))
	quality = strings.TrimSpace(quality)
	if searchType == "" {
		searchType = "song"
	}
	if limit <= 0 || limit > 100 {
		limit = 30
	}
	feature := FeatureSearchSong
	switch searchType {
	case "playlist":
		feature = FeatureSearchPlaylist
	case "album":
		feature = FeatureSearchAlbum
	}
	requested := normalizeSources(sources)
	if len(requested) == 0 {
		enabled := map[string]bool{}
		for _, id := range s.Store.EnabledSources() {
			enabled[id] = true
		}
		for _, info := range sourceInfos {
			if info.Search && enabled[info.ID] && sourceSupportsFeature(info, feature) {
				requested = append(requested, info.ID)
			}
		}
		if len(requested) == 0 {
			for _, info := range sourceInfos {
				if info.Search && sourceSupportsFeature(info, feature) {
					requested = append(requested, info.ID)
				}
			}
		}
	}
	resp := SearchResponse{Query: query, Type: searchType, Quality: quality, Groups: make([]SearchGroup, len(requested))}
	if query == "" {
		resp.TookMs = time.Since(started).Milliseconds()
		return resp
	}

	var wg sync.WaitGroup
	for i, source := range requested {
		wg.Add(1)
		go func(i int, source string) {
			defer wg.Done()
			group := SearchGroup{Source: source, Name: source}
			groupStart := time.Now()
			info, known := sourceInfo(source)
			if known {
				group.Name = info.Name
			}
			if !known || !sourceSupportsFeature(info, feature) {
				label := firstNonEmpty(featureLabels[feature], feature)
				group.Skipped = true
				group.SkipReason = fmt.Sprintf("%s 不支持%s", group.Name, label)
				group.TookMs = time.Since(groupStart).Milliseconds()
				resp.Groups[i] = group
				return
			}
			p, err := s.provider(source)
			if err != nil {
				group.Error = err.Error()
				s.recordSourceError(source, err)
				resp.Groups[i] = group
				return
			}
			group.Name = p.name
			ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
			defer cancel()
			done := make(chan struct{})
			var songs []model.Song
			var lists []model.Playlist
			var runErr error
			go func() {
				defer close(done)
				switch searchType {
				case "playlist":
					lists, runErr = p.searchList(query)
				case "album":
					lists, runErr = p.searchAlbum(query)
				default:
					songs, runErr = p.search(query)
				}
			}()
			select {
			case <-done:
			case <-ctx.Done():
				runErr = errors.New("请求超时")
			}
			if runErr != nil {
				group.Error = runErr.Error()
				s.recordSourceError(source, runErr)
			} else {
				s.recordSourceSuccess(source)
			}
			group.Songs, group.Playlists = songs, lists
			group.TookMs = time.Since(groupStart).Milliseconds()
			resp.Groups[i] = group
		}(i, source)
	}
	wg.Wait()
	if searchType == "" || searchType == "song" {
		flat := make([]model.Song, 0, limit*len(resp.Groups))
		for i := range resp.Groups {
			flat = append(flat, resp.Groups[i].Songs...)
		}
		flat = rankSongs(query, flat, quality)
		if len(flat) > limit {
			flat = flat[:limit]
		}
		resp.Results = flat
	}
	total := 0
	for _, g := range resp.Groups {
		total += len(g.Songs) + len(g.Playlists)
	}
	resp.Total = total
	resp.TookMs = time.Since(started).Milliseconds()
	for i := range resp.Groups {
		s.rememberSongs(resp.Groups[i].Songs)
	}
	s.rememberSongs(resp.Results)
	return resp
}

func (s *Service) PlaylistSongs(source, id string) (DetailResponse, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeaturePlaylist); err != nil {
		return DetailResponse{}, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return DetailResponse{}, err
	}
	songs, err := p.listSongs(id)
	if err != nil {
		s.recordSourceError(source, err)
		return DetailResponse{}, fmt.Errorf("%s 歌单读取失败: %w", p.name, err)
	}
	s.recordSourceSuccess(source)
	decorateRelaySongs(songs, source)
	s.rememberSongs(songs)
	return DetailResponse{Type: "playlist", Source: source, Songs: songs, Playlist: &model.Playlist{ID: id, Source: source}}, nil
}

func (s *Service) AlbumSongs(source, id string) (DetailResponse, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeatureAlbum); err != nil {
		return DetailResponse{}, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return DetailResponse{}, err
	}
	songs, err := p.albumSongs(id)
	if err != nil {
		s.recordSourceError(source, err)
		return DetailResponse{}, fmt.Errorf("%s 专辑读取失败: %w", p.name, err)
	}
	s.recordSourceSuccess(source)
	decorateRelaySongs(songs, source)
	s.rememberSongs(songs)
	return DetailResponse{Type: "album", Source: source, Songs: songs, Playlist: &model.Playlist{ID: id, Source: source}}, nil
}

func decorateRelaySongs(songs []model.Song, source string) {
	if source != "bilibili" {
		return
	}
	for i := range songs {
		cleanBilibiliSongFor(&songs[i], source)
	}
}

func (s *Service) TopLists(ctx context.Context, sources []string) []TopListGroup {
	requested := normalizeSources(sources)
	if len(requested) == 0 {
		requested = SourcesSupporting(FeatureTopLists)
	}
	groups := make([]TopListGroup, len(requested))
	var wg sync.WaitGroup
	for i, source := range requested {
		wg.Add(1)
		go func(i int, source string) {
			defer wg.Done()
			g := TopListGroup{Source: source, Name: source, Lists: []model.TopList{}}
			info, known := sourceInfo(source)
			if known {
				g.Name = info.Name
			}
			if !known || !sourceSupportsFeature(info, FeatureTopLists) || !sourceSupportsFeature(info, FeatureTopListSongs) {
				g.Skipped = true
				g.SkipReason = fmt.Sprintf("%s 不支持榜单", g.Name)
				groups[i] = g
				return
			}
			p, err := s.provider(source)
			if err != nil {
				g.Error = err.Error()
				s.recordSourceError(source, err)
				groups[i] = g
				return
			}
			g.Name = p.name
			ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
			defer cancel()
			ch := make(chan struct{})
			go func() {
				defer close(ch)
				g.Lists, err = p.topLists()
			}()
			select {
			case <-ch:
			case <-ctx.Done():
				err = errors.New("请求超时")
			}
			if err != nil {
				g.Error = err.Error()
				s.recordSourceError(source, err)
			} else {
				s.recordSourceSuccess(source)
			}
			groups[i] = g
		}(i, source)
	}
	wg.Wait()
	return groups
}

func (s *Service) TopListSongs(source, id string) ([]model.Song, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeatureTopListSongs); err != nil {
		return nil, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	songs, err := p.topListSongs(id)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	s.recordSourceSuccess(source)
	decorateRelaySongs(songs, source)
	s.rememberSongs(songs)
	return songs, nil
}

func (s *Service) Categories(ctx context.Context, sources []string) []CategoryGroup {
	requested := normalizeSources(sources)
	if len(requested) == 0 {
		requested = SourcesSupporting(FeatureCategories)
	}
	groups := make([]CategoryGroup, len(requested))
	var wg sync.WaitGroup
	for i, source := range requested {
		wg.Add(1)
		go func(i int, source string) {
			defer wg.Done()
			g := CategoryGroup{Source: source, Name: source, Categories: []model.PlaylistCategory{}}
			info, known := sourceInfo(source)
			if known {
				g.Name = info.Name
			}
			if !known || !sourceSupportsFeature(info, FeatureCategories) || !sourceSupportsFeature(info, FeatureCategoryLists) {
				g.Skipped = true
				g.SkipReason = fmt.Sprintf("%s 不支持歌单分类", g.Name)
				groups[i] = g
				return
			}
			p, err := s.provider(source)
			if err != nil {
				g.Error = err.Error()
				s.recordSourceError(source, err)
				groups[i] = g
				return
			}
			g.Name = p.name
			ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
			defer cancel()
			ch := make(chan struct{})
			go func() {
				defer close(ch)
				g.Categories, err = p.categories()
			}()
			select {
			case <-ch:
			case <-ctx.Done():
				err = errors.New("请求超时")
			}
			if err != nil {
				g.Error = err.Error()
				s.recordSourceError(source, err)
			} else {
				s.recordSourceSuccess(source)
			}
			groups[i] = g
		}(i, source)
	}
	wg.Wait()
	return groups
}

func (s *Service) CategoryPlaylists(source, categoryID string, page, limit int) ([]model.Playlist, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeatureCategoryLists); err != nil {
		return nil, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	if page <= 0 {
		page = 1
	}
	if limit <= 0 || limit > 100 {
		limit = 30
	}
	lists, err := p.catPlaylists(categoryID, page, limit)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	s.recordSourceSuccess(source)
	return lists, nil
}

func (s *Service) Recommend(source string) ([]model.Playlist, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeatureRecommend); err != nil {
		return nil, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	lists, err := p.recommend()
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	s.recordSourceSuccess(source)
	return lists, nil
}

func (s *Service) HotSongs(source string, limit int) ([]model.Song, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeatureHotSongs); err != nil {
		return nil, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	if limit <= 0 || limit > 100 {
		limit = 20
	}
	songs, err := p.hotSongs(limit)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	s.recordSourceSuccess(source)
	decorateRelaySongs(songs, source)
	s.rememberSongs(songs)
	return songs, nil
}

func (s *Service) Lyrics(source string, song model.Song) (string, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if source == "local" {
		path := strings.TrimSpace(song.Link)
		if path == "" && song.Extra != nil {
			path = strings.TrimSpace(song.Extra["path"])
		}
		if s.Library == nil {
			return "", errors.New("本地音乐库未初始化")
		}
		return s.Library.Lyrics(path)
	}
	if err := s.requireFeature(source, FeatureLyrics); err != nil {
		return "", err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return "", err
	}
	if song.Source == "" {
		song.Source = source
	}
	lrc, err := p.lyric(&song)
	if err != nil {
		s.recordSourceError(source, err)
		return "", err
	}
	s.recordSourceSuccess(source)
	return lrc, nil
}

func (s *Service) UpdateLocalMeta(path, name, artist, album string) (model.Song, error) {
	if s.Library == nil {
		return model.Song{}, errors.New("本地音乐库未初始化")
	}
	return s.Library.UpdateMeta(path, name, artist, album)
}

// ApplyLocalAssets fetches cover art and lyrics for an existing local file
// from an online song and refreshes the library entry.
func (s *Service) ApplyLocalAssets(path string, song model.Song) (model.Song, error) {
	if s.Library == nil {
		return model.Song{}, errors.New("本地音乐库未初始化")
	}
	if !s.Library.Within(path) {
		return model.Song{}, errors.New("只能补全音乐目录内的本地歌曲")
	}
	if s.Downloads == nil {
		return model.Song{}, errors.New("下载服务未初始化")
	}
	if song.Source == "" || song.Source == "local" {
		return model.Song{}, errors.New("请选择在线歌曲作为封面和歌词来源")
	}
	if !fileExists(path) {
		return model.Song{}, errors.New("本地文件不存在")
	}
	lyricPath, coverPath := s.Downloads.FetchAssets(path, song)
	if lyricPath == "" && coverPath == "" {
		return model.Song{}, errors.New("没有找到可用的封面或歌词，换一首试试")
	}
	return s.Library.Refresh(path)
}

func (s *Service) UserPlaylists(source string) ([]model.Playlist, error) {
	source = strings.ToLower(strings.TrimSpace(source))
	if err := s.requireFeature(source, FeatureUserPlaylists); err != nil {
		return nil, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	lists, err := p.userPlaylists(1, 100)
	if err != nil {
		s.recordSourceError(source, err)
		return nil, err
	}
	s.recordSourceSuccess(source)
	return lists, nil
}

func DetectSource(link string) string {
	link = strings.ToLower(strings.TrimSpace(link))
	switch {
	case strings.Contains(link, "music.163.com") || strings.Contains(link, "163cn.tv"):
		return "netease"
	case strings.Contains(link, "y.qq.com") || strings.Contains(link, "c6.y.qq.com") || strings.Contains(link, "i.y.qq.com"):
		return "qq"
	case strings.Contains(link, "kugou.com"):
		return "kugou"
	case strings.Contains(link, "kuwo.cn"):
		return "kuwo"
	case strings.Contains(link, "music.migu.cn") || strings.Contains(link, "m.migu.cn"):
		return "migu"
	case strings.Contains(link, "music.taihe.com") || strings.Contains(link, "qianqian.com"):
		return "qianqian"
	case strings.Contains(link, "qishui.douyin.com") || strings.Contains(link, "music.douyin.com"):
		return "soda"
	case strings.Contains(link, "bilibili.com") || strings.Contains(link, "b23.tv"):
		return "bilibili"
	case strings.Contains(link, "joox.com"):
		return "joox"
	case strings.Contains(link, "jamendo.com"):
		return "jamendo"
	case strings.Contains(link, "5sing.kugou.com") || strings.Contains(link, "5sing.com"):
		return "fivesing"
	case strings.Contains(link, "music.apple.com"):
		return "apple"
	case strings.Contains(link, "spotify.com"):
		return "spotify"
	}
	return ""
}

func (s *Service) ParseLink(link string) (DetailResponse, error) {
	link = strings.TrimSpace(link)
	if link == "" {
		return DetailResponse{}, errors.New("link is required")
	}
	source := DetectSource(link)
	if source == "" {
		return DetailResponse{}, errors.New("无法识别链接来源")
	}
	if err := s.requireFeature(source, FeatureParseLink); err != nil {
		return DetailResponse{}, err
	}
	p, err := s.provider(source)
	if err != nil {
		s.recordSourceError(source, err)
		return DetailResponse{}, err
	}
	// Try playlist, then album, then a single song. Platforms return errors or
	// empty data for links that do not belong to that content type.
	if pi, ok := p.instance.(interface {
		ParsePlaylist(string) (*model.Playlist, []model.Song, error)
	}); ok {
		if pl, songs, err := pi.ParsePlaylist(link); err == nil && pl != nil {
			decorateRelaySongs(songs, source)
			if len(songs) > 0 {
				s.recordSourceSuccess(source)
				return DetailResponse{Type: "playlist", Source: source, Playlist: pl, Songs: songs}, nil
			}
		}
	}
	if ai, ok := p.instance.(interface {
		ParseAlbum(string) (*model.Playlist, []model.Song, error)
	}); ok {
		if al, songs, err := ai.ParseAlbum(link); err == nil && al != nil {
			decorateRelaySongs(songs, source)
			if len(songs) > 0 {
				s.recordSourceSuccess(source)
				return DetailResponse{Type: "album", Source: source, Playlist: al, Songs: songs}, nil
			}
		}
	}
	if si, ok := p.instance.(interface {
		Parse(string) (*model.Song, error)
	}); ok {
		if song, err := si.Parse(link); err == nil && song != nil {
			dec := []model.Song{*song}
			decorateRelaySongs(dec, source)
			*song = dec[0]
			s.recordSourceSuccess(source)
			return DetailResponse{Type: "song", Source: source, Song: song, Songs: []model.Song{*song}}, nil
		}
	}
	return DetailResponse{}, fmt.Errorf("无法解析该 %s 链接", source)
}

func sortSongsByRank(songs []model.Song) {
	sort.SliceStable(songs, func(i, j int) bool {
		ri, rj := songs[i].Extra["rank"], songs[j].Extra["rank"]
		if ri == "" || rj == "" {
			return false
		}
		return ri < rj
	})
}
