package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

var errTimeout = errors.New("timed out waiting for downloads")

// API wraps the core HTTP endpoints with typed helpers shared by the CLI and
// the MCP server.
type API struct {
	client *Client
}

func newAPI(client *Client) *API { return &API{client: client} }

type SearchGroup struct {
	Source    string           `json:"source"`
	Name      string           `json:"name"`
	Songs     []model.Song     `json:"songs,omitempty"`
	Playlists []model.Playlist `json:"playlists,omitempty"`
	Error     string           `json:"error,omitempty"`
	TookMs    int64            `json:"tookMs"`
}

type SearchResponse struct {
	Query   string        `json:"query"`
	Type    string        `json:"type"`
	Quality string        `json:"quality,omitempty"`
	Groups  []SearchGroup `json:"groups"`
	Results []model.Song  `json:"results,omitempty"`
	Total   int           `json:"total"`
	TookMs  int64         `json:"tookMs"`
}

type DownloadResponse struct {
	Tasks         []coreapi.DownloadTask `json:"tasks"`
	Total         int                    `json:"total"`
	Skipped       int                    `json:"skipped"`
	NeedsMetadata int                    `json:"needsMetadata,omitempty"`
}

type DownloadsResponse struct {
	Tasks      []coreapi.DownloadTask `json:"tasks"`
	Downloaded []string               `json:"downloaded"`
}

type LibraryResponse struct {
	Songs []model.Song `json:"songs"`
	Total int          `json:"total"`
}

type SourcesResponse struct {
	Sources      []coreapi.SourceInfo       `json:"sources"`
	Defaults     []string                   `json:"defaults"`
	Capabilities map[string]map[string]bool `json:"capabilities,omitempty"`
}

type HealthResponse struct {
	OK         bool    `json:"ok"`
	Version    string  `json:"version"`
	APIVersion string  `json:"apiVersion"`
	Uptime     float64 `json:"uptime"`
}

type ResolveResponse struct {
	URL            string `json:"url"`
	Ext            string `json:"ext"`
	Preview        bool   `json:"preview"`
	ExpiresIn      int    `json:"expiresIn"`
	Source         string `json:"source"`
	Fallback       bool   `json:"fallback"`
	ResolvedSource string `json:"resolvedSource"`
	ResolvedName   string `json:"resolvedName"`
	ResolvedArtist string `json:"resolvedArtist"`
}

func (a *API) Search(ctx context.Context, query string, sources []string, typ string, limit int, quality string) (SearchResponse, error) {
	values := url.Values{}
	values.Set("q", query)
	if typ != "" {
		values.Set("type", typ)
	}
	if limit > 0 {
		values.Set("limit", strconv.Itoa(limit))
	}
	if quality != "" {
		values.Set("quality", quality)
	}
	for _, source := range sources {
		for _, part := range strings.Split(source, ",") {
			if part = strings.TrimSpace(part); part != "" {
				values.Add("sources", part)
			}
		}
	}
	var out SearchResponse
	err := a.client.getJSON(ctx, "/api/v1/search", values, &out)
	return out, err
}

// DownloadOptions mirrors the quality parameters accepted by POST /api/v1/download.
type DownloadOptions struct {
	MinBitrate     int    `json:"minBitrate,omitempty"`
	PreferLossless bool   `json:"preferLossless,omitempty"`
	Profile        string `json:"profile,omitempty"`
	Format         string `json:"format,omitempty"`
	Tier           string `json:"tier,omitempty"`
	Bitrate        int    `json:"bitrate,omitempty"`
}

func (a *API) Download(ctx context.Context, songs []model.Song, opts DownloadOptions) (DownloadResponse, error) {
	var out DownloadResponse
	body := map[string]any{"songs": songs}
	if opts.MinBitrate > 0 {
		body["minBitrate"] = opts.MinBitrate
	}
	if opts.PreferLossless {
		body["preferLossless"] = true
	}
	if opts.Profile != "" {
		body["profile"] = opts.Profile
	}
	if opts.Format != "" {
		body["format"] = opts.Format
	}
	if opts.Tier != "" {
		body["tier"] = opts.Tier
	}
	if opts.Bitrate > 0 {
		body["bitrate"] = opts.Bitrate
	}
	err := a.client.postJSON(ctx, "/api/v1/download", body, &out)
	return out, err
}

