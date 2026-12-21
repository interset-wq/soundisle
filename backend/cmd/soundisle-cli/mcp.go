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
	"github.com/interset-wq/soundisle/backend/internal/corepath"
)

// mcpServer implements the Model Context Protocol over stdio. Each JSON-RPC
// message is one line, which is the transport used by MCP clients such as
// Claude Desktop, Codex and editor integrations.
type mcpServer struct {
	api    *API
	client *Client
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
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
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
			},
			"serverInfo": map[string]any{
				"name":    "soundisle",
				"version": cliVersion,
			},
			"instructions": "Soundisle music tools. Read the full guide with resources/read {uri:\"soundisle://skill\"} (the CLI can also print/install it via `soundisle-cli skill`). Key rules: pass the full song objects returned by search to download/queue instead of rebuilding them; keep quality=studio unless the user explicitly wants live/remix/accompaniment; never download results with extra.preview=true; verify downloads with wait_downloads or events instead of polling; check player_status before player_control because a player must be running (the desktop app, or a core started with --headless); queue indices are zero-based and replace works even when nothing is loaded; destructive actions (playlist delete, dedupe apply, library trash apply, cancel) need explicit user confirmation, and library trash renames to *.trash instead of hard-deleting; media tools live under the single `tools` tool (check action=capabilities for ffmpeg, use wait=true for conversions, and preview repairs before repair_apply); when setup looks broken call doctor before guessing. Bilibili results keep the video title as name and the UP主 as artist, with extra.needs_metadata=true; they cannot be downloaded until the user supplies a real song name and artist (rebuild the song object and set extra.meta_confirmed=true). Do not guess song metadata from video titles.",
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
		if params.URI != skillResourceURI {
			return nil, &rpcError{Code: -32602, Message: "unknown resource: " + params.URI}
		}
		return map[string]any{
			"contents": []map[string]any{{
				"uri":      params.URI,
				"mimeType": "text/markdown",
				"text":     string(skillMarkdown),
			}},
		}, nil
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
			return map[string]any{
				"content": []map[string]any{{"type": "text", "text": "error: " + err.Error()}},
				"isError": true,
			}, nil
		}
		text, err := json.MarshalIndent(payload, "", "  ")
		if err != nil {
			return nil, &rpcError{Code: -32603, Message: err.Error()}
		}
		return map[string]any{
			"content": []map[string]any{{"type": "text", "text": string(text)}},
			"isError": false,
		}, nil
	default:
		return nil, &rpcError{Code: -32601, Message: "method not found: " + req.Method}
	}
}

