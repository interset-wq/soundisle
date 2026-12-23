package api

import (
	"bytes"
	"database/sql"
	"encoding/binary"
	"encoding/json"
	"io"
	"math"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"testing"

	"github.com/mewkiz/flac"
	"github.com/mewkiz/flac/frame"
	"github.com/mewkiz/flac/meta"
)

// writeTestWAV emits a stereo 16-bit sine so the analyser can be exercised
// without shipping audio fixtures.
func writeTestWAV(t *testing.T, path string, rate, seconds int, amplitude float64) {
	t.Helper()
	frames := rate * seconds
	dataSize := frames * 4
	var buf bytes.Buffer
	buf.WriteString("RIFF")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(36+dataSize))
	buf.WriteString("WAVEfmt ")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(16))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(1)) // PCM
	_ = binary.Write(&buf, binary.LittleEndian, uint16(2)) // stereo
	_ = binary.Write(&buf, binary.LittleEndian, uint32(rate))
	_ = binary.Write(&buf, binary.LittleEndian, uint32(rate*4))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(4))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(16))
	buf.WriteString("data")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(dataSize))
	for i := 0; i < frames; i++ {
		sample := int16(math.Sin(2*math.Pi*997*float64(i)/float64(rate)) * amplitude * 32767)
		_ = binary.Write(&buf, binary.LittleEndian, sample)
		_ = binary.Write(&buf, binary.LittleEndian, sample)
	}
	if err := os.WriteFile(path, buf.Bytes(), 0o644); err != nil {
		t.Fatalf("write wav: %v", err)
	}
}

// writeTestFLAC emits the same stereo sine as writeTestWAV in a real FLAC
// stream. Encoding it here keeps the regression test self-contained and makes
// sure the decoder path is exercised instead of only WAV.
func writeTestFLAC(t *testing.T, path string, rate, seconds int, amplitude float64) {
	t.Helper()
	const blockSize = 4608
	total := rate * seconds

	f, err := os.Create(path)
	if err != nil {
		t.Fatalf("create flac: %v", err)
	}
	info := &meta.StreamInfo{
		BlockSizeMin:  blockSize,
		BlockSizeMax:  blockSize,
		SampleRate:    uint32(rate),
		NChannels:     2,
		BitsPerSample: 16,
		NSamples:      uint64(total),
	}
	enc, err := flac.NewEncoder(f, info)
	if err != nil {
		t.Fatalf("new flac encoder: %v", err)
	}
	enc.EnablePredictionAnalysis(false)

	for start := 0; start < total; start += blockSize {
		n := blockSize
		if start+n > total {
			n = total - start
		}
		left := make([]int32, n)
		right := make([]int32, n)
		for i := 0; i < n; i++ {
			v := int32(math.Sin(2*math.Pi*997*float64(start+i)/float64(rate)) * amplitude * 32767)
			left[i], right[i] = v, v
		}
		fr := &frame.Frame{
			Header: frame.Header{
				HasFixedBlockSize: true,
				BlockSize:         uint16(n),
				SampleRate:        uint32(rate),
				Channels:          frame.ChannelsLR,
				BitsPerSample:     16,
			},
			Subframes: []*frame.Subframe{
				{SubHeader: frame.SubHeader{Pred: frame.PredVerbatim}, NSamples: n, Samples: left},
				{SubHeader: frame.SubHeader{Pred: frame.PredVerbatim}, NSamples: n, Samples: right},
			},
		}
		if err := enc.WriteFrame(fr); err != nil {
			t.Fatalf("write flac frame: %v", err)
		}
	}
	if err := enc.Close(); err != nil {
		t.Fatalf("close flac encoder: %v", err)
	}
}

func TestLoudnessMeasuresFLAC(t *testing.T) {
	dir := t.TempDir()
	flacPath := filepath.Join(dir, "song.flac")
	wavPath := filepath.Join(dir, "song.wav")
	writeTestFLAC(t, flacPath, 44100, 5, 0.5)
	writeTestWAV(t, wavPath, 44100, 5, 0.5)

	analyzer := NewLoudnessAnalyzer(dir)
	got, ok := analyzer.Report(flacPath, "track", -14)
	if !ok {
		t.Fatal("FLAC file could not be measured")
	}
	want, ok := analyzer.Report(wavPath, "track", -14)
	if !ok {
		t.Fatal("reference WAV could not be measured")
	}
	if math.Abs(got.Integrated-want.Integrated) > 0.5 {
		t.Fatalf("FLAC integrated = %.2f LUFS, WAV = %.2f", got.Integrated, want.Integrated)
	}
	if math.Abs(got.Peak-want.Peak) > 0.2 {
		t.Fatalf("FLAC peak = %.2f dBFS, WAV = %.2f", got.Peak, want.Peak)
	}
	if got.Gain >= 0 {
		t.Fatalf("loud FLAC must be attenuated, got %.2f dB", got.Gain)
	}
}

