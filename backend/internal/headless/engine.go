// Package headless plays music inside the core itself, for machines that have
// no desktop session to host the Flutter UI. It consumes the same PlayerBroker
// commands the desktop app polls, so CLI, MCP and HTTP clients keep working
// unchanged: the only difference is who produces the audio.
package headless

import (
	"context"
	"math/rand"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/guohuiyuan/music-lib/model"

	"github.com/interset-wq/soundisle/backend/internal/api"
)

const (
	defaultVolume = 0.8
	// How often the engine reports state. The broker drops commands and marks
	// the player unavailable when reports stop for 15s, so this doubles as the
	// heartbeat that keeps CLI/MCP control alive.
	reportInterval = time.Second
	// Same as the app: "previous" restarts the current track unless playback
	// just started.
	previousRestartWindow = 4.0
)

// Resolver turns song metadata into a local file the decoder can seek in.
type Resolver interface {
	PlaybackFile(ctx context.Context, song model.Song) (path string, temp bool, err error)
}

// audioBackend is the sound output the engine drives. It is an interface so
// the queue rules can be tested without a sound card.
type audioBackend interface {
	Open(path string, startSeconds float64, onEnd func()) error
	Play()
	Pause()
	Seek(seconds float64) error
	Position() float64
	Duration() float64
	SetVolume(volume float64)
	Stop()
}

// Engine owns the queue and the audio device when the core runs headless.
type Engine struct {
	broker   *api.PlayerBroker
	resolver Resolver
	audio    audioBackend
	onState  func(api.PlayerSnapshot)

	// dispatch runs a track load in the background. Tests replace it with an
	// inline call so queue transitions can be asserted synchronously.
	dispatch func(func())
	random   *rand.Rand
	loadMu   sync.Mutex
	// pending holds loads queued while the state lock was held. They must run
	// after unlocking: an inline test dispatch would otherwise re-enter e.mu.
	pendingMu sync.Mutex
	pending   []func()

	mu       sync.Mutex
	queue    []model.Song
	index    int
	loop     string
	shuffle  bool
	original []model.Song
	volume   float64
	playing  bool
	loading  bool
	position float64
	duration float64
	lastErr  string
	gen      int
	temps    []string
}

// New wires an engine. onState receives every report; the caller usually points
// it at api.Service.ApplyPlayerState so history and events stay in one place.
func New(broker *api.PlayerBroker, resolver Resolver, audio audioBackend, onState func(api.PlayerSnapshot)) *Engine {
	if onState == nil {
		onState = func(api.PlayerSnapshot) {}
	}
	return &Engine{
		broker:   broker,
		resolver: resolver,
		audio:    audio,
		onState:  onState,
		dispatch: func(run func()) { go run() },
		random:   rand.New(rand.NewSource(time.Now().UnixNano())),
		index:    -1,
		loop:     "none",
		volume:   defaultVolume,
	}
}

// Run polls the broker for commands and reports playback state until ctx ends
// or the process exits.
func (e *Engine) Run(ctx context.Context) {
	e.audio.SetVolume(e.volume)
	e.report(0)
	var cursor int64
	for {
		commands, next := e.broker.Wait(ctx, cursor, reportInterval)
		cursor = next
		for _, command := range commands {
			e.apply(command)
		}
		if ctx.Err() != nil {
			e.stop()
			return
		}
		e.report(cursor)
	}
}

func (e *Engine) report(cursor int64) {
	// Read the device outside the lock: Position/Duration take the speaker lock
	// and the audio callback must never wait on engine state.
	position := e.audio.Position()
	duration := e.audio.Duration()

	e.mu.Lock()
	if !e.loading {
		e.position = position
		e.duration = duration
	}
	snapshot := api.PlayerSnapshot{
		Playing:       e.playing,
		Loading:       e.loading,
		Position:      e.position,
		Duration:      e.duration,
		Volume:        e.volume,
		QueueLength:   len(e.queue),
		Index:         e.index,
		Loop:          e.loop,
		Shuffle:       e.shuffle,
		Queue:         append([]model.Song(nil), e.queue...),
		ClientID:      "headless",
		LastCommandID: cursor,
		Error:         e.lastErr,
	}
	if e.index >= 0 && e.index < len(e.queue) {
		song := e.queue[e.index]
		snapshot.Song = &song
	}
	e.mu.Unlock()
	e.onState(snapshot)
}

