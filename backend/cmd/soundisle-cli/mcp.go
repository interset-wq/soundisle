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
			"instructions": "Soundisle music tools. Read the full guide with resources/read {uri:\"soundisle://skill\"} (the CLI can also print/install it via `soundisle-cli skill`). Key rules: pass the full song objects returned by search to download/queue instead of rebuilding them; keep quality=studio unless the user explicitly wants live/remix/accompaniment; never download results with extra.preview=true; verify downloads with wait_downloads or events instead of polling; check player_status before player_control because the desktop app must be running; queue indices are zero-based and replace works even when nothing is loaded; destructive actions (playlist delete, dedupe apply, library trash apply, cancel) need explicit user confirmation, and library trash renames to *.trash instead of hard-deleting; when setup looks broken call doctor before guessing. Bilibili results keep the video title as name and the UP主 as artist, with extra.needs_metadata=true; they cannot be downloaded until the user supplies a real song name and artist (rebuild the song object and set extra.meta_confirmed=true). Do not guess song metadata from video titles.",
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
	case "artist":
		return s.artistTool(ctx, args)
	case "playlists":
		return s.playlistsTool(ctx, args)
	case "history":
		if mode := stringArg(args, "mode"); mode == "stats" {
			return s.api.Stats(ctx)
		}
		return s.api.History(ctx, intArg(args, "limit", 50))
	case "rating":
		stars, hasStars := args["stars"].(float64)
		if !hasStars {
			return s.api.Ratings(ctx)
		}
		source := stringArg(args, "source")
		id := stringArg(args, "id")
		if source == "" || id == "" {
			return nil, errors.New("source and id are required to rate a song")
		}
		key := source + "\x00" + id
		if err := s.api.SetRating(ctx, key, int(stars)); err != nil {
			return nil, err
		}
		return map[string]any{"key": key, "rating": int(stars)}, nil
	case "export_m3u":
		return s.exportM3UTool(ctx, args)
	case "import_m3u":
		return s.importM3UTool(ctx, args)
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

// artistTool opens one artist. NetEase resolves by id; every other source
// aggregates search results by name, so name is required there.
func (s *mcpServer) artistTool(ctx context.Context, args map[string]any) (any, error) {
	action := strings.ToLower(firstNonEmpty(stringArg(args, "action"), "detail"))
	source := firstNonEmpty(stringArg(args, "source"), "netease")
	id := strings.TrimSpace(stringArg(args, "id"))
	name := strings.TrimSpace(stringArg(args, "name"))

	switch action {
	case "detail", "show", "artist":
		if id == "" && name == "" {
			return nil, errors.New("id or name is required")
		}
		return s.api.Artist(ctx, source, id, name)
	case "albums":
		if id == "" && name == "" {
			return nil, errors.New("id or name is required")
		}
		return s.api.ArtistAlbums(ctx, source, id, name,
			intArg(args, "page", 1), intArg(args, "limit", 24))
	default:
		return nil, fmt.Errorf("unknown artist action %q", action)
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
		"description": "Tool selection, song-object passing, strict download verification, playback/queue prerequisites and failure handling.",
		"mimeType":    "text/markdown",
	}}
}

