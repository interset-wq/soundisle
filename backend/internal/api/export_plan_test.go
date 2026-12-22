package api

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"github.com/guohuiyuan/music-lib/model"
)

func newExportTestService(t *testing.T) *Service {
	t.Helper()
	t.Setenv("SOUNDISLE_MUSIC_DIR", t.TempDir())
	s, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatalf("new export test service: %v", err)
	}
	return s
}

func TestExportPresetsAndFATSafePaths(t *testing.T) {
	presets := builtinExportPresets()
	ids := map[string]ExportPreset{}
	for _, preset := range presets {
		ids[preset.ID] = preset
	}
	for _, id := range []string{"tf-card-mp3", "tf-card-compact", "mp3-hifi", "m4a-advanced", "flac-lossless"} {
		if _, ok := ids[id]; !ok {
			t.Fatalf("missing built-in export preset %s", id)
		}
	}
	universal := ids["tf-card-mp3"]
	if !universal.Universal || universal.Format != "mp3" || !universal.Lossy ||
		universal.SampleRate != 44100 || universal.Channels != "stereo" ||
		universal.TagVersion != "ID3v2.3" || !universal.EmbedCover || !universal.SidecarLyrics || !universal.PlaylistFile {
		t.Fatalf("universal MP3 preset = %+v", universal)
	}
	if len(universal.BitrateOptions) != 4 || universal.BitrateDefault != 192 {
		t.Fatalf("universal bitrate options = %+v", universal.BitrateOptions)
	}
	if ids["m4a-advanced"].Universal || ids["flac-lossless"].Universal ||
		ids["m4a-advanced"].Warning == "" || ids["flac-lossless"].Warning == "" {
		t.Fatalf("advanced presets must clearly warn they are not universal: %+v / %+v",
			ids["m4a-advanced"], ids["flac-lossless"])
	}

	// Request validation and overrides.
	opts, err := resolveExportOptions(universal, ExportRequest{Bitrate: 128, Layout: "artist-album", AsciiFilenames: boolPtr(true)})
	if err != nil {
		t.Fatalf("resolve options: %v", err)
	}
	if opts.BitrateKbps != 128 || opts.Layout != "artist_album" || !opts.AsciiFilenames {
		t.Fatalf("resolved options = %+v", opts)
	}
	if _, err := resolveExportOptions(universal, ExportRequest{Bitrate: 200}); err == nil {
		t.Fatal("bitrate outside preset options must fail")
	}
	if _, err := resolveExportOptions(ids["flac-lossless"], ExportRequest{Bitrate: 192}); err == nil {
		t.Fatal("lossless preset with bitrate must fail")
	}
	if _, err := resolveExportOptions(universal, ExportRequest{Layout: "shred"}); err == nil {
		t.Fatal("unknown layout must fail")
	}

	// FAT32-safe names, reserved names, Unicode/emoji, long names, ASCII mode.
	if got := sanitizeExportSegment("CON", "fallback", false); got != "_CON" {
		t.Fatalf("reserved name = %q, want _CON", got)
	}
	if got := sanitizeExportSegment("AUX.txt", "fallback", false); got != "_AUX.txt" {
		t.Fatalf("reserved name with ext = %q", got)
	}
	if got := sanitizeExportSegment("  song . . ", "fallback", false); got != "song" {
		t.Fatalf("trailing dots/spaces = %q, want song", got)
	}
	if got := sanitizeExportSegment("a<b>c:d\"e/f\\g|h?i*j", "fallback", false); strings.ContainsAny(got, `< >:"/\|?*`) {
		t.Fatalf("illegal characters remain in %q", got)
	}
	modelSong := model.Song{Name: "晴天 😀", Artist: "周杰伦", Album: "叶惠美"}
	stem := formatExportStem("{index} - {artist} - {title}", 7, modelSong, ExportOptions{})
	if !strings.HasPrefix(stem, "07 - 周杰伦 - 晴天") {
		t.Fatalf("unicode stem = %q", stem)
	}
	asciiOpts := ExportOptions{AsciiFilenames: true}
	asciiStem := formatExportStem("{index} - {artist} - {title}", 7, modelSong, asciiOpts)
	for _, r := range asciiStem {
		if r > 127 {
			t.Fatalf("ascii stem contains non-ascii rune %q: %q", r, asciiStem)
		}
	}
	if asciiStem == "" {
		t.Fatal("empty ascii stem")
	}
	longName := strings.Repeat("长", 200) + "😀"
	longStem := formatExportStem("{title}", 1, model.Song{Name: longName, Artist: "A"}, ExportOptions{})
	if utf8.RuneCountInString(longStem) > maxExportNameRunes {
		t.Fatalf("long stem not truncated: %d runes", utf8.RuneCountInString(longStem))
	}
	if strings.ContainsAny(longStem, `<>:"/\|?*`) {
		t.Fatalf("long stem has illegal chars: %q", longStem)
	}
	if got := formatExportStem("{artist}", 1, model.Song{Artist: "CON"}, ExportOptions{}); got != "_CON" {
		t.Fatalf("reserved stem = %q", got)
	}

	// Layouts.
	item := ExportItem{Song: &model.Song{Name: "晴天", Artist: "周杰伦", Album: "叶惠美"}, Folder: "我的歌单"}
	if got := exportFolderRel(item, ExportOptions{Layout: "flat"}, ""); got != "" {
		t.Fatalf("flat folder = %q", got)
	}
	if got := exportFolderRel(item, ExportOptions{Layout: "artist_album"}, ""); got != "周杰伦/叶惠美" {
		t.Fatalf("artist_album folder = %q", got)
	}
	if got := exportFolderRel(item, ExportOptions{Layout: "playlist"}, ""); got != "我的歌单" {
		t.Fatalf("playlist folder = %q", got)
	}
	if got := exportFolderRel(item, ExportOptions{Layout: "playlist"}, "导出名称"); got != "导出名称" {
		t.Fatalf("playlist folder override = %q", got)
	}

	// Collision suffixes never overwrite an existing destination file.
	dest := t.TempDir()
	existing := filepath.Join(dest, "01 - Artist - Title.mp3")
	if err := os.WriteFile(existing, []byte("existing"), 0o644); err != nil {
		t.Fatal(err)
	}
	used := map[string]bool{}
	rel := reserveExportRelPath(dest, "01 - Artist - Title.mp3", used, true)
	if rel != "01 - Artist - Title (2).mp3" {
		t.Fatalf("first collision rel = %q", rel)
	}
	rel2 := reserveExportRelPath(dest, "01 - Artist - Title.mp3", used, true)
	if rel2 != "01 - Artist - Title (3).mp3" {
		t.Fatalf("second collision rel = %q", rel2)
	}
	if data, _ := os.ReadFile(existing); string(data) != "existing" {
		t.Fatal("existing destination file was modified")
	}
}

