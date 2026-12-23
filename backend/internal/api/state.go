package api

import (
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

// Settings are user preferences that belong to this installation.
type Settings struct {
	DownloadDir      string   `json:"downloadDir"`
	FilenameTemplate string   `json:"filenameTemplate"`
	EmbedLyrics      bool     `json:"embedLyrics"`
	DefaultSearch    []string `json:"defaultSearchSources"`
	PreferredQuality string   `json:"preferredQuality"`
	// DownloadProfile is the product quality profile for downloads/exports:
	// compact, standard, high, lossless or best. PreferredQuality stays as the
	// legacy alias for old clients/migrations.
	DownloadProfile string `json:"downloadProfile"`
	PreferredFormat string `json:"preferredFormat,omitempty"`
	// DownloadTier optionally pins one canonical source tier (for example
	// "ultra" or "lossless") as the default download version. Empty keeps the
	// profile/format policy; a pinned tier wins over both because its format is
	// part of the tier itself.
	DownloadTier    string `json:"downloadTier,omitempty"`
	PlaybackQuality string `json:"playbackQuality"`
	ThemeMode       string `json:"themeMode"`

	// EnabledSources is the whole set of sources the user keeps switched on.
	// Sources that cannot be reached from the user's network (Spotify, JOOX,
	// …) stay off by default so every chip row, picker and search stays short.
	// Empty means "the built-in default list".
	EnabledSources []string `json:"enabledSources"`

	// Assets (lyrics, cover art) are stored outside the music folder by
	// default: the directory stays audio-only, and cached assets follow the
	// track by path-derived keys. Setting these to true/empty restores the old
	// behaviour for users who want sidecars for other players.
	ExportAssetsToSongFolder bool   `json:"exportAssetsToSongFolder"`
	AssetCacheDir            string `json:"assetCacheDir"`

	// Loudness normalisation applied at playback time. Modes are off, track, queue and
	// album; targetLufs defaults to -14 (the streaming-industry reference) and
	// is clamped to the -18..-12 range the UI exposes.
	LoudnessMode   string  `json:"loudnessMode"`
	LoudnessTarget float64 `json:"loudnessTargetLufs"`

	// MusicDirs lists extra folders the local library scans besides the
	// system Music folder. Directories must exist at scan time; missing or
	// invalid entries are skipped silently instead of failing the scan.
	MusicDirs []string `json:"musicDirs"`
}

// Collection is a user-created playlist or the built-in favorites list.
type Collection struct {
	ID        string       `json:"id"`
	Name      string       `json:"name"`
	Cover     string       `json:"cover"`
	IsFav     bool         `json:"isFavorites"`
	Songs     []model.Song `json:"songs"`
	CreatedAt time.Time    `json:"createdAt"`
	UpdatedAt time.Time    `json:"updatedAt"`
}

type persistedState struct {
	Cookies     map[string]string `json:"cookies"`
	Settings    Settings          `json:"settings"`
	Collections []Collection      `json:"collections"`
}

// Store is the SQLite-backed persistence layer for settings, cookies and
// playlists. Mutations touch only the affected rows instead of rewriting a
// whole JSON document.
type Store struct {
	mu      sync.RWMutex
	dataDir string
	db      *dbHandle
	state   persistedState
}

func OpenStore(dataDir string) (*Store, error) {
	db, err := openDatabase(dataDir)
	if err != nil {
		return nil, err
	}
	s := &Store{dataDir: dataDir, db: db}
	s.state = persistedState{
		Cookies: map[string]string{},
		Settings: Settings{
			DownloadDir:      defaultDownloadDir(dataDir),
			FilenameTemplate: "{artist} - {name}",
			EmbedLyrics:      true,
			DefaultSearch:    append([]string(nil), defaultSearchSources...),
			EnabledSources:   append([]string(nil), defaultEnabledSources...),
			PreferredQuality: "best",
			DownloadProfile:  "best",
			PlaybackQuality:  "best",
			ThemeMode:        "system",
			AssetCacheDir:    filepath.Join(dataDir, "assets"),
			LoudnessMode:     "track",
			LoudnessTarget:   -14,
		},
	}
	if err := s.loadState(); err != nil {
		return nil, err
	}
	if s.state.Cookies == nil {
		s.state.Cookies = map[string]string{}
	}
	changed := false
	if strings.TrimSpace(s.state.Settings.DownloadDir) == "" {
		s.state.Settings.DownloadDir = defaultDownloadDir(dataDir)
		changed = true
	}
	// Desktop builds used to hide downloads in app data or use the localized
	// Music/声屿 folder. Move the setting to the ASCII Music/Soundisle folder
	// for existing installs; the old folders stay readable as local library
	// roots, so files and restored queues still work.
	if isDesktopPlatform() {
		current := filepath.Clean(s.state.Settings.DownloadDir)
		legacy := false
		if current == filepath.Clean(legacyDownloadDir(dataDir)) {
			legacy = true
		}
		if oldPublic := legacyPublicDownloadDir(); oldPublic != "" && current == filepath.Clean(oldPublic) {
			legacy = true
		}
		if legacy {
			target := defaultDownloadDir(dataDir)
			if target != "" &&
				filepath.Clean(target) != current &&
				os.MkdirAll(target, 0o755) == nil {
				s.state.Settings.DownloadDir = target
				changed = true
			}
		}
	}
	if strings.TrimSpace(s.state.Settings.FilenameTemplate) == "" {
		s.state.Settings.FilenameTemplate = "{artist} - {name}"
	}
	if strings.TrimSpace(s.state.Settings.DownloadProfile) == "" {
		s.state.Settings.DownloadProfile = string(legacyPreferredQualityProfile(s.state.Settings.PreferredQuality))
		changed = true
	} else if profile, ok := normalizeQualityProfile(s.state.Settings.DownloadProfile); ok {
		if string(profile) != s.state.Settings.DownloadProfile {
			s.state.Settings.DownloadProfile = string(profile)
			changed = true
		}
	} else {
		s.state.Settings.DownloadProfile = "best"
		changed = true
	}
	if strings.TrimSpace(s.state.Settings.PreferredQuality) == "" {
		s.state.Settings.PreferredQuality = profileForLegacySetting(QualityProfile(s.state.Settings.DownloadProfile))
		changed = true
	}
	if strings.TrimSpace(s.state.Settings.PlaybackQuality) == "" {
		s.state.Settings.PlaybackQuality = "best"
		changed = true
	} else if profile, ok := normalizeQualityProfile(s.state.Settings.PlaybackQuality); ok {
		if string(profile) != s.state.Settings.PlaybackQuality {
			s.state.Settings.PlaybackQuality = string(profile)
			changed = true
		}
	} else {
		s.state.Settings.PlaybackQuality = "best"
		changed = true
	}
	s.state.Settings.PreferredFormat = normalizeAudioFormat(s.state.Settings.PreferredFormat)
	if len(s.state.Settings.DefaultSearch) == 0 {
		s.state.Settings.DefaultSearch = append([]string(nil), defaultSearchSources...)
	}
	// Existing installs saved before the switch existed get the curated list
	// rather than every platform music-lib knows about.
	if len(s.state.Settings.EnabledSources) == 0 {
		s.state.Settings.EnabledSources = append([]string(nil), defaultEnabledSources...)
		changed = true
	}
	if strings.TrimSpace(s.state.Settings.AssetCacheDir) == "" {
		s.state.Settings.AssetCacheDir = filepath.Join(dataDir, "assets")
		changed = true
	}
	if s.state.Settings.LoudnessMode == "" {
		s.state.Settings.LoudnessMode = "track"
		changed = true
	}
	if s.state.Settings.LoudnessTarget == 0 {
		s.state.Settings.LoudnessTarget = -14
		changed = true
	}
	if changed {
		if err := s.saveSettingsLocked(); err != nil {
			return nil, err
		}
	}
	if err := os.MkdirAll(s.state.Settings.DownloadDir, 0o755); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(s.state.Settings.AssetCacheDir, 0o755); err != nil {
		return nil, err
	}
	return s, nil
}

// loadState reads settings, cookies and collections from SQLite.
func (s *Store) loadState() error {
	return s.db.with(func(db *sql.DB) error {
		var raw string
		err := db.QueryRow(`SELECT data FROM settings WHERE id = 1`).Scan(&raw)
		if err == nil {
			if err := json.Unmarshal([]byte(raw), &s.state.Settings); err != nil {
				return err
			}
		} else if !errors.Is(err, sql.ErrNoRows) {
			return err
		}

		cookieRows, err := db.Query(`SELECT source, value FROM cookies`)
		if err != nil {
			return err
		}
		for cookieRows.Next() {
			var source, value string
			if err := cookieRows.Scan(&source, &value); err != nil {
				cookieRows.Close()
				return err
			}
			s.state.Cookies[source] = value
		}
		if err := cookieRows.Err(); err != nil {
			cookieRows.Close()
			return err
		}
		cookieRows.Close()

		collectionRows, err := db.Query(
			`SELECT id, name, cover, is_favorites, created_at, updated_at FROM collections ORDER BY rowid`,
		)
		if err != nil {
			return err
		}
		var collections []Collection
		for collectionRows.Next() {
			var c Collection
			var isFav int
			var created, updated int64
			if err := collectionRows.Scan(&c.ID, &c.Name, &c.Cover, &isFav, &created, &updated); err != nil {
				collectionRows.Close()
				return err
			}
			c.IsFav = isFav != 0
			c.CreatedAt = nanosToTime(created)
			c.UpdatedAt = nanosToTime(updated)
			collections = append(collections, c)
		}
		if err := collectionRows.Err(); err != nil {
			collectionRows.Close()
			return err
		}
		collectionRows.Close()

		for i := range collections {
			songRows, err := db.Query(
				`SELECT song FROM collection_songs WHERE collection_id = ? ORDER BY position, id`,
				collections[i].ID,
			)
			if err != nil {
				return err
			}
			for songRows.Next() {
				var rawSong string
				if err := songRows.Scan(&rawSong); err != nil {
					songRows.Close()
					return err
				}
				var song model.Song
				if json.Unmarshal([]byte(rawSong), &song) == nil {
					collections[i].Songs = append(collections[i].Songs, song)
				}
			}
			if err := songRows.Err(); err != nil {
				songRows.Close()
				return err
			}
			songRows.Close()
		}
		s.state.Collections = collections
		return nil
	})
}

// DataDir is the app-private directory holding soundisle.db and the asset cache.
func (s *Store) DataDir() string {
	return s.dataDir
}

func (s *Store) saveSettingsLocked() error {
	raw, err := json.Marshal(s.state.Settings)
	if err != nil {
		return err
	}
	return s.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO settings(id, data) VALUES(1, ?)
			 ON CONFLICT(id) DO UPDATE SET data = excluded.data`,
			string(raw),
		)
		return err
	})
}

// Save persists the settings. Cookies and collections are written one row at a
// time by their own methods, so there is no full-document rewrite any more.
func (s *Store) Save() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.saveSettingsLocked()
}

func (s *Store) Cookie(source string) string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.state.Cookies[source]
}

func (s *Store) Cookies() map[string]string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make(map[string]string, len(s.state.Cookies))
	for k, v := range s.state.Cookies {
		out[k] = v
	}
	return out
}

func (s *Store) SetCookie(source, value string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	source = strings.TrimSpace(source)
	if source == "" {
		return errors.New("source is required")
	}
	value = strings.TrimSpace(value)
	previous, had := s.state.Cookies[source]
	if value == "" {
		delete(s.state.Cookies, source)
	} else {
		s.state.Cookies[source] = value
	}
	var err error
	if value == "" {
		err = s.db.with(func(db *sql.DB) error {
			_, err := db.Exec(`DELETE FROM cookies WHERE source = ?`, source)
			return err
		})
	} else {
		err = s.db.with(func(db *sql.DB) error {
			_, err := db.Exec(
				`INSERT INTO cookies(source, value) VALUES(?, ?)
				 ON CONFLICT(source) DO UPDATE SET value = excluded.value`,
				source, value,
			)
			return err
		})
	}
	if err != nil {
		if had {
			s.state.Cookies[source] = previous
		} else {
			delete(s.state.Cookies, source)
		}
	}
	return err
}

func (s *Store) Settings() Settings {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := s.state.Settings
	out.DefaultSearch = append([]string(nil), s.state.Settings.DefaultSearch...)
	out.EnabledSources = append([]string(nil), s.state.Settings.EnabledSources...)
	return out
}

// EnabledSources is the ordered list of platforms the user keeps switched on.
func (s *Store) EnabledSources() []string {
	s.mu.RLock()
	defer s.mu.RUnlock()
	if len(s.state.Settings.EnabledSources) == 0 {
		return append([]string(nil), defaultEnabledSources...)
	}
	return append([]string(nil), s.state.Settings.EnabledSources...)
}

func (s *Store) UpdateSettings(next Settings) (Settings, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	next.DownloadDir = strings.TrimSpace(next.DownloadDir)
	if next.DownloadDir == "" {
		next.DownloadDir = s.state.Settings.DownloadDir
	}
	next.FilenameTemplate = strings.TrimSpace(next.FilenameTemplate)
	if next.FilenameTemplate == "" {
		next.FilenameTemplate = "{artist} - {name}"
	}
	// Quality settings: new DownloadProfile/PlaybackQuality/PreferredFormat are
	// independent; old clients that only send preferredQuality keep working via
	// the legacy mapping without changing their download behaviour.
	current := s.state.Settings
	profileRaw := strings.TrimSpace(next.DownloadProfile)
	legacyRaw := strings.TrimSpace(next.PreferredQuality)
	if profileRaw == "" {
		if legacyRaw != "" {
			profile, _ := normalizeQualityProfile(string(legacyPreferredQualityProfile(legacyRaw)))
			next.DownloadProfile = string(profile)
		} else if current.DownloadProfile != "" {
			next.DownloadProfile = current.DownloadProfile
		} else {
			next.DownloadProfile = string(legacyPreferredQualityProfile(legacyRaw))
		}
	} else if profile, ok := normalizeQualityProfile(profileRaw); ok {
		next.DownloadProfile = string(profile)
		if legacyRaw != "" && legacyRaw != current.PreferredQuality && profileRaw == current.DownloadProfile {
			// An old client changed only preferredQuality while sending the old
			// downloadProfile value; honour the legacy alias change.
			legacyProfile, _ := normalizeQualityProfile(string(legacyPreferredQualityProfile(legacyRaw)))
			next.DownloadProfile = string(legacyProfile)
		}
	} else {
		return Settings{}, errors.New("downloadProfile must be compact, standard, high, lossless or best")
	}
	if strings.TrimSpace(next.PreferredQuality) == "" {
		next.PreferredQuality = profileForLegacySetting(QualityProfile(next.DownloadProfile))
	}
	if strings.TrimSpace(next.PlaybackQuality) == "" {
		next.PlaybackQuality = current.PlaybackQuality
		if next.PlaybackQuality == "" {
			next.PlaybackQuality = "best"
		}
	}
	if playback, ok := normalizeQualityProfile(next.PlaybackQuality); ok {
		next.PlaybackQuality = string(playback)
	} else {
		return Settings{}, errors.New("playbackQuality must be compact, standard, high, lossless or best")
	}
	next.DownloadTier = strings.ToLower(strings.TrimSpace(next.DownloadTier))
	if next.DownloadTier != "" {
		tier, ok := model.NormalizeAudioQuality(next.DownloadTier)
		if !ok || tier == model.AudioQualityAuto || tier == model.AudioQualityPreview {
			return Settings{}, errors.New("downloadTier must be a supported source tier or empty")
		}
		next.DownloadTier = string(tier)
	}
	next.PreferredFormat = normalizeAudioFormat(next.PreferredFormat)
	if next.PreferredFormat != "" {
		allowed := false
		for _, format := range []string{"mp3", "m4a", "aac", "ogg", "opus", "wma", "flac", "wav", "ape", "alac", "aiff", "dsf", "dff"} {
			if next.PreferredFormat == format {
				allowed = true
				break
			}
		}
		if !allowed {
			return Settings{}, errors.New("preferredFormat is not a supported audio format")
		}
	}
	if err := validateMusicRoot(next.DownloadDir); err != nil {
		return Settings{}, err
	}
	// Trim and validate every custom library folder; an invalid entry fails the
	// whole update so the UI can surface it instead of silently skipping.
	cleanedDirs := make([]string, 0, len(next.MusicDirs))
	seen := make(map[string]bool, len(next.MusicDirs))
	for _, dir := range next.MusicDirs {
		dir = strings.TrimSpace(dir)
		if dir == "" {
			continue
		}
		if abs, err := filepath.Abs(dir); err == nil {
			dir = abs
		}
		dir = filepath.Clean(dir)
		if seen[dir] {
			continue
		}
		if err := validateMusicRoot(dir); err != nil {
			return Settings{}, err
		}
		seen[dir] = true
		cleanedDirs = append(cleanedDirs, dir)
	}
	next.MusicDirs = cleanedDirs
	if len(next.DefaultSearch) == 0 {
		next.DefaultSearch = append([]string(nil), defaultSearchSources...)
	}
	// An omitted/empty list means "leave the switches alone"; the UI always
	// keeps at least one source on, so an empty value can only be a patch.
	if len(next.EnabledSources) == 0 {
		next.EnabledSources = append([]string(nil), s.state.Settings.EnabledSources...)
		if len(next.EnabledSources) == 0 {
			next.EnabledSources = append([]string(nil), defaultEnabledSources...)
		}
	}
	next.AssetCacheDir = strings.TrimSpace(next.AssetCacheDir)
	if next.AssetCacheDir == "" {
		next.AssetCacheDir = filepath.Join(s.DataDir(), "assets")
	}
	switch next.LoudnessMode {
	case "off", "track", "album", "queue":
	default:
		next.LoudnessMode = s.state.Settings.LoudnessMode
	}
	if next.LoudnessTarget == 0 {
		next.LoudnessTarget = s.state.Settings.LoudnessTarget
	}
	if next.LoudnessTarget > -12 {
		next.LoudnessTarget = -12
	}
	if next.LoudnessTarget < -18 {
		next.LoudnessTarget = -18
	}
	if err := os.MkdirAll(next.DownloadDir, 0o755); err != nil {
		return Settings{}, err
	}
	if err := os.MkdirAll(next.AssetCacheDir, 0o755); err != nil {
		return Settings{}, err
	}
	previous := s.state.Settings
	s.state.Settings = next
	if err := s.saveSettingsLocked(); err != nil {
		s.state.Settings = previous
		return Settings{}, err
	}
	return next, nil
}

func (s *Store) Collections() []Collection {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Collection, len(s.state.Collections))
	for i, c := range s.state.Collections {
		out[i] = cloneCollection(c)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].IsFav != out[j].IsFav {
			return out[i].IsFav
		}
		return out[i].UpdatedAt.After(out[j].UpdatedAt)
	})
	return out
}

func cloneCollection(c Collection) Collection {
	c.Songs = append([]model.Song(nil), c.Songs...)
	return c
}

func (s *Store) Collection(id string) (Collection, bool) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, c := range s.state.Collections {
		if c.ID == id {
			return cloneCollection(c), true
		}
	}
	if id == "favorites" {
		return Collection{ID: "favorites", Name: "我喜欢的音乐", IsFav: true}, true
	}
	return Collection{}, false
}

func (s *Store) ensureFavoritesLocked() (*Collection, error) {
	for i := range s.state.Collections {
		if s.state.Collections[i].ID == "favorites" {
			return &s.state.Collections[i], nil
		}
	}
	now := time.Now()
	c := Collection{ID: "favorites", Name: "我喜欢的音乐", IsFav: true, CreatedAt: now, UpdatedAt: now}
	err := s.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO collections(id, name, cover, is_favorites, created_at, updated_at)
			 VALUES(?, ?, ?, ?, ?, ?)`,
			c.ID, c.Name, c.Cover, 1, timeToNanos(c.CreatedAt), timeToNanos(c.UpdatedAt),
		)
		return err
	})
	if err != nil {
		return nil, err
	}
	s.state.Collections = append([]Collection{c}, s.state.Collections...)
	return &s.state.Collections[0], nil
}

