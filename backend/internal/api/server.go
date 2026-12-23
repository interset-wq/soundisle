package api

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/bilibili"
	"github.com/guohuiyuan/music-lib/kugou"
	"github.com/guohuiyuan/music-lib/model"
	"github.com/guohuiyuan/music-lib/netease"
	"github.com/guohuiyuan/music-lib/qq"
	"github.com/interset-wq/soundisle/backend/internal/appversion"
)

type Service struct {
	DataDir    string
	Token      string
	CoverToken string
	Store      *Store
	Streams    *StreamManager
	Library    *Library
	Downloads  *DownloadManager
	Player     *PlayerBroker
	History    *HistoryStore
	Events     *EventHub
	Loudness   *LoudnessAnalyzer
	Tools      *ToolJobManager
	Qualities  *QualityCatalog
	Exports    *ExportManager
	startedAt  time.Time

	// Headless is set when the core owns audio playback itself (--headless)
	// instead of relaying commands to the desktop app.
	Headless bool

	downloadEvents *downloadEventPublisher

	// providerHook lets tests replace provider construction with local fixtures
	// while exercising the real HTTP and service relay paths.
	providerHook func(source string) (*provider, error)
	Refs         *SongRefStore

	sourceHealthMu sync.Mutex
	sourceHealth   map[string]sourceHealthRecord

	actionCacheMu sync.Mutex
	actionCache   map[string]actionCacheEntry
}

func NewService(dataDir, authToken string) (*Service, error) {
	store, err := OpenStore(dataDir)
	if err != nil {
		return nil, err
	}
	streams := NewStreamManager(dataDir, store)
	library := NewLibrary(dataDir, store)
	s := &Service{
		DataDir: dataDir, Token: authToken, CoverToken: token(), Store: store, Streams: streams, Library: library,
		Downloads: NewDownloadManager(store, streams), Player: NewPlayerBroker(),
		History: NewHistoryStore(dataDir), Events: NewEventHub(eventBufferLimit),
		Loudness:     NewLoudnessAnalyzer(dataDir),
		Refs:         NewSongRefStore(),
		sourceHealth: map[string]sourceHealthRecord{},
		actionCache:  map[string]actionCacheEntry{},
		startedAt:    time.Now(),
	}
	s.Qualities = NewQualityCatalog(s.provider)
	s.Streams.SetQualityCatalog(s.Qualities)
	s.downloadEvents = newDownloadEventPublisher(s.Events)
	s.Downloads.SetNotifier(s.downloadEvents.handle)
	s.Tools = NewToolJobManager(store, library, s.Events)
	s.Exports = NewExportManager(s)
	_, _ = library.Scan()
	return s, nil
}

