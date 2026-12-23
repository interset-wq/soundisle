package api

import (
	"bytes"
	"database/sql"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"

	"github.com/hajimehoshi/go-mp3"
	"github.com/jfreymuth/oggvorbis"
	"github.com/mewkiz/flac"
)

// Loudness normalisation: the core measures each local file once (EBU R128 /
// ITU-R BS.1770) and hands the client a gain in dB. Applying the gain to the
// player volume keeps the slider semantics intact and works on every platform,
// unlike an audio-pipeline filter (the bundled libmpv is built without
// `loudnorm`, and mobile engines expose no filter hook at all).
//
// Only attenuation is offered: quiet recordings are left alone rather than
// amplified, which is what listeners expect from "normalise" in this app.

const (
	loudnessRate     = 48000.0
	loudnessBlockLen = 0.4 // 400 ms analysis window
	loudnessHopLen   = 0.1 // 75% overlap between windows
	loudnessAbsGate  = -70.0
	loudnessRelGate  = -10.0
	loudnessPeakCeil = -1.5 // leave headroom so the gain never clips
	loudnessMaxAlbum = 12   // files considered for one album measurement
	loudnessMinGain  = -30.0
)

// LoudnessReport is what clients need: the recommended gain plus the numbers
// behind it, which make agent debugging and unit tests much easier.
type LoudnessReport struct {
	Integrated float64
	Peak       float64
	Gain       float64
}

type loudnessTrack struct {
	Size       int64   `json:"size"`
	Mod        int64   `json:"mod"`
	Integrated float64 `json:"integrated"`
	Peak       float64 `json:"peak"`
}

type loudnessCache struct {
	Version int                      `json:"version"`
	Tracks  map[string]loudnessTrack `json:"tracks"`
}

// LoudnessAnalyzer owns the measurement cache. Decoding is CPU bound, so a
// single mutex serialises work; repeat plays hit the cache and return at once.
type LoudnessAnalyzer struct {
	db *dbHandle

	mu    sync.Mutex
	cache loudnessCache
}

type pendingLoudness struct {
	path  string
	entry loudnessTrack
}

func NewLoudnessAnalyzer(dataDir string) *LoudnessAnalyzer {
	a := &LoudnessAnalyzer{cache: loudnessCache{Version: 1, Tracks: map[string]loudnessTrack{}}}
	if db, err := openDatabase(dataDir); err == nil {
		a.db = db
		a.load()
	}
	return a
}

func (a *LoudnessAnalyzer) load() {
	a.cache = loudnessCache{Version: 1, Tracks: map[string]loudnessTrack{}}
	if a.db == nil {
		return
	}
	_ = a.db.with(func(db *sql.DB) error {
		rows, err := db.Query(`SELECT path, size, mod, integrated, peak FROM loudness`)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var path string
			var entry loudnessTrack
			if err := rows.Scan(&path, &entry.Size, &entry.Mod, &entry.Integrated, &entry.Peak); err != nil {
				return err
			}
			a.cache.Tracks[path] = entry
		}
		return rows.Err()
	})
}

func (a *LoudnessAnalyzer) save(fresh []pendingLoudness) {
	if a.db == nil || len(fresh) == 0 {
		return
	}
	_ = a.db.tx(func(tx *sql.Tx) error {
		for _, item := range fresh {
			if _, err := tx.Exec(
				`INSERT INTO loudness(path, size, mod, integrated, peak) VALUES(?, ?, ?, ?, ?)
				 ON CONFLICT(path) DO UPDATE SET
					size = excluded.size, mod = excluded.mod,
					integrated = excluded.integrated, peak = excluded.peak`,
				item.path, item.entry.Size, item.entry.Mod, item.entry.Integrated, item.entry.Peak,
			); err != nil {
				return err
			}
		}
		return nil
	})
}

// Report returns the gain for one file. `mode` is "track" (default) or
// "album"; album mode uses the average loudness of the folder so dynamics
// inside one album stay intact. The second return value is false when the file
// cannot be measured (unsupported codec, too short, unreadable).
func (a *LoudnessAnalyzer) Report(path, mode string, targetLUFS float64) (LoudnessReport, bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	var fresh []pendingLoudness
	var integrated, peak float64
	if mode == "album" {
		var ok bool
		integrated, peak, fresh, ok = a.albumLocked(filepath.Dir(path))
		if !ok {
			return LoudnessReport{}, false
		}
	} else {
		track, ok := a.trackLocked(path)
		if !ok {
			return LoudnessReport{}, false
		}
		if track.fresh {
			fresh = append(fresh, pendingLoudness{path: path, entry: track.value})
		}
		integrated, peak = track.value.Integrated, track.value.Peak
	}
	if len(fresh) > 0 {
		a.save(fresh)
	}
	return LoudnessReport{
		Integrated: round1(integrated),
		Peak:       round1(peak),
		Gain:       loudnessGain(integrated, peak, targetLUFS),
	}, true
}

