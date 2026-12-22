package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

const searchFidelityFixture = `{
  "query": "周杰伦 晴天",
  "type": "song",
  "groups": [
    {
      "source": "qq",
      "name": "QQ 音乐",
      "tookMs": 42,
      "songs": [
        {
          "id": "row-1",
          "name": "晴天",
          "artist": "周杰伦",
          "album": "叶惠美",
          "album_id": "album-1",
          "duration": 269,
          "size": 12345678,
          "bitrate": 320,
          "source": "qq",
          "url": "https://example.com/2.flac",
          "ext": "flac",
          "cover": "https://example.com/2.jpg",
          "link": "https://y.qq.com/song/2",
          "extra": {"provider_only": "second", "preview_only": "true", "custom": "7"},
          "is_invalid": true,
          "is_vip": true
        }
      ]
    },
    {
      "source": "bilibili",
      "name": "哔哩哔哩",
      "tookMs": 55,
      "songs": [
        {
          "id": "BV1|1",
          "name": "<em class=\"keyword\">晴天</em> &amp; 现场版",
          "artist": "某个UP主",
          "album": "BV1",
          "album_id": "",
          "duration": 0,
          "size": 0,
          "bitrate": 0,
          "source": "bilibili",
          "url": "",
          "ext": "",
          "cover": "",
          "link": "",
          "extra": {
            "bvid": "BV1",
            "cid": "1",
            "needs_metadata": "true",
            "display_name": "晴天 & 现场版",
            "display_artist": "某个UP主",
            "raw_title": "晴天 & 现场版"
          }
        }
      ]
    },
    {
      "source": "kugou",
      "name": "酷狗音乐",
      "tookMs": 12,
      "error": "timeout"
    }
  ],
  "results": [
    {
      "id": "row-1",
      "name": "晴天",
      "artist": "周杰伦",
      "album": "",
      "album_id": "",
      "duration": 0,
      "size": 0,
      "bitrate": 0,
      "source": "qq",
      "url": "",
      "ext": "",
      "cover": "",
      "link": "",
      "extra": {"provider_only": "second", "preview_only": "true", "preview": "true"}
    }
  ],
  "total": 2,
  "tookMs": 90
}`

func TestCLISearchPreservesRawGroupsAndDerivedResults(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/search" {
			t.Fatalf("unexpected path %s", r.URL.Path)
		}
		if got := r.URL.Query().Get("limit"); got != "2" {
			t.Errorf("limit = %q, want 2", got)
		}
		_, _ = w.Write([]byte(searchFidelityFixture))
	}))
	defer server.Close()

	api := newAPI(&Client{BaseURL: server.URL, Token: "token"})
	resp, err := api.Search(context.Background(), "周杰伦 晴天", []string{"qq", "bilibili", "kugou"}, "song", 2, "")
	if err != nil {
		t.Fatalf("search: %v", err)
	}
	encoded, err := json.Marshal(resp)
	if err != nil {
		t.Fatalf("marshal: %v", err)
	}
	var got, want any
	if err := json.Unmarshal(encoded, &got); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(searchFidelityFixture), &want); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("CLI search roundtrip lost fields:\n got %#v\nwant %#v", got, want)
	}
	if len(resp.Groups) != 3 {
		t.Fatalf("groups = %d, want 3 including partial-source error", len(resp.Groups))
	}
	if resp.Groups[0].Songs[0].IsInvalid != true || resp.Groups[0].Songs[0].IsVIP != true {
		t.Fatalf("flags dropped: %#v", resp.Groups[0].Songs[0])
	}
	if resp.Groups[0].Songs[0].Extra["custom"] != "7" {
		t.Fatalf("extra field dropped: %#v", resp.Groups[0].Songs[0].Extra)
	}
}

func TestMCPSearchJSONPreservesRawProviderFields(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/actions/find" {
			t.Fatalf("unexpected path %s", r.URL.Path)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"summary": map[string]any{"queries": 1, "failed": 0},
			"items": []map[string]any{{
				"query": "周杰伦 晴天", "status": "resolved",
				"result": json.RawMessage(searchFidelityFixture),
			}},
		})
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	mcp := &mcpServer{api: newAPI(client), client: client}
	out, err := mcp.callTool(context.Background(), "find", map[string]any{
		"query": "周杰伦 晴天", "sources": []any{"qq", "bilibili", "kugou"},
	})
	if err != nil {
		t.Fatalf("mcp search: %v", err)
	}
	encoded, err := json.Marshal(out)
	if err != nil {
		t.Fatal(err)
	}
	var got, want any
	if err := json.Unmarshal(encoded, &got); err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(searchFidelityFixture), &want); err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("MCP search JSON lost fields:\n got %#v\nwant %#v", got, want)
	}
}

func TestFormatSongUsesAdditiveDisplayFieldsAndSourcePreviewRules(t *testing.T) {
	bili := model.Song{
		Name: "<em>晴天</em>", Artist: "某个UP主", Source: "bilibili",
		Extra: map[string]string{
			"needs_metadata": "true", "display_name": "晴天",
			"display_artist": "某个UP主", "preview_only": "true",
		},
	}
	line := formatSong(1, bili)
	if !strings.Contains(line, "某个UP主 - 晴天") {
		t.Fatalf("bilibili display line = %q", line)
	}
	if strings.Contains(line, "试听") {
		t.Fatalf("bilibili must never be marked preview: %q", line)
	}
	apple := model.Song{Name: "晴天", Artist: "周杰伦", Source: "apple"}
	if got := formatSong(1, apple); !strings.Contains(got, "试听") {
		t.Fatalf("apple preview line = %q", got)
	}
}