func (s *Service) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /api/health", s.handleHealth)
	mux.HandleFunc("GET /api/sources", s.handleSources)
	mux.HandleFunc("GET /api/sources/status", s.handleSourcesStatus)
	mux.HandleFunc("GET /api/settings", s.handleSettings)
	mux.HandleFunc("PUT /api/settings", s.handleUpdateSettings)
	mux.HandleFunc("GET /api/backup", s.handleBackup)
	mux.HandleFunc("POST /api/backup", s.handleBackup)
	mux.HandleFunc("GET /api/cookies", s.handleCookies)
	mux.HandleFunc("PUT /api/cookies", s.handleCookies)
	mux.HandleFunc("GET /api/search", s.handleSearch)
	mux.HandleFunc("GET /api/playlist", s.handlePlaylist)
	mux.HandleFunc("GET /api/album", s.handleAlbum)
	mux.HandleFunc("GET /api/toplists", s.handleTopLists)
	mux.HandleFunc("GET /api/toplist", s.handleTopListSongs)
	mux.HandleFunc("GET /api/categories", s.handleCategories)
	mux.HandleFunc("GET /api/category", s.handleCategory)
	mux.HandleFunc("GET /api/recommend", s.handleRecommend)
	mux.HandleFunc("GET /api/user_playlists", s.handleUserPlaylists)
	mux.HandleFunc("GET /api/hot", s.handleHotSongs)
	mux.HandleFunc("GET /api/parse", s.handleParse)
	mux.HandleFunc("POST /api/lyric", s.handleLyric)
	mux.HandleFunc("POST /api/play", s.handlePlay)
	mux.HandleFunc("GET /api/player", s.handlePlayerState)
	mux.HandleFunc("PUT /api/player", s.handlePlayerState)
	mux.HandleFunc("DELETE /api/player", s.handlePlayerState)
	mux.HandleFunc("GET /api/player/commands", s.handlePlayerCommands)
	mux.HandleFunc("POST /api/player/commands", s.handlePlayerCommands)
	mux.HandleFunc("GET /api/queue", s.handleQueue)
	mux.HandleFunc("POST /api/queue/replace", s.handleQueueReplace)
	mux.HandleFunc("POST /api/export/m3u", s.handleExportM3U)
	mux.HandleFunc("POST /api/import/m3u", s.handleImportM3U)
	mux.HandleFunc("POST /api/queue/append", s.handleQueueAppend)
	mux.HandleFunc("POST /api/queue/insert", s.handleQueueInsert)
	mux.HandleFunc("POST /api/queue/jump/{index}", s.handleQueueJump)
	mux.HandleFunc("POST /api/queue/{action}", s.handleQueueStep)
	mux.HandleFunc("DELETE /api/queue/{index}", s.handleQueueRemove)
	mux.HandleFunc("GET /api/history", s.handleHistory)
	mux.HandleFunc("GET /api/stats", s.handleStats)
	mux.HandleFunc("GET /api/events", s.handleEvents)
	mux.HandleFunc("GET /api/events/recent", s.handleRecentEvents)
	mux.HandleFunc("GET /api/stream/{token}", s.handleStream)
	mux.HandleFunc("GET /api/cover", s.handleCover)
	mux.HandleFunc("GET /api/cover/token", s.handleCoverToken)
	mux.HandleFunc("GET /api/library", s.handleLibrary)
	mux.HandleFunc("GET /api/library/inspect", s.handleLibraryInspect)
	mux.HandleFunc("POST /api/library/scan", s.handleScan)
	mux.HandleFunc("GET /api/library/stream", s.handleLibraryStream)
	mux.HandleFunc("GET /api/library/cover", s.handleLibraryCover)
	mux.HandleFunc("GET /api/loudness", s.handleLoudness)
	mux.HandleFunc("POST /api/loudness/queue", s.handleLoudnessQueue)
	mux.HandleFunc("DELETE /api/library", s.handleLibraryDelete)
	mux.HandleFunc("POST /api/library/delete", s.handleLibraryDeleteMany)
	mux.HandleFunc("PATCH /api/library/meta", s.handleLibraryMeta)
	mux.HandleFunc("POST /api/library/assets", s.handleLibraryAssets)
	mux.HandleFunc("GET /api/library/duplicates", s.handleLibraryDuplicates)
	mux.HandleFunc("POST /api/library/dedupe", s.handleLibraryDedupe)
	mux.HandleFunc("POST /api/library/trash", s.handleLibraryTrash)
	mux.HandleFunc("GET /api/tools/capabilities", s.handleToolCapabilities)
	mux.HandleFunc("POST /api/tools/runtime", s.handleToolRuntime)
	mux.HandleFunc("GET /api/exports", s.handleExports)
	mux.HandleFunc("POST /api/exports", s.handleExportCreate)
	mux.HandleFunc("POST /api/exports/preview", s.handleExportPreview)
	mux.HandleFunc("GET /api/exports/presets", s.handleExportPresets)
	mux.HandleFunc("POST /api/exports/presets", s.handleExportPresetSave)
	mux.HandleFunc("DELETE /api/exports/presets/{id}", s.handleExportPresetDelete)
	mux.HandleFunc("GET /api/exports/{id}", s.handleExportJob)
	mux.HandleFunc("POST /api/exports/{id}/cancel", s.handleExportCancel)
	mux.HandleFunc("POST /api/exports/{id}/retry", s.handleExportRetry)
	mux.HandleFunc("POST /api/tools/inspect", s.handleToolInspect)
	mux.HandleFunc("GET /api/tools/jobs", s.handleToolJobs)
	mux.HandleFunc("POST /api/tools/jobs", s.handleToolJobs)
	mux.HandleFunc("POST /api/tools/jobs/clear", s.handleToolJobClear)
	mux.HandleFunc("POST /api/tools/jobs/next", s.handleToolNextJob)
	mux.HandleFunc("GET /api/tools/jobs/{id}", s.handleToolJob)
	mux.HandleFunc("DELETE /api/tools/jobs/{id}", s.handleToolJob)
	mux.HandleFunc("POST /api/tools/jobs/{id}/{action}", s.handleToolJobAction)
	mux.HandleFunc("POST /api/tools/repair/preview", s.handleToolRepairPreview)
	mux.HandleFunc("POST /api/tools/repair/apply", s.handleToolRepairApply)
	mux.HandleFunc("GET /api/tools/repairs", s.handleToolRepairs)
	mux.HandleFunc("POST /api/tools/repairs/{id}/rollback", s.handleToolRepairRollback)
	mux.HandleFunc("POST /api/download", s.handleDownload)
	mux.HandleFunc("GET /api/downloads", s.handleDownloads)
	mux.HandleFunc("DELETE /api/downloads/{id}", s.handleDeleteDownload)
	mux.HandleFunc("POST /api/downloads/{id}/retry", s.handleRetryDownload)
	mux.HandleFunc("POST /api/downloads/{id}/repair", s.handleRepairDownload)
	mux.HandleFunc("POST /api/downloads/repair", s.handleRepairDownloads)
	mux.HandleFunc("GET /api/collections", s.handleCollections)
	mux.HandleFunc("POST /api/collections", s.handleCollections)
	mux.HandleFunc("GET /api/collections/{id}", s.handleCollection)
	mux.HandleFunc("PATCH /api/collections/{id}", s.handleCollection)
	mux.HandleFunc("DELETE /api/collections/{id}", s.handleCollection)
	mux.HandleFunc("POST /api/collections/{id}/songs", s.handleCollectionSongs)
	mux.HandleFunc("DELETE /api/collections/{id}/songs", s.handleCollectionSongs)
	mux.HandleFunc("POST /api/login/{source}/create", s.handleLoginCreate)
	mux.HandleFunc("POST /api/login/{source}/check", s.handleLoginCheck)
	mux.HandleFunc("GET /api/qualities", s.handleQualities)
	mux.HandleFunc("GET /api/version", s.handleVersion)
	mux.HandleFunc("GET /api/openapi.json", s.handleOpenAPI)
	// Task-oriented action layer used by MCP, CLI shortcuts and agents. Raw
	// endpoints above keep their existing contracts and fidelity.
	mux.HandleFunc("POST /api/actions/find", s.handleActionFind)
	mux.HandleFunc("POST /api/actions/resolve", s.handleActionResolve)
	mux.HandleFunc("POST /api/actions/play", s.handleActionPlay)
	mux.HandleFunc("POST /api/actions/download", s.handleActionDownload)
	mux.HandleFunc("POST /api/actions/stream", s.handleActionStream)
	mux.HandleFunc("POST /api/actions/import", s.handleActionImport)
	mux.HandleFunc("POST /api/actions/library", s.handleActionLibrary)
	// External clients target the versioned prefix. Rewriting happens before
	// auth so the unauthenticated paths (/health, /version, /openapi.json)
	// stay public at the same stable /api/v1 prefix.
	return s.withVersionPrefix(s.withAuth(mux))
}

