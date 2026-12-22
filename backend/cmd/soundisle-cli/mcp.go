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
	"strings"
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
	refs   map[string]model.Song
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
	Name        string         `json:"name"`
	Title       string         `json:"title,omitempty"`
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
	Annotations map[string]any `json:"annotations,omitempty"`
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
	scanner := bufio.NewScanner(in)
	scanner.Buffer(make([]byte, 0, 64*1024), 8<<20)
	encoder := json.NewEncoder(out)
	for scanner.Scan() {
		line := bytes.TrimSpace(scanner.Bytes())
		if len(line) == 0 {
			continue
		}
		var req rpcRequest
		if err := json.Unmarshal(line, &req); err != nil {
			_ = encoder.Encode(rpcResponse{
				JSONRPC: "2.0",
				ID:      json.RawMessage("null"),
				Error:   &rpcError{Code: -32700, Message: "parse error: " + err.Error()},
			})
			continue
		}
		// Notifications (no id) never get a response.
		if len(req.ID) == 0 || string(req.ID) == "null" {
			continue
		}
		result, rpcErr := s.handle(ctx, req)
		resp := rpcResponse{JSONRPC: "2.0", ID: req.ID, Result: result, Error: rpcErr}
		if rpcErr != nil {
			resp.Result = nil
		}
		if err := encoder.Encode(resp); err != nil {
			return err
		}
	}
	return scanner.Err()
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
			"instructions": "Soundisle music tools, task-oriented and batch-first. Read the full guide with resources/read {uri: soundisle://skill} (or run soundisle-cli skill). Tools: find (search + browse), play (resolve + queue + start), download (batch), playlists, library, player (transport + queue), jobs (download tasks), tools (media toolbox), system (status, settings, events, resolve). Prefer one call with batch inputs (queries:[], songs:[], refs:[], paths:[], playlist/toplist/album) instead of looping; results return summary plus per-item status and partial successes. Refs are source:id strings remembered from find results and accepted wherever songs are accepted. Pass full raw song objects unchanged when available; keep quality studio unless the user wants live/remix versions; never download results with extra.preview=true; verify downloads with wait:true or jobs action=wait and check paths/actualBitrate/fallback; playback needs the desktop app or a core started with --headless, so check player action=status or call play first. Queue indices are zero-based. Destructive actions need explicit user confirmation: playlists delete confirm:true, library dedupe/trash apply:true after preview, jobs cancel confirm:true. Bilibili results keep the video title as name and uploader as artist with extra.needs_metadata=true; do not guess metadata from video titles; the user must supply real title/artist before downloading and extra.meta_confirmed=true. When setup looks broken call system action=doctor before guessing.",
		}, nil
	case "ping":
		return map[string]any{}, nil
	case "resources/list":
		return map[string]any{"resources": mcpResources()}, nil
	case "resources/read":
		var params struct {
			URI string `json:"uri"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return nil, &rpcError{Code: -32602, Message: "invalid params: " + err.Error()}
		}
		return s.readResource(ctx, params.URI)
	case "prompts/list":
		return map[string]any{"prompts": mcpPrompts()}, nil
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
		return map[string]any{"tools": mcpTools()}, nil
	case "tools/call":
		var params struct {
			Name      string         `json:"name"`
			Arguments map[string]any `json:"arguments"`
		}
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return nil, &rpcError{Code: -32602, Message: "invalid params: " + err.Error()}
		}
		if params.Name == "" {
			return nil, &rpcError{Code: -32602, Message: "tool name is required"}
		}
		payload, err := s.callTool(ctx, params.Name, params.Arguments)
		if err != nil {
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
		}
		return result, nil
	default:
		return nil, &rpcError{Code: -32601, Message: "method not found: " + req.Method}
	}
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
// core treats PUT /api/settings as a full replacement.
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
		case "off", "track", "album":
			current.LoudnessMode = mode
		default:
			return nil, errors.New("loudnessMode must be off, track or album")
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

// importM3UTool keeps the dry-run default: an agent should be able to ask "what
// is in this file?" without creating a playlist nobody asked for.
func (s *mcpServer) importM3UTool(ctx context.Context, args map[string]any) (any, error) {
	path := stringArg(args, "path")
	if path == "" {
		return nil, errors.New("path is required")
	}
	result, err := s.api.ImportM3U(ctx, path)
	if err != nil {
		return nil, err
	}
	created := any(nil)
	if name := stringArg(args, "create"); name != "" {
		if len(result.Matched) == 0 {
			return nil, errors.New("no local songs matched; nothing was created")
		}
		collection, err := s.api.CreateCollection(ctx, name)
		if err != nil {
			return nil, err
		}
		if _, err := s.api.AddCollectionSongs(ctx, collection.ID, result.Matched); err != nil {
			return nil, err
		}
		created = map[string]any{
			"id": collection.ID, "name": name, "songs": len(result.Matched),
		}
	}
	return map[string]any{
		"name":     result.Name,
		"total":    result.Total,
		"matched":  result.Matched,
		"missing":  result.Missing,
		"online":   result.Online,
		"playlist": created,
	}, nil
}

// importListTool implements the paste-a-text-list variant of playlist import:
// one song per line ("artist - title" or a bare title), one online search per
// line, first result wins. Like import_m3u it is a dry run unless create is
// passed, so an agent can show the match report before writing anything.
func (s *mcpServer) importListTool(ctx context.Context, args map[string]any) (any, error) {
	text := stringArg(args, "text")
	if strings.TrimSpace(text) == "" {
		return nil, errors.New("text is required")
	}
	create := stringArg(args, "create")
	limit := intArg(args, "limit", 3)

	type lineResult struct {
		Line   string      `json:"line"`
		Song   *model.Song `json:"song,omitempty"`
		Failed bool        `json:"failed"`
	}
	lines := strings.Split(text, "\n")
	results := make([]lineResult, 0, len(lines))
	matched := make([]model.Song, 0, len(lines))
	missing := make([]string, 0)
	for _, raw := range lines {
		line := strings.TrimSpace(raw)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		resp, err := s.api.Search(ctx, line, nil, "song", limit, "")
		if err != nil || len(resp.Results) == 0 {
			results = append(results, lineResult{Line: line, Failed: true})
			missing = append(missing, line)
			continue
		}
		song := resp.Results[0]
		matched = append(matched, song)
		results = append(results, lineResult{Line: line, Song: &song})
	}

	created := any(nil)
	if create != "" {
		if len(matched) == 0 {
			return nil, errors.New("no songs matched; nothing was created")
		}
		collection, err := s.api.CreateCollection(ctx, create)
		if err != nil {
			return nil, err
		}
		if _, err := s.api.AddCollectionSongs(ctx, collection.ID, matched); err != nil {
			return nil, err
		}
		created = map[string]any{
			"id": collection.ID, "name": create, "songs": len(matched),
		}
	}
	return map[string]any{
		"total":    len(lines),
		"matched":  matched,
		"missing":  missing,
		"results":  results,
		"playlist": created,
	}, nil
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
