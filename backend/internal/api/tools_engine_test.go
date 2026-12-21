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
	if _, err := m.Retry(job.ID); err != nil {
		t.Fatalf("failed job must be retryable: %v", err)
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