func mcpTools() []mcpTool {
	return []mcpTool{
		{
			Name:        "search",
			Description: "Search songs across music sources. Results are ranked with studio recordings first; pass quality=studio to drop live/remix/ringtone versions.",
			InputSchema: objectSchema(map[string]any{
				"query":   stringProp("Search keywords, e.g. 周杰伦 七里香"),
				"sources": arrayProp("Source ids such as qq, kugou, netease. Defaults to the configured sources."),
				"type":    stringProp("song (default), playlist or album"),
				"limit":   numberProp("Maximum results (default 20)"),
				"quality": stringProp("studio to drop inferior versions"),
			}, "query"),
		},
		{
			Name:        "download",
			Description: "Download one or more songs. Provide query to pick the best studio match, or songs with explicit song objects from search. Strict matching prevents silently substituting a live/remix/unrelated track.",
			InputSchema: objectSchema(map[string]any{
				"query":          stringProp("Search keywords when songs is not supplied"),
				"songs":          songArrayProp("Explicit song objects returned by search"),
				"sources":        arrayProp("Source ids used for query search"),
				"limit":          numberProp("Candidates to search (default 10)"),
				"quality":        stringProp("studio (default) or any"),
				"minBitrate":     numberProp("Hard floor in kbps; versions below it fail instead of being saved"),
				"preferLossless": boolProp("Prefer flac/wav/ape when available (lossy is still used as fallback)"),
				"wait":           boolProp("Wait for completion before returning"),
				"timeoutSeconds": numberProp("Wait timeout (default 180)"),
			}),
		},
		{
			Name:        "downloads",
			Description: "List download tasks and whether the audio came from another source via fallback.",
			InputSchema: objectSchema(map[string]any{
				"status": stringProp("done, failed, waiting or downloading"),
			}),
		},
		{
			Name:        "download_manage",
			Description: "Manage download tasks without deleting audio files: cancel removes a task from the list, retry re-queues a failed or interrupted task, repair fetches missing lyrics/cover for one task, repair_all does it for every finished task that needs it.",
			InputSchema: objectSchema(map[string]any{
				"action": enumProp("cancel, retry, repair or repair_all", "cancel", "retry", "repair", "repair_all"),
				"id":     stringProp("Download task id from downloads"),
			}, "action"),
		},
		{
			Name:        "settings",
			Description: "Read or update installation preferences shared with the desktop app: download folder, filename template, asset caching, default search sources, preferred quality and theme. Updates merge onto the current values. Lyrics and covers live in the app's asset cache by default; exportAssetsToSongFolder writes .lrc/.cover files next to audio for other players.",
			InputSchema: objectSchema(map[string]any{
				"action":           enumProp("get (default) or update", "get", "update"),
				"downloadDir":      stringProp("Folder new downloads are written to"),
				"filenameTemplate": stringProp("File name pattern such as {artist} - {name}"),
				"embedLyrics":      boolProp("Download and cache lyrics/cover art"),
				"exportAssetsToSongFolder": boolProp(
					"Also write .lrc/.cover files next to downloaded audio",
				),
				"assetCacheDir": stringProp("Folder for cached lyrics/cover art"),
				"loudnessMode": enumProp(
					"Loudness normalisation: off, track or album",
					"off", "track", "album",
				),
				"loudnessTargetLufs": numberProp("Target loudness in LUFS (-18..-12)"),
				"sources":            arrayProp("Default search sources, e.g. qq, kugou, netease"),
				"preferredQuality":   stringProp("Preferred download quality, e.g. best or studio"),
				"themeMode":          enumProp("system, light or dark", "system", "light", "dark"),
			}),
		},
		{
			Name:        "discover",
			Description: "Browse like the desktop home page instead of only searching: recommendations, charts, chart songs, categories, category playlists, hot songs and the signed-in user's playlists. Combine with playlist/add or download using the returned objects.",
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("recommend (default), toplists, categories, category, hot or user", "recommend", "toplists", "categories", "category", "hot", "user"),
				"source":  stringProp("Source id such as netease, qq or kugou"),
				"sources": arrayProp("Sources for toplists/categories; defaults to the configured set"),
				"id":      stringProp("Chart id for toplists, or category id for category"),
				"page":    numberProp("Category page"),
				"limit":   numberProp("Maximum songs or playlists"),
			}),
		},
		{
			Name:        "artist",
			Description: "Open one artist like the app's artist page: profile, hot songs and albums. action=detail (default) returns the profile, up to 50 hot songs and the first album page; action=albums pages through the grid. NetEase is served by its public artist endpoints and accepts id (or name, which is resolved); every other source aggregates search results by name, so name is required there and the album grid is inferred from the songs. Pass the returned song objects to download or queue.",
			InputSchema: objectSchema(map[string]any{
				"action": enumProp("detail (default) or albums", "detail", "albums"),
				"source": stringProp("Source id; defaults to netease"),
				"id":     stringProp("Platform artist id (netease)"),
				"name":   stringProp("Artist name; also resolves the id when missing"),
				"page":   numberProp("Album page (default 1)"),
				"limit":  numberProp("Albums per page (default 24)"),
			}),
		},
		{
			Name:        "library",
			Description: "List the local music library, or rescan the configured folders.",
			InputSchema: objectSchema(map[string]any{
				"query":  stringProp("Filter local songs"),
				"offset": numberProp("Pagination offset"),
				"limit":  numberProp("Maximum songs (default 50)"),
				"scan":   boolProp("Rescan the music folders first"),
			}),
		},
		{
			Name:        "playlists",
			Description: "Manage the app's local playlists (collections). Use action=list to find ids, action=add with a query or explicit songs, and action=remove_song to take one song out. favorites is the built-in liked-songs playlist.",
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("list, show, create, rename, delete, add or remove_song", "list", "show", "create", "rename", "delete", "add", "remove_song"),
				"id":      stringProp("Playlist id from action=list"),
				"name":    stringProp("Playlist name for create or rename"),
				"query":   stringProp("Search keywords for add when songs is not supplied"),
				"songs":   songArrayProp("Explicit song objects from search for add"),
				"sources": arrayProp("Source ids used for add search"),
				"limit":   numberProp("Candidates to search (default 10)"),
				"quality": stringProp("studio (default) or any, for add search"),
				"songId":  stringProp("Song id to remove with remove_song"),
				"source":  stringProp("Song source for remove_song; inferred when unambiguous"),
			}, "action"),
		},
		{
			Name:        "history",
			Description: "Recent plays and play-count stats from the desktop player. Use mode=recent (default) for the latest entries and mode=stats for aggregated counts, e.g. to ground recommendations in what the user actually plays.",
			InputSchema: objectSchema(map[string]any{
				"mode":  enumProp("recent (default) or stats", "recent", "stats"),
				"limit": numberProp("Maximum recent entries (default 50)"),
			}),
		},
		{
			Name:        "rating",
			Description: "Read or write 1-5 star song ratings. Call with no stars to list every rated song (keys are source/id pairs, the same identity downloads and history use). Pass source, id and stars to rate a song; stars=0 clears the rating. Ratings are user data: only set one when the user asks for it.",
			InputSchema: objectSchema(map[string]any{
				"source": stringProp("Song source, e.g. qq or local (required with stars)"),
				"id":     stringProp("Song id (required with stars)"),
				"stars":  numberProp("1-5 to rate, 0 to clear; omit to list ratings"),
			}),
		},
		{
			Name:        "export_m3u",
			Description: "Write a song list as an extended .m3u8 playlist that other players (foobar2000, VLC, MusicPlayer2) can open. Pick exactly one source: collection (id or unique name), queue, or songs (a JSON array, either inline or a path on the core machine). The file lands in the core data directory under exports/ and the returned path is absolute.",
			InputSchema: objectSchema(map[string]any{
				"collection": stringProp("Collection id or unique name to export"),
				"queue":      boolProp("Export the current play queue"),
				"songs":      stringProp("JSON array of song objects to export"),
				"songsFile":  stringProp("Path on the core machine to a JSON song array file"),
				"name":       stringProp("Playlist name; defaults to the collection name or 播放队列"),
			}),
		},
		{
			Name:        "import_m3u",
			Description: "Read an .m3u/.m3u8 playlist file on the core machine and match its entries against the local library. Returns matched songs plus the entries that were not found, so the user can see what is missing. Nothing is saved unless create is passed, and only local files can match: online links are skipped and counted separately.",
			InputSchema: objectSchema(map[string]any{
				"path":   stringProp("Absolute path of the playlist file on the core machine"),
				"create": stringProp("Name of a new playlist to save the matched songs into; omit for a dry run"),
			}),
		},
		{
			Name:        "status",
			Description: "Show the core version, base URL, data directory and discovery file.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "doctor",
			Description: "Diagnose why a request may fail: core health, discovery file, data/download directory write access, library, desktop-app connection, available sources and login cookies. Failures are reported as checks instead of aborting the whole report.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "sources",
			Description: "List available music sources and the default search set.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "resolve",
			Description: "Resolve a song to a temporary playable stream URL and report whether another source was used.",
			InputSchema: objectSchema(map[string]any{
				"query":   stringProp("Search keywords when song is not supplied"),
				"song":    objectProp("Explicit song object from search"),
				"sources": arrayProp("Source ids used for query search"),
				"limit":   numberProp("Candidates to search (default 10)"),
			}),
		},
		{
			Name:        "player_status",
			Description: "Show what the open desktop app is playing: current song, play/pause, position, duration, volume and queue position.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "player_control",
			Description: "Control playback in the open desktop app. Use player_status first to check whether the app is connected.",
			InputSchema: objectSchema(map[string]any{
				"action":        enumProp("play, pause, toggle, next, previous, stop, seek or volume", "play", "pause", "toggle", "next", "previous", "stop", "seek", "volume"),
				"position":      numberProp("Seek target in seconds (only for seek)"),
				"volumePercent": numberProp("Volume percentage 0-100 (only for volume)"),
			}, "action"),
		},
		{
			Name:        "library_cleanup",
			Description: "Find duplicates or quarantine explicit local files. action=dedupe keeps the lossless/largest copy and renames extras to *.dup; action=trash renames the given paths to *.trash. Both default to a dry run; pass apply=true only after the user agrees. Trash never hard-deletes audio and rejects files outside the music roots.",
			InputSchema: objectSchema(map[string]any{
				"action": enumProp("duplicates (default), dedupe or trash", "duplicates", "dedupe", "trash"),
				"apply":  boolProp("With action=dedupe/trash, actually rename instead of dry run"),
				"paths":  arrayProp("Local paths or local: song ids for action=trash"),
			}),
		},
		{
			Name:        "library_edit",
			Description: "Edit one local track without rewriting audio: action=meta overrides artist/title/album in the library, action=complete fetches missing cover and lyrics from an online match. Accepts a filesystem path or the local: song id from library.",
			InputSchema: objectSchema(map[string]any{
				"action":  enumProp("meta (default) or complete", "meta", "complete"),
				"path":    stringProp("Absolute path or local: song id from library"),
				"songId":  stringProp("Alias for path"),
				"name":    stringProp("New title for action=meta"),
				"artist":  stringProp("New artist for action=meta"),
				"album":   stringProp("New album for action=meta"),
				"query":   stringProp("Online search keywords for action=complete; inferred from the local tags when omitted"),
				"sources": arrayProp("Sources for the complete search"),
				"song":    objectProp("Explicit online song object for action=complete"),
				"quality": stringProp("studio (default) or any, for the complete search"),
				"limit":   numberProp("Candidates to search (default 10)"),
			}),
		},
		{
			Name:        "wait_downloads",
			Description: "Wait until the given download ids finish, or until no download is active when ids is empty. Returns the final tasks and timedOut instead of making the agent poll.",
			InputSchema: objectSchema(map[string]any{
				"ids":            arrayProp("Download task ids to wait for; omit to wait for all active tasks"),
				"timeoutSeconds": numberProp("Wait timeout (default 180)"),
			}),
		},
		{
			Name:        "events",
			Description: "Read recent core events, or long-poll for new ones. Types are download.queued/started/progress/done/failed/canceled, playback.changed, settings.changed and collection.changed. Pass the returned cursor back as since so nothing is missed.",
			InputSchema: objectSchema(map[string]any{
				"since":       numberProp("Sequence number to resume after; omit for live-only"),
				"types":       arrayProp("Filter, e.g. download.done or a bare prefix like download"),
				"waitSeconds": numberProp("Long-poll seconds (0-25, default 0)"),
				"limit":       numberProp("Maximum events to return (default 200)"),
			}),
		},
		{
			Name:        "queue_status",
			Description: "Show the desktop app's playback queue: songs, current index, loop mode and shuffle. queue_control already returns the resulting queue, so use this only when you need a fresh read.",
			InputSchema: objectSchema(map[string]any{}),
		},
		{
			Name:        "queue_control",
			Description: "Edit the desktop app's queue and get the result back. action=replace with songs or query starts playing from scratch; append/insert add songs; set replaces one entry in place; remove takes index or indices; jump uses a zero-based index. Indexes are zero-based and match the queue array. Returns {command, applied, queue} so no follow-up queue_status is needed. Works even when nothing is playing.",
			InputSchema: objectSchema(map[string]any{
				"action":     enumProp("replace, append, insert, set, remove, jump, next, previous, shuffle or clear", "replace", "append", "insert", "set", "remove", "jump", "next", "previous", "shuffle", "clear"),
				"songs":      songArrayProp("Explicit song objects from search; batch replace/append/insert/set"),
				"query":      stringProp("Search keywords when songs is not supplied"),
				"sources":    arrayProp("Source ids for query search"),
				"limit":      numberProp("Candidates to search (default 10)"),
				"quality":    stringProp("studio (default) or any, for query search"),
				"index":      numberProp("Zero-based position for set/remove/jump, or insert position for insert"),
				"indices":    numberArrayProp("Remove several zero-based positions in one atomic edit"),
				"startIndex": numberProp("Start position for replace (default 0)"),
				"loop":       enumProp("Repeat mode applied with replace", "none", "playlist", "track"),
				"enabled":    boolProp("For shuffle: true to enable, false to disable; omit to toggle"),
			}, "action"),
		},
	}
}

