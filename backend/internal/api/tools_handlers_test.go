package api

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestToolRoutesRespondWithStableStatuses(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	do := func(method, path, body string) int {
		t.Helper()
		req, err := http.NewRequest(method, server.URL+path, strings.NewReader(body))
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
		return resp.StatusCode
	}

	cases := []struct {
		method, path, body string
		want               int
	}{
		{http.MethodGet, "/api/v1/tools/capabilities", "", http.StatusOK},
		{http.MethodGet, "/api/v1/tools/jobs", "", http.StatusOK},
		{http.MethodGet, "/api/v1/tools/repairs", "", http.StatusOK},
		{http.MethodPost, "/api/v1/tools/jobs", `{"kind":"convert","inputs":[]}`, http.StatusBadRequest},
		{http.MethodPost, "/api/v1/tools/inspect", `{}`, http.StatusBadRequest},
		{http.MethodPost, "/api/v1/tools/repair/preview", `{"paths":[]}`, http.StatusBadRequest},
		{http.MethodPost, "/api/v1/tools/repair/apply", `{"paths":[]}`, http.StatusBadRequest},
		{http.MethodPost, "/api/v1/tools/repairs/missing/rollback", "", http.StatusNotFound},
		{http.MethodPost, "/api/v1/tools/jobs/missing/cancel", "", http.StatusConflict},
		{http.MethodDelete, "/api/v1/tools/jobs/missing", "", http.StatusNotFound},
	}
	for _, tc := range cases {
		if got := do(tc.method, tc.path, tc.body); got != tc.want {
			t.Errorf("%s %s = %d, want %d", tc.method, tc.path, got, tc.want)
		}
	}
	if got := do(http.MethodGet, "/api/v1/tools/capabilities", ""); got != http.StatusOK {
		t.Fatalf("capabilities = %d", got)
	}
}
