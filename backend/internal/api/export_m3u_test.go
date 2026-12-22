package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/guohuiyuan/music-lib/model"
)

func TestBuildM3UKeepsOrderAndSkipsEmptyPaths(t *testing.T) {
	songs := []model.Song{
		{Name: "晴天", Artist: "周杰伦", Duration: 269, Link: `D:\Music\jay.mp3`, Source: "local"},
		{Name: "没有路径", Artist: "谁"},
		{Name: "Lemon", Artist: "米津玄師", Duration: 255, Link: `D:\Music\lemon.flac`},
	}
	content, written := buildM3U(songs)
	if written != 2 {
		t.Fatalf("written = %d", written)
	}
	lines := strings.Split(strings.TrimSpace(content), "\n")
	want := []string{
		"#EXTM3U",
		"#EXTINF:269,周杰伦 - 晴天",
		`D:\Music\jay.mp3`,
		"#EXTINF:255,米津玄師 - Lemon",
		`D:\Music\lemon.flac`,
	}
	if len(lines) != len(want) {
		t.Fatalf("lines = %q", lines)
	}
	for i := range want {
		if lines[i] != want[i] {
			t.Fatalf("line %d = %q, want %q", i, lines[i], want[i])
		}
	}
}

func TestM3UFilenameSanitizes(t *testing.T) {
	cases := map[string]string{
		"我的歌单":             "我的歌单",
		`a/b:c*d?"e"<f>|g`: "a-b-c-d--e--f--g",
		"   ":              "声屿导出",
	}
	for input, want := range cases {
		if got := m3uFilename(input); got != want {
			t.Fatalf("m3uFilename(%q) = %q, want %q", input, got, want)
		}
	}
}

func TestExportM3UHTTP(t *testing.T) {
	dir := t.TempDir()
	service, err := NewService(dir, "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	body, _ := json.Marshal(map[string]any{
		"name": "测试/歌单",
		"songs": []model.Song{
			{Name: "A", Artist: "X", Duration: 10, Link: `D:\a.mp3`, Source: "local"},
		},
	})
	req, err := http.NewRequest(http.MethodPost, server.URL+"/api/v1/export/m3u", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Music-Token", "test-token")
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status = %d", resp.StatusCode)
	}
	var payload struct {
		Path    string `json:"path"`
		Written int    `json:"written"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&payload); err != nil {
		t.Fatal(err)
	}
	if payload.Written != 1 {
		t.Fatalf("written = %d", payload.Written)
	}
	want := filepath.Join(dir, "exports", "测试-歌单.m3u8")
	if payload.Path != want {
		t.Fatalf("path = %q, want %q", payload.Path, want)
	}
	raw, err := os.ReadFile(want)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), "#EXTINF:10,X - A") {
		t.Fatalf("content = %q", raw)
	}

	// 空列表应被拒绝，而不是写一个只有表头的文件
	empty, _ := json.Marshal(map[string]any{"name": "空", "songs": []model.Song{}})
	req, _ = http.NewRequest(http.MethodPost, server.URL+"/api/v1/export/m3u", bytes.NewReader(empty))
	req.Header.Set("X-Music-Token", "test-token")
	resp2, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp2.Body.Close()
	if resp2.StatusCode != http.StatusBadRequest {
		t.Fatalf("empty export status = %d", resp2.StatusCode)
	}
}
