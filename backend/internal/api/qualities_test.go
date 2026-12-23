package api

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func TestChooseQualityTierProfilesAndFormat(t *testing.T) {
	qqTiers := []model.AudioQualityOption{
		{Value: model.AudioQualityMaster, Label: "Master", Format: "flac", VIP: true},
		{Value: model.AudioQualityLossless, Label: "Lossless", Format: "flac", VIP: true},
		{Value: model.AudioQualityUltra, Label: "Ultra", Format: "ogg", Bitrate: 640, VIP: true},
		{Value: model.AudioQualityHigh, Label: "High", Format: "mp3", Bitrate: 320},
		{Value: model.AudioQualityStandard, Label: "Standard", Format: "mp3", Bitrate: 128},
	}
	cases := []struct {
		name      string
		opts      QualityOptions
		wantTier  model.AudioQuality
		downgrade bool
		upgrade   bool
		transcode bool
	}{
		{name: "compact picks smallest lossy mp3", opts: QualityOptions{Profile: "compact"}, wantTier: model.AudioQualityStandard},
		{name: "standard stays in 128-192", opts: QualityOptions{Profile: "standard"}, wantTier: model.AudioQualityStandard},
		{name: "high picks 320 mp3 over 640 ogg", opts: QualityOptions{Profile: "high", Format: "mp3"}, wantTier: model.AudioQualityHigh},
		{name: "lossless picks highest flac tier", opts: QualityOptions{Profile: "lossless", Tier: "lossless"}, wantTier: model.AudioQualityLossless},
		{name: "best picks master", opts: QualityOptions{Profile: "best"}, wantTier: model.AudioQualityMaster},
		{name: "explicit tier wins", opts: QualityOptions{Profile: "compact", Tier: "ultra"}, wantTier: model.AudioQualityUltra},
		{name: "compact mp3 avoids giant ogg", opts: QualityOptions{Profile: "compact", Format: "mp3"}, wantTier: model.AudioQualityStandard},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			choice, ok := chooseQualityTier(qqTiers, tc.opts)
			if !ok {
				t.Fatal("no tier chosen")
			}
			if choice.Option.Value != tc.wantTier {
				t.Fatalf("tier = %s, want %s", choice.Option.Value, tc.wantTier)
			}
			if choice.Downgraded != tc.downgrade || choice.Upgraded != tc.upgrade || choice.TranscodeNeeded != tc.transcode {
				t.Fatalf("flags = %+v", choice)
			}
		})
	}

	// Lossless profile falls back to high lossy with a downgrade flag.
	choice, ok := chooseQualityTier(qqTiers[2:], QualityOptions{Profile: "lossless"})
	if !ok || !choice.Downgraded || choice.Option.Value != model.AudioQualityUltra {
		t.Fatalf("lossless fallback = %+v ok=%v", choice, ok)
	}
	// A direct compatible tier is preferred over a larger incompatible tier.
	choice, ok = chooseQualityTier(qqTiers[2:4], QualityOptions{Profile: "high", Format: "mp3"})
	if !ok || choice.Option.Value != model.AudioQualityHigh || choice.TranscodeNeeded {
		t.Fatalf("format choice = %+v ok=%v", choice, ok)
	}
	// If only an incompatible tier exists, mark transcode needed.
	onlyOGG := []model.AudioQualityOption{{Value: model.AudioQualityUltra, Label: "Ultra", Format: "ogg", Bitrate: 640}}
	choice, ok = chooseQualityTier(onlyOGG, QualityOptions{Profile: "high", Format: "mp3"})
	if !ok || choice.Option.Value != model.AudioQualityUltra || !choice.TranscodeNeeded {
		t.Fatalf("transcode fallback = %+v ok=%v", choice, ok)
	}
}

