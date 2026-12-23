package api

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

const (
	// The desktop app reports its state every few seconds. Anything older than
	// this window means the player window is gone, so control commands would
	// have no effect.
	playerConnectedWindow = 15 * time.Second
	// Commands are only useful while the app is polling. Dropping stale ones
	// keeps a restarted app from replaying an old toggle/next.
	playerCommandTTL = 20 * time.Second
	playerMaxWait    = 25 * time.Second
)

// PlayerSnapshot is the playback state reported by the desktop app. It is
// deliberately flat so CLI and MCP clients can print it without special cases.
type PlayerSnapshot struct {
	Available   bool         `json:"available"`
	Playing     bool         `json:"playing"`
	Loading     bool         `json:"loading,omitempty"`
	Position    float64      `json:"position"`
	Duration    float64      `json:"duration"`
	Volume      float64      `json:"volume"`
	QueueLength int          `json:"queueLength,omitempty"`
	Index       int          `json:"index,omitempty"`
	Loop        string       `json:"loop,omitempty"`
	Shuffle     bool         `json:"shuffle,omitempty"`
	Queue       []model.Song `json:"queue,omitempty"`
	Song        *model.Song  `json:"song,omitempty"`
	UpdatedAt   string       `json:"updatedAt,omitempty"`
	ClientID    string       `json:"clientId,omitempty"`
	// LastCommandID is the newest queue command the app has already applied.
	// Callers wait for it before reading the queue back, so one command can
	// confirm its own effect without a second round trip.
	LastCommandID int64 `json:"lastCommandId,omitempty"`
	// Error is set by the headless player when a track could not be prepared
	// (unsupported format, missing ffmpeg, no audio device). The desktop app
	// keeps its error in the UI and never reports it.
	Error string `json:"error,omitempty"`
}

// PlayerCommand is a transport action queued for the desktop app. Transport
// actions only use Action/Position/Volume; queue actions also carry Songs,
// Index and Loop so one command can replace or edit the app's queue.
type PlayerCommand struct {
	ID        int64        `json:"id"`
	Action    string       `json:"action"`
	Position  float64      `json:"position,omitempty"`
	Volume    float64      `json:"volume,omitempty"`
	Songs     []model.Song `json:"songs,omitempty"`
	Index     *int         `json:"index,omitempty"`
	Indices   []int        `json:"indices,omitempty"`
	Loop      string       `json:"loop,omitempty"`
	Shuffle   *bool        `json:"shuffle,omitempty"`
	CreatedAt string       `json:"createdAt"`
}

// PlayerBroker keeps the latest state from the desktop player and queues
// commands for it. The app long-polls Wait for commands, so no inbound
// connection is needed and agents can drive playback over the same loopback
// API as search and downloads.
type PlayerBroker struct {
	mu       sync.Mutex
	state    PlayerSnapshot
	stateAt  time.Time
	commands []PlayerCommand
	nextID   int64
	changed  chan struct{}
}

func NewPlayerBroker() *PlayerBroker {
	return &PlayerBroker{changed: make(chan struct{})}
}

func (b *PlayerBroker) notifyLocked() {
	close(b.changed)
	b.changed = make(chan struct{})
}

func (b *PlayerBroker) connectedLocked(now time.Time) bool {
	return !b.stateAt.IsZero() && now.Sub(b.stateAt) <= playerConnectedWindow
}

// Available reports whether the desktop app is currently reporting state.
func (b *PlayerBroker) Available() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.connectedLocked(time.Now())
}

// Snapshot returns the last reported state with the computed availability.
func (b *PlayerBroker) Snapshot() PlayerSnapshot {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := time.Now()
	out := b.state
	out.Available = b.connectedLocked(now)
	if !b.stateAt.IsZero() {
		out.UpdatedAt = b.stateAt.UTC().Format(time.RFC3339)
	}
	out.ClientID = ""
	return out
}