func boolPtr(v bool) *bool { return &v }

func TestCustomExportPresetsPersistAndCapabilities(t *testing.T) {
	s := newExportTestService(t)
	saved, err := s.Exports.SaveCustomPreset(ExportPreset{
		Name: "我的 MP3", Format: "mp3", BitrateDefault: 160, BitrateOptions: []int{96, 160},
		SampleRate: 44100, Channels: "stereo", Layout: "artist_album",
	})
	if err != nil {
		t.Fatalf("save custom preset: %v", err)
	}
	if !saved.Custom || !strings.HasPrefix(saved.ID, "custom-") || !saved.Universal {
		t.Fatalf("saved custom preset = %+v", saved)
	}
	caps := s.Tools.Capabilities(false)
	found := false
	for _, preset := range s.Exports.Presets(caps) {
		if preset.ID == saved.ID && preset.Custom && preset.BitrateDefault == 160 {
			found = true
		}
	}
	if !found {
		t.Fatalf("custom preset missing from list: %+v", s.Exports.Presets(caps))
	}
	// Rows are persisted in SQLite and survive a restart.
	rows := s.Exports.loadExportPresetRows()
	if len(rows) != 1 || rows[0].ID != saved.ID || rows[0].BitrateDefault != 160 {
		t.Fatalf("preset rows = %+v", rows)
	}
	if err := s.Exports.DeleteCustomPreset(saved.ID); err != nil {
		t.Fatalf("delete custom preset: %v", err)
	}
	if err := s.Exports.DeleteCustomPreset(saved.ID); err == nil {
		t.Fatal("deleting a missing preset must fail")
	}
	if _, err := s.Exports.SaveCustomPreset(ExportPreset{ID: "tf-card-mp3", Name: "bad"}); err == nil {
		t.Fatal("custom preset must not overwrite a built-in id")
	}
}

