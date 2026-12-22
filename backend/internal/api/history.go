package api

import (
	"database/sql"
	"encoding/json"
	"net/http"
	"sort"
	"strconv"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

const (
	// historyMaxEntries bounds the on-disk ring buffer. One entry per song
	// transition keeps this small even after months of daily use.
	historyMaxEntries = 1000
	historyMaxTop     = 10
)

// HistoryEntry marks one play of a song by the desktop player.
type HistoryEntry struct {
	Song     *model.Song `json:"song"`
	PlayedAt time.Time   `json:"playedAt"`
}

// HistoryStat aggregates repeated plays of one song.
type HistoryStat struct {
	Artist       string    `json:"artist"`
	Name         string    `json:"name"`
	Source       string    `json:"source,omitempty"`
	PlayCount    int       `json:"playCount"`
	LastPlayedAt time.Time `json:"lastPlayedAt"`
	// Song carries the full song object of the most recent play, so clients
	// can queue the ranked list directly instead of guessing the metadata
	// back from name/artist strings.
	Song *model.Song `json:"song,omitempty"`
}

// HistoryStore remembers which songs the desktop player actually played.
// It derives entirely from player state reports, so the app needs no changes;
// the record survives core restarts in SQLite.
type HistoryStore struct {
	mu      sync.Mutex
	db      *dbHandle
	entries []HistoryEntry
}

// NewHistoryStore loads the play history from the database.
func NewHistoryStore(dataDir string) *HistoryStore {
	h := &HistoryStore{}
	if db, err := openDatabase(dataDir); err == nil {
		h.db = db
		h.load()
	}
	return h
}

func (h *HistoryStore) load() {
	_ = h.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT played_at, song FROM history ORDER BY id`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var playedAt int64
			var raw string
			if err := rows.Scan(&playedAt, &raw); err != nil {
				return err
			}
			var song model.Song
			if json.Unmarshal([]byte(raw), &song) != nil {
				continue
			}
			h.entries = append(h.entries, HistoryEntry{Song: &song, PlayedAt: nanosToTime(playedAt)})
		}
		if err := rows.Err(); err != nil {
			return err
		}
		if len(h.entries) > historyMaxEntries {
			h.entries = h.entries[len(h.entries)-historyMaxEntries:]
		}
		return nil
	})
}

// Record appends one play. Songs identical to the last entry (a state report
// refresh rather than a new play) are ignored. Safe for concurrent use.
func (h *HistoryStore) Record(song *model.Song, at time.Time) {
	if song == nil || song.ID == "" {
		return
	}
	if at.IsZero() {
		at = time.Now()
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if n := len(h.entries); n > 0 {
		last := h.entries[n-1].Song
		if last != nil && last.ID == song.ID && last.Source == song.Source {
			return
		}
	}
	h.entries = append(h.entries, HistoryEntry{Song: song, PlayedAt: at.UTC()})
	if len(h.entries) > historyMaxEntries {
		h.entries = h.entries[len(h.entries)-historyMaxEntries:]
	}
	h.persistLocked(song, at.UTC())
}

// List returns the most recent entries, newest first.
func (h *HistoryStore) List(limit int) []HistoryEntry {
	h.mu.Lock()
	defer h.mu.Unlock()
	out := make([]HistoryEntry, 0, len(h.entries))
	for i := len(h.entries) - 1; i >= 0; i-- {
		out = append(out, h.entries[i])
	}
	if limit > 0 && len(out) > limit {
		out = out[:limit]
	}
	return out
}

// Stats aggregates play counts per song across the whole recorded history.
func (h *HistoryStore) Stats() map[string]any {
	h.mu.Lock()
	defer h.mu.Unlock()
	index := map[string]*HistoryStat{}
	for _, e := range h.entries {
		if e.Song == nil {
			continue
		}
		key := e.Song.Source + "\x00" + e.Song.ID
		st, ok := index[key]
		if !ok {
			st = &HistoryStat{Artist: e.Song.Artist, Name: e.Song.Name, Source: e.Song.Source}
			index[key] = st
		}
		st.PlayCount++
		if e.PlayedAt.After(st.LastPlayedAt) {
			st.LastPlayedAt = e.PlayedAt
			// Keep the newest song object: the fresher metadata wins, so a
			// renamed or re-tagged track queues with its current identity.
			st.Song = e.Song
		}
	}
	stats := make([]HistoryStat, 0, len(index))
	for _, st := range index {
		stats = append(stats, *st)
	}
	sort.Slice(stats, func(i, j int) bool {
		if stats[i].PlayCount != stats[j].PlayCount {
			return stats[i].PlayCount > stats[j].PlayCount
		}
		return stats[i].LastPlayedAt.After(stats[j].LastPlayedAt)
	})
	if len(stats) > historyMaxTop {
		stats = stats[:historyMaxTop]
	}
	return map[string]any{
		"totalPlays":  len(h.entries),
		"uniqueSongs": len(index),
		"top":         stats,
	}
}

func (h *HistoryStore) persistLocked(song *model.Song, at time.Time) {
	if h.db == nil {
		return
	}
	raw, err := json.Marshal(song)
	if err != nil {
		return
	}
	_ = h.db.tx(func(tx *sql.Tx) error {
		if _, err := tx.Exec(
			`INSERT INTO history(played_at, song) VALUES(?, ?)`,
			timeToNanos(at), string(raw),
		); err != nil {
			return err
		}
		// Trim beyond the ring-buffer cap without scanning the whole table.
		_, err := tx.Exec(
			`DELETE FROM history WHERE id < (SELECT id FROM history ORDER BY id DESC LIMIT 1 OFFSET ?)`,
			historyMaxEntries-1,
		)
		return err
	})
}

// historySongKey identifies a song for history purposes.
func historySongKey(song *model.Song) string {
	if song == nil {
		return ""
	}
	return song.Source + "\x00" + song.ID
}

// handleHistory lists recent plays: GET /api/v1/history?limit=50
func (s *Service) handleHistory(w http.ResponseWriter, r *http.Request) {
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	if limit <= 0 {
		limit = 50
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"history": s.History.List(limit),
	})
}

// handleStats aggregates play counts: GET /api/v1/stats
func (s *Service) handleStats(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.History.Stats())
}