func (a *API) Downloads(ctx context.Context) (DownloadsResponse, error) {
	var out DownloadsResponse
	err := a.client.getJSON(ctx, "/api/v1/downloads", nil, &out)
	return out, err
}

// CancelDownload removes a task from the list after checking that it exists,
// so a typo fails clearly instead of reporting a successful no-op.
func (a *API) CancelDownload(ctx context.Context, id string) error {
	current, err := a.Downloads(ctx)
	if err != nil {
		return err
	}
	for _, task := range current.Tasks {
		if task.ID == id {
			return a.DeleteDownload(ctx, id)
		}
	}
	return fmt.Errorf("download task %q not found", id)
}

// DeleteDownload removes a task from the list without deleting the audio file
// that already finished.
func (a *API) DeleteDownload(ctx context.Context, id string) error {
	return a.client.sendJSON(ctx, http.MethodDelete, downloadPath(id), nil, nil, nil)
}

// RetryDownload re-queues a failed or interrupted task.
func (a *API) RetryDownload(ctx context.Context, id string) (coreapi.DownloadTask, error) {
	var out coreapi.DownloadTask
	err := a.client.sendJSON(ctx, http.MethodPost, downloadPath(id)+"/retry", nil, nil, &out)
	return out, err
}

// RepairDownload fetches missing lyrics/cover for one finished task.
func (a *API) RepairDownload(ctx context.Context, id string) (coreapi.DownloadTask, error) {
	var out coreapi.DownloadTask
	err := a.client.sendJSON(ctx, http.MethodPost, downloadPath(id)+"/repair", nil, nil, &out)
	return out, err
}

// RepairDownloads queues sidecar repair for every finished task that still
// lacks lyrics or a cover. It returns how many tasks were queued.
func (a *API) RepairDownloads(ctx context.Context) (int, error) {
	var out struct {
		Queued int `json:"queued"`
	}
	err := a.client.postJSON(ctx, "/api/v1/downloads/repair", nil, &out)
	return out.Queued, err
}

func downloadPath(id string) string {
	return "/api/v1/downloads/" + url.PathEscape(id)
}

// Settings reads the installation preferences shared with the desktop app.
func (a *API) Settings(ctx context.Context) (coreapi.Settings, error) {
	var out coreapi.Settings
	err := a.client.getJSON(ctx, "/api/v1/settings", nil, &out)
	return out, err
}

// UpdateSettings replaces the whole settings object. Callers should read first
// and merge, because the core treats this as a full update.
func (a *API) UpdateSettings(ctx context.Context, settings coreapi.Settings) (coreapi.Settings, error) {
	var out coreapi.Settings
	err := a.client.sendJSON(ctx, http.MethodPut, "/api/v1/settings", nil, settings, &out)
	return out, err
}

// LibraryMeta overrides the display metadata of one local file. The audio
// file is not rewritten; the core stores the override next to the library.
func (a *API) LibraryMeta(ctx context.Context, path, name, artist, album string) (model.Song, error) {
	var out struct {
		Song model.Song `json:"song"`
	}
	body := map[string]any{"path": path, "name": name, "artist": artist, "album": album}
	err := a.client.sendJSON(ctx, http.MethodPatch, "/api/v1/library/meta", nil, body, &out)
	return out.Song, err
}

// LibraryAssets copies missing cover/lyrics for a local file from an online
// song and refreshes the library entry.
func (a *API) LibraryAssets(ctx context.Context, path string, song model.Song) (model.Song, error) {
	var out struct {
		Song model.Song `json:"song"`
	}
	err := a.client.postJSON(ctx, "/api/v1/library/assets", map[string]any{"path": path, "song": song}, &out)
	return out.Song, err
}

// Action calls one POST /api/v1/actions/<name> task endpoint. Responses are
// decoded as generic JSON objects so MCP tools can return structuredContent
// without another translation layer.
func (a *API) Action(ctx context.Context, name string, body map[string]any) (map[string]any, error) {
	if body == nil {
		body = map[string]any{}
	}
	var out map[string]any
	err := a.client.postJSON(ctx, "/api/v1/actions/"+name, body, &out)
	if err != nil {
		return nil, err
	}
	if out == nil {
		out = map[string]any{}
	}
	return out, nil
}