func objectSchema(properties map[string]any, required ...string) map[string]any {
	schema := map[string]any{
		"type":       "object",
		"properties": properties,
	}
	if len(required) > 0 {
		schema["required"] = required
	}
	return schema
}

func stringProp(description string) map[string]any {
	return map[string]any{"type": "string", "description": description}
}

func numberProp(description string) map[string]any {
	return map[string]any{"type": "number", "description": description}
}

func enumProp(description string, values ...string) map[string]any {
	return map[string]any{
		"type":        "string",
		"description": description,
		"enum":        values,
	}
}

func boolProp(description string) map[string]any {
	return map[string]any{"type": "boolean", "description": description}
}

func arrayProp(description string) map[string]any {
	return map[string]any{
		"type":        "array",
		"description": description,
		"items":       map[string]any{"type": "string"},
	}
}

func songArrayProp(description string) map[string]any {
	return map[string]any{
		"type":        "array",
		"description": description,
		"items":       map[string]any{"type": "object"},
	}
}

func numberArrayProp(description string) map[string]any {
	return map[string]any{
		"type":        "array",
		"description": description,
		"items":       map[string]any{"type": "number"},
	}
}

func objectProp(description string) map[string]any {
	return map[string]any{"type": "object", "description": description}
}

func stringArg(args map[string]any, key string) string {
	if args == nil {
		return ""
	}
	if value, ok := args[key].(string); ok {
		return value
	}
	return ""
}

