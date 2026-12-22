package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/interset-wq/soundisle/backend/internal/corepath"
)

// Client talks to a soundisle core over its loopback HTTP API. It either
// reuses a core advertised by the discovery file or starts one itself.
type Client struct {
	BaseURL   string
	Token     string
	DataDir   string
	ManagedBy string

	cmd     *exec.Cmd
	started bool
}

// connectOptions controls how the CLI finds or starts a core.
type connectOptions struct {
	CoreURL string
	Token   string
	CoreBin string
	DataDir string
}

const coreBinaryName = "soundisle-core"

// hostCoreBinaryName adds the platform executable suffix (".exe" on Windows)
// so guesses next to the CLI and LookPath resolve the bundled sidecar.
func hostCoreBinaryName() string {
	if runtime.GOOS == "windows" {
		return coreBinaryName + ".exe"
	}
	return coreBinaryName
}

func connect(opts connectOptions) (*Client, error) {
	if opts.CoreURL != "" {
		c := &Client{BaseURL: strings.TrimRight(opts.CoreURL, "/"), Token: opts.Token, ManagedBy: "external"}
		if err := c.ping(); err != nil {
			return nil, fmt.Errorf("cannot reach %s: %w", c.BaseURL, err)
		}
		return c, nil
	}

	if d, err := corepath.ReadDiscovery(); err == nil {
		c := &Client{BaseURL: d.BaseURL, Token: d.Token, DataDir: d.DataDir, ManagedBy: d.ManagedBy}
		if err := c.ping(); err == nil {
			return c, nil
		}
		// Stale discovery file: fall through and start a fresh core.
	}

	c, err := startCore(opts)
	if err != nil {
		return nil, err
	}
	return c, nil
}

