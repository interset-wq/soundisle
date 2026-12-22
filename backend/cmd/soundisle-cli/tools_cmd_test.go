package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func TestParseClockMs(t *testing.T) {
	valid := map[string]int{
		"0":         0,
		"12.5":      12500,
		"0:30":      30000,
		"01:02.250": 62250,
		"1:05.001":  65001,
	}
	for input, want := range valid {
		got, ok := parseClockMs(input)
		if !ok || got != want {
			t.Errorf("parseClockMs(%q) = %d, %v; want %d", input, got, ok, want)
		}
	}
	for _, input := range []string{"", "-1", "1:xx", "1:2:3", "abc"} {
		if _, ok := parseClockMs(input); ok {
			t.Errorf("parseClockMs(%q) should fail", input)
		}
	}
}

func writeTestWAV(t *testing.T, path string) {
	t.Helper()
	const sampleRate = 8000
	const seconds = 1
	numSamples := sampleRate * seconds
	dataSize := numSamples * 2
	buf := &bytes.Buffer{}
	buf.WriteString("RIFF")
	_ = binary.Write(buf, binary.LittleEndian, uint32(36+dataSize))
	buf.WriteString("WAVE")
	buf.WriteString("fmt ")
	_ = binary.Write(buf, binary.LittleEndian, uint32(16))
	_ = binary.Write(buf, binary.LittleEndian, uint16(1))
	_ = binary.Write(buf, binary.LittleEndian, uint16(1))
	_ = binary.Write(buf, binary.LittleEndian, uint32(sampleRate))
	_ = binary.Write(buf, binary.LittleEndian, uint32(sampleRate*2))
	_ = binary.Write(buf, binary.LittleEndian, uint16(2))
	_ = binary.Write(buf, binary.LittleEndian, uint16(16))
	buf.WriteString("data")
	_ = binary.Write(buf, binary.LittleEndian, uint32(dataSize))
	buf.Write(make([]byte, dataSize))
	if err := os.WriteFile(path, buf.Bytes(), 0o644); err != nil {
		t.Fatal(err)
	}
}

func newToolTestCore(t *testing.T) (*httptest.Server, string) {
	t.Helper()
	service, err := coreapi.NewService(t.TempDir(), "tool-token")
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(service.Handler())
	t.Cleanup(server.Close)
	return server, "tool-token"
}

func requireFFmpegCLI(t *testing.T) {
	t.Helper()
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
}

func TestMCPToolsConvertEndToEnd(t *testing.T) {
	requireFFmpegCLI(t)
	server, token := newToolTestCore(t)
	root := t.TempDir()
	input := filepath.Join(root, "tone.wav")
	writeTestWAV(t, input)
	outDir := filepath.Join(root, "out")

	client := &Client{BaseURL: server.URL, Token: token}
	srv := &mcpServer{api: newAPI(client), client: client}
	payload, err := srv.toolsTool(context.Background(), map[string]any{
		"action":         "convert",
		"inputs":         []any{input},
		"format":         "mp3",
		"outputDir":      outDir,
		"wait":           true,
		"timeoutSeconds": 60,
	})
	if err != nil {
		t.Fatalf("tools convert: %v", err)
	}
	result, ok := payload.(map[string]any)
	if !ok {
		t.Fatalf("payload = %#v", payload)
	}
	final, ok := result["final"].(ToolJobsResponse)
	if !ok || len(final.Jobs) != 1 {
		t.Fatalf("final = %#v", result["final"])
	}
	job := final.Jobs[0]
	if job.Status != coreapi.ToolStatusDone {
		t.Fatalf("job = %+v", job)
	}
	if filepath.Base(job.Output) != "tone.mp3" {
		t.Fatalf("output = %q", job.Output)
	}
	if _, err := os.Stat(job.Output); err != nil {
		t.Fatalf("output file missing: %v", err)
	}

	// jobs, cancel/retry shape and schema coverage through the same tool.
	caps, err := srv.toolsTool(context.Background(), map[string]any{"action": "capabilities"})
	if err != nil {
		t.Fatalf("capabilities: %v", err)
	}
	if !caps.(coreapi.ToolCapabilities).FFmpegAvailable {
		t.Fatalf("capabilities = %+v", caps)
	}
}

