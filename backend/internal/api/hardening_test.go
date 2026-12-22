package api

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func hardeningRequest(t *testing.T, server *httptest.Server, method, path string) (int, http.Header, map[string]any) {
	t.Helper()
	req, err := http.NewRequest(method, server.URL+path, nil)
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
	var body map[string]any
	if err := json.Unmarshal(raw, &body); err != nil {
		t.Fatalf("%s %s non-JSON %d: %s", method, path, resp.StatusCode, raw)
	}
	return resp.StatusCode, resp.Header, body
}

func TestRawHTTPStructuredErrorEnvelope(t *testing.T) {
	service := actionTestService(t)
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	for _, path := range []string{"/api/v1/playlist"} {
		status, _, body := hardeningRequest(t, server, http.MethodGet, path)
		if status != http.StatusBadRequest {
			t.Fatalf("%s status = %d body=%v", path, status, body)
		}
		message, ok := body["error"].(string)
		if !ok || !strings.Contains(message, "required") {
			t.Fatalf("%s error text lost: %v", path, body)
		}
		if body["code"] != "invalid_arguments" || body["hint"] == "" || body["nextAction"] == "" {
			t.Fatalf("%s additive structured fields missing: %v", path, body)
		}
	}

	// Upstream failures keep readable error text and gain stable codes/hints.
	service.providerHook = func(source string) (*provider, error) {
		return nil, io.ErrUnexpectedEOF
	}
	status, _, body := hardeningRequest(t, server, http.MethodGet, "/api/v1/playlist?source=qq&id=x")
	if status != http.StatusBadGateway {
		t.Fatalf("upstream error status = %d body=%v", status, body)
	}
	if body["error"] == "" || body["code"] != "upstream_error" || body["hint"] == "" {
		t.Fatalf("upstream structured error = %v", body)
	}
}

func TestUnversionedAPIAliasRetired(t *testing.T) {
	service := actionTestService(t)
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	status, headers, body := hardeningRequest(t, server, http.MethodGet, "/api/health")
	if status != http.StatusNotFound || body["code"] != "not_found" || body["nextAction"] != "use_versioned_api" {
		t.Fatalf("retired /api/health = %d %v", status, body)
	}
	if headers.Get("Deprecation") != "" {
		t.Fatalf("retired alias should not emit 1.x deprecation headers: %v", headers)
	}

	status, headers, body = hardeningRequest(t, server, http.MethodGet, "/api/v1/health")
	if status != http.StatusOK || body["ok"] != true {
		t.Fatalf("versioned health = %d %v", status, body)
	}
	if headers.Get("Deprecation") != "" {
		t.Fatalf("versioned /api/v1 should not be deprecated: %v", headers)
	}
}