// UpdateState records a report from the app. A report carrying a new client id
// means the app restarted, so pending commands from the previous window are
// discarded instead of being replayed.
func (b *PlayerBroker) UpdateState(next PlayerSnapshot) PlayerSnapshot {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := time.Now()
	if next.ClientID != "" && next.ClientID != b.state.ClientID {
		b.commands = nil
	}
	b.state = next
	b.state.Position = maxFloat(next.Position, 0)
	b.state.Duration = maxFloat(next.Duration, 0)
	b.state.Volume = clampFloat(next.Volume, 0, 1)
	if b.state.Song != nil && b.state.Song.Source == "" && b.state.Song.Name == "" {
		b.state.Song = nil
	}
	b.state.ClientID = next.ClientID
	b.stateAt = now

	out := b.state
	out.Available = true
	out.UpdatedAt = now.UTC().Format(time.RFC3339)
	out.ClientID = ""
	return out
}

// Disconnect clears the state when the app exits. clientID guards against an
// old window clearing the state of a newer one.
func (b *PlayerBroker) Disconnect(clientID string) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if clientID != "" && b.state.ClientID != "" && clientID != b.state.ClientID {
		return
	}
	b.state = PlayerSnapshot{}
	b.stateAt = time.Time{}
	b.commands = nil
}

var (
	errPlayerNotConnected = errors.New("desktop app is not connected; open Soundisle and try again")
	errPlayerIdle         = errors.New("nothing is loaded in the desktop player; pick a song first")
)

// Enqueue validates and queues one transport command.
func (b *PlayerBroker) Enqueue(action string, position, volume float64) (PlayerCommand, error) {
	action = strings.ToLower(strings.TrimSpace(action))
	switch action {
	case "play", "pause", "toggle", "next", "previous", "stop":
	case "seek":
		if position < 0 {
			return PlayerCommand{}, errors.New("seek position must be zero or greater")
		}
	case "volume":
		if volume < 0 || volume > 1 {
			return PlayerCommand{}, errors.New("volume must be between 0 and 1")
		}
	default:
		return PlayerCommand{}, fmt.Errorf("unknown player action %q", action)
	}

	b.mu.Lock()
	defer b.mu.Unlock()
	if !b.connectedLocked(time.Now()) {
		return PlayerCommand{}, errPlayerNotConnected
	}
	if b.state.Song == nil && action != "stop" && action != "volume" {
		return PlayerCommand{}, errPlayerIdle
	}
	b.pruneLocked(time.Now())
	b.nextID++
	command := PlayerCommand{
		ID:        b.nextID,
		Action:    action,
		Position:  position,
		Volume:    volume,
		CreatedAt: time.Now().UTC().Format(time.RFC3339),
	}
	b.commands = append(b.commands, command)
	b.notifyLocked()
	return command, nil
}

// EnqueueQueue validates and queues a single-position queue edit. Batch edits
// use EnqueueEdit.
func (b *PlayerBroker) EnqueueQueue(action string, songs []model.Song, index int, loop string) (PlayerCommand, error) {
	return b.EnqueueEdit(QueueEdit{Action: action, Songs: songs, Index: index, Loop: loop})
}

// QueueEdit is one queue mutation. Indices carries a batch of positions for
// queue_remove so removing several entries stays one atomic state change, and
// queue_set replaces one entry in place.
type QueueEdit struct {
	Action  string
	Songs   []model.Song
	Index   int
	Indices []int
	Loop    string
}

