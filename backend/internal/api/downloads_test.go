package api

import (
	"context"
	"database/sql"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// newTestDownloadManager builds a DownloadManager without starting the worker
// goroutines, so persistence can be exercised deterministically.
func newTestDownloadManager(t *testing.T, dir string, store *Store) *DownloadManager {
	t.Helper()
	db, err := openDatabase(dir)
	if err != nil {
		t.Fatalf("open database: %v", err)
	}
	return &DownloadManager{
		tasks:      map[string]*DownloadTask{},
		queue:      make(chan string, 16),
		store:      store,
		streams:    NewStreamManager(dir, store),
		db:         db,
		index:      map[string]string{},
		dirtyIDs:   map[string]bool{},
		deletedIDs: map[string]bool{},
	}
}

func TestDownloadHistorySurvivesRestart(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	now := time.Now()
	m.tasks["dl-done"] = &DownloadTask{
		ID: "dl-done", Name: "Finished", Source: "netease", Status: "done",
		Path: "/music/Finished.mp3", CreatedAt: now.Add(-time.Minute),
		Song: model.Song{ID: "1", Source: "netease", Name: "Finished"},
	}
	m.tasks["dl-busy"] = &DownloadTask{
		ID: "dl-busy", Name: "Interrupted", Source: "netease", Status: "downloading",
		CreatedAt: now,
		Song:      model.Song{ID: "2", Source: "netease", Name: "Interrupted"},
	}
	m.order = []string{"dl-done", "dl-busy"}
	m.dirtyIDs["dl-done"] = true
	m.dirtyIDs["dl-busy"] = true
	m.flush()

	var stored int
	if err := m.db.with(func(db *sql.DB) error {
		return db.QueryRow(`SELECT COUNT(*) FROM downloads`).Scan(&stored)
	}); err != nil || stored != 2 {
		t.Fatalf("downloads table rows = %d, err = %v, want 2", stored, err)
	}

	reloaded := newTestDownloadManager(t, dir, store)
	reloaded.load()
	tasks := reloaded.List()
	if len(tasks) != 2 {
		t.Fatalf("loaded %d tasks, want 2", len(tasks))
	}
	// List returns newest first, so the interrupted task is on top.
	if tasks[0].ID != "dl-busy" {
		t.Fatalf("newest task = %q, want dl-busy", tasks[0].ID)
	}
	if tasks[0].Status != "failed" {
		t.Fatalf("interrupted status = %q, want failed", tasks[0].Status)
	}
	if !strings.Contains(tasks[0].Error, "中断") {
		t.Fatalf("interrupted error = %q, want a friendly reason", tasks[0].Error)
	}
	if tasks[1].Status != "done" || tasks[1].Path != "/music/Finished.mp3" {
		t.Fatalf("finished task was not restored: %+v", tasks[1])
	}
	if tasks[1].Song.Name != "Finished" {
		t.Fatalf("song metadata was not restored: %+v", tasks[1].Song)
	}
}

func TestRetryRequeuesFailedTask(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	m.tasks["dl-1"] = &DownloadTask{
		ID: "dl-1", Name: "Broken", Source: "netease", Status: "failed",
		Error: "网络错误", CreatedAt: time.Now(), Received: 42, Total: 100,
		Song: model.Song{ID: "1", Source: "netease", Name: "Broken"},
	}
	m.tasks["dl-2"] = &DownloadTask{
		ID: "dl-2", Name: "Fine", Source: "netease", Status: "done",
		CreatedAt: time.Now(),
		Song:      model.Song{ID: "2", Source: "netease", Name: "Fine"},
	}
	m.order = []string{"dl-1", "dl-2"}

	task, err := m.Retry("dl-1")
	if err != nil {
		t.Fatalf("retry failed task: %v", err)
	}
	if task.Status != "waiting" || task.Error != "" || task.Received != 0 {
		t.Fatalf("retry did not reset the task: %+v", task)
	}
	select {
	case id := <-m.queue:
		if id != "dl-1" {
			t.Fatalf("queued %q, want dl-1", id)
		}
	default:
		t.Fatal("retried task was not queued")
	}

	if _, err := m.Retry("dl-2"); err == nil {
		t.Fatal("expected retry of a finished task to fail")
	}
	if _, err := m.Retry("missing"); err == nil {
		t.Fatal("expected retry of an unknown task to fail")
	}
}

func TestRemoveDeletesPartialFile(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	partial := filepath.Join(dir, "track.mp3.part")
	if err := os.WriteFile(partial, []byte("partial"), 0o644); err != nil {
		t.Fatalf("write part file: %v", err)
	}
	m.tasks["dl-1"] = &DownloadTask{
		ID: "dl-1", Name: "Broken", Source: "netease", Status: "failed",
		Partial: partial, CreatedAt: time.Now(),
	}
	m.order = []string{"dl-1"}

	m.Remove("dl-1")
	if _, err := os.Stat(partial); !os.IsNotExist(err) {
		t.Fatalf("partial file still exists after remove: %v", err)
	}
}

func TestSaveCoverWritesAssetCacheByDefault(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	cover := []byte("\x89PNG\r\n\x1a\ncover-bytes")
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/png")
		_, _ = w.Write(cover)
	}))
	defer server.Close()

	m := newTestDownloadManager(t, dir, store)
	target := filepath.Join(dir, "Artist - Song.mp3")
	path := m.saveCover(context.Background(), target, model.Song{
		ID: "1", Source: "netease", Name: "Song", Cover: server.URL + "/cover.png",
	})
	settings := store.Settings()
	want := cachedCoverPath(settings.AssetCacheDir, target, ".png")
	if path != want {
		t.Fatalf("cover path = %q, want %q", path, want)
	}
	got, err := os.ReadFile(path)
	if err != nil || string(got) != string(cover) {
		t.Fatalf("cover content = %q, %v", got, err)
	}
	// The music folder must stay audio-only unless the user opts in.
	if _, err := os.Stat(strings.TrimSuffix(target, ".mp3") + ".cover.png"); !os.IsNotExist(err) {
		t.Fatalf("cover leaked into the music folder: %v", err)
	}
}

