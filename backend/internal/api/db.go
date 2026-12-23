package api

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// The core keeps all durable state in one SQLite database next to the asset
// cache. Desktop platforms use the pure-Go modernc.org/sqlite driver; Android
// uses mattn/go-sqlite3 because modernc's transpiled musl libc issues legacy
// stat syscalls that Android's seccomp filter rejects on x86_64 (see
// db_driver_android.go).
//
// Each operation opens a short-lived connection: state changes are rare
// compared to reads, WAL handles concurrent writers, and no file handle stays
// open when the app is closed or a test temp directory is cleaned up.

const databaseFileName = "soundisle.db"

const databaseSchema = `
CREATE TABLE IF NOT EXISTS meta (
	key TEXT PRIMARY KEY,
	value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS settings (
	id INTEGER PRIMARY KEY CHECK (id = 1),
	data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS cookies (
	source TEXT PRIMARY KEY,
	value TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS collections (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	cover TEXT NOT NULL DEFAULT '',
	is_favorites INTEGER NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL,
	updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS collection_songs (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	collection_id TEXT NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
	position INTEGER NOT NULL,
	song TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_collection_songs_collection ON collection_songs(collection_id, position);
CREATE TABLE IF NOT EXISTS downloads (
	id TEXT PRIMARY KEY,
	position INTEGER NOT NULL,
	data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS download_index (
	key TEXT PRIMARY KEY,
	path TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS history (
	id INTEGER PRIMARY KEY AUTOINCREMENT,
	played_at INTEGER NOT NULL,
	song TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS history_sessions (
	history_id INTEGER PRIMARY KEY,
	listened_seconds REAL NOT NULL DEFAULT 0,
	duration_seconds REAL NOT NULL DEFAULT 0,
	completed INTEGER NOT NULL DEFAULT 0,
	skipped INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS local_meta (
	path TEXT PRIMARY KEY,
	data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS loudness (
	path TEXT PRIMARY KEY,
	size INTEGER NOT NULL,
	mod INTEGER NOT NULL,
	integrated REAL NOT NULL,
	peak REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS ratings (
	key TEXT PRIMARY KEY,
	value INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS tool_jobs (
	id TEXT PRIMARY KEY,
	position INTEGER NOT NULL,
	data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS tool_repairs (
	id TEXT PRIMARY KEY,
	created_at INTEGER NOT NULL,
	data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS export_jobs (
	id TEXT PRIMARY KEY,
	position INTEGER NOT NULL,
	data TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS export_presets (
	id TEXT PRIMARY KEY,
	created_at INTEGER NOT NULL,
	data TEXT NOT NULL
);
`

// legacyJSONFiles lists the per-domain JSON sidecars written before the SQLite
// migration. They are imported once and renamed to *.json.bak.
var legacyJSONFiles = []string{
	"state.json",
	"downloads.json",
	"download_index.json",
	"history.json",
	"local_meta.json",
	"loudness.json",
	"ratings.json",
}

const legacyMigrationKey = "legacy_json_migrated"

// dbHandle points at one soundisle.db. It holds no open connection; every
// call opens, uses and closes a connection.
type dbHandle struct {
	dataDir string
	path    string
}

var (
	dbInitMu      sync.Mutex
	dbInitialized = map[string]bool{}
)

// openDatabase returns the handle for dataDir, creating the schema and
// importing legacy JSON sidecars the first time this process opens the file.
func openDatabase(dataDir string) (*dbHandle, error) {
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		return nil, err
	}
	abs, err := filepath.Abs(filepath.Join(dataDir, databaseFileName))
	if err != nil {
		return nil, err
	}
	h := &dbHandle{dataDir: dataDir, path: abs}

	dbInitMu.Lock()
	defer dbInitMu.Unlock()
	if dbInitialized[abs] {
		return h, nil
	}
	if err := h.initialize(); err != nil {
		return nil, err
	}
	dbInitialized[abs] = true
	return h, nil
}

func (h *dbHandle) open() (*sql.DB, error) {
	db, err := sql.Open(sqliteDriverName, h.path)
	if err != nil {
		return nil, err
	}
	// One connection per handle keeps the per-connection PRAGMAs effective
	// and serialises statements issued inside a single operation.
	db.SetMaxOpenConns(1)
	for _, pragma := range []string{
		"PRAGMA busy_timeout = 5000",
		"PRAGMA foreign_keys = ON",
		"PRAGMA synchronous = NORMAL",
	} {
		if _, err := db.Exec(pragma); err != nil {
			db.Close()
			return nil, fmt.Errorf("sqlite %s: %w", pragma, err)
		}
	}
	return db, nil
}

func (h *dbHandle) with(fn func(*sql.DB) error) error {
	db, err := h.open()
	if err != nil {
		return err
	}
	defer db.Close()
	return fn(db)
}

func (h *dbHandle) tx(fn func(*sql.Tx) error) error {
	db, err := h.open()
	if err != nil {
		return err
	}
	defer db.Close()
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		_ = tx.Rollback()
		return err
	}
	return tx.Commit()
}

func (h *dbHandle) initialize() error {
	db, err := h.open()
	if err != nil {
		return err
	}
	defer db.Close()
	if _, err := db.Exec("PRAGMA journal_mode = WAL"); err != nil {
		return fmt.Errorf("sqlite journal_mode: %w", err)
	}
	if _, err := db.Exec(databaseSchema); err != nil {
		return fmt.Errorf("sqlite schema: %w", err)
	}

	var migrated string
	err = db.QueryRow(`SELECT value FROM meta WHERE key = ?`, legacyMigrationKey).Scan(&migrated)
	switch {
	case err == nil:
		return nil
	case !errors.Is(err, sql.ErrNoRows):
		return err
	}

	legacy := existingLegacyFiles(h.dataDir)
	if err := migrateLegacyJSON(db, h.dataDir); err != nil {
		return fmt.Errorf("import legacy json: %w", err)
	}
	if _, err := db.Exec(
		`INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)`,
		legacyMigrationKey, "1",
	); err != nil {
		return err
	}
	// Keep the old files as *.bak so a user can still inspect or recover them.
	for _, name := range legacy {
		src := filepath.Join(h.dataDir, name)
		dst := src + ".bak"
		_ = os.Remove(dst)
		if err := os.Rename(src, dst); err != nil {
			log.Printf("sqlite migration: cannot rename %s: %v", name, err)
		}
	}
	return nil
}

func existingLegacyFiles(dataDir string) []string {
	var found []string
	for _, name := range legacyJSONFiles {
		info, err := os.Stat(filepath.Join(dataDir, name))
		if err == nil && !info.IsDir() {
			found = append(found, name)
		}
	}
	return found
}

// migrateLegacyJSON copies every readable legacy JSON sidecar into SQLite in
// one transaction. A corrupt file is logged and skipped so the core still
// starts; the remaining domains are imported normally.
func migrateLegacyJSON(db *sql.DB, dataDir string) error {
	tx, err := db.Begin()
	if err != nil {
		return err
	}
	steps := []func(*sql.Tx, string) error{
		migrateStateJSON,
		migrateDownloadsJSON,
		migrateDownloadIndexJSON,
		migrateHistoryJSON,
		migrateLocalMetaJSON,
		migrateLoudnessJSON,
		migrateRatingsJSON,
	}
	for _, step := range steps {
		if err := step(tx, dataDir); err != nil {
			_ = tx.Rollback()
			return err
		}
	}
	return tx.Commit()
}

func readLegacyJSON(dataDir, name string, target any) bool {
	path := filepath.Join(dataDir, name)
	raw, err := os.ReadFile(path)
	if err != nil || len(raw) == 0 {
		return false
	}
	if err := json.Unmarshal(raw, target); err != nil {
		log.Printf("sqlite migration: skipping corrupt %s: %v", name, err)
		return false
	}
	return true
}

func migrateStateJSON(tx *sql.Tx, dataDir string) error {
	var state persistedState
	if !readLegacyJSON(dataDir, "state.json", &state) {
		return nil
	}
	settings, err := json.Marshal(state.Settings)
	if err != nil {
		return err
	}
	if _, err := tx.Exec(`INSERT OR REPLACE INTO settings(id, data) VALUES(1, ?)`, string(settings)); err != nil {
		return err
	}
	for source, value := range state.Cookies {
		if _, err := tx.Exec(`INSERT OR REPLACE INTO cookies(source, value) VALUES(?, ?)`, source, value); err != nil {
			return err
		}
	}
	for _, c := range state.Collections {
		if err := insertLegacyCollection(tx, c); err != nil {
			return err
		}
	}
	return nil
}