func (s *Store) CreateCollection(name string) (Collection, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	name = strings.TrimSpace(name)
	if name == "" {
		return Collection{}, errors.New("name is required")
	}
	now := time.Now()
	c := Collection{ID: newID("pl"), Name: name, CreatedAt: now, UpdatedAt: now}
	err := s.db.with(func(db *sql.DB) error {
		_, err := db.Exec(
			`INSERT INTO collections(id, name, cover, is_favorites, created_at, updated_at)
			 VALUES(?, ?, ?, 0, ?, ?)`,
			c.ID, c.Name, c.Cover, timeToNanos(c.CreatedAt), timeToNanos(c.UpdatedAt),
		)
		return err
	})
	if err != nil {
		return Collection{}, err
	}
	s.state.Collections = append(s.state.Collections, c)
	return cloneCollection(c), nil
}

func (s *Store) RenameCollection(id, name string) (Collection, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if id == "favorites" {
		return Collection{}, errors.New("favorites cannot be renamed")
	}
	for i := range s.state.Collections {
		if s.state.Collections[i].ID == id {
			newName := strings.TrimSpace(name)
			updatedAt := time.Now()
			err := s.db.with(func(db *sql.DB) error {
				_, err := db.Exec(
					`UPDATE collections SET name = ?, updated_at = ? WHERE id = ?`,
					newName, timeToNanos(updatedAt), id,
				)
				return err
			})
			if err != nil {
				return Collection{}, err
			}
			s.state.Collections[i].Name = newName
			s.state.Collections[i].UpdatedAt = updatedAt
			return cloneCollection(s.state.Collections[i]), nil
		}
	}
	return Collection{}, errors.New("collection not found")
}