func (s *mcpServer) callTool(ctx context.Context, name string, args map[string]any) (any, error) {
	switch name {
	case "search":
		query := stringArg(args, "query")
		if query == "" {
			return nil, errors.New("query is required")
		}
		return s.api.Search(ctx, query, stringListArg(args, "sources", "source"),
			firstNonEmpty(stringArg(args, "type"), "song"), intArg(args, "limit", 20),
			stringArg(args, "quality"))
	case "download":
		songs, err := s.resolveSongs(ctx, args)
		if err != nil {
			return nil, err
		}
		queued, err := s.api.Download(ctx, songs, DownloadOptions{
			MinBitrate:     intArg(args, "minBitrate", 0),
			PreferLossless: boolArg(args, "preferLossless", false),
		})
		if err != nil {
			return nil, err
		}
		if !boolArg(args, "wait", false) || len(queued.Tasks) == 0 {
			return queued, nil
		}
		ids := make([]string, 0, len(queued.Tasks))
		for _, task := range queued.Tasks {
			ids = append(ids, task.ID)
		}
		final, waitErr := s.api.Wait(ctx, ids, intArg(args, "timeoutSeconds", 180), nil)
		result := map[string]any{
			"queued": queued,
			"final":  final,
		}
		if waitErr == errTimeout {
			result["timedOut"] = true
		} else if waitErr != nil {
			return nil, waitErr
		}
		return result, nil
	case "downloads":
		out, err := s.api.Downloads(ctx)
		if err != nil {
			return nil, err
		}
		if status := stringArg(args, "status"); status != "" {
			filtered := out
			filtered.Tasks = nil
			for _, task := range out.Tasks {
				if task.Status == status {
					filtered.Tasks = append(filtered.Tasks, task)
				}
			}
			out = filtered
		}
		return out, nil
	case "download_manage":
		return s.downloadManageTool(ctx, args)
	case "settings":
		return s.settingsTool(ctx, args)
	case "discover":
		return s.discoverTool(ctx, args)
	case "library":
		if boolArg(args, "scan", false) {
			return s.api.ScanLibrary(ctx)
		}
		return s.api.Library(ctx, stringArg(args, "query"),
			intArg(args, "offset", 0), intArg(args, "limit", 50))
	case "tools":
		return s.toolsTool(ctx, args)
	case "library_cleanup":
		action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), "duplicates"))
		switch action {
		case "duplicates", "list":
			return s.api.LibraryDuplicates(ctx)
		case "dedupe", "deduplicate":
			return s.api.LibraryDedupe(ctx, boolArg(args, "apply", false))
		case "trash", "quarantine":
			paths := stringListArg(args, "paths", "path")
			if len(paths) == 0 {
				return nil, errors.New("paths is required for action=trash")
			}
			return s.api.LibraryTrash(ctx, paths, boolArg(args, "apply", false))
		default:
			return nil, fmt.Errorf("unknown library_cleanup action %q", action)
		}
	case "library_edit":
		return s.libraryEditTool(ctx, args)
	case "playlists":
		return s.playlistsTool(ctx, args)
	case "history":
		if mode := stringArg(args, "mode"); mode == "stats" {
			return s.api.Stats(ctx)
		}
		return s.api.History(ctx, intArg(args, "limit", 50))
	case "export_m3u":
		return s.exportM3UTool(ctx, args)
	case "import_m3u":
		return s.importM3UTool(ctx, args)
	case "import_list":
		return s.importListTool(ctx, args)
	case "doctor":
		report := doctorReport{
			OK:        true,
			CLI:       cliVersion,
			BaseURL:   s.client.BaseURL,
			DataDir:   s.client.DataDir,
			Discovery: corepath.DiscoveryFile(),
		}
		if d, err := corepath.ReadDiscovery(); err == nil {
			report.add("discovery", "ok", fmt.Sprintf("%s (pid %d, %s)", d.BaseURL, d.PID, d.ManagedBy), "")
		} else {
			report.add("discovery", "warn", "未发现运行中的 core", "CLI 会自行启动一个")
		}
		buildDoctor(ctx, &report, s.client, s.api)
		return report, nil
	case "status":
		health, err := s.api.Health(ctx)
		if err != nil {
			return nil, err
		}
		out := map[string]any{
			"coreVersion": health.Version,
			"apiVersion":  health.APIVersion,
			"baseUrl":     s.client.BaseURL,
			"dataDir":     s.client.DataDir,
			"managedBy":   s.client.ManagedBy,
			"discovery":   corepath.DiscoveryFile(),
		}
		if d, err := corepath.ReadDiscovery(); err == nil {
			out["pid"] = d.PID
		}
		return out, nil
	case "sources":
		return s.api.Sources(ctx)
	case "resolve":
		song, err := s.resolveSong(ctx, args)
		if err != nil {
			return nil, err
		}
		out, err := s.api.Resolve(ctx, song)
		if err != nil {
			return nil, err
		}
		if out.URL != "" && len(out.URL) > 0 && out.URL[0] == '/' {
			out.URL = s.client.BaseURL + out.URL
		}
		return out, nil
	case "player_status":
		return s.api.PlayerState(ctx)
	case "player_control":
		action := strings.ToLower(strings.TrimSpace(stringArg(args, "action")))
		if action == "" {
			return nil, errors.New("action is required")
		}
		if action == "prev" {
			action = "previous"
		}
		var position, volume *float64
		if value, ok := numberArg(args, "position"); ok {
			position = &value
		}
		if percent, ok := numberArg(args, "volumePercent"); ok {
			if percent < 0 || percent > 100 {
				return nil, errors.New("volumePercent must be between 0 and 100")
			}
			level := percent / 100
			volume = &level
		}
		return s.api.PlayerCommand(ctx, action, position, volume)
	case "queue_status":
		return s.api.Queue(ctx)
	case "queue_control":
		return s.queueTool(ctx, args)
	case "events":
		var sincePtr *int64
		if value, ok := numberArg(args, "since"); ok {
			since := int64(value)
			sincePtr = &since
		}
		types := stringListArg(args, "types", "type")
		if err := validateEventTypes(types); err != nil {
			return nil, err
		}
		return s.api.Events(ctx, sincePtr, types,
			intArg(args, "waitSeconds", 0), intArg(args, "limit", 200))
	case "wait_downloads":
		final, err := s.api.Wait(ctx, stringListArg(args, "ids", "id"),
			intArg(args, "timeoutSeconds", 180), nil)
		result := map[string]any{"downloads": final}
		if err == errTimeout {
			result["timedOut"] = true
		} else if err != nil {
			return nil, err
		}
		return result, nil
	default:
		return nil, fmt.Errorf("unknown tool %q", name)
	}
}