// APIVersion is the only HTTP API prefix since v2.0.0. The unversioned /api
// alias was retired after its 1.x deprecation window.
const APIVersion = "v1"

//go:embed openapi.json
var openAPIDocument []byte

func (s *Service) withVersionPrefix(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		prefix := "/api/" + APIVersion
		if r.URL.Path == prefix || strings.HasPrefix(r.URL.Path, prefix+"/") {
			rest := strings.TrimPrefix(r.URL.Path, prefix)
			clone := r.Clone(r.Context())
			clone.URL.Path = "/api" + rest
			if r.URL.RawPath != "" {
				clone.URL.RawPath = ""
			}
			next.ServeHTTP(w, clone)
			return
		}
		if r.URL.Path == "/api" || strings.HasPrefix(r.URL.Path, "/api/") {
			writeJSON(w, http.StatusNotFound, map[string]any{
				"error":      "unversioned /api alias was removed in v2.0.0; use /api/v1",
				"code":       "not_found",
				"hint":       "Use the versioned /api/v1 prefix (for example /api/v1/health).",
				"nextAction": "use_versioned_api",
			})
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Service) withAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		path := r.URL.Path
		// Stream and embedded-local-file URLs carry their own capability token or
		// are only reachable from the loopback interface (audio players cannot
		// always attach custom headers).
		if strings.HasPrefix(path, "/api/stream/") || path == "/api/library/stream" {
			next.ServeHTTP(w, r)
			return
		}
		if path == "/api/health" {
			s.handleHealth(w, r)
			return
		}
		if path == "/api/version" || path == "/api/openapi.json" {
			next.ServeHTTP(w, r)
			return
		}
		token := r.Header.Get("X-Music-Token")
		if token == "" {
			token = r.URL.Query().Get("token")
		}
		if token == "" {
			writeError(w, http.StatusUnauthorized, "unauthorized")
			return
		}
		if token != s.Token {
			// MPRIS and media notifications need image URLs, but those URLs are
			// visible to other session processes. The cover token is read-only
			// and only valid on the two cover endpoints.
			coverPath := path == "/api/cover" || path == "/api/library/cover"
			if !coverPath || s.CoverToken == "" || token != s.CoverToken {
				writeError(w, http.StatusUnauthorized, "unauthorized")
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

// Version matches app/pubspec.yaml X.Y.Z through internal/appversion.
const Version = appversion.Version

// handleVersion reports the core release and the stable API prefix. It is
// unauthenticated so clients can discover compatibility before reading the
// token from the discovery file.
func (s *Service) handleVersion(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"name":       "soundisle-core",
		"version":    Version,
		"apiVersion": APIVersion,
	})
}

func (s *Service) handleOpenAPI(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_, _ = w.Write(openAPIDocument)
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

// errorCodeForStatus maps a raw HTTP failure to a stable additive code while
// keeping the original human-readable `error` string for existing clients.
func errorCodeForStatus(status int, message string) (code, hint, nextAction string) {
	lower := strings.ToLower(message)
	switch status {
	case http.StatusBadRequest:
		return "invalid_arguments", "Check the required parameters and their formats.", "fix_request"
	case http.StatusUnauthorized:
		return "unauthorized", "Send X-Music-Token or use the discovery file token.", "authenticate"
	case http.StatusForbidden:
		return "forbidden", "The configured token or local policy rejected this request.", "check_permissions"
	case http.StatusNotFound:
		return "not_found", "Check the path and resource ids.", "check_resource"
	case http.StatusMethodNotAllowed:
		return "method_not_allowed", "Use the HTTP method documented in /api/v1/openapi.json.", "fix_request"
	case http.StatusConflict:
		return "conflict", "Inspect current state and retry with updated identifiers.", "refresh_state"
	case http.StatusUnprocessableEntity:
		if strings.Contains(lower, "unsupported") {
			return "unsupported_feature", "Choose a source that supports this feature; see /api/v1/sources.", "choose_source"
		}
		return "invalid_request", "Fix the request fields and retry.", "fix_request"
	case http.StatusTooManyRequests:
		return "rate_limited", "Wait before retrying; avoid tight retry loops.", "retry_later"
	case http.StatusBadGateway:
		return "upstream_error", "The source or audio provider failed; retry, choose another source, or check your network.", "retry_or_switch_source"
	case http.StatusServiceUnavailable:
		return "service_unavailable", "The player or an optional component is unavailable; check /api/v1/health and doctor.", "check_service"
	case http.StatusInsufficientStorage:
		return "insufficient_space", "Free space on the destination or choose another destination.", "free_space"
	default:
		if status >= 500 {
			return "internal_error", "Check core logs and retry; report persistent failures with /api/v1/openapi.json details.", "check_logs"
		}
		return "request_failed", "Review the error message and retry.", "retry"
	}
}

func writeError(w http.ResponseWriter, status int, message string) {
	code, hint, nextAction := errorCodeForStatus(status, message)
	writeJSON(w, status, map[string]any{
		"error":      message,
		"code":       code,
		"hint":       hint,
		"nextAction": nextAction,
	})
}

func decodeJSON(r *http.Request, dst any) error {
	defer r.Body.Close()
	dec := json.NewDecoder(io.LimitReader(r.Body, 4<<20))
	return dec.Decode(dst)
}

func (s *Service) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":         true,
		"version":    Version,
		"apiVersion": APIVersion,
		"uptime":     time.Since(s.startedAt).Seconds(),
	})
}