func insertLegacyCollection(tx *sql.Tx, c Collection) error {
	if _, err := tx.Exec(
		`INSERT OR REPLACE INTO collections(id, name, cover, is_favorites, created_at, updated_at)
		 VALUES(?, ?, ?, ?, ?, ?)`,
		c.ID, c.Name, c.Cover, boolToInt(c.IsFav),
		timeToNanos(c.CreatedAt), timeToNanos(c.UpdatedAt),
	); err != nil {
		return err
	}
	for i, song := range c.Songs {
		raw, err := json.Marshal(song)
		if err != nil {
			continue
		}
		if _, err := tx.Exec(
			`INSERT OR REPLACE INTO collection_songs(collection_id, position, song) VALUES(?, ?, ?)`,
			c.ID, i, string(raw),
		); err != nil {
			return err
		}
	}
	return nil
}

func migrateDownloadsJSON(tx *sql.Tx, dataDir string) error {
	var records []DownloadTask
	if !readLegacyJSON(dataDir, "downloads.json", &records) {
		return nil
	}
	for i := range records {
		raw, err := json.Marshal(records[i])
		if err != nil {
			continue
		}
		if _, err := tx.Exec(
			`INSERT OR REPLACE INTO downloads(id, position, data) VALUES(?, ?, ?)`,
			records[i].ID, i, string(raw),
		); err != nil {
			return err
		}
	}
	return nil
}

func migrateDownloadIndexJSON(tx *sql.Tx, dataDir string) error {
	var index map[string]string
	if !readLegacyJSON(dataDir, "download_index.json", &index) {
		return nil
	}
	for key, path := range index {
		if key == "" || path == "" {
			continue
		}
		if _, err := tx.Exec(
			`INSERT OR REPLACE INTO download_index(key, path) VALUES(?, ?)`, key, path,
		); err != nil {
			return err
		}
	}
	return nil
}

func migrateHistoryJSON(tx *sql.Tx, dataDir string) error {
	var entries []HistoryEntry
	if !readLegacyJSON(dataDir, "history.json", &entries) {
		return nil
	}
	for _, entry := range entries {
		if entry.Song == nil {
			continue
		}
		raw, err := json.Marshal(entry.Song)
		if err != nil {
			continue
		}
		if _, err := tx.Exec(
			`INSERT INTO history(played_at, song) VALUES(?, ?)`,
			timeToNanos(entry.PlayedAt), string(raw),
		); err != nil {
			return err
		}
	}
	return nil
}

func migrateLocalMetaJSON(tx *sql.Tx, dataDir string) error {
	var meta map[string]localMeta
	if !readLegacyJSON(dataDir, "local_meta.json", &meta) {
		return nil
	}
	for path, value := range meta {
		raw, err := json.Marshal(value)
		if err != nil {
			continue
		}
		if _, err := tx.Exec(
			`INSERT OR REPLACE INTO local_meta(path, data) VALUES(?, ?)`, path, string(raw),
		); err != nil {
			return err
		}
	}
	return nil
}

func migrateLoudnessJSON(tx *sql.Tx, dataDir string) error {
	var cache loudnessCache
	if !readLegacyJSON(dataDir, "loudness.json", &cache) {
		return nil
	}
	for path, entry := range cache.Tracks {
		if _, err := tx.Exec(
			`INSERT OR REPLACE INTO loudness(path, size, mod, integrated, peak) VALUES(?, ?, ?, ?, ?)`,
			path, entry.Size, entry.Mod, entry.Integrated, entry.Peak,
		); err != nil {
			return err
		}
	}
	return nil
}

func migrateRatingsJSON(tx *sql.Tx, dataDir string) error {
	var ratings map[string]int
	if !readLegacyJSON(dataDir, "ratings.json", &ratings) {
		return nil
	}
	for key, value := range ratings {
		// The rating feature itself was removed; this only keeps legacy
		// ratings.json data dormant in the table. 5 was the old scale top.
		if key == "" || value < 1 || value > 5 {
			continue
		}
		if _, err := tx.Exec(
			`INSERT OR REPLACE INTO ratings(key, value) VALUES(?, ?)`, key, value,
		); err != nil {
			return err
		}
	}
	return nil
}

func boolToInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func timeToNanos(t time.Time) int64 {
	if t.IsZero() {
		return 0
	}
	return t.UTC().UnixNano()
}

func nanosToTime(ns int64) time.Time {
	if ns == 0 {
		return time.Time{}
	}
	return time.Unix(0, ns).UTC()
}
