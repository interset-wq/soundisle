package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

const (
	// backupFormat identifies Soundisle backup documents so importing an
	// unrelated JSON file fails with a clear message instead of creating junk.
	backupFormat = "soundisle-backup"
	// backupSchemaVersion is bumped only for incompatible bundle changes.
	// Readers accept older versions and reject newer ones.
	backupSchemaVersion = 1
	// backupMaxBytes bounds an import request. History is capped at 1000 plays
	// and collections only hold metadata, so a normal backup is far smaller.
	backupMaxBytes = 32 << 20
)

var errUnsupportedBackupVersion = errors.New("unsupported backup schemaVersion")

// BackupSettings is the portable subset of Settings stored in a backup.
// Machine-specific paths (download folder, asset cache, extra music folders)
// and login cookies never leave the device; a restore keeps the local values.
type BackupSettings struct {
	FilenameTemplate         string   `json:"filenameTemplate"`
	EmbedLyrics              bool     `json:"embedLyrics"`
	DefaultSearch            []string `json:"defaultSearchSources"`
	PreferredQuality         string   `json:"preferredQuality"`
	DownloadProfile          string   `json:"downloadProfile"`
	PreferredFormat          string   `json:"preferredFormat,omitempty"`
	DownloadTier             string   `json:"downloadTier,omitempty"`
	PlaybackQuality          string   `json:"playbackQuality"`
	ThemeMode                string   `json:"themeMode"`
	EnabledSources           []string `json:"enabledSources"`
	ExportAssetsToSongFolder bool     `json:"exportAssetsToSongFolder"`
	LoudnessMode             string   `json:"loudnessMode"`
	LoudnessTarget           float64  `json:"loudnessTargetLufs"`
}

// BackupBundle is the JSON document exported and imported by /api/v1/backup.
type BackupBundle struct {
	Format        string         `json:"format"`
	SchemaVersion int            `json:"schemaVersion"`
	AppVersion    string         `json:"appVersion"`
	ExportedAt    time.Time      `json:"exportedAt"`
	Settings      BackupSettings `json:"settings"`
	Collections   []Collection   `json:"collections"`
	History       []HistoryEntry `json:"history"`
}

// BackupImportSummary reports what a restore changed. Imports are additive:
// existing playlists, favorites, settings and history are never deleted.
type BackupImportSummary struct {
	CollectionsCreated int  `json:"collectionsCreated"`
	CollectionsMerged  int  `json:"collectionsMerged"`
	SongsAdded         int  `json:"songsAdded"`
	SongsSkipped       int  `json:"songsSkipped"`
	HistoryAdded       int  `json:"historyAdded"`
	HistorySkipped     int  `json:"historySkipped"`
	SettingsApplied    bool `json:"settingsApplied"`
}

func backupSettingsFrom(s Settings) BackupSettings {
	return BackupSettings{
		FilenameTemplate:         s.FilenameTemplate,
		EmbedLyrics:              s.EmbedLyrics,
		DefaultSearch:            append([]string(nil), s.DefaultSearch...),
		PreferredQuality:         s.PreferredQuality,
		DownloadProfile:          s.DownloadProfile,
		PreferredFormat:          s.PreferredFormat,
		DownloadTier:             s.DownloadTier,
		PlaybackQuality:          s.PlaybackQuality,
		ThemeMode:                s.ThemeMode,
		EnabledSources:           append([]string(nil), s.EnabledSources...),
		ExportAssetsToSongFolder: s.ExportAssetsToSongFolder,
		LoudnessMode:             s.LoudnessMode,
		LoudnessTarget:           s.LoudnessTarget,
	}
}

// ExportBackup assembles a portable snapshot of user-owned data. Cookies and
// machine paths are intentionally omitted.
func (s *Service) ExportBackup() BackupBundle {
	settings := backupSettingsFrom(s.Store.Settings())
	collections := s.Store.Collections()
	history := s.History.List(0)
	if history == nil {
		history = []HistoryEntry{}
	}
	if collections == nil {
		collections = []Collection{}
	}
	return BackupBundle{
		Format:        backupFormat,
		SchemaVersion: backupSchemaVersion,
		AppVersion:    Version,
		ExportedAt:    time.Now().UTC(),
		Settings:      settings,
		Collections:   collections,
		History:       history,
	}
}

