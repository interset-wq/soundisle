package api

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
)

func TestCoverTokenIsReadOnly(t *testing.T) {
	service, err := NewService(t.TempDir(), "main-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status := func(path, token string) int {
		t.Helper()
		req, err := http.NewRequest(http.MethodGet, server.URL+path, nil)
		if err != nil {
			t.Fatal(err)
		}
		if token != "" {
			req.Header.Set("X-Music-Token", token)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		return resp.StatusCode
	}

	cover := "/api/v1/cover?url=" + url.QueryEscape("http://127.0.0.1:1/cover.jpg")
	if code := status(cover, service.CoverToken); code == http.StatusUnauthorized {
		t.Fatalf("cover token rejected on cover endpoint: %d", code)
	}
	if code := status("/api/v1/settings", service.CoverToken); code != http.StatusUnauthorized {
		t.Fatalf("cover token accessed settings: %d", code)
	}
	if code := status("/api/v1/settings", "main-token"); code != http.StatusOK {
		t.Fatalf("main token rejected on settings: %d", code)
	}
	if code := status("/api/v1/cover/token", service.CoverToken); code != http.StatusUnauthorized {
		t.Fatalf("cover token minted another token: %d", code)
	}
	if code := status("/api/v1/cover/token", "main-token"); code != http.StatusOK {
		t.Fatalf("main token rejected on cover token endpoint: %d", code)
	}
}