func TestQualityCatalogAndEndpointEntitlementStates(t *testing.T) {
	service := actionTestService(t)
	qqProbes := 0
	service.providerHook = func(source string) (*provider, error) {
		switch source {
		case "qq":
			return &provider{
				id: source, name: "QQ",
				availableQualities: func() ([]model.AudioQualityOption, error) {
					qqProbes++
					return []model.AudioQualityOption{
						{Value: model.AudioQualityLossless, Label: "无损品质", Format: "flac", VIP: true},
						{Value: model.AudioQualityHigh, Label: "高品质", Format: "mp3", Bitrate: 320},
					}, nil
				},
			}, nil
		case "apple":
			return &provider{id: source, name: "Apple", availableQualities: func() ([]model.AudioQualityOption, error) {
				return []model.AudioQualityOption{{Value: model.AudioQualityPreview, Label: "Preview", Format: "m4a"}}, nil
			}}, nil
		case "netease":
			return &provider{id: source, name: "Netease", availableQualities: func() ([]model.AudioQualityOption, error) {
				return nil, errors.New("cookie login required")
			}}, nil
		case "kugou":
			return &provider{id: source, name: "Kugou"}, nil
		default:
			return &provider{id: source, name: source}, nil
		}
	}
	server := httptest.NewServer(service.Handler())
	defer server.Close()
	get := func(path string) map[string]any {
		req, _ := http.NewRequest(http.MethodGet, server.URL+path, nil)
		req.Header.Set("X-Music-Token", "test-token")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusOK {
			t.Fatalf("%s = %d", path, resp.StatusCode)
		}
		return decodeJSONMap(t, resp)
	}
	out := get("/api/v1/qualities?sources=qq,apple,netease,kugou")
	sources := out["sources"].([]any)
	if len(sources) != 4 {
		t.Fatalf("sources = %+v", out)
	}
	qq := sources[0].(map[string]any)
	if qq["status"] != "available" || qq["supported"] != true {
		t.Fatalf("qq report = %+v", qq)
	}
	tiers := qq["tiers"].([]any)
	lossless := tiers[0].(map[string]any)
	if lossless["label"] != "无损品质" || lossless["format"] != "flac" || lossless["vip"] != true || lossless["available"] != true {
		t.Fatalf("qq tier lost fields: %+v", lossless)
	}
	apple := sources[1].(map[string]any)
	if apple["status"] != "preview_only" || apple["previewOnly"] != true {
		t.Fatalf("apple report = %+v", apple)
	}
	netease := sources[2].(map[string]any)
	if netease["status"] != "login_required" || netease["loginRequired"] != true {
		t.Fatalf("netease report = %+v", netease)
	}
	kugou := sources[3].(map[string]any)
	if kugou["status"] != "unsupported" || kugou["supported"] != false {
		t.Fatalf("kugou report = %+v", kugou)
	}
	// Cached by default; refresh probes again.
	_ = get("/api/v1/qualities?sources=qq")
	if qqProbes != 1 {
		t.Fatalf("qq probes after cached call = %d, want 1", qqProbes)
	}
	_ = get("/api/v1/qualities?sources=qq&refresh=true")
	if qqProbes != 2 {
		t.Fatalf("qq probes after refresh = %d, want 2", qqProbes)
	}
	profiles, ok := out["profiles"].([]any)
	if !ok || len(profiles) != 5 {
		t.Fatalf("profiles = %+v", out["profiles"])
	}
}

