package main

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func TestCLIBackupExportImportRoundTrip(t *testing.T) {
	service, err := coreapi.NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	fav := model.Song{
		ID: "qq-1", Name: "晴天", Artist: "周杰伦", Source: "qq",
		Extra: map[string]string{"songmid": "kept"},
	}
	if _, err := service.Store.AddSongs("favorites", []model.Song{fav}); err != nil {
		t.Fatal(err)
	}
	playlist, err := service.Store.CreateCollection("通勤")
	if err != nil {
		t.Fatal(err)
	}
	local := model.Song{ID: "local-1", Name: "七里香", Artist: "周杰伦", Source: "local", Size: 12345, Bitrate: 320}
	if _, err := service.Store.AddSongs(playlist.ID, []model.Song{local}); err != nil {
		t.Fatal(err)
	}
	settings := service.Store.Settings()
	settings.DownloadProfile = "high"
	if _, err := service.Store.UpdateSettings(settings); err != nil {
		t.Fatal(err)
	}
	service.History.Record(&fav, time.Now().Add(-time.Minute))

	server := httptest.NewServer(service.Handler())
	defer server.Close()
	base := []string{"--core", server.URL, "--token", "test-token"}

	// export --out --json writes a valid bundle and prints a JSON summary.
	outFile := filepath.Join(t.TempDir(), "soundisle-backup.json")
	code, stdout, stderr := captureRun(t, append(append([]string{}, base...),
		"--json", "backup", "export", "--out", outFile))
	if code != 0 {
		t.Fatalf("backup export --out = %d, stdout=%s stderr=%s", code, stdout, stderr)
	}
	var summary map[string]any
	if err := json.Unmarshal([]byte(stdout), &summary); err != nil {
		t.Fatalf("export summary is not JSON: %v: %s", err, stdout)
	}
	if summary["ok"] != true || summary["path"] != outFile ||
		summary["collections"].(float64) != 2 || summary["songs"].(float64) != 2 ||
		summary["history"].(float64) != 1 {
		t.Fatalf("unexpected export summary: %v", summary)
	}
	raw, err := os.ReadFile(outFile)
	if err != nil {
		t.Fatal(err)
	}
	var bundle coreapi.BackupBundle
	if err := json.Unmarshal(raw, &bundle); err != nil {
		t.Fatalf("written backup invalid: %v", err)
	}
	if bundle.Format != "soundisle-backup" || bundle.SchemaVersion != 1 ||
		len(bundle.Collections) != 2 || len(bundle.History) != 1 {
		t.Fatalf("unexpected backup content: %+v", bundle)
	}
	if strings.Contains(string(raw), "downloadDir") || strings.Contains(string(raw), "cookies") {
		t.Fatalf("backup leaked local settings: %s", raw)
	}

	// export without --out keeps stdout a pure JSON document.
	code, stdout, stderr = captureRun(t, append(append([]string{}, base...), "backup", "export"))
	if code != 0 {
		t.Fatalf("backup export = %d, stderr=%s", code, stderr)
	}
	var piped coreapi.BackupBundle
	if err := json.Unmarshal([]byte(stdout), &piped); err != nil {
		t.Fatalf("stdout export is not pure JSON: %v: %s", err, stdout)
	}
	if piped.Format != "soundisle-backup" || len(piped.Collections) != 2 {
		t.Fatalf("unexpected piped bundle: %+v", piped)
	}

	// Add new data, then import the older backup: it must merge, not wipe.
	extra := model.Song{ID: "kugou-2", Name: "Lemon", Artist: "米津玄師", Source: "kugou"}
	if _, err := service.Store.AddSongs("favorites", []model.Song{extra}); err != nil {
		t.Fatal(err)
	}
	code, stdout, stderr = captureRun(t, append(append([]string{}, base...),
		"--json", "backup", "import", outFile))
	if code != 0 {
		t.Fatalf("backup import = %d, stdout=%s stderr=%s", code, stdout, stderr)
	}
	var imported coreapi.BackupImportSummary
	if err := json.Unmarshal([]byte(stdout), &imported); err != nil {
		t.Fatalf("import summary is not JSON: %v: %s", err, stdout)
	}
	if imported.CollectionsMerged != 2 || imported.CollectionsCreated != 0 ||
		imported.SongsAdded != 0 || imported.SongsSkipped != 2 ||
		imported.HistoryAdded != 0 || imported.HistorySkipped != 1 ||
		!imported.SettingsApplied {
		t.Fatalf("unexpected import summary: %+v", imported)
	}
	favAfter, _ := service.Store.Collection("favorites")
	if len(favAfter.Songs) != 2 {
		t.Fatalf("import overwrote existing favorites: %+v", favAfter.Songs)
	}

	// Invalid file fails with a structured JSON error and leaves data alone.
	bad := filepath.Join(t.TempDir(), "bad.json")
	if err := os.WriteFile(bad, []byte("{"), 0o600); err != nil {
		t.Fatal(err)
	}
	code, stdout, stderr = captureRun(t, append(append([]string{}, base...),
		"--json", "backup", "import", bad))
	if code == 0 || !strings.Contains(stdout, `"error"`) || !strings.Contains(stderr, "not valid JSON") {
		t.Fatalf("invalid import = %d stdout=%s stderr=%s", code, stdout, stderr)
	}
	if cols := service.Store.Collections(); len(cols) != 2 {
		t.Fatalf("invalid import changed collections: %+v", cols)
	}

	// Missing usage returns exit code 2.
	if code, _, _ := captureRun(t, []string{"--core", server.URL, "--token", "test-token", "backup"}); code != 2 {
		t.Fatalf("backup without action = %d, want 2", code)
	}
}