func (s *Service) handleSources(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"sources":      SourceInfos(),
		"defaults":     s.Store.Settings().DefaultSearch,
		"capabilities": SourceCapabilityMatrix(),
	})
}

func (s *Service) handleSourcesStatus(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	sources := append([]string{}, q["sources"]...)
	sources = append(sources, q["source"]...)
	probe := q.Get("probe") == "1" || q.Get("probe") == "true"
	refresh := q.Get("refresh") == "1" || q.Get("refresh") == "true"
	statuses := s.SourceStatuses(sources, probe, refresh)
	writeJSON(w, http.StatusOK, map[string]any{
		"sources":              statuses,
		"total":                len(statuses),
		"probedAt":             time.Now().UTC(),
		"probeFreshForSeconds": 600,
	})
}

func (s *Service) handleSettings(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.Store.Settings())
}

func (s *Service) handleUpdateSettings(w http.ResponseWriter, r *http.Request) {
	var next Settings
	if err := decodeJSON(r, &next); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	updated, err := s.Store.UpdateSettings(next)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	// Agents and other clients watch this stream to learn about UI-side
	// changes (for example a new download folder) without re-reading settings.
	s.Events.Publish("settings.changed", updated)
	writeJSON(w, http.StatusOK, updated)
}

func (s *Service) handleCookies(w http.ResponseWriter, r *http.Request) {
	if r.Method == http.MethodGet {
		writeJSON(w, http.StatusOK, map[string]any{"cookies": s.Store.Cookies()})
		return
	}
	var payload struct {
		Source string `json:"source"`
		Value  string `json:"value"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := s.Store.SetCookie(payload.Source, payload.Value); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *Service) handleSearch(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	sources := q["sources"]
	if len(sources) == 0 {
		sources = q["source"]
	}
	limit, _ := strconv.Atoi(q.Get("limit"))
	resp := s.Search(r.Context(), q.Get("q"), q.Get("type"), sources, limit, q.Get("quality"))
	writeJSON(w, http.StatusOK, resp)
}

func (s *Service) handlePlaylist(w http.ResponseWriter, r *http.Request) {
	source, id := r.URL.Query().Get("source"), r.URL.Query().Get("id")
	if source == "" || id == "" {
		writeError(w, http.StatusBadRequest, "source and id are required")
		return
	}
	detail, err := s.PlaylistSongs(source, id)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, detail)
}

func (s *Service) handleAlbum(w http.ResponseWriter, r *http.Request) {
	source, id := r.URL.Query().Get("source"), r.URL.Query().Get("id")
	if source == "" || id == "" {
		writeError(w, http.StatusBadRequest, "source and id are required")
		return
	}
	detail, err := s.AlbumSongs(source, id)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, detail)
}

func (s *Service) handleTopLists(w http.ResponseWriter, r *http.Request) {
	sources := r.URL.Query()["sources"]
	writeJSON(w, http.StatusOK, map[string]any{"groups": s.TopLists(r.Context(), sources)})
}

func (s *Service) handleTopListSongs(w http.ResponseWriter, r *http.Request) {
	source, id := r.URL.Query().Get("source"), r.URL.Query().Get("id")
	if id == "" {
		id = r.URL.Query().Get("toplist_id")
	}
	if source == "" || id == "" {
		writeError(w, http.StatusBadRequest, "source and id are required")
		return
	}
	songs, err := s.TopListSongs(source, id)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"songs": songs, "total": len(songs)})
}

func (s *Service) handleCategories(w http.ResponseWriter, r *http.Request) {
	sources := r.URL.Query()["sources"]
	writeJSON(w, http.StatusOK, map[string]any{"groups": s.Categories(r.Context(), sources)})
}

func (s *Service) handleCategory(w http.ResponseWriter, r *http.Request) {
	source, id := r.URL.Query().Get("source"), r.URL.Query().Get("id")
	if id == "" {
		id = r.URL.Query().Get("category_id")
	}
	// An empty id is valid: several sources expose their "全部" bucket that way
	// and their provider falls back to the default category.
	if source == "" {
		writeError(w, http.StatusBadRequest, "source is required")
		return
	}
	page, _ := strconv.Atoi(r.URL.Query().Get("page"))
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	lists, err := s.CategoryPlaylists(source, id, page, limit)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"playlists": lists, "total": len(lists)})
}

func sourceName(source string) string {
	if info, ok := sourceInfo(source); ok {
		return info.Name
	}
	return source
}

func (s *Service) handleRecommend(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if raw := q["sources"]; len(raw) > 0 {
		groups := make([]map[string]any, 0)
		for _, source := range normalizeSources(raw) {
			group := map[string]any{"source": source, "name": source, "playlists": []model.Playlist{}}
			if info, ok := sourceInfo(source); ok {
				group["name"] = info.Name
			}
			if !Supports(source, FeatureRecommend) {
				group["skipped"] = true
				group["skipReason"] = firstNonEmpty(sourceName(source), source) + " 不支持推荐歌单"
				groups = append(groups, group)
				continue
			}
			lists, err := s.Recommend(source)
			if err != nil {
				group["error"] = err.Error()
			} else {
				group["playlists"] = lists
			}
			groups = append(groups, group)
		}
		writeJSON(w, http.StatusOK, map[string]any{"groups": groups})
		return
	}
	source := q.Get("source")
	if source == "" {
		source = "netease"
	}
	lists, err := s.Recommend(source)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"playlists": lists, "total": len(lists)})
}

func (s *Service) handleUserPlaylists(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if raw := q["sources"]; len(raw) > 0 {
		groups := make([]map[string]any, 0)
		for _, source := range normalizeSources(raw) {
			group := map[string]any{"source": source, "name": source, "playlists": []model.Playlist{}}
			if info, ok := sourceInfo(source); ok {
				group["name"] = info.Name
			}
			if !Supports(source, FeatureUserPlaylists) {
				group["skipped"] = true
				group["skipReason"] = firstNonEmpty(sourceName(source), source) + " 不支持个人歌单"
				groups = append(groups, group)
				continue
			}
			lists, err := s.UserPlaylists(source)
			if err != nil {
				group["error"] = err.Error()
			} else {
				group["playlists"] = lists
			}
			groups = append(groups, group)
		}
		writeJSON(w, http.StatusOK, map[string]any{"groups": groups})
		return
	}
	source := q.Get("source")
	lists, err := s.UserPlaylists(source)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"playlists": lists})
}

func (s *Service) handleHotSongs(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	limit, _ := strconv.Atoi(q.Get("limit"))
	if raw := q["sources"]; len(raw) > 0 {
		groups := make([]map[string]any, 0)
		for _, source := range normalizeSources(raw) {
			group := map[string]any{"source": source, "name": source, "songs": []model.Song{}}
			if info, ok := sourceInfo(source); ok {
				group["name"] = info.Name
			}
			if !Supports(source, FeatureHotSongs) {
				group["skipped"] = true
				group["skipReason"] = firstNonEmpty(sourceName(source), source) + " 不支持热门歌曲"
				groups = append(groups, group)
				continue
			}
			songs, err := s.HotSongs(source, limit)
			if err != nil {
				group["error"] = err.Error()
			} else {
				group["songs"] = songs
			}
			groups = append(groups, group)
		}
		writeJSON(w, http.StatusOK, map[string]any{"groups": groups})
		return
	}
	source := q.Get("source")
	songs, err := s.HotSongs(source, limit)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"songs": songs})
}

func (s *Service) handleParse(w http.ResponseWriter, r *http.Request) {
	detail, err := s.ParseLink(r.URL.Query().Get("url"))
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, detail)
}

type songRequest struct {
	Song    model.Song `json:"song"`
	Profile string     `json:"profile,omitempty"`
	Format  string     `json:"format,omitempty"`
	Tier    string     `json:"tier,omitempty"`
	Bitrate int        `json:"bitrate,omitempty"`
}

func (s *Service) handleLyric(w http.ResponseWriter, r *http.Request) {
	var req songRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if req.Song.Source == "" {
		req.Song.Source = r.URL.Query().Get("source")
	}
	lrc, err := s.Lyrics(req.Song.Source, req.Song)
	if err != nil {
		if writeCapabilityAwareError(w, err) {
			return
		}
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"lrc": lrc})
}

func (s *Service) handlePlay(w http.ResponseWriter, r *http.Request) {
	var req songRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	opts := s.effectivePlaybackQuality()
	if req.Profile != "" {
		opts.Profile = req.Profile
	}
	if req.Format != "" {
		opts.Format = req.Format
	}
	if req.Tier != "" {
		opts.Tier = req.Tier
	}
	if req.Bitrate > 0 {
		opts.Bitrate = req.Bitrate
	}
	opts, err := validateQualityOptions(opts)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Minute)
	defer cancel()
	entry, token, err := s.Streams.ResolveWithOptions(ctx, req.Song, opts)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	report := reportFromEntry(entry, opts)
	writeJSON(w, http.StatusOK, map[string]any{
		"url":             "/api/v1/stream/" + token,
		"ext":             entry.Ext,
		"preview":         entry.Preview,
		"expiresIn":       int(streamTTL.Seconds()),
		"source":          req.Song.Source,
		"fallback":        entry.FallbackSource != "",
		"resolvedSource":  entry.FallbackSource,
		"resolvedName":    entry.FallbackName,
		"resolvedArtist":  entry.FallbackArtist,
		"resolvedCover":   entry.FallbackCover,
		"quality":         report,
		"qualityProfile":  report.Profile,
		"requestedFormat": report.RequestedFormat,
		"chosenTier":      report.ChosenTier,
		"sourceFormat":    report.SourceFormat,
		"outputFormat":    report.OutputFormat,
		"bitrate":         report.Bitrate,
		"sizeBytes":       report.SizeBytes,
		"downgraded":      report.Downgraded,
		"upgraded":        report.Upgraded,
		"transcodeNeeded": report.TranscodeNeeded,
		"fallbackSteps":   report.FallbackSteps,
		"qualityReason":   report.Reason,
	})
}

func (s *Service) handleStream(w http.ResponseWriter, r *http.Request) {
	s.Streams.Serve(w, r, r.PathValue("token"))
}

// handleCoverToken hands the app a read-only credential for cover URLs. It is
// fetched with the main token; the cover token itself cannot call any other
// endpoint, so exposing it through MPRIS metadata does not leak control.
func (s *Service) handleCoverToken(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"token": s.CoverToken})
}

func (s *Service) handleCover(w http.ResponseWriter, r *http.Request) {
	raw := r.URL.Query().Get("url")
	source := r.URL.Query().Get("source")
	if raw == "" {
		http.Error(w, "url is required", http.StatusBadRequest)
		return
	}
	parsed, err := url.Parse(raw)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") {
		http.Error(w, "invalid url", http.StatusBadRequest)
		return
	}
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, raw, nil)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadRequest)
		return
	}
	for k, values := range sourceHeaders(source) {
		for _, v := range values {
			req.Header.Add(k, v)
		}
	}
	if cookie := s.Store.Cookie(source); cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	client := &http.Client{Timeout: 20 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		http.Error(w, "cover fetch failed", http.StatusBadGateway)
		return
	}
	if ct := resp.Header.Get("Content-Type"); ct != "" {
		w.Header().Set("Content-Type", ct)
	}
	w.Header().Set("Cache-Control", "public, max-age=86400")
	_, _ = io.Copy(w, io.LimitReader(resp.Body, 12<<20))
}

func (s *Service) handleLibrary(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query().Get("q")
	offset, _ := strconv.Atoi(r.URL.Query().Get("offset"))
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	songs := s.Library.Songs(query, offset, limit)
	writeJSON(w, http.StatusOK, map[string]any{"songs": songs, "total": s.Library.Count()})
}

// handleLibraryInspect reads tags for a single file without adding it to the
// library. It backs MPRIS OpenUri metadata for files that were never scanned.
func (s *Service) handleLibraryInspect(w http.ResponseWriter, r *http.Request) {
	path := strings.TrimSpace(r.URL.Query().Get("path"))
	if path == "" {
		writeError(w, http.StatusBadRequest, "path is required")
		return
	}
	song, err := s.Library.Inspect(path)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"song": song})
}

func (s *Service) handleScan(w http.ResponseWriter, r *http.Request) {
	songs, err := s.Library.Scan()
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"songs": songs, "total": len(songs)})
}

func (s *Service) handleLibraryStream(w http.ResponseWriter, r *http.Request) {
	s.Library.ServeFile(w, r)
}

func (s *Service) handleLibraryCover(w http.ResponseWriter, r *http.Request) {
	s.Library.ServeCover(w, r)
}

// handleLoudness reports the playback gain that brings one file (or the album
// it belongs to) to the configured target loudness. It always answers with a
// JSON body: `measured: false` means the core cannot decode the format, and the
// client then plays at the user's volume.
func (s *Service) handleLoudness(w http.ResponseWriter, r *http.Request) {
	path := strings.TrimSpace(r.URL.Query().Get("path"))
	if path == "" {
		writeError(w, http.StatusBadRequest, "path is required")
		return
	}
	if !s.Library.Within(path) {
		writeError(w, http.StatusForbidden, "path is outside the library")
		return
	}
	mode := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("mode")))
	if mode != "album" {
		mode = "track"
	}
	target := s.Store.Settings().LoudnessTarget
	if target == 0 {
		target = -14
	}
	if target > -12 {
		target = -12
	}
	if target < -18 {
		target = -18
	}
	report, ok := s.Loudness.Report(path, mode, target)
	if !ok {
		writeJSON(w, http.StatusOK, map[string]any{"gainDb": 0, "measured": false})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"gainDb":         report.Gain,
		"integratedLufs": report.Integrated,
		"peakDb":         report.Peak,
		"measured":       true,
	})
}

// handleLoudnessQueue reports one gain for a play queue so relative dynamics
// inside a playlist stay intact. Bodies carry the queue's local paths.
func (s *Service) handleLoudnessQueue(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Paths []string `json:"paths"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if len(payload.Paths) == 0 {
		writeError(w, http.StatusBadRequest, "paths is required")
		return
	}
	if len(payload.Paths) > 1000 {
		writeError(w, http.StatusBadRequest, "too many paths (max 1000)")
		return
	}
	for _, path := range payload.Paths {
		if !s.Library.Within(path) {
			writeError(w, http.StatusForbidden, "path is outside the library")
			return
		}
	}
	target := s.Store.Settings().LoudnessTarget
	if target == 0 {
		target = -14
	}
	if target > -12 {
		target = -12
	}
	if target < -18 {
		target = -18
	}
	report, measured, ok := s.Loudness.QueueReport(payload.Paths, target)
	if !ok {
		writeJSON(w, http.StatusOK, map[string]any{
			"gainDb": 0, "measured": false, "measuredTracks": 0,
			"queueTracks": len(payload.Paths),
		})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"gainDb":         report.Gain,
		"queueLufs":      report.Integrated,
		"peakDb":         report.Peak,
		"measured":       true,
		"measuredTracks": measured,
		"queueTracks":    len(payload.Paths),
	})
}

