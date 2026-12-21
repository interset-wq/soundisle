package api

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"testing"
	"time"
)

func requireFFmpeg(t *testing.T) {
	t.Helper()
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
}

// makeTone writes a short sine wave with ffmpeg so the engine runs for real.
func makeTone(t *testing.T, path string, seconds int) {
	t.Helper()
	out, err := exec.Command("ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "sine=frequency=440:duration="+strconv.Itoa(seconds), path).CombinedOutput()
	if err != nil {
		t.Fatalf("ffmpeg: %v: %s", err, out)
	}
}

// waitTool polls the manager until the job reaches one of the statuses. Tests
// only; the product never polls.
func waitTool(t *testing.T, m *ToolJobManager, id string, statuses ...string) ToolJob {
	t.Helper()
	deadline := time.Now().Add(60 * time.Second)
	for time.Now().Before(deadline) {
		for _, job := range m.List() {
			if job.ID != id {
				continue
			}
			for _, status := range statuses {
				if job.Status == status {
					return job
				}
			}
		}
		time.Sleep(50 * time.Millisecond)
	}
	for _, job := range m.List() {
		if job.ID == id {
			t.Fatalf("job %s stuck: %+v", id, job)
		}
	}
	t.Fatalf("job %s did not reach %v", id, statuses)
	return ToolJob{}
}

func TestToolConvertWritesOutputAndPersists(t *testing.T) {
	requireFFmpeg(t)
	m, lib, root := newRepairTestManager(t)
	input := filepath.Join(root, "tone.wav")
	makeTone(t, input, 1)
	outDir := filepath.Join(root, "out")

	result, err := m.Enqueue(ToolEnqueueRequest{Kind: "convert", Inputs: []string{input}, OutputDir: outDir,
		Options: ToolOptions{Format: "mp3", BitrateKbps: 128}})
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Jobs) != 1 {
		t.Fatalf("enqueue = %+v", result)
	}
	job := waitTool(t, m, result.Jobs[0].ID, ToolStatusDone, ToolStatusFailed)
	if job.Status != ToolStatusDone {
		t.Fatalf("job failed: %s (%s)", job.Error, job.ErrorKind)
	}
	if _, err := os.Stat(job.Output); err != nil {
		t.Fatalf("output missing: %v", err)
	}
	if filepath.Dir(job.Output) != outDir {
		t.Fatalf("output escaped the output dir: %s", job.Output)
	}

	reloaded := NewToolJobManager(lib.store, lib, nil)
	found := false
	for _, stored := range reloaded.List() {
		if stored.ID == job.ID && stored.Status == ToolStatusDone && stored.Output == job.Output {
			found = true
		}
	}
	if !found {
		t.Fatal("finished job did not survive a restart")
	}
}

func TestToolFailureReportsReason(t *testing.T) {
	requireFFmpeg(t)
	m, _, root := newRepairTestManager(t)
	input := filepath.Join(root, "broken.mp3")
	if err := os.WriteFile(input, []byte("this is not audio at all, just text padding padding"), 0o644); err != nil {
		t.Fatal(err)
	}
	result, err := m.Enqueue(ToolEnqueueRequest{Kind: "convert", Inputs: []string{input}, OutputDir: filepath.Join(root, "out"),
		Options: ToolOptions{Format: "flac"}})
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Jobs) != 1 {
		t.Fatalf("enqueue = %+v", result)
	}
	job := waitTool(t, m, result.Jobs[0].ID, ToolStatusFailed, ToolStatusDone)
	if job.Status != ToolStatusFailed || job.ErrorKind == "" || job.Error == "" {
		t.Fatalf("expected a readable failure, got %+v", job)
	}
	retried, err := m.Retry(job.ID)
	if err != nil {
		t.Fatalf("failed job must be retryable: %v", err)
	}
	if retried.Status != ToolStatusQueued {
		t.Fatalf("retried job should be queued, got %+v", retried)
	}
	// Wait for the retried run to finish before TempDir cleanup so the worker
	// and ffmpeg no longer hold files under the test directory.
	again := waitTool(t, m, job.ID, ToolStatusFailed, ToolStatusDone)
	if again.Status != ToolStatusFailed || again.Error == "" {
		t.Fatalf("retried job should fail again with a reason, got %+v", again)
	}
}

func TestToolCancelQueuedJobAndRejectBadRequests(t *testing.T) {
	requireFFmpeg(t)
	m, _, root := newRepairTestManager(t)
	input := filepath.Join(root, "tone.wav")
	makeTone(t, input, 1)

	if _, err := m.Enqueue(ToolEnqueueRequest{Kind: "shred", Inputs: []string{input}}); err == nil {
		t.Fatal("unknown kind must be rejected")
	}
	if _, err := m.Enqueue(ToolEnqueueRequest{Kind: "convert", Inputs: []string{input}, Options: ToolOptions{Format: "exe"}}); err == nil {
		t.Fatal("unsupported format must be rejected")
	}
	if _, err := m.Enqueue(ToolEnqueueRequest{Kind: "trim", Inputs: []string{input}, Options: ToolOptions{StartMs: 500, EndMs: 100}}); err == nil {
		t.Fatal("inverted selection must be rejected")
	}

	// A manager without a worker keeps the job queued so cancel is deterministic.
	idle := &ToolJobManager{
		jobs: map[string]*ToolJob{}, queue: make(chan string, 16), db: m.db, library: m.library,
		events: nil, prober: &toolProber{}, running: map[string]context.CancelFunc{},
		canceled: map[string]bool{}, lastEmit: map[string]time.Time{}, jobTimeout: time.Minute,
	}
	result, err := idle.Enqueue(ToolEnqueueRequest{Kind: "convert", Inputs: []string{input}, OutputDir: filepath.Join(root, "out"),
		Options: ToolOptions{Format: "mp3"}})
	if err != nil || len(result.Jobs) != 1 {
		t.Fatalf("enqueue = %+v, %v", result, err)
	}
	canceled, err := idle.Cancel(result.Jobs[0].ID)
	if err != nil || canceled.Status != ToolStatusCanceled {
		t.Fatalf("cancel = %+v, %v", canceled, err)
	}
}

