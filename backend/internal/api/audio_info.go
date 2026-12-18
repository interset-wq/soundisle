package api

import (
	"bytes"
	"encoding/binary"
	"io"
	"math"
	"os"
	"strings"

	"github.com/jfreymuth/oggvorbis"
	"github.com/mewkiz/flac"
)

// readAtomBytes returns the full body of an atom (header included).
func readAtomBytes(f *os.File, atom atomRange) ([]byte, error) {
	buf := make([]byte, atom.end-atom.start)
	_, err := f.ReadAt(buf, atom.start)
	return buf, err
}

// probeAudioInfo reads the track length and average bitrate from the file
// header. The library fills these fields during a scan: agents compare
// duration/bitrate to tell a downloaded version from a wrong one, and the UI
// shows them in the song list. Decoding the whole file would be far too slow
// for a startup scan, so only containers that expose the numbers up front are
// probed; unknown formats keep zero values instead of a guessed number.
func probeAudioInfo(path string, size int64) (durationSeconds, bitrateKbps int) {
	seconds := 0.0
	switch audioKind(path) {
	case ".flac":
		seconds = flacSeconds(path)
	case ".ogg", ".opus":
		seconds = oggSeconds(path)
	case ".wav":
		seconds = wavSeconds(path)
	case ".m4a":
		seconds = m4aSeconds(path)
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

// audioKind sniffs the container magic instead of trusting the extension:
// files from the wild are sometimes mislabelled (a FLAC named .mp3), and the
// extension-based probe would then parse compressed bytes as MPEG frames and
// report a bogus length. Falls back to the extension when no known magic is
// present.
func audioKind(path string) string {
	f, err := os.Open(path)
	if err == nil {
		defer f.Close()
		head := make([]byte, 12)
		n, _ := io.ReadFull(f, head)
		if n >= 4 {
			switch {
			case string(head[0:4]) == "fLaC":
				return ".flac"
			case string(head[0:4]) == "OggS":
				return ".ogg"
			case n >= 8 && string(head[4:8]) == "ftyp":
				return ".m4a"
			case n >= 12 && string(head[0:4]) == "RIFF" && string(head[8:12]) == "WAVE":
				return ".wav"
			case string(head[0:3]) == "ID3" ||
				(head[0] == 0xFF && head[1]&0xE0 == 0xE0):
				return ".mp3"
			}
		}
	}
	return strings.ToLower(extOf(path))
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

// --- MP4/M4A ---------------------------------------------------------------

type atomRange struct{ start, end int64 }

// findAtom walks the atom chain in [start, end) looking for the named box.
func findAtom(f *os.File, start, end int64, name string) (atomRange, error) {
	offset := start
	for offset+8 <= end {
		head := make([]byte, 8)
		if _, err := f.ReadAt(head, offset); err != nil {
			return atomRange{}, err
		}
		size := int64(binary.BigEndian.Uint32(head[0:4]))
		if size == 1 {
			large := make([]byte, 8)
			if _, err := f.ReadAt(large, offset+8); err != nil {
				return atomRange{}, err
			}
			size = int64(binary.BigEndian.Uint64(large))
		}
		if size < 8 {
			return atomRange{}, io.ErrUnexpectedEOF
		}
		if string(head[4:8]) == name {
			return atomRange{start: offset, end: offset + size}, nil
		}
		offset += size
	}
	return atomRange{}, io.ErrUnexpectedEOF
}

// m4aSeconds walks the top-level atoms to moov, then reads mvhd's timescale
// and duration. Both the v0 and v1 mvhd layouts are handled; anything else
// returns 0 so the song keeps no guessed length.
func m4aSeconds(path string) float64 {
	f, err := os.Open(path)
	if err != nil {
		return 0
	}
	defer f.Close()
	size := fileSize(f)
	moov, err := findAtom(f, 0, size, "moov")
	if err != nil {
		return 0
	}
	if mvhd, err := findAtom(f, moov.start+8, moov.end, "mvhd"); err == nil {
		if seconds := headerSeconds(f, mvhd); seconds > 0 {
			return seconds
		}
	}
	// 碎片化封装（流式下载常见）的 mvhd duration 常为 0，真实时长只能从
	// 各 moof 的 trun 样本时长累加；媒体时基则取自 mdhd。
	timescale := uint64(0)
	for _, trak := range findAtoms(f, moov.start+8, moov.end, "trak") {
		if mdia, err := findAtom(f, trak.start+8, trak.end, "mdia"); err == nil {
			if mdhd, err := findAtom(f, mdia.start+8, mdia.end, "mdhd"); err == nil {
				v := make([]byte, 32)
				if _, err := f.ReadAt(v, mdhd.start+8); err == nil {
					var ts uint64
					if v[0] == 1 {
						ts = uint64(binary.BigEndian.Uint32(v[20:24]))
					} else {
						ts = uint64(binary.BigEndian.Uint32(v[12:16]))
					}
					if ts > 0 {
						timescale = ts
					}
				}
			}
		}
	}
	if timescale == 0 {
		return 0
	}
	samples, ticks, accounted := fragmentSampleTicks(f, size)
	if accounted == samples && ticks > 0 {
		return float64(ticks) / float64(timescale)
	}
	// 该封装完全没有写入样本时长：若编码是 AAC-LC（每样本 1024 ticks），
	// 用总样本数推算；其它编码不猜。
	if samples > 0 {
		if moovBytes, err := readAtomBytes(f, moov); err == nil &&
			bytes.Contains(moovBytes, []byte("mp4a")) {
			return float64(samples*1024) / float64(timescale)
		}
	}
	return 0
}

// fragmentSampleTicks walks every moof box and returns the total sample count,
// the summed media ticks, and how many samples actually carried a duration
// (via per-sample fields or the tfhd default).
func fragmentSampleTicks(f *os.File, size int64) (samples, ticks, accounted uint64) {
	var defaultDuration uint32
	offset := int64(0)
	for offset+8 <= size {
		head := make([]byte, 8)
		if _, err := f.ReadAt(head, offset); err != nil {
			return samples, ticks, accounted
		}
		boxSize := int64(binary.BigEndian.Uint32(head[0:4]))
		typ := string(head[4:8])
		if boxSize < 8 {
			return samples, ticks, accounted
		}
		if typ == "moof" {
			s, t, a := moofSampleTicks(f, offset, offset+boxSize, &defaultDuration)
			samples += s
			ticks += t
			accounted += a
		}
		offset += boxSize
	}
	return samples, ticks, accounted
}

// findAtoms returns every atom named name in [start, end).
func findAtoms(f *os.File, start, end int64, name string) []atomRange {
	var out []atomRange
	offset := start
	for offset+8 <= end {
		head := make([]byte, 8)
		if _, err := f.ReadAt(head, offset); err != nil {
			return out
		}
		size := int64(binary.BigEndian.Uint32(head[0:4]))
		typ := string(head[4:8])
		if size < 8 {
			return out
		}
		if typ == name {
			out = append(out, atomRange{start: offset, end: offset + size})
		}
		offset += size
	}
	return out
}

// headerSeconds converts an mvhd-like header body into seconds.
func headerSeconds(f *os.File, atom atomRange) float64 {
	v := make([]byte, 32)
	if _, err := f.ReadAt(v, atom.start+8); err != nil {
		return 0
	}
	var timescale, duration uint64
	if v[0] == 1 {
		timescale = uint64(binary.BigEndian.Uint32(v[20:24]))
		duration = binary.BigEndian.Uint64(v[24:32])
	} else {
		timescale = uint64(binary.BigEndian.Uint32(v[12:16]))
		duration = uint64(binary.BigEndian.Uint32(v[16:20]))
	}
	if timescale == 0 {
		return 0
	}
	return float64(duration) / float64(timescale)
}

// moofSampleTicks walks a moof's children (traf → tfhd/trun) and returns the
// total sample count plus the summed media ticks and how many samples
// actually carried a duration (via per-sample fields or the tfhd default).
func moofSampleTicks(f *os.File, start, end int64, defaultDuration *uint32) (samples, total, accounted uint64) {
	offset := start + 8
	for offset+8 <= end {
		head := make([]byte, 8)
		if _, err := f.ReadAt(head, offset); err != nil {
			return samples, total, accounted
		}
		boxSize := int64(binary.BigEndian.Uint32(head[0:4]))
		typ := string(head[4:8])
		if boxSize < 8 {
			return samples, total, accounted
		}
		switch typ {
		case "traf":
			s, t, a := moofSampleTicks(f, offset, offset+boxSize, defaultDuration)
			samples += s
			total += t
			accounted += a
		case "tfhd":
			v := make([]byte, boxSize-8)
			if _, err := f.ReadAt(v, offset+8); err == nil && len(v) >= 8 {
				flags := binary.BigEndian.Uint32(v[0:4]) & 0xFFFFFF
				p := 4
				if flags&0x1 != 0 {
					p += 8
				}
				if flags&0x2 != 0 {
					p += 4
				}
				if flags&0x8 != 0 {
					if p+4 <= len(v) {
						*defaultDuration = binary.BigEndian.Uint32(v[p : p+4])
					}
					p += 4
				}
				if flags&0x10 != 0 {
					p += 4
				}
				if flags&0x20 != 0 {
					p += 4
				}
			}
		case "trun":
			v := make([]byte, boxSize-8)
			if _, err := f.ReadAt(v, offset+8); err == nil && len(v) >= 8 {
				flags := binary.BigEndian.Uint32(v[0:4]) & 0xFFFFFF
				count := int(binary.BigEndian.Uint32(v[4:8]))
				p := 8
				if flags&0x1 != 0 {
					p += 4
				}
				if flags&0x4 != 0 {
					p += 4
				}
				stride := 0
				if flags&0x100 != 0 {
					stride += 4
				}
				if flags&0x200 != 0 {
					stride += 4
				}
				if flags&0x400 != 0 {
					stride += 4
				}
				if flags&0x800 != 0 {
					stride += 4
				}
				if flags&0x100 != 0 {
					for i := 0; i < count && p+4 <= len(v); i++ {
						total += uint64(binary.BigEndian.Uint32(v[p : p+4]))
						p += stride
					}
					accounted += uint64(count)
				} else if *defaultDuration > 0 {
					total += uint64(*defaultDuration) * uint64(count)
					accounted += uint64(count)
				}
				samples += uint64(count)
			}
		}
		offset += boxSize
	}
	return samples, total, accounted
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