// EnqueueEdit validates and queues a queue-editing command. Unlike transport
// actions, replacing or appending to the queue must work even when the app is
// idle (no current song), so the idle check is skipped here.
func (b *PlayerBroker) EnqueueEdit(edit QueueEdit) (PlayerCommand, error) {
	action := strings.ToLower(strings.TrimSpace(edit.Action))
	songs := edit.Songs
	index := edit.Index
	indices := edit.Indices
	loop := strings.ToLower(strings.TrimSpace(edit.Loop))
	if loop != "" && loop != "none" && loop != "playlist" && loop != "track" {
		return PlayerCommand{}, fmt.Errorf("loop must be none, playlist or track")
	}
	for _, song := range songs {
		if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
			return PlayerCommand{}, errors.New("each song needs id and source")
		}
	}
	needsSongs := func() error {
		if len(songs) == 0 {
			return errors.New("songs is required")
		}
		return nil
	}
	switch action {
	case "queue_replace":
		if len(songs) == 0 {
			// An empty list clears the queue; there is no start position.
			index = -1
			break
		}
		if index < 0 {
			return PlayerCommand{}, errors.New("startIndex must be zero or greater")
		}
		if index >= len(songs) {
			return PlayerCommand{}, fmt.Errorf("startIndex %d is out of range for %d songs", index, len(songs))
		}
	case "queue_append":
		if err := needsSongs(); err != nil {
			return PlayerCommand{}, err
		}
	case "queue_insert":
		if err := needsSongs(); err != nil {
			return PlayerCommand{}, err
		}
		// -1 means "right after the current track"; the app resolves it.
		if index < 0 {
			index = -1
		}
	case "queue_set":
		if len(songs) != 1 {
			return PlayerCommand{}, errors.New("queue_set needs exactly one song")
		}
		if index < 0 {
			return PlayerCommand{}, errors.New("index must be zero or greater")
		}
	case "queue_remove":
		if len(indices) == 0 && index < 0 {
			return PlayerCommand{}, errors.New("index must be zero or greater")
		}
		for _, at := range indices {
			if at < 0 {
				return PlayerCommand{}, errors.New("index must be zero or greater")
			}
		}
	case "queue_jump":
		if index < 0 {
			return PlayerCommand{}, errors.New("index must be zero or greater")
		}
	case "next", "previous":
	default:
		return PlayerCommand{}, fmt.Errorf("unknown queue action %q", action)
	}

	b.mu.Lock()
	defer b.mu.Unlock()
	if !b.connectedLocked(time.Now()) {
		return PlayerCommand{}, errPlayerNotConnected
	}
	known := len(b.state.Queue)
	switch action {
	case "queue_remove", "queue_jump":
		if known > 0 && index >= known {
			return PlayerCommand{}, fmt.Errorf("index %d is out of range (queue has %d songs)", index, known)
		}
		for _, at := range indices {
			if known > 0 && at >= known {
				return PlayerCommand{}, fmt.Errorf("index %d is out of range (queue has %d songs)", at, known)
			}
		}
	case "queue_set":
		if known == 0 && b.state.QueueLength == 0 {
			return PlayerCommand{}, errors.New("queue is empty; add songs before replacing an entry")
		}
		if known > 0 && index >= known {
			return PlayerCommand{}, fmt.Errorf("index %d is out of range (queue has %d songs)", index, known)
		}
	}
	b.pruneLocked(time.Now())
	b.nextID++
	command := PlayerCommand{
		ID:        b.nextID,
		Action:    action,
		Songs:     songs,
		Indices:   append([]int(nil), indices...),
		Loop:      loop,
		CreatedAt: time.Now().UTC().Format(time.RFC3339),
	}
	// Index 0 is a valid queue position, so it must survive JSON encoding;
	// `omitempty` on an int used to drop it and the app ignored the command.
	if action != "next" && action != "previous" && len(command.Indices) == 0 {
		position := index
		command.Index = &position
	}
	b.commands = append(b.commands, command)
	b.notifyLocked()
	return command, nil
}

// Wait returns commands newer than since, blocking up to timeout for the next
// one. The returned cursor is the latest command id issued so far.
func (b *PlayerBroker) Wait(ctx context.Context, since int64, timeout time.Duration) ([]PlayerCommand, int64) {
	if timeout < 0 {
		timeout = 0
	}
	if timeout > playerMaxWait {
		timeout = playerMaxWait
	}
	deadline := time.Now().Add(timeout)
	for {
		b.mu.Lock()
		now := time.Now()
		b.pruneLocked(now)
		cursor := b.nextID
		pending := make([]PlayerCommand, 0, len(b.commands))
		for _, command := range b.commands {
			if command.ID > since {
				pending = append(pending, command)
			}
		}
		if len(pending) > 0 || timeout == 0 {
			b.mu.Unlock()
			return pending, cursor
		}
		changed := b.changed
		b.mu.Unlock()

		remaining := time.Until(deadline)
		if remaining <= 0 {
			b.mu.Lock()
			cursor = b.nextID
			b.mu.Unlock()
			return nil, cursor
		}
		timer := time.NewTimer(remaining)
		select {
		case <-changed:
			timer.Stop()
		case <-timer.C:
			timer.Stop()
		case <-ctx.Done():
			timer.Stop()
			b.mu.Lock()
			cursor = b.nextID
			b.mu.Unlock()
			return nil, cursor
		}
	}
}

