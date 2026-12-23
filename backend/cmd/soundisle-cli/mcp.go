package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// mcpServer implements the Model Context Protocol over stdio. Each JSON-RPC
// message is one line, which is the transport used by MCP clients such as
// Claude Desktop, Codex and editor integrations.
type mcpServer struct {
	api    *API
	client *Client

	writeMu sync.Mutex
	writer  io.Writer
}

type mcpProgressEmitter func(progress, total float64, message string)
type mcpProgressKey struct{}

func emitProgress(ctx context.Context, progress, total float64, message string) {
	if fn, ok := ctx.Value(mcpProgressKey{}).(mcpProgressEmitter); ok && fn != nil {
		if total > 0 && progress > total {
			progress = total
		}
		if progress < 0 {
			progress = 0
		}
		fn(progress, total, message)
	}
}

func (s *mcpServer) notifyProgress(token any, progress, total float64, message string) {
	if token == nil {
		return
	}
	params := map[string]any{"progressToken": token, "progress": progress}
	if total > 0 {
		params["total"] = total
	}
	if message != "" {
		params["message"] = message
	}
	s.emitNotification(map[string]any{
		"jsonrpc": "2.0",
		"method":  "notifications/progress",
		"params":  params,
	})
}

func (s *mcpServer) emitNotification(payload any) {
	if s.writer == nil {
		return
	}
	s.writeMu.Lock()
	defer s.writeMu.Unlock()
	_ = json.NewEncoder(s.writer).Encode(payload)
}

func rpcIDKey(raw json.RawMessage) string {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 {
		return ""
	}
	var text string
	if trimmed[0] == '"' && json.Unmarshal(trimmed, &text) == nil {
		return "s:" + text
	}
	return "r:" + string(trimmed)
}

type rpcRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type rpcResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Result  any             `json:"result,omitempty"`
	Error   *rpcError       `json:"error,omitempty"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type mcpTool struct {
	Name         string         `json:"name"`
	Title        string         `json:"title,omitempty"`
	Description  string         `json:"description"`
	InputSchema  map[string]any `json:"inputSchema"`
	Annotations  map[string]any `json:"annotations,omitempty"`
	OutputSchema map[string]any `json:"outputSchema,omitempty"`
}

func cmdMCP(ctx context.Context, opts globalOptions) int {
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	server := &mcpServer{api: newAPI(client), client: client}
	if err := server.serve(ctx, os.Stdin, os.Stdout); err != nil {
		return fail(err)
	}
	return 0
}

func (s *mcpServer) serve(ctx context.Context, in io.Reader, out io.Writer) error {
	s.writer = out
	s.writeMu.Lock()
	s.writeMu.Unlock()
	type inbound struct {
		req      *rpcRequest
		parseErr error
	}
	messages := make(chan inbound)
	readErr := make(chan error, 1)
	active := map[string]context.CancelFunc{}
	canceled := map[string]bool{}
	var activeMu sync.Mutex
	go func() {
		scanner := bufio.NewScanner(in)
		scanner.Buffer(make([]byte, 0, 64*1024), 8<<20)
		for scanner.Scan() {
			line := bytes.TrimSpace(scanner.Bytes())
			if len(line) == 0 {
				continue
			}
			var probe struct {
				Method string          `json:"method"`
				Params json.RawMessage `json:"params"`
			}
			_ = json.Unmarshal(line, &probe)
			if probe.Method == "notifications/cancelled" {
				var params struct {
					RequestID json.RawMessage `json:"requestId"`
				}
				if json.Unmarshal(probe.Params, &params) == nil {
					key := rpcIDKey(params.RequestID)
					activeMu.Lock()
					cancel := active[key]
					if cancel == nil {
						canceled[key] = true
					}
					activeMu.Unlock()
					if cancel != nil {
						cancel()
					}
				}
				continue
			}
			var req rpcRequest
			if err := json.Unmarshal(line, &req); err != nil {
				select {
				case messages <- inbound{parseErr: err}:
				case <-ctx.Done():
					readErr <- ctx.Err()
					return
				}
				continue
			}
			// Notifications (no id) never get a response.
			if len(req.ID) == 0 || string(req.ID) == "null" {
				continue
			}
			select {
			case messages <- inbound{req: &req}:
			case <-ctx.Done():
				readErr <- ctx.Err()
				return
			}
		}
		readErr <- scanner.Err()
		close(messages)
	}()

	encoder := json.NewEncoder(out)
	for msg := range messages {
		if msg.parseErr != nil {
			if err := encoder.Encode(rpcResponse{
				JSONRPC: "2.0",
				ID:      json.RawMessage("null"),
				Error:   &rpcError{Code: -32700, Message: "parse error: " + msg.parseErr.Error()},
			}); err != nil {
				return err
			}
			continue
		}
		req := msg.req
		reqCtx, cancel := context.WithCancel(ctx)
		key := rpcIDKey(req.ID)
		activeMu.Lock()
		if canceled[key] {
			delete(canceled, key)
			cancel()
		} else {
			active[key] = cancel
		}
		activeMu.Unlock()
		result, rpcErr := s.handle(reqCtx, *req)
		activeMu.Lock()
		delete(active, key)
		activeMu.Unlock()
		cancel()
		resp := rpcResponse{JSONRPC: "2.0", ID: req.ID, Result: result, Error: rpcErr}
		if rpcErr != nil {
			resp.Result = nil
		}
		s.writeMu.Lock()
		err := encoder.Encode(resp)
		s.writeMu.Unlock()
		if err != nil {
			return err
		}
	}
	return <-readErr
}

func (s *mcpServer) handle(ctx context.Context, req rpcRequest) (any, *rpcError) {
	switch req.Method {
	case "initialize":
		version := "2024-11-05"
		var params struct {
			ProtocolVersion string `json:"protocolVersion"`
		}
		if json.Unmarshal(req.Params, &params) == nil && params.ProtocolVersion != "" {
			version = params.ProtocolVersion
		}
		return map[string]any{
			"protocolVersion": version,
			"capabilities": map[string]any{
				"tools": map[string]any{},
				"resources": map[string]any{
					"subscribe":   false,
					"listChanged": false,
				},
				"prompts": map[string]any{
					"listChanged": false,
				},
			},
			"serverInfo": map[string]any{
				"name":    "soundisle",
				"version": cliVersion,
			},
			"instructions": "Soundisle music tools, task-oriented and batch-first. Read the full guide with resources/read {uri: soundisle://skill} (or run soundisle-cli skill). Tools: find (search + browse), play (resolve + queue + start), download (batch), export (TF-card/device folder export plan/run/manage), playlists, library, player (transport + queue), jobs (download tasks), tools (media toolbox), system (status, settings, events, resolve). Prefer one call with batch inputs (queries:[], songs:[], refs:[], paths:[], playlist/toplist/album, downloadIds/library/text/m3uPaths/urls for export) instead of looping; results return summary plus per-item status and partial successes. Refs are source:id strings remembered from find results and accepted wherever songs are accepted. Pass full raw song objects unchanged when available; keep quality studio unless the user wants live/remix versions; never download results with extra.preview=true; verify downloads with wait:true or jobs action=wait and check paths/actualBitrate/fallback; playback needs the desktop app or a core started with --headless, so check player action=status or call play first. Queue indices are zero-based. Destructive actions need explicit user confirmation: playlists delete confirm:true, library dedupe/trash apply:true after preview, jobs cancel confirm:true. Bilibili results keep the video title as name and uploader as artist with extra.needs_metadata=true; do not guess metadata from video titles; the user must supply real title/artist before downloading and extra.meta_confirmed=true. When setup looks broken call system action=doctor before guessing. For offline devices use export action=preview/dryRun first, prefer tf-card-mp3 for universal MP3 compatibility, and never claim m4a/flac are universal when warnings are returned.",
		}, nil
	case "ping":
		return map[string]any{}, nil
	case "resources/list":
		items := mcpResources()
		page, next, err := paginateMCP(items, req.Params)
		if err != nil {
			return nil, &rpcError{Code: -32602, Message: err.Error()}
		}
		out := map[string]any{"resources": page}
		if next != "" {
			out["nextCursor"] = next
		}
		return out, nil
	case "resources/read":
		var params struct {
			URI string `json:"uri"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return nil, &rpcError{Code: -32602, Message: "invalid params: " + err.Error()}
		}
		return s.readResource(ctx, params.URI)
	case "prompts/list":
		items := mcpPrompts()
		page, next, err := paginateMCP(items, req.Params)
		if err != nil {
			return nil, &rpcError{Code: -32602, Message: err.Error()}
		}
		out := map[string]any{"prompts": page}
		if next != "" {
			out["nextCursor"] = next
		}
		return out, nil
	case "prompts/get":
		var params struct {
			Name      string         `json:"name"`
			Arguments map[string]any `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return nil, &rpcError{Code: -32602, Message: "invalid params: " + err.Error()}
		}
		return s.getPrompt(params.Name, params.Arguments)
	case "tools/list":
		items := mcpTools()
		page, next, err := paginateMCP(items, req.Params)
		if err != nil {
			return nil, &rpcError{Code: -32602, Message: err.Error()}
		}
		out := map[string]any{"tools": page}
		if next != "" {
			out["nextCursor"] = next
		}
		return out, nil
	case "tools/call":
		var params struct {
			Name      string         `json:"name"`
			Arguments map[string]any `json:"arguments"`
			Meta      map[string]any `json:"_meta"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return nil, &rpcError{Code: -32602, Message: "invalid params: " + err.Error()}
		}
		if params.Name == "" {
			return nil, &rpcError{Code: -32602, Message: "tool name is required"}
		}
		callCtx := ctx
		if token, ok := params.Meta["progressToken"]; ok && token != nil {
			callCtx = context.WithValue(ctx, mcpProgressKey{}, mcpProgressEmitter(func(progress, total float64, message string) {
				s.notifyProgress(token, progress, total, message)
			}))
		}
		payload, err := s.callTool(callCtx, params.Name, params.Arguments)
		if err != nil {
			if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
				err = newToolError("canceled", "request was canceled", "Retry the call if the operation should continue")
			}
			structured := mcpToolError(err)
			textBytes, _ := json.MarshalIndent(structured, "", "  ")
			text := "error: " + err.Error()
			if len(textBytes) > 0 {
				text = string(textBytes)
			}
			return map[string]any{
				"content":           []map[string]any{{"type": "text", "text": text}},
				"structuredContent": structured,
				"isError":           true,
			}, nil
		}
		text, err := json.MarshalIndent(payload, "", "  ")
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		result := map[string]any{
			"content": []map[string]any{{"type": "text", "text": string(text)}},
			"isError": false,
		}
		if object, ok := payload.(map[string]any); ok {
			result["structuredContent"] = object
		} else if object, ok := asJSONObject(payload); ok {
			result["structuredContent"] = object
		}
		return result, nil
	default:
		return nil, &rpcError{Code: -32601, Message: "method not found: " + req.Method}
	}
}