// queueTool is the write side of the queue. Reads use queue_status so an agent
// can inspect the queue without any arguments.
func (s *mcpServer) queueTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(strings.TrimSpace(stringArg(args, "action")))
	switch action {
	case "replace":
		songs, err := s.resolveQueueSongs(ctx, args)
		if err != nil {
			return nil, err
		}
		index := intArg(args, "startIndex", 0)
		command, err := s.api.QueueCommand(ctx, "queue_replace", songs, &index, stringArg(args, "loop"))
		return s.queueConfirm(ctx, command, err)
	case "append", "add":
		songs, err := s.resolveQueueSongs(ctx, args)
		if err != nil {
			return nil, err
		}
		command, err := s.api.QueueCommand(ctx, "queue_append", songs, nil, "")
		return s.queueConfirm(ctx, command, err)
	case "insert":
		songs, err := s.resolveQueueSongs(ctx, args)
		if err != nil {
			return nil, err
		}
		index := intArg(args, "index", -1)
		command, err := s.api.QueueCommand(ctx, "queue_insert", songs, &index, "")
		return s.queueConfirm(ctx, command, err)
	case "set":
		if _, ok := args["index"]; !ok {
			return nil, errors.New("index is required")
		}
		index := intArg(args, "index", -1)
		if index < 0 {
			return nil, errors.New("index must be zero or greater")
		}
		songs, err := s.resolveQueueSongs(ctx, args)
		if err != nil {
			return nil, err
		}
		if len(songs) != 1 {
			return nil, fmt.Errorf("set replaces one entry, got %d songs", len(songs))
		}
		command, err := s.api.QueueEdit(ctx, QueueEditRequest{Action: "queue_set", Songs: songs, Index: &index})
		return s.queueConfirm(ctx, command, err)
	case "remove":
		if indices := intListArg(args, "indices"); len(indices) > 0 {
			command, err := s.api.QueueEdit(ctx, QueueEditRequest{Action: "queue_remove", Indices: indices})
			return s.queueConfirm(ctx, command, err)
		}
		if _, ok := args["index"]; !ok {
			return nil, errors.New("index or indices is required")
		}
		index := intArg(args, "index", -1)
		if index < 0 {
			return nil, errors.New("index must be zero or greater")
		}
		command, err := s.api.QueueCommand(ctx, "queue_remove", nil, &index, "")
		return s.queueConfirm(ctx, command, err)
	case "jump", "goto":
		if _, ok := args["index"]; !ok {
			return nil, errors.New("index is required")
		}
		index := intArg(args, "index", -1)
		if index < 0 {
			return nil, errors.New("index must be zero or greater")
		}
		command, err := s.api.QueueCommand(ctx, "queue_jump", nil, &index, "")
		return s.queueConfirm(ctx, command, err)
	case "next", "previous", "prev":
		if action == "prev" {
			action = "previous"
		}
		command, err := s.api.QueueCommand(ctx, action, nil, nil, "")
		return s.queueConfirm(ctx, command, err)
	case "shuffle":
		enabled := true
		if value, ok := args["enabled"].(bool); ok {
			enabled = value
		} else {
			state, err := s.api.Queue(ctx)
			if err != nil {
				return nil, err
			}
			enabled = !state.Shuffle
		}
		command, err := s.api.QueueShuffle(ctx, enabled)
		return s.queueConfirm(ctx, command, err)
	case "clear":
		index := -1
		command, err := s.api.QueueCommand(ctx, "queue_replace", []model.Song{}, &index, "")
		return s.queueConfirm(ctx, command, err)
	default:
		return nil, fmt.Errorf("unknown queue action %q", action)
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

// playlistsTool exposes the app's local collections to agents. The action is a
// small CRUD surface instead of separate tools, so an MCP client only needs to
// remember one name.
func (s *mcpServer) playlistsTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), "list"))
	id := strings.TrimSpace(stringArg(args, "id"))
	requireID := func() error {
		if id == "" {
			return errors.New("id is required")
		}
		return nil
	}
	switch action {
	case "list", "ls":
		collections, err := s.api.Collections(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"collections": collections}, nil
	case "show", "get":
		if err := requireID(); err != nil {
			return nil, err
		}
		return s.api.Collection(ctx, id)
	case "create":
		name := strings.TrimSpace(stringArg(args, "name"))
		if name == "" {
			return nil, errors.New("name is required")
		}
		return s.api.CreateCollection(ctx, name)
	case "rename":
		if err := requireID(); err != nil {
			return nil, err
		}
		name := strings.TrimSpace(stringArg(args, "name"))
		if name == "" {
			return nil, errors.New("name is required")
		}
		return s.api.RenameCollection(ctx, id, name)
	case "delete", "rm":
		if err := requireID(); err != nil {
			return nil, err
		}
		if err := s.api.DeleteCollection(ctx, id); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "id": id}, nil
	case "add":
		if err := requireID(); err != nil {
			return nil, err
		}
		// Playlists describe the user's own library, so prefer local files the
		// same way queue replacements do. Normal playlists only hold local
		// files; force a local search there so the error says "download it
		// first" instead of quietly picking an online version that would
		// expire. favorites keeps accepting online songs.
		collection, err := s.api.Collection(ctx, id)
		if err != nil {
			return nil, err
		}
		addArgs := args
		if !collection.IsFav {
			addArgs = make(map[string]any, len(args)+2)
			for key, value := range args {
				addArgs[key] = value
			}
			addArgs["source"] = "local"
			addArgs["sources"] = []string{"local"}
		}
		songs, err := s.resolveQueueSongs(ctx, addArgs)
		if err != nil {
			if !collection.IsFav {
				return nil, fmt.Errorf("%w (a playlist only accepts local music, so download it first)", err)
			}
			return nil, err
		}
		return s.api.AddCollectionSongs(ctx, id, songs)
	case "remove_song":
		if err := requireID(); err != nil {
			return nil, err
		}
		songID := strings.TrimSpace(firstNonEmpty(stringArg(args, "songId"), stringArg(args, "songID")))
		if songID == "" {
			return nil, errors.New("songId is required")
		}
		source := strings.TrimSpace(firstNonEmpty(stringArg(args, "source"), firstListArg(args, "sources")))
		if source == "" {
			resolved, err := lookupSongSource(ctx, s.api, id, songID)
			if err != nil {
				return nil, err
			}
			source = resolved
		}
		return s.api.RemoveCollectionSong(ctx, id, source, songID)
	default:
		return nil, fmt.Errorf("unknown playlists action %q", action)
	}
}