// QueueReport returns one gain for a whole play queue. Like album mode it
// keeps the relative dynamics between tracks intact, but the reference is the
// queue the listener actually hears instead of one folder. The count reports
// how many files could be measured.
func (a *LoudnessAnalyzer) QueueReport(paths []string, targetLUFS float64) (LoudnessReport, int, bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	var fresh []pendingLoudness
	var energy float64
	var peak float64
	var count int
	seen := make(map[string]bool, len(paths))
	for _, path := range paths {
		path = strings.TrimSpace(path)
		if path == "" || seen[path] {
			continue
		}
		seen[path] = true
		track, ok := a.trackLocked(path)
		if !ok {
			continue
		}
		energy += math.Pow(10, (track.value.Integrated+0.691)/10)
		if track.value.Peak > peak {
			peak = track.value.Peak
		}
		count++
		if track.fresh {
			fresh = append(fresh, pendingLoudness{path: path, entry: track.value})
		}
	}
	if len(fresh) > 0 {
		a.save(fresh)
	}
	if count == 0 {
		return LoudnessReport{}, 0, false
	}
	integrated := -0.691 + 10*math.Log10(energy/float64(count))
	return LoudnessReport{
		Integrated: round1(integrated),
		Peak:       round1(peak),
		Gain:       loudnessGain(integrated, peak, targetLUFS),
	}, count, true
}

type measuredTrack struct {
	value loudnessTrack
	fresh bool
}

func (a *LoudnessAnalyzer) trackLocked(path string) (measuredTrack, bool) {
	info, err := os.Stat(path)
	if err != nil || info.IsDir() {
		return measuredTrack{}, false
	}
	stamp := info.ModTime().Unix()
	if cached, ok := a.cache.Tracks[path]; ok &&
		cached.Size == info.Size() && cached.Mod == stamp {
		return measuredTrack{value: cached}, true
	}
	integrated, peak, err := measureLoudness(path)
	if err != nil {
		return measuredTrack{}, false
	}
	entry := loudnessTrack{
		Size: info.Size(), Mod: stamp, Integrated: integrated, Peak: peak,
	}
	a.cache.Tracks[path] = entry
	return measuredTrack{value: entry, fresh: true}, true
}

func (a *LoudnessAnalyzer) albumLocked(dir string) (float64, float64, []pendingLoudness, bool) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return 0, 0, nil, false
	}
	names := make([]string, 0, len(entries))
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		if !audioExtensions[strings.ToLower(filepath.Ext(entry.Name()))] {
			continue
		}
		names = append(names, entry.Name())
	}
	sort.Strings(names)
	if len(names) > loudnessMaxAlbum {
		names = names[:loudnessMaxAlbum]
	}

	var energy float64
	var count int
	var peak float64
	var fresh []pendingLoudness
	for _, name := range names {
		path := filepath.Join(dir, name)
		track, ok := a.trackLocked(path)
		if !ok {
			continue
		}
		energy += math.Pow(10, (track.value.Integrated+0.691)/10)
		if track.value.Peak > peak {
			peak = track.value.Peak
		}
		count++
		if track.fresh {
			fresh = append(fresh, pendingLoudness{path: path, entry: track.value})
		}
	}
	if count == 0 {
		return 0, 0, fresh, false
	}
	integrated := -0.691 + 10*math.Log10(energy/float64(count))
	return integrated, peak, fresh, true
}

func loudnessGain(integrated, peak, targetLUFS float64) float64 {
	gain := targetLUFS - integrated
	if limit := loudnessPeakCeil - peak; gain > limit {
		gain = limit
	}
	if gain > 0 {
		gain = 0
	}
	if gain < loudnessMinGain {
		gain = loudnessMinGain
	}
	return round1(gain)
}

func round1(v float64) float64 { return math.Round(v*10) / 10 }

func loudnessOfEnergy(z float64) float64 {
	if z <= 0 {
		return -120
	}
	return -0.691 + 10*math.Log10(z)
}