func TestSaveCoverExportsSidecarWhenRequested(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	current := store.Settings()
	current.ExportAssetsToSongFolder = true
	if _, err := store.UpdateSettings(current); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/png")
		_, _ = w.Write([]byte("\x89PNG\r\n\x1a\ncover-bytes"))
	}))
	defer server.Close()

	m := newTestDownloadManager(t, dir, store)
	target := filepath.Join(dir, "Artist - Song.mp3")
	if path := m.saveCover(context.Background(), target, model.Song{
		ID: "1", Source: "netease", Name: "Song", Cover: server.URL + "/cover.png",
	}); path == "" {
		t.Fatal("cover not cached")
	}
	if _, err := os.Stat(strings.TrimSuffix(target, ".mp3") + ".cover.png"); err != nil {
		t.Fatalf("sidecar not exported: %v", err)
	}
}

func TestSaveCoverIgnoresNonImage(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		_, _ = w.Write([]byte("<html>not an image</html>"))
	}))
	defer server.Close()

	m := newTestDownloadManager(t, dir, store)
	target := filepath.Join(dir, "Artist - Song.mp3")
	if path := m.saveCover(context.Background(), target, model.Song{
		ID: "1", Source: "netease", Name: "Song", Cover: server.URL + "/cover.jpg",
	}); path != "" {
		t.Fatalf("non-image cover was saved at %q", path)
	}
}