func TestResolverSelectsTierAndFormatAcrossSources(t *testing.T) {
	service := actionTestService(t)
	song := model.Song{ID: "qq-song", Source: "qq", Name: "晴天", Artist: "周杰伦", Ext: "mp3"}
	fallbackSong := model.Song{ID: "kg-song", Source: "kugou", Name: "晴天", Artist: "周杰伦", Duration: 269}
	calls := make([]string, 0)
	hook := func(source string) (*provider, error) {
		switch source {
		case "qq":
			return &provider{
				id: source, name: "QQ",
				availableQualities: func() ([]model.AudioQualityOption, error) {
					return []model.AudioQualityOption{
						{Value: model.AudioQualityUltra, Label: "Ultra", Format: "ogg", Bitrate: 640, VIP: true},
						{Value: model.AudioQualityStandard, Label: "Standard", Format: "mp3", Bitrate: 128},
					}, nil
				},
				downloadURL: func(*model.Song) (string, error) { return "https://qq/default.ogg", nil },
				downloadURLWithQuality: func(s *model.Song, quality string) (string, error) {
					calls = append(calls, source+":"+quality)
					if quality == string(model.AudioQualityUltra) {
						return "https://qq/ultra.ogg", nil
					}
					return "https://qq/standard.mp3", nil
				},
			}, nil
		case "kugou":
			return &provider{
				id: source, name: "Kugou",
				search: func(query string) ([]model.Song, error) { return []model.Song{fallbackSong}, nil },
				availableQualities: func() ([]model.AudioQualityOption, error) {
					return []model.AudioQualityOption{
						{Value: model.AudioQualityHigh, Label: "High 320", Format: "mp3", Bitrate: 320},
					}, nil
				},
				downloadURL: func(*model.Song) (string, error) { return "https://kg/default.mp3", nil },
				downloadURLWithQuality: func(s *model.Song, quality string) (string, error) {
					calls = append(calls, source+":"+quality)
					return "https://kg/high.mp3", nil
				},
			}, nil
		default:
			return &provider{id: source, name: source, search: func(string) ([]model.Song, error) { return nil, nil }}, nil
		}
	}
	service.providerHook = hook
	service.Streams.providerHook = hook
	service.Qualities = NewQualityCatalog(service.provider)
	service.Streams.SetQualityCatalog(service.Qualities)

	// Same source, mp3 requirement picks direct 128k mp3 over 640k OGG.
	entry, _, err := service.Streams.ResolveForDownloadWithOptions(context.Background(), song, QualityOptions{
		Profile: "compact", Format: "mp3",
	})
	if err != nil {
		t.Fatalf("resolve direct tier: %v", err)
	}
	if entry.SelectedTier != string(model.AudioQualityStandard) || entry.Ext != "mp3" || entry.TranscodeNeeded {
		t.Fatalf("entry = %+v", entry)
	}
	if entry.QualityReason == "" {
		t.Fatalf("missing quality report reason: %+v", entry)
	}

	// Direct source only has OGG; fallback source offers direct mp3 and wins.
	service.Qualities = NewQualityCatalog(func(source string) (*provider, error) {
		if source == "qq" {
			return &provider{
				id: source, name: "QQ",
				availableQualities: func() ([]model.AudioQualityOption, error) {
					return []model.AudioQualityOption{{Value: model.AudioQualityUltra, Label: "Ultra", Format: "ogg", Bitrate: 640}}, nil
				},
				downloadURL: func(*model.Song) (string, error) { return "https://qq/default.ogg", nil },
				downloadURLWithQuality: func(s *model.Song, quality string) (string, error) {
					return "https://qq/ultra.ogg", nil
				},
			}, nil
		}
		return hook(source)
	})
	service.Streams.SetQualityCatalog(service.Qualities)
	fallback, _, err := service.Streams.ResolveForDownloadWithOptions(context.Background(), song, QualityOptions{
		Profile: "high", Format: "mp3",
	})
	if err != nil {
		t.Fatalf("resolve fallback format: %v", err)
	}
	if fallback.FallbackSource != "kugou" || fallback.Ext != "mp3" || fallback.TranscodeNeeded {
		t.Fatalf("fallback = %+v calls=%v", fallback, calls)
	}
	if fallback.SelectedTier != string(model.AudioQualityHigh) {
		t.Fatalf("fallback tier = %q", fallback.SelectedTier)
	}
	if len(fallback.FallbackSteps) == 0 || !strings.Contains(strings.Join(fallback.FallbackSteps, ","), "source-fallback:kugou") {
		t.Fatalf("fallback steps = %v", fallback.FallbackSteps)
	}
}

func TestDownloadTaskPersistsQualityPolicyAndReport(t *testing.T) {
	m, downloads, song := newQualityTestManager(t)
	tasks := m.EnqueueWithOptions([]model.Song{song}, QualityOptions{
		Profile: "compact", Format: "mp3", Bitrate: 128,
	})
	if len(tasks) != 1 {
		t.Fatalf("queued %d tasks", len(tasks))
	}
	if tasks[0].Profile != "compact" || tasks[0].RequestedFormat != "mp3" ||
		tasks[0].TargetBitrate != 128 || tasks[0].MinBitrate != 0 {
		t.Fatalf("task policy not stored: %+v", tasks[0])
	}
	m.process(tasks[0].ID)
	task, _ := m.get(tasks[0].ID)
	if task.Status != "done" {
		t.Fatalf("status = %q err=%q", task.Status, task.Error)
	}
	if task.SourceFormat != "mp3" || task.OutputFormat != "mp3" || task.ActualExt != "mp3" {
		t.Fatalf("format report = %+v", task)
	}
	if task.Profile != "compact" {
		t.Fatalf("profile = %q", task.Profile)
	}
	if task.ActualBitrate < 90 || task.ActualBitrate > 110 {
		t.Fatalf("actual bitrate = %d", task.ActualBitrate)
	}
	if _, err := os.Stat(filepath.Join(downloads, "Tester - Low.mp3")); err != nil {
		t.Fatalf("downloaded file missing: %v", err)
	}
	if _, err := os.Stat(filepath.Join(downloads, "Tester - Low.mp3.part")); !os.IsNotExist(err) {
		t.Fatalf("part file left behind: %v", err)
	}
}