func (s *Service) handleLibraryDelete(w http.ResponseWriter, r *http.Request) {
	path := r.URL.Query().Get("path")
	if path == "" {
		writeError(w, http.StatusBadRequest, "path is required")
		return
	}
	if err := s.Library.Delete(path); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

// handleLibraryDeleteMany backs multi-select deletion in the local library.
func (s *Service) handleLibraryDeleteMany(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Paths []string `json:"paths"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if len(payload.Paths) == 0 {
		writeError(w, http.StatusBadRequest, "paths is required")
		return
	}
	if len(payload.Paths) > 500 {
		writeError(w, http.StatusBadRequest, "一次最多删除 500 首")
		return
	}
	deleted, failed := s.Library.DeleteMany(payload.Paths)
	writeJSON(w, http.StatusOK, map[string]any{"deleted": deleted, "failed": failed})
}

// handleLibraryMeta edits the display metadata of a local track. The audio
// file is left untouched; overrides are stored in the app database.
func (s *Service) handleLibraryMeta(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Path   string `json:"path"`
		Name   string `json:"name"`
		Artist string `json:"artist"`
		Album  string `json:"album"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if strings.TrimSpace(payload.Path) == "" {
		writeError(w, http.StatusBadRequest, "path is required")
		return
	}
	song, err := s.UpdateLocalMeta(payload.Path, payload.Name, payload.Artist, payload.Album)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"song": song})
}