// --- measurement -----------------------------------------------------------

func measureLoudness(path string) (float64, float64, error) {
	src, err := openPCMSource(path)
	if err != nil {
		return 0, 0, err
	}
	defer src.Close()

	channels := src.Channels()
	if channels < 1 {
		return 0, 0, errors.New("unsupported channel count")
	}
	meter := newLoudnessMeter(channels)
	resampler := newLinearResampler(src.SampleRate(), channels)

	const chunkFrames = 4096
	buf := make([]float64, chunkFrames*channels)
	frame := make([]float64, channels)
	var peakLinear float64
	for {
		n, readErr := src.Read(buf)
		for i := 0; i < n; i++ {
			base := i * channels
			for ch := 0; ch < channels; ch++ {
				v := buf[base+ch]
				if a := math.Abs(v); a > peakLinear {
					peakLinear = a
				}
				frame[ch] = v
			}
			resampler.push(frame, meter.push)
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return 0, 0, readErr
		}
		if n == 0 {
			break
		}
	}
	integrated, ok := meter.integrated()
	if !ok {
		return 0, 0, errors.New("audio too short to measure")
	}
	peak := -120.0
	if peakLinear > 0 {
		peak = 20 * math.Log10(peakLinear)
	}
	return integrated, peak, nil
}

// biquad is a direct-form-I second order section with a0 normalised to 1.
type biquad struct {
	b0, b1, b2 float64
	a1, a2     float64
	x1, x2     float64
	y1, y2     float64
}

func (f *biquad) process(x float64) float64 {
	y := f.b0*x + f.b1*f.x1 + f.b2*f.x2 - f.a1*f.y1 - f.a2*f.y2
	f.x2, f.x1 = f.x1, x
	f.y2, f.y1 = f.y1, y
	return y
}

// loudnessMeter applies K-weighting and collects overlapping block energies.
type loudnessMeter struct {
	channels int
	filters  [][2]biquad
	ring     [][]float64
	sums     []float64
	pos      int
	total    int
	block    int
	hop      int
	blocks   []float64
}

func newLoudnessMeter(channels int) *loudnessMeter {
	m := &loudnessMeter{
		channels: channels,
		block:    int(loudnessRate * loudnessBlockLen),
		hop:      int(loudnessRate * loudnessHopLen),
	}
	m.filters = make([][2]biquad, channels)
	m.ring = make([][]float64, channels)
	m.sums = make([]float64, channels)
	for ch := 0; ch < channels; ch++ {
		// BS.1770 K-weighting at 48 kHz: high shelf + high pass.
		m.filters[ch][0] = biquad{
			b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285,
			a1: -1.69065929318241, a2: 0.73248077421585,
		}
		m.filters[ch][1] = biquad{
			b0: 1, b1: -2, b2: 1,
			a1: -1.99004745483398, a2: 0.99007225036621,
		}
		m.ring[ch] = make([]float64, m.block)
	}
	return m
}

func (m *loudnessMeter) push(frame []float64) {
	for ch := 0; ch < m.channels; ch++ {
		y := m.filters[ch][0].process(frame[ch])
		y = m.filters[ch][1].process(y)
		old := m.ring[ch][m.pos]
		m.ring[ch][m.pos] = y
		m.sums[ch] += y*y - old*old
	}
	m.pos = (m.pos + 1) % m.block
	m.total++
	if m.total >= m.block && (m.total-m.block)%m.hop == 0 {
		m.blocks = append(m.blocks, m.energy())
	}
}

func (m *loudnessMeter) energy() float64 {
	var z float64
	for _, sum := range m.sums {
		z += sum / float64(m.block)
	}
	return z
}

func (m *loudnessMeter) integrated() (float64, bool) {
	if len(m.blocks) == 0 {
		if m.total == 0 {
			return 0, false
		}
		var z float64
		for _, sum := range m.sums {
			z += sum / float64(m.total)
		}
		if z <= 0 {
			return 0, false
		}
		return loudnessOfEnergy(z), true
	}
	var sum float64
	var count int
	for _, z := range m.blocks {
		if loudnessOfEnergy(z) < loudnessAbsGate {
			continue
		}
		sum += z
		count++
	}
	if count == 0 {
		return 0, false
	}
	relative := loudnessOfEnergy(sum/float64(count)) + loudnessRelGate
	sum, count = 0, 0
	for _, z := range m.blocks {
		loudness := loudnessOfEnergy(z)
		if loudness < loudnessAbsGate || loudness < relative {
			continue
		}
		sum += z
		count++
	}
	if count == 0 {
		return 0, false
	}
	return loudnessOfEnergy(sum / float64(count)), true
}