func (s *Store) DeleteCollection(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if id == "favorites" {
		return errors.New("favorites cannot be deleted")
	}
	for i := range s.state.Collections {
		if s.state.Collections[i].ID == id {
			err := s.db.tx(func(tx *sql.Tx) error {
				if _, err := tx.Exec(`DELETE FROM collection_songs WHERE collection_id = ?`, id); err != nil {
					return err
				}
				_, err := tx.Exec(`DELETE FROM collections WHERE id = ?`, id)
				return err
			})
			if err != nil {
				return err
			}
			s.state.Collections = append(s.state.Collections[:i], s.state.Collections[i+1:]...)
			return nil
		}
	}
	return errors.New("collection not found")
}

func sameSong(a, b model.Song) bool {
	return a.Source == b.Source && a.ID == b.ID
}

// ReplaceSong refreshes the copy of a song stored inside collections after its
// local metadata or artwork changed. The identity (source + id) is stable, so
// favorites and playlists keep the same entry with the new display fields.
func (s *Store) ReplaceSong(song model.Song) {
	s.mu.Lock()
	defer s.mu.Unlock()
	type songReplace struct {
		collectionID string
		index        int
		song         model.Song
	}
	var replaces []songReplace
	for i := range s.state.Collections {
		for j := range s.state.Collections[i].Songs {
			if sameSong(s.state.Collections[i].Songs[j], song) {
				s.state.Collections[i].Songs[j] = song
				replaces = append(replaces, songReplace{
					collectionID: s.state.Collections[i].ID, index: j, song: song,
				})
			}
		}
	}
	if len(replaces) == 0 {
		return
	}
	raw, err := json.Marshal(song)
	if err != nil {
		return
	}
	_ = s.db.tx(func(tx *sql.Tx) error {
		idsByCollection := map[string][]int64{}
		for _, r := range replaces {
			ids, ok := idsByCollection[r.collectionID]
			if !ok {
				ids = collectionSongRowIDs(tx, r.collectionID)
				idsByCollection[r.collectionID] = ids
			}
			if r.index < 0 || r.index >= len(ids) {
				continue
			}
			if _, err := tx.Exec(`UPDATE collection_songs SET song = ? WHERE id = ?`, string(raw), ids[r.index]); err != nil {
				return err
			}
		}
		return nil
	})
}