// decodeActionTasks turns the generic JSON tasks array of an action response
// back into typed download tasks for CLI output.
func decodeActionTasks(raw any) ([]coreapi.DownloadTask, error) {
	if raw == nil {
		return []coreapi.DownloadTask{}, nil
	}
	data, err := json.Marshal(raw)
	if err != nil {
		return nil, err
	}
	var tasks []coreapi.DownloadTask
	if err := json.Unmarshal(data, &tasks); err != nil {
		return nil, err
	}
	if tasks == nil {
		tasks = []coreapi.DownloadTask{}
	}
	return tasks, nil
}

func actionArgs(args map[string]any, keys ...string) map[string]any {
	body := map[string]any{}
	if args == nil {
		return body
	}
	for _, key := range keys {
		if value, ok := args[key]; ok && value != nil {
			body[key] = value
		}
	}
	return body
}

const (
	actionInputKeys      = "query|queries|songs|refs|playlist|toplist|album|sources|quality|limit"
	actionBatchInputKeys = "query|queries|songs|refs|playlist|toplist|album|sources|quality|limit|continueOnError|profile|format|tier|bitrate"
	actionPlayKeys       = "query|queries|songs|refs|playlist|toplist|album|sources|quality|limit|mode|startIndex|index|loop|profile|format|tier|bitrate|continueOnError|idempotencyKey"
	actionDownloadKeys   = "query|queries|songs|refs|playlist|toplist|album|sources|quality|limit|minBitrate|preferLossless|profile|format|tier|bitrate|wait|timeoutSeconds|dryRun|continueOnError|idempotencyKey"
	actionStreamKeys     = "query|queries|songs|refs|playlist|toplist|album|sources|quality|limit|profile|format|tier|bitrate|continueOnError"
	actionImportKeys     = "kind|text|path|content|name|create|sources|quality|limit|continueOnError|idempotencyKey"
	actionLibraryKeys    = "action|path|paths|name|artist|album|song|query|sources|quality|limit|apply|continueOnError|idempotencyKey"
	actionFindKeys       = "query|queries|type|sources|limit|quality"
)

func splitActionKeys(keys string) []string {
	return strings.Split(keys, "|")
}

// TopLists groups the charts offered by the requested sources.
func (a *API) TopLists(ctx context.Context, sources []string) ([]coreapi.TopListGroup, error) {
	values := url.Values{}
	for _, source := range sources {
		for _, part := range strings.Split(source, ",") {
			if part = strings.TrimSpace(part); part != "" {
				values.Add("sources", part)
			}
		}
	}
	var out struct {
		Groups []coreapi.TopListGroup `json:"groups"`
	}
	err := a.client.getJSON(ctx, "/api/v1/toplists", values, &out)
	return out.Groups, err
}

// TopListSongs returns the songs of one chart.
func (a *API) TopListSongs(ctx context.Context, source, id string) ([]model.Song, error) {
	values := url.Values{}
	values.Set("source", source)
	values.Set("id", id)
	var out struct {
		Songs []model.Song `json:"songs"`
	}
	err := a.client.getJSON(ctx, "/api/v1/toplist", values, &out)
	return out.Songs, err
}

// AlbumSongs returns the tracks of an online album.
func (a *API) AlbumSongs(ctx context.Context, source, id string) ([]model.Song, error) {
	values := url.Values{}
	values.Set("source", source)
	values.Set("id", id)
	var out struct {
		Songs []model.Song `json:"songs"`
	}
	err := a.client.getJSON(ctx, "/api/v1/album", values, &out)
	return out.Songs, err
}

// Categories groups the playlist categories offered by the requested sources.
func (a *API) Categories(ctx context.Context, sources []string) ([]coreapi.CategoryGroup, error) {
	values := url.Values{}
	for _, source := range sources {
		for _, part := range strings.Split(source, ",") {
			if part = strings.TrimSpace(part); part != "" {
				values.Add("sources", part)
			}
		}
	}
	var out struct {
		Groups []coreapi.CategoryGroup `json:"groups"`
	}
	err := a.client.getJSON(ctx, "/api/v1/categories", values, &out)
	return out.Groups, err
}

