package api

import (
	"errors"
	"fmt"
	"net/http"
	"sort"
	"strings"
	"time"
)

// Stable capability feature names used by supports(source, feature) and the
// capability matrix.
const (
	FeatureSearchSong     = "search_song"
	FeatureSearchPlaylist = "search_playlist"
	FeatureSearchAlbum    = "search_album"
	FeaturePlaylist       = "playlist"
	FeatureAlbum          = "album"
	FeatureParseLink      = "parse_link"
	FeatureTopLists       = "toplists"
	FeatureTopListSongs   = "toplist_songs"
	FeatureHotSongs       = "hot_songs"
	FeatureCategories     = "categories"
	FeatureCategoryLists  = "category_playlists"
	FeatureRecommend      = "recommend"
	FeatureUserPlaylists  = "user_playlists"
	FeatureQRLogin        = "qr_login"
	FeatureLyrics         = "lyrics"
	FeatureQualityTiers   = "quality_tiers"
	FeatureLogin          = "login"
)

var allCapabilityFeatures = []string{
	FeatureSearchSong, FeatureSearchPlaylist, FeatureSearchAlbum,
	FeaturePlaylist, FeatureAlbum, FeatureParseLink,
	FeatureTopLists, FeatureTopListSongs, FeatureHotSongs,
	FeatureCategories, FeatureCategoryLists, FeatureRecommend,
	FeatureUserPlaylists, FeatureQRLogin, FeatureLyrics,
	FeatureQualityTiers, FeatureLogin,
}

var featureLabels = map[string]string{
	FeatureSearchSong:     "song search",
	FeatureSearchPlaylist: "playlist search",
	FeatureSearchAlbum:    "album search",
	FeaturePlaylist:       "playlist detail",
	FeatureAlbum:          "album detail",
	FeatureParseLink:      "share-link parsing",
	FeatureTopLists:       "charts",
	FeatureTopListSongs:   "chart songs",
	FeatureHotSongs:       "hot songs",
	FeatureCategories:     "playlist categories",
	FeatureCategoryLists:  "category playlists",
	FeatureRecommend:      "recommended playlists",
	FeatureUserPlaylists:  "account playlists",
	FeatureQRLogin:        "QR login",
	FeatureLyrics:         "lyrics",
	FeatureQualityTiers:   "selectable quality tiers",
	FeatureLogin:          "login/cookie credentials",
}

func sourceSupportsFeature(info SourceInfo, feature string) bool {
	switch strings.ToLower(strings.TrimSpace(feature)) {
	case FeatureSearchSong, "search":
		return info.SearchSong
	case FeatureSearchPlaylist:
		return info.SearchPlaylist
	case FeatureSearchAlbum:
		return info.SearchAlbum
	case FeaturePlaylist:
		return info.Playlist
	case FeatureAlbum:
		return info.Album
	case FeatureParseLink:
		return info.ParseLink
	case FeatureTopLists:
		return info.TopLists
	case FeatureTopListSongs:
		return info.TopListSongs
	case FeatureHotSongs:
		return info.HotSongs
	case FeatureCategories:
		return info.Categories
	case FeatureCategoryLists:
		return info.CategoryLists
	case FeatureRecommend:
		return info.Recommend
	case FeatureUserPlaylists:
		return info.UserPlaylist
	case FeatureQRLogin:
		return info.QRLogin
	case FeatureLyrics:
		return info.Lyrics
	case FeatureQualityTiers:
		return info.QualityTiers
	case FeatureLogin:
		return info.QRLogin || info.CookieLogin
	default:
		return false
	}
}

// Supports reports whether source implements feature according to the
// authoritative capability registry derived from the pinned music-lib version.
func Supports(source, feature string) bool {
	info, ok := sourceInfo(strings.ToLower(strings.TrimSpace(source)))
	if !ok {
		return false
	}
	return sourceSupportsFeature(info, feature)
}

// SourceCapabilityMatrix returns feature booleans for every known source.
func SourceCapabilityMatrix() map[string]map[string]bool {
	out := make(map[string]map[string]bool, len(sourceInfos))
	for _, info := range sourceInfos {
		row := make(map[string]bool, len(allCapabilityFeatures))
		for _, feature := range allCapabilityFeatures {
			row[feature] = sourceSupportsFeature(info, feature)
		}
		out[info.ID] = row
	}
	return out
}

