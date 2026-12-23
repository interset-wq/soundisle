package api

import (
	"database/sql"
	"encoding/json"
	"math"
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
	historyTopArtists = 6
	historyTopAlbums  = 5
	historyTopSources = 8
	historyDailyDays  = 14
)

// HistoryEntry marks one play of a song by the local player.
type HistoryEntry struct {
	ID              int64       `json:"id,omitempty"`
	Song            *model.Song `json:"song"`
	PlayedAt        time.Time   `json:"playedAt"`
	ListenedSeconds float64     `json:"listenedSeconds,omitempty"`
	DurationSeconds float64     `json:"durationSeconds,omitempty"`
	Completed       bool        `json:"completed,omitempty"`
	Skipped         bool        `json:"skipped,omitempty"`
}

// HistoryStat aggregates repeated plays of one song.
type HistoryStat struct {
	Artist          string    `json:"artist"`
	Name            string    `json:"name"`
	Album           string    `json:"album,omitempty"`
	Source          string    `json:"source,omitempty"`
	PlayCount       int       `json:"playCount"`
	ListenedSeconds float64   `json:"listenedSeconds,omitempty"`
	CompletedPlays  int       `json:"completedPlays,omitempty"`
	SkippedPlays    int       `json:"skippedPlays,omitempty"`
	LastPlayedAt    time.Time `json:"lastPlayedAt"`
	// Song carries the full song object of the most recent play, so clients
	// can queue the ranked list directly instead of guessing the metadata
	// back from name/artist strings.
	Song *model.Song `json:"song,omitempty"`
}

// HistoryArtistStat aggregates plays by artist.
type HistoryArtistStat struct {
	Name            string  `json:"name"`
	PlayCount       int     `json:"playCount"`
	UniqueSongs     int     `json:"uniqueSongs"`
	ListenedSeconds float64 `json:"listenedSeconds"`
}

// HistoryAlbumStat aggregates plays by album.
type HistoryAlbumStat struct {
	Name            string  `json:"name"`
	Artist          string  `json:"artist,omitempty"`
	PlayCount       int     `json:"playCount"`
	ListenedSeconds float64 `json:"listenedSeconds"`
}

// HistorySourceStat aggregates plays by provider.
type HistorySourceStat struct {
	Source          string  `json:"source"`
	PlayCount       int     `json:"playCount"`
	UniqueSongs     int     `json:"uniqueSongs"`
	ListenedSeconds float64 `json:"listenedSeconds"`
}

// HistoryDayStat is one local calendar day on the listening chart.
type HistoryDayStat struct {
	Date            string  `json:"date"`
	Plays           int     `json:"plays"`
	ListenedSeconds float64 `json:"listenedSeconds"`
}

// HistoryHourStat is one local hour-of-day bucket.
type HistoryHourStat struct {
	Hour            int     `json:"hour"`
	Plays           int     `json:"plays"`
	ListenedSeconds float64 `json:"listenedSeconds"`
}

// StatsOptions scopes GET /api/v1/stats while keeping all-history defaults.
type StatsOptions struct {
	// Days > 0 limits plays and rankings to the most recent N local days.
	Days int
	// Location buckets plays into local days and hours. Nil means time.Local.
	Location *time.Location
}

