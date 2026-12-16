package headless

import (
	"context"
	"errors"
	"testing"

	"github.com/guohuiyuan/music-lib/model"

	"github.com/interset-wq/soundisle/backend/internal/api"
)

type fakeResolver struct {
	songs []model.Song
	err   error
	calls int
}

func (f *fakeResolver) PlaybackFile(_ context.Context, song model.Song) (string, bool, error) {
	f.calls++
	if f.err != nil {
		return "", false, f.err
	}
	return song.ID + ".mp3", false, nil
}

type fakeAudio struct {
	opened   []string
	openErr  error
	seeks    []float64
	position float64
	duration float64
	volume   float64
	playing  bool
	plays    int
	pauses   int
	stops    int
	onEnd    func()
}

func (f *fakeAudio) Open(path string, start float64, onEnd func()) error {
	if f.openErr != nil {
		return f.openErr
	}
	f.opened = append(f.opened, path)
	f.position = start
	f.duration = 180
	f.onEnd = onEnd
	return nil
}

func (f *fakeAudio) Play()                    { f.plays++; f.playing = true }
func (f *fakeAudio) Pause()                   { f.pauses++; f.playing = false }
func (f *fakeAudio) SetVolume(volume float64) { f.volume = volume }
func (f *fakeAudio) Position() float64        { return f.position }
func (f *fakeAudio) Duration() float64        { return f.duration }

func (f *fakeAudio) Seek(seconds float64) error {
	f.seeks = append(f.seeks, seconds)
	f.position = seconds
	return nil
}

func (f *fakeAudio) Stop() {
	f.stops++
	f.playing = false
	f.position = 0
	f.duration = 0
}

func newTestEngine(t *testing.T) (*Engine, *fakeAudio, *fakeResolver) {
	t.Helper()
	audio := &fakeAudio{}
	resolver := &fakeResolver{}
	engine := New(api.NewPlayerBroker(), resolver, audio, nil)
	// Loads resolve synchronously so queue transitions are deterministic.
	engine.dispatch = func(run func()) { run() }
	return engine, audio, resolver
}

func songs(ids ...string) []model.Song {
	out := make([]model.Song, 0, len(ids))
	for _, id := range ids {
		out = append(out, model.Song{ID: id, Name: "song " + id, Source: "local"})
	}
	return out
}

func index(value int) *int { return &value }

func TestQueueReplaceStartsAtRequestedIndex(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{
		Action: "queue_replace",
		Songs:  songs("a", "b", "c"),
		Index:  index(1),
		Loop:   "playlist",
	})

	if engine.index != 1 || len(engine.queue) != 3 {
		t.Fatalf("queue=%d index=%d, want 3 and 1", len(engine.queue), engine.index)
	}
	if len(audio.opened) != 1 || audio.opened[0] != "b.mp3" {
		t.Fatalf("opened %v, want [b.mp3]", audio.opened)
	}
	if !engine.playing || engine.loading {
		t.Fatalf("playing=%v loading=%v, want true and false", engine.playing, engine.loading)
	}
	if engine.loop != "playlist" {
		t.Fatalf("loop=%q, want playlist", engine.loop)
	}
	if audio.plays == 0 {
		t.Fatal("expected the load to call Play")
	}
}

func TestQueueReplaceClampsStartIndex(t *testing.T) {
	engine, _, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a", "b"), Index: index(9)})
	if engine.index != 1 {
		t.Fatalf("index=%d, want 1 (clamped)", engine.index)
	}
}

func TestEmptyQueueReplaceStops(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a"), Index: index(0)})
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: nil})

	if len(engine.queue) != 0 || engine.index != -1 {
		t.Fatalf("queue=%v index=%d, want empty and -1", engine.queue, engine.index)
	}
	if engine.playing {
		t.Fatal("playing should be false after the queue was cleared")
	}
	if audio.stops == 0 {
		t.Fatal("expected the audio device to be stopped")
	}
}

