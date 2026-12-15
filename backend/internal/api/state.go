package api

import (
	"crypto/rand"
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
	ThemeMode        string   `json:"themeMode"`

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

	// Loudness normalisation applied at playback time. Modes are off, track and
	// album; targetLufs defaults to -14 (the streaming-industry reference) and
	// is clamped to the -18..-12 range the UI exposes.
	LoudnessMode   string  `json:"loudnessMode"`
	LoudnessTarget float64 `json:"loudnessTargetLufs"`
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

// Store is a small JSON-backed persistence layer. It intentionally avoids
// SQLite/cgo so the exact same code can run on Android, iOS and desktop.
type Store struct {
	mu    sync.RWMutex
	path  string
	state persistedState
}

func OpenStore(dataDir string) (*Store, error) {
	if err := os.MkdirAll(dataDir, 0o755); err != nil {
		return nil, err
	}
	s := &Store{path: filepath.Join(dataDir, "state.json")}
	s.state = persistedState{
		Cookies: map[string]string{},
		Settings: Settings{
			DownloadDir:      defaultDownloadDir(dataDir),
			FilenameTemplate: "{artist} - {name}",
			EmbedLyrics:      true,
			DefaultSearch:    append([]string(nil), defaultSearchSources...),
			EnabledSources:   append([]string(nil), defaultEnabledSources...),
			PreferredQuality: "best",
			ThemeMode:        "system",
			AssetCacheDir:    filepath.Join(dataDir, "assets"),
			LoudnessMode:     "track",
			LoudnessTarget:   -14,
		},
	}
	if raw, err := os.ReadFile(s.path); err == nil && len(raw) > 0 {
		if err := json.Unmarshal(raw, &s.state); err != nil {
			return nil, err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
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
	// Desktop builds used to hide downloads in app data. Move the setting to
	// the public Music folder for existing installs; the old folder stays
	// readable as a local library root, so files and restored queues still work.
	if isDesktopPlatform() &&
		filepath.Clean(s.state.Settings.DownloadDir) == filepath.Clean(legacyDownloadDir(dataDir)) {
		target := defaultDownloadDir(dataDir)
		if target != "" &&
			filepath.Clean(target) != filepath.Clean(s.state.Settings.DownloadDir) &&
			os.MkdirAll(target, 0o755) == nil {
			s.state.Settings.DownloadDir = target
			changed = true
		}
	}
	if strings.TrimSpace(s.state.Settings.FilenameTemplate) == "" {
		s.state.Settings.FilenameTemplate = "{artist} - {name}"
	}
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
		if err := s.saveLocked(); err != nil {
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

// DataDir is the app-private directory holding state.json and the asset cache.
func (s *Store) DataDir() string {
	return filepath.Dir(s.path)
}

func (s *Store) saveLocked() error {
	raw, err := json.MarshalIndent(s.state, "", "  ")
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

func (s *Store) Save() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.saveLocked()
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
	if value == "" {
		delete(s.state.Cookies, source)
	} else {
		s.state.Cookies[source] = value
	}
	return s.saveLocked()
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
	if err := validateMusicRoot(next.DownloadDir); err != nil {
		return Settings{}, err
	}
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
	case "off", "track", "album":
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
	s.state.Settings = next
	if err := s.saveLocked(); err != nil {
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

func (s *Store) ensureFavoritesLocked() *Collection {
	for i := range s.state.Collections {
		if s.state.Collections[i].ID == "favorites" {
			return &s.state.Collections[i]
		}
	}
	now := time.Now()
	c := Collection{ID: "favorites", Name: "我喜欢的音乐", IsFav: true, CreatedAt: now, UpdatedAt: now}
	s.state.Collections = append([]Collection{c}, s.state.Collections...)
	return &s.state.Collections[0]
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
	s.state.Collections = append(s.state.Collections, c)
	if err := s.saveLocked(); err != nil {
		return Collection{}, err
	}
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
			s.state.Collections[i].Name = strings.TrimSpace(name)
			s.state.Collections[i].UpdatedAt = time.Now()
			if err := s.saveLocked(); err != nil {
				return Collection{}, err
			}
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
			s.state.Collections = append(s.state.Collections[:i], s.state.Collections[i+1:]...)
			return s.saveLocked()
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
	changed := false
	for i := range s.state.Collections {
		for j := range s.state.Collections[i].Songs {
			if sameSong(s.state.Collections[i].Songs[j], song) {
				s.state.Collections[i].Songs[j] = song
				changed = true
			}
		}
	}
	if changed {
		_ = s.saveLocked()
	}
}

func (s *Store) AddSongs(id string, songs []model.Song) (Collection, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var target *Collection
	if id == "favorites" {
		target = s.ensureFavoritesLocked()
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
		if !exists {
			target.Songs = append(target.Songs, song)
		}
	}
	target.UpdatedAt = time.Now()
	if target.Cover == "" && len(target.Songs) > 0 {
		target.Cover = target.Songs[0].Cover
	}
	if err := s.saveLocked(); err != nil {
		return Collection{}, err
	}
	return cloneCollection(*target), nil
}

func (s *Store) RemoveSong(id, source, songID string) (Collection, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var target *Collection
	if id == "favorites" {
		target = s.ensureFavoritesLocked()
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
	out := target.Songs[:0]
	for _, song := range target.Songs {
		if song.Source == source && song.ID == songID {
			continue
		}
		out = append(out, song)
	}
	target.Songs = out
	target.UpdatedAt = time.Now()
	if err := s.saveLocked(); err != nil {
		return Collection{}, err
	}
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