func (e *Engine) apply(command api.PlayerCommand) {
	switch command.Action {
	case "play", "pause", "toggle", "stop", "next", "previous", "seek", "volume":
		e.applyTransport(command)
	case "queue_replace", "queue_append", "queue_insert", "queue_set",
		"queue_remove", "queue_jump", "queue_shuffle":
		e.applyQueue(command)
	}
}

func (e *Engine) applyTransport(command api.PlayerCommand) {
	switch command.Action {
	case "play":
		e.mu.Lock()
		resume := e.index >= 0 && !e.playing && !e.loading
		e.mu.Unlock()
		if !resume {
			return
		}
		e.audio.Play()
		e.mu.Lock()
		e.playing = true
		e.mu.Unlock()
	case "pause":
		e.audio.Pause()
		e.mu.Lock()
		e.playing = false
		e.mu.Unlock()
	case "toggle":
		e.mu.Lock()
		playing := e.playing
		hasSong := e.index >= 0
		e.mu.Unlock()
		if !hasSong {
			return
		}
		if playing {
			e.applyTransport(api.PlayerCommand{Action: "pause"})
		} else {
			e.applyTransport(api.PlayerCommand{Action: "play"})
		}
	case "stop":
		e.stop()
	case "next":
		e.step(1)
	case "previous":
		e.step(-1)
	case "seek":
		e.seek(command.Position)
	case "volume":
		e.setVolume(command.Volume)
	}
}

func (e *Engine) applyQueue(command api.PlayerCommand) {
	defer e.runPending()
	switch command.Action {
	case "queue_replace":
		if loop := normalizeLoop(command.Loop); loop != "" {
			e.mu.Lock()
			e.loop = loop
			e.mu.Unlock()
		}
		songs := validSongs(command.Songs)
		if len(songs) == 0 {
			e.stop()
			return
		}
		start := 0
		if command.Index != nil {
			start = *command.Index
		}
		if start < 0 {
			start = 0
		}
		if start >= len(songs) {
			start = len(songs) - 1
		}
		e.mu.Lock()
		e.queue = songs
		e.original = nil
		e.index = start
		e.startLoadLocked(songs[start], 0)
		e.mu.Unlock()
	case "queue_append":
		songs := validSongs(command.Songs)
		if len(songs) == 0 {
			return
		}
		e.mu.Lock()
		e.queue = append(e.queue, songs...)
		e.mu.Unlock()
	case "queue_insert":
		songs := validSongs(command.Songs)
		if len(songs) == 0 {
			return
		}
		at := -1
		if command.Index != nil {
			at = *command.Index
		}
		e.insert(songs, at)
	case "queue_set":
		songs := validSongs(command.Songs)
		if len(songs) != 1 || command.Index == nil {
			return
		}
		e.mu.Lock()
		at := *command.Index
		if at < 0 || at >= len(e.queue) {
			e.mu.Unlock()
			return
		}
		e.queue[at] = songs[0]
		current := at == e.index
		var song model.Song
		if current {
			song = songs[0]
			e.startLoadLocked(song, 0)
		}
		e.mu.Unlock()
	case "queue_remove":
		e.remove(command.Indices, command.Index)
	case "queue_jump":
		if command.Index == nil {
			return
		}
		e.mu.Lock()
		at := *command.Index
		if at < 0 || at >= len(e.queue) {
			e.mu.Unlock()
			return
		}
		e.index = at
		e.startLoadLocked(e.queue[at], 0)
		e.mu.Unlock()
	case "queue_shuffle":
		if command.Shuffle == nil {
			return
		}
		e.setShuffle(*command.Shuffle)
	}
}

func (e *Engine) insert(songs []model.Song, at int) {
	e.mu.Lock()
	defer e.mu.Unlock()
	position := 0
	switch {
	case at >= 0:
		position = at
	case e.index >= 0:
		position = e.index + 1
	}
	if position > len(e.queue) {
		position = len(e.queue)
	}
	merged := make([]model.Song, 0, len(e.queue)+len(songs))
	merged = append(merged, e.queue[:position]...)
	merged = append(merged, songs...)
	merged = append(merged, e.queue[position:]...)
	e.queue = merged
	if e.index >= position {
		e.index += len(songs)
	}
}