func TestNextWrapsAndPreviousRestarts(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a", "b", "c"), Index: index(0)})

	engine.apply(api.PlayerCommand{Action: "next"})
	if engine.index != 1 {
		t.Fatalf("index=%d after next, want 1", engine.index)
	}
	engine.apply(api.PlayerCommand{Action: "next"})
	engine.apply(api.PlayerCommand{Action: "next"})
	if engine.index != 0 {
		t.Fatalf("index=%d after wrapping next, want 0", engine.index)
	}

	// More than four seconds in, "previous" restarts the track.
	engine.seek(10)
	engine.apply(api.PlayerCommand{Action: "previous"})
	if engine.index != 0 {
		t.Fatalf("index=%d, want 0 after restart", engine.index)
	}
	if len(audio.seeks) == 0 || audio.seeks[len(audio.seeks)-1] != 0 {
		t.Fatalf("seeks=%v, want a restart at 0", audio.seeks)
	}

	// Right after a start, it walks back (wrapping to the last track).
	engine.seek(1)
	engine.apply(api.PlayerCommand{Action: "previous"})
	if engine.index != 2 {
		t.Fatalf("index=%d, want 2 after wrapping previous", engine.index)
	}
}

func TestEndOfQueuePausesWithoutRepeat(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{
		Action: "queue_replace",
		Songs:  songs("a", "b"),
		Index:  index(1),
		Loop:   "none",
	})
	audio.onEnd()

	if engine.playing {
		t.Fatal("playback should pause when the queue ends without repeat")
	}
	if engine.index != 1 {
		t.Fatalf("index=%d, want 1", engine.index)
	}
	if len(audio.opened) != 1 {
		t.Fatalf("opened %v, want no extra track", audio.opened)
	}
}

func TestEndOfQueueWrapsWithPlaylistLoop(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{
		Action: "queue_replace",
		Songs:  songs("a", "b"),
		Index:  index(1),
		Loop:   "playlist",
	})
	audio.onEnd()

	if engine.index != 0 {
		t.Fatalf("index=%d, want 0", engine.index)
	}
	if got := audio.opened[len(audio.opened)-1]; got != "a.mp3" {
		t.Fatalf("opened %v, want the first track last", audio.opened)
	}
	if !engine.playing {
		t.Fatal("playback should continue with playlist repeat")
	}
}

func TestEndOfTrackReplaysWithTrackLoop(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{
		Action: "queue_replace",
		Songs:  songs("a", "b"),
		Index:  index(0),
		Loop:   "track",
	})
	audio.onEnd()

	if len(audio.opened) != 1 {
		t.Fatalf("opened %v, want the same track", audio.opened)
	}
	if len(audio.seeks) == 0 || audio.seeks[len(audio.seeks)-1] != 0 {
		t.Fatalf("seeks=%v, want a replay at 0", audio.seeks)
	}
	if !engine.playing {
		t.Fatal("playback should continue when repeating one track")
	}
}

func TestInsertAfterCurrent(t *testing.T) {
	engine, _, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a", "b"), Index: index(0)})
	engine.apply(api.PlayerCommand{
		Action: "queue_insert",
		Songs:  songs("x", "y"),
		Index:  index(-1),
	})

	if len(engine.queue) != 4 {
		t.Fatalf("queue=%v, want 4 entries", engine.queue)
	}
	if engine.queue[1].ID != "x" || engine.queue[2].ID != "y" {
		t.Fatalf("queue=%v, want x,y after the current track", engine.queue)
	}
	if engine.index != 0 {
		t.Fatalf("index=%d, want 0", engine.index)
	}
}

func TestRemoveCurrentAdvances(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a", "b", "c"), Index: index(1)})

	engine.apply(api.PlayerCommand{Action: "queue_remove", Index: index(1)})
	if len(engine.queue) != 2 || engine.index != 1 {
		t.Fatalf("queue=%v index=%d, want 2 entries at 1", engine.queue, engine.index)
	}
	if got := audio.opened[len(audio.opened)-1]; got != "c.mp3" {
		t.Fatalf("opened %v, want c.mp3 last", audio.opened)
	}

	engine.apply(api.PlayerCommand{Action: "queue_remove", Indices: []int{0, 1}})
	if len(engine.queue) != 0 || engine.index != -1 {
		t.Fatalf("queue=%v index=%d, want empty and -1", engine.queue, engine.index)
	}
	if engine.playing {
		t.Fatal("removing the last entry should stop playback")
	}
}

func TestQueueSetOnCurrentRestarts(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a", "b"), Index: index(0)})
	engine.apply(api.PlayerCommand{
		Action: "queue_set",
		Songs:  songs("z"),
		Index:  index(0),
	})

	if engine.queue[0].ID != "z" {
		t.Fatalf("queue=%v, want z first", engine.queue)
	}
	if got := audio.opened[len(audio.opened)-1]; got != "z.mp3" {
		t.Fatalf("opened %v, want z.mp3 last", audio.opened)
	}
}

func TestShuffleKeepsCurrentFirstAndRestoresOrder(t *testing.T) {
	engine, _, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a", "b", "c", "d"), Index: index(2)})

	engine.apply(api.PlayerCommand{Action: "queue_shuffle", Shuffle: boolPtr(true)})
	if !engine.shuffle || engine.loop != "playlist" {
		t.Fatalf("shuffle=%v loop=%q, want true and playlist", engine.shuffle, engine.loop)
	}
	if engine.queue[0].ID != "c" || engine.index != 0 {
		t.Fatalf("queue=%v index=%d, want c first at 0", engine.queue, engine.index)
	}
	if len(engine.queue) != 4 {
		t.Fatalf("queue=%v, want 4 entries", engine.queue)
	}

	engine.apply(api.PlayerCommand{Action: "queue_shuffle", Shuffle: boolPtr(false)})
	order := make([]string, 0, len(engine.queue))
	for _, song := range engine.queue {
		order = append(order, song.ID)
	}
	if want := []string{"a", "b", "c", "d"}; !equalStrings(order, want) {
		t.Fatalf("order=%v, want %v", order, want)
	}
	if engine.queue[engine.index].ID != "c" {
		t.Fatalf("index=%d, want the original current track", engine.index)
	}
}

func TestLoadFailureSurfacesError(t *testing.T) {
	engine, audio, resolver := newTestEngine(t)
	resolver.err = errors.New("平台没有返回播放地址")

	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a"), Index: index(0)})

	if engine.loading {
		t.Fatal("loading should be cleared after a failure")
	}
	if engine.playing {
		t.Fatal("playback should not start after a failure")
	}
	if engine.lastErr == "" {
		t.Fatal("expected the error to be reported")
	}
	if audio.stops == 0 {
		t.Fatal("expected the audio device to be stopped")
	}
}

func TestSnapshotCarriesQueueAndCommandCursor(t *testing.T) {
	engine, _, _ := newTestEngine(t)
	var got api.PlayerSnapshot
	engine.onState = func(snapshot api.PlayerSnapshot) { got = snapshot }

	engine.apply(api.PlayerCommand{
		Action: "queue_replace",
		Songs:  songs("a", "b"),
		Index:  index(1),
		Loop:   "playlist",
	})
	engine.report(7)

	if got.Song == nil || got.Song.ID != "b" {
		t.Fatalf("song=%+v, want b", got.Song)
	}
	if got.QueueLength != 2 || got.Index != 1 || got.Loop != "playlist" {
		t.Fatalf("snapshot=%+v", got)
	}
	if got.LastCommandID != 7 || got.ClientID != "headless" {
		t.Fatalf("cursor=%d client=%q", got.LastCommandID, got.ClientID)
	}
	if got.Volume != defaultVolume {
		t.Fatalf("volume=%v, want %v", got.Volume, defaultVolume)
	}
}

func TestSeekClampsToDuration(t *testing.T) {
	engine, audio, _ := newTestEngine(t)
	engine.apply(api.PlayerCommand{Action: "queue_replace", Songs: songs("a"), Index: index(0)})
	engine.report(1) // refresh duration from the device

	engine.apply(api.PlayerCommand{Action: "seek", Position: 999})
	if engine.position != 180 {
		t.Fatalf("position=%v, want 180", engine.position)
	}
	if len(audio.seeks) == 0 || audio.seeks[len(audio.seeks)-1] != 180 {
		t.Fatalf("seeks=%v, want 180", audio.seeks)
	}
}

func boolPtr(value bool) *bool { return &value }

func equalStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}
