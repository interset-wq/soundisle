// Package mediaexec locates the ffmpeg/ffprobe binaries used by the core.
//
// Desktop bundles ship an LGPL ffmpeg next to the Go sidecar. Resolution is
// deterministic: an explicit environment override wins, then the bundled copy,
// then ffmpeg on PATH. Mobile builds have neither and simply report not found.
package mediaexec

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
)

const (
	EnvFFmpeg  = "SOUNDISLE_FFMPEG"
	EnvFFprobe = "SOUNDISLE_FFPROBE"

	SourceBundled = "bundled"
	SourceSystem  = "system"
	SourceEnv     = "env"
)

// Binary is one resolved executable and where it came from.
type Binary struct {
	Path   string
	Source string
}

// ErrNotFound is returned when no usable binary exists.
var ErrNotFound = errors.New("ffmpeg not found")

// FFmpeg resolves ffmpeg with the desktop bundle taking precedence over PATH.
func FFmpeg() (Binary, error) {
	return findFFmpegFor(executableDir(), exec.LookPath)
}

// FFprobe resolves ffprobe, preferring the sibling of the resolved ffmpeg so a
// bundled or overridden pair always stays together.
func FFprobe() (Binary, error) {
	return findFFprobeFor(executableDir(), exec.LookPath)
}

func executableDir() string {
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	if resolved, err := filepath.EvalSymlinks(exe); err == nil {
		exe = resolved
	}
	return filepath.Dir(exe)
}

func findFFmpegFor(exeDir string, lookPath func(string) (string, error)) (Binary, error) {
	if bin, ok := envBinary(EnvFFmpeg, "ffmpeg"); ok {
		return bin, nil
	}
	if bin, ok := bundledBinary("ffmpeg", exeDir); ok {
		return bin, nil
	}
	if lookPath != nil {
		if path, err := lookPath("ffmpeg"); err == nil && path != "" {
			return Binary{Path: path, Source: SourceSystem}, nil
		}
	}
	return Binary{}, ErrNotFound
}

func findFFprobeFor(exeDir string, lookPath func(string) (string, error)) (Binary, error) {
	if bin, ok := envBinary(EnvFFprobe, "ffprobe"); ok {
		return bin, nil
	}
	if ffmpeg, err := findFFmpegFor(exeDir, lookPath); err == nil {
		sibling := filepath.Join(filepath.Dir(ffmpeg.Path), binaryName("ffprobe"))
		if regularFile(sibling) {
			return Binary{Path: sibling, Source: ffmpeg.Source}, nil
		}
	}
	if bin, ok := bundledBinary("ffprobe", exeDir); ok {
		return bin, nil
	}
	if lookPath != nil {
		if path, err := lookPath("ffprobe"); err == nil && path != "" {
			return Binary{Path: path, Source: SourceSystem}, nil
		}
	}
	return Binary{}, ErrNotFound
}

func envBinary(envName, name string) (Binary, bool) {
	value := os.Getenv(envName)
	if value == "" {
		return Binary{}, false
	}
	path := value
	if info, err := os.Stat(path); err == nil && info.IsDir() {
		path = filepath.Join(path, binaryName(name))
	}
	if regularFile(path) {
		return Binary{Path: path, Source: SourceEnv}, true
	}
	return Binary{}, false
}

func bundledBinary(name, exeDir string) (Binary, bool) {
	if exeDir == "" {
		return Binary{}, false
	}
	file := binaryName(name)
	candidates := []string{
		filepath.Join(exeDir, "ffmpeg", "bin", file),
		filepath.Join(exeDir, "ffmpeg", file),
		filepath.Join(exeDir, "data", "ffmpeg", "bin", file),
		filepath.Join(exeDir, "data", "ffmpeg", file),
		filepath.Join(exeDir, "..", "Resources", "ffmpeg", "bin", file),
	}
	for _, candidate := range candidates {
		if regularFile(candidate) {
			return Binary{Path: filepath.Clean(candidate), Source: SourceBundled}, true
		}
	}
	return Binary{}, false
}

func binaryName(name string) string {
	if runtime.GOOS == "windows" {
		return name + ".exe"
	}
	return name
}

func regularFile(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}
