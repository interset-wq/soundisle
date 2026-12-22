package api

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func TestCapabilityRegistryMatchesPinnedProviders(t *testing.T) {
	infos := SourceInfos()
	if len(infos) != 13 {
		t.Fatalf("source count = %d, want 13", len(infos))
	}
	byID := map[string]SourceInfo{}
	for _, info := range infos {
		byID[info.ID] = info
		p, err := newProvider(info.ID, "")
		if err != nil {
			t.Fatalf("newProvider(%s): %v", info.ID, err)
		}
		if info.SearchSong != (p.search != nil) ||
			info.SearchPlaylist != (p.searchList != nil) ||
			info.SearchAlbum != (p.searchAlbum != nil) ||
			info.Playlist != (p.listSongs != nil) ||
			info.Album != (p.albumSongs != nil) ||
			info.TopLists != (p.topLists != nil) ||
			info.TopListSongs != (p.topListSongs != nil) ||
			info.TopList != (p.topLists != nil && p.topListSongs != nil) ||
			info.HotSongs != (p.hotSongs != nil) ||
			info.Categories != (p.categories != nil) ||
			info.CategoryLists != (p.catPlaylists != nil) ||
			info.Category != (p.categories != nil && p.catPlaylists != nil) ||
			info.Recommend != (p.recommend != nil) ||
			info.UserPlaylist != (p.userPlaylists != nil) ||
			info.Lyrics != (p.lyric != nil) ||
			info.QualityTiers != (p.availableQualities != nil) ||
			info.ParseLink != sourceSupportsLinkParse(p.instance) {
			t.Fatalf("capability drift for %s: %+v", info.ID, info)
		}
		if info.Search != info.SearchSong {
			t.Fatalf("legacy search flag inconsistent for %s", info.ID)
		}
	}
	// Pinned music-lib provider matrix expectations.
	for _, id := range []string{"qianqian", "joox", "jamendo", "fivesing", "bilibili"} {
		if byID[id].TopList || byID[id].HotSongs {
			t.Fatalf("%s should not advertise toplists/hot songs: %+v", id, byID[id])
		}
		if Supports(id, FeatureTopLists) || Supports(id, FeatureHotSongs) {
			t.Fatalf("%s supports(toplists/hot) mismatch", id)
		}
	}
	for _, id := range []string{"fivesing", "jamendo", "bilibili"} {
		if byID[id].Category {
			t.Fatalf("%s should not advertise categories", id)
		}
	}
	if byID["fivesing"].Album || byID["fivesing"].SearchAlbum || Supports("fivesing", FeatureAlbum) {
		t.Fatalf("fivesing should not advertise album support: %+v", byID["fivesing"])
	}
	if byID["bilibili"].Album || byID["bilibili"].SearchAlbum || byID["bilibili"].Recommend {
		t.Fatalf("bilibili should not advertise album/recommend: %+v", byID["bilibili"])
	}
	if byID["joox"].TopList || byID["joox"].Recommend || byID["joox"].UserPlaylist {
		t.Fatalf("joox capability matrix wrong: %+v", byID["joox"])
	}
	for _, id := range []string{"netease", "qq", "kugou", "bilibili"} {
		if !byID[id].QRLogin || !Supports(id, FeatureQRLogin) {
			t.Fatalf("%s should advertise QR login", id)
		}
	}
	if Supports("apple", FeatureQRLogin) || Supports("jamendo", FeatureQRLogin) || Supports("jamendo", FeatureLogin) {
		t.Fatal("non-login sources must not advertise login")
	}
	for _, id := range []string{"apple", "spotify"} {
		info := byID[id]
		if !info.PreviewOnly || !info.NeedsConfig || info.QualitySummary != "preview_only" || len(info.Caveats) == 0 {
			t.Fatalf("preview-only source %s = %+v", id, info)
		}
		if !strings.Contains(strings.Join(info.Caveats, " "), "试听") {
			t.Fatalf("%s caveat should explain preview-only: %v", id, info.Caveats)
		}
	}
	// Matrix helper matches Supports for every source/feature combination.
	matrix := SourceCapabilityMatrix()
	for _, info := range infos {
		for _, feature := range allCapabilityFeatures {
			if matrix[info.ID][feature] != Supports(info.ID, feature) {
				t.Fatalf("matrix mismatch %s/%s", info.ID, feature)
			}
		}
	}
	if Supports("unknown", FeatureSearchSong) {
		t.Fatal("unknown source must not be supported")
	}
}

