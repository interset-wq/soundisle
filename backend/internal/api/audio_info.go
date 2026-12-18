package api

import (
	"encoding/binary"
	"io"
	"math"
	"os"
	"strings"

	"github.com/jfreymuth/oggvorbis"
	"github.com/mewkiz/flac"
)

// probeAudioInfo reads the track length and average bitrate from the file
// header. The library fills these fields during a scan: agents compare
// duration/bitrate to tell a downloaded version from a wrong one, and the UI
// shows them in the song list. Decoding the whole file would be far too slow
// for a startup scan, so only containers that expose the numbers up front are
// probed; unknown formats keep zero values instead of a guessed number.
func probeAudioInfo(path string, size int64) (durationSeconds, bitrateKbps int) {
	seconds := 0.0
	switch strings.ToLower(extOf(path)) {
	case ".flac":
		seconds = flacSeconds(path)
	case ".ogg", ".opus":
		seconds = oggSeconds(path)
	case ".wav":
		seconds = wavSeconds(path)
	case ".mp3":
		seconds = mp3Seconds(path)
	}
	if seconds <= 0 || math.IsNaN(seconds) || math.IsInf(seconds, 0) {
		return 0, 0
	}
	durationSeconds = int(math.Round(seconds))
	if durationSeconds <= 0 {
		durationSeconds = 1
	}
	if size > 0 {
		bitrateKbps = int(size * 8 / int64(durationSeconds) / 1000)
	}
	return durationSeconds, bitrateKbps
}

func extOf(path string) string {
	if i := strings.LastIndexByte(path, '.'); i >= 0 {
		return path[i:]
	}
	return ""
}

func flacSeconds(path string) float64 {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	stream, err := flac.New(f)
	if err != nil {
		return 0
	}
	if stream.Info.SampleRate == 0 {
		return 0
	}
	return float64(stream.Info.NSamples) / float64(stream.Info.SampleRate)
}

func oggSeconds(path string) float64 {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	reader, err := oggvorbis.NewReader(f)
	if err != nil || reader.SampleRate() <= 0 {
		return 0
	}
	return float64(reader.Length()) / float64(reader.SampleRate())
}

func wavSeconds(path string) float64 {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	header := make([]byte, 12)
	if _, err := io.ReadFull(f, header); err != nil {
		return 0
	}
	if string(header[0:4]) != "RIFF" || string(header[8:12]) != "WAVE" {
		return 0
	}
	rate, channels, bits := 0, 0, 0
	var dataBytes int64
	offset := int64(12)
	for offset+8 <= fileSize(f) {
		chunk := make([]byte, 8)
		if _, err := f.ReadAt(chunk, offset); err != nil {
			break
		}
		size := int64(binary.LittleEndian.Uint32(chunk[4:8]))
		offset += 8
		switch string(chunk[0:4]) {
		case "fmt ":
			body := make([]byte, size)
			if size >= 16 {
				if _, err := f.ReadAt(body, offset); err == nil {
					channels = int(binary.LittleEndian.Uint16(body[2:4]))
					rate = int(binary.LittleEndian.Uint32(body[4:8]))
					bits = int(binary.LittleEndian.Uint16(body[14:16]))
				}
			}
		case "data":
			dataBytes = size
		}
		offset += size
		if offset%2 == 1 {
			offset++
		}
		if dataBytes > 0 && rate > 0 {
			break
		}
	}
	bytesPerFrame := int64(channels * bits / 8)
	if rate <= 0 || bytesPerFrame <= 0 || dataBytes <= 0 {
		return 0
	}
	return float64(dataBytes) / (float64(rate) * float64(bytesPerFrame))
}

func fileSize(f *os.File) int64 {
	if info, err := f.Stat(); err == nil {
		return info.Size()
	}
	return 0
}

// --- MP3 ------------------------------------------------------------------

const mp3ProbeWindow = 128 * 1024

type mpegFrameHeader struct {
	valid           bool
	sampleRate      int
	bitrateKbps     int
	samplesPerFrame int
	mono            bool
	mpeg1           bool
}