// handleLibraryAssets fills in missing cover/lyrics for a local file from an
// online song chosen by the user.
func (s *Service) handleLibraryAssets(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Path string     `json:"path"`
		Song model.Song `json:"song"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if strings.TrimSpace(payload.Path) == "" {
		writeError(w, http.StatusBadRequest, "path is required")
		return
	}
	song, err := s.ApplyLocalAssets(payload.Path, payload.Song)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"song": song})
}

func (s *Service) handleDownload(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Songs          []model.Song `json:"songs"`
		Song           *model.Song  `json:"song"`
		MinBitrate     int          `json:"minBitrate"`
		PreferLossless bool         `json:"preferLossless"`
		Profile        string       `json:"profile"`
		Format         string       `json:"format"`
		Tier           string       `json:"tier"`
		Bitrate        int          `json:"bitrate"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if payload.Song != nil {
		payload.Songs = append(payload.Songs, *payload.Song)
	}
	if len(payload.Songs) == 0 {
		writeError(w, http.StatusBadRequest, "songs is required")
		return
	}
	opts, err := validateQualityOptions(QualityOptions{
		MinBitrate: payload.MinBitrate, PreferLossless: payload.PreferLossless,
		Profile: payload.Profile, Format: payload.Format,
		Tier: payload.Tier, Bitrate: payload.Bitrate,
	})
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	opts = s.effectiveDownloadQuality(opts)
	accepted := make([]model.Song, 0, len(payload.Songs))
	needsMetadata := 0
	for _, song := range payload.Songs {
		if bilibiliDownloadReady(song) {
			accepted = append(accepted, song)
		} else {
			needsMetadata++
		}
	}
	if len(accepted) == 0 && needsMetadata > 0 {
		writeError(w, http.StatusBadRequest,
			"B站视频标题不是可靠的歌曲信息，请先填写歌曲名和歌手再下载")
		return
	}
	tasks := s.Downloads.EnqueueWithOptions(accepted, opts)
	writeJSON(w, http.StatusAccepted, map[string]any{
		"tasks":           tasks,
		"total":           len(tasks),
		"skipped":         len(payload.Songs) - len(tasks),
		"needsMetadata":   needsMetadata,
		"minBitrate":      opts.MinBitrate,
		"preferLossless":  opts.PreferLossless,
		"profile":         opts.Profile,
		"requestedFormat": opts.Format,
		"tier":            opts.Tier,
		"bitrate":         opts.Bitrate,
	})
}

