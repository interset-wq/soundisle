package api

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestRatingStoreClampsAndClears(t *testing.T) {
	dir := t.TempDir()
	store := NewRatingStore(dir)
	key := "qq\x00a1"
	if err := store.Set(key, 4); err != nil {
		t.Fatal(err)
	}
	if got := store.All()[key]; got != 4 {
		t.Fatalf("rating = %d", got)
	}
	// 超范围应被夹到 1–5，而不是拒绝写入
	if err := store.Set(key, 9); err != nil {
		t.Fatal(err)
	}
	if got := store.All()[key]; got != ratingMax {
		t.Fatalf("clamped rating = %d", got)
	}
	// 0 表示取消评分，不应留下 0 值条目
	if err := store.Set(key, 0); err != nil {
		t.Fatal(err)
	}
	if _, ok := store.All()[key]; ok {
		t.Fatal("cleared rating still stored")
	}
}

func TestRatingStorePersists(t *testing.T) {
	dir := t.TempDir()
	key := "local\x00local:D:\\Music\\a.flac"
	if err := NewRatingStore(dir).Set(key, 5); err != nil {
		t.Fatal(err)
	}
	// 重启后（新的 store 实例）应读回同一条评分
	reloaded := NewRatingStore(dir)
	if got := reloaded.All()[key]; got != 5 {
		t.Fatalf("reloaded rating = %d", got)
	}
}

func TestRatingsHTTP(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	body, _ := json.Marshal(map[string]any{"key": "qq\x00a1", "rating": 3})
	req, err := http.NewRequest(http.MethodPut, server.URL+"/api/ratings", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("X-Music-Token", "test-token")
	req.Header.Set("Content-Type", "application/json")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("PUT /api/ratings = %d", resp.StatusCode)
	}

	for _, path := range []string{"/api/ratings", "/api/v1/ratings"} {
		req, err := http.NewRequest(http.MethodGet, server.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("X-Music-Token", "test-token")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		var payload struct {
			Ratings map[string]int `json:"ratings"`
		}
		err = json.NewDecoder(resp.Body).Decode(&payload)
		resp.Body.Close()
		if err != nil {
			t.Fatal(err)
		}
		if payload.Ratings["qq\x00a1"] != 3 {
			t.Fatalf("%s ratings = %v", path, payload.Ratings)
		}
	}
}