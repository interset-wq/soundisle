package headless

import (
	"errors"
	"math"
	"sync"
	"sync/atomic"
	"time"

	"github.com/gopxl/beep/v2"
	"github.com/gopxl/beep/v2/speaker"
)

const outputSampleRate = beep.SampleRate(44100)

var (
	speakerOnce sync.Once
	speakerErr  error
)

// NewAudioDevice opens the system audio output. beep's speaker is a process
// singleton, so this must only be called once per process.
func NewAudioDevice(dataDir string) (audioBackend, error) {
	speakerOnce.Do(func() {
		speakerErr = speaker.Init(outputSampleRate, outputSampleRate.N(100*time.Millisecond))
	})
	if speakerErr != nil {
		return nil, speakerErr
	}
	device := &beepAudio{dataDir: dataDir}
	device.volume.Store(math.Float64bits(1))
	return device, nil
}

// Unavailable returns a backend that explains why no sound can be produced.
// The core must still start on a machine without a working audio device: search
// and downloads stay useful, and agents read the reason from the player state.
func Unavailable(err error) audioBackend {
	return &silentAudio{cause: err}
}

type silentAudio struct{ cause error }

func (s *silentAudio) Open(string, float64, func()) error { return s.cause }
func (s *silentAudio) Play()                              {}
func (s *silentAudio) Pause()                             {}
func (s *silentAudio) Seek(float64) error                 { return s.cause }
func (s *silentAudio) Position() float64                  { return 0 }
func (s *silentAudio) Duration() float64                  { return 0 }
func (s *silentAudio) SetVolume(float64)                  {}
func (s *silentAudio) Stop()                              {}

// beepAudio is the real device: decoders feed beep's speaker through a gain
// stage so volume changes never restart the track.
type beepAudio struct {
	mu       sync.Mutex
	dataDir  string
	path     string
	onEnd    func()
	source   beep.StreamSeekCloser
	ctrl     *beep.Ctrl
	rate     beep.SampleRate
	duration float64
	position float64
	armed    bool
	playing  bool
	gen      int
	volume   atomic.Uint64
}

func (a *beepAudio) Open(path string, startSeconds float64, onEnd func()) error {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.path = path
	a.onEnd = onEnd
	return a.openLocked(startSeconds, true)
}

func (a *beepAudio) Play() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.playing = true
	if a.path == "" {
		return
	}
	if !a.armed {
		// The previous chain drained (end of track) or was never armed.
		_ = a.openLocked(a.position, false)
		return
	}
	speaker.Lock()
	if a.ctrl != nil {
		a.ctrl.Paused = false
	}
	speaker.Unlock()
}

func (a *beepAudio) Pause() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.playing = false
	if !a.armed {
		return
	}
	speaker.Lock()
	if a.ctrl != nil {
		a.ctrl.Paused = true
	}
	speaker.Unlock()
}

func (a *beepAudio) Seek(seconds float64) error {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.path == "" {
		return errors.New("no track is loaded")
	}
	a.position = seconds
	return a.openLocked(seconds, !a.playing)
}

func (a *beepAudio) Position() float64 {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.source == nil {
		return a.position
	}
	speaker.Lock()
	frames := a.source.Position()
	speaker.Unlock()
	if a.rate > 0 {
		a.position = float64(frames) / float64(a.rate)
	}
	return a.position
}

func (a *beepAudio) Duration() float64 {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.duration
}

func (a *beepAudio) SetVolume(volume float64) {
	a.volume.Store(math.Float64bits(volume))
}

func (a *beepAudio) Stop() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.teardownLocked()
	a.path = ""
	a.onEnd = nil
	a.position = 0
	a.duration = 0
	a.playing = false
}

// openLocked rebuilds the decode chain. Seeking re-opens instead of forwarding a
// Seek because beep's resampler keeps look-ahead state it cannot rewind.
func (a *beepAudio) openLocked(startSeconds float64, paused bool) error {
	a.teardownLocked()
	source, format, err := decodePath(a.path, a.dataDir)
	if err != nil {
		return err
	}
	if format.SampleRate <= 0 {
		_ = source.Close()
		return errors.New("音频文件无法解码")
	}
	length := source.Len()
	if startSeconds > 0 && length > 0 {
		frames := int(startSeconds * float64(format.SampleRate))
		if frames >= length {
			frames = length - 1
		}
		if frames > 0 {
			if err := source.Seek(frames); err != nil {
				_ = source.Close()
				return err
			}
		}
	}
	gain := &gainStreamer{source: source, volume: &a.volume}
	ctrl := &beep.Ctrl{
		Streamer: beep.Resample(4, format.SampleRate, outputSampleRate, gain),
		Paused:   paused,
	}
	a.source = source
	a.ctrl = ctrl
	a.rate = format.SampleRate
	a.duration = 0
	if length > 0 {
		a.duration = float64(length) / float64(format.SampleRate)
	}
	a.position = startSeconds
	a.playing = !paused
	a.armed = true
	a.gen++
	gen := a.gen
	speaker.Play(beep.Seq(ctrl, beep.Callback(func() {
		// The callback runs inside speaker's stream loop, which holds the
		// speaker lock: touching a.mu here would deadlock against a Pause or
		// Position call waiting for that lock. Hand the event to its own
		// goroutine instead.
		go a.ended(gen)
	})))
	return nil
}

func (a *beepAudio) teardownLocked() {
	if a.armed {
		speaker.Clear()
	}
	a.armed = false
	a.gen++
	if a.source != nil {
		_ = a.source.Close()
		a.source = nil
	}
	a.ctrl = nil
}

// ended runs on its own goroutine, handed off by the stream callback, so it can
// take the audio lock and notify the engine without stalling the mixer.
func (a *beepAudio) ended(gen int) {
	a.mu.Lock()
	if gen != a.gen {
		a.mu.Unlock()
		return
	}
	a.armed = false
	a.playing = false
	onEnd := a.onEnd
	a.mu.Unlock()
	if onEnd != nil {
		onEnd()
	}
}

// gainStreamer applies the current volume without touching stream state, so a
// volume command never interrupts playback.
type gainStreamer struct {
	source beep.Streamer
	volume *atomic.Uint64
}

func (g *gainStreamer) Stream(samples [][2]float64) (int, bool) {
	n, ok := g.source.Stream(samples)
	gain := math.Float64frombits(g.volume.Load())
	if gain != 1 {
		for i := 0; i < n; i++ {
			samples[i][0] *= gain
			samples[i][1] *= gain
		}
	}
	return n, ok
}

func (g *gainStreamer) Err() error {
	return g.source.Err()
}