func validateBackup(b *BackupBundle) error {
	if b.Format != backupFormat {
		return fmt.Errorf("not a Soundisle backup: format is %q", b.Format)
	}
	if b.SchemaVersion < 1 {
		return fmt.Errorf("backup schemaVersion %d is invalid", b.SchemaVersion)
	}
	if b.SchemaVersion > backupSchemaVersion {
		return fmt.Errorf("%w %d (this core supports up to %d)",
			errUnsupportedBackupVersion, b.SchemaVersion, backupSchemaVersion)
	}
	return nil
}

// ImportBackup merges a validated backup into the current install and returns
// what changed. It is safe to import the same file repeatedly: duplicates are
// skipped and existing data stays untouched.
func (s *Service) ImportBackup(b *BackupBundle) (BackupImportSummary, error) {
	var summary BackupImportSummary
	if err := validateBackup(b); err != nil {
		return summary, err
	}

	// Settings first: validation failures should abort before collections are
	// touched. The local-only settings (paths, cookies) are preserved.
	current := s.Store.Settings()
	next := current
	next.FilenameTemplate = b.Settings.FilenameTemplate
	next.EmbedLyrics = b.Settings.EmbedLyrics
	next.DefaultSearch = append([]string(nil), b.Settings.DefaultSearch...)
	next.PreferredQuality = b.Settings.PreferredQuality
	next.DownloadProfile = b.Settings.DownloadProfile
	next.PreferredFormat = b.Settings.PreferredFormat
	next.DownloadTier = b.Settings.DownloadTier
	next.PlaybackQuality = b.Settings.PlaybackQuality
	next.ThemeMode = b.Settings.ThemeMode
	next.EnabledSources = append([]string(nil), b.Settings.EnabledSources...)
	next.ExportAssetsToSongFolder = b.Settings.ExportAssetsToSongFolder
	next.LoudnessMode = b.Settings.LoudnessMode
	next.LoudnessTarget = b.Settings.LoudnessTarget
	updated, err := s.Store.UpdateSettings(next)
	if err != nil {
		return summary, fmt.Errorf("backup settings could not be applied: %w", err)
	}
	summary.SettingsApplied = true
	s.Events.Publish("settings.changed", updated)

	if err := s.importBackupCollections(b.Collections, &summary); err != nil {
		return summary, err
	}
	summary.HistoryAdded, summary.HistorySkipped = s.History.Import(b.History)
	return summary, nil
}

func (s *Service) importBackupCollections(cols []Collection, summary *BackupImportSummary) error {
	byID := map[string]Collection{}
	byName := map[string]Collection{}
	for _, c := range s.Store.Collections() {
		byID[c.ID] = c
		if !c.IsFav {
			if name := strings.TrimSpace(c.Name); name != "" {
				if _, exists := byName[name]; !exists {
					byName[name] = c
				}
			}
		}
	}

	for _, incoming := range cols {
		isFav := incoming.IsFav || incoming.ID == "favorites"
		name := strings.TrimSpace(incoming.Name)
		if name == "" && !isFav {
			name = "恢复的歌单"
		}

		var target Collection
		var found bool
		if isFav {
			target, found = byID["favorites"]
		} else {
			if incoming.ID != "" {
				target, found = byID[incoming.ID]
			}
			if !found && name != "" {
				target, found = byName[name]
			}
		}

		// Filter invalid rows and keep the store invariant: only local songs
		// live in regular playlists, while favorites accept any source.
		candidates := make([]model.Song, 0, len(incoming.Songs))
		skipped := 0
		for _, song := range incoming.Songs {
			if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
				skipped++
				continue
			}
			if !isFav && song.Source != "local" {
				skipped++
				continue
			}
			candidates = append(candidates, song)
		}

		if !found {
			if isFav {
				target = Collection{ID: "favorites", Name: "我喜欢的音乐", IsFav: true}
			} else {
				created, err := s.Store.CreateCollection(name)
				if err != nil {
					return fmt.Errorf("backup playlist %q could not be created: %w", name, err)
				}
				target = created
				byID[created.ID] = created
				byName[name] = created
			}
			summary.CollectionsCreated++
			s.notifyCollectionChanged(target.ID)
		} else {
			summary.CollectionsMerged++
		}

		before := len(target.Songs)
		after, err := s.Store.AddSongs(target.ID, candidates)
		if err != nil {
			return fmt.Errorf("backup playlist %q could not be restored: %w", target.Name, err)
		}
		added := len(after.Songs) - before
		if added < 0 {
			added = 0
		}
		summary.SongsAdded += added
		// Invalid rows plus duplicates that AddSongs ignored.
		summary.SongsSkipped += skipped + (len(candidates) - added)
		byID[target.ID] = after
		if !after.IsFav {
			byName[strings.TrimSpace(after.Name)] = after
		}
		s.notifyCollectionChanged(after.ID)
	}
	return nil
}