// plausibleDuration rejects durations whose implied average bitrate is outside
// what any MPEG layer III stream can carry (8..640 kbps). False-positive frame
// headers — artwork or lyric bytes that happen to contain "Xing" — otherwise
// produce absurd values like a 200-minute song for a 3-minute file.
func plausibleDuration(seconds, size float64) bool {
	if seconds <= 0 {
		return false
	}
	kbps := size * 8 / seconds / 1000
	return kbps >= 8 && kbps <= 640
}

// mp3Seconds walks ID3v2 and the first MPEG frame, using a Xing/Info frame
// count when present and the CBR bitrate otherwise. MP3 has no global header,
// so this is the cheapest accurate-enough estimate.
func mp3Seconds(path string) float64 {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	size := fileSize(f)
	offset := int64(0)
	id3 := make([]byte, 10)
	if n, _ := f.ReadAt(id3, 0); n == 10 && string(id3[0:3]) == "ID3" {
		tagSize := int64(id3[6])<<21 | int64(id3[7])<<14 | int64(id3[8])<<7 | int64(id3[9])
		offset = 10 + tagSize
		if id3[5]&0x10 != 0 {
			offset += 10
		}
	}
	buf := make([]byte, mp3ProbeWindow)
	n, _ := f.ReadAt(buf, offset)
	buf = buf[:n]
	for i := 0; i+4 <= len(buf); i++ {
		h := parseMPEGHeader(buf[i : i+4])
		if !h.valid {
			continue
		}
		sideInfo := 32
		if h.mpeg1 && h.mono {
			sideInfo = 17
		} else if !h.mpeg1 && h.mono {
			sideInfo = 9
		} else if !h.mpeg1 {
			sideInfo = 17
		}
		xing := i + 4 + sideInfo
		if xing+8 <= len(buf) && (string(buf[xing:xing+4]) == "Xing" || string(buf[xing:xing+4]) == "Info") {
			flags := binary.BigEndian.Uint32(buf[xing+4 : xing+8])
			if flags&1 != 0 && xing+12 <= len(buf) {
				frames := binary.BigEndian.Uint32(buf[xing+8 : xing+12])
				if frames > 0 {
					seconds := float64(frames) * float64(h.samplesPerFrame) / float64(h.sampleRate)
					if plausibleDuration(seconds, float64(size)) {
						return seconds
					}
					// False Xing: keep scanning instead of returning a
					// frame count that implies an impossible bitrate.
				}
			}
		}
		if h.bitrateKbps > 0 {
			seconds := float64(size-offset-int64(i)) * 8 / (float64(h.bitrateKbps) * 1000)
			if plausibleDuration(seconds, float64(size)) {
				return seconds
			}
		}
	}
	return 0
}

func parseMPEGHeader(b []byte) mpegFrameHeader {
	if len(b) < 4 || b[0] != 0xFF || b[1]&0xE0 != 0xE0 {
		return mpegFrameHeader{}
	}
	versionBits := (b[1] >> 3) & 0x3
	layerBits := (b[1] >> 1) & 0x3
	bitrateIndex := int(b[2] >> 4)
	rateIndex := int((b[2] >> 2) & 0x3)
	// Layer III only: the library's .mp3 files use it, and guessing another
	// layer would produce a wrong length.
	if versionBits == 1 || layerBits != 1 || bitrateIndex == 0 || bitrateIndex == 15 || rateIndex == 3 {
		return mpegFrameHeader{}
	}
	h := mpegFrameHeader{mono: (b[3]>>6)&0x3 == 3}
	if versionBits == 3 {
		h.mpeg1 = true
		h.sampleRate = [3]int{44100, 48000, 32000}[rateIndex]
		h.bitrateKbps = [15]int{0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320}[bitrateIndex]
		h.samplesPerFrame = 1152
	} else {
		h.sampleRate = [3]int{22050, 24000, 16000}[rateIndex]
		if versionBits == 0 {
			h.sampleRate = [3]int{11025, 12000, 8000}[rateIndex]
		}
		h.bitrateKbps = [15]int{0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160}[bitrateIndex]
		h.samplesPerFrame = 576
	}
	h.valid = h.sampleRate > 0 && h.bitrateKbps > 0
	return h
}