func TestToolProbeListsRequiredFormats(t *testing.T) {
	requireFFmpeg(t)
	caps := probeToolCapabilities()
	if !caps.FFmpegAvailable || caps.FFmpegPath == "" || caps.FFmpegVersion == "" {
		t.Fatalf("ffmpeg capability probe = %+v", caps)
	}
	outputs := map[string]bool{}
	for _, format := range caps.OutputFormats {
		outputs[format.ID] = true
	}
	for _, id := range []string{"mp3", "m4a", "flac", "wav", "ogg"} {
		if !outputs[id] {
			t.Fatalf("output format %s missing from probe: %+v", id, caps.OutputFormats)
		}
	}
	inputs := map[string]bool{}
	for _, format := range caps.InputFormats {
		inputs[format.Ext] = true
	}
	for _, ext := range []string{"mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "wma", "ape"} {
		if !inputs[ext] {
			t.Fatalf("input format %s missing from probe: %+v", ext, caps.InputFormats)
		}
	}
}

func TestToolTrimWritesClipWithFades(t *testing.T) {
	requireFFmpeg(t)
	m, _, root := newRepairTestManager(t)
	input := filepath.Join(root, "tone.wav")
	makeTone(t, input, 4)
	outDir := filepath.Join(root, "out")

	result, err := m.Enqueue(ToolEnqueueRequest{Kind: "trim", Inputs: []string{input}, OutputDir: outDir,
		Options: ToolOptions{Format: "wav", StartMs: 1000, EndMs: 3000, FadeInMs: 200, FadeOutMs: 300}})
	if err != nil || len(result.Jobs) != 1 {
		t.Fatalf("enqueue = %+v, %v", result, err)
	}
	job := waitTool(t, m, result.Jobs[0].ID, ToolStatusDone, ToolStatusFailed)
	if job.Status != ToolStatusDone {
		t.Fatalf("trim failed: %s (%s)", job.Error, job.ErrorKind)
	}
	if got := filepath.Base(job.Output); got != "tone - 剪辑.wav" {
		t.Fatalf("trim output name = %q", got)
	}
	if duration := probeDurationMs(job.Output); duration < 1800 || duration > 2300 {
		t.Fatalf("trimmed duration = %d ms, want about 2000", duration)
	}
	if _, err := os.Stat(input); err != nil {
		t.Fatalf("original was removed: %v", err)
	}
}

func TestToolExtractSelectsTrackAndRejectsMissingTrack(t *testing.T) {
	requireFFmpeg(t)
	m, _, root := newRepairTestManager(t)
	input := filepath.Join(root, "concert.mkv")
	cmd := exec.Command("ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "sine=frequency=440:duration=1",
		"-f", "lavfi", "-i", "sine=frequency=880:duration=2",
		"-map", "0:a", "-map", "1:a", "-c:a", "aac", input)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("make mkv: %v: %s", err, out)
	}
	info, err := m.Inspect(input)
	if err != nil || len(info.AudioTracks) != 2 {
		t.Fatalf("inspect = %+v, %v", info, err)
	}
	outDir := filepath.Join(root, "out")
	result, err := m.Enqueue(ToolEnqueueRequest{Kind: "extract", Inputs: []string{input}, OutputDir: outDir,
		Options: ToolOptions{Format: "mp3", Track: 1, Title: "演唱会 现场"}})
	if err != nil || len(result.Jobs) != 1 {
		t.Fatalf("enqueue = %+v, %v", result, err)
	}
	job := waitTool(t, m, result.Jobs[0].ID, ToolStatusDone, ToolStatusFailed)
	if job.Status != ToolStatusDone {
		t.Fatalf("extract failed: %s (%s)", job.Error, job.ErrorKind)
	}
	if got := filepath.Base(job.Output); got != "演唱会 现场.mp3" {
		t.Fatalf("extract output name = %q", got)
	}
	if duration := probeDurationMs(job.Output); duration < 1700 || duration > 2300 {
		t.Fatalf("extracted duration = %d ms, want about 2000", duration)
	}

	bad, err := m.Enqueue(ToolEnqueueRequest{Kind: "extract", Inputs: []string{input}, OutputDir: outDir,
		Options: ToolOptions{Format: "mp3", Track: 9}})
	if err != nil {
		t.Fatalf("enqueue missing track: %v", err)
	}
	if len(bad.Jobs) != 0 || len(bad.Rejected) != 1 {
		t.Fatalf("missing track should be rejected: %+v", bad)
	}
}