// Import merges plays from a backup bundle, skipping invalid rows and plays
// that already exist (same source, id and start time). It returns how many
// rows were added and skipped. The same 1000-entry cap as live tracking applies.
func (h *HistoryStore) Import(entries []HistoryEntry) (added, skipped int) {
	h.mu.Lock()
	defer h.mu.Unlock()

	keyFor := func(e HistoryEntry) string {
		if e.Song == nil {
			return ""
		}
		return e.Song.Source + "\x00" + e.Song.ID + "\x00" +
			fmt.Sprintf("%d", e.PlayedAt.UTC().UnixNano())
	}
	seen := make(map[string]struct{}, len(h.entries)+len(entries))
	for _, e := range h.entries {
		if key := keyFor(e); key != "" {
			seen[key] = struct{}{}
		}
	}

	ordered := append([]HistoryEntry(nil), entries...)
	// Insert oldest first so the newest-first retention window keeps the most
	// recent plays when an import exceeds historyMaxEntries.
	for i := 1; i < len(ordered); i++ {
		for j := i; j > 0 && ordered[j].PlayedAt.Before(ordered[j-1].PlayedAt); j-- {
			ordered[j], ordered[j-1] = ordered[j-1], ordered[j]
		}
	}
	for _, e := range ordered {
		if e.Song == nil || strings.TrimSpace(e.Song.ID) == "" || e.PlayedAt.IsZero() {
			skipped++
			continue
		}
		key := keyFor(e)
		if _, dup := seen[key]; dup {
			skipped++
			continue
		}
		seen[key] = struct{}{}
		e.ID = 0
		e.PlayedAt = e.PlayedAt.UTC()
		e.ListenedSeconds = maxFloat(e.ListenedSeconds, 0)
		e.DurationSeconds = maxFloat(e.DurationSeconds, 0)
		h.appendLocked(e)
		last := &h.entries[len(h.entries)-1]
		h.persistSessionLocked(*last)
		added++
	}
	return added, skipped
}

func (s *Service) handleBackup(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		bundle := s.ExportBackup()
		w.Header().Set("Content-Disposition",
			fmt.Sprintf(`attachment; filename="soundisle-backup-%s.json"`,
				bundle.ExportedAt.Format("20060102-150405")))
		writeJSON(w, http.StatusOK, bundle)
	case http.MethodPost:
		r.Body = http.MaxBytesReader(w, r.Body, backupMaxBytes)
		defer r.Body.Close()
		var bundle BackupBundle
		if err := json.NewDecoder(r.Body).Decode(&bundle); err != nil {
			writeError(w, http.StatusBadRequest, "invalid backup file: "+err.Error())
			return
		}
		if err := validateBackup(&bundle); err != nil {
			status := http.StatusBadRequest
			if errors.Is(err, errUnsupportedBackupVersion) {
				status = http.StatusUnprocessableEntity
			}
			writeError(w, status, err.Error())
			return
		}
		summary, err := s.ImportBackup(&bundle)
		if err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		writeJSON(w, http.StatusOK, summary)
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}
