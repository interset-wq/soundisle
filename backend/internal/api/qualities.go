package api

import (
	"errors"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

const qualityCatalogTTL = 10 * time.Minute
const qualityCatalogErrorTTL = 30 * time.Second

type qualityCatalogEntry struct {
	expires time.Time
	options []model.AudioQualityOption
	err     error
}

// QualityCatalog probes provider.AudioQualityProvider implementations through
// the provider façade and caches the result. Runtime entitlement is probed by
// each provider against its configured cookie/account.
type QualityCatalog struct {
	mu       sync.Mutex
	entries  map[string]qualityCatalogEntry
	provider func(source string) (*provider, error)
	ttl      time.Duration
}

func NewQualityCatalog(lookup func(source string) (*provider, error)) *QualityCatalog {
	return &QualityCatalog{
		entries:  map[string]qualityCatalogEntry{},
		provider: lookup,
		ttl:      qualityCatalogTTL,
	}
}

func (c *QualityCatalog) lookup(source string) (*provider, error) {
	if c.provider != nil {
		return c.provider(source)
	}
	return nil, errors.New("quality catalog is not configured")
}

func (c *QualityCatalog) options(source string, refresh bool) ([]model.AudioQualityOption, error) {
	source = strings.TrimSpace(source)
	if c == nil {
		return nil, errors.New("quality catalog is not configured")
	}
	if !refresh {
		c.mu.Lock()
		entry, ok := c.entries[source]
		c.mu.Unlock()
		if ok && time.Now().Before(entry.expires) {
			return append([]model.AudioQualityOption(nil), entry.options...), entry.err
		}
	}
	p, err := c.lookup(source)
	if err != nil {
		return nil, err
	}
	if p.availableQualities == nil {
		return nil, errors.New("source does not expose selectable audio qualities")
	}
	type result struct {
		options []model.AudioQualityOption
		err     error
	}
	ch := make(chan result, 1)
	go func() {
		options, probeErr := p.availableQualities()
		ch <- result{options: options, err: probeErr}
	}()
	var out result
	select {
	case out = <-ch:
	case <-time.After(12 * time.Second):
		out.err = errors.New("quality probe timed out")
	}
	c.mu.Lock()
	ttl := c.ttl
	if ttl <= 0 {
		ttl = qualityCatalogTTL
	}
	expires := time.Now().Add(ttl)
	if out.err != nil {
		expires = time.Now().Add(qualityCatalogErrorTTL)
	}
	c.entries[source] = qualityCatalogEntry{
		expires: expires,
		options: append([]model.AudioQualityOption(nil), out.options...),
		err:     out.err,
	}
	c.mu.Unlock()
	return append([]model.AudioQualityOption(nil), out.options...), out.err
}

func (c *QualityCatalog) invalidate(source string) {
	if c == nil {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if source == "" {
		c.entries = map[string]qualityCatalogEntry{}
		return
	}
	delete(c.entries, source)
}

// SourceQualityTier is one selectable tier on a source for the current account.
type SourceQualityTier struct {
	Value     string `json:"value"`
	Label     string `json:"label"`
	Format    string `json:"format,omitempty"`
	Bitrate   int    `json:"bitrate,omitempty"`
	VIP       bool   `json:"vip,omitempty"`
	Available bool   `json:"available"`
}

// SourceQualityReport describes runtime quality capability/entitlement for one
// source. It distinguishes preview-only sources, login/cookie-gated accounts,
// VIP tiers and sources without selectable quality APIs.
type SourceQualityReport struct {
	Source        string              `json:"source"`
	Name          string              `json:"name,omitempty"`
	Status        string              `json:"status"` // available | preview_only | login_required | unsupported | unavailable | error
	Supported     bool                `json:"supported"`
	PreviewOnly   bool                `json:"previewOnly,omitempty"`
	LoginRequired bool                `json:"loginRequired,omitempty"`
	VIPGated      bool                `json:"vipGated,omitempty"`
	Tiers         []SourceQualityTier `json:"tiers"`
	Hint          string              `json:"hint,omitempty"`
	Error         string              `json:"error,omitempty"`
	FetchedAt     time.Time           `json:"fetchedAt"`
}

func isPreviewOnlySource(source string) bool {
	switch strings.ToLower(strings.TrimSpace(source)) {
	case "apple", "spotify":
		return true
	default:
		return false
	}
}

func looksLoginRequired(err error) bool {
	if err == nil {
		return false
	}
	text := strings.ToLower(err.Error())
	for _, marker := range []string{"cookie", "login", "vip", "privilege", "auth", "account", "付费", "登录", "会员"} {
		if strings.Contains(text, marker) {
			return true
		}
	}
	return false
}

func (s *Service) buildQualityReport(source string, refresh bool) SourceQualityReport {
	source = strings.ToLower(strings.TrimSpace(source))
	report := SourceQualityReport{Source: source, Tiers: []SourceQualityTier{}, FetchedAt: time.Now().UTC()}
	info, ok := sourceInfo(source)
	if !ok {
		report.Status = "error"
		report.Hint = "Unknown source id"
		return report
	}
	report.Name = info.Name
	previewSource := isPreviewOnlySource(source)
	if s.Qualities == nil {
		s.Qualities = NewQualityCatalog(s.provider)
	}
	options, err := s.Qualities.options(source, refresh)
	if err != nil && (s.Qualities == nil || options == nil) {
		// Provider lookup or probe error.
		if previewSource {
			report.Status = "preview_only"
			report.PreviewOnly = true
			report.Hint = "This source exposes preview clips only; it cannot provide full audio downloads."
			report.Error = err.Error()
			return report
		}
		if strings.Contains(strings.ToLower(err.Error()), "does not expose selectable") {
			report.Status = "unsupported"
			report.Supported = false
			report.Hint = "This source does not expose selectable quality tiers; the source default is used."
			report.Error = err.Error()
			return report
		}
		cookie := s.Store.Cookie(source)
		if cookie == "" || looksLoginRequired(err) {
			report.Status = "login_required"
			report.LoginRequired = true
			report.Hint = "Log in with a valid cookie/VIP account to see and select tiers."
		} else {
			report.Status = "unavailable"
			report.Hint = "Quality tiers could not be probed right now; retry with refresh."
		}
		report.Error = err.Error()
		return report
	}
	if len(options) == 0 {
		if previewSource {
			report.Status = "preview_only"
			report.PreviewOnly = true
			report.Hint = "This source exposes preview clips only; it cannot provide full audio downloads."
			report.Supported = true
			return report
		}
		report.Status = "unavailable"
		report.LoginRequired = s.Store.Cookie(source) == ""
		report.Hint = "No playable quality tiers were returned for this account; login or VIP entitlement may be required."
		return report
	}
	allPreview := true
	for _, option := range options {
		tier := SourceQualityTier{
			Value: string(option.Value), Label: option.Label,
			Format:  normalizeAudioFormat(option.Format),
			Bitrate: option.Bitrate, VIP: option.VIP, Available: true,
		}
		if strings.EqualFold(string(option.Value), "preview") {
			// keep
		} else {
			allPreview = false
		}
		if option.Format == "" && strings.EqualFold(string(option.Value), "lossless") {
			tier.Format = "flac"
		}
		report.Tiers = append(report.Tiers, tier)
		if option.VIP {
			report.VIPGated = true
		}
	}
	report.Supported = true
	if allPreview {
		report.Status = "preview_only"
		report.PreviewOnly = true
		report.Hint = "This source exposes preview clips only; it cannot provide full audio downloads."
		return report
	}
	report.Status = "available"
	return report
}

// QualityReports probes one or more sources in parallel while preserving the
// requested order.
func (s *Service) QualityReports(sources []string, refresh bool) []SourceQualityReport {
	if len(sources) == 0 {
		sources = s.Store.EnabledSources()
	}
	normalized := normalizeSources(sources)
	if len(normalized) == 0 {
		normalized = normalizeSources(defaultEnabledSources)
	}
	reports := make([]SourceQualityReport, len(normalized))
	var wg sync.WaitGroup
	for i, source := range normalized {
		wg.Add(1)
		go func(i int, source string) {
			defer wg.Done()
			reports[i] = s.buildQualityReport(source, refresh)
		}(i, source)
	}
	wg.Wait()
	return reports
}

// handleQualities serves GET /api/v1/qualities?source=qq&refresh=true. It reports
// per-source tiers, format/bitrate and account entitlement/preview status.
func (s *Service) handleQualities(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	var sources []string
	sources = append(sources, query["source"]...)
	sources = append(sources, query["sources"]...)
	refresh := strings.EqualFold(query.Get("refresh"), "true") || query.Get("refresh") == "1"
	reports := s.QualityReports(sources, refresh)
	writeJSON(w, http.StatusOK, map[string]any{
		"sources":    reports,
		"profiles":   qualityProfilesInfo(),
		"ttlSeconds": int(qualityCatalogTTL.Seconds()),
	})
}

// sortedQualityTiers is used by tests/UI hints; keep deterministic by bitrate
// then format then value.
func sortedQualityTiers(tiers []SourceQualityTier) []SourceQualityTier {
	out := append([]SourceQualityTier(nil), tiers...)
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].Bitrate != out[j].Bitrate {
			return out[i].Bitrate > out[j].Bitrate
		}
		return out[i].Value < out[j].Value
	})
	return out
}