func (s *Service) handleDownloads(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"tasks": s.Downloads.List(),
		// Identities with a finished file still on disk. Independent of the
		// task history so the UI can keep marking songs as downloaded.
		"downloaded": s.Downloads.DownloadedKeys(),
	})
}

func (s *Service) handleDeleteDownload(w http.ResponseWriter, r *http.Request) {
	s.Downloads.Remove(r.PathValue("id"))
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

// handleRetryDownload re-queues a task that failed or was interrupted by the
// app being killed, so the user does not have to search for the song again.
func (s *Service) handleRetryDownload(w http.ResponseWriter, r *http.Request) {
	task, err := s.Downloads.Retry(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, task)
}

// handleRepairDownload fetches missing lyrics/cover for a finished download.
func (s *Service) handleRepairDownload(w http.ResponseWriter, r *http.Request) {
	task, err := s.Downloads.RepairAssets(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, task)
}

// handleRepairDownloads repairs every finished task that still lacks a sidecar.
func (s *Service) handleRepairDownloads(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]int{"queued": s.Downloads.RepairMissingAssets()})
}

func (s *Service) handleCollections(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, http.StatusOK, map[string]any{"collections": s.Store.Collections()})
	case http.MethodPost:
		var payload struct {
			Name string `json:"name"`
		}
		if err := decodeJSON(r, &payload); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		c, err := s.Store.CreateCollection(payload.Name)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.notifyCollectionChanged(c.ID)
		writeJSON(w, http.StatusOK, c)
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

func (s *Service) handleCollection(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	switch r.Method {
	case http.MethodGet:
		c, ok := s.Store.Collection(id)
		if !ok {
			writeError(w, http.StatusNotFound, "collection not found")
			return
		}
		writeJSON(w, http.StatusOK, c)
	case http.MethodPatch:
		var payload struct {
			Name string `json:"name"`
		}
		if err := decodeJSON(r, &payload); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		c, err := s.Store.RenameCollection(id, payload.Name)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.notifyCollectionChanged(c.ID)
		writeJSON(w, http.StatusOK, c)
	case http.MethodDelete:
		if err := s.Store.DeleteCollection(id); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.notifyCollectionChanged(id)
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	}
}