func TestExportPlanEstimateSpaceAndHTTPPreview(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	root := s.Store.Settings().DownloadDir
	src := filepath.Join(root, "Tester - Tone.wav")
	makeTone(t, src, 2)
	s.Exports.freeSpace = func(string) (int64, error) { return 1 << 40, nil }
	song := model.Song{
		ID: "local:" + src, Source: "local", Name: "Tone", Artist: "Tester",
		Album: "Album", Ext: "wav", Link: src, Duration: 2,
		Extra: map[string]string{"path": src, "provider_only": "keep"},
	}
	dest := filepath.Join(t.TempDir(), "export-out")
	req := ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 192, To: dest, Name: "Test Export",
		Songs: []model.Song{song},
	}
	plan, err := s.Exports.BuildExportPlan(context.Background(), req, true)
	if err != nil {
		t.Fatalf("plan: %v", err)
	}
	if !plan.DryRun || plan.Status != ExportStatusPlanned || plan.Progress != 0 {
		t.Fatalf("preview flags = %+v", plan)
	}
	if len(plan.Items) != 1 || plan.Items[0].Status != ExportStatusPlanned {
		t.Fatalf("preview items = %+v", plan.Items)
	}
	item := plan.Items[0]
	if item.Decision != "transcode" || item.TargetFormat != "mp3" || item.SourceFormat != "wav" {
		t.Fatalf("planned decision = %+v", item)
	}
	if !strings.Contains(item.DecisionReason, "format wav -> mp3") {
		t.Fatalf("planned reason = %q", item.DecisionReason)
	}
	if item.OutputRel == "" || !strings.HasSuffix(item.OutputRel, ".mp3") || !strings.Contains(item.OutputRel, "01 - Tester - Tone") {
		t.Fatalf("planned output = %q", item.OutputRel)
	}
	if item.EstimatedBytes <= 0 || plan.EstimatedBytes <= 0 || !plan.FreeSpaceKnown || plan.FreeSpaceBytes != 1<<40 || !plan.SufficientSpace || plan.Blocked {
		t.Fatalf("size/space plan = %+v", plan)
	}
	if len(plan.Warnings) == 0 || !strings.Contains(strings.Join(plan.Warnings, " "), "transcoded") {
		t.Fatalf("plan warnings = %+v", plan.Warnings)
	}
	if _, err := os.Stat(dest); !os.IsNotExist(err) {
		t.Fatalf("dry-run plan created destination: %v", err)
	}

	// Insufficient space blocks creation but is visible in the preview.
	s.Exports.freeSpace = func(string) (int64, error) { return 100, nil }
	blocked, err := s.Exports.BuildExportPlan(context.Background(), req, true)
	if err != nil {
		t.Fatalf("blocked plan: %v", err)
	}
	if !blocked.Blocked || blocked.SufficientSpace || !blocked.FreeSpaceKnown || blocked.FreeSpaceBytes != 100 {
		t.Fatalf("blocked plan = %+v", blocked)
	}
	if !strings.Contains(strings.Join(blocked.Warnings, " "), "insufficient space") {
		t.Fatalf("blocked warnings = %+v", blocked.Warnings)
	}
	_, err = s.Exports.CreateExport(context.Background(), req)
	var ae *ActionError
	if !errors.As(err, &ae) || ae.Code != "insufficient_space" || ae.Status != http.StatusInsufficientStorage {
		t.Fatalf("create blocked error = %#v", err)
	}
	if !strings.Contains(ae.Message, "insufficient free space") || ae.Hint == "" {
		t.Fatalf("blocked error = %+v", ae)
	}
	// Explicit dryRun still returns the plan even when blocked.
	req.DryRun = true
	dry, err := s.Exports.CreateExport(context.Background(), req)
	if err != nil || !dry.DryRun || !dry.Blocked {
		t.Fatalf("blocked dry-run = %+v, %v", dry, err)
	}

	// HTTP preview, presets and capabilities.
	server := httptest.NewServer(s.Handler())
	defer server.Close()
	status, out := actionRequest(t, server, "/api/v1/exports/preview", req, nil)
	if status != http.StatusOK || out["dryRun"] != true || out["status"] != "planned" {
		t.Fatalf("preview HTTP status=%d body=%v", status, out)
	}
	status, out = actionRequest(t, server, "/api/v1/exports/preview", map[string]any{
		"preset": "tf-card-mp3", "bitrate": 192, "to": dest, "songs": []model.Song{song},
	}, nil)
	if status != http.StatusOK {
		t.Fatalf("preview without free hook status=%d body=%v", status, out)
	}
	reqBody, _ := http.NewRequest(http.MethodGet, server.URL+"/api/v1/exports/presets", nil)
	reqBody.Header.Set("X-Music-Token", "test-token")
	resp, err := http.DefaultClient.Do(reqBody)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var presetsResp struct {
		Presets []ExportPreset `json:"presets"`
		Total   int            `json:"total"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&presetsResp); err != nil {
		t.Fatal(err)
	}
	if resp.StatusCode != http.StatusOK || presetsResp.Total < 5 || len(presetsResp.Presets) < 5 {
		t.Fatalf("presets response status=%d body=%+v", resp.StatusCode, presetsResp)
	}
	capsReq, _ := http.NewRequest(http.MethodGet, server.URL+"/api/v1/tools/capabilities", nil)
	capsReq.Header.Set("X-Music-Token", "test-token")
	capsResp, err := http.DefaultClient.Do(capsReq)
	if err != nil {
		t.Fatal(err)
	}
	defer capsResp.Body.Close()
	var caps ToolCapabilities
	if err := json.NewDecoder(capsResp.Body).Decode(&caps); err != nil {
		t.Fatal(err)
	}
	if len(caps.ExportPresets) < 5 {
		t.Fatalf("capabilities export presets = %+v", caps.ExportPresets)
	}
}

func TestExportSelectorsDedupeHistoryM3UAndFailures(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	root := s.Store.Settings().DownloadDir
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	path1 := filepath.Join(root, "A - One.wav")
	path2 := filepath.Join(root, "B - Two.wav")
	makeTone(t, path1, 1)
	makeTone(t, path2, 1)
	_, _ = s.Library.Scan()
	song1, ok := s.localSongForPath(path1)
	if !ok {
		t.Fatalf("local song1 missing after scan: %+v", s.Library.Songs("", 0, 0))
	}
	song2, ok := s.localSongForPath(path2)
	if !ok {
		t.Fatalf("local song2 missing after scan")
	}
	collection, err := s.Store.CreateCollection("我的收藏")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.Store.AddSongs(collection.ID, []model.Song{song2}); err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC()
	s.History.Record(&song2, now)
	s.Downloads.mu.Lock()
	s.Downloads.tasks["dl-test"] = &DownloadTask{
		ID: "dl-test", Status: "done", Path: path1, Song: song1, CreatedAt: now, UpdatedAt: now,
	}
	s.Downloads.order = append(s.Downloads.order, "dl-test")
	s.Downloads.mu.Unlock()

	dest := filepath.Join(t.TempDir(), "out")
	missingPath := filepath.Join(root, "does-not-exist.wav")
	req := ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 128, To: dest,
		Songs:       []model.Song{song1},
		Playlist:    collection.Name,
		DownloadIDs: []string{"dl-test", "missing-dl"},
		History:     true,
		Text:        "A One\nNo Such Track Here",
		M3UContent:  path2 + "\n" + missingPath + "\n",
		LocalPaths:  []string{missingPath},
		Queue:       true,
		Sources:     []string{"local"},
	}
	plan, err := s.Exports.BuildExportPlan(context.Background(), req, false)
	if err != nil {
		t.Fatalf("build selector plan: %v", err)
	}
	summary := plan.Summary
	if summary.Requested != len(plan.Items) || summary.Resolved != 2 || summary.Pending != 2 ||
		summary.Duplicates != 4 || summary.Skipped != 4 {
		t.Fatalf("selector summary = %+v items=%d", summary, len(plan.Items))
	}
	if summary.Failed != 5 {
		t.Fatalf("selector failed count = %d, items=%+v", summary.Failed, plan.Items)
	}
	failedByKind := map[string]int{}
	for _, item := range plan.Items {
		if item.Status == ExportStatusFailed {
			failedByKind[item.Kind]++
		}
	}
	for _, kind := range []string{"download", "text", "m3u", "local_path", "queue"} {
		if failedByKind[kind] == 0 {
			t.Fatalf("missing failed selector kind %s: %+v", kind, failedByKind)
		}
	}
	// Download, text, M3U and history selectors all dedupe against earlier tracks.
	if summary.Skipped != 4 {
		t.Fatalf("dedupe skipped = %d, items=%+v", summary.Skipped, plan.Items)
	}
	for _, item := range plan.Items {
		if item.Status == "pending" && (item.Index < 1 || item.OutputRel == "") {
			t.Fatalf("pending item missing plan output: %+v", item)
		}
	}

	// Library query filter resolves only matching local tracks.
	s.Exports.freeSpace = func(string) (int64, error) { return 1 << 40, nil }
	libPlan, err := s.Exports.BuildExportPlan(context.Background(), ExportRequest{
		Preset: "tf-card-compact", Bitrate: 128, To: filepath.Join(t.TempDir(), "lib"),
		Library: true, LibraryQuery: "A One",
	}, true)
	if err != nil {
		t.Fatalf("library plan: %v", err)
	}
	if libPlan.Summary.Resolved != 1 || len(libPlan.Items) != 1 || libPlan.Items[0].Song == nil ||
		libPlan.Items[0].Song.Name != "One" {
		t.Fatalf("library plan = %+v", libPlan.Items)
	}
}