// CategoryPlaylists lists playlists inside one category, e.g. 华语流行.
func (a *API) CategoryPlaylists(ctx context.Context, source, id string, page, limit int) ([]model.Playlist, error) {
	values := url.Values{}
	values.Set("source", source)
	values.Set("id", id)
	if page > 0 {
		values.Set("page", strconv.Itoa(page))
	}
	if limit > 0 {
		values.Set("limit", strconv.Itoa(limit))
	}
	var out struct {
		Playlists []model.Playlist `json:"playlists"`
	}
	err := a.client.getJSON(ctx, "/api/v1/category", values, &out)
	return out.Playlists, err
}

// Recommend lists the source's editorial recommendations.
func (a *API) Recommend(ctx context.Context, source string) ([]model.Playlist, error) {
	values := url.Values{}
	if source != "" {
		values.Set("source", source)
	}
	var out struct {
		Playlists []model.Playlist `json:"playlists"`
	}
	err := a.client.getJSON(ctx, "/api/v1/recommend", values, &out)
	return out.Playlists, err
}

// HotSongs lists a source's current popular songs.
func (a *API) HotSongs(ctx context.Context, source string, limit int) ([]model.Song, error) {
	values := url.Values{}
	if source != "" {
		values.Set("source", source)
	}
	if limit > 0 {
		values.Set("limit", strconv.Itoa(limit))
	}
	var out struct {
		Songs []model.Song `json:"songs"`
	}
	err := a.client.getJSON(ctx, "/api/v1/hot", values, &out)
	return out.Songs, err
}

// UserPlaylists lists playlists saved in the signed-in account of a source.
func (a *API) UserPlaylists(ctx context.Context, source string) ([]model.Playlist, error) {
	values := url.Values{}
	if source != "" {
		values.Set("source", source)
	}
	var out struct {
		Playlists []model.Playlist `json:"playlists"`
	}
	err := a.client.getJSON(ctx, "/api/v1/user_playlists", values, &out)
	return out.Playlists, err
}

func (a *API) Library(ctx context.Context, query string, offset, limit int) (LibraryResponse, error) {
	values := url.Values{}
	if query != "" {
		values.Set("q", query)
	}
	if offset > 0 {
		values.Set("offset", strconv.Itoa(offset))
	}
	if limit > 0 {
		values.Set("limit", strconv.Itoa(limit))
	}
	var out LibraryResponse
	err := a.client.getJSON(ctx, "/api/v1/library", values, &out)
	return out, err
}

func (a *API) ScanLibrary(ctx context.Context) (LibraryResponse, error) {
	var out LibraryResponse
	err := a.client.postJSON(ctx, "/api/v1/library/scan", nil, &out)
	return out, err
}

// LibraryDuplicates lists local files that share an artist and title.
func (a *API) LibraryDuplicates(ctx context.Context) (coreapi.LibraryDuplicatesResponse, error) {
	var out coreapi.LibraryDuplicatesResponse
	err := a.client.getJSON(ctx, "/api/v1/library/duplicates", nil, &out)
	return out, err
}

// LibraryDedupe reports groups and, when apply is true, quarantines extras.
func (a *API) LibraryDedupe(ctx context.Context, apply bool) (coreapi.DedupeResult, error) {
	var out coreapi.DedupeResult
	err := a.client.postJSON(ctx, "/api/v1/library/dedupe", map[string]any{"apply": apply}, &out)
	return out, err
}

// LibraryTrash reports (and optionally applies) recoverable quarantine of
// explicit local files to *.trash. It never hard-deletes audio.
func (a *API) LibraryTrash(ctx context.Context, paths []string, apply bool) (coreapi.TrashResult, error) {
	var out coreapi.TrashResult
	err := a.client.postJSON(ctx, "/api/v1/library/trash", map[string]any{"paths": paths, "apply": apply}, &out)
	return out, err
}

// Cookies returns the per-source login cookies. The CLI only reports which
// sources are signed in; it never prints the cookie values.
func (a *API) Cookies(ctx context.Context) (map[string]string, error) {
	var out struct {
		Cookies map[string]string `json:"cookies"`
	}
	err := a.client.getJSON(ctx, "/api/v1/cookies", nil, &out)
	return out.Cookies, err
}

// Collections are the local playlists shown in the app. The favorites list is
// virtual and appears even when it has no explicit collection entry.
func (a *API) Collections(ctx context.Context) ([]coreapi.Collection, error) {
	var out struct {
		Collections []coreapi.Collection `json:"collections"`
	}
	err := a.client.getJSON(ctx, "/api/v1/collections", nil, &out)
	return out.Collections, err
}

