package api

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"regexp"
	"strings"
	"testing"
)

func TestVersionedAPIAlias(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()

	call := func(path, token string) (*http.Response, []byte) {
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
		raw, err := io.ReadAll(resp.Body)
		if err != nil {
			t.Fatal(err)
		}
		return resp, raw
	}

	// Health is open and reports the stable prefix under both paths.
	for _, path := range []string{"/api/health", "/api/v1/health"} {
		resp, raw := call(path, "")
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s = %d, body %s", path, resp.StatusCode, raw)
		}
		var body map[string]any
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatalf("%s: %v", path, err)
		}
		if body["apiVersion"] != APIVersion || body["ok"] != true || body["version"] != Version {
			t.Fatalf("%s body = %v", path, body)
		}
	}

	// Version and the OpenAPI document are public.
	for _, path := range []string{"/api/version", "/api/v1/version"} {
		resp, raw := call(path, "")
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s = %d, body %s", path, resp.StatusCode, raw)
		}
		var body map[string]any
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Fatalf("%s: %v", path, err)
		}
		if body["apiVersion"] != APIVersion || body["version"] != Version {
			t.Fatalf("%s body = %v", path, body)
		}
	}
	for _, path := range []string{"/api/openapi.json", "/api/v1/openapi.json"} {
		resp, raw := call(path, "")
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s = %d, body %s", path, resp.StatusCode, raw)
		}
		var doc map[string]any
		if err := json.Unmarshal(raw, &doc); err != nil {
			t.Fatalf("%s is not JSON: %v", path, err)
		}
		if doc["openapi"] == nil {
			t.Fatalf("%s missing openapi field", path)
		}
		info, _ := doc["info"].(map[string]any)
		if info["version"] != Version {
			t.Fatalf("%s info.version = %v, want %s; run scripts/sync_version.sh", path, info["version"], Version)
		}
	}

	// The versioned alias keeps the same auth gate as the unversioned route.
	if resp, _ := call("/api/v1/sources", ""); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated /api/v1/sources = %d", resp.StatusCode)
	}
	versioned, versionedRaw := call("/api/v1/sources", "test-token")
	unversioned, unversionedRaw := call("/api/sources", "test-token")
	if versioned.StatusCode != http.StatusOK {
		t.Fatalf("/api/v1/sources = %d, body %s", versioned.StatusCode, versionedRaw)
	}
	if unversioned.StatusCode != http.StatusOK {
		t.Fatalf("/api/sources = %d, body %s", unversioned.StatusCode, unversionedRaw)
	}
	if strings.TrimSpace(string(versionedRaw)) != strings.TrimSpace(string(unversionedRaw)) {
		t.Fatalf("/api/v1/sources and /api/sources differ")
	}
}