func (b *PlayerBroker) pruneLocked(now time.Time) {
	cutoff := now.Add(-playerCommandTTL)
	keepFrom := 0
	for keepFrom < len(b.commands) {
		created, err := time.Parse(time.RFC3339, b.commands[keepFrom].CreatedAt)
		if err == nil && created.After(cutoff) {
			break
		}
		keepFrom++
	}
	if keepFrom > 0 {
		b.commands = append([]PlayerCommand(nil), b.commands[keepFrom:]...)
	}
}

// EnqueueShuffle turns shuffle on or off. It is separate from EnqueueQueue so
// the command carries an explicit boolean instead of overloading loop/index.
func (b *PlayerBroker) EnqueueShuffle(enabled bool) (PlayerCommand, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if !b.connectedLocked(time.Now()) {
		return PlayerCommand{}, errPlayerNotConnected
	}
	b.pruneLocked(time.Now())
	b.nextID++
	command := PlayerCommand{
		ID:        b.nextID,
		Action:    "queue_shuffle",
		Shuffle:   &enabled,
		CreatedAt: time.Now().UTC().Format(time.RFC3339),
	}
	b.commands = append(b.commands, command)
	b.notifyLocked()
	return command, nil
}

func (s *Service) handlePlayerState(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, http.StatusOK, s.Player.Snapshot())
	case http.MethodPut:
		// In headless mode the core owns audio, so a second player reporting
		// state would replace the queue behind the engine's back.
		if s.Headless {
			writeError(w, http.StatusConflict, "core is running headless; start it without --headless to use the desktop app")
			return
		}
		var state PlayerSnapshot
		if err := decodeJSON(r, &state); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		s.ApplyPlayerState(state)
		writeJSON(w, http.StatusOK, s.Player.Snapshot())
	case http.MethodDelete:
		s.Player.Disconnect(r.URL.Query().Get("clientId"))
		s.History.FinishPlayback(time.Now())
		s.Events.Publish("playback.changed", map[string]any{"player": s.Player.Snapshot()})
		writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

// ApplyPlayerState records a report from whatever owns audio: the desktop app
// or the headless engine. Keeping the bookkeeping here means history and
// playback.changed behave the same in both modes.
func (s *Service) ApplyPlayerState(state PlayerSnapshot) PlayerSnapshot {
	prev := s.Player.Snapshot()
	out := s.Player.UpdateState(state)
	// Fold every report into the listening ledger: a different playing song
	// starts a new entry, periodic reports accumulate audible seconds, and
	// pauses/stops preserve completion/skip metadata for agents and the UI.
	s.History.TrackPlayback(state.Song, state.Playing, state.Position, state.Duration, time.Now())
	if playbackChanged(prev, out) {
		s.Events.Publish("playback.changed", map[string]any{"player": out})
	}
	return out
}

func (s *Service) handlePlayerCommands(w http.ResponseWriter, r *http.Request) {
	switch r.Method {
	case http.MethodGet:
		query := r.URL.Query()
		since, _ := strconv.ParseInt(query.Get("since"), 10, 64)
		seconds, _ := strconv.Atoi(query.Get("timeout"))
		commands, cursor := s.Player.Wait(r.Context(), since, time.Duration(seconds)*time.Second)
		if commands == nil {
			commands = []PlayerCommand{}
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"commands":  commands,
			"cursor":    cursor,
			"available": s.Player.Available(),
		})
	case http.MethodPost:
		var payload struct {
			Action   string       `json:"action"`
			Position float64      `json:"position"`
			Volume   float64      `json:"volume"`
			Songs    []model.Song `json:"songs"`
			Index    int          `json:"index"`
			Indices  []int        `json:"indices"`
			Loop     string       `json:"loop"`
			Shuffle  *bool        `json:"shuffle"`
		}
		if err := decodeJSON(r, &payload); err != nil {
			writeError(w, http.StatusBadRequest, err.Error())
			return
		}
		var command PlayerCommand
		var err error
		switch {
		case strings.EqualFold(strings.TrimSpace(payload.Action), "queue_shuffle"):
			if payload.Shuffle == nil {
				writeError(w, http.StatusBadRequest, "shuffle is required")
				return
			}
			command, err = s.Player.EnqueueShuffle(*payload.Shuffle)
		case strings.HasPrefix(strings.ToLower(strings.TrimSpace(payload.Action)), "queue_"):
			command, err = s.Player.EnqueueEdit(QueueEdit{
				Action:  payload.Action,
				Songs:   payload.Songs,
				Index:   payload.Index,
				Indices: payload.Indices,
				Loop:    payload.Loop,
			})
		default:
			command, err = s.Player.Enqueue(payload.Action, payload.Position, payload.Volume)
		}
		if err != nil {
			writePlayerError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, command)
	default:
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
	}
}