func TestToolsCLIConvertWaitAndCapabilities(t *testing.T) {
	requireFFmpegCLI(t)
	server, token := newToolTestCore(t)
	root := t.TempDir()
	input := filepath.Join(root, "clip.wav")
	writeTestWAV(t, input)
	outDir := filepath.Join(root, "out")

	code := run([]string{
		"--core", server.URL, "--token", token, "--json",
		"tools", "convert", input, "--format", "mp3", "--output-dir", outDir,
		"--wait", "--timeout", "60",
	})
	if code != 0 {
		t.Fatalf("tools convert exit = %d", code)
	}
	matches, err := filepath.Glob(filepath.Join(outDir, "clip*.mp3"))
	if err != nil || len(matches) != 1 {
		t.Fatalf("outputs = %v, %v", matches, err)
	}
	if code := run([]string{
		"--core", server.URL, "--token", token, "--json", "tools", "capabilities",
	}); code != 0 {
		t.Fatalf("tools capabilities exit = %d", code)
	}
	if code := run([]string{
		"--core", server.URL, "--token", token, "--json", "tools", "jobs",
	}); code != 0 {
		t.Fatalf("tools jobs exit = %d", code)
	}
}

func TestToolsCLITrimEndToEnd(t *testing.T) {
	requireFFmpegCLI(t)
	server, token := newToolTestCore(t)
	root := t.TempDir()
	input := filepath.Join(root, "clip.wav")
	writeTestWAV(t, input)
	outDir := filepath.Join(root, "out")

	code := run([]string{
		"--core", server.URL, "--token", token, "--json",
		"tools", "trim", input,
		"--start", "00:00.000", "--end", "00:00.500",
		"--fade-in", "0.1", "--fade-out", "0.1",
		"--output-dir", outDir, "--wait", "--timeout", "60",
	})
	if code != 0 {
		t.Fatalf("tools trim exit = %d", code)
	}
	output := filepath.Join(outDir, "clip - 剪辑.wav")
	if info, err := os.Stat(output); err != nil || info.Size() == 0 {
		t.Fatalf("trim output missing at %s: %v", output, err)
	}
	if _, err := os.Stat(input); err != nil {
		t.Fatalf("original input was removed: %v", err)
	}
}

func TestToolsCLITrimValidatesRange(t *testing.T) {
	server, token := newToolTestCore(t)
	code := run([]string{
		"--core", server.URL, "--token", token,
		"tools", "trim", "missing.wav",
	})
	if code == 0 {
		t.Fatal("trim without --start/--end must fail")
	}
	if strings.TrimSpace(token) == "" {
		t.Fatal("test token missing")
	}
}

func TestMCPToolsConvertOverJSONRPC(t *testing.T) {
	requireFFmpegCLI(t)
	server, token := newToolTestCore(t)
	root := t.TempDir()
	input := filepath.Join(root, "rpc-tone.wav")
	writeTestWAV(t, input)
	outDir := filepath.Join(root, "out")

	client := &Client{BaseURL: server.URL, Token: token}
	srv := &mcpServer{api: newAPI(client), client: client}
	callArgs, _ := json.Marshal(map[string]any{
		"name": "tools",
		"arguments": map[string]any{
			"action":         "convert",
			"inputs":         []string{input},
			"format":         "mp3",
			"outputDir":      outDir,
			"wait":           true,
			"timeoutSeconds": 60,
		},
	})
	lines := []string{
		`{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}`,
		`{"jsonrpc":"2.0","id":2,"method":"tools/list"}`,
		`{"jsonrpc":"2.0","id":3,"method":"tools/call","params":` + string(callArgs) + `}`,
	}
	var out strings.Builder
	if err := srv.serve(context.Background(), strings.NewReader(strings.Join(lines, "\n")), &out); err != nil {
		t.Fatalf("serve: %v", err)
	}
	responses := strings.Split(strings.TrimSpace(out.String()), "\n")
	if len(responses) != len(lines) {
		t.Fatalf("got %d responses, want %d:\n%s", len(responses), len(lines), out.String())
	}
	var toolList struct {
		Result struct {
			Tools []mcpTool `json:"tools"`
		} `json:"result"`
	}
	if err := json.Unmarshal([]byte(responses[1]), &toolList); err != nil {
		t.Fatalf("tools/list: %v", err)
	}
	found := false
	for _, tool := range toolList.Result.Tools {
		if tool.Name == "tools" {
			found = true
		}
	}
	if !found {
		t.Fatal("tools/list does not expose the tools tool")
	}
	var callResp struct {
		Result struct {
			Content []struct {
				Text string `json:"text"`
			} `json:"content"`
			IsError bool `json:"isError"`
		} `json:"result"`
		Error any `json:"error"`
	}
	if err := json.Unmarshal([]byte(responses[2]), &callResp); err != nil {
		t.Fatalf("tools/call response: %v", err)
	}
	if callResp.Error != nil || callResp.Result.IsError || len(callResp.Result.Content) == 0 {
		t.Fatalf("tools/call failed: %s", responses[2])
	}
	var payload struct {
		Queued coreapi.ToolEnqueueResult `json:"queued"`
		Final  ToolJobsResponse          `json:"final"`
	}
	if err := json.Unmarshal([]byte(callResp.Result.Content[0].Text), &payload); err != nil {
		t.Fatalf("tools/call payload: %v", err)
	}
	if len(payload.Final.Jobs) != 1 || payload.Final.Jobs[0].Status != coreapi.ToolStatusDone {
		t.Fatalf("final jobs = %+v (raw %s)", payload.Final.Jobs, responses[2])
	}
	if _, err := os.Stat(payload.Final.Jobs[0].Output); err != nil {
		t.Fatalf("converted file missing: %v", err)
	}
}