// asJSONObject exposes typed tool results through structuredContent without
// changing their JSON shape. UseNumber keeps large integer fields exact.
func asJSONObject(payload any) (map[string]any, bool) {
	raw, err := json.Marshal(payload)
	if err != nil {
		return nil, false
	}
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.UseNumber()
	var object map[string]any
	if err := decoder.Decode(&object); err != nil || object == nil {
		return nil, false
	}
	return object, true
}

// paginateMCP slices list results when a cursor is supplied. Small fixed lists
// currently fit on one page; the stable cursor shape keeps list responses
// forwards-compatible as tools/resources/prompts grow.
func paginateMCP[T any](items []T, rawParams json.RawMessage) ([]T, string, error) {
	const pageSize = 50
	offset := 0
	if len(bytes.TrimSpace(rawParams)) > 0 {
		var params struct {
			Cursor string `json:"cursor"`
		}
		if err := json.Unmarshal(rawParams, &params); err != nil {
			return nil, "", fmt.Errorf("invalid params: %w", err)
		}
		if strings.TrimSpace(params.Cursor) != "" {
			parsed, err := strconv.Atoi(strings.TrimSpace(params.Cursor))
			if err != nil || parsed < 0 {
				return nil, "", fmt.Errorf("invalid cursor %q", params.Cursor)
			}
			offset = parsed
		}
	}
	if offset > len(items) {
		offset = len(items)
	}
	end := offset + pageSize
	if end > len(items) {
		end = len(items)
	}
	next := ""
	if end < len(items) {
		next = strconv.Itoa(end)
	}
	return items[offset:end], next, nil
}