func TestLoudnessMeasuredInLufs(t *testing.T) {
	dir := t.TempDir()
	loud := filepath.Join(dir, "loud.wav")
	quiet := filepath.Join(dir, "quiet.wav")
	// 44.1 kHz exercises the resampling path into the 48 kHz K-weighting.
	writeTestWAV(t, loud, 44100, 5, 0.5)
	writeTestWAV(t, quiet, 48000, 5, 0.05)

	analyzer := NewLoudnessAnalyzer(dir)
	heavy, ok := analyzer.Report(loud, "track", -14)
	if !ok {
		t.Fatal("loud file could not be measured")
	}
	light, ok := analyzer.Report(quiet, "track", -14)
	if !ok {
		t.Fatal("quiet file could not be measured")
	}
	// A 997 Hz sine at 0.5 peak is roughly -6.7 LUFS; the exact value depends on
	// the K-weighting response at that frequency.
	if math.Abs(heavy.Integrated+6.7) > 1.2 {
		t.Fatalf("integrated = %.2f LUFS, want about -6.7", heavy.Integrated)
	}
	if math.Abs(heavy.Peak+6.02) > 0.3 {
		t.Fatalf("peak = %.2f dBFS, want about -6.0", heavy.Peak)
	}
	if diff := heavy.Integrated - light.Integrated; math.Abs(diff-20) > 1.5 {
		t.Fatalf("20 dB amplitude step measured as %.2f LU", diff)
	}
	if heavy.Gain >= 0 {
		t.Fatalf("loud track must be attenuated, got %.2f dB", heavy.Gain)
	}
	if light.Gain != 0 {
		t.Fatalf("quiet track must not be amplified, got %.2f dB", light.Gain)
	}
}

func TestLoudnessCachesAndInvalidates(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "song.wav")
	writeTestWAV(t, path, 48000, 2, 0.5)
	analyzer := NewLoudnessAnalyzer(dir)
	first, ok := analyzer.Report(path, "track", -14)
	if !ok {
		t.Fatal("first measurement failed")
	}

	var cachedSize int64
	var cachedIntegrated float64
	if err := analyzer.db.with(func(db *sql.DB) error {
		return db.QueryRow(
			`SELECT size, integrated FROM loudness WHERE path = ?`, path,
		).Scan(&cachedSize, &cachedIntegrated)
	}); err != nil {
		t.Fatalf("cache row missing: %v", err)
	}
	if cachedSize == 0 || cachedIntegrated == 0 {
		t.Fatalf("cache row incomplete: size=%d integrated=%v", cachedSize, cachedIntegrated)
	}

	// Replaying uses the cache; a fresh analyzer must produce the same numbers.
	again := NewLoudnessAnalyzer(dir)
	second, ok := again.Report(path, "track", -14)
	if !ok || second != first {
		t.Fatalf("cached report = %+v, want %+v", second, first)
	}

	// Replacing the file (different size) must invalidate the entry.
	writeTestWAV(t, path, 48000, 4, 0.25)
	updated, ok := again.Report(path, "track", -14)
	if !ok {
		t.Fatal("re-measurement failed")
	}
	if math.Abs(updated.Integrated-first.Integrated) < 3 {
		t.Fatalf("stale cache kept: %.2f vs %.2f", updated.Integrated, first.Integrated)
	}
}

func TestLoudnessAlbumUsesFolderAverage(t *testing.T) {
	dir := t.TempDir()
	loud := filepath.Join(dir, "01 loud.wav")
	quiet := filepath.Join(dir, "02 quiet.wav")
	writeTestWAV(t, loud, 48000, 3, 0.5)
	writeTestWAV(t, quiet, 48000, 3, 0.05)

	analyzer := NewLoudnessAnalyzer(dir)
	trackLoud, _ := analyzer.Report(loud, "track", -14)
	album, ok := analyzer.Report(loud, "album", -14)
	if !ok {
		t.Fatal("album measurement failed")
	}
	if album.Integrated >= trackLoud.Integrated {
		t.Fatalf("album loudness %.2f should sit below the loud track %.2f",
			album.Integrated, trackLoud.Integrated)
	}
	if album.Integrated <= -26.7 {
		t.Fatalf("album loudness %.2f should sit above the quiet track", album.Integrated)
	}
}