// SourcesSupporting returns sorted source ids that support feature.
func SourcesSupporting(feature string) []string {
	out := make([]string, 0)
	for _, info := range sourceInfos {
		if sourceSupportsFeature(info, feature) {
			out = append(out, info.ID)
		}
	}
	sort.Strings(out)
	return out
}

// UnsupportedFeatureError is a structured capability failure for single-source
// endpoints; callers can show supported alternatives instead of a raw provider
// error.
type UnsupportedFeatureError struct {
	Source       string   `json:"source"`
	Feature      string   `json:"feature"`
	Message      string   `json:"message"`
	Hint         string   `json:"hint"`
	Alternatives []string `json:"alternatives"`
}

func (e *UnsupportedFeatureError) Error() string { return e.Message }

func (s *Service) requireFeature(source, feature string) error {
	source = strings.ToLower(strings.TrimSpace(source))
	info, ok := sourceInfo(source)
	if !ok {
		return errors.New("unknown source: " + source)
	}
	if sourceSupportsFeature(info, feature) {
		return nil
	}
	label := firstNonEmpty(featureLabels[feature], feature)
	alternatives := SourcesSupporting(feature)
	hint := "Choose a source that supports " + label
	if len(alternatives) > 0 {
		hint += "; supported sources: " + strings.Join(alternatives, ", ")
	}
	return &UnsupportedFeatureError{
		Source: source, Feature: feature,
		Message:      fmt.Sprintf("%s does not support %s", info.Name, label),
		Hint:         hint,
		Alternatives: alternatives,
	}
}

func writeCapabilityAwareError(w http.ResponseWriter, err error) bool {
	var uf *UnsupportedFeatureError
	if !errors.As(err, &uf) {
		return false
	}
	payload := actionErrorPayload(newActionError(http.StatusUnprocessableEntity, "unsupported_feature",
		uf.Message, uf.Hint))
	if body, ok := payload["error"].(map[string]any); ok {
		body["alternatives"] = uf.Alternatives
	}
	if uf.Source != "" {
		if body, ok := payload["error"].(map[string]any); ok {
			body["source"] = uf.Source
			body["feature"] = uf.Feature
		}
	}
	writeJSON(w, http.StatusUnprocessableEntity, payload)
	return true
}

// --- Runtime source health / status ----------------------------------------

type sourceHealthRecord struct {
	LastError      string
	LastErrorKind  string
	LastErrorAt    time.Time
	LastSuccessAt  time.Time
	RequestCount   int
	ErrorCount     int
	LastStatusHint string
}

func (s *Service) recordSourceSuccess(source string) {
	source = strings.ToLower(strings.TrimSpace(source))
	if source == "" {
		return
	}
	s.sourceHealthMu.Lock()
	defer s.sourceHealthMu.Unlock()
	if s.sourceHealth == nil {
		s.sourceHealth = map[string]sourceHealthRecord{}
	}
	rec := s.sourceHealth[source]
	rec.LastError = ""
	rec.LastErrorKind = ""
	rec.LastErrorAt = time.Time{}
	rec.LastSuccessAt = time.Now().UTC()
	rec.RequestCount++
	s.sourceHealth[source] = rec
}

func (s *Service) recordSourceError(source string, err error) {
	if err == nil {
		return
	}
	source = strings.ToLower(strings.TrimSpace(source))
	if source == "" {
		return
	}
	s.sourceHealthMu.Lock()
	defer s.sourceHealthMu.Unlock()
	if s.sourceHealth == nil {
		s.sourceHealth = map[string]sourceHealthRecord{}
	}
	rec := s.sourceHealth[source]
	rec.LastError = err.Error()
	rec.LastErrorKind = classifySourceError(err)
	rec.LastErrorAt = time.Now().UTC()
	rec.RequestCount++
	rec.ErrorCount++
	s.sourceHealth[source] = rec
}

func classifySourceError(err error) string {
	text := strings.ToLower(err.Error())
	switch {
	case strings.Contains(text, "timeout") || strings.Contains(text, "deadline") || strings.Contains(text, "超时"):
		return "timeout"
	case strings.Contains(text, "429") || strings.Contains(text, "rate limit") || strings.Contains(text, "too many requests") || strings.Contains(text, "频率"):
		return "rate_limit"
	case strings.Contains(text, "401") || strings.Contains(text, "403") || strings.Contains(text, "unauthorized") ||
		strings.Contains(text, "forbidden") || strings.Contains(text, "cookie") || strings.Contains(text, "login") ||
		strings.Contains(text, "登录") || strings.Contains(text, "vip") || strings.Contains(text, "privilege") ||
		strings.Contains(text, "auth") || strings.Contains(text, "credential"):
		return "auth"
	default:
		return "network"
	}
}