func TestOpenAPIDocumentsToolsSurface(t *testing.T) {
	var doc struct {
		Paths      map[string]map[string]any `json:"paths"`
		Components struct {
			Schemas map[string]any `json:"schemas"`
		} `json:"components"`
	}
	if err := json.Unmarshal(openAPIDocument, &doc); err != nil {
		t.Fatalf("openapi.json: %v", err)
	}
	paths := map[string][]string{
		"/api/v1/tools/capabilities":          {"get"},
		"/api/v1/tools/inspect":               {"post"},
		"/api/v1/tools/jobs":                  {"get", "post"},
		"/api/v1/tools/jobs/clear":            {"post"},
		"/api/v1/tools/jobs/{id}":             {"delete"},
		"/api/v1/tools/jobs/{id}/{action}":    {"post"},
		"/api/v1/tools/repair/preview":        {"post"},
		"/api/v1/tools/repair/apply":          {"post"},
		"/api/v1/tools/repairs":               {"get"},
		"/api/v1/tools/repairs/{id}/rollback": {"post"},
		"/api/v1/actions/find":                {"post"},
		"/api/v1/actions/resolve":             {"post"},
		"/api/v1/actions/play":                {"post"},
		"/api/v1/actions/download":            {"post"},
		"/api/v1/actions/stream":              {"post"},
		"/api/v1/actions/import":              {"post"},
		"/api/v1/actions/library":             {"post"},
		"/api/v1/qualities":                   {"get"},
		"/api/v1/sources/status":              {"get"},
		"/api/v1/exports":                     {"get", "post"},
		"/api/v1/exports/preview":             {"post"},
		"/api/v1/exports/presets":             {"get", "post"},
		"/api/v1/exports/presets/{id}":        {"delete"},
		"/api/v1/exports/{id}":                {"get"},
		"/api/v1/exports/{id}/cancel":         {"post"},
		"/api/v1/exports/{id}/retry":          {"post"},
	}
	for path, methods := range paths {
		entry, ok := doc.Paths[path]
		if !ok {
			t.Errorf("openapi.json is missing %s", path)
			continue
		}
		for _, method := range methods {
			if _, ok := entry[method]; !ok {
				t.Errorf("openapi.json is missing %s %s", method, path)
			}
		}
	}
	for _, schema := range []string{
		"ToolCapabilities", "ToolJob", "ToolOptions", "ToolEnqueueRequest",
		"ToolEnqueueResult", "ToolMediaInfo", "RepairRequest", "RepairPlan",
		"ToolRepairRecord", "ActionSummary", "ActionItem", "ActionRequest",
		"ActionResponse", "StructuredActionError", "ResolutionReport",
		"SourceQualityTier", "SourceQualityReport", "QualityProfileInfo",
		"SourceInfo", "SourceCapabilityMatrix", "SourceStatus", "ActionSelector",
		"UnsupportedFeatureError",
		"ExportPreset", "ExportOptions", "ExportItem", "ExportSummary",
		"ExportJob", "ExportRequest",
	} {
		if _, ok := doc.Components.Schemas[schema]; !ok {
			t.Errorf("openapi.json is missing schema %s", schema)
		}
	}
}
func TestOpenAPICoversEveryRouteAndResponseShape(t *testing.T) {
	var doc struct {
		Paths      map[string]map[string]map[string]any `json:"paths"`
		Components struct {
			Schemas map[string]any `json:"schemas"`
		} `json:"components"`
	}
	if err := json.Unmarshal(openAPIDocument, &doc); err != nil {
		t.Fatalf("openapi.json: %v", err)
	}
	serverSource, err := os.ReadFile("server.go")
	if err != nil {
		t.Fatalf("read server.go: %v", err)
	}
	routePattern := regexp.MustCompile(`mux\.HandleFunc\("(GET|POST|PUT|PATCH|DELETE) /api/([^"]+)",`)
	matches := routePattern.FindAllStringSubmatch(string(serverSource), -1)
	if len(matches) < 90 {
		t.Fatalf("parsed only %d routes from server.go", len(matches))
	}
	for _, match := range matches {
		method := strings.ToLower(match[1])
		path := "/api/v1/" + match[2]
		entry, ok := doc.Paths[path]
		if !ok {
			t.Errorf("openapi.json missing route path %s", path)
			continue
		}
		operation, ok := entry[method]
		if !ok {
			t.Errorf("openapi.json missing %s %s", strings.ToUpper(method), path)
			continue
		}
		responses, _ := operation["responses"].(map[string]any)
		if len(responses) == 0 {
			t.Errorf("%s %s has no responses", strings.ToUpper(method), path)
		}
		for status, raw := range responses {
			response, ok := raw.(map[string]any)
			if !ok {
				t.Errorf("%s %s response %s is not an object", strings.ToUpper(method), path, status)
				continue
			}
			if strings.TrimSpace(fmt.Sprint(response["description"])) == "" {
				t.Errorf("%s %s response %s has no description", strings.ToUpper(method), path, status)
			}
			if content, ok := response["content"].(map[string]any); ok {
				for mediaType, rawContent := range content {
					body, _ := rawContent.(map[string]any)
					schema, ok := body["schema"].(map[string]any)
					if !ok || len(schema) == 0 {
						t.Errorf("%s %s response %s content %s has no schema", strings.ToUpper(method), path, status, mediaType)
					}
				}
			}
		}
	}
	// Every path in the document must be part of the stable v1 surface and
	// every JSON $ref must resolve to a declared component schema.
	var checkRefs func(any) int
	checkRefs = func(value any) int {
		count := 0
		switch node := value.(type) {
		case map[string]any:
			if ref, ok := node["$ref"].(string); ok {
				count++
				if !strings.HasPrefix(ref, "#/components/schemas/") {
					t.Errorf("unsupported ref %q", ref)
				} else if _, ok := doc.Components.Schemas[strings.TrimPrefix(ref, "#/components/schemas/")]; !ok {
					t.Errorf("unresolved ref %q", ref)
				}
			}
			for _, child := range node {
				count += checkRefs(child)
			}
		case []any:
			for _, child := range node {
				count += checkRefs(child)
			}
		}
		return count
	}
	for path, entry := range doc.Paths {
		if !strings.HasPrefix(path, "/api/v1/") {
			t.Errorf("openapi path %q is outside /api/v1", path)
		}
		for method, operation := range entry {
			responses, _ := operation["responses"].(map[string]any)
			if len(responses) == 0 {
				t.Errorf("%s %s has no responses", strings.ToUpper(method), path)
			}
		}
	}
	refs := checkRefs(doc.Paths) + checkRefs(doc.Components.Schemas)
	if refs == 0 {
		t.Fatal("openapi.json contains no schema references")
	}
	errSchema, _ := doc.Components.Schemas["Error"].(map[string]any)
	props, _ := errSchema["properties"].(map[string]any)
	for _, key := range []string{"error", "code", "hint", "nextAction"} {
		if _, ok := props[key]; !ok {
			t.Errorf("Error schema missing %s", key)
		}
	}
}