// collectionSongRowIDs returns the row ids of one playlist's songs in display
// order, so mutations can address single rows even when positions have gaps.
func collectionSongRowIDs(tx *sql.Tx, collectionID string) []int64 {
	rows, err := tx.Query(
		`SELECT id FROM collection_songs WHERE collection_id = ? ORDER BY position, id`,
		collectionID,
	)
	if err != nil {
		return nil
	}
	defer rows.Close()
	var ids []int64
	for rows.Next() {
		var id int64
		if rows.Scan(&id) == nil {
			ids = append(ids, id)
		}
	}
	return ids
}

func (s *Store) AddSongs(id string, songs []model.Song) (Collection, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var target *Collection
	var err error
	if id == "favorites" {
		target, err = s.ensureFavoritesLocked()
		if err != nil {
			return Collection{}, err
		}
	} else {
		for i := range s.state.Collections {
			if s.state.Collections[i].ID == id {
				target = &s.state.Collections[i]
				break
			}
		}
	}
	if target == nil {
		return Collection{}, errors.New("collection not found")
	}
	var added []model.Song
	for _, song := range songs {
		if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
			continue
		}
		if !target.IsFav && song.Source != "local" {
			return Collection{}, fmt.Errorf(
				"playlist %q only accepts local songs; download %q first",
				target.Name, song.Name,
			)
		}
		exists := false
		for _, existing := range target.Songs {
			if sameSong(existing, song) {
				exists = true
				break
			}
		}
		for _, existing := range added {
			if sameSong(existing, song) {
				exists = true
				break
			}
		}
		if !exists {
			added = append(added, song)
		}
	}
	merged := append(append([]model.Song(nil), target.Songs...), added...)
	updatedAt := time.Now()
	cover := target.Cover
	if cover == "" && len(merged) > 0 {
		cover = merged[0].Cover
	}
	err = s.db.tx(func(tx *sql.Tx) error {
		var maxPos sql.NullInt64
		if err := tx.QueryRow(
			`SELECT MAX(position) FROM collection_songs WHERE collection_id = ?`, target.ID,
		).Scan(&maxPos); err != nil {
			return err
		}
		position := int64(-1)
		if maxPos.Valid {
			position = maxPos.Int64
		}
		for _, song := range added {
			raw, err := json.Marshal(song)
			if err != nil {
				return err
			}
			position++
			if _, err := tx.Exec(
				`INSERT INTO collection_songs(collection_id, position, song) VALUES(?, ?, ?)`,
				target.ID, position, string(raw),
			); err != nil {
				return err
			}
		}
		_, err := tx.Exec(
			`UPDATE collections SET cover = ?, updated_at = ? WHERE id = ?`,
			cover, timeToNanos(updatedAt), target.ID,
		)
		return err
	})
	if err != nil {
		return Collection{}, err
	}
	target.Songs = merged
	target.UpdatedAt = updatedAt
	target.Cover = cover
	return cloneCollection(*target), nil
}

