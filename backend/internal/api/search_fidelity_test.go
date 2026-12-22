package api

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func rawJSONValue(t *testing.T, value any) any {
	t.Helper()
	encoded, err := json.Marshal(value)
	if err != nil {
		t.Fatalf("marshal fixture: %v", err)
	}
	var decoded any
	if err := json.Unmarshal(encoded, &decoded); err != nil {
		t.Fatalf("unmarshal fixture: %v", err)
	}
	return decoded
}

func TestSearchRelaysRawProviderRowsUnchanged(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	songs := []model.Song{
		{
			ID: "row-1", Name: "晴天 (Live)", Artist: "周杰伦", Album: "叶惠美",
			AlbumID: "album-1", Duration: 269, Size: 9876543, Bitrate: 128,
			Source: "qq", URL: "https://example.com/1.mp3", Ext: "mp3",
			Cover: "https://example.com/1.jpg", Link: "https://y.qq.com/song/1",
			Extra: map[string]string{
				"provider_only": "first", "preview_only": "true", "isrc": "CN-A01",
			},
			IsInvalid: false, IsVIP: true,
		},
		{
			ID: "row-2", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
			AlbumID: "album-1", Duration: 269, Size: 12345678, Bitrate: 320,
			Source: "qq", URL: "https://example.com/2.flac", Ext: "flac",
			Cover: "https://example.com/2.jpg", Link: "https://y.qq.com/song/2",
			Extra:     map[string]string{"provider_only": "second", "preview": "false"},
			IsInvalid: false, IsVIP: false,
		},
		{
			ID: "row-3", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
			AlbumID: "album-1", Duration: 269, Size: 1000, Bitrate: 96,
			Source: "qq", URL: "https://example.com/3.mp3", Ext: "mp3",
			Cover: "https://example.com/3.jpg", Link: "https://y.qq.com/song/3",
			Extra:     map[string]string{"provider_only": "third", "custom-number": "7"},
			IsInvalid: true, IsVIP: false,
		},
		{
			ID: "row-4", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
			Source: "qq", Extra: map[string]string{"provider_only": "fourth"},
		},
		{
			ID: "row-5", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
			Source: "qq", Extra: map[string]string{"provider_only": "fifth"},
		},
	}
	playlists := []model.Playlist{
		{
			ID: "pl-1", Name: "歌单 1", Cover: "https://example.com/p1.jpg",
			TrackCount: 11, PlayCount: 101, Creator: "创建者 1",
			Description: "描述 1", Source: "qq", Link: "https://y.qq.com/pl/1",
			Extra: map[string]string{"provider_only": "playlist-1", "tag": "华语"},
		},
		{
			ID: "pl-2", Name: "歌单 2", Cover: "https://example.com/p2.jpg",
			TrackCount: 22, PlayCount: 202, Creator: "创建者 2",
			Description: "描述 2", Source: "qq", Link: "https://y.qq.com/pl/2",
			Extra: map[string]string{"provider_only": "playlist-2"},
		},
		{
			ID: "pl-3", Name: "歌单 3", Source: "qq",
			Extra: map[string]string{"provider_only": "playlist-3"},
		},
		{
			ID: "pl-4", Name: "歌单 4", Source: "qq",
			Extra: map[string]string{"provider_only": "playlist-4"},
		},
		{
			ID: "pl-5", Name: "歌单 5", Source: "qq",
			Extra: map[string]string{"provider_only": "playlist-5"},
		},
	}
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id:   source,
			name: "测试源",
			search: func(string) ([]model.Song, error) {
				return songs, nil
			},
			searchList: func(string) ([]model.Playlist, error) {
				return playlists, nil
			},
		}, nil
	}
	beforeSongs := rawJSONValue(t, songs)
	beforePlaylists := rawJSONValue(t, playlists)

	server := httptest.NewServer(service.Handler())
	defer server.Close()

	get := func(path string) map[string]any {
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
		raw, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s = %d, body %s", path, resp.StatusCode, raw)
		}
		var body map[string]any
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatalf("%s is not JSON: %v", path, err)
		}
		return body
	}

	songBody := get("/api/v1/search?q=" + "周杰伦+晴天" + "&sources=qq&limit=2")
	groups, _ := songBody["groups"].([]any)
	if len(groups) != 1 {
		t.Fatalf("groups = %#v", songBody["groups"])
	}
	group := groups[0].(map[string]any)
	rawSongs, _ := group["songs"].([]any)
	if len(rawSongs) != len(songs) {
		t.Fatalf("raw group songs = %d, want %d (limit must not truncate groups)", len(rawSongs), len(songs))
	}
	if !reflect.DeepEqual(rawSongs, beforeSongs) {
		t.Fatalf("raw song rows changed during relay:\n got %#v\nwant %#v", rawSongs, beforeSongs)
	}
	if _, ok := rawSongs[0].(map[string]any)["extra"].(map[string]any)["preview"]; ok {
		t.Error("raw group rows must not receive an injected preview key")
	}
	if got := group["error"]; got != nil && got != "" {
		t.Fatalf("unexpected group error: %v", got)
	}
	if total := songBody["total"].(float64); total != float64(len(songs)) {
		t.Fatalf("total = %v, want %d", total, len(songs))
	}

	results, _ := songBody["results"].([]any)
	if len(results) != 2 {
		t.Fatalf("additive results = %d, want limit 2", len(results))
	}
	top := results[0].(map[string]any)
	if top["id"] != "row-2" {
		t.Fatalf("top ranked result = %#v, want studio row-2", top["id"])
	}
	topExtra := top["extra"].(map[string]any)
	if topExtra["provider_only"] != "second" || topExtra["preview"] != "false" {
		t.Fatalf("derived result lost fields: %#v", topExtra)
	}

	playlistBody := get("/api/v1/search?q=test&sources=qq&type=playlist&limit=2")
	playlistGroups, _ := playlistBody["groups"].([]any)
	if len(playlistGroups) != 1 {
		t.Fatalf("playlist groups = %#v", playlistBody["groups"])
	}
	rawPlaylists, _ := playlistGroups[0].(map[string]any)["playlists"].([]any)
	if len(rawPlaylists) != len(playlists) {
		t.Fatalf("raw playlists = %d, want %d (limit must not truncate groups)", len(rawPlaylists), len(playlists))
	}
	if !reflect.DeepEqual(rawPlaylists, beforePlaylists) {
		t.Fatalf("raw playlist rows changed during relay:\n got %#v\nwant %#v", rawPlaylists, beforePlaylists)
	}
	if total := playlistBody["total"].(float64); total != float64(len(playlists)) {
		t.Fatalf("playlist total = %v, want %d", total, len(playlists))
	}

	if !reflect.DeepEqual(rawJSONValue(t, songs), beforeSongs) {
		t.Fatal("search mutated the provider's song fixtures")
	}
	if !reflect.DeepEqual(rawJSONValue(t, playlists), beforePlaylists) {
		t.Fatal("search mutated the provider's playlist fixtures")
	}
}