// linearResampler converts any input rate to 48 kHz before K-weighting, so the
// standard coefficients stay valid.
type linearResampler struct {
	step  float64
	pos   float64
	prev  []float64
	out   []float64
	ready bool
}

func newLinearResampler(srcRate, channels int) *linearResampler {
	if srcRate <= 0 {
		srcRate = int(loudnessRate)
	}
	return &linearResampler{
		step: float64(srcRate) / loudnessRate,
		prev: make([]float64, channels),
		out:  make([]float64, channels),
	}
}

func (r *linearResampler) push(frame []float64, emit func([]float64)) {
	if !r.ready {
		copy(r.prev, frame)
		r.ready = true
		return
	}
	for r.pos < 1 {
		t := r.pos
		for ch := range r.out {
			if ch < len(frame) {
				r.out[ch] = r.prev[ch]*(1-t) + frame[ch]*t
			}
		}
		emit(r.out)
		r.pos += r.step
	}
	r.pos -= 1
	copy(r.prev, frame)
}

// --- decoders --------------------------------------------------------------

// pcmSource streams interleaved samples normalised to [-1, 1].
type pcmSource interface {
	SampleRate() int
	Channels() int
	Read(dst []float64) (int, error)
	Close() error
}

func openPCMSource(path string) (pcmSource, error) {
	head := make([]byte, 12)
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	n, _ := io.ReadFull(f, head)
	head = head[:n]
	if _, err := f.Seek(0, io.SeekStart); err != nil {
		_ = f.Close()
		return nil, err
	}
	switch {
	case bytes.HasPrefix(head, []byte("fLaC")):
		return newFLACSource(f)
	case bytes.HasPrefix(head, []byte("OggS")):
		return newOggSource(f)
	case bytes.HasPrefix(head, []byte("RIFF")) && bytes.Contains(head, []byte("WAVE")):
		return newWAVSource(f)
	case bytes.HasPrefix(head, []byte("ID3")),
		len(head) >= 2 && head[0] == 0xFF && head[1]&0xE0 == 0xE0:
		return newMP3Source(f)
	}
	_ = f.Close()
	return nil, fmt.Errorf("unsupported audio format: %s", filepath.Base(path))
}

type mp3Source struct {
	file     *os.File
	dec      *mp3.Decoder
	leftover []byte
	buf      []byte
}

func newMP3Source(f *os.File) (pcmSource, error) {
	dec, err := mp3.NewDecoder(f)
	if err != nil {
		_ = f.Close()
		return nil, err
	}
	return &mp3Source{file: f, dec: dec}, nil
}

func (s *mp3Source) SampleRate() int { return s.dec.SampleRate() }
func (s *mp3Source) Channels() int   { return 2 }
func (s *mp3Source) Close() error    { return s.file.Close() }

func (s *mp3Source) Read(dst []float64) (int, error) {
	frames := len(dst) / 2
	if frames == 0 {
		return 0, nil
	}
	need := frames * 4
	if cap(s.buf) < need {
		s.buf = make([]byte, need)
	}
	buf := s.buf[:need]
	n := copy(buf, s.leftover)
	s.leftover = nil
	var readErr error
	for n < need {
		m, err := s.dec.Read(buf[n:])
		n += m
		if err == io.EOF {
			readErr = io.EOF
			break
		}
		if err != nil {
			return 0, err
		}
		if m == 0 {
			readErr = io.EOF
			break
		}
	}
	usable := n - n%4
	if usable < n {
		s.leftover = append([]byte(nil), buf[usable:n]...)
	}
	got := usable / 4
	for i := 0; i < got; i++ {
		left := int16(binary.LittleEndian.Uint16(buf[i*4:]))
		right := int16(binary.LittleEndian.Uint16(buf[i*4+2:]))
		dst[i*2] = float64(left) / 32768
		dst[i*2+1] = float64(right) / 32768
	}
	if got == 0 && readErr == nil {
		readErr = io.EOF
	}
	if got == 0 {
		return 0, readErr
	}
	return got, nil
}