func (a *API) Collection(ctx context.Context, id string) (coreapi.Collection, error) {
	var out coreapi.Collection
	err := a.client.getJSON(ctx, collectionPath(id), nil, &out)
	return out, err
}

func (a *API) CreateCollection(ctx context.Context, name string) (coreapi.Collection, error) {
	var out coreapi.Collection
	err := a.client.postJSON(ctx, "/api/v1/collections", map[string]any{"name": name}, &out)
	return out, err
}

func (a *API) RenameCollection(ctx context.Context, id, name string) (coreapi.Collection, error) {
	var out coreapi.Collection
	err := a.client.sendJSON(ctx, http.MethodPatch, collectionPath(id), nil, map[string]any{"name": name}, &out)
	return out, err
}

func (a *API) DeleteCollection(ctx context.Context, id string) error {
	return a.client.sendJSON(ctx, http.MethodDelete, collectionPath(id), nil, nil, nil)
}

func (a *API) AddCollectionSongs(ctx context.Context, id string, songs []model.Song) (coreapi.Collection, error) {
	var out coreapi.Collection
	err := a.client.postJSON(ctx, collectionPath(id)+"/songs", map[string]any{"songs": songs}, &out)
	return out, err
}

func (a *API) RemoveCollectionSong(ctx context.Context, id, source, songID string) (coreapi.Collection, error) {
	values := url.Values{}
	values.Set("source", source)
	values.Set("id", songID)
	var out coreapi.Collection
	err := a.client.sendJSON(ctx, http.MethodDelete, collectionPath(id)+"/songs", values, nil, &out)
	return out, err
}

func collectionPath(id string) string {
	return "/api/v1/collections/" + url.PathEscape(id)
}

func (a *API) Sources(ctx context.Context) (SourcesResponse, error) {
	var out SourcesResponse
	err := a.client.getJSON(ctx, "/api/v1/sources", nil, &out)
	return out, err
}

func (a *API) Health(ctx context.Context) (HealthResponse, error) {
	var out HealthResponse
	err := a.client.getJSON(ctx, "/api/v1/health", nil, &out)
	return out, err
}

func (a *API) Resolve(ctx context.Context, song model.Song) (ResolveResponse, error) {
	var out ResolveResponse
	err := a.client.postJSON(ctx, "/api/v1/play", map[string]any{"song": song}, &out)
	return out, err
}

func (a *API) PlayerState(ctx context.Context) (coreapi.PlayerSnapshot, error) {
	var out coreapi.PlayerSnapshot
	err := a.client.getJSON(ctx, "/api/v1/player", nil, &out)
	return out, err
}

func (a *API) PlayerCommand(ctx context.Context, action string, position, volume *float64) (coreapi.PlayerCommand, error) {
	var out coreapi.PlayerCommand
	body := map[string]any{"action": action}
	if position != nil {
		body["position"] = *position
	}
	if volume != nil {
		body["volume"] = *volume
	}
	err := a.client.postJSON(ctx, "/api/v1/player/commands", body, &out)
	return out, err
}

// QueueState mirrors GET /api/v1/queue.
type QueueState struct {
	Available     bool         `json:"available"`
	Playing       bool         `json:"playing"`
	Index         int          `json:"index"`
	Loop          string       `json:"loop"`
	Shuffle       bool         `json:"shuffle"`
	QueueLength   int          `json:"queueLength"`
	Queue         []model.Song `json:"queue"`
	Song          *model.Song  `json:"song"`
	LastCommandID int64        `json:"lastCommandId"`
}

func (a *API) Queue(ctx context.Context) (QueueState, error) {
	var out QueueState
	err := a.client.getJSON(ctx, "/api/v1/queue", nil, &out)
	return out, err
}

// QueueCommand sends one queue-editing action through the same brokered command
// channel the desktop app polls. index is nil for append/next, -1 for "after
// the current track" on insert.
func (a *API) QueueCommand(ctx context.Context, action string, songs []model.Song, index *int, loop string) (coreapi.PlayerCommand, error) {
	return a.QueueEdit(ctx, QueueEditRequest{Action: action, Songs: songs, Index: index, Loop: loop})
}

// QueueEditRequest is one queue mutation. Indices removes several positions in
// a single command, and Set replaces one entry in place.
type QueueEditRequest struct {
	Action  string
	Songs   []model.Song
	Index   *int
	Indices []int
	Loop    string
}