// firstListArg returns the first entry of an array/string source argument.
func firstListArg(args map[string]any, key string) string {
	values := stringListArg(args, key)
	if len(values) == 0 {
		return ""
	}
	return values[0]
}

// resolveSongs turns either explicit song objects or a search query into a
// download list. Query mode picks the best ranked studio match.
func (s *mcpServer) resolveSongs(ctx context.Context, args map[string]any) ([]model.Song, error) {
	if raw, ok := args["songs"]; ok && raw != nil {
		songs, err := decodeSongs(raw)
		if err != nil {
			return nil, err
		}
		if len(songs) > 0 {
			return songs, nil
		}
	}
	song, err := s.resolveSong(ctx, args)
	if err != nil {
		return nil, err
	}
	return []model.Song{song}, nil
}

// resolveQueueSongs is resolveSongs with the local library taking priority. The
// download tool intentionally keeps searching online first, but queue and
// playlist commands should use files the user already owns.
func (s *mcpServer) resolveQueueSongs(ctx context.Context, args map[string]any) ([]model.Song, error) {
	if raw, ok := args["songs"]; ok && raw != nil {
		songs, err := decodeSongs(raw)
		if err != nil {
			return nil, err
		}
		if len(songs) > 0 {
			return songs, nil
		}
	}
	if raw, ok := args["song"]; ok && raw != nil {
		songs, err := decodeSongs([]any{raw})
		if err != nil {
			return nil, err
		}
		if len(songs) == 0 {
			return nil, errors.New("song is empty")
		}
		return songs[:1], nil
	}
	query := stringArg(args, "query")
	if query == "" {
		return nil, errors.New("query or songs is required")
	}
	song, err := resolveQueueSong(
		ctx,
		s.api,
		query,
		stringListArg(args, "sources", "source"),
		firstNonEmpty(stringArg(args, "quality"), "studio"),
		intArg(args, "limit", 10),
	)
	if err != nil {
		return nil, err
	}
	return []model.Song{song}, nil
}