type flacSource struct {
	file     *os.File
	stream   *flac.Stream
	channels int
	scale    float64
	rate     int
	// pending holds interleaved samples from a frame larger than the caller's
	// buffer. FLAC blocks are commonly 4608 samples while the meter reads 4096,
	// so without this the tail of every frame would be dropped.
	pending []float64
	samples uint64
	done    bool
}

func newFLACSource(f *os.File) (pcmSource, error) {
	stream, err := flac.New(f)
	if err != nil {
		_ = f.Close()
		return nil, err
	}
	bits := stream.Info.BitsPerSample
	if bits == 0 || bits > 32 {
		_ = f.Close()
		return nil, errors.New("unsupported FLAC bit depth")
	}
	return &flacSource{
		file: f, stream: stream,
		channels: int(stream.Info.NChannels),
		rate:     int(stream.Info.SampleRate),
		scale:    1 / math.Pow(2, float64(bits-1)),
	}, nil
}

func (s *flacSource) SampleRate() int { return s.rate }
func (s *flacSource) Channels() int   { return s.channels }
func (s *flacSource) Close() error    { return s.file.Close() }

func (s *flacSource) Read(dst []float64) (int, error) {
	frames := len(dst) / s.channels
	if frames == 0 {
		return 0, nil
	}
	written := 0

	// Drain samples left over from the previous frame first.
	if len(s.pending) > 0 {
		n := copy(dst, s.pending)
		n -= n % s.channels
		s.pending = s.pending[n:]
		written = n / s.channels
		if written == frames {
			return written, nil
		}
	}

	for written < frames {
		if s.done {
			break
		}
		// The declared sample count is authoritative. Some FLAC files carry
		// trailing garbage after the last frame; parsing it would fail with an
		// invalid sync code even though all audio has been decoded.
		if total := s.stream.Info.NSamples; total > 0 && s.samples >= total {
			s.done = true
			break
		}
		// ParseNext reads the subframes too; Next only parses the frame header
		// and leaves frame.Subframes nil.
		frame, err := s.stream.ParseNext()
		if err == io.EOF {
			s.done = true
			break
		}
		if err != nil {
			return written, err
		}
		if len(frame.Subframes) == 0 {
			continue
		}
		if len(frame.Subframes) < s.channels {
			return written, fmt.Errorf("flac frame has %d subframes, want %d channels",
				len(frame.Subframes), s.channels)
		}
		count := len(frame.Subframes[0].Samples)
		for _, sub := range frame.Subframes[:s.channels] {
			if n := len(sub.Samples); n < count {
				count = n
			}
		}
		if count == 0 {
			continue
		}
		s.samples += uint64(count)

		take := count
		if remaining := frames - written; take > remaining {
			take = remaining
		}
		for i := 0; i < take; i++ {
			for ch := 0; ch < s.channels; ch++ {
				dst[(written+i)*s.channels+ch] = float64(frame.Subframes[ch].Samples[i]) * s.scale
			}
		}
		if take < count {
			for i := take; i < count; i++ {
				for ch := 0; ch < s.channels; ch++ {
					s.pending = append(s.pending,
						float64(frame.Subframes[ch].Samples[i])*s.scale)
				}
			}
		}
		written += take
	}
	if written == 0 {
		return 0, io.EOF
	}
	return written, nil
}

type oggSource struct {
	file *os.File
	r    *oggvorbis.Reader
	raw  []float32
}

func newOggSource(f *os.File) (pcmSource, error) {
	r, err := oggvorbis.NewReader(f)
	if err != nil {
		_ = f.Close()
		return nil, err
	}
	return &oggSource{file: f, r: r}, nil
}

func (s *oggSource) SampleRate() int { return s.r.SampleRate() }
func (s *oggSource) Channels() int   { return s.r.Channels() }
func (s *oggSource) Close() error    { return s.file.Close() }

func (s *oggSource) Read(dst []float64) (int, error) {
	if cap(s.raw) < len(dst) {
		s.raw = make([]float32, len(dst))
	}
	raw := s.raw[:len(dst)]
	n, err := s.r.Read(raw)
	for i := 0; i < n; i++ {
		dst[i] = float64(raw[i])
	}
	channels := s.r.Channels()
	if channels <= 0 {
		return 0, errors.New("invalid channel count")
	}
	if n > 0 {
		return n / channels, nil
	}
	if err == nil {
		err = io.EOF
	}
	return 0, err
}

