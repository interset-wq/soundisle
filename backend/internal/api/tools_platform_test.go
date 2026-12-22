package api

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func platformCapsRequest() ToolRuntimeRequest {
	return ToolRuntimeRequest{
		Engine:        "platform",
		Platform:      "android",
		EngineVersion: "Android test",
		OutputFormats: []ToolOutputFormat{
			{ID: "m4a", Encoder: "MediaCodec AAC", Available: true},
			{ID: "wav", Encoder: "PCM 16-bit", Available: true},
			{ID: "ogg", Available: false, Reason: "平台不支持 OGG 输出"},
		},
		InputFormats: []ToolInputFormat{
			{Ext: "mp3", Kind: "audio", Available: true},
			{Ext: "m4a", Kind: "audio", Available: true},
			{Ext: "wav", Kind: "audio", Available: true},
			{Ext: "mp4", Kind: "video", Available: true},
			{Ext: "wma", Kind: "audio", Available: false, Reason: "平台不支持 WMA"},
		},
	}
}

func TestPlatformRuntimeRegistersAndRunsExternalJob(t *testing.T) {
	m, _, root := newRepairTestManager(t)
	input := filepath.Join(root, "tone.mp3")
	if err := os.WriteFile(input, []byte("not real audio, enough for validation"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Claiming before runtime registration is rejected and leaves queued jobs alone.
	if _, err := m.ClaimNext(); err == nil {
		t.Fatal("claim before registration should fail")
	}

	caps, err := m.RegisterPlatformRuntime(platformCapsRequest())
	if err != nil {
		t.Fatal(err)
	}
	if !caps.Available || caps.Engine != "platform" || caps.Platform != "android" {
		t.Fatalf("platform capabilities = %+v", caps)
	}
	if caps.FFmpegAvailable {
		t.Fatal("platform runtime must not claim ffmpeg availability")
	}
	if got := caps.OutputFormats; len(got) != len(toolOutputFormats) {
		t.Fatalf("expected all canonical output formats, got %+v", got)
	}
	if state, ok := formatOutputState(caps, "m4a"); !ok || !state.Available || state.Encoder != "MediaCodec AAC" {
		t.Fatalf("m4a capability = %+v %v", state, ok)
	}
	if state, ok := formatOutputState(caps, "mp3"); !ok || state.Available {
		t.Fatalf("mp3 must be unavailable on this platform runtime: %+v %v", state, ok)
	}
	if state, ok := formatInputState(caps, "mp4"); !ok || !state.Available {
		t.Fatalf("mp4 input capability = %+v %v", state, ok)
	}
	if caps.DefaultOutputDir == "" {
		t.Fatal("default output dir should be filled")
	}

	outDir := filepath.Join(root, "out")
	result, err := m.Enqueue(ToolEnqueueRequest{
		Kind: "convert", Inputs: []string{input}, OutputDir: outDir,
		Options: ToolOptions{Format: "m4a", BitrateKbps: 128},
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(result.Jobs) != 1 || result.Jobs[0].Status != ToolStatusQueued {
		t.Fatalf("enqueue = %+v", result)
	}
	jobID := result.Jobs[0].ID
	time.Sleep(150 * time.Millisecond)
	if job, _ := m.Job(jobID); job.Status != ToolStatusQueued {
		t.Fatalf("external queue must not run internal ffmpeg worker, got %+v", job)
	}

	claim, err := m.ClaimNext()
	if err != nil || claim == nil || claim.Job.ID != jobID || claim.Job.Status != ToolStatusRunning {
		t.Fatalf("claim = %+v, %v", claim, err)
	}
	if filepath.Base(claim.OutputPath) != "tone.m4a" || filepath.Dir(claim.OutputPath) != outDir {
		t.Fatalf("planned output = %s", claim.OutputPath)
	}
	if job, _ := m.Job(jobID); job.Status != ToolStatusRunning {
		t.Fatalf("job should be running after claim: %+v", job)
	}

	progressed, err := m.ExternalToolProgress(jobID, 0.5)
	if err != nil || progressed.Progress != 0.5 || progressed.Status != ToolStatusRunning {
		t.Fatalf("progress = %+v, %v", progressed, err)
	}
	if err := os.WriteFile(claim.OutputPath, []byte("encoded m4a bytes"), 0o644); err != nil {
		t.Fatal(err)
	}
	done, err := m.ExternalToolComplete(jobID, claim.OutputPath, []string{"platform note"})
	if err != nil || done.Status != ToolStatusDone || done.Output != claim.OutputPath || done.Progress != 1 {
		t.Fatalf("complete = %+v, %v", done, err)
	}
	if len(done.Notes) != 1 || done.Notes[0] != "platform note" {
		t.Fatalf("notes lost: %+v", done.Notes)
	}
	reloaded := NewToolJobManager(m.store, m.library, nil)
	found := false
	for _, stored := range reloaded.List() {
		if stored.ID == jobID && stored.Status == ToolStatusDone && stored.Output == claim.OutputPath {
			found = true
		}
	}
	if !found {
		t.Fatal("externally completed job did not persist")
	}
}

func TestPlatformRuntimeExtractSkipsFFprobeAndTrimFallsBack(t *testing.T) {
	m, _, root := newRepairTestManager(t)
	if _, err := m.RegisterPlatformRuntime(platformCapsRequest()); err != nil {
		t.Fatal(err)
	}
	video := filepath.Join(root, "clip.mp4")
	if err := os.WriteFile(video, []byte("video placeholder"), 0o644); err != nil {
		t.Fatal(err)
	}
	outDir := filepath.Join(root, "out")
	result, err := m.Enqueue(ToolEnqueueRequest{
		Kind: "extract", Inputs: []string{video}, OutputDir: outDir,
		Options: ToolOptions{Track: 0, Title: ""},
	})
	if err != nil {
		t.Fatalf("extract on platform should not call ffprobe: %v", err)
	}
	if len(result.Jobs) != 1 {
		t.Fatalf("extract jobs = %+v", result)
	}
	job := result.Jobs[0]
	if job.Options.Format != "m4a" {
		t.Fatalf("extract default format = %q, want m4a fallback", job.Options.Format)
	}
	if job.Options.Title != "clip" {
		t.Fatalf("extract title fallback = %q", job.Options.Title)
	}
	claim, err := m.ClaimNext()
	if err != nil || claim == nil || filepath.Base(claim.OutputPath) != "clip.m4a" {
		t.Fatalf("extract claim = %+v, %v", claim, err)
	}
	if _, err := m.ExternalToolComplete(job.ID, claim.OutputPath, nil); err != nil {
		t.Fatalf("complete missing file should mark failed, not error: %v", err)
	}
	if after, _ := m.Job(job.ID); after.Status != ToolStatusFailed || after.Error == "" {
		t.Fatalf("missing output should fail job: %+v", after)
	}

	audio := filepath.Join(root, "song.mp3")
	if err := os.WriteFile(audio, []byte("audio placeholder"), 0o644); err != nil {
		t.Fatal(err)
	}
	trim, err := m.Enqueue(ToolEnqueueRequest{
		Kind: "trim", Inputs: []string{audio}, OutputDir: outDir,
		Options: ToolOptions{StartMs: 0, EndMs: 1500},
	})
	if err != nil {
		t.Fatalf("trim enqueue: %v", err)
	}
	if len(trim.Jobs) != 1 || trim.Jobs[0].Options.Format != "m4a" {
		t.Fatalf("trim should fall back to available m4a: %+v", trim)
	}

	// Explicit unsupported output format is still rejected with the platform reason.
	if _, err := m.Enqueue(ToolEnqueueRequest{
		Kind: "convert", Inputs: []string{audio}, OutputDir: outDir,
		Options: ToolOptions{Format: "mp3"},
	}); err == nil {
		t.Fatal("explicit mp3 convert should be rejected on platform runtime")
	}
}

func TestPlatformRuntimeCancelAndCompleteRace(t *testing.T) {
	m, _, root := newRepairTestManager(t)
	if _, err := m.RegisterPlatformRuntime(platformCapsRequest()); err != nil {
		t.Fatal(err)
	}
	input := filepath.Join(root, "song.wav")
	if err := os.WriteFile(input, []byte("audio placeholder"), 0o644); err != nil {
		t.Fatal(err)
	}
	outDir := filepath.Join(root, "out")
	result, err := m.Enqueue(ToolEnqueueRequest{
		Kind: "convert", Inputs: []string{input}, OutputDir: outDir,
		Options: ToolOptions{Format: "wav"},
	})
	if err != nil {
		t.Fatal(err)
	}
	jobID := result.Jobs[0].ID
	claim, err := m.ClaimNext()
	if err != nil || claim == nil {
		t.Fatalf("claim = %+v, %v", claim, err)
	}
	canceled, err := m.Cancel(jobID)
	if err != nil {
		t.Fatalf("cancel: %v", err)
	}
	if canceled.ID != jobID || canceled.Status != ToolStatusRunning || !canceled.CancelRequested {
		t.Fatalf("cancel response = %+v", canceled)
	}
	if latest, _ := m.Job(jobID); !latest.CancelRequested || latest.Status != ToolStatusRunning {
		t.Fatalf("cancel request not visible to worker: %+v", latest)
	}
	// Even if the worker raced and wrote a file, completion resolves canceled.
	if err := os.WriteFile(claim.OutputPath, []byte("partial"), 0o644); err != nil {
		t.Fatal(err)
	}
	final, err := m.ExternalToolComplete(jobID, claim.OutputPath, nil)
	if err != nil || final.Status != ToolStatusCanceled || final.ErrorKind != "canceled" {
		t.Fatalf("canceled completion = %+v, %v", final, err)
	}
}

func TestPlatformRuntimeProgressClampsAndRejectsUnknown(t *testing.T) {
	m, _, root := newRepairTestManager(t)
	if _, err := m.RegisterPlatformRuntime(platformCapsRequest()); err != nil {
		t.Fatal(err)
	}
	input := filepath.Join(root, "x.wav")
	if err := os.WriteFile(input, []byte("audio"), 0o644); err != nil {
		t.Fatal(err)
	}
	res, err := m.Enqueue(ToolEnqueueRequest{Kind: "convert", Inputs: []string{input}, Options: ToolOptions{Format: "wav"}, OutputDir: filepath.Join(root, "out")})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := m.ExternalToolProgress(res.Jobs[0].ID, 0.5); err == nil {
		t.Fatal("progress before claim must be rejected")
	}
	if _, err := m.ClaimNext(); err != nil {
		t.Fatal(err)
	}
	if job, err := m.ExternalToolProgress(res.Jobs[0].ID, 2.0); err != nil || job.Progress != 0.99 {
		t.Fatalf("clamped progress = %+v, %v", job, err)
	}
}