// queueConfirm waits briefly for the app to apply the edit and returns the
// resulting queue with the command, so agents do not spend a second call on
// queue_status just to learn whether the edit landed.
func (s *mcpServer) queueConfirm(ctx context.Context, command coreapi.PlayerCommand, err error) (any, error) {
	if err != nil {
		return nil, err
	}
	state, applied := s.api.WaitQueueApplied(ctx, command.ID, 3*time.Second)
	out := map[string]any{"command": command, "applied": applied}
	if applied {
		out["queue"] = state
	}
	return out, nil
}

// firstListArg returns the first entry of an array/string source argument.
func firstListArg(args map[string]any, key string) string {
	values := stringListArg(args, key)
	if len(values) == 0 {
		return ""
	}
	return values[0]
}

// settingsTool merges supplied fields onto the current settings, because the
// core treats PUT /api/v1/settings as a full replacement.
func (s *mcpServer) settingsTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), "get"))
	if action == "get" || action == "show" {
		return s.api.Settings(ctx)
	}
	if action != "update" && action != "set" {
		return nil, fmt.Errorf("unknown settings action %q", action)
	}
	current, err := s.api.Settings(ctx)
	if err != nil {
		return nil, err
	}
	if value, ok := args["downloadDir"].(string); ok && strings.TrimSpace(value) != "" {
		current.DownloadDir = strings.TrimSpace(value)
	}
	if value, ok := args["filenameTemplate"].(string); ok && strings.TrimSpace(value) != "" {
		current.FilenameTemplate = strings.TrimSpace(value)
	}
	if _, ok := args["embedLyrics"]; ok {
		current.EmbedLyrics = boolArg(args, "embedLyrics", current.EmbedLyrics)
	}
	if _, ok := args["exportAssetsToSongFolder"]; ok {
		current.ExportAssetsToSongFolder = boolArg(
			args, "exportAssetsToSongFolder", current.ExportAssetsToSongFolder,
		)
	}
	if value, ok := args["assetCacheDir"].(string); ok && strings.TrimSpace(value) != "" {
		current.AssetCacheDir = strings.TrimSpace(value)
	}
	if sources := stringListArg(args, "sources", "source"); len(sources) > 0 {
		current.DefaultSearch = sources
	}
	if value, ok := args["preferredQuality"].(string); ok && strings.TrimSpace(value) != "" {
		current.PreferredQuality = strings.TrimSpace(value)
	}
	if value, ok := args["downloadProfile"].(string); ok && strings.TrimSpace(value) != "" {
		current.DownloadProfile = strings.TrimSpace(value)
	}
	if value, ok := args["preferredFormat"].(string); ok {
		current.PreferredFormat = strings.TrimSpace(value)
	}
	if value, ok := args["downloadTier"].(string); ok {
		if trimmed := strings.TrimSpace(value); trimmed != "" {
			tier, ok := model.NormalizeAudioQuality(trimmed)
			if !ok || tier == model.AudioQualityAuto || tier == model.AudioQualityPreview {
				return nil, errors.New("downloadTier must be a supported source tier or empty")
			}
			current.DownloadTier = string(tier)
		} else {
			current.DownloadTier = ""
		}
	}
	if value, ok := args["playbackQuality"].(string); ok && strings.TrimSpace(value) != "" {
		current.PlaybackQuality = strings.TrimSpace(value)
	}
	if value, ok := args["themeMode"].(string); ok && strings.TrimSpace(value) != "" {
		mode := strings.ToLower(strings.TrimSpace(value))
		switch mode {
		case "system", "light", "dark":
			current.ThemeMode = mode
		default:
			return nil, errors.New("themeMode must be system, light or dark")
		}
	}
	if value, ok := args["loudnessMode"].(string); ok && strings.TrimSpace(value) != "" {
		mode := strings.ToLower(strings.TrimSpace(value))
		switch mode {
		case "off", "track", "queue", "album":
			current.LoudnessMode = mode
		default:
			return nil, errors.New("loudnessMode must be off, track, queue or album")
		}
	}
	if value, ok := numberArg(args, "loudnessTargetLufs"); ok {
		if value > -12 || value < -18 {
			return nil, errors.New("loudnessTargetLufs must be between -18 and -12")
		}
		current.LoudnessTarget = value
	}
	return s.api.UpdateSettings(ctx, current)
}