func TestSettingsQualityMigrationAndIndependence(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	settings := store.Settings()
	if settings.DownloadProfile != "best" || settings.PlaybackQuality != "best" {
		t.Fatalf("defaults = %+v", settings)
	}
	// Old client changes only preferredQuality.
	settings.PreferredQuality = "high"
	updated, err := store.UpdateSettings(settings)
	if err != nil {
		t.Fatal(err)
	}
	if updated.DownloadProfile != "high" {
		t.Fatalf("legacy high migration = %+v", updated)
	}
	updated.PreferredQuality = "lossless"
	updated, err = store.UpdateSettings(updated)
	if err != nil {
		t.Fatal(err)
	}
	if updated.DownloadProfile != "lossless" {
		t.Fatalf("legacy lossless migration = %+v", updated)
	}
	// New independent fields.
	updated.DownloadProfile = "compact"
	updated.PreferredFormat = "MP3"
	updated.PlaybackQuality = "standard"
	updated, err = store.UpdateSettings(updated)
	if err != nil {
		t.Fatal(err)
	}
	if updated.DownloadProfile != "compact" || updated.PreferredFormat != "mp3" || updated.PlaybackQuality != "standard" {
		t.Fatalf("independent quality fields = %+v", updated)
	}
	bad := updated
	bad.DownloadProfile = "ultra"
	if _, err := store.UpdateSettings(bad); err == nil {
		t.Fatal("unknown downloadProfile must fail")
	}
	bad = updated
	bad.PlaybackQuality = "nonsense"
	if _, err := store.UpdateSettings(bad); err == nil {
		t.Fatal("unknown playbackQuality must fail")
	}
	// Reopen persists.
	reopened, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got := reopened.Settings(); got.DownloadProfile != "compact" || got.PlaybackQuality != "standard" || got.PreferredFormat != "mp3" {
		t.Fatalf("reopened settings = %+v", got)
	}
}

func decodeJSONMap(t *testing.T, resp *http.Response) map[string]any {
	t.Helper()
	defer resp.Body.Close()
	raw, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	var out map[string]any
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatalf("decode response: %v\n%s", err, raw)
	}
	return out
}

var _ = time.Second

func TestDownloadTierSettingPinsDefaultAndValidates(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	current := service.Store.Settings()
	current.DownloadTier = "ultra"
	updated, err := service.Store.UpdateSettings(current)
	if err != nil {
		t.Fatal(err)
	}
	if updated.DownloadTier != "ultra" {
		t.Fatalf("downloadTier = %q, want ultra", updated.DownloadTier)
	}
	opts := service.effectiveDownloadQuality(QualityOptions{})
	if opts.Tier != "ultra" || opts.Profile != "" || opts.Format != "" {
		t.Fatalf("default quality opts = %+v", opts)
	}
	explicit := service.effectiveDownloadQuality(QualityOptions{Profile: "high"})
	if explicit.Tier != "" || explicit.Profile != "high" {
		t.Fatalf("explicit quality opts = %+v", explicit)
	}
	updated.DownloadTier = "not-a-tier"
	if _, err := service.Store.UpdateSettings(updated); err == nil {
		t.Fatal("invalid downloadTier should fail validation")
	}
	updated.DownloadTier = ""
	cleared, err := service.Store.UpdateSettings(updated)
	if err != nil {
		t.Fatal(err)
	}
	if cleared.DownloadTier != "" {
		t.Fatalf("cleared downloadTier = %q", cleared.DownloadTier)
	}
}