func TestLoadBackfillsSidecarsForDoneTasks(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	audio := filepath.Join(dir, "Artist - Song.mp3")
	if err := os.WriteFile(audio, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	base := strings.TrimSuffix(audio, filepath.Ext(audio))
	if err := os.WriteFile(base+".lrc", []byte("[00:00.00]hi"), 0o644); err != nil {
		t.Fatalf("write lrc: %v", err)
	}
	if err := os.WriteFile(base+".cover.jpg", []byte("cover"), 0o644); err != nil {
		t.Fatalf("write cover: %v", err)
	}

	m := newTestDownloadManager(t, dir, store)
	m.tasks["dl-1"] = &DownloadTask{
		ID: "dl-1", Name: "Song", Source: "netease", Status: "done",
		Path: audio, CreatedAt: time.Now(),
		Song: model.Song{ID: "1", Source: "netease", Name: "Song"},
	}
	m.order = []string{"dl-1"}
	m.dirtyIDs["dl-1"] = true
	m.flush()

	reloaded := newTestDownloadManager(t, dir, store)
	reloaded.load()
	tasks := reloaded.List()
	if len(tasks) != 1 {
		t.Fatalf("loaded %d tasks, want 1", len(tasks))
	}
	if tasks[0].LyricPath != base+".lrc" {
		t.Fatalf("lyric path = %q", tasks[0].LyricPath)
	}
	if tasks[0].CoverPath != base+".cover.jpg" {
		t.Fatalf("cover path = %q", tasks[0].CoverPath)
	}
}

func TestRepairAssetsFetchesMissingCover(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	// The test covers artwork only; skip lyric lookups against real providers.
	settings := store.Settings()
	settings.EmbedLyrics = false
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	cover := []byte("\xff\xd8\xffcover")
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(cover)
	}))
	defer server.Close()

	audio := filepath.Join(dir, "Artist - Song.mp3")
	if err := os.WriteFile(audio, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	m.tasks["dl-1"] = &DownloadTask{
		ID: "dl-1", Name: "Song", Source: "netease", Status: "done",
		Path: audio, CreatedAt: time.Now(),
		Song: model.Song{
			ID: "1", Source: "netease", Name: "Song", Cover: server.URL + "/cover.jpg",
		},
	}
	m.order = []string{"dl-1"}

	if _, err := m.RepairAssets("dl-1"); err != nil {
		t.Fatalf("repair: %v", err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if task, ok := m.get("dl-1"); ok && task.CoverPath != "" {
			if got, err := os.ReadFile(task.CoverPath); err != nil || string(got) != string(cover) {
				t.Fatalf("cover = %q, %v", got, err)
			}
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("cover was not repaired in time")
}

func TestRepairAssetsRejectsUnfinishedTask(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	m.tasks["dl-1"] = &DownloadTask{
		ID: "dl-1", Name: "Song", Status: "downloading", CreatedAt: time.Now(),
	}
	if _, err := m.RepairAssets("dl-1"); err == nil {
		t.Fatal("expected unfinished task to be rejected")
	}
}

func TestRepairMissingAssetsQueuesOldDownloads(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	// The test covers artwork only; skip lyric lookups against real providers.
	settings := store.Settings()
	settings.EmbedLyrics = false
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	cover := []byte("\xff\xd8\xffbulk-cover")
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(cover)
	}))
	defer server.Close()

	m := newTestDownloadManager(t, dir, store)
	now := time.Now()
	for _, name := range []string{"One", "Two"} {
		audio := filepath.Join(dir, "Artist - "+name+".mp3")
		if err := os.WriteFile(audio, []byte("audio-"+name), 0o644); err != nil {
			t.Fatalf("write audio: %v", err)
		}
		id := "dl-" + strings.ToLower(name)
		m.tasks[id] = &DownloadTask{
			ID: id, Name: name, Source: "netease", Status: "done",
			Path: audio, CreatedAt: now,
			Song: model.Song{
				ID: name, Source: "netease", Name: name, Cover: server.URL + "/cover.jpg",
			},
		}
		m.order = append(m.order, id)
	}
	// Finished but the file is gone: must be skipped, not queued.
	m.tasks["dl-gone"] = &DownloadTask{
		ID: "dl-gone", Name: "Gone", Status: "done",
		Path: filepath.Join(dir, "missing.mp3"), CreatedAt: now,
	}
	m.order = append(m.order, "dl-gone")

	if queued := m.RepairMissingAssets(); queued != 2 {
		t.Fatalf("queued %d tasks, want 2", queued)
	}

	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		done := 0
		m.mu.RLock()
		for _, id := range []string{"dl-one", "dl-two"} {
			if task := m.tasks[id]; task != nil && task.CoverPath != "" {
				if _, err := os.Stat(task.CoverPath); err == nil {
					done++
				}
			}
		}
		m.mu.RUnlock()
		if done == 2 {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("bulk repair did not fetch both covers in time")
}

func TestEnqueueSkipsSongsAlreadyQueuedOrOnDisk(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	audio := filepath.Join(dir, "Artist - One.mp3")
	if err := os.WriteFile(audio, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	m.tasks["dl-one"] = &DownloadTask{
		ID: "dl-one", Status: "done", Path: audio,
		Song: model.Song{ID: "1", Source: "netease", Name: "One"},
	}
	m.tasks["dl-two"] = &DownloadTask{
		ID: "dl-two", Status: "downloading",
		Song: model.Song{ID: "2", Source: "netease", Name: "Two"},
	}
	m.tasks["dl-gone"] = &DownloadTask{
		ID: "dl-gone", Status: "done", Path: filepath.Join(dir, "gone.mp3"),
		Song: model.Song{ID: "3", Source: "netease", Name: "Gone"},
	}
	m.order = []string{"dl-one", "dl-two", "dl-gone"}

	queued := m.Enqueue([]model.Song{
		{ID: "1", Source: "netease", Name: "One"},
		{ID: "2", Source: "netease", Name: "Two"},
		{ID: "3", Source: "netease", Name: "Gone"},
		{ID: "1", Source: "netease", Name: "One"},
		{ID: "4", Source: "qq", Name: "Other platform"},
	})
	if len(queued) != 2 {
		t.Fatalf("queued %d tasks, want 2: %+v", len(queued), queued)
	}
	if queued[0].Song.ID != "3" || queued[1].Song.ID != "4" {
		t.Fatalf("unexpected queued songs: %q, %q", queued[0].Song.ID, queued[1].Song.ID)
	}
	if len(m.order) != 5 {
		t.Fatalf("order has %d entries, want 5", len(m.order))
	}
}

func TestDownloadIndexSurvivesClearedHistory(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	audio := filepath.Join(dir, "Artist - Kept.mp3")
	if err := os.WriteFile(audio, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	song := model.Song{ID: "42", Source: "netease", Name: "Kept", Artist: "Artist"}
	m.index[songIdentity(song)] = audio
	m.putIndexEntry(songIdentity(song), audio)

	// The user clears the finished list; the file stays on disk.
	reloaded := newTestDownloadManager(t, dir, store)
	reloaded.loadIndex()
	if queued := reloaded.Enqueue([]model.Song{song}); len(queued) != 0 {
		t.Fatalf("queued %d tasks for an already downloaded song", len(queued))
	}
	if keys := reloaded.DownloadedKeys(); len(keys) != 1 || keys[0] != songIdentity(song) {
		t.Fatalf("downloaded keys = %v, want the kept song", keys)
	}

	// Deleting the file outside the app makes the song downloadable again.
	if err := os.Remove(audio); err != nil {
		t.Fatalf("remove audio: %v", err)
	}
	if keys := reloaded.DownloadedKeys(); len(keys) != 0 {
		t.Fatalf("downloaded keys = %v, want none after deleting the file", keys)
	}
	if queued := reloaded.Enqueue([]model.Song{song}); len(queued) != 1 {
		t.Fatalf("queued %d tasks, want 1 after the file was deleted", len(queued))
	}
}

func TestDownloadIndexBackfillsFromFinishedTasks(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	m := newTestDownloadManager(t, dir, store)
	audio := filepath.Join(dir, "Old.mp3")
	if err := os.WriteFile(audio, []byte("audio"), 0o644); err != nil {
		t.Fatalf("write audio: %v", err)
	}
	song := model.Song{ID: "7", Source: "qq", Name: "Old"}
	m.tasks["dl-old"] = &DownloadTask{
		ID: "dl-old", Status: "done", Path: audio, Song: song,
	}
	m.loadIndex()
	if keys := m.DownloadedKeys(); len(keys) != 1 || keys[0] != songIdentity(song) {
		t.Fatalf("downloaded keys = %v, want the finished task", keys)
	}
	var storedPath string
	if err := m.db.with(func(db *sql.DB) error {
		return db.QueryRow(
			`SELECT path FROM download_index WHERE key = ?`, songIdentity(song),
		).Scan(&storedPath)
	}); err != nil || storedPath != audio {
		t.Fatalf("index was not persisted: path=%q err=%v", storedPath, err)
	}
}

// newQualityTestManager prepares a local-library song whose size implies about
// 100 kbps at a 10 second duration, so post-download bitrate checks are
// deterministic without hitting a network provider.
func newQualityTestManager(t *testing.T) (*DownloadManager, string, model.Song) {
	t.Helper()
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	downloads := filepath.Join(dir, "downloads")
	settings := store.Settings()
	settings.DownloadDir = downloads
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	if err := os.MkdirAll(downloads, 0o755); err != nil {
		t.Fatalf("mkdir downloads: %v", err)
	}
	source := filepath.Join(downloads, "source.mp3")
	if err := os.WriteFile(source, make([]byte, 125000), 0o644); err != nil {
		t.Fatalf("write source: %v", err)
	}
	song := model.Song{
		ID: "local-quality", Source: "local", Name: "Low", Artist: "Tester",
		Duration: 10, Link: source, Ext: "mp3",
	}
	return newTestDownloadManager(t, dir, store), downloads, song
}

func TestDownloadQualityFloorRejectsLowBitrateFile(t *testing.T) {
	m, downloads, song := newQualityTestManager(t)
	tasks := m.EnqueueWithOptions([]model.Song{song}, QualityOptions{MinBitrate: 320})
	if len(tasks) != 1 {
		t.Fatalf("queued %d tasks, want 1", len(tasks))
	}
	m.process(tasks[0].ID)
	task, ok := m.get(tasks[0].ID)
	if !ok {
		t.Fatal("task disappeared")
	}
	if task.Status != "failed" {
		t.Fatalf("low bitrate download status = %q, want failed (%+v)", task.Status, task)
	}
	if !strings.Contains(task.Error, "kbps") {
		t.Fatalf("error should explain the bitrate floor, got %q", task.Error)
	}
	if task.ActualBitrate <= 0 || task.ActualBitrate >= 320 {
		t.Fatalf("actual bitrate = %d, want a value below 320", task.ActualBitrate)
	}
	if _, err := os.Stat(filepath.Join(downloads, "Tester - Low.mp3")); !os.IsNotExist(err) {
		t.Fatalf("rejected file must be removed, stat err = %v", err)
	}
}

func TestDownloadQualityFloorAcceptsMatchingBitrate(t *testing.T) {
	m, downloads, song := newQualityTestManager(t)
	tasks := m.EnqueueWithOptions([]model.Song{song}, QualityOptions{
		MinBitrate:     64,
		PreferLossless: true,
	})
	if len(tasks) != 1 {
		t.Fatalf("queued %d tasks, want 1", len(tasks))
	}
	m.process(tasks[0].ID)
	task, _ := m.get(tasks[0].ID)
	if task.Status != "done" {
		t.Fatalf("status = %q, want done (%+v)", task.Status, task)
	}
	if task.ActualBitrate < 90 || task.ActualBitrate > 110 {
		t.Fatalf("actual bitrate = %d, want about 100", task.ActualBitrate)
	}
	if task.Lossless {
		t.Fatal("mp3 must not be marked lossless")
	}
	if task.ActualExt != "mp3" {
		t.Fatalf("actual ext = %q", task.ActualExt)
	}
	target := filepath.Join(downloads, "Tester - Low.mp3")
	if stat, err := os.Stat(target); err != nil || stat.Size() != 125000 {
		t.Fatalf("accepted file missing or wrong size: %v", err)
	}
}

func TestReusedDownloadReportsTheFileItFound(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	downloads := filepath.Join(dir, "downloads")
	settings := store.Settings()
	settings.DownloadDir = downloads
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	if err := os.MkdirAll(downloads, 0o755); err != nil {
		t.Fatalf("mkdir downloads: %v", err)
	}
	target := filepath.Join(downloads, "Tester - Tone.wav")
	if err := os.WriteFile(target, testWAVBytes(16000), 0o644); err != nil {
		t.Fatalf("write existing wav: %v", err)
	}
	old := model.Song{
		ID: "old", Source: "qq", Name: "Tone", Artist: "Tester",
		Album: "First", Duration: 1,
	}
	m := newTestDownloadManager(t, dir, store)
	m.tasks["dl-old"] = &DownloadTask{
		ID: "dl-old", Status: "done", Path: target, Song: old,
		ActualBitrate: 999, // wrong value recorded by the earlier buggy path
	}
	m.order = append(m.order, "dl-old")
	source := filepath.Join(downloads, "source.wav")
	if err := os.WriteFile(source, testWAVBytes(16000), 0o644); err != nil {
		t.Fatalf("write source: %v", err)
	}
	fresh := model.Song{
		ID: "new", Source: "local", Name: "Tone", Artist: "Tester",
		Album: "First", Duration: 1, Link: source, Ext: "wav",
	}
	tasks := m.Enqueue([]model.Song{fresh})
	if len(tasks) != 1 {
		t.Fatalf("queued %d tasks, want 1", len(tasks))
	}
	m.process(tasks[0].ID)
	task, _ := m.get(tasks[0].ID)
	if task.Status != "done" || !task.Reused {
		t.Fatalf("status = %q reused = %v, want done/reused (%+v)", task.Status, task.Reused, task)
	}
	if task.Path != target {
		t.Fatalf("path = %q, want the reused file %q", task.Path, target)
	}
	_, want := probeAudioInfo(target, 16044)
	if want == 0 || task.ActualBitrate != want {
		t.Fatalf("actual bitrate = %d, want the file's own %d", task.ActualBitrate, want)
	}
	if task.LyricPath != "" || task.CoverPath != "" {
		t.Fatalf("reused file must keep its assets, got lyric %q cover %q", task.LyricPath, task.CoverPath)
	}
}

func TestSameTrackMetaRejectsAnotherVersion(t *testing.T) {
	base := model.Song{
		ID: "a", Source: "qq", Name: "River Flows in You", Artist: "Yiruma",
		Album: "First", Duration: 220,
	}
	same := model.Song{
		ID: "b", Source: "netease", Name: "River Flows in You", Artist: "Yiruma",
		Album: "First", Duration: 222,
	}
	if !sameTrackMeta(base, same) {
		t.Fatal("same title/artist/album/duration must be reusable")
	}
	otherAlbum := same
	otherAlbum.Album = "Another Compilation"
	if sameTrackMeta(base, otherAlbum) {
		t.Fatal("a different album is a different version")
	}
	otherLength := same
	otherLength.Album = ""
	otherLength.Duration = 180
	if sameTrackMeta(base, otherLength) {
		t.Fatal("a clearly different duration is a different version")
	}
}

func TestDownloadDoesNotReuseFileForAnotherVersion(t *testing.T) {
	dir := t.TempDir()
	store, err := OpenStore(dir)
	if err != nil {
		t.Fatalf("open store: %v", err)
	}
	downloads := filepath.Join(dir, "downloads")
	settings := store.Settings()
	settings.DownloadDir = downloads
	if _, err := store.UpdateSettings(settings); err != nil {
		t.Fatalf("update settings: %v", err)
	}
	if err := os.MkdirAll(downloads, 0o755); err != nil {
		t.Fatalf("mkdir downloads: %v", err)
	}
	oldPath := filepath.Join(downloads, "Yiruma - River Flows in You.mp3")
	if err := os.WriteFile(oldPath, []byte("old audio"), 0o644); err != nil {
		t.Fatalf("write old audio: %v", err)
	}
	old := model.Song{
		ID: "old", Source: "qq", Name: "River Flows in You", Artist: "Yiruma",
		Album: "First", Duration: 220,
	}
	m := newTestDownloadManager(t, dir, store)
	m.tasks["dl-old"] = &DownloadTask{
		ID: "dl-old", Status: "done", Path: oldPath, Song: old,
	}
	m.order = append(m.order, "dl-old")

	source := filepath.Join(downloads, "source.mp3")
	if err := os.WriteFile(source, []byte("new audio"), 0o644); err != nil {
		t.Fatalf("write source: %v", err)
	}
	fresh := model.Song{
		ID: "new", Name: "River Flows in You", Artist: "Yiruma",
		Album: "Another Compilation", Duration: 220, Source: "local",
		Link: source, Ext: "mp3",
	}
	tasks := m.Enqueue([]model.Song{fresh})
	if len(tasks) != 1 {
		t.Fatalf("queued %d tasks, want 1", len(tasks))
	}
	m.process(tasks[0].ID)
	task, _ := m.get(tasks[0].ID)
	if task.Status != "done" {
		t.Fatalf("status = %q (%+v)", task.Status, task)
	}
	if task.Path == oldPath {
		t.Fatal("another version must not overwrite the existing file")
	}
	if !strings.Contains(filepath.Base(task.Path), " (1)") {
		t.Fatalf("new version should get a numbered copy, got %q", task.Path)
	}
	if task.Reused {
		t.Fatal("a different version must not be marked reused")
	}
	if data, err := os.ReadFile(oldPath); err != nil || string(data) != "old audio" {
		t.Fatalf("existing audio was touched: %q, %v", data, err)
	}
}