func startCore(opts connectOptions) (*Client, error) {
	bin, err := findCoreBinary(opts.CoreBin)
	if err != nil {
		return nil, err
	}
	dir := opts.DataDir
	if dir == "" {
		dir = corepath.CLIDataDir()
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	token := randomToken()
	// Pass the token through a 0600 file so it does not show up in ps output or
	// shell history. The file only needs to exist while the core starts.
	tokenFile, err := os.CreateTemp(dir, ".core-token-")
	if err != nil {
		return nil, err
	}
	tokenPath := tokenFile.Name()
	defer os.Remove(tokenPath)
	if _, err := tokenFile.WriteString(token); err != nil {
		tokenFile.Close()
		return nil, err
	}
	_ = tokenFile.Chmod(0o600)
	if err := tokenFile.Close(); err != nil {
		return nil, err
	}
	cmd := exec.Command(bin,
		"--addr", "127.0.0.1:0",
		"--token-file", tokenPath,
		"--data-dir", dir,
		"--json",
		"--managed-by", "cli",
	)
	// A core left running in the background must not inherit our stdout or
	// stderr: keeping the parent's pipes open would make a captured command
	// look like it never exited. Logs go to <data-dir>/core.log instead.
	logFile, err := os.OpenFile(filepath.Join(dir, "core.log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0o600)
	if err != nil {
		return nil, err
	}
	cmd.Stderr = logFile
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		logFile.Close()
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		logFile.Close()
		return nil, fmt.Errorf("start %s: %w", bin, err)
	}
	_ = logFile.Close()

	type line struct {
		raw []byte
		err error
	}
	lines := make(chan line, 1)
	go func() {
		reader := bufio.NewReader(stdout)
		raw, readErr := reader.ReadBytes('\n')
		lines <- line{raw: raw, err: readErr}
		// Drain remaining stdout so the child never blocks on a full pipe.
		_, _ = io.Copy(io.Discard, reader)
	}()

	var first line
	select {
	case first = <-lines:
	case <-time.After(30 * time.Second):
		_ = cmd.Process.Kill()
		return nil, errors.New("timed out waiting for the core to start")
	}
	if first.err != nil && len(bytes.TrimSpace(first.raw)) == 0 {
		_ = cmd.Process.Kill()
		return nil, fmt.Errorf("core exited before reporting its port: %w", first.err)
	}
	var info struct {
		BaseURL string `json:"baseUrl"`
		Token   string `json:"token"`
		DataDir string `json:"dataDir"`
	}
	if err := json.Unmarshal(bytes.TrimSpace(first.raw), &info); err != nil {
		_ = cmd.Process.Kill()
		return nil, fmt.Errorf("unexpected core output %q: %w", string(first.raw), err)
	}
	if info.BaseURL == "" {
		_ = cmd.Process.Kill()
		return nil, errors.New("core did not report a base URL")
	}
	c := &Client{
		BaseURL:   strings.TrimRight(info.BaseURL, "/"),
		Token:     firstNonEmpty(info.Token, token),
		DataDir:   firstNonEmpty(info.DataDir, dir),
		ManagedBy: "cli",
		cmd:       cmd,
		started:   true,
	}
	if err := c.ping(); err != nil {
		c.stop()
		return nil, fmt.Errorf("core started but is not reachable: %w", err)
	}
	return c, nil
}

func findCoreBinary(explicit string) (string, error) {
	name := hostCoreBinaryName()
	candidates := []string{}
	if explicit != "" {
		candidates = append(candidates, explicit)
	}
	if env := os.Getenv("SOUNDISLE_CORE_BIN"); env != "" {
		candidates = append(candidates, env)
	}
	if exe, err := os.Executable(); err == nil {
		dir := filepath.Dir(exe)
		candidates = append(candidates,
			filepath.Join(dir, name),
			filepath.Join(dir, "..", "..", name),
			filepath.Join(dir, "..", name),
		)
	}
	if path, err := exec.LookPath(name); err == nil {
		candidates = append(candidates, path)
	}
	for _, candidate := range candidates {
		if candidate == "" {
			continue
		}
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() && isExecutable(info) {
			abs, _ := filepath.Abs(candidate)
			return abs, nil
		}
	}
	return "", fmt.Errorf("%s not found; set --core or SOUNDISLE_CORE_BIN", name)
}

func isExecutable(info os.FileInfo) bool {
	// Windows has no execute permission bit; any regular file with a matching
	// name (.exe via hostCoreBinaryName) is runnable there.
	if runtime.GOOS == "windows" {
		return !info.IsDir()
	}
	return info.Mode()&0o111 != 0
}

// Close stops a core this process started when stop is true. Cores started by
// the desktop app (or by an earlier CLI call) are left untouched.
func (c *Client) Close(stop bool) {
	if c == nil || !c.started || !stop {
		return
	}
	c.stop()
}

func (c *Client) stop() {
	if c == nil || c.cmd == nil || c.cmd.Process == nil {
		return
	}
	_ = c.cmd.Process.Signal(os.Interrupt)
	done := make(chan struct{})
	go func() {
		_ = c.cmd.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		_ = c.cmd.Process.Kill()
		<-done
	}
	c.cmd = nil
}

func (c *Client) ping() error {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	_, err := c.request(ctx, http.MethodGet, "/api/v1/settings", nil, nil)
	return err
}

func (c *Client) request(ctx context.Context, method, path string, query url.Values, body any) ([]byte, error) {
	endpoint := c.BaseURL + path
	if len(query) > 0 {
		endpoint += "?" + query.Encode()
	}
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		reader = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, method, endpoint, reader)
	if err != nil {
		return nil, err
	}
	if c.Token != "" {
		req.Header.Set("X-Music-Token", c.Token)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		var envelope struct {
			Error json.RawMessage `json:"error"`
		}
		if json.Unmarshal(raw, &envelope) == nil && len(envelope.Error) > 0 {
			var text string
			if json.Unmarshal(envelope.Error, &text) == nil && text != "" {
				var top struct {
					Code       string `json:"code"`
					Hint       string `json:"hint"`
					NextAction string `json:"nextAction"`
				}
				if json.Unmarshal(raw, &top) == nil && top.Code != "" {
					return nil, &APIError{
						Status: resp.StatusCode, Code: top.Code, Message: text,
						Hint: top.Hint, NextAction: top.NextAction,
					}
				}
				return nil, errors.New(text)
			}
			var structured struct {
				Code       string `json:"code"`
				Message    string `json:"message"`
				Hint       string `json:"hint"`
				NextAction string `json:"nextAction"`
			}
			if json.Unmarshal(envelope.Error, &structured) == nil && structured.Message != "" {
				var details any
				var full struct {
					Details any `json:"details"`
				}
				if json.Unmarshal(raw, &full) == nil {
					details = full.Details
				}
				return nil, &APIError{
					Status: resp.StatusCode, Code: structured.Code, Message: structured.Message,
					Hint: structured.Hint, NextAction: structured.NextAction, Details: details,
				}
			}
		}
		return nil, fmt.Errorf("%s %s: HTTP %d: %s", method, path, resp.StatusCode, strings.TrimSpace(string(raw)))
	}
	return raw, nil
}

// APIError is a structured action error returned by /api/v1/actions/*.
type APIError struct {
	Status     int
	Code       string
	Message    string
	Hint       string
	NextAction string
	Details    any
}

func (e *APIError) Error() string { return e.Message }

func (c *Client) getJSON(ctx context.Context, path string, query url.Values, out any) error {
	return c.sendJSON(ctx, http.MethodGet, path, query, nil, out)
}

func (c *Client) postJSON(ctx context.Context, path string, body any, out any) error {
	return c.sendJSON(ctx, http.MethodPost, path, nil, body, out)
}

func (c *Client) sendJSON(ctx context.Context, method, path string, query url.Values, body any, out any) error {
	raw, err := c.request(ctx, method, path, query, body)
	if err != nil {
		return err
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(raw, out)
}

func randomToken() string {
	buf := make([]byte, 24)
	_, _ = rand.Read(buf)
	return hex.EncodeToString(buf)
}

func firstNonEmpty(values ...string) string {
	for _, value := range values {
		if strings.TrimSpace(value) != "" {
			return value
		}
	}
	return ""
}
