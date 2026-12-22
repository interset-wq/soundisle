package api

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/dhowden/tag"
	"github.com/guohuiyuan/music-lib/model"
)

type DownloadTask struct {
	ID        string     `json:"id"`
	Name      string     `json:"name"`
	Artist    string     `json:"artist"`
	Album     string     `json:"album"`
	Cover     string     `json:"cover"`
	Source    string     `json:"source"`
	Status    string     `json:"status"` // waiting | downloading | done | failed | canceled
	Error     string     `json:"error,omitempty"`
	Path      string     `json:"path,omitempty"`
	LyricPath string     `json:"lyricPath,omitempty"`
	CoverPath string     `json:"coverPath,omitempty"`
	Total     int64      `json:"total"`
	Received  int64      `json:"received"`
	CreatedAt time.Time  `json:"createdAt"`
	UpdatedAt time.Time  `json:"updatedAt"`
	Finished  *time.Time `json:"finishedAt,omitempty"`
	// Partial points at the in-progress ".part" file so a retry can resume
	// instead of downloading the whole track again.
	Partial string `json:"partial,omitempty"`
	// Song is kept so history survives restarts and a failed task can be
	// retried without re-searching for the track.
	Song      model.Song `json:"song"`
	canceled  bool
	Repairing bool `json:"repairing,omitempty"`

	// Fallback records that the audio came from another platform because the
	// requested one could not provide it. The fields let the UI and CLI show
	// the actual version instead of silently pretending nothing happened.
	Fallback      bool   `json:"fallback,omitempty"`
	ActualSource  string `json:"actualSource,omitempty"`
	ActualName    string `json:"actualName,omitempty"`
	ActualArtist  string `json:"actualArtist,omitempty"`
	ActualExt     string `json:"actualExt,omitempty"`
	ActualBitrate int    `json:"actualBitrate,omitempty"`
	Lossless      bool   `json:"lossless,omitempty"`
	Preview       bool   `json:"preview,omitempty"`
	// Reused means an existing file with the same name already held this exact
	// track, so no download happened and its lyrics/cover were left untouched.
	Reused bool `json:"reused,omitempty"`

	// Dir is where this task will write its file. It is copied from the shared
	// settings at enqueue time so an agent can tell the user where the audio
	// went even before the download finishes (the user may have changed the
	// download folder in the app UI).
	Dir string `json:"dir,omitempty"`

	// Quality options are kept with the task so a retry uses the same policy
	// instead of silently falling back to any version.
	MinBitrate      int    `json:"minBitrate,omitempty"`
	PreferLossless  bool   `json:"preferLossless,omitempty"`
	Profile         string `json:"profile,omitempty"`
	RequestedFormat string `json:"requestedFormat,omitempty"`
	RequestedTier   string `json:"requestedTier,omitempty"`
	TargetBitrate   int    `json:"targetBitrate,omitempty"`

	// Resolution report persisted with the task: chosen source tier/format,
	// planned output format, and downgrade/upgrade/transcode/fallback reasons.
	ChosenTier      string   `json:"chosenTier,omitempty"`
	ChosenTierLabel string   `json:"chosenTierLabel,omitempty"`
	SourceFormat    string   `json:"sourceFormat,omitempty"`
	OutputFormat    string   `json:"outputFormat,omitempty"`
	Downgraded      bool     `json:"downgraded,omitempty"`
	Upgraded        bool     `json:"upgraded,omitempty"`
	TranscodeNeeded bool     `json:"transcodeNeeded,omitempty"`
	FallbackSteps   []string `json:"fallbackSteps,omitempty"`
	QualityReason   string   `json:"qualityReason,omitempty"`
}

type DownloadManager struct {
	mu      sync.RWMutex
	tasks   map[string]*DownloadTask
	order   []string
	queue   chan string
	store   *Store
	streams *StreamManager

	// Downloads used to live only in memory, so killing the app wiped the
	// history. Records are mirrored in the downloads table and reloaded on
	// startup; interrupted tasks are surfaced as failed with a clear reason.
	db         *dbHandle
	dirtyIDs   map[string]bool
	deletedIDs map[string]bool

	// index maps a song identity (platform + id) to the file that was already
	// downloaded, independently of the task history. Clearing the download
	// list must not allow a second copy of the same track to be fetched.
	index map[string]string

	// Repairing old downloads can trigger several platform searches per track.
	// A small gate keeps a "repair everything" tap from flooding the network.
	repairOnce sync.Once
	repairSem  chan struct{}

	// onChange is notified outside the lock after every visible task mutation,
	// so the event stream can follow downloads without polling the whole list.
	onChange func(DownloadChange)
}

// DownloadChange describes one mutation made by the download manager. Before is
// the zero task for newly queued entries, and Kind is queued, updated or removed.
type DownloadChange struct {
	Before DownloadTask
	After  DownloadTask
	Kind   string
}

const downloadHistoryLimit = 300

func NewDownloadManager(store *Store, streams *StreamManager) *DownloadManager {
	m := &DownloadManager{
		tasks:      map[string]*DownloadTask{},
		queue:      make(chan string, 1024),
		store:      store,
		streams:    streams,
		index:      map[string]string{},
		dirtyIDs:   map[string]bool{},
		deletedIDs: map[string]bool{},
	}
	if store != nil && store.db != nil {
		m.db = store.db
	}
	m.load()
	m.loadIndex()
	go m.worker()
	go m.saveLoop()
	return m
}