func TestLoudnessRejectsUnsupportedAudio(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "song.m4a")
	if err := os.WriteFile(path, []byte("not really audio"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, ok := NewLoudnessAnalyzer(dir).Report(path, "track", -14); ok {
		t.Fatal("unsupported format should not report a measurement")
	}
}

func TestLoudnessEndpoint(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(music, "Artist - Song.wav")
	writeTestWAV(t, path, 48000, 3, 0.5)

	get := func(query string, token string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, "/api/v1/loudness?"+query, nil)
		req.Header.Set("X-Music-Token", token)
		w := httptest.NewRecorder()
		service.Handler().ServeHTTP(w, req)
		return w
	}

	w := get("path="+url.QueryEscape(path)+"&mode=track", "test-token")
	if w.Code != http.StatusOK {
		t.Fatalf("GET /api/v1/loudness = %d: %s", w.Code, w.Body.String())
	}
	var body struct {
		Gain       float64 `json:"gainDb"`
		Integrated float64 `json:"integratedLufs"`
		Measured   bool    `json:"measured"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if !body.Measured || body.Integrated >= 0 || body.Gain >= 0 {
		t.Fatalf("unexpected body: %s", w.Body.String())
	}

	if w := get("path="+url.QueryEscape(filepath.Join(music, "missing.wav")), "test-token"); w.Code != http.StatusOK {
		t.Fatalf("missing file should report measured=false, got %d", w.Code)
	}
	outside := filepath.Join(t.TempDir(), "outside.wav")
	writeTestWAV(t, outside, 48000, 1, 0.5)
	if w := get("path="+url.QueryEscape(outside), "test-token"); w.Code != http.StatusForbidden {
		t.Fatalf("outside path = %d, want 403", w.Code)
	}
}

func TestFLACSourceReadsEverySample(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "song.flac")
	writeTestFLAC(t, path, 44100, 3, 0.5)

	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	src, err := newFLACSource(f)
	if err != nil {
		t.Fatal(err)
	}
	defer src.Close()

	// 4096 frames is the meter's chunk size while the encoder writes 4608-sample
	// blocks, so this exercises the pending buffer.
	buf := make([]float64, 4096*src.Channels())
	var got uint64
	for {
		n, err := src.Read(buf)
		got += uint64(n)
		if err == io.EOF {
			break
		}
		if err != nil {
			t.Fatalf("read: %v", err)
		}
	}
	if want := uint64(44100 * 3); got != want {
		t.Fatalf("read %d frames, want %d", got, want)
	}
}

func TestLoudnessToleratesTrailingGarbage(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "song.flac")
	writeTestFLAC(t, path, 44100, 3, 0.5)
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	// Encoders and taggers sometimes append bytes after the last frame.
	if err := os.WriteFile(path, append(raw, []byte("trailing junk")...), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, ok := NewLoudnessAnalyzer(dir).Report(path, "track", -14); !ok {
		t.Fatal("trailing garbage made the file unmeasurable")
	}
}

func TestLoudnessEndpointFLAC(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(music, "Artist - Song.flac")
	writeTestFLAC(t, path, 44100, 5, 0.5)

	get := func(p string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, "/api/v1/loudness?"+
			"path="+url.QueryEscape(p)+"&mode=track", nil)
		req.Header.Set("X-Music-Token", "test-token")
		w := httptest.NewRecorder()
		service.Handler().ServeHTTP(w, req)
		return w
	}

	w := get(path)
	if w.Code != http.StatusOK {
		t.Fatalf("GET /api/v1/loudness (flac) = %d: %s", w.Code, w.Body.String())
	}
	var body struct {
		Integrated float64 `json:"integratedLufs"`
		Gain       float64 `json:"gainDb"`
		Measured   bool    `json:"measured"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if !body.Measured || body.Integrated >= 0 || body.Gain >= 0 {
		t.Fatalf("unexpected body: %s", w.Body.String())
	}

	// A truncated FLAC must report measured=false instead of killing the
	// connection with an empty reply.
	broken := filepath.Join(music, "Broken - Song.flac")
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(broken, raw[:len(raw)/2], 0o644); err != nil {
		t.Fatal(err)
	}
	w = get(broken)
	if w.Code != http.StatusOK {
		t.Fatalf("GET /api/v1/loudness (truncated flac) = %d: %s", w.Code, w.Body.String())
	}
	var brokenBody struct {
		Measured bool `json:"measured"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &brokenBody); err != nil {
		t.Fatal(err)
	}
	if brokenBody.Measured {
		t.Fatalf("truncated FLAC should not be measured: %s", w.Body.String())
	}
}

// The target is shared with the CLI, so hostile values have to be clamped in
// one place instead of trusting every caller.
func TestLoudnessSettingsClamp(t *testing.T) {
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	current := service.Store.Settings()
	current.LoudnessMode = "album"
	current.LoudnessTarget = -5
	updated, err := service.Store.UpdateSettings(current)
	if err != nil {
		t.Fatal(err)
	}
	if updated.LoudnessTarget != -12 {
		t.Fatalf("target = %.1f, want -12", updated.LoudnessTarget)
	}
	updated.LoudnessMode = "sideways"
	current = updated
	updated, err = service.Store.UpdateSettings(current)
	if err != nil {
		t.Fatal(err)
	}
	if updated.LoudnessMode != "album" {
		t.Fatalf("mode = %q, want the previous album", updated.LoudnessMode)
	}
}

func TestLoudnessQueueUsesPlaylistAverage(t *testing.T) {
	dir := t.TempDir()
	loud := filepath.Join(dir, "01 loud.wav")
	quiet := filepath.Join(dir, "02 quiet.wav")
	writeTestWAV(t, loud, 48000, 3, 0.5)
	writeTestWAV(t, quiet, 48000, 3, 0.05)

	analyzer := NewLoudnessAnalyzer(dir)
	trackLoud, _ := analyzer.Report(loud, "track", -14)
	trackQuiet, _ := analyzer.Report(quiet, "track", -14)
	queue, measured, ok := analyzer.QueueReport(
		[]string{loud, quiet, loud, "  "}, -14,
	)
	if !ok || measured != 2 {
		t.Fatalf("queue report = %+v, %d, %v", queue, measured, ok)
	}
	if queue.Integrated >= trackLoud.Integrated ||
		queue.Integrated <= trackQuiet.Integrated {
		t.Fatalf("queue loudness %.2f should sit between %.2f and %.2f",
			queue.Integrated, trackQuiet.Integrated, trackLoud.Integrated)
	}
	if queue.Gain > trackQuiet.Gain || queue.Gain < trackLoud.Gain {
		t.Fatalf("queue gain %.2f should sit between %.2f and %.2f",
			queue.Gain, trackLoud.Gain, trackQuiet.Gain)
	}
	if _, _, ok := analyzer.QueueReport(nil, -14); ok {
		t.Fatal("empty queue should not report a measurement")
	}
}

func TestLoudnessQueueEndpoint(t *testing.T) {
	music := t.TempDir()
	t.Setenv("SOUNDISLE_MUSIC_DIR", music)
	service, err := NewService(t.TempDir(), "test-token")
	if err != nil {
		t.Fatal(err)
	}
	first := filepath.Join(music, "first.wav")
	second := filepath.Join(music, "second.wav")
	writeTestWAV(t, first, 48000, 3, 0.5)
	writeTestWAV(t, second, 48000, 3, 0.05)

	post := func(body any) *httptest.ResponseRecorder {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest(
			http.MethodPost, "/api/v1/loudness/queue", bytes.NewReader(raw),
		)
		req.Header.Set("X-Music-Token", "test-token")
		req.Header.Set("Content-Type", "application/json")
		w := httptest.NewRecorder()
		service.Handler().ServeHTTP(w, req)
		return w
	}

	w := post(map[string]any{"paths": []string{first, second}})
	if w.Code != http.StatusOK {
		t.Fatalf("POST /api/v1/loudness/queue = %d: %s", w.Code, w.Body.String())
	}
	var body struct {
		Gain           float64 `json:"gainDb"`
		QueueLufs      float64 `json:"queueLufs"`
		Measured       bool    `json:"measured"`
		MeasuredTracks int     `json:"measuredTracks"`
		QueueTracks    int     `json:"queueTracks"`
	}
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	if !body.Measured || body.MeasuredTracks != 2 || body.QueueTracks != 2 ||
		body.Gain >= 0 || body.QueueLufs >= 0 {
		t.Fatalf("unexpected body: %s", w.Body.String())
	}

	if w := post(map[string]any{"paths": []string{}}); w.Code != http.StatusBadRequest {
		t.Fatalf("empty paths = %d, want 400", w.Code)
	}
	outside := filepath.Join(t.TempDir(), "outside.wav")
	writeTestWAV(t, outside, 48000, 1, 0.5)
	if w := post(map[string]any{"paths": []string{outside}}); w.Code != http.StatusForbidden {
		t.Fatalf("outside path = %d, want 403", w.Code)
	}
}