// remove mirrors the app: indices win over a single index, removing the
// current track starts the next one, and an empty queue ends playback.
func (e *Engine) remove(indices []int, index *int) {
	defer e.runPending()
	e.mu.Lock()
	if len(e.queue) == 0 {
		e.mu.Unlock()
		return
	}
	targets := append([]int(nil), indices...)
	if len(targets) == 0 && index != nil {
		targets = []int{*index}
	}
	unique := make(map[int]bool, len(targets))
	clean := make([]int, 0, len(targets))
	for _, at := range targets {
		if at < 0 || at >= len(e.queue) || unique[at] {
			continue
		}
		unique[at] = true
		clean = append(clean, at)
	}
	if len(clean) == 0 {
		e.mu.Unlock()
		return
	}
	removingCurrent := unique[e.index]
	removedBefore := 0
	for at := range unique {
		if at < e.index {
			removedBefore++
		}
	}
	keep := make([]model.Song, 0, len(e.queue)-len(clean))
	for at, song := range e.queue {
		if unique[at] {
			continue
		}
		keep = append(keep, song)
	}
	e.queue = keep
	if len(keep) == 0 {
		if removingCurrent {
			e.mu.Unlock()
			e.stop()
			return
		}
		e.index = -1
		e.mu.Unlock()
		return
	}
	if removingCurrent {
		if e.index >= len(keep) {
			e.index = len(keep) - 1
		}
		e.startLoadLocked(keep[e.index], 0)
	} else if e.index >= 0 {
		e.index -= removedBefore
	}
	e.mu.Unlock()
}

func (e *Engine) step(direction int) {
	defer e.runPending()
	e.mu.Lock()
	if len(e.queue) == 0 {
		e.mu.Unlock()
		return
	}
	if e.index < 0 {
		e.index = 0
	}
	if direction < 0 && e.position > previousRestartWindow {
		e.mu.Unlock()
		e.seek(0)
		return
	}
	if direction > 0 {
		e.index = (e.index + 1) % len(e.queue)
	} else {
		e.index = (e.index - 1 + len(e.queue)) % len(e.queue)
	}
	song := e.queue[e.index]
	e.startLoadLocked(song, 0)
	e.mu.Unlock()
}

func (e *Engine) seek(seconds float64) {
	e.mu.Lock()
	if e.index < 0 {
		e.mu.Unlock()
		return
	}
	if seconds < 0 {
		seconds = 0
	}
	if e.duration > 0 && seconds > e.duration {
		seconds = e.duration
	}
	e.position = seconds
	e.mu.Unlock()
	_ = e.audio.Seek(seconds)
}

func (e *Engine) setVolume(volume float64) {
	if volume < 0 {
		volume = 0
	}
	if volume > 1 {
		volume = 1
	}
	e.mu.Lock()
	e.volume = volume
	e.mu.Unlock()
	e.audio.SetVolume(volume)
}

func (e *Engine) setShuffle(enabled bool) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.shuffle == enabled {
		return
	}
	e.shuffle = enabled
	if enabled {
		if len(e.queue) > 1 {
			e.original = append([]model.Song(nil), e.queue...)
			at := e.index
			if at < 0 {
				at = 0
			}
			rest := make([]model.Song, 0, len(e.queue)-1)
			rest = append(rest, e.queue[:at]...)
			rest = append(rest, e.queue[at+1:]...)
			e.random.Shuffle(len(rest), func(i, j int) {
				rest[i], rest[j] = rest[j], rest[i]
			})
			e.queue = append([]model.Song{e.queue[at]}, rest...)
			e.index = 0
		}
		e.loop = "playlist"
		return
	}
	e.restoreOrderLocked()
	// The app maps "shuffle off" to repeat-all, not sequential.
	e.loop = "playlist"
}

// restoreOrderLocked puts the queue back into its pre-shuffle order while
// keeping the current song playing. Songs added while shuffle was on stay last.
func (e *Engine) restoreOrderLocked() {
	original := e.original
	e.original = nil
	if len(original) == 0 {
		return
	}
	currentKey := ""
	if e.index >= 0 && e.index < len(e.queue) {
		currentKey = songKey(e.queue[e.index])
	}
	remaining := append([]model.Song(nil), e.queue...)
	restored := make([]model.Song, 0, len(remaining))
	for _, song := range original {
		for at, other := range remaining {
			if songKey(other) == songKey(song) {
				restored = append(restored, other)
				remaining = append(remaining[:at], remaining[at+1:]...)
				break
			}
		}
	}
	restored = append(restored, remaining...)
	e.queue = restored
	if currentKey != "" {
		for at, song := range restored {
			if songKey(song) == currentKey {
				e.index = at
				break
			}
		}
	}
}

// startLoadLocked bumps the generation, marks the engine busy and queues an
// asynchronous resolve+decode. Callers must hold e.mu and call runPending once
// they release it.
func (e *Engine) startLoadLocked(song model.Song, startSeconds float64) {
	e.gen++
	gen := e.gen
	e.loading = true
	e.playing = true
	e.position = startSeconds
	e.lastErr = ""
	e.pending = append(e.pending, func() { e.load(gen, song, startSeconds) })
}