func (m *DownloadManager) load() {
	if m.db == nil {
		return
	}
	var records []DownloadTask
	_ = m.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT data FROM downloads ORDER BY position, id`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var raw string
			if err := rows.Scan(&raw); err != nil {
				return err
			}
			var task DownloadTask
			if json.Unmarshal([]byte(raw), &task) == nil {
				records = append(records, task)
			}
		}
		return rows.Err()
	})
	if len(records) == 0 {
		return
	}
	sort.SliceStable(records, func(i, j int) bool {
		return records[i].CreatedAt.Before(records[j].CreatedAt)
	})
	now := time.Now()
	loaded := make([]*DownloadTask, 0, len(records))
	for i := range records {
		task := records[i]
		if strings.TrimSpace(task.ID) == "" {
			continue
		}
		switch task.Status {
		case "waiting", "downloading":
			// The worker died with the process; nothing is downloading now.
			finished := now
			task.Status = "failed"
			task.Error = "下载被中断（App 已退出），可重试"
			task.Finished = &finished
		case "canceled":
			continue
		}
		if task.Partial != "" {
			if stat, statErr := os.Stat(task.Partial); statErr == nil && stat.Mode().IsRegular() {
				if task.Received < stat.Size() {
					task.Received = stat.Size()
				}
			} else {
				task.Partial = ""
			}
		}
		// Backfill asset paths for tasks created by older versions or written by
		// the current cache: the files are already on disk even though the
		// record has no paths yet.
		if task.Status == "done" && task.Path != "" {
			if task.LyricPath == "" {
				if lrc := cachedLyricPath(m.assetRoot(), task.Path); fileExists(lrc) {
					task.LyricPath = lrc
				} else if lrc := lyricSidecarPath(task.Path); fileExists(lrc) {
					task.LyricPath = lrc
				}
			}
			if task.CoverPath == "" {
				if side := findCachedCover(m.assetRoot(), task.Path); side.path != "" {
					task.CoverPath = side.path
				} else if side := findSidecarCover(task.Path); side.path != "" {
					task.CoverPath = side.path
				}
			}
		}
		task.canceled = false
		// A repair goroutine cannot survive a restart; clear the flag so the
		// UI does not show an endless spinner.
		task.Repairing = false
		loaded = append(loaded, &task)
	}
	if len(loaded) > downloadHistoryLimit {
		loaded = loaded[len(loaded)-downloadHistoryLimit:]
	}
	m.mu.Lock()
	for _, task := range loaded {
		m.tasks[task.ID] = task
		m.order = append(m.order, task.ID)
		m.markDirtyLocked(task.ID)
	}
	m.mu.Unlock()
	m.flush()
}

// markDirtyLocked queues one task so the next flush only rewrites that row.
func (m *DownloadManager) markDirtyLocked(id string) {
	if m.dirtyIDs == nil {
		m.dirtyIDs = map[string]bool{}
	}
	m.dirtyIDs[id] = true
}

func (m *DownloadManager) markDeletedLocked(id string) {
	if m.deletedIDs == nil {
		m.deletedIDs = map[string]bool{}
	}
	m.deletedIDs[id] = true
	delete(m.dirtyIDs, id)
}

// loadIndex restores the identity -> file mapping. Entries whose file was
// deleted outside the app are dropped, and finished tasks are folded in so
// installs that predate the index start with a complete one.
func (m *DownloadManager) loadIndex() {
	m.mu.Lock()
	if m.index == nil {
		m.index = map[string]string{}
	}
	m.mu.Unlock()
	if m.db != nil {
		_ = m.db.with(func(db *sql.DB) error {
			rows, err := db.Query(`SELECT key, path FROM download_index`)
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var key, path string
				if err := rows.Scan(&key, &path); err != nil {
					return err
				}
				if key != "" && path != "" && fileExists(path) {
					m.mu.Lock()
					m.index[key] = path
					m.mu.Unlock()
				}
			}
			return rows.Err()
		})
	}
	added := map[string]string{}
	m.mu.Lock()
	for _, task := range m.tasks {
		if task.Status != "done" || task.Path == "" || !fileExists(task.Path) {
			continue
		}
		key := songIdentity(task.Song)
		if key == "" {
			continue
		}
		if _, ok := m.index[key]; !ok {
			m.index[key] = task.Path
			added[key] = task.Path
		}
	}
	m.mu.Unlock()
	if len(added) > 0 {
		m.putIndexEntries(added)
	}
}

func (m *DownloadManager) putIndexEntries(entries map[string]string) {
	if m.db == nil || len(entries) == 0 {
		return
	}
	_ = m.db.tx(func(tx *sql.Tx) error {
		for key, path := range entries {
			if _, err := tx.Exec(
				`INSERT INTO download_index(key, path) VALUES(?, ?)
				 ON CONFLICT(key) DO UPDATE SET path = excluded.path`,
				key, path,
			); err != nil {
				return err
			}
		}
		return nil
	})
}

func (m *DownloadManager) putIndexEntry(key, path string) {
	m.putIndexEntries(map[string]string{key: path})
}

func (m *DownloadManager) deleteIndexEntries(keys []string) {
	if m.db == nil || len(keys) == 0 {
		return
	}
	_ = m.db.tx(func(tx *sql.Tx) error {
		for _, key := range keys {
			if _, err := tx.Exec(`DELETE FROM download_index WHERE key = ?`, key); err != nil {
				return err
			}
		}
		return nil
	})
}

// DownloadedKeys lists identities whose file is still on disk. The UI uses it
// to mark songs as downloaded and to avoid offering the download action twice.
func (m *DownloadManager) DownloadedKeys() []string {
	m.mu.RLock()
	keys := make([]string, 0, len(m.index))
	for key, path := range m.index {
		if key != "" && fileExists(path) {
			keys = append(keys, key)
		}
	}
	m.mu.RUnlock()
	sort.Strings(keys)
	return keys
}

// CompletedTaskForSong returns the newest finished download whose file is
// still on disk, so exporters can reuse an existing local copy instead of
// downloading the same track again. A synthetic done task is returned when the
// persistent index points at a valid file but the task history was cleared.
func (m *DownloadManager) CompletedTaskForSong(song model.Song) (DownloadTask, bool) {
	key := songIdentity(song)
	m.mu.RLock()
	defer m.mu.RUnlock()
	for i := len(m.order) - 1; i >= 0; i-- {
		task, ok := m.tasks[m.order[i]]
		if !ok || task.Status != "done" || task.Path == "" || !fileExists(task.Path) {
			continue
		}
		if (key != "" && songIdentity(task.Song) == key) || sameSong(task.Song, song) {
			return *task, true
		}
	}
	if key != "" {
		if path, ok := m.index[key]; ok && fileExists(path) {
			return DownloadTask{
				Status: "done", Path: path, Song: song, ActualExt: strings.TrimPrefix(filepath.Ext(path), "."),
			}, true
		}
	}
	return DownloadTask{}, false
}

func (m *DownloadManager) saveLoop() {
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for range ticker.C {
		m.flush()
	}
}

// flush writes dirty task rows and deletions, batched into one transaction.
// Progress updates only mark their own task, so a busy download never forces
// the whole history to be rewritten.
func (m *DownloadManager) flush() {
	m.mu.Lock()
	if m.db == nil || (len(m.dirtyIDs) == 0 && len(m.deletedIDs) == 0) {
		m.mu.Unlock()
		return
	}
	dirty := m.dirtyIDs
	deleted := m.deletedIDs
	m.dirtyIDs = map[string]bool{}
	m.deletedIDs = map[string]bool{}

	positions := make(map[string]int, len(m.order))
	for i, id := range m.order {
		positions[id] = i
	}
	type downloadRow struct {
		id       string
		position int
		data     string
	}
	var rows []downloadRow
	for id := range dirty {
		task, ok := m.tasks[id]
		if !ok {
			if deleted == nil {
				deleted = map[string]bool{}
			}
			deleted[id] = true
			continue
		}
		raw, err := json.Marshal(*task)
		if err != nil {
			continue
		}
		rows = append(rows, downloadRow{id: id, position: positions[id], data: string(raw)})
	}
	if len(rows) == 0 && len(deleted) == 0 {
		m.mu.Unlock()
		return
	}
	m.mu.Unlock()

	_ = m.db.tx(func(tx *sql.Tx) error {
		for id := range deleted {
			if _, err := tx.Exec(`DELETE FROM downloads WHERE id = ?`, id); err != nil {
				return err
			}
		}
		for _, row := range rows {
			if _, err := tx.Exec(
				`INSERT INTO downloads(id, position, data) VALUES(?, ?, ?)
				 ON CONFLICT(id) DO UPDATE SET position = excluded.position, data = excluded.data`,
				row.id, row.position, row.data,
			); err != nil {
				return err
			}
		}
		return nil
	})
}

// songIdentity keys a song by platform and id. It is used to keep repeated
// download taps (or "download all" on an album that is partly downloaded) from
// creating a second task for the same file.
func songIdentity(song model.Song) string {
	source := strings.TrimSpace(song.Source)
	id := strings.TrimSpace(song.ID)
	if source == "" || id == "" {
		return ""
	}
	return source + "\x00" + id
}

// canReuseFile reports whether the file at path really holds song, so the
// downloader may point the task at it instead of writing a numbered copy.
// File names are not identities: the same artist/title can come from another
// album, source or edition.
func (m *DownloadManager) canReuseFile(path string, song model.Song) bool {
	if key := songIdentity(song); key != "" {
		m.mu.RLock()
		indexed, ok := m.index[key]
		m.mu.RUnlock()
		if ok && sameCleanPath(indexed, path) {
			return true
		}
	}
	// Files that predate the identity index have no record, so compare the
	// metadata recorded by an earlier task and, failing that, the tags.
	if existing, ok := m.doneTaskForPath(path); ok && sameTrackMeta(existing.Song, song) {
		return true
	}
	return sameTaggedTrack(path, song)
}

func (m *DownloadManager) doneTaskForPath(path string) (DownloadTask, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	for i := len(m.order) - 1; i >= 0; i-- {
		task, ok := m.tasks[m.order[i]]
		if !ok || task.Status != "done" || task.Path == "" {
			continue
		}
		if sameCleanPath(task.Path, path) {
			return *task, true
		}
	}
	return DownloadTask{}, false
}

func sameCleanPath(a, b string) bool {
	return strings.EqualFold(filepath.Clean(strings.TrimSpace(a)), filepath.Clean(strings.TrimSpace(b)))
}

// sameTrackMeta compares the display metadata two copies of a track should
// agree on. A different album or a clearly different length means another
// version, which must not overwrite the existing file's assets.
func sameTrackMeta(existing, candidate model.Song) bool {
	if sameSong(existing, candidate) {
		return true
	}
	name := normalizeTrackField(existing.Name)
	artist := normalizeTrackField(existing.Artist)
	if name == "" || artist == "" {
		return false
	}
	if name != normalizeTrackField(candidate.Name) || artist != normalizeTrackField(candidate.Artist) {
		return false
	}
	if normalizeTrackField(existing.Album) != "" && normalizeTrackField(candidate.Album) != "" &&
		normalizeTrackField(existing.Album) != normalizeTrackField(candidate.Album) {
		return false
	}
	if existing.Duration > 0 && candidate.Duration > 0 && absInt(existing.Duration-candidate.Duration) > 5 {
		return false
	}
	return true
}

func normalizeTrackField(value string) string {
	return strings.ToLower(strings.Join(strings.Fields(fixMojibakeText(value)), " "))
}

func sameTaggedTrack(path string, song model.Song) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	meta, err := tag.ReadFrom(f)
	if err != nil {
		return false
	}
	tagged := model.Song{
		Name:   fixMojibakeText(meta.Title()),
		Artist: fixMojibakeText(meta.Artist()),
		Album:  fixMojibakeText(meta.Album()),
	}
	if strings.TrimSpace(tagged.Name) == "" {
		return false
	}
	return sameTrackMeta(tagged, song)
}

func (m *DownloadManager) Enqueue(songs []model.Song) []DownloadTask {
	return m.EnqueueWithOptions(songs, QualityOptions{})
}

func (m *DownloadManager) EnqueueWithOptions(songs []model.Song, opts QualityOptions) []DownloadTask {
	now := time.Now()
	// Snapshot the shared settings so the waiting task already reports where the
	// file will land, even when the app UI changed the folder minutes ago.
	outDir := m.store.Settings().DownloadDir
	out := make([]DownloadTask, 0, len(songs))
	m.mu.Lock()
	// Treat queued/in-flight tasks, the on-disk index and finished tasks whose
	// file is still on disk as already present. The index outlives the history,
	// so clearing the download list cannot create a duplicate copy. A finished
	// task whose file disappeared is left out so the song can be fetched again.
	if m.index == nil {
		m.index = map[string]string{}
	}
	indexDirty := false
	var removedIndexKeys []string
	present := make(map[string]bool, len(m.tasks)+len(m.index))
	for key, path := range m.index {
		if key == "" {
			delete(m.index, key)
			removedIndexKeys = append(removedIndexKeys, key)
			indexDirty = true
			continue
		}
		if fileExists(path) {
			present[key] = true
		} else {
			delete(m.index, key)
			removedIndexKeys = append(removedIndexKeys, key)
			indexDirty = true
		}
	}
	for _, task := range m.tasks {
		key := songIdentity(task.Song)
		if key == "" {
			continue
		}
		switch task.Status {
		case "waiting", "downloading":
			present[key] = true
		case "done":
			if task.Path != "" && fileExists(task.Path) {
				present[key] = true
			}
		}
	}
	for _, song := range songs {
		key := songIdentity(song)
		if key == "" || present[key] {
			continue
		}
		present[key] = true
		id := newID("dl")
		task := &DownloadTask{
			ID: id, Name: song.Name, Artist: song.Artist, Album: song.Album,
			Cover: song.Cover, Source: song.Source, Status: "waiting",
			CreatedAt: now, UpdatedAt: now, Song: song,
			MinBitrate: opts.MinBitrate, PreferLossless: opts.PreferLossless,
			Profile: opts.Profile, RequestedFormat: opts.targetFormat(),
			RequestedTier: opts.Tier, TargetBitrate: opts.Bitrate,
			Dir: outDir,
		}
		m.tasks[id] = task
		m.order = append(m.order, id)
		m.markDirtyLocked(id)
		out = append(out, *task)
	}
	if len(m.order) > downloadHistoryLimit {
		drop := len(m.order) - downloadHistoryLimit
		for _, id := range m.order[:drop] {
			delete(m.tasks, id)
			m.markDeletedLocked(id)
		}
		m.order = append([]string(nil), m.order[drop:]...)
	}
	m.mu.Unlock()
	if indexDirty {
		m.deleteIndexEntries(removedIndexKeys)
	}
	for i := range out {
		m.notify(DownloadChange{After: out[i], Kind: "queued"})
	}
	for _, task := range out {
		m.queue <- task.ID
	}
	return out
}

func (m *DownloadManager) List() []DownloadTask {
	m.mu.RLock()
	defer m.mu.RUnlock()
	out := make([]DownloadTask, 0, len(m.order))
	for i := len(m.order) - 1; i >= 0; i-- {
		if task, ok := m.tasks[m.order[i]]; ok {
			out = append(out, *task)
		}
	}
	return out
}

func (m *DownloadManager) Update(id string, fn func(*DownloadTask)) {
	m.mu.Lock()
	task, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return
	}
	before := *task
	fn(task)
	task.UpdatedAt = time.Now()
	m.markDirtyLocked(id)
	after := *task
	notify := m.onChange
	m.mu.Unlock()
	if notify != nil {
		notify(DownloadChange{Before: before, After: after, Kind: "updated"})
	}
}

// SetNotifier installs the callback used to mirror task changes into the event
// stream. It must be called before downloads start; later replacements are safe
// because the callback is read under the manager lock.
func (m *DownloadManager) SetNotifier(fn func(DownloadChange)) {
	m.mu.Lock()
	m.onChange = fn
	m.mu.Unlock()
}

func (m *DownloadManager) notify(change DownloadChange) {
	m.mu.RLock()
	fn := m.onChange
	m.mu.RUnlock()
	if fn != nil {
		fn(change)
	}
}

func (m *DownloadManager) get(id string) (*DownloadTask, bool) {
	m.mu.RLock()
	defer m.mu.RUnlock()
	task, ok := m.tasks[id]
	if !ok {
		return nil, false
	}
	copy := *task
	return &copy, true
}

func (m *DownloadManager) Remove(id string) {
	m.mu.Lock()
	removed, existed := DownloadTask{}, false
	if task, ok := m.tasks[id]; ok {
		task.canceled = true
		if task.Partial != "" {
			_ = os.Remove(task.Partial)
		}
		removed, existed = *task, true
		delete(m.tasks, id)
	}
	for i, existing := range m.order {
		if existing == id {
			m.order = append(m.order[:i], m.order[i+1:]...)
			break
		}
	}
	if existed {
		m.markDeletedLocked(id)
	}
	m.mu.Unlock()
	if existed {
		m.notify(DownloadChange{Before: removed, After: removed, Kind: "removed"})
	}
}

// Retry re-queues a failed task. Completed tasks are rejected so a stray tap
// cannot download the same song twice.
func (m *DownloadManager) Retry(id string) (DownloadTask, error) {
	m.mu.Lock()
	task, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return DownloadTask{}, errors.New("下载任务不存在")
	}
	switch task.Status {
	case "failed":
	case "waiting", "downloading":
		m.mu.Unlock()
		return DownloadTask{}, errors.New("任务正在进行中")
	default:
		m.mu.Unlock()
		return DownloadTask{}, errors.New("已完成的任务无需重试")
	}
	task.Status = "waiting"
	task.Error = ""
	task.Total = 0
	task.Received = 0
	task.Finished = nil
	task.LyricPath = ""
	task.CoverPath = ""
	task.canceled = false
	task.UpdatedAt = time.Now()
	snapshot := *task
	m.markDirtyLocked(id)
	m.mu.Unlock()

	m.notify(DownloadChange{After: snapshot, Kind: "queued"})
	m.queue <- id
	return snapshot, nil
}

// RepairAssets re-fetches missing lyrics/cover for an already downloaded file.
// This is what lets songs downloaded before 1.0.3 gain their artwork and lyrics
// without re-downloading the audio.
func (m *DownloadManager) RepairAssets(id string) (DownloadTask, error) {
	m.mu.Lock()
	task, ok := m.tasks[id]
	if !ok {
		m.mu.Unlock()
		return DownloadTask{}, errors.New("下载任务不存在")
	}
	if task.Status != "done" {
		m.mu.Unlock()
		return DownloadTask{}, errors.New("只有已完成的下载才能补全资源")
	}
	if task.Path == "" || !fileExists(task.Path) {
		m.mu.Unlock()
		return DownloadTask{}, errors.New("下载文件不存在，请重新下载")
	}
	if task.Repairing {
		m.mu.Unlock()
		return DownloadTask{}, errors.New("正在补全，请稍候")
	}
	task.Repairing = true
	target := task.Path
	song := task.Song
	snapshot := *task
	m.mu.Unlock()

	go func() {
		slot := m.repairSlot()
		slot <- struct{}{}
		defer func() {
			<-slot
			m.mu.Lock()
			if current, ok := m.tasks[id]; ok {
				current.Repairing = false
			}
			m.mu.Unlock()
		}()
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
		defer cancel()

		lyricPath := ""
		if existing := cachedLyricPath(m.assetRoot(), target); fileExists(existing) {
			lyricPath = existing
		} else if existing := lyricSidecarPath(target); fileExists(existing) {
			lyricPath = existing
		}
		coverPath := ""
		if side := findCachedCover(m.assetRoot(), target); side.path != "" {
			coverPath = side.path
		} else if side := findSidecarCover(target); side.path != "" {
			coverPath = side.path
		}

		var jobs sync.WaitGroup
		if lyricPath == "" {
			jobs.Add(1)
			go func() {
				defer jobs.Done()
				lyricPath = m.saveLyric(target, song)
			}()
		}
		if coverPath == "" {
			jobs.Add(1)
			go func() {
				defer jobs.Done()
				coverPath = m.saveCover(ctx, target, song)
			}()
		}
		jobs.Wait()

		m.Update(id, func(t *DownloadTask) {
			if lyricPath != "" {
				t.LyricPath = lyricPath
			}
			if coverPath != "" {
				t.CoverPath = coverPath
			}
		})
	}()
	return snapshot, nil
}

// repairSlot lazily creates the semaphore so test managers that are built by
// hand get one too.
func (m *DownloadManager) repairSlot() chan struct{} {
	m.repairOnce.Do(func() { m.repairSem = make(chan struct{}, 2) })
	return m.repairSem
}

// assetRoot resolves the lyric/cover cache for this installation.
func (m *DownloadManager) assetRoot() string {
	if m.store == nil {
		return ""
	}
	return assetCacheRoot(m.store.Settings(), m.store.DataDir())
}

// RepairMissingAssets queues asset repair for every finished download that is
// still missing lyrics or cover art. Tasks without a local file are skipped;
// they need a real re-download rather than a metadata fix.
func (m *DownloadManager) RepairMissingAssets() int {
	m.mu.RLock()
	ids := make([]string, 0, len(m.order))
	for _, id := range m.order {
		task, ok := m.tasks[id]
		if !ok || task.Status != "done" || task.Path == "" || task.Repairing {
			continue
		}
		if task.LyricPath == "" || task.CoverPath == "" {
			ids = append(ids, id)
		}
	}
	m.mu.RUnlock()

	queued := 0
	for _, id := range ids {
		if _, err := m.RepairAssets(id); err == nil {
			queued++
		}
	}
	return queued
}

func (m *DownloadManager) worker() {
	for id := range m.queue {
		m.process(id)
	}
}

func (m *DownloadManager) process(id string) {
	task, ok := m.get(id)
	if !ok || task.canceled {
		return
	}
	m.Update(id, func(t *DownloadTask) {
		t.Status = "downloading"
		// A retry may resolve directly this time, so do not keep fallback
		// metadata from the previous attempt.
		t.Fallback = false
		t.ActualSource = ""
		t.ActualName = ""
		t.ActualArtist = ""
	})
	defer func() {
		if r := recover(); r != nil {
			m.fail(id, fmt.Errorf("下载异常: %v", r))
		}
	}()

	settings := m.store.Settings()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()

	options := QualityOptions{
		MinBitrate: task.MinBitrate, PreferLossless: task.PreferLossless,
		Profile: task.Profile, Format: task.RequestedFormat,
		Tier: task.RequestedTier, Bitrate: task.TargetBitrate,
	}
	entry, _, err := m.streams.ResolveForDownloadWithOptions(ctx, task.Song, options)
	if err != nil {
		m.fail(id, err)
		return
	}
	report := reportFromEntry(entry, options)
	m.Update(id, func(t *DownloadTask) {
		if t.Profile == "" {
			t.Profile = report.Profile
		}
		if t.RequestedFormat == "" {
			t.RequestedFormat = report.RequestedFormat
		}
		t.ChosenTier = report.ChosenTier
		t.ChosenTierLabel = report.ChosenTierLabel
		t.SourceFormat = report.SourceFormat
		t.OutputFormat = report.OutputFormat
		t.Downgraded = report.Downgraded
		t.Upgraded = report.Upgraded
		t.TranscodeNeeded = report.TranscodeNeeded
		t.FallbackSteps = append([]string(nil), report.FallbackSteps...)
		t.QualityReason = report.Reason
	})
	ext := strings.TrimSpace(entry.Ext)
	if ext == "" {
		ext = "mp3"
	}
	m.Update(id, func(t *DownloadTask) {
		t.Preview = entry.Preview
		t.Lossless = isLosslessExt(ext)
		t.ActualExt = ext
	})
	if entry.FallbackSource != "" {
		m.Update(id, func(t *DownloadTask) {
			t.Fallback = true
			t.ActualSource = entry.FallbackSource
			t.ActualName = entry.FallbackName
			t.ActualArtist = entry.FallbackArtist
		})
	}
	filename := buildFilename(settings.FilenameTemplate, task.Song, ext)
	outDir := settings.DownloadDir
	m.Update(id, func(t *DownloadTask) { t.Dir = outDir })
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		m.fail(id, err)
		return
	}
	target := filepath.Join(outDir, filename)
	// Reuse an existing file with the same name instead of writing a "(1)"
	// copy, but only when it really is this track. Matching by file name alone
	// silently mixed versions from different sources: the audio stayed the old
	// encode while the task record and lyrics came from the new one.
	reused := false
	if stat, statErr := os.Stat(target); statErr == nil && stat.Size() > 0 {
		reused = m.canReuseFile(target, task.Song)
	}
	if !reused {
		target = uniquePath(target)
	}
	// Download into a .part file first: a killed process then leaves no
	// truncated file that the local library would happily list as a song, and
	// a retry can append to it with an HTTP Range request.
	staging := target + ".part"

	isCanceled := func() bool {
		current, ok := m.get(id)
		return !ok || current.canceled
	}

	var written int64
	if reused {
		if stat, statErr := os.Stat(target); statErr == nil {
			written = stat.Size()
			m.Update(id, func(t *DownloadTask) {
				t.Received = written
				t.Total = written
			})
		}
	} else if entry.FilePath != "" {
		// Copying a local library file cannot be resumed; start clean.
		_ = os.Remove(staging)
		err = copyFile(entry.FilePath, staging, func(n int64) {
			m.Update(id, func(t *DownloadTask) { t.Received = n })
		}, isCanceled)
		if err == nil {
			if stat, statErr := os.Stat(staging); statErr == nil {
				written = stat.Size()
			}
		}
	} else {
		written, err = fetchToFile(ctx, entry.URL, entry.Headers, staging,
			func(received, total int64) {
				m.Update(id, func(t *DownloadTask) {
					t.Received = received
					if total > 0 {
						t.Total = total
					}
				})
			}, isCanceled)
	}

	if err != nil {
		if errors.Is(err, errDownloadCanceled) {
			_ = os.Remove(staging)
			m.Update(id, func(t *DownloadTask) { t.Partial = "" })
			return
		}
		// Protocol errors will not get better on retry, so drop the partial
		// file. Network/IO failures keep it for the resume path.
		var statusErr httpStatusError
		if errors.As(err, &statusErr) || entry.FilePath != "" {
			_ = os.Remove(staging)
			m.Update(id, func(t *DownloadTask) { t.Partial = "" })
		}
		m.fail(id, err)
		return
	}

	// The provider's declared extension is often wrong: QQ "studio" streams
	// arrive as Ogg, and lossless FLAC may be wrapped in MP4 while the API says
	// mp3. Sniff the container so the file name, MIME type and lossless flag
	// describe what is actually on disk.
	realExt, flacInMp4 := "", false
	probe := target
	if !reused {
		probe = staging
	}
	if detected, flac := sniffAudioExt(probe); detected != "" {
		realExt, flacInMp4 = detected, flac
	}
	if realExt != "" && realExt != ext {
		honest := strings.TrimSuffix(target, filepath.Ext(target)) + "." + realExt
		if reused {
			if stat, statErr := os.Stat(honest); statErr == nil && stat.Size() > 0 {
				target = honest
			} else if err := os.Rename(target, honest); err == nil {
				target = honest
			}
		} else if stat, statErr := os.Stat(honest); statErr == nil && stat.Size() > 0 {
			// A correctly named copy already exists; reuse it instead of
			// leaving a duplicate with a misleading extension.
			_ = os.Remove(staging)
			target = honest
			reused = true
			written = stat.Size()
		} else {
			target = honest
		}
		ext = realExt
	}
	if !reused {
		if err := os.Rename(staging, target); err != nil {
			m.fail(id, err)
			return
		}
	}
	m.Update(id, func(t *DownloadTask) { t.Partial = "" })

	// Providers frequently omit the bitrate in search results, so the exact
	// floor cannot always be checked before downloading. Verify the real
	// average bitrate from the written file now; a low-quality version is
	// removed and the task fails instead of silently keeping it.
	durationSeconds := task.Song.Duration
	if durationSeconds <= 0 {
		durationSeconds = entry.Song.Duration
	}
	lossless := isLosslessExt(ext) || flacInMp4
	actualBitrate := 0
	if reused {
		// The audio on disk came from the earlier download, so report what the
		// file itself measures. Mixing the old size with the new version's
		// declared duration is how a 421 kbps file was reported as 491 kbps.
		if _, measured := probeAudioInfo(target, written); measured > 0 {
			actualBitrate = measured
		} else if previous, ok := m.doneTaskForPath(target); ok && previous.ActualBitrate > 0 {
			actualBitrate = previous.ActualBitrate
		}
	} else if durationSeconds > 0 && written > 0 {
		actualBitrate = int(written * 8 / int64(durationSeconds) / 1000)
	}
	m.Update(id, func(t *DownloadTask) {
		t.ActualExt = ext
		t.ActualBitrate = actualBitrate
		t.Lossless = lossless
		t.SourceFormat = normalizeAudioFormat(ext)
		outputFormat := normalizeAudioFormat(ext)
		if t.TranscodeNeeded && t.RequestedFormat != "" {
			outputFormat = t.RequestedFormat
		}
		t.OutputFormat = outputFormat
		if actualBitrate > 0 {
			t.Song.Bitrate = actualBitrate
		}
		if t.RequestedFormat != "" && normalizeAudioFormat(ext) != t.RequestedFormat {
			t.TranscodeNeeded = true
			if t.QualityReason == "" {
				t.QualityReason = "resolved file format " + normalizeAudioFormat(ext) + " differs from requested " + t.RequestedFormat + "; transcode needed"
			}
		}
	})
	if task.MinBitrate > 0 && !lossless && actualBitrate > 0 &&
		actualBitrate*10 < task.MinBitrate*9 {
		// Only remove a file this task produced; a reused file belongs to an
		// earlier download and must not be deleted.
		if !reused {
			_ = os.Remove(target)
		}
		m.fail(id, fmt.Errorf("下载版本约 %d kbps，低于要求的 %d kbps，已放弃该文件", actualBitrate, task.MinBitrate))
		return
	}

	// Lyrics and cover art are part of "downloaded", not optional extras: a
	// local song without them looks broken in the player. Both requests are
	// best-effort and run in parallel so a missing cover never blocks audio.
	// A reused file keeps the assets it already has; overwriting them with a
	// different version's lyrics/cover is what made the on-disk trio disagree.
	var lyricPath, coverPath string
	if !reused {
		var assets sync.WaitGroup
		assets.Add(2)
		go func() {
			defer assets.Done()
			lyricPath = m.saveLyric(target, task.Song)
		}()
		go func() {
			defer assets.Done()
			coverPath = m.saveCover(ctx, target, task.Song)
		}()
		assets.Wait()
	}

	now := time.Now()
	m.Update(id, func(t *DownloadTask) {
		t.Status = "done"
		t.Path = target
		t.LyricPath = lyricPath
		t.CoverPath = coverPath
		t.Total = written
		t.Received = written
		t.Reused = reused
		t.Finished = &now
	})
	// Remember the identity independently of the task record so the history
	// limit or "clear finished" cannot lead to a duplicate download later.
	if key := songIdentity(task.Song); key != "" {
		m.mu.Lock()
		if m.index == nil {
			m.index = map[string]string{}
		}
		m.index[key] = target
		m.mu.Unlock()
		m.putIndexEntry(key, target)
	}
}

// FetchAssets writes a `.lrc` and a cover sidecar next to an existing local
// file, using an online song as the metadata source. It is used when a local
// track has no artwork or lyrics and the user picks a matching online result.
func (m *DownloadManager) FetchAssets(target string, song model.Song) (string, string) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	var lyricPath, coverPath string
	var jobs sync.WaitGroup
	jobs.Add(2)
	go func() {
		defer jobs.Done()
		lyricPath = m.saveLyric(target, song)
	}()
	go func() {
		defer jobs.Done()
		coverPath = m.saveCover(ctx, target, song)
	}()
	jobs.Wait()
	return lyricPath, coverPath
}

// saveLyric writes the lyrics into the app-private asset cache. The music
// folder stays audio-only unless the user explicitly enabled sidecar export.
func (m *DownloadManager) saveLyric(target string, song model.Song) string {
	settings := m.store.Settings()
	if !settings.EmbedLyrics {
		return ""
	}
	lrc := m.findLyric(song)
	if strings.TrimSpace(lrc) == "" {
		return ""
	}
	root := assetCacheRoot(settings, m.store.DataDir())
	cachePath := cachedLyricPath(root, target)
	if err := os.MkdirAll(filepath.Dir(cachePath), 0o755); err != nil {
		return ""
	}
	if err := writeFileAtomic(cachePath, []byte(lrc)); err != nil {
		return ""
	}
	if settings.ExportAssetsToSongFolder {
		_ = writeFileAtomic(lyricSidecarPath(target), []byte(lrc))
	}
	return cachePath
}

func (m *DownloadManager) findLyric(song model.Song) string {
	if p, err := m.streams.provider(song.Source); err == nil && p.lyric != nil {
		if lrc, err := p.lyric(&song); err == nil && strings.TrimSpace(lrc) != "" {
			return lrc
		}
	}
	// Cross-source fallback: reuse the search used for playback, but only read
	// lyrics and never resolve/download the other platform's audio.
	candidates := m.streams.searchSimilar(song)
	for i, candidate := range candidates {
		if i >= 6 {
			break
		}
		if candidate.Source == song.Source && candidate.ID == song.ID {
			continue
		}
		p, err := m.streams.provider(candidate.Source)
		if err != nil || p.lyric == nil {
			continue
		}
		if lrc, err := p.lyric(&candidate); err == nil && strings.TrimSpace(lrc) != "" {
			return lrc
		}
	}
	return ""
}

const maxCoverBytes = 12 << 20

// saveCover downloads the platform's cover art and stores it next to the audio
// file. Without this, local playback only had artwork when the audio file
// happened to carry an embedded picture.
func (m *DownloadManager) saveCover(ctx context.Context, target string, song model.Song) string {
	raw := strings.TrimSpace(song.Cover)
	if raw == "" {
		return ""
	}
	if strings.HasPrefix(raw, "//") {
		raw = "https:" + raw
	}
	parsed, err := url.Parse(raw)
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") {
		return ""
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, raw, nil)
	if err != nil {
		return ""
	}
	for key, values := range sourceHeaders(song.Source) {
		for _, value := range values {
			req.Header.Add(key, value)
		}
	}
	if cookie := m.store.Cookie(song.Source); cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	client := &http.Client{Timeout: 30 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return ""
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return ""
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxCoverBytes+1))
	if err != nil || len(data) == 0 || len(data) > maxCoverBytes {
		return ""
	}
	mime := strings.TrimSpace(strings.Split(resp.Header.Get("Content-Type"), ";")[0])
	if mime == "" || mime == "application/octet-stream" {
		mime = http.DetectContentType(data)
	}
	if !strings.HasPrefix(mime, "image/") {
		return ""
	}
	ext := ".jpg"
	switch mime {
	case "image/png":
		ext = ".png"
	case "image/webp":
		ext = ".webp"
	case "image/gif":
		ext = ".gif"
	case "image/jpeg", "image/jpg":
		ext = ".jpg"
	}
	settings := m.store.Settings()
	root := assetCacheRoot(settings, m.store.DataDir())
	cachePath := cachedCoverPath(root, target, ext)
	if err := os.MkdirAll(filepath.Dir(cachePath), 0o755); err != nil {
		return ""
	}
	for _, old := range sidecarCoverExts {
		_ = os.Remove(cachedCoverPath(root, target, old))
	}
	if err := writeFileAtomic(cachePath, data); err != nil {
		return ""
	}
	if settings.ExportAssetsToSongFolder {
		base := strings.TrimSuffix(target, filepath.Ext(target))
		for _, old := range sidecarCoverExts {
			_ = os.Remove(base + ".cover" + old)
		}
		_ = writeFileAtomic(base+".cover"+ext, data)
	}
	return cachePath
}

func writeFileAtomic(path string, data []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o644); err != nil {
		return err
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return nil
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.Mode().IsRegular()
}

func (m *DownloadManager) fail(id string, err error) {
	now := time.Now()
	m.Update(id, func(t *DownloadTask) {
		t.Status = "failed"
		t.Error = err.Error()
		t.Finished = &now
	})
}

// errDownloadCanceled signals that the user removed the task while bytes were
// still arriving; the caller deletes the part file.
var errDownloadCanceled = errors.New("下载已取消")

// httpStatusError marks a definitive server-side rejection, which is not worth
// resuming.
type httpStatusError struct{ code int }

func (e httpStatusError) Error() string { return fmt.Sprintf("音频服务器返回 HTTP %d", e.code) }

// fetchToFile streams rawURL into path and resumes from the current file size
// when the server answers a Range request with 206. Servers that ignore Range
// simply restart the file from zero.
func fetchToFile(ctx context.Context, rawURL string, headers http.Header, path string,
	onProgress func(received, total int64), canceled func() bool) (int64, error) {
	var offset int64
	if stat, err := os.Stat(path); err == nil && stat.Mode().IsRegular() {
		offset = stat.Size()
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return offset, err
	}
	for key, values := range headers {
		for _, value := range values {
			req.Header.Add(key, value)
		}
	}
	if offset > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
	}

	resp, err := (&http.Client{}).Do(req)
	if err != nil {
		return offset, err
	}
	defer resp.Body.Close()

	total := resp.ContentLength
	switch resp.StatusCode {
	case http.StatusPartialContent:
		if resp.ContentLength >= 0 {
			total = offset + resp.ContentLength
		}
	case http.StatusOK:
		// Range ignored: rewrite from the beginning.
		offset = 0
	default:
		return offset, httpStatusError{code: resp.StatusCode}
	}

	flags := os.O_CREATE | os.O_WRONLY | os.O_TRUNC
	if offset > 0 {
		flags = os.O_CREATE | os.O_WRONLY | os.O_APPEND
	}
	file, err := os.OpenFile(path, flags, 0o644)
	if err != nil {
		return offset, err
	}

	written := offset
	if onProgress != nil {
		onProgress(written, total)
	}
	buf := make([]byte, 64<<10)
	for {
		if canceled != nil && canceled() {
			file.Close()
			return written, errDownloadCanceled
		}
		n, readErr := resp.Body.Read(buf)
		if n > 0 {
			if _, writeErr := file.Write(buf[:n]); writeErr != nil {
				file.Close()
				return written, writeErr
			}
			written += int64(n)
			if onProgress != nil {
				onProgress(written, total)
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			file.Close()
			return written, readErr
		}
	}
	if err := file.Close(); err != nil {
		return written, err
	}
	if total > 0 && written < total {
		return written, fmt.Errorf("下载不完整：%d/%d 字节", written, total)
	}
	return written, nil
}

// sniffAudioExt identifies common audio containers from their magic bytes.
// Providers frequently declare mp3 for Ogg or MP4 streams, so trusting the
// declared extension produced files that no other player could open. The bool
// reports lossless audio in a non-lossless container (FLAC inside MP4).
func sniffAudioExt(path string) (string, bool) {
	f, err := os.Open(path)
	if err != nil {
		return "", false
	}
	defer f.Close()
	head := make([]byte, 16)
	n, err := io.ReadFull(f, head)
	if err != nil && n < 8 {
		return "", false
	}
	head = head[:n]
	switch {
	case len(head) >= 4 && string(head[:4]) == "OggS":
		return "ogg", false
	case len(head) >= 4 && string(head[:4]) == "fLaC":
		return "flac", false
	case len(head) >= 12 && string(head[:4]) == "RIFF" && string(head[8:12]) == "WAVE":
		return "wav", false
	case len(head) >= 4 && string(head[:4]) == "MAC ":
		return "ape", false
	case len(head) >= 4 && string(head[:4]) == "wvpk":
		return "wv", false
	case len(head) >= 12 && string(head[4:8]) == "ftyp":
		brand := string(head[8:12])
		if brand == "fLaC" || brand == "FLAC" {
			return "m4a", true
		}
		if _, err := f.Seek(0, io.SeekStart); err == nil {
			buf := make([]byte, 2<<20)
			read, _ := io.ReadFull(f, buf)
			if strings.Contains(string(buf[:read]), "fLaC") {
				return "m4a", true
			}
		}
		return "m4a", false
	}
	return "", false
}

func buildFilename(template string, song model.Song, ext string) string {
	if strings.TrimSpace(template) == "" {
		template = "{artist} - {name}"
	}
	name := strings.TrimSpace(song.Name)
	if name == "" {
		name = "Unknown"
	}
	artist := strings.TrimSpace(song.Artist)
	if artist == "" {
		artist = "Unknown"
	}
	replacer := strings.NewReplacer(
		"{name}", sanitizeFilename(name),
		"{artist}", sanitizeFilename(artist),
		"{album}", sanitizeFilename(song.Album),
		"{source}", sanitizeFilename(song.Source),
		"{id}", sanitizeFilename(song.ID),
		"{ext}", ext,
	)
	base := strings.TrimSpace(replacer.Replace(template))
	base = strings.Trim(base, " .-_")
	if base == "" {
		base = sanitizeFilename(artist + " - " + name)
	}
	if !strings.HasSuffix(strings.ToLower(base), "."+strings.ToLower(ext)) {
		base += "." + ext
	}
	if len(base) > 180 {
		base = base[len(base)-180:]
	}
	return base
}

func sanitizeFilename(value string) string {
	value = strings.TrimSpace(value)
	replacer := strings.NewReplacer(
		"/", "／", "\\", "＼", ":", "：", "*", "＊", "?", "？",
		`"`, "＂", "<", "＜", ">", "＞", "|", "｜", "\x00", "",
	)
	value = replacer.Replace(value)
	value = strings.Trim(value, " .")
	if value == "" {
		return "Unknown"
	}
	return value
}

func uniquePath(path string) string {
	if _, err := os.Stat(path); errors.Is(err, os.ErrNotExist) {
		return path
	}
	ext := filepath.Ext(path)
	base := strings.TrimSuffix(path, ext)
	for i := 1; i < 1000; i++ {
		candidate := fmt.Sprintf("%s (%d)%s", base, i, ext)
		if _, err := os.Stat(candidate); errors.Is(err, os.ErrNotExist) {
			return candidate
		}
	}
	return path
}

func copyFile(src, dst string, progress func(int64), canceled func() bool) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.Create(dst)
	if err != nil {
		return err
	}
	buf := make([]byte, 128<<10)
	var total int64
	for {
		if canceled != nil && canceled() {
			out.Close()
			os.Remove(dst)
			return errors.New("已取消")
		}
		n, readErr := in.Read(buf)
		if n > 0 {
			if _, err := out.Write(buf[:n]); err != nil {
				out.Close()
				return err
			}
			total += int64(n)
			if progress != nil {
				progress(total)
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			out.Close()
			os.Remove(dst)
			return readErr
		}
	}
	return out.Close()
}
