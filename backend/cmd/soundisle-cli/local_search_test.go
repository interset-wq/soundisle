package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func TestParseQueueSources(t *testing.T) {
	cases := []struct {
		name       string
		sources    []string
		allowLocal bool
		localOnly  bool
		online     []string
	}{
		{name: "default is local first", allowLocal: true},
		{name: "local only", sources: []string{"local"}, allowLocal: true, localOnly: true},
		{name: "online keyword", sources: []string{"online"}},
		{name: "explicit online ids", sources: []string{"qq", "kugou"}, online: []string{"qq", "kugou"}},
		{
			name:       "local then online ids",
			sources:    []string{"local,qq"},
			allowLocal: true,
			online:     []string{"qq"},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			plan := parseQueueSources(tc.sources)
			if plan.allowLocal != tc.allowLocal {
				t.Errorf("allowLocal = %v, want %v", plan.allowLocal, tc.allowLocal)
			}
			if plan.localOnly != tc.localOnly {
				t.Errorf("localOnly = %v, want %v", plan.localOnly, tc.localOnly)
			}
			if len(plan.online) != len(tc.online) {
				t.Fatalf("online = %v, want %v", plan.online, tc.online)
			}
			for i := range tc.online {
				if plan.online[i] != tc.online[i] {
					t.Errorf("online[%d] = %q, want %q", i, plan.online[i], tc.online[i])
				}
			}
		})
	}
}

func TestRankLocalSongs(t *testing.T) {
	songs := []model.Song{
		{ID: "local:a", Source: "local", Name: "夜空中最亮的星", Artist: "逃跑计划"},
		{ID: "local:b", Source: "local", Name: "稻香", Artist: "周杰伦", Album: "魔杰座"},
		{ID: "local:c", Source: "local", Name: "稻香 (翻唱)", Artist: "某翻唱"},
		{ID: "local:d", Source: "local", Name: "海阔天空", Artist: "BEYOND"},
		{ID: "local:e", Source: "local", Name: "七里香", Artist: "周杰伦"},
	}
	cases := []struct {
		query string
		want  string
	}{
		{"逃跑计划 夜空中最亮的星", "local:a"},
		{"周杰伦 稻香", "local:b"},
		{"BEYOND 海阔天空", "local:d"},
		{"七里香-周杰伦", "local:e"},
		{"夜空中最亮的星", "local:a"},
	}
	for _, tc := range cases {
		t.Run(tc.query, func(t *testing.T) {
			ranked := rankLocalSongs(songs, tc.query)
			if len(ranked) == 0 {
				t.Fatalf("no match for %q", tc.query)
			}
			if ranked[0].ID != tc.want {
				t.Fatalf("top match = %s (%s - %s), want %s",
					ranked[0].ID, ranked[0].Artist, ranked[0].Name, tc.want)
			}
		})
	}

	if ranked := rankLocalSongs(songs, "完全不存在的歌"); len(ranked) != 0 {
		t.Fatalf("unexpected matches: %+v", ranked)
	}
}

func TestResolveQueueSongPrefersLocal(t *testing.T) {
	var searched bool
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/library":
			_ = json.NewEncoder(w).Encode(LibraryResponse{
				Total: 1,
				Songs: []model.Song{
					{ID: "local:a", Source: "local", Name: "稻香", Artist: "周杰伦"},
				},
			})
		case "/api/v1/search":
			searched = true
			_ = json.NewEncoder(w).Encode(SearchResponse{
				Results: []model.Song{{ID: "9", Source: "kugou", Name: "稻香", Artist: "周杰伦"}},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	api := newAPI(&Client{BaseURL: server.URL, Token: "token"})

	song, err := resolveQueueSong(context.Background(), api, "周杰伦 稻香", nil, "studio", 10)
	if err != nil {
		t.Fatalf("resolve: %v", err)
	}
	if song.Source != "local" {
		t.Fatalf("expected the local file, got %+v", song)
	}
	if searched {
		t.Fatal("an online search must not run when the library has a match")
	}
}

func TestResolveQueueSongFallsBackOnline(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/library":
			_ = json.NewEncoder(w).Encode(LibraryResponse{})
		case "/api/v1/search":
			if got := r.URL.Query().Get("q"); got != "不存在 的歌" {
				t.Errorf("query = %q", got)
			}
			_ = json.NewEncoder(w).Encode(SearchResponse{
				Results: []model.Song{{ID: "9", Source: "kugou", Name: "歌", Artist: "不存在"}},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	api := newAPI(&Client{BaseURL: server.URL, Token: "token"})

	song, err := resolveQueueSong(context.Background(), api, "不存在 的歌", nil, "studio", 10)
	if err != nil {
		t.Fatalf("resolve: %v", err)
	}
	if song.Source != "kugou" {
		t.Fatalf("expected the online fallback, got %+v", song)
	}
}

func TestResolveQueueSongOnlineSkipsLibrary(t *testing.T) {
	var libraryHit bool
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/v1/library":
			libraryHit = true
			_ = json.NewEncoder(w).Encode(LibraryResponse{})
		case "/api/v1/search":
			_ = json.NewEncoder(w).Encode(SearchResponse{
				Results: []model.Song{{ID: "9", Source: "qq", Name: "稻香", Artist: "周杰伦"}},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	api := newAPI(&Client{BaseURL: server.URL, Token: "token"})

	if _, err := resolveQueueSong(context.Background(), api, "周杰伦 稻香", []string{"online"}, "studio", 10); err != nil {
		t.Fatalf("resolve: %v", err)
	}
	if libraryHit {
		t.Fatal("--source online must not query the local library")
	}
}

func TestTrustworthySongRejectsUnrelatedResults(t *testing.T) {
	results := []model.Song{
		{ID: "1", Source: "qq", Name: "XYZ123", Artist: "Camilo Díaz"},
	}
	// The old behaviour inserted results[0] and reported success.
	if song, ok := trustworthySong(results, "不存在的歌曲xyz123"); ok {
		t.Fatalf("unrelated result must be rejected, got %#v", song)
	}

	results = []model.Song{
		{ID: "2", Source: "qq", Name: "稻香 (Live)", Artist: "周杰伦"},
	}
	song, ok := trustworthySong(results, "周杰伦 - 稻香")
	if !ok || song.ID != "2" {
		t.Fatalf("matching result should pass, got %#v ok=%v", song, ok)
	}

	if _, ok := trustworthySong(results, "稻香 不存在的词"); ok {
		t.Fatal("a result missing one query word is not trustworthy")
	}
}