func TestPreviewOnlyQualityReportStaysHonest(t *testing.T) {
	service := actionTestService(t)
	service.providerHook = func(source string) (*provider, error) {
		return &provider{id: source, name: "Apple Music"}, nil
	}
	report := service.buildQualityReport("apple", false)
	if report.Status != "preview_only" || !report.PreviewOnly || !strings.Contains(report.Hint, "预览") && !strings.Contains(report.Hint, "preview") {
		t.Fatalf("apple quality report = %+v", report)
	}
}

func apiGetJSON(t *testing.T, server *httptest.Server, path string) (int, map[string]any) {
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
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("%s non-JSON %d: %s", path, resp.StatusCode, raw)
	}
	return resp.StatusCode, out
}

func TestCapabilityGatingAndBatchSkip(t *testing.T) {
	service := actionTestService(t)
	calls := map[string]int{}
	service.providerHook = func(source string) (*provider, error) {
		calls[source]++
		p := &provider{id: source, name: source}
		switch source {
		case "netease":
			p.searchAlbum = func(query string) ([]model.Playlist, error) {
				return []model.Playlist{{ID: "al_1", Name: "Album", Source: source}}, nil
			}
			p.topLists = func() ([]model.TopList, error) {
				return []model.TopList{{ID: "top_1", Name: "Top", Source: source}}, nil
			}
			p.topListSongs = func(id string) ([]model.Song, error) {
				return []model.Song{{ID: "s1", Source: source, Name: "Song"}}, nil
			}
			p.categories = func() ([]model.PlaylistCategory, error) {
				return []model.PlaylistCategory{{ID: "c1", Name: "Cat"}}, nil
			}
			p.catPlaylists = func(id string, page, limit int) ([]model.Playlist, error) {
				return []model.Playlist{{ID: "pl_1", Name: "List"}}, nil
			}
			p.recommend = func() ([]model.Playlist, error) {
				return []model.Playlist{{ID: "r1", Name: "Rec"}}, nil
			}
			p.userPlaylists = func(page, limit int) ([]model.Playlist, error) {
				return []model.Playlist{{ID: "u1", Name: "Mine"}}, nil
			}
			p.hotSongs = func(limit int) ([]model.Song, error) {
				return []model.Song{{ID: "h1", Source: source, Name: "Hot"}}, nil
			}
		}
		return p, nil
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	// Single-feature endpoints return structured unsupported_feature errors
	// without calling the provider.
	unsupported := []string{
		"/api/v1/toplist?source=qianqian&id=top",
		"/api/v1/hot?source=fivesing",
		"/api/v1/category?source=jamendo&id=c1",
		"/api/v1/album?source=bilibili&id=al",
		"/api/v1/recommend?source=joox",
		"/api/v1/user_playlists?source=jamendo",
	}
	for _, path := range unsupported {
		status, out := apiGetJSON(t, server, path)
		if status != http.StatusUnprocessableEntity {
			t.Fatalf("%s status = %d body = %v", path, status, out)
		}
		errBody, _ := out["error"].(map[string]any)
		if errBody["code"] != "unsupported_feature" || errBody["hint"] == "" || errBody["nextAction"] == "" {
			t.Fatalf("%s error = %v", path, out)
		}
		alts, _ := errBody["alternatives"].([]any)
		if len(alts) == 0 {
			t.Fatalf("%s missing alternatives: %v", path, out)
		}
	}
	if calls["qianqian"] != 0 || calls["fivesing"] != 0 || calls["jamendo"] != 0 || calls["bilibili"] != 0 || calls["joox"] != 0 {
		t.Fatalf("unsupported source was queried: %v", calls)
	}
	req, err := http.NewRequest(http.MethodPost, server.URL+"/api/v1/login/jamendo/create", nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Music-Token", "test-token")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	rawLogin, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusUnprocessableEntity {
		t.Fatalf("login unsupported status = %d body=%s", resp.StatusCode, rawLogin)
	}
	var loginOut map[string]any
	if err := json.Unmarshal(rawLogin, &loginOut); err != nil {
		t.Fatal(err)
	}
	errBody := loginOut["error"].(map[string]any)
	if errBody["code"] != "unsupported_feature" || errBody["feature"] != FeatureQRLogin {
		t.Fatalf("login unsupported = %v", loginOut)
	}

	// Typed search skips unsupported sources and never queries them.
	status, out := apiGetJSON(t, server, "/api/v1/search?"+url.Values{
		"q": {"x"}, "type": {"album"}, "sources": {"netease,fivesing"},
	}.Encode())
	if status != http.StatusOK {
		t.Fatalf("typed search status = %d", status)
	}
	groups := out["groups"].([]any)
	if len(groups) != 2 {
		t.Fatalf("typed search groups = %v", groups)
	}
	first := groups[0].(map[string]any)
	second := groups[1].(map[string]any)
	if first["source"] != "netease" || first["skipped"] == true || len(first["playlists"].([]any)) != 1 {
		t.Fatalf("netease album search = %v", first)
	}
	if second["source"] != "fivesing" || second["skipped"] != true || second["skipReason"] == "" || second["error"] != nil {
		t.Fatalf("fivesing album search should be skipped cleanly: %v", second)
	}
	if calls["fivesing"] != 0 || calls["netease"] != 1 {
		t.Fatalf("typed search calls = %v", calls)
	}

	// Batch discovery endpoints skip unsupported sources and report skipped.
	status, out = apiGetJSON(t, server, "/api/v1/toplists?sources=netease,qianqian")
	if status != http.StatusOK {
		t.Fatalf("toplists status = %d", status)
	}
	groups = out["groups"].([]any)
	if len(groups) != 2 || groups[1].(map[string]any)["skipped"] != true || groups[1].(map[string]any)["error"] != nil {
		t.Fatalf("toplists groups = %v", groups)
	}
	if len(groups[0].(map[string]any)["lists"].([]any)) != 1 {
		t.Fatalf("netease toplists = %v", groups[0])
	}
	status, out = apiGetJSON(t, server, "/api/v1/categories?sources=netease,jamendo")
	if status != http.StatusOK || out["groups"].([]any)[1].(map[string]any)["skipped"] != true {
		t.Fatalf("categories batch = %d %v", status, out)
	}
	status, out = apiGetJSON(t, server, "/api/v1/recommend?sources=netease,jamendo")
	if status != http.StatusOK || out["groups"].([]any)[1].(map[string]any)["skipped"] != true {
		t.Fatalf("recommend batch = %d %v", status, out)
	}
	status, out = apiGetJSON(t, server, "/api/v1/hot?sources=netease,qianqian")
	if status != http.StatusOK || out["groups"].([]any)[1].(map[string]any)["skipped"] != true {
		t.Fatalf("hot batch = %d %v", status, out)
	}
	status, out = apiGetJSON(t, server, "/api/v1/user_playlists?sources=netease,jamendo")
	if status != http.StatusOK || out["groups"].([]any)[1].(map[string]any)["skipped"] != true {
		t.Fatalf("user playlists batch = %d %v", status, out)
	}
	if calls["qianqian"] != 0 || calls["jamendo"] != 0 {
		t.Fatalf("batch endpoints queried unsupported sources: %v", calls)
	}
}

func TestSourceCapabilitiesAndRuntimeStatus(t *testing.T) {
	service := actionTestService(t)
	hookCalls := 0
	service.providerHook = func(source string) (*provider, error) {
		hookCalls++
		return &provider{
			id: source, name: "QQ 音乐",
			search: func(query string) ([]model.Song, error) {
				if query == "limit" {
					return nil, errors.New("429 rate limit exceeded")
				}
				return []model.Song{{ID: "1", Source: source, Name: "one"}}, nil
			},
			availableQualities: func() ([]model.AudioQualityOption, error) {
				return []model.AudioQualityOption{{Value: model.AudioQualityHigh, Label: "High", Format: "mp3", Bitrate: 320}}, nil
			},
		}, nil
	}
	service.Qualities = NewQualityCatalog(service.provider)
	service.Streams.SetQualityCatalog(service.Qualities)
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status, out := apiGetJSON(t, server, "/api/v1/sources")
	if status != http.StatusOK {
		t.Fatalf("sources status = %d", status)
	}
	caps := out["capabilities"].(map[string]any)
	if caps["qianqian"].(map[string]any)[FeatureTopLists] != false ||
		caps["netease"].(map[string]any)[FeatureTopLists] != true ||
		caps["apple"].(map[string]any)[FeatureQualityTiers] != true {
		t.Fatalf("sources capabilities matrix = %v", caps)
	}
	sources := out["sources"].([]any)
	var apple map[string]any
	for _, raw := range sources {
		info := raw.(map[string]any)
		if info["id"] == "apple" {
			apple = info
		}
	}
	if apple["previewOnly"] != true || apple["needsConfig"] != true || apple["qualitySummary"] != "preview_only" {
		t.Fatalf("apple source info = %v", apple)
	}

	// Runtime status separates optional/required credentials and preview-only.
	status, out = apiGetJSON(t, server, "/api/v1/sources/status?source=apple,qq")
	if status != http.StatusOK {
		t.Fatalf("status = %d", status)
	}
	statuses := out["sources"].([]any)
	bySource := map[string]map[string]any{}
	for _, raw := range statuses {
		row := raw.(map[string]any)
		bySource[row["source"].(string)] = row
	}
	if bySource["apple"]["previewOnly"] != true || bySource["apple"]["needsConfig"] != true ||
		bySource["apple"]["status"] != "preview_only" {
		t.Fatalf("apple runtime status = %v", bySource["apple"])
	}
	if bySource["qq"]["needsLogin"] != true || bySource["qq"]["status"] != "needs_login" ||
		bySource["qq"]["cookieConfigured"] != false {
		t.Fatalf("qq runtime status before cookie = %v", bySource["qq"])
	}
	want, _ := url.ParseQuery("source=qq")
	_ = want

	// Transient network/rate-limit failures are reported, but never flip static
	// capability flags.
	service.recordSourceSuccess("qq")
	service.recordSourceError("qq", errors.New("429 rate limit exceeded"))
	_, out = apiGetJSON(t, server, "/api/v1/sources/status?source=qq")
	row := out["sources"].([]any)[0].(map[string]any)
	if row["status"] != "degraded" || row["lastErrorKind"] != "rate_limit" || row["lastError"] == "" {
		t.Fatalf("degraded status = %v", row)
	}
	if row["capabilities"].(map[string]any)[FeatureSearchSong] != true {
		t.Fatalf("transient failure flipped capability flags: %v", row)
	}
	service.recordSourceSuccess("qq")
	if err := service.Store.SetCookie("qq", "cookie=1"); err != nil {
		t.Fatal(err)
	}
	_, out = apiGetJSON(t, server, "/api/v1/sources/status?source=qq&probe=1")
	row = out["sources"].([]any)[0].(map[string]any)
	if row["cookieConfigured"] != true || row["needsLogin"] != false || row["status"] != "ready" {
		t.Fatalf("qq status after cookie = %v", row)
	}
	quality, _ := row["quality"].(map[string]any)
	if quality == nil || quality["source"] != "qq" || row["probedAt"] == nil {
		t.Fatalf("probe quality missing: %v", row)
	}
	if hookCalls == 0 {
		t.Fatal("probe did not use provider facade")
	}
}