// handleQueue exposes the desktop app's playback queue. Reads come from the
// last snapshot; writes are brokered as commands, exactly like transport
// actions, because the app owns the actual queue and audio.
func (s *Service) handleQueue(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		writeError(w, http.StatusMethodNotAllowed, "method not allowed")
		return
	}
	snapshot := s.Player.Snapshot()
	queue := snapshot.Queue
	if queue == nil {
		queue = []model.Song{}
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"available":     snapshot.Available,
		"playing":       snapshot.Playing,
		"index":         snapshot.Index,
		"loop":          snapshot.Loop,
		"shuffle":       snapshot.Shuffle,
		"queueLength":   len(queue),
		"queue":         queue,
		"song":          snapshot.Song,
		"lastCommandId": snapshot.LastCommandID,
	})
}

func (s *Service) handleQueueReplace(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Songs      []model.Song `json:"songs"`
		StartIndex int          `json:"startIndex"`
		Loop       string       `json:"loop"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.enqueueQueue(w, "queue_replace", payload.Songs, payload.StartIndex, payload.Loop)
}

func (s *Service) handleQueueAppend(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Songs []model.Song `json:"songs"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	s.enqueueQueue(w, "queue_append", payload.Songs, 0, "")
}

func (s *Service) handleQueueInsert(w http.ResponseWriter, r *http.Request) {
	var payload struct {
		Songs []model.Song `json:"songs"`
		Index *int         `json:"index"`
	}
	if err := decodeJSON(r, &payload); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	index := -1
	if payload.Index != nil {
		index = *payload.Index
	}
	s.enqueueQueue(w, "queue_insert", payload.Songs, index, "")
}

func (s *Service) handleQueueRemove(w http.ResponseWriter, r *http.Request) {
	index, err := strconv.Atoi(r.PathValue("index"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "index must be an integer")
		return
	}
	s.enqueueQueue(w, "queue_remove", nil, index, "")
}

func (s *Service) handleQueueJump(w http.ResponseWriter, r *http.Request) {
	index, err := strconv.Atoi(r.PathValue("index"))
	if err != nil {
		writeError(w, http.StatusBadRequest, "index must be an integer")
		return
	}
	s.enqueueQueue(w, "queue_jump", nil, index, "")
}

func (s *Service) handleQueueStep(w http.ResponseWriter, r *http.Request) {
	action := r.PathValue("action")
	switch action {
	case "next", "previous":
	default:
		writeError(w, http.StatusNotFound, "unknown queue action")
		return
	}
	command, err := s.Player.Enqueue(action, 0, 0)
	if err != nil {
		writePlayerError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, command)
}

func (s *Service) enqueueQueue(w http.ResponseWriter, action string, songs []model.Song, index int, loop string) {
	command, err := s.Player.EnqueueQueue(action, songs, index, loop)
	if err != nil {
		writePlayerError(w, err)
		return
	}
	writeJSON(w, http.StatusOK, command)
}

func writePlayerError(w http.ResponseWriter, err error) {
	status := http.StatusBadRequest
	if errors.Is(err, errPlayerNotConnected) || errors.Is(err, errPlayerIdle) {
		status = http.StatusConflict
	}
	writeError(w, status, err.Error())
}

func maxFloat(a, b float64) float64 {
	if a > b {
		return a
	}
	return b
}

func clampFloat(value, low, high float64) float64 {
	if value < low {
		return low
	}
	if value > high {
		return high
	}
	return value
}
