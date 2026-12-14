package api

import (
	"bytes"
	"encoding/binary"
	"os"
	"path/filepath"
	"testing"
)

func TestProbeAudioInfoReadsWavHeader(t *testing.T) {
	buf := testWAVBytes(16000) // 1 second of 8 kHz mono 16-bit PCM

	path := filepath.Join(t.TempDir(), "tone.wav")
	if err := os.WriteFile(path, buf, 0o644); err != nil {
		t.Fatalf("write wav: %v", err)
	}
	duration, bitrate := probeAudioInfo(path, int64(len(buf)))
	if duration != 1 {
		t.Fatalf("duration = %d, want 1", duration)
	}
	if want := int(int64(len(buf)) * 8 / 1000); bitrate != want {
		t.Fatalf("bitrate = %d, want %d", bitrate, want)
	}
}

// testWAVBytes builds a RIFF/WAVE file with the given number of PCM bytes
// (8 kHz, mono, 16-bit) so duration is len(data)/16000 seconds.
func testWAVBytes(dataLen int) []byte {
	data := make([]byte, dataLen)
	var buf bytes.Buffer
	buf.WriteString("RIFF")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(36+len(data)))
	buf.WriteString("WAVE")
	buf.WriteString("fmt ")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(16))
	_ = binary.Write(&buf, binary.LittleEndian, uint16(1))     // PCM
	_ = binary.Write(&buf, binary.LittleEndian, uint16(1))     // mono
	_ = binary.Write(&buf, binary.LittleEndian, uint32(8000))  // sample rate
	_ = binary.Write(&buf, binary.LittleEndian, uint32(16000)) // byte rate
	_ = binary.Write(&buf, binary.LittleEndian, uint16(2))     // block align
	_ = binary.Write(&buf, binary.LittleEndian, uint16(16))    // bits
	buf.WriteString("data")
	_ = binary.Write(&buf, binary.LittleEndian, uint32(len(data)))
	buf.Write(data)
	return buf.Bytes()
}

func TestParseMPEGHeader(t *testing.T) {
	// MPEG1 Layer III, 128 kbps, 44.1 kHz, stereo.
	h := parseMPEGHeader([]byte{0xFF, 0xFB, 0x90, 0x00})
	if !h.valid || !h.mpeg1 || h.mono {
		t.Fatalf("unexpected header flags: %+v", h)
	}
	if h.bitrateKbps != 128 || h.sampleRate != 44100 || h.samplesPerFrame != 1152 {
		t.Fatalf("unexpected header values: %+v", h)
	}

	bad := parseMPEGHeader([]byte{0x00, 0x00, 0x00, 0x00})
	if bad.valid {
		t.Fatal("zero bytes must not parse as a frame header")
	}
}