func (s *mcpServer) libraryEditTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), "meta"))
	target := firstNonEmpty(stringArg(args, "path"), stringArg(args, "songId"), stringArg(args, "songID"))
	path, err := normalizeLocalPath(target)
	if err != nil {
		return nil, err
	}

	switch action {
	case "meta", "edit":
		current, _ := localSongForPath(ctx, s.api, path)
		name, artist, album := current.Name, current.Artist, current.Album
		changed := false
		if value, ok := args["name"].(string); ok {
			name, changed = value, true
		}
		if value, ok := args["artist"].(string); ok {
			artist, changed = value, true
		}
		if value, ok := args["album"].(string); ok {
			album, changed = value, true
		}
		if !changed {
			return nil, errors.New("name, artist or album is required")
		}
		song, err := s.api.LibraryMeta(ctx, path, name, artist, album)
		if err != nil {
			return nil, err
		}
		return map[string]any{"song": song}, nil
	case "complete", "assets":
		var online model.Song
		if raw, ok := args["song"]; ok && raw != nil {
			songs, err := decodeSongList([]any{raw})
			if err != nil {
				return nil, err
			}
			online = songs[0]
		} else {
			query := strings.TrimSpace(stringArg(args, "query"))
			if query == "" {
				local, found := localSongForPath(ctx, s.api, path)
				if !found {
					return nil, errors.New("cannot infer a search query; pass query or song")
				}
				query = strings.TrimSpace(local.Artist + " " + local.Name)
			}
			if query == "" {
				return nil, errors.New("query cannot be empty")
			}
			resp, err := s.api.Search(ctx, query, stringListArg(args, "sources", "source"),
				"song", intArg(args, "limit", 10), firstNonEmpty(stringArg(args, "quality"), "studio"))
			if err != nil {
				return nil, err
			}
			if len(resp.Results) == 0 {
				return nil, fmt.Errorf("no online match for %q", query)
			}
			online = resp.Results[0]
		}
		if online.Source == "" || online.Source == "local" {
			return nil, errors.New("song needs an online source")
		}
		song, err := s.api.LibraryAssets(ctx, path, online)
		if err != nil {
			return nil, err
		}
		return map[string]any{"song": song, "usedOnline": online}, nil
	default:
		return nil, fmt.Errorf("unknown library_edit action %q", action)
	}
}

const skillResourceURI = "soundisle://skill"