// QueueEdit sends a queue mutation through the brokered command channel.
func (a *API) QueueEdit(ctx context.Context, edit QueueEditRequest) (coreapi.PlayerCommand, error) {
	var out coreapi.PlayerCommand
	body := map[string]any{"action": edit.Action}
	if edit.Songs != nil {
		body["songs"] = edit.Songs
	}
	if edit.Index != nil {
		body["index"] = *edit.Index
	}
	if len(edit.Indices) > 0 {
		body["indices"] = edit.Indices
	}
	if edit.Loop != "" {
		body["loop"] = edit.Loop
	}
	err := a.client.postJSON(ctx, "/api/v1/player/commands", body, &out)
	return out, err
}

// WaitQueueApplied polls until the app reports that it applied the command, so
// a single CLI call can show the result instead of forcing a second queue read.
// A zero timeout uses the default budget; false means the app is still behind.
func (a *API) WaitQueueApplied(ctx context.Context, id int64, timeout time.Duration) (QueueState, bool) {
	if timeout <= 0 {
		timeout = 2500 * time.Millisecond
	}
	deadline := time.Now().Add(timeout)
	for {
		state, err := a.Queue(ctx)
		if err == nil && state.LastCommandID >= id {
			return state, true
		}
		if time.Now().After(deadline) {
			return state, false
		}
		select {
		case <-ctx.Done():
			return QueueState{}, false
		case <-time.After(80 * time.Millisecond):
		}
	}
}

// QueueShuffle asks the desktop app to turn shuffle on or off.
func (a *API) QueueShuffle(ctx context.Context, enabled bool) (coreapi.PlayerCommand, error) {
	var out coreapi.PlayerCommand
	err := a.client.postJSON(ctx, "/api/v1/player/commands", map[string]any{
		"action":  "queue_shuffle",
		"shuffle": enabled,
	}, &out)
	return out, err
}

// Wait blocks until every task id reaches a terminal state or the timeout
// expires. progress, when non-nil, is called after each poll. When ids is
// empty, it waits until no task is waiting or downloading.
func (a *API) Wait(ctx context.Context, ids []string, timeout int, progress func(DownloadsResponse)) (DownloadsResponse, error) {
	if timeout <= 0 {
		timeout = 600
	}
	deadline := time.Now().Add(time.Duration(timeout) * time.Second)
	wanted := map[string]bool{}
	for _, id := range ids {
		wanted[id] = true
	}
	for {
		out, err := a.Downloads(ctx)
		if err != nil {
			return out, err
		}
		if progress != nil {
			progress(out)
		}
		pending := false
		for _, task := range out.Tasks {
			if len(wanted) > 0 && !wanted[task.ID] {
				continue
			}
			switch task.Status {
			case "done", "failed", "canceled":
			default:
				pending = true
			}
		}
		if !pending {
			return out, nil
		}
		if time.Now().After(deadline) {
			return out, errTimeout
		}
		select {
		case <-ctx.Done():
			return out, ctx.Err()
		case <-time.After(time.Second):
		}
	}
}

// Event mirrors one entry of the core event stream. Data stays raw so the CLI
// and MCP server can forward it without knowing every payload shape.
type Event struct {
	Seq  int64           `json:"seq"`
	Type string          `json:"type"`
	At   string          `json:"at"`
	Data json.RawMessage `json:"data,omitempty"`
}

type EventsResponse struct {
	Events   []Event `json:"events"`
	Cursor   int64   `json:"cursor"`
	TimedOut bool    `json:"timedOut"`
}

// Events long-polls the core event endpoint. since=nil starts from live events;
// wait asks the server to hold the request open for a few seconds.
func (a *API) Events(ctx context.Context, since *int64, types []string, wait, limit int) (EventsResponse, error) {
	values := url.Values{}
	if since != nil {
		values.Set("since", strconv.FormatInt(*since, 10))
	}
	for _, typ := range types {
		if typ = strings.TrimSpace(typ); typ != "" {
			values.Add("type", typ)
		}
	}
	if wait > 0 {
		values.Set("wait", strconv.Itoa(wait))
	}
	if limit > 0 {
		values.Set("limit", strconv.Itoa(limit))
	}
	var out EventsResponse
	err := a.client.getJSON(ctx, "/api/v1/events/recent", values, &out)
	return out, err
}