func TestMCPToolsRepairPreviewAndApplyShape(t *testing.T) {
	var calls []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls = append(calls, r.Method+" "+r.URL.Path)
		switch r.URL.Path {
		case "/api/v1/tools/repair/preview":
			var req coreapi.RepairRequest
			if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
				t.Errorf("decode preview: %v", err)
			}
			if len(req.Paths) != 1 || len(req.Ops) != 1 || req.Ops[0] != "rename" || req.Conflict != "number" {
				t.Errorf("preview request = %+v", req)
			}
			_ = json.NewEncoder(w).Encode(coreapi.RepairPlan{Pending: 2})
		case "/api/v1/tools/repair/apply":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"record": coreapi.ToolRepairRecord{ID: "rep_1", Ops: []string{"rename"}},
				"plan":   coreapi.RepairPlan{Pending: 2},
			})
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
			http.NotFound(w, r)
		}
	}))
	defer server.Close()

	client := &Client{BaseURL: server.URL, Token: "token"}
	srv := &mcpServer{api: newAPI(client), client: client}
	planPayload, err := srv.toolsTool(context.Background(), map[string]any{
		"action":   "repair_preview",
		"paths":    []any{"/music/a.mp3"},
		"ops":      []any{"rename"},
		"conflict": "number",
	})
	if err != nil {
		t.Fatalf("preview: %v", err)
	}
	if planPayload.(coreapi.RepairPlan).Pending != 2 {
		t.Fatalf("plan = %+v", planPayload)
	}
	applyPayload, err := srv.toolsTool(context.Background(), map[string]any{
		"action": "repair_apply",
		"paths":  []any{"/music/a.mp3"},
	})
	if err != nil {
		t.Fatalf("apply: %v", err)
	}
	record := applyPayload.(map[string]any)["record"].(coreapi.ToolRepairRecord)
	if record.ID != "rep_1" {
		t.Fatalf("record = %+v", record)
	}
	if strings.Join(calls, ",") != "POST /api/v1/tools/repair/preview,POST /api/v1/tools/repair/apply" {
		t.Fatalf("calls = %v", calls)
	}
}

func TestMCPToolsSchemaCoversActions(t *testing.T) {
	var found *mcpTool
	for _, tool := range mcpTools() {
		if tool.Name == "tools" {
			copy := tool
			found = &copy
		}
	}
	if found == nil {
		t.Fatal("tools tool is not exposed")
	}
	props := found.InputSchema["properties"].(map[string]any)
	action := props["action"].(map[string]any)
	enum := action["enum"].([]string)
	want := []string{
		"capabilities", "inspect", "jobs", "convert", "trim", "extract",
		"repair_preview", "repair_apply", "repairs", "repair_rollback",
		"cancel", "retry", "remove", "clear",
	}
	for _, name := range want {
		present := false
		for _, candidate := range enum {
			if candidate == name {
				present = true
				break
			}
		}
		if !present {
			t.Errorf("tools action enum missing %q", name)
		}
	}
}

func TestKnownEventTypesIncludesTools(t *testing.T) {
	for _, typ := range []string{"tools.queued", "tools.started", "tools.progress", "tools.done", "tools.failed", "tools.canceled"} {
		if err := validateEventTypes([]string{typ}); err != nil {
			t.Errorf("%s should be accepted: %v", typ, err)
		}
	}
	if err := validateEventTypes([]string{"tools"}); err != nil {
		t.Errorf("bare tools prefix should be accepted: %v", err)
	}
}