func intArg(args map[string]any, key string, fallback int) int {
	if args == nil {
		return fallback
	}
	switch value := args[key].(type) {
	case float64:
		return int(value)
	case int:
		return value
	case json.Number:
		if parsed, err := value.Int64(); err == nil {
			return int(parsed)
		}
	}
	return fallback
}

// numberArg differs from intArg by reporting whether the key was present, so
// callers can distinguish "0" from "not supplied".
func numberArg(args map[string]any, key string) (float64, bool) {
	if args == nil {
		return 0, false
	}
	switch value := args[key].(type) {
	case float64:
		return value, true
	case int:
		return float64(value), true
	case json.Number:
		if parsed, err := value.Float64(); err == nil {
			return parsed, true
		}
	}
	return 0, false
}

func boolArg(args map[string]any, key string, fallback bool) bool {
	if args == nil {
		return fallback
	}
	if value, ok := args[key].(bool); ok {
		return value
	}
	return fallback
}

func stringListArg(args map[string]any, keys ...string) []string {
	if args == nil {
		return nil
	}
	var out []string
	for _, key := range keys {
		switch value := args[key].(type) {
		case string:
			out = append(out, splitList(value)...)
		case []any:
			for _, item := range value {
				if text, ok := item.(string); ok && text != "" {
					out = append(out, text)
				}
			}
		case []string:
			out = append(out, value...)
		}
	}
	return out
}

// intListArg reads a numeric array such as queue_control indices, accepting the
// float64 and json.Number shapes a JSON-RPC client may produce.
func intListArg(args map[string]any, key string) []int {
	if args == nil {
		return nil
	}
	raw, ok := args[key].([]any)
	if !ok {
		return nil
	}
	out := make([]int, 0, len(raw))
	for _, item := range raw {
		switch value := item.(type) {
		case float64:
			out = append(out, int(value))
		case int:
			out = append(out, value)
		case json.Number:
			if parsed, err := value.Int64(); err == nil {
				out = append(out, int(parsed))
			}
		}
	}
	return out
}