func (s *Store) RemoveSong(id, source, songID string) (Collection, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var target *Collection
	var err error
	if id == "favorites" {
		target, err = s.ensureFavoritesLocked()
		if err != nil {
			return Collection{}, err
		}
	} else {
		for i := range s.state.Collections {
			if s.state.Collections[i].ID == id {
				target = &s.state.Collections[i]
				break
			}
		}
	}
	if target == nil {
		return Collection{}, errors.New("collection not found")
	}
	var removeIdx []int
	kept := make([]model.Song, 0, len(target.Songs))
	for idx, song := range target.Songs {
		if song.Source == source && song.ID == songID {
			removeIdx = append(removeIdx, idx)
			continue
		}
		kept = append(kept, song)
	}
	updatedAt := time.Now()
	if len(removeIdx) > 0 {
		err = s.db.tx(func(tx *sql.Tx) error {
			ids := collectionSongRowIDs(tx, target.ID)
			for _, idx := range removeIdx {
				if idx < 0 || idx >= len(ids) {
					continue
				}
				if _, err := tx.Exec(`DELETE FROM collection_songs WHERE id = ?`, ids[idx]); err != nil {
					return err
				}
			}
			_, err := tx.Exec(
				`UPDATE collections SET updated_at = ? WHERE id = ?`,
				timeToNanos(updatedAt), target.ID,
			)
			return err
		})
	} else {
		err = s.db.with(func(db *sql.DB) error {
			_, err := db.Exec(
				`UPDATE collections SET updated_at = ? WHERE id = ?`,
				timeToNanos(updatedAt), target.ID,
			)
			return err
		})
	}
	if err != nil {
		return Collection{}, err
	}
	target.Songs = kept
	target.UpdatedAt = updatedAt
	return cloneCollection(*target), nil
}

func (s *Store) IsFavorite(source, songID string) bool {
	s.mu.RLock()
	defer s.mu.RUnlock()
	for _, c := range s.state.Collections {
		if c.ID != "favorites" {
			continue
		}
		for _, song := range c.Songs {
			if song.Source == source && song.ID == songID {
				return true
			}
		}
	}
	return false
}

func newID(prefix string) string {
	buf := make([]byte, 8)
	_, _ = rand.Read(buf)
	return prefix + "_" + hex.EncodeToString(buf)
}