// runPending hands the queued loads to dispatch. It must be called without the
// state lock held.
func (e *Engine) runPending() {
	e.pendingMu.Lock()
	e.mu.Lock()
	runs := e.pending
	e.pending = nil
	e.mu.Unlock()
	for _, run := range runs {
		e.dispatch(run)
	}
	e.pendingMu.Unlock()
}

func (e *Engine) load(gen int, song model.Song, startSeconds float64) {
	// One load at a time keeps a slow, stale resolve from replacing the track a
	// newer command already selected.
	e.loadMu.Lock()
	defer e.loadMu.Unlock()

	e.mu.Lock()
	if gen != e.gen {
		e.mu.Unlock()
		return
	}
	wantPlaying := e.playing
	e.mu.Unlock()

	path, temp, err := e.resolver.PlaybackFile(context.Background(), song)
	if err != nil {
		e.fail(gen, err)
		return
	}

	e.mu.Lock()
	if gen != e.gen {
		e.mu.Unlock()
		if temp {
			_ = os.Remove(path)
		}
		return
	}
	previous := e.temps
	e.temps = nil
	if temp {
		e.temps = []string{path}
	}
	e.mu.Unlock()

	if err := e.audio.Open(path, startSeconds, func() { e.trackEnded(gen) }); err != nil {
		if temp {
			_ = os.Remove(path)
		}
		e.fail(gen, err)
		return
	}
	duration := e.audio.Duration()
	if wantPlaying {
		e.audio.Play()
	} else {
		e.audio.Pause()
	}

	e.mu.Lock()
	if gen == e.gen {
		e.loading = false
		e.duration = duration
	}
	e.mu.Unlock()

	// The decoder holds the previous file open until Open switches streams, so
	// temp files can only be removed now. On Windows an open file cannot be
	// deleted at all.
	for _, old := range previous {
		_ = os.Remove(old)
	}
}

func (e *Engine) fail(gen int, err error) {
	e.mu.Lock()
	if gen != e.gen {
		e.mu.Unlock()
		return
	}
	e.loading = false
	e.playing = false
	e.lastErr = err.Error()
	e.mu.Unlock()
	e.audio.Stop()
}

// trackEnded applies the app's end-of-track rules: replay for repeat-one, stop
// at the end of the queue when repeating is off, otherwise advance (wrapping).
func (e *Engine) trackEnded(gen int) {
	defer e.runPending()
	e.mu.Lock()
	if gen != e.gen || len(e.queue) == 0 {
		e.mu.Unlock()
		return
	}
	hasNext := e.index+1 < len(e.queue)
	switch endAction(e.loop, hasNext) {
	case endReplay:
		e.position = 0
		e.mu.Unlock()
		_ = e.audio.Seek(0)
		e.audio.Play()
		e.mu.Lock()
		e.playing = true
		e.mu.Unlock()
	case endPause:
		e.position = 0
		e.playing = false
		e.mu.Unlock()
		_ = e.audio.Seek(0)
	case endAdvance:
		if hasNext {
			e.index++
		} else {
			e.index = 0
		}
		song := e.queue[e.index]
		e.startLoadLocked(song, 0)
		e.mu.Unlock()
	}
}

func (e *Engine) stop() {
	e.mu.Lock()
	e.gen++
	e.audio.Stop()
	temps := e.temps
	e.temps = nil
	e.queue = nil
	e.original = nil
	e.index = -1
	e.shuffle = false
	e.loop = "none"
	e.playing = false
	e.loading = false
	e.position = 0
	e.duration = 0
	e.lastErr = ""
	e.mu.Unlock()
	for _, path := range temps {
		_ = os.Remove(path)
	}
}

const (
	endPause = iota
	endReplay
	endAdvance
)

func endAction(loop string, hasNext bool) int {
	if loop == "track" {
		return endReplay
	}
	if !hasNext && loop != "playlist" {
		return endPause
	}
	return endAdvance
}

func normalizeLoop(value string) string {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "none", "playlist", "track":
		return strings.ToLower(strings.TrimSpace(value))
	default:
		return ""
	}
}

func validSongs(songs []model.Song) []model.Song {
	out := make([]model.Song, 0, len(songs))
	for _, song := range songs {
		if strings.TrimSpace(song.ID) == "" {
			continue
		}
		out = append(out, song)
	}
	return out
}

func songKey(song model.Song) string {
	return song.Source + "\x00" + song.ID
}