// wavSource handles the RIFF/WAVE files the library also indexes. Only PCM and
// IEEE float payloads are decoded; anything else reports unsupported.
type wavSource struct {
	file      *os.File
	rate      int
	channels  int
	bits      int
	float     bool
	dataStart int64
	remaining int64
	raw       []byte
}

func newWAVSource(f *os.File) (pcmSource, error) {
	header := make([]byte, 12)
	if _, err := io.ReadFull(f, header); err != nil {
		_ = f.Close()
		return nil, err
	}
	if string(header[0:4]) != "RIFF" || string(header[8:12]) != "WAVE" {
		_ = f.Close()
		return nil, errors.New("not a RIFF/WAVE file")
	}
	src := &wavSource{file: f}
	offset := int64(12)
	for {
		chunk := make([]byte, 8)
		if _, err := f.ReadAt(chunk, offset); err != nil {
			break
		}
		id := string(chunk[0:4])
		size := int64(binary.LittleEndian.Uint32(chunk[4:8]))
		offset += 8
		switch id {
		case "fmt ":
			body := make([]byte, size)
			if _, err := f.ReadAt(body, offset); err != nil {
				break
			}
			if len(body) < 16 {
				break
			}
			format := binary.LittleEndian.Uint16(body[0:2])
			src.channels = int(binary.LittleEndian.Uint16(body[2:4]))
			src.rate = int(binary.LittleEndian.Uint32(body[4:8]))
			src.bits = int(binary.LittleEndian.Uint16(body[14:16]))
			src.float = format == 3
			if format != 1 && format != 3 {
				_ = f.Close()
				return nil, fmt.Errorf("unsupported WAV encoding %d", format)
			}
		case "data":
			src.dataStart = offset
			src.remaining = size
		}
		offset += size
		if offset%2 == 1 {
			offset++
		}
		if src.dataStart > 0 && src.channels > 0 {
			break
		}
	}
	if src.dataStart == 0 || src.channels <= 0 || src.rate <= 0 {
		_ = f.Close()
		return nil, errors.New("incomplete WAV header")
	}
	switch {
	case src.float && src.bits == 64, src.float && src.bits == 32:
	case !src.float && (src.bits == 8 || src.bits == 16 || src.bits == 24 || src.bits == 32):
	default:
		_ = f.Close()
		return nil, fmt.Errorf("unsupported WAV sample format (%d bit)", src.bits)
	}
	return src, nil
}

func (s *wavSource) SampleRate() int { return s.rate }
func (s *wavSource) Channels() int   { return s.channels }
func (s *wavSource) Close() error    { return s.file.Close() }

func (s *wavSource) Read(dst []float64) (int, error) {
	bytesPerSample := s.bits / 8
	frames := len(dst) / s.channels
	if frames == 0 || s.remaining <= 0 {
		return 0, io.EOF
	}
	need := int64(frames * s.channels * bytesPerSample)
	if need > s.remaining {
		need = s.remaining - s.remaining%int64(bytesPerSample)
		frames = int(need) / (s.channels * bytesPerSample)
	}
	if int64(cap(s.raw)) < need {
		s.raw = make([]byte, need)
	}
	raw := s.raw[:need]
	n, err := s.file.ReadAt(raw, s.dataStart)
	if n <= 0 {
		return 0, io.EOF
	}
	s.dataStart += int64(n)
	s.remaining -= int64(n)
	frames = n / (s.channels * bytesPerSample)
	for i := 0; i < frames*s.channels; i++ {
		dst[i] = decodeWAVSample(raw[i*bytesPerSample:], s.bits, s.float)
	}
	if err != nil && err != io.EOF {
		return frames, err
	}
	return frames, nil
}

func decodeWAVSample(raw []byte, bits int, isFloat bool) float64 {
	switch {
	case isFloat && bits == 64:
		return math.Float64frombits(binary.LittleEndian.Uint64(raw))
	case isFloat && bits == 32:
		return float64(math.Float32frombits(binary.LittleEndian.Uint32(raw)))
	case bits == 8:
		return (float64(raw[0]) - 128) / 128
	case bits == 16:
		return float64(int16(binary.LittleEndian.Uint16(raw))) / 32768
	case bits == 24:
		value := int32(raw[0]) | int32(raw[1])<<8 | int32(raw[2])<<16
		if value&0x800000 != 0 {
			value -= 1 << 24
		}
		return float64(value) / 8388608
	case bits == 32:
		return float64(int32(binary.LittleEndian.Uint32(raw))) / 2147483648
	}
	return 0
}