// SourceStatus combines static capabilities with runtime credential/health
// state. Transient provider failures are reported as status/errors but never
// modify the static capability matrix.
type SourceStatus struct {
	Source               string               `json:"source"`
	Name                 string               `json:"name"`
	Status               string               `json:"status"` // ready | needs_login | needs_config | preview_only | degraded
	NeedsLogin           bool                 `json:"needsLogin"`
	NeedsConfig          bool                 `json:"needsConfig"`
	PreviewOnly          bool                 `json:"previewOnly"`
	CookieConfigured     bool                 `json:"cookieConfigured"`
	CredentialHint       string               `json:"credentialHint,omitempty"`
	Caveats              []string             `json:"caveats,omitempty"`
	LastError            string               `json:"lastError,omitempty"`
	LastErrorKind        string               `json:"lastErrorKind,omitempty"`
	LastErrorAt          *time.Time           `json:"lastErrorAt,omitempty"`
	LastSuccessAt        *time.Time           `json:"lastSuccessAt,omitempty"`
	ProbedAt             time.Time            `json:"probedAt"`
	ProbeFreshForSeconds int                  `json:"probeFreshForSeconds"`
	Capabilities         map[string]bool      `json:"capabilities"`
	QualitySummary       string               `json:"qualitySummary"`
	Quality              *SourceQualityReport `json:"quality,omitempty"`
}

func (s *Service) SourceStatuses(sources []string, probe, refresh bool) []SourceStatus {
	normalized := normalizeSources(sources)
	if len(normalized) == 0 {
		normalized = make([]string, 0, len(sourceInfos))
		for _, info := range sourceInfos {
			normalized = append(normalized, info.ID)
		}
	}
	var qualityBySource map[string]SourceQualityReport
	if probe && s.Qualities != nil {
		qualityBySource = map[string]SourceQualityReport{}
		for _, report := range s.QualityReports(normalized, refresh) {
			qualityBySource[report.Source] = report
		}
	}
	now := time.Now().UTC()
	out := make([]SourceStatus, 0, len(normalized))
	for _, source := range normalized {
		info, ok := sourceInfo(source)
		if !ok {
			continue
		}
		cookie := ""
		if s.Store != nil {
			cookie = strings.TrimSpace(s.Store.Cookie(source))
		}
		s.sourceHealthMu.Lock()
		rec := s.sourceHealth[source]
		s.sourceHealthMu.Unlock()
		caps := make(map[string]bool, len(allCapabilityFeatures))
		for _, feature := range allCapabilityFeatures {
			caps[feature] = sourceSupportsFeature(info, feature)
		}
		needsConfig := info.NeedsConfig && cookie == ""
		needsLogin := !info.PreviewOnly && cookie == "" && (info.QRLogin || info.CookieLogin)
		status := "ready"
		switch {
		case info.PreviewOnly:
			status = "preview_only"
		case rec.LastErrorKind == "auth":
			status = "needs_login"
			needsLogin = true
		case rec.LastError != "":
			status = "degraded"
		case needsConfig:
			status = "needs_config"
		case needsLogin && info.QRLogin && cookie == "":
			// QR-capable platforms advertise a login hint without pretending
			// their unauthenticated search is unavailable.
			status = "needs_login"
		}
		item := SourceStatus{
			Source: source, Name: info.Name, Status: status,
			NeedsLogin: needsLogin, NeedsConfig: needsConfig,
			PreviewOnly: info.PreviewOnly, CookieConfigured: cookie != "",
			CredentialHint: info.CredentialHint, Caveats: append([]string(nil), info.Caveats...),
			LastError: rec.LastError, LastErrorKind: rec.LastErrorKind,
			ProbedAt: now, ProbeFreshForSeconds: 600, Capabilities: caps,
			QualitySummary: info.QualitySummary,
		}
		if !rec.LastErrorAt.IsZero() {
			t := rec.LastErrorAt
			item.LastErrorAt = &t
		}
		if !rec.LastSuccessAt.IsZero() {
			t := rec.LastSuccessAt
			item.LastSuccessAt = &t
		}
		if qualityBySource != nil {
			if report, ok := qualityBySource[source]; ok {
				r := report
				item.Quality = &r
			}
		}
		out = append(out, item)
	}
	return out
}
