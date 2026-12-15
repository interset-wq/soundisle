package api

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

// newArtistFixture serves the three NetEase artist responses. It records the
// last query so paging and search parameters can be asserted.
func newArtistFixture(t *testing.T) (*httptest.Server, *url.Values) {
	t.Helper()
	lastQuery := &url.Values{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		*lastQuery = r.URL.Query()
		if r.Header.Get("Referer") != "https://music.163.com/" {
			t.Errorf("missing NetEase referer: %q", r.Header.Get("Referer"))
		}
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.URL.Path == "/api/search/get":
			if got := r.URL.Query().Get("s"); got == "" {
				t.Errorf("artist search without s")
			}
			_, _ = w.Write([]byte(`{"code":200,"result":{"artists":[
				{"id":1,"name":"周杰伦。","picUrl":"https://img.example/jay-dot.jpg","alias":[],"musicSize":9,"albumSize":1,"mvSize":0,"fansSize":10},
				{"id":6452,"name":"周杰伦","picUrl":"https://img.example/jay.jpg","alias":["Jay Chou"],"musicSize":591,"albumSize":49,"mvSize":9,"fansSize":1234}
			]}}`))
		case r.URL.Path == "/api/v1/artist/6452":
			_, _ = w.Write([]byte(`{"code":200,"artist":{
				"id":6452,"name":"周杰伦","picUrl":"https://img.example/jay.jpg",
				"img1v1Url":"https://img.example/jay-small.jpg",
				"briefDesc":"华语流行歌手。","alias":["Jay Chou","周董"],
				"musicSize":591,"albumSize":49,"mvSize":9
			},"hotSongs":[
				{"id":100,"name":"晴天","fee":1,"dt":269000,
				 "ar":[{"name":"周杰伦"}],
				 "al":{"id":200,"name":"叶惠美","picUrl":"https://img.example/yehuimei.jpg"},
				 "h":{"size":10000000},"m":{"size":5000000},"l":{"size":1000000},
				 "privilege":{"fl":320000}},
				{"id":101,"name":"千里之外","fee":0,"dt":260000,
				 "ar":[{"name":"周杰伦"},{"name":"费玉清"}],
				 "al":{"id":201,"name":"依然范特西","picUrl":"https://img.example/fantasy.jpg"},
				 "h":{"size":0},"m":{"size":0},"l":{"size":900000},
				 "privilege":{"fl":128000}}
			]}`))
		case r.URL.Path == "/api/artist/albums/6452":
			if r.URL.Query().Get("offset") == "10" && r.URL.Query().Get("limit") != "10" {
				t.Errorf("album paging limit = %q, want 10", r.URL.Query().Get("limit"))
			}
			_, _ = w.Write([]byte(`{"code":200,"more":true,"hotAlbums":[
				{"id":200,"name":"叶惠美","picUrl":"https://img.example/yehuimei.jpg",
				 "publishTime":1056988800000,"size":11,"company":"阿尔发",
				 "type":"专辑","description":"","briefDesc":"","artists":[{"name":"周杰伦"}]}
			]}`))
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(server.Close)
	return server, lastQuery
}

func newArtistTestService(t *testing.T, baseURL string) *Service {
	t.Helper()
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	service.artistBaseURL = baseURL
	return service
}

func TestArtistLoadsNeteaseProfileAndAlbums(t *testing.T) {
	server, _ := newArtistFixture(t)
	service := newArtistTestService(t, server.URL)

	detail, err := service.Artist(context.Background(), "netease", "6452", "")
	if err != nil {
		t.Fatal(err)
	}
	if detail.Profile.Name != "周杰伦" || detail.Profile.Avatar != "https://img.example/jay.jpg" {
		t.Fatalf("profile = %+v", detail.Profile)
	}
	if detail.Profile.Alias != "Jay Chou / 周董" {
		t.Fatalf("alias = %q", detail.Profile.Alias)
	}
	if detail.Profile.SongCount != 591 || detail.Profile.AlbumCount != 49 || detail.Profile.MVCount != 9 {
		t.Fatalf("counts = %+v", detail.Profile)
	}
	if detail.Profile.Link != "https://music.163.com/#/artist?id=6452" {
		t.Fatalf("link = %q", detail.Profile.Link)
	}
	if detail.DerivedAlbums {
		t.Fatal("netease albums should not be derived")
	}
	if len(detail.Songs) != 2 {
		t.Fatalf("hot songs = %d, want 2", len(detail.Songs))
	}
	song := detail.Songs[0]
	if song.Source != "netease" || song.AlbumID != "200" || song.Album != "叶惠美" {
		t.Fatalf("song = %+v", song)
	}
	if song.Duration != 269 || !song.IsVIP {
		t.Fatalf("song duration/vip = %d/%v", song.Duration, song.IsVIP)
	}
	if detail.Songs[1].Artist != "周杰伦 / 费玉清" {
		t.Fatalf("collaborators = %q", detail.Songs[1].Artist)
	}
	if len(detail.Albums) != 1 || detail.Albums[0].PublishTime != "2003-07-01" {
		t.Fatalf("albums = %+v", detail.Albums)
	}
	if !detail.HasMoreAlbums {
		t.Fatal("hasMoreAlbums should follow the platform's more flag")
	}
}

func TestArtistResolvesNeteaseArtistByName(t *testing.T) {
	server, _ := newArtistFixture(t)
	service := newArtistTestService(t, server.URL)

	detail, err := service.Artist(context.Background(), "netease", "", "周杰伦")
	if err != nil {
		t.Fatal(err)
	}
	if detail.Profile.ID != "6452" || detail.Profile.Name != "周杰伦" {
		t.Fatalf("resolved profile = %+v", detail.Profile)
	}
	if detail.Profile.Fans != 1234 {
		t.Fatalf("fans = %d, want the search hit's fansSize", detail.Profile.Fans)
	}
}

func TestArtistAlbumsPagesNetease(t *testing.T) {
	server, _ := newArtistFixture(t)
	service := newArtistTestService(t, server.URL)

	page, err := service.ArtistAlbums(context.Background(), "netease", "6452", "", 2, 10)
	if err != nil {
		t.Fatal(err)
	}
	if page.Page != 2 || !page.HasMore || len(page.Albums) != 1 {
		t.Fatalf("page = %+v", page)
	}
}

func TestAggregatedArtistDerivesAlbumsFromSongs(t *testing.T) {
	songs := []model.Song{
		{ID: "1", Name: "以父之名", Artist: "周杰伦", Album: "叶惠美", AlbumID: "200", Cover: "https://img.example/yehuimei.jpg", Source: "qq"},
		{ID: "2", Name: "东风破", Artist: "周杰伦", Album: "叶惠美", AlbumID: "200", Source: "qq"},
		{ID: "3", Name: "七里香", Artist: "周杰伦", Album: "七里香", Source: "qq", Cover: "https://img.example/qilixiang.jpg"},
	}
	detail := buildAggregatedArtist("qq", "周杰伦", songs)
	if !detail.DerivedAlbums {
		t.Fatal("aggregated albums should be marked derived")
	}
	if detail.Profile.SongCount != 3 || detail.Profile.AlbumCount != 2 {
		t.Fatalf("profile = %+v", detail.Profile)
	}
	if len(detail.Albums) != 2 {
		t.Fatalf("albums = %+v", detail.Albums)
	}
	first := detail.Albums[0]
	if first.Name != "叶惠美" || first.TrackCount != 2 || first.ID != "200" {
		t.Fatalf("first album = %+v", first)
	}
	if detail.Albums[1].ID != "" || detail.Albums[1].TrackCount != 1 {
		t.Fatalf("second album = %+v", detail.Albums[1])
	}
}

func TestSliceArtistAlbumsReportsMore(t *testing.T) {
	albums := []ArtistAlbum{{Name: "a"}, {Name: "b"}, {Name: "c"}, {Name: "d"}, {Name: "e"}}
	first := sliceArtistAlbums(albums, 1, 2)
	if len(first.Albums) != 2 || !first.HasMore || first.Page != 1 {
		t.Fatalf("first page = %+v", first)
	}
	last := sliceArtistAlbums(albums, 3, 2)
	if len(last.Albums) != 1 || last.HasMore || last.Albums[0].Name != "e" {
		t.Fatalf("last page = %+v", last)
	}
	beyond := sliceArtistAlbums(albums, 4, 2)
	if len(beyond.Albums) != 0 || beyond.HasMore {
		t.Fatalf("beyond last page = %+v", beyond)
	}
}

func TestSongByArtistHandlesCollaborations(t *testing.T) {
	cases := []struct {
		songArtist string
		want       string
		ok         bool
	}{
		{"周杰伦", "周杰伦", true},
		{"周杰伦、费玉清", "费玉清", true},
		{"张韶涵&潘玮柏", "潘玮柏", true},
		{"Simon & Garfunkel", "Simon & Garfunkel", true},
		{"周杰伦 / 方文山", "周杰伦", true},
		{"G.E.M.邓紫棋", "邓紫棋", true},
		{"周杰伦", "邓紫棋", false},
		{"", "周杰伦", false},
	}
	for _, test := range cases {
		if got := songByArtist(test.songArtist, test.want); got != test.ok {
			t.Errorf("songByArtist(%q, %q) = %v, want %v", test.songArtist, test.want, got, test.ok)
		}
	}
}

func TestArtistRouteRejectsMissingSelection(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	call := func(path string) int {
		t.Helper()
		req, err := http.NewRequest(http.MethodGet, server.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		return resp.StatusCode
	}
	for _, path := range []string{
		"/api/v1/artist",
		"/api/v1/artist?source=qq&id=1",
		"/api/v1/artist?source=nope&name=test",
		"/api/v1/artist/albums?source=netease",
	} {
		if got := call(path); got != http.StatusBadRequest {
			t.Errorf("%s = %d, want 400", path, got)
		}
	}
}
