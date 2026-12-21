package headless

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/gopxl/beep/v2"
	"github.com/gopxl/beep/v2/flac"
	"github.com/gopxl/beep/v2/mp3"
	"github.com/gopxl/beep/v2/vorbis"
	"github.com/gopxl/beep/v2/wav"
	"github.com/interset-wq/soundisle/backend/internal/mediaexec"
)

var errNoFFmpeg = errors.New("ffmpeg not found")

// decodePath opens path with the pure-Go decoders. Formats without one (m4a,
// aac, wma, ape, opus...) are transcoded to PCM with ffmpeg when available:
// desktop packages bundle an LGPL binary next to the core, while development
// and headless setups fall back to ffmpeg on PATH.
func decodePath(path, dataDir string) (beep.StreamSeekCloser, beep.Format, error) {
	if strings.TrimSpace(path) == "" {
		return nil, beep.Format{}, errors.New("no audio file")
	}
	kind := detectKind(path)
	if kind != "" {
		if streamer, format, err := openKind(kind, path); err == nil {
			return streamer, format, nil
		}
	}
	wavPath, err := transcodeWav(path, dataDir)
	if err != nil {
		if errors.Is(err, errNoFFmpeg) {
			return nil, beep.Format{}, fmt.Errorf(
				"%s 需要 ffmpeg 解码：未找到 ffmpeg，请安装 ffmpeg 或改用 mp3/flac 音源",
				strings.ToUpper(strings.TrimPrefix(filepath.Ext(path), ".")),
			)
		}
		return nil, beep.Format{}, fmt.Errorf("外部解码失败：%w", err)
	}
	return openKind("wav", wavPath)
}

func openKind(kind, path string) (beep.StreamSeekCloser, beep.Format, error) {
	file, err := os.Open(path)
	if err != nil {
		return nil, beep.Format{}, err
	}
	switch kind {
	case "mp3":
		return mp3.Decode(file)
	case "flac":
		return flac.Decode(file)
	case "wav":
		return wav.Decode(file)
	case "ogg":
		return vorbis.Decode(file)
	}
	_ = file.Close()
	return nil, beep.Format{}, errors.New("unsupported audio format")
}

// detectKind trusts the extension first because cached provider streams carry
// one, then falls back to magic bytes for files the user dropped in manually.
func detectKind(path string) string {
	switch strings.ToLower(strings.TrimPrefix(filepath.Ext(path), ".")) {
	case "mp3":
		return "mp3"
	case "flac":
		return "flac"
	case "wav":
		return "wav"
	case "ogg":
		return "ogg"
	}
	file, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer file.Close()
	var head [12]byte
	if _, err := io.ReadFull(file, head[:]); err != nil {
		return ""
	}
	switch {
	case string(head[:3]) == "ID3", head[0] == 0xFF && head[1]&0xE0 == 0xE0:
		return "mp3"
	case string(head[:4]) == "fLaC":
		return "flac"
	case string(head[:4]) == "OggS":
		return "ogg"
	case string(head[:4]) == "RIFF":
		return "wav"
	}
	return ""
}

// transcodeWav converts an unsupported container to PCM. The result is cached
// next to the playback cache so seeking through a long track does not run
// ffmpeg again.
func transcodeWav(path, dataDir string) (string, error) {
	binary, err := mediaexec.FFmpeg()
	if err != nil {
		return "", errNoFFmpeg
	}
	info, err := os.Stat(path)
	if err != nil {
		return "", err
	}
	sum := sha1.Sum([]byte(fmt.Sprintf("%s|%d|%d", path, info.Size(), info.ModTime().Unix())))
	dir := filepath.Join(dataDir, "playback_cache")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	out := filepath.Join(dir, "decode-"+hex.EncodeToString(sum[:8])+".wav")
	if stat, err := os.Stat(out); err == nil && stat.Size() > 44 {
		return out, nil
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()
	partial := out + ".tmp"
	cmd := exec.CommandContext(ctx, binary.Path,
		"-nostdin", "-y", "-i", path,
		"-vn", "-ac", "2", "-ar", "44100", "-acodec", "pcm_s16le",
		"-f", "wav", partial,
	)
	output, err := cmd.CombinedOutput()
	if err != nil {
		_ = os.Remove(partial)
		return "", fmt.Errorf("ffmpeg: %v: %s", err, lastLine(string(output)))
	}
	if err := os.Rename(partial, out); err != nil {
		_ = os.Remove(partial)
		return "", err
	}
	return out, nil
}

func lastLine(text string) string {
	text = strings.TrimSpace(text)
	if at := strings.LastIndexByte(text, '\n'); at >= 0 {
		text = text[at+1:]
	}
	if len(text) > 200 {
		text = text[:200]
	}
	return text
}