func (s *mcpServer) resolveSong(ctx context.Context, args map[string]any) (model.Song, error) {
	if raw, ok := args["song"]; ok && raw != nil {
		songs, err := decodeSongs([]any{raw})
		if err != nil {
			return model.Song{}, err
		}
		if len(songs) == 0 {
			return model.Song{}, errors.New("song is empty")
		}
		return songs[0], nil
	}
	query := stringArg(args, "query")
	if query == "" {
		return model.Song{}, errors.New("query or song is required")
	}
	quality := firstNonEmpty(stringArg(args, "quality"), "studio")
	resp, err := s.api.Search(ctx, query, stringListArg(args, "sources", "source"),
		"song", intArg(args, "limit", 10), quality)
	if err != nil {
		return model.Song{}, err
	}
	if len(resp.Results) == 0 {
		return model.Song{}, fmt.Errorf("no match for %q", query)
	}
	song, ok := trustworthySong(resp.Results, query)
	if !ok {
		return model.Song{}, fmt.Errorf(
			"no trustworthy match for %q: results do not contain all query words; pass the full song object returned by search instead",
			query,
		)
	}
	return song, nil
}

func decodeSongs(raw any) ([]model.Song, error) {
	payload, err := json.Marshal(raw)
	if err != nil {
		return nil, err
	}
	var songs []model.Song
	if err := json.Unmarshal(payload, &songs); err == nil && len(songs) > 0 {
		return songs, nil
	}
	var song model.Song
	if err := json.Unmarshal(payload, &song); err != nil {
		return nil, fmt.Errorf("invalid song object: %w", err)
	}
	if song.ID == "" || song.Source == "" {
		return nil, errors.New("song needs at least id and source")
	}
	return []model.Song{song}, nil
}

// downloadManageTool cancels, retries or repairs tasks without making the
// agent scrape the downloads list and guess which endpoint to call.
func (s *mcpServer) downloadManageTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), ""))
	id := strings.TrimSpace(stringArg(args, "id"))
	switch action {
	case "cancel", "remove", "delete":
		if id == "" {
			return nil, errors.New("id is required")
		}
		if err := s.api.CancelDownload(ctx, id); err != nil {
			return nil, err
		}
		return map[string]any{"ok": true, "id": id}, nil
	case "retry":
		if id == "" {
			return nil, errors.New("id is required")
		}
		return s.api.RetryDownload(ctx, id)
	case "repair":
		if id == "" {
			return nil, errors.New("id is required; use action=repair_all for every task")
		}
		return s.api.RepairDownload(ctx, id)
	case "repair_all":
		queued, err := s.api.RepairDownloads(ctx)
		if err != nil {
			return nil, err
		}
		return map[string]any{"queued": queued}, nil
	default:
		return nil, fmt.Errorf("unknown download_manage action %q", action)
	}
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