func TestDetailRelaysLeaveRawProviderFieldsUntouched(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	rawSong := model.Song{
		ID: "s1", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
		Source: "", Extra: map[string]string{"provider_only": "yes"},
		IsInvalid: true,
	}
	rawList := model.Playlist{
		ID: "p1", Name: "歌单", Source: "",
		Extra: map[string]string{"provider_only": "list"},
	}
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "测试源",
			listSongs:     func(string) ([]model.Song, error) { return []model.Song{rawSong}, nil },
			albumSongs:    func(string) ([]model.Song, error) { return []model.Song{rawSong}, nil },
			topListSongs:  func(string) ([]model.Song, error) { return []model.Song{rawSong}, nil },
			hotSongs:      func(int) ([]model.Song, error) { return []model.Song{rawSong}, nil },
			catPlaylists:  func(string, int, int) ([]model.Playlist, error) { return []model.Playlist{rawList}, nil },
			recommend:     func() ([]model.Playlist, error) { return []model.Playlist{rawList}, nil },
			userPlaylists: func(int, int) ([]model.Playlist, error) { return []model.Playlist{rawList}, nil },
		}, nil
	}

	assertSong := func(label string, songs []model.Song, fallback string) {
		t.Helper()
		if len(songs) != 1 {
			t.Fatalf("%s returned %d songs", label, len(songs))
		}
		got := songs[0]
		if got.Source != "" || got.Extra["provider_only"] != "yes" || !got.IsInvalid {
			t.Fatalf("%s rewrote raw song fields: %#v", label, got)
		}
		if got.Name != rawSong.Name || got.Artist != rawSong.Artist || got.Album != rawSong.Album {
			t.Fatalf("%s rewrote raw song metadata: %#v", label, got)
		}
		if fallback != "" && fallback != "qq" {
			t.Fatalf("%s fallback mismatch: %q", label, fallback)
		}
	}
	detail, err := service.PlaylistSongs("qq", "p1")
	if err != nil {
		t.Fatal(err)
	}
	if detail.Source != "qq" {
		t.Fatalf("playlist detail source context = %q", detail.Source)
	}
	assertSong("playlist", detail.Songs, "qq")
	detail, err = service.AlbumSongs("qq", "a1")
	if err != nil {
		t.Fatal(err)
	}
	assertSong("album", detail.Songs, "qq")
	songs, err := service.TopListSongs("qq", "t1")
	if err != nil {
		t.Fatal(err)
	}
	assertSong("toplist", songs, "qq")
	songs, err = service.HotSongs("qq", 10)
	if err != nil {
		t.Fatal(err)
	}
	assertSong("hot", songs, "qq")
	lists, err := service.CategoryPlaylists("qq", "c1", 1, 30)
	if err != nil {
		t.Fatal(err)
	}
	if len(lists) != 1 || lists[0].Source != "" || lists[0].Extra["provider_only"] != "list" {
		t.Fatalf("category playlists rewrote raw fields: %#v", lists)
	}
	lists, err = service.Recommend("qq")
	if err != nil {
		t.Fatal(err)
	}
	if len(lists) != 1 || lists[0].Source != "" || lists[0].Extra["provider_only"] != "list" {
		t.Fatalf("recommend rewrote raw fields: %#v", lists)
	}
	lists, err = service.UserPlaylists("qq")
	if err != nil {
		t.Fatal(err)
	}
	if len(lists) != 1 || lists[0].Source != "" || lists[0].Extra["provider_only"] != "list" {
		t.Fatalf("user playlists rewrote raw fields: %#v", lists)
	}

	// Bilibili detail rows keep raw fields and gain only additive display keys,
	// even when the provider left Source empty.
	service.providerHook = func(source string) (*provider, error) {
		return &provider{
			id: source, name: "哔哩哔哩",
			listSongs: func(string) ([]model.Song, error) {
				return []model.Song{{
					ID: "BV1|1", Name: "<em>晴天</em>", Artist: "UP主",
					Album: "BV1", Source: "bilibili",
				}}, nil
			},
		}, nil
	}
	detail, err = service.PlaylistSongs("bilibili", "p1")
	if err != nil {
		t.Fatal(err)
	}
	song := detail.Songs[0]
	if song.Name != "<em>晴天</em>" || song.Album != "BV1" {
		t.Fatalf("bilibili raw fields changed: %#v", song)
	}
	if song.Extra["display_name"] != "晴天" || song.Extra["needs_metadata"] != "true" {
		t.Fatalf("bilibili display fields missing: %#v", song.Extra)
	}
}
