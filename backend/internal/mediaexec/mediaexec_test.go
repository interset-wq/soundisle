package mediaexec

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func writeFile(t *testing.T, path string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("x"), 0o755); err != nil {
		t.Fatal(err)
	}
}

func TestBundledBinaryWinsOverSystemPath(t *testing.T) {
	exeDir := t.TempDir()
	bundled := filepath.Join(exeDir, "ffmpeg", "bin", binaryName("ffmpeg"))
	probe := filepath.Join(exeDir, "ffmpeg", "bin", binaryName("ffprobe"))
	writeFile(t, bundled)
	writeFile(t, probe)
	t.Setenv(EnvFFmpeg, "")
	t.Setenv(EnvFFprobe, "")

	got, err := findFFmpegFor(exeDir, func(string) (string, error) {
		return "/usr/bin/ffmpeg", nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if got.Path != bundled || got.Source != SourceBundled {
		t.Fatalf("ffmpeg = %+v, want bundled %s", got, bundled)
	}
	gotProbe, err := findFFprobeFor(exeDir, func(string) (string, error) {
		return "/usr/bin/ffprobe", nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if gotProbe.Path != probe || gotProbe.Source != SourceBundled {
		t.Fatalf("ffprobe = %+v, want bundled %s", gotProbe, probe)
	}
}

func TestSystemBinaryIsAcceptedAsFallback(t *testing.T) {
	exeDir := t.TempDir()
	t.Setenv(EnvFFmpeg, "")
	t.Setenv(EnvFFprobe, "")

	got, err := findFFmpegFor(exeDir, func(name string) (string, error) {
		if name == "ffmpeg" {
			return "/opt/bin/ffmpeg", nil
		}
		return "", errors.New("missing")
	})
	if err != nil {
		t.Fatal(err)
	}
	if got.Path != "/opt/bin/ffmpeg" || got.Source != SourceSystem {
		t.Fatalf("ffmpeg = %+v, want system fallback", got)
	}
}

func TestEnvOverrideWinsAndProbeStaysSibling(t *testing.T) {
	exeDir := t.TempDir()
	writeFile(t, filepath.Join(exeDir, "ffmpeg", "bin", binaryName("ffmpeg")))
	customDir := t.TempDir()
	custom := filepath.Join(customDir, "my-ffmpeg")
	customProbe := filepath.Join(customDir, binaryName("ffprobe"))
	writeFile(t, custom)
	writeFile(t, customProbe)
	t.Setenv(EnvFFmpeg, custom)
	t.Setenv(EnvFFprobe, "")

	got, err := findFFmpegFor(exeDir, func(string) (string, error) {
		return "/usr/bin/ffmpeg", nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if got.Path != custom || got.Source != SourceEnv {
		t.Fatalf("ffmpeg = %+v, want env override", got)
	}
	gotProbe, err := findFFprobeFor(exeDir, func(string) (string, error) {
		return "/usr/bin/ffprobe", nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if gotProbe.Path != customProbe || gotProbe.Source != SourceEnv {
		t.Fatalf("ffprobe = %+v, want env sibling %s", gotProbe, customProbe)
	}
}

func TestEnvOverrideAcceptsDirectory(t *testing.T) {
	dir := t.TempDir()
	target := filepath.Join(dir, binaryName("ffmpeg"))
	writeFile(t, target)
	t.Setenv(EnvFFmpeg, dir)

	got, err := findFFmpegFor(t.TempDir(), nil)
	if err != nil {
		t.Fatal(err)
	}
	if got.Path != target {
		t.Fatalf("path = %q, want %q", got.Path, target)
	}
}

func TestMissingBinaryReportsNotFound(t *testing.T) {
	t.Setenv(EnvFFmpeg, "")
	_, err := findFFmpegFor(t.TempDir(), func(string) (string, error) {
		return "", errors.New("not found")
	})
	if !errors.Is(err, ErrNotFound) {
		t.Fatalf("err = %v, want ErrNotFound", err)
	}
}