// discoverTool exposes the browsing surfaces from the desktop home page so an
// agent can suggest charts or editorial playlists instead of only searching.
func (s *mcpServer) discoverTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), "recommend"))
	source := strings.TrimSpace(stringArg(args, "source"))
	id := strings.TrimSpace(stringArg(args, "id"))
	sources := stringListArg(args, "sources", "source")
	limit := intArg(args, "limit", 0)
	page := intArg(args, "page", 0)

	switch action {
	case "recommend", "recommendations":
		playlists, err := s.api.Recommend(ctx, firstNonEmpty(source, "netease"))
		if err != nil {
			return nil, err
		}
		return map[string]any{"playlists": playlists, "total": len(playlists)}, nil
	case "toplists", "charts":
		if id != "" {
			if source == "" {
				return nil, errors.New("source is required with id")
			}
			songs, err := s.api.TopListSongs(ctx, source, id)
			if err != nil {
				return nil, err
			}
			return map[string]any{"songs": songs, "total": len(songs)}, nil
		}
		groups, err := s.api.TopLists(ctx, sources)
		if err != nil {
			return nil, err
		}
		return map[string]any{"groups": groups}, nil
	case "categories":
		groups, err := s.api.Categories(ctx, sources)
		if err != nil {
			return nil, err
		}
		return map[string]any{"groups": groups}, nil
	case "category":
		if source == "" {
			return nil, errors.New("source is required")
		}
		playlists, err := s.api.CategoryPlaylists(ctx, source, id, page, limit)
		if err != nil {
			return nil, err
		}
		return map[string]any{"playlists": playlists, "total": len(playlists)}, nil
	case "hot", "hotsongs":
		songs, err := s.api.HotSongs(ctx, source, limit)
		if err != nil {
			return nil, err
		}
		return map[string]any{"songs": songs}, nil
	case "user", "mine":
		playlists, err := s.api.UserPlaylists(ctx, source)
		if err != nil {
			return nil, err
		}
		return map[string]any{"playlists": playlists}, nil
	default:
		return nil, fmt.Errorf("unknown discover action %q", action)
	}
}

// libraryEditTool changes either the display metadata overrides or the
// cover/lyrics sidecars of a local file. Audio data is never rewritten.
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

// exportM3UTool requires exactly one song source so a typo cannot silently fall
// back to "the queue" and overwrite a playlist the user already had.
func (s *mcpServer) exportM3UTool(ctx context.Context, args map[string]any) (any, error) {
	collection := stringArg(args, "collection")
	songsRaw := stringArg(args, "songs")
	songsFile := stringArg(args, "songsFile")
	fromQueue := boolArg(args, "queue", false)

	sources := 0
	for _, set := range []bool{collection != "", songsRaw != "", songsFile != "", fromQueue} {
		if set {
			sources++
		}
	}
	if sources != 1 {
		return nil, errors.New("exactly one of collection, queue, songs or songsFile is required")
	}

	name := stringArg(args, "name")
	var songs []model.Song
	switch {
	case collection != "":
		col, err := findCollection(ctx, s.api, collection)
		if err != nil {
			return nil, err
		}
		songs = col.Songs
		if name == "" {
			name = col.Name
		}
	case fromQueue:
		state, err := s.api.Queue(ctx)
		if err != nil {
			return nil, err
		}
		songs = state.Queue
		if name == "" {
			name = "播放队列"
		}
	default:
		raw := songsRaw
		if songsFile != "" {
			data, err := os.ReadFile(songsFile)
			if err != nil {
				return nil, err
			}
			raw = string(data)
		}
		parsed, err := loadSongsJSON(raw)
		if err != nil {
			return nil, err
		}
		songs = parsed
	}

	if len(songs) == 0 {
		return nil, errors.New("the chosen source has no songs")
	}
	if name == "" {
		name = "导出"
	}
	out, err := s.api.ExportM3U(ctx, name, songs)
	if err != nil {
		return nil, err
	}
	return map[string]any{
		"path":    out.Path,
		"dir":     out.Dir,
		"written": out.Written,
		"skipped": out.Skipped,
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
			songs, err := decodeSongs([]any{raw})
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

// mcpResources exposes the embedded agent skill through MCP itself, so an
// agent configured with only the MCP server (no CLI on PATH) can still read
// the tool-selection guide. The CLI `skill` command prints the same bytes.
func mcpResources() []map[string]any {
	return []map[string]any{{
		"uri":         skillResourceURI,
		"name":        "soundisle-skill",
		"title":       "Soundisle agent guide",
		"description": "Tool selection, song-object passing, strict download verification, playback/queue prerequisites, media toolbox and failure handling.",
		"mimeType":    "text/markdown",
	}}
}