func (s *Service) handleCollectionSongs(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	if r.Method == http.MethodDelete {
		source := r.URL.Query().Get("source")
		songID := r.URL.Query().Get("id")
		c, err := s.Store.RemoveSong(id, source, songID)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.notifyCollectionChanged(c.ID)
		writeJSON(w, http.StatusOK, c)
		return
	}
	var payload struct {
		Songs []model.Song `json:"songs"`
		Song  *model.Song  `json:"song"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	if payload.Song != nil {
		payload.Songs = append(payload.Songs, *payload.Song)
	}
	c, err := s.Store.AddSongs(id, payload.Songs)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.notifyCollectionChanged(c.ID)
	writeJSON(w, http.StatusOK, c)
}

// notifyCollectionChanged tells other clients (the app, agents) that a
// playlist was created, renamed, deleted or edited through the API.
func (s *Service) notifyCollectionChanged(id string) {
	s.Events.Publish("collection.changed", map[string]any{"id": id})
}

type qrSessionResponse struct {
	Source   string            `json:"source"`
	Key      string            `json:"key"`
	URL      string            `json:"url"`
	ImageURL string            `json:"imageUrl"`
	State    string            `json:"state,omitempty"`
	Expires  int64             `json:"expiresAt"`
	Extra    map[string]string `json:"extra,omitempty"`
}

type qrResultResponse struct {
	Source  string            `json:"source"`
	Key     string            `json:"key,omitempty"`
	Status  string            `json:"status"`
	Message string            `json:"message"`
	Cookie  string            `json:"cookie,omitempty"`
	Cookies map[string]string `json:"cookies,omitempty"`
	Extra   map[string]string `json:"extra,omitempty"`
}

func (s *Service) qrProvider(source, loginType string) (interface {
	CreateQRLogin() (*model.QRLoginSession, error)
	CheckQRLogin(string) (*model.QRLoginResult, error)
}, error) {
	cookie := s.Store.Cookie(source)
	switch source {
	case "netease":
		return netease.New(cookie), nil
	case "kugou":
		return kugou.New(cookie), nil
	case "bilibili":
		return bilibili.New(cookie), nil
	case "qq":
		q := qq.New(cookie)
		if loginType == "wx" {
			return &wxQR{q}, nil
		}
		return q, nil
	default:
		return nil, errors.New("该平台不支持扫码登录")
	}
}

type wxQR struct{ q *qq.QQ }

func (w *wxQR) CreateQRLogin() (*model.QRLoginSession, error) { return w.q.CreateWXQRLogin() }
func (w *wxQR) CheckQRLogin(key string) (*model.QRLoginResult, error) {
	return w.q.CheckWXQRLogin(key)
}

func (s *Service) handleLoginCreate(w http.ResponseWriter, r *http.Request) {
	source := strings.ToLower(strings.TrimSpace(r.PathValue("source")))
	loginType := r.URL.Query().Get("type")
	if err := s.requireFeature(source, FeatureQRLogin); err != nil {
		writeCapabilityAwareError(w, err)
		return
	}
	p, err := s.qrProvider(source, loginType)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	session, err := p.CreateQRLogin()
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, qrSessionResponse{
		Source: session.Source, Key: session.Key, URL: session.URL,
		ImageURL: session.ImageURL, State: session.State,
		Expires: session.ExpiresAt, Extra: session.Extra,
	})
}

func (s *Service) handleLoginCheck(w http.ResponseWriter, r *http.Request) {
	source := strings.ToLower(strings.TrimSpace(r.PathValue("source")))
	loginType := r.URL.Query().Get("type")
	key := r.URL.Query().Get("key")
	if key == "" {
		writeError(w, http.StatusBadRequest, "key is required")
		return
	}
	if err := s.requireFeature(source, FeatureQRLogin); err != nil {
		writeCapabilityAwareError(w, err)
		return
	}
	p, err := s.qrProvider(source, loginType)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	result, err := p.CheckQRLogin(key)
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	if result.Status == model.QRLoginStatusSuccess && strings.TrimSpace(result.Cookie) != "" {
		_ = s.Store.SetCookie(source, result.Cookie)
	}
	writeJSON(w, http.StatusOK, qrResultResponse{
		Source: result.Source, Key: result.Key, Status: string(result.Status),
		Message: result.Message, Cookie: result.Cookie,
		Cookies: result.Cookies, Extra: result.Extra,
	})
}

// Start binds to a loopback port and serves until the process exits.
func (s *Service) Start(addr string) (net.Listener, error) {
	if addr == "" {
		addr = "127.0.0.1:0"
	}
	listener, err := net.Listen("tcp", addr)
	if err != nil {
		return nil, err
	}
	server := &http.Server{
		Handler:           s.Handler(),
		ReadHeaderTimeout: 10 * time.Second,
	}
	go func() {
		_ = server.Serve(listener)
	}()
	go func() {
		ticker := time.NewTicker(10 * time.Minute)
		defer ticker.Stop()
		for range ticker.C {
			s.Streams.Cleanup()
			s.CleanupPlaybackCache(time.Hour)
		}
	}()
	return listener, nil
}

func (s *Service) Port(listener net.Listener) int {
	if addr, ok := listener.Addr().(*net.TCPAddr); ok {
		return addr.Port
	}
	return 0
}

// EnsureDownloadDir is used by mobile shells that need a system music folder.
func ensureDir(path string) error {
	if path == "" {
		return nil
	}
	return os.MkdirAll(filepath.Clean(path), 0o755)
}

var _ = ensureDir
var _ = fmt.Sprintf
