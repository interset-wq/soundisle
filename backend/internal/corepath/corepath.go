// Package corepath centralizes where Soundisle keeps its data directory and
// the small discovery file that lets tools find a running core without
// scraping `ps` or `ss` output.
package corepath

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"time"
)

// Discovery is written by the core once it starts listening and removed when
// it exits. It is intentionally small and stable: agents and the CLI only need
// the base URL and token to talk to the HTTP API.
type Discovery struct {
	Port      int       `json:"port"`
	Token     string    `json:"token"`
	PID       int       `json:"pid"`
	BaseURL   string    `json:"baseUrl"`
	DataDir   string    `json:"dataDir,omitempty"`
	Version   string    `json:"version,omitempty"`
	ManagedBy string    `json:"managedBy,omitempty"`
	StartedAt time.Time `json:"startedAt,omitempty"`
}

// DataDir returns the directory used when the core is started without an
// explicit --data-dir. SOUNDISLE_DATA_DIR wins so scripts and tests can keep
// their state isolated.
func DataDir() string {
	if dir := os.Getenv("SOUNDISLE_DATA_DIR"); dir != "" {
		return dir
	}
	if dir, err := os.UserConfigDir(); err == nil && dir != "" {
		return filepath.Join(dir, "Soundisle")
	}
	return filepath.Join(".", "data")
}

// CLIDataDir is the default data directory for a core started by the CLI. It
// is deliberately separate from the desktop app's directory: both would
// otherwise write the same state file if the app is launched while a
// CLI-managed core is still running. Downloads still land in the shared public
// Music folder, so the library remains common.
func CLIDataDir() string {
	if dir := os.Getenv("SOUNDISLE_DATA_DIR"); dir != "" {
		return dir
	}
	if runtime.GOOS == "linux" {
		base := os.Getenv("XDG_DATA_HOME")
		if base == "" {
			if home, err := os.UserHomeDir(); err == nil && home != "" {
				base = filepath.Join(home, ".local", "share")
			}
		}
		if base != "" {
			return filepath.Join(base, "soundisle", "cli")
		}
	}
	if dir, err := os.UserConfigDir(); err == nil && dir != "" {
		return filepath.Join(dir, "soundisle", "cli")
	}
	return filepath.Join(".", ".soundisle", "cli")
}

// StateDir is where the discovery file lives. It follows the XDG state
// convention on Linux and falls back to the user config directory elsewhere.
func StateDir() string {
	if dir := os.Getenv("SOUNDISLE_STATE_DIR"); dir != "" {
		return dir
	}
	if runtime.GOOS == "linux" {
		if dir := os.Getenv("XDG_STATE_HOME"); dir != "" {
			return filepath.Join(dir, "soundisle")
		}
		if home, err := os.UserHomeDir(); err == nil && home != "" {
			return filepath.Join(home, ".local", "state", "soundisle")
		}
	}
	if dir, err := os.UserConfigDir(); err == nil && dir != "" {
		return filepath.Join(dir, "soundisle")
	}
	return filepath.Join(".", ".soundisle")
}

// DiscoveryFile is the absolute path of the discovery JSON document.
func DiscoveryFile() string {
	return filepath.Join(StateDir(), "core.json")
}

// WriteDiscovery atomically writes the document with owner-only permissions
// because it contains the API token.
func WriteDiscovery(d Discovery) (string, error) {
	path := DiscoveryFile()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return "", err
	}
	if d.StartedAt.IsZero() {
		d.StartedAt = time.Now()
	}
	raw, err := json.MarshalIndent(d, "", "  ")
	if err != nil {
		return "", err
	}
	raw = append(raw, '\n')
	tmp, err := os.CreateTemp(filepath.Dir(path), "core-*.json")
	if err != nil {
		return "", err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if err := tmp.Chmod(0o600); err != nil {
		tmp.Close()
		return "", err
	}
	if _, err := tmp.Write(raw); err != nil {
		tmp.Close()
		return "", err
	}
	if err := tmp.Close(); err != nil {
		return "", err
	}
	if err := os.Rename(tmpName, path); err != nil {
		// Windows cannot rename over an existing file.
		if removeErr := os.Remove(path); removeErr == nil {
			if retryErr := os.Rename(tmpName, path); retryErr == nil {
				return path, nil
			}
		}
		return "", err
	}
	return path, nil
}

// ReadDiscovery loads the discovery file and validates that it has the fields
// needed to reach the API.
func ReadDiscovery() (Discovery, error) {
	raw, err := os.ReadFile(DiscoveryFile())
	if err != nil {
		return Discovery{}, err
	}
	var d Discovery
	if err := json.Unmarshal(raw, &d); err != nil {
		return Discovery{}, fmt.Errorf("invalid discovery file: %w", err)
	}
	if d.BaseURL == "" || d.Token == "" {
		return Discovery{}, errors.New("discovery file is missing baseUrl or token")
	}
	return d, nil
}

// RemoveDiscovery deletes the file only when it still belongs to pid. A stale
// process must not remove the file written by a newer instance.
func RemoveDiscovery(pid int) {
	path := DiscoveryFile()
	d, err := ReadDiscovery()
	if err != nil {
		return
	}
	if pid > 0 && d.PID != pid {
		return
	}
	_ = os.Remove(path)
}