// HistoryStore remembers which songs the player actually played and how long
// each play was listened to. It derives from player state reports, so the app
// needs no separate history API; records survive restarts in SQLite.
type HistoryStore struct {
	mu      sync.Mutex
	db      *dbHandle
	entries []HistoryEntry
	nextID  int64

	activeID      int64
	activeKey     string
	activePlaying bool
	lastPosition  float64
	lastAt        time.Time
	lastPersist   time.Time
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
		rows, err := db.Query(`SELECT h.id, h.played_at, h.song,
			COALESCE(s.listened_seconds, 0), COALESCE(s.duration_seconds, 0),
			COALESCE(s.completed, 0), COALESCE(s.skipped, 0)
			FROM history h
			LEFT JOIN history_sessions s ON s.history_id = h.id
			ORDER BY h.id`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var id, playedAt int64
			var raw string
			var listened, duration float64
			var completed, skipped int
			if err := rows.Scan(&id, &playedAt, &raw, &listened, &duration, &completed, &skipped); err != nil {
				return err
			}
			var song model.Song
			if json.Unmarshal([]byte(raw), &song) != nil {
				continue
			}
			if id > h.nextID {
				h.nextID = id
			}
			h.entries = append(h.entries, HistoryEntry{
				ID:              id,
				Song:            &song,
				PlayedAt:        nanosToTime(playedAt),
				ListenedSeconds: listened,
				DurationSeconds: duration,
				Completed:       completed != 0,
				Skipped:         skipped != 0,
			})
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

// Record appends one play without listening-time metadata. Songs identical to
// the last entry (a state report refresh rather than a new play) are ignored.
// Safe for concurrent use.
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
	h.appendLocked(HistoryEntry{Song: song, PlayedAt: at.UTC()})
}

// TrackPlayback folds one player-state report into the active listening
// session. It counts only audible forward progress (bounded by wall time so
// seeks never inflate listening time), keeps the entry active across pauses,
// and finalises it with completion/skip metadata when the track changes or
// playback stops. Safe for concurrent use.
func (h *HistoryStore) TrackPlayback(song *model.Song, playing bool, position, duration float64, at time.Time) {
	if at.IsZero() {
		at = time.Now()
	}
	at = at.UTC()
	position = maxFloat(position, 0)
	duration = maxFloat(duration, 0)
	h.mu.Lock()
	defer h.mu.Unlock()

	if song == nil || song.ID == "" {
		h.finishActiveLocked(at)
		return
	}
	key := historySongKey(song)
	if h.activeID == 0 || h.activeKey != key {
		h.finishActiveLocked(at)
		if !playing {
			return
		}
		h.startActiveLocked(song, key, position, duration, at)
		return
	}
	e := h.activeEntryLocked()
	if e == nil {
		h.resetActiveLocked()
		if playing {
			h.startActiveLocked(song, key, position, duration, at)
		}
		return
	}
	// Repeat-one replays the same key: close the finished play and start a
	// fresh one so play counts and completion stay honest.
	if playing && h.activePlaying && duration > 5 &&
		h.lastPosition >= duration*0.85 && position <= math.Min(5, duration*0.15) {
		if e.DurationSeconds <= 0 {
			e.DurationSeconds = duration
		}
		e.Completed = true
		e.Skipped = false
		h.persistSessionLocked(*e)
		h.resetActiveLocked()
		h.startActiveLocked(song, key, position, duration, at)
		return
	}
	wasPlaying := h.activePlaying
	if h.activePlaying {
		delta := position - h.lastPosition
		if delta > 0 {
			wall := at.Sub(h.lastAt).Seconds()
			if wall < 0 {
				wall = 0
			}
			// Playback speed can reach 3x; seeking forward must not count as
			// listening time beyond the elapsed wall clock.
			maxAdd := math.Max(wall*3.5, 0.5)
			if delta > maxAdd {
				delta = maxAdd
			}
			e.ListenedSeconds += delta
		}
	}
	if duration > 0 {
		e.DurationSeconds = duration
	}
	if playing && duration > 0 && position >= duration {
		// Leave completion classification to finishActiveLocked, but remember
		// the reached end even if the next report is a pause.
		if !e.Completed && !e.Skipped {
			e.Completed = true
		}
	}
	h.activePlaying = playing
	h.lastPosition = position
	h.lastAt = at
	if (!playing && wasPlaying) || at.Sub(h.lastPersist) >= 15*time.Second {
		h.persistSessionLocked(*e)
		h.lastPersist = at
	}
}

// FinishPlayback closes the active listening session, for example when the
// player disconnects. Safe to call even when nothing is active.
func (h *HistoryStore) FinishPlayback(at time.Time) {
	if at.IsZero() {
		at = time.Now()
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.finishActiveLocked(at.UTC())
}

func (h *HistoryStore) startActiveLocked(song *model.Song, key string, position, duration float64, at time.Time) {
	h.appendLocked(HistoryEntry{Song: song, PlayedAt: at, DurationSeconds: duration})
	last := &h.entries[len(h.entries)-1]
	h.activeID = last.ID
	h.activeKey = key
	h.activePlaying = true
	h.lastPosition = position
	h.lastAt = at
	h.lastPersist = at
	h.persistSessionLocked(*last)
}

func (h *HistoryStore) finishActiveLocked(at time.Time) {
	e := h.activeEntryLocked()
	if e == nil {
		h.resetActiveLocked()
		return
	}
	if h.activePlaying {
		// Account for playback since the last periodic report, capped by the
		// remaining duration so stopping right before the end still completes.
		wall := at.Sub(h.lastAt).Seconds()
		if wall < 0 {
			wall = 0
		}
		if wall > 30 {
			wall = 30
		}
		remaining := wall
		if e.DurationSeconds > 0 {
			remaining = e.DurationSeconds - h.lastPosition
			if remaining < 0 {
				remaining = 0
			}
			if wall > remaining {
				wall = remaining
			}
		}
		e.ListenedSeconds += wall
	}
	position := h.lastPosition
	if position <= 0 && e.DurationSeconds > 0 && e.ListenedSeconds >= e.DurationSeconds*0.95 {
		position = e.DurationSeconds
	}
	if e.DurationSeconds > 0 {
		if position >= e.DurationSeconds*0.88 || e.ListenedSeconds >= e.DurationSeconds*0.88 {
			e.Completed = true
			e.Skipped = false
		} else {
			e.Skipped = true
			e.Completed = false
		}
	}
	h.persistSessionLocked(*e)
	h.resetActiveLocked()
}

func (h *HistoryStore) resetActiveLocked() {
	h.activeID = 0
	h.activeKey = ""
	h.activePlaying = false
	h.lastPosition = 0
	h.lastAt = time.Time{}
	h.lastPersist = time.Time{}
}

func (h *HistoryStore) activeEntryLocked() *HistoryEntry {
	if h.activeID == 0 || len(h.entries) == 0 {
		return nil
	}
	for i := len(h.entries) - 1; i >= 0; i-- {
		if h.entries[i].ID == h.activeID {
			return &h.entries[i]
		}
	}
	return nil
}

// appendLocked inserts one entry into SQLite and the in-memory ring buffer.
func (h *HistoryStore) appendLocked(entry HistoryEntry) {
	entry.PlayedAt = entry.PlayedAt.UTC()
	var id int64
	if h.db != nil {
		if raw, err := json.Marshal(entry.Song); err == nil {
			_ = h.db.tx(func(tx *sql.Tx) error {
				res, err := tx.Exec(
					`INSERT INTO history(played_at, song) VALUES(?, ?)`,
					timeToNanos(entry.PlayedAt), string(raw),
				)
				if err != nil {
					return err
				}
				if inserted, err := res.LastInsertId(); err == nil {
					id = inserted
				}
				if _, err := tx.Exec(
					`DELETE FROM history WHERE id < (SELECT id FROM history ORDER BY id DESC LIMIT 1 OFFSET ?)`,
					historyMaxEntries-1,
				); err != nil {
					return err
				}
				_, err = tx.Exec(`DELETE FROM history_sessions WHERE history_id NOT IN (SELECT id FROM history)`)
				return err
			})
		}
	}
	if id == 0 {
		h.nextID++
		id = h.nextID
	} else if id > h.nextID {
		h.nextID = id
	}
	entry.ID = id
	h.entries = append(h.entries, entry)
	if len(h.entries) > historyMaxEntries {
		h.entries = h.entries[len(h.entries)-historyMaxEntries:]
	}
}

func (h *HistoryStore) persistSessionLocked(e HistoryEntry) {
	if h.db == nil || e.ID == 0 {
		return
	}
	_ = h.db.tx(func(tx *sql.Tx) error {
		_, err := tx.Exec(
			`INSERT OR REPLACE INTO history_sessions(history_id, listened_seconds, duration_seconds, completed, skipped)
			 VALUES(?, ?, ?, ?, ?)`,
			e.ID, e.ListenedSeconds, e.DurationSeconds, boolToInt(e.Completed), boolToInt(e.Skipped),
		)
		return err
	})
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

// Stats aggregates all recorded plays. It keeps the legacy response shape and
// adds listening duration, completion and breakdowns.
func (h *HistoryStore) Stats() map[string]any {
	return h.StatsFor(StatsOptions{Location: time.Local})
}

// StatsFor aggregates the plays selected by opts. Counts and rankings respect
// Days, while today/week totals always reflect the current local calendar.
func (h *HistoryStore) StatsFor(opts StatsOptions) map[string]any {
	loc := opts.Location
	if loc == nil {
		loc = time.Local
	}
	now := time.Now().In(loc)
	dayStart := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, loc)
	weekday := int(dayStart.Weekday())
	if weekday == 0 {
		weekday = 7 // weeks start on Monday
	}
	weekStart := dayStart.AddDate(0, 0, -(weekday - 1))
	cutoff := time.Time{}
	if opts.Days > 0 {
		cutoff = dayStart.AddDate(0, 0, -(opts.Days - 1))
	}

	h.mu.Lock()
	defer h.mu.Unlock()

	type songAgg struct {
		stat HistoryStat
	}
	type artistAgg struct {
		stat  HistoryArtistStat
		songs map[string]struct{}
	}
	type albumAgg struct {
		stat HistoryAlbumStat
	}
	type sourceAgg struct {
		stat  HistorySourceStat
		songs map[string]struct{}
	}
	type dayAgg struct {
		stat HistoryDayStat
	}
	type hourAgg struct {
		stat HistoryHourStat
	}

	songsIndex := map[string]*songAgg{}
	artistsIndex := map[string]*artistAgg{}
	albumsIndex := map[string]*albumAgg{}
	sourcesIndex := map[string]*sourceAgg{}
	activeDays := map[string]struct{}{}
	hours := make([]HistoryHourStat, 24)
	for i := range hours {
		hours[i].Hour = i
	}
	dailyStart := dayStart.AddDate(0, 0, -(historyDailyDays - 1))
	daysIndex := map[string]*dayAgg{}
	daily := make([]HistoryDayStat, historyDailyDays)
	for i := range daily {
		d := dailyStart.AddDate(0, 0, i)
		key := d.Format("2006-01-02")
		daily[i] = HistoryDayStat{Date: key}
		daysIndex[key] = &dayAgg{stat: daily[i]}
	}

	totalPlays := 0
	totalListened := 0.0
	completedPlays := 0
	skippedPlays := 0
	todayListened := 0.0
	weekListened := 0.0
	todayPlays := 0
	weekPlays := 0

	for _, e := range h.entries {
		if e.Song == nil {
			continue
		}
		localAt := e.PlayedAt.In(loc)
		inRange := cutoff.IsZero() || !localAt.Before(cutoff)
		listened := e.ListenedSeconds
		if !localAt.Before(dayStart) && localAt.Before(dayStart.AddDate(0, 0, 1)) {
			todayListened += listened
			todayPlays++
		}
		if !localAt.Before(weekStart) && localAt.Before(weekStart.AddDate(0, 0, 7)) {
			weekListened += listened
			weekPlays++
		}
		dayKey := localAt.Format("2006-01-02")
		if agg, ok := daysIndex[dayKey]; ok {
			agg.stat.Plays++
			agg.stat.ListenedSeconds += listened
		}
		if !inRange {
			continue
		}
		totalPlays++
		totalListened += listened
		hour := localAt.Hour()
		hours[hour].Plays++
		hours[hour].ListenedSeconds += listened
		if e.Completed {
			completedPlays++
		}
		if e.Skipped {
			skippedPlays++
		}
		activeDays[dayKey] = struct{}{}

		song := e.Song
		songKey := song.Source + "\x00" + song.ID
		if song.ID == "" {
			songKey = song.Source + "\x00" + song.Name + "\x00" + song.Artist
		}
		sg, ok := songsIndex[songKey]
		if !ok {
			sg = &songAgg{stat: HistoryStat{
				Artist: song.Artist,
				Name:   song.Name,
				Album:  song.Album,
				Source: song.Source,
			}}
			songsIndex[songKey] = sg
		}
		sg.stat.PlayCount++
		sg.stat.ListenedSeconds += listened
		if e.Completed {
			sg.stat.CompletedPlays++
		}
		if e.Skipped {
			sg.stat.SkippedPlays++
		}
		if e.PlayedAt.After(sg.stat.LastPlayedAt) {
			sg.stat.LastPlayedAt = e.PlayedAt
			sg.stat.Song = song
			if sg.stat.Album == "" {
				sg.stat.Album = song.Album
			}
		}

		artist := song.Artist
		if artist == "" {
			artist = "未知艺术家"
		}
		ag, ok := artistsIndex[artist]
		if !ok {
			ag = &artistAgg{stat: HistoryArtistStat{Name: artist}, songs: map[string]struct{}{}}
			artistsIndex[artist] = ag
		}
		ag.stat.PlayCount++
		ag.stat.ListenedSeconds += listened
		ag.songs[songKey] = struct{}{}

		album := song.Album
		if album != "" {
			albumKey := album + "\x00" + song.Artist
			alg, ok := albumsIndex[albumKey]
			if !ok {
				alg = &albumAgg{stat: HistoryAlbumStat{Name: album, Artist: song.Artist}}
				albumsIndex[albumKey] = alg
			}
			alg.stat.PlayCount++
			alg.stat.ListenedSeconds += listened
		}

		source := song.Source
		ss, ok := sourcesIndex[source]
		if !ok {
			ss = &sourceAgg{stat: HistorySourceStat{Source: source}, songs: map[string]struct{}{}}
			sourcesIndex[source] = ss
		}
		ss.stat.PlayCount++
		ss.stat.ListenedSeconds += listened
		ss.songs[songKey] = struct{}{}
	}

	stats := make([]HistoryStat, 0, len(songsIndex))
	for _, sg := range songsIndex {
		st := sg.stat
		st.ListenedSeconds = roundSeconds(st.ListenedSeconds)
		stats = append(stats, st)
	}
	sort.Slice(stats, func(i, j int) bool {
		if stats[i].PlayCount != stats[j].PlayCount {
			return stats[i].PlayCount > stats[j].PlayCount
		}
		if stats[i].LastPlayedAt != stats[j].LastPlayedAt {
			return stats[i].LastPlayedAt.After(stats[j].LastPlayedAt)
		}
		return stats[i].Name < stats[j].Name
	})
	if len(stats) > historyMaxTop {
		stats = stats[:historyMaxTop]
	}

	artists := make([]HistoryArtistStat, 0, len(artistsIndex))
	for _, ag := range artistsIndex {
		st := ag.stat
		st.UniqueSongs = len(ag.songs)
		st.ListenedSeconds = roundSeconds(st.ListenedSeconds)
		artists = append(artists, st)
	}
	sort.Slice(artists, func(i, j int) bool {
		if artists[i].PlayCount != artists[j].PlayCount {
			return artists[i].PlayCount > artists[j].PlayCount
		}
		if artists[i].ListenedSeconds != artists[j].ListenedSeconds {
			return artists[i].ListenedSeconds > artists[j].ListenedSeconds
		}
		return artists[i].Name < artists[j].Name
	})
	if len(artists) > historyTopArtists {
		artists = artists[:historyTopArtists]
	}

	albums := make([]HistoryAlbumStat, 0, len(albumsIndex))
	for _, alg := range albumsIndex {
		st := alg.stat
		st.ListenedSeconds = roundSeconds(st.ListenedSeconds)
		albums = append(albums, st)
	}
	sort.Slice(albums, func(i, j int) bool {
		if albums[i].PlayCount != albums[j].PlayCount {
			return albums[i].PlayCount > albums[j].PlayCount
		}
		if albums[i].ListenedSeconds != albums[j].ListenedSeconds {
			return albums[i].ListenedSeconds > albums[j].ListenedSeconds
		}
		return albums[i].Name < albums[j].Name
	})
	if len(albums) > historyTopAlbums {
		albums = albums[:historyTopAlbums]
	}

	sources := make([]HistorySourceStat, 0, len(sourcesIndex))
	for _, ss := range sourcesIndex {
		st := ss.stat
		st.UniqueSongs = len(ss.songs)
		st.ListenedSeconds = roundSeconds(st.ListenedSeconds)
		sources = append(sources, st)
	}
	sort.Slice(sources, func(i, j int) bool {
		if sources[i].PlayCount != sources[j].PlayCount {
			return sources[i].PlayCount > sources[j].PlayCount
		}
		if sources[i].ListenedSeconds != sources[j].ListenedSeconds {
			return sources[i].ListenedSeconds > sources[j].ListenedSeconds
		}
		return sources[i].Source < sources[j].Source
	})
	if len(sources) > historyTopSources {
		sources = sources[:historyTopSources]
	}

	for i := range daily {
		if agg, ok := daysIndex[daily[i].Date]; ok {
			daily[i] = agg.stat
			daily[i].ListenedSeconds = roundSeconds(daily[i].ListenedSeconds)
		}
	}
	for i := range hours {
		hours[i].ListenedSeconds = roundSeconds(hours[i].ListenedSeconds)
	}
	completionRate := 0.0
	if completedPlays+skippedPlays > 0 {
		completionRate = math.Round(float64(completedPlays)/float64(completedPlays+skippedPlays)*1000) / 1000
	}

	return map[string]any{
		"totalPlays":           totalPlays,
		"uniqueSongs":          len(songsIndex),
		"top":                  stats,
		"totalListenedSeconds": roundSeconds(totalListened),
		"todayListenedSeconds": roundSeconds(todayListened),
		"weekListenedSeconds":  roundSeconds(weekListened),
		"todayPlays":           todayPlays,
		"weekPlays":            weekPlays,
		"activeDays":           len(activeDays),
		"completedPlays":       completedPlays,
		"skippedPlays":         skippedPlays,
		"completionRate":       completionRate,
		"topArtists":           artists,
		"topAlbums":            albums,
		"topSources":           sources,
		"daily":                daily,
		"hourly":               hours,
	}
}

func roundSeconds(value float64) float64 {
	if value <= 0 {
		return 0
	}
	return math.Round(value*10) / 10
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

// handleStats aggregates play counts: GET /api/v1/stats?days=30&tzOffset=480
func (s *Service) handleStats(w http.ResponseWriter, r *http.Request) {
	query := r.URL.Query()
	opts := StatsOptions{Location: time.Local}
	if days, err := strconv.Atoi(query.Get("days")); err == nil && days > 0 {
		if days > 365 {
			days = 365
		}
		opts.Days = days
	}
	if raw := query.Get("tzOffset"); raw != "" {
		if offset, err := strconv.Atoi(raw); err == nil {
			if offset < -840 {
				offset = -840
			}
			if offset > 840 {
				offset = 840
			}
			opts.Location = time.FixedZone("client", offset*60)
		}
	}
	writeJSON(w, http.StatusOK, s.History.StatsFor(opts))
}
