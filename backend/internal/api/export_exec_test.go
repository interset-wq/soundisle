package api

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/guohuiyuan/music-lib/model"
)

func makeExportTone(t *testing.T, path string, seconds int, codecArgs ...string) {
	t.Helper()
	args := []string{"-y", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", fmt.Sprintf("sine=frequency=440:duration=%d:sample_rate=44100", seconds),
		"-ac", "2"}
	args = append(args, codecArgs...)
	args = append(args, path)
	if out, err := exec.Command("ffmpeg", args...).CombinedOutput(); err != nil {
		t.Fatalf("ffmpeg fixture %s: %v: %s", path, err, out)
	}
}

func makeExportCover(t *testing.T, path string) {
	t.Helper()
	out, err := exec.Command("ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "color=c=red:s=64x64", "-frames:v", "1", path).CombinedOutput()
	if err != nil {
		t.Fatalf("ffmpeg cover: %v: %s", err, out)
	}
}

func waitExportJob(t *testing.T, m *ExportManager, id string, timeout time.Duration) ExportJob {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		job, ok := m.Get(id)
		if ok && exportTerminal(job.Status) {
			return job
		}
		time.Sleep(50 * time.Millisecond)
	}
	job, _ := m.Get(id)
	t.Fatalf("export job %s did not finish in %s: %+v", id, timeout, job)
	return ExportJob{}
}

type ffprobeTestInfo struct {
	Format struct {
		FormatName string            `json:"format_name"`
		Duration   string            `json:"duration"`
		BitRate    string            `json:"bit_rate"`
		Tags       map[string]string `json:"tags"`
	} `json:"format"`
	Streams []struct {
		CodecType   string            `json:"codec_type"`
		CodecName   string            `json:"codec_name"`
		SampleRate  string            `json:"sample_rate"`
		Channels    int               `json:"channels"`
		Disposition map[string]int    `json:"disposition"`
		Tags        map[string]string `json:"tags"`
	} `json:"streams"`
}

func ffprobeTestFile(t *testing.T, path string) ffprobeTestInfo {
	t.Helper()
	out, err := exec.Command("ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path).Output()
	if err != nil {
		t.Fatalf("ffprobe %s: %v", path, err)
	}
	var info ffprobeTestInfo
	if err := json.Unmarshal(out, &info); err != nil {
		t.Fatalf("decode ffprobe: %v\n%s", err, out)
	}
	return info
}

func assertMP3CBR(t *testing.T, path string, wantKbps, wantRate, wantChannels int) {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	offset := 0
	if len(data) >= 10 && string(data[:3]) == "ID3" {
		if data[3] != 3 {
			t.Fatalf("ID3 major version = %d, want 3", data[3])
		}
		size := int(data[6]&0x7f)<<21 | int(data[7]&0x7f)<<14 | int(data[8]&0x7f)<<7 | int(data[9]&0x7f)
		offset = 10 + size
	} else {
		t.Fatalf("missing ID3v2.3 header in %s", path)
	}
	frames := 0
	for offset+4 <= len(data) && frames < 6 {
		h := parseMPEGHeader(data[offset : offset+4])
		if !h.valid || !h.mpeg1 {
			t.Fatalf("frame %d at %d invalid: %+v", frames, offset, h)
		}
		if h.bitrateKbps != wantKbps {
			t.Fatalf("frame %d bitrate = %d, want %d (CBR)", frames, h.bitrateKbps, wantKbps)
		}
		if h.sampleRate != wantRate {
			t.Fatalf("frame %d sample rate = %d, want %d", frames, h.sampleRate, wantRate)
		}
		if wantChannels == 2 && h.mono {
			t.Fatalf("frame %d is mono, want stereo", frames)
		}
		frameLen := 144 * h.bitrateKbps * 1000 / h.sampleRate
		frameLen += int((data[offset+2] >> 1) & 1)
		if frameLen <= 4 {
			t.Fatalf("invalid frame length %d", frameLen)
		}
		offset += frameLen
		frames++
	}
	if frames < 3 {
		t.Fatalf("only %d MPEG frames verified", frames)
	}
}

func TestExportUniversalMP3TranscodeCoverLyricsManifest(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	work := t.TempDir()
	source := filepath.Join(work, "source.ogg")
	makeExportTone(t, source, 2, "-c:a", "libvorbis", "-q:a", "5")
	cover := filepath.Join(work, "source.cover.jpg")
	makeExportCover(t, cover)
	lrcPath := filepath.Join(work, "source.lrc")
	if err := os.WriteFile(lrcPath, []byte("[00:00.50]测试歌词\n[00:01.00]第二行\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	song := model.Song{
		ID: "local:" + source, Source: "local", Name: "晴天", Artist: "周杰伦", Album: "叶惠美",
		Duration: 2, Ext: "ogg", Link: source,
		Extra: map[string]string{"path": source, "provider_field": "keep-me"},
	}
	dest := filepath.Join(work, "TF 卡")
	job, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 192, To: dest, Name: "TF 卡导出",
		Songs: []model.Song{song}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("create export: %v", err)
	}
	if job.Status != ExportStatusDone || job.Summary.Done != 1 || job.Summary.Failed != 0 {
		t.Fatalf("job = %+v", job)
	}
	if len(job.Items) != 1 {
		t.Fatalf("items = %+v", job.Items)
	}
	item := job.Items[0]
	if item.Decision != "transcode" || item.TargetFormat != "mp3" || item.SourceFormat != "ogg" ||
		!strings.Contains(item.DecisionReason, "format ogg -> mp3") {
		t.Fatalf("item decision = %+v", item)
	}
	if item.OutputRel != "01 - 周杰伦 - 晴天.mp3" || item.OutputPath == "" || item.OutputBytes <= 0 ||
		!item.CoverEmbedded || item.LyricsRel != "01 - 周杰伦 - 晴天.lrc" {
		t.Fatalf("item output = %+v", item)
	}
	if job.ManifestRel == "" || job.ManifestTxtRel == "" || job.PlaylistRel == "" ||
		job.ManifestPath == "" || job.ManifestTxtPath == "" || job.PlaylistPath == "" {
		t.Fatalf("job metadata paths = %+v", job)
	}
	if job.EstimatedBytes <= 0 || job.ActualBytes <= 0 || job.Summary.OutputBytes <= 0 {
		t.Fatalf("job sizes estimated=%d actual=%d summary=%+v", job.EstimatedBytes, job.ActualBytes, job.Summary)
	}
	if data, err := os.ReadFile(item.OutputPath); err != nil || len(data) == 0 {
		t.Fatalf("missing output mp3: %v", err)
	}
	info := ffprobeTestFile(t, item.OutputPath)
	if !strings.Contains(info.Format.FormatName, "mp3") {
		t.Fatalf("format = %q", info.Format.FormatName)
	}
	if info.Format.Tags["title"] != "晴天" || info.Format.Tags["artist"] != "周杰伦" || info.Format.Tags["album"] != "叶惠美" {
		t.Fatalf("tags = %+v", info.Format.Tags)
	}
	audioSeen, coverSeen := false, false
	for _, stream := range info.Streams {
		switch stream.CodecType {
		case "audio":
			audioSeen = true
			if stream.CodecName != "mp3" || stream.SampleRate != "44100" || stream.Channels != 2 {
				t.Fatalf("audio stream = %+v", stream)
			}
		case "video":
			if stream.Disposition["attached_pic"] == 1 || stream.CodecName == "mjpeg" {
				coverSeen = true
			}
		}
	}
	if !audioSeen || !coverSeen {
		t.Fatalf("streams audio=%v cover=%v: %+v", audioSeen, coverSeen, info.Streams)
	}
	bitrate, _ := strconv.Atoi(info.Format.BitRate)
	if bitrate < 180000 || bitrate > 205000 {
		t.Fatalf("mp3 bitrate = %d, want about 192000", bitrate)
	}
	assertMP3CBR(t, item.OutputPath, 192, 44100, 2)
	if lrc, err := os.ReadFile(filepath.Join(dest, item.LyricsRel)); err != nil || !strings.Contains(string(lrc), "测试歌词") {
		t.Fatalf("lrc = %q err=%v", lrc, err)
	}
	m3u, err := os.ReadFile(job.PlaylistPath)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(m3u), "#EXTM3U") || !strings.Contains(string(m3u), "#EXTINF:2,周杰伦 - 晴天") ||
		!strings.Contains(string(m3u), item.OutputRel) {
		t.Fatalf("m3u = %s", m3u)
	}
	manifestRaw, err := os.ReadFile(job.ManifestPath)
	if err != nil {
		t.Fatal(err)
	}
	var manifest exportManifest
	if err := json.Unmarshal(manifestRaw, &manifest); err != nil {
		t.Fatalf("manifest json: %v\n%s", err, manifestRaw)
	}
	if manifest.JobID != job.ID || len(manifest.Items) != 1 || manifest.Items[0].OutputRel != item.OutputRel ||
		manifest.Items[0].Song == nil || manifest.Items[0].Song.Extra["provider_field"] != "keep-me" {
		t.Fatalf("manifest = %+v", manifest)
	}
	manifestTxt, err := os.ReadFile(job.ManifestTxtPath)
	if err != nil || !strings.Contains(string(manifestTxt), "01 - 周杰伦 - 晴天.mp3") {
		t.Fatalf("manifest text = %s err=%v", manifestTxt, err)
	}
	entries, _ := os.ReadDir(dest)
	for _, entry := range entries {
		if strings.Contains(entry.Name(), ".part") || strings.HasPrefix(entry.Name(), ".soundisle") {
			t.Fatalf("temp file left behind: %s", entry.Name())
		}
	}

	// Existing files are never overwritten when a new export targets the same folder.
	second, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 192, To: dest, Name: "TF 卡导出", Songs: []model.Song{song}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("second export: %v", err)
	}
	if second.Status != ExportStatusDone || len(second.Items) != 1 {
		t.Fatalf("second export job = %+v", second)
	}
	if second.Items[0].OutputRel == item.OutputRel || !strings.Contains(second.Items[0].OutputRel, "(2)") {
		t.Fatalf("second export overwrote/collided path: %q vs %q", second.Items[0].OutputRel, item.OutputRel)
	}
	firstBytes, _ := os.ReadFile(item.OutputPath)
	if len(firstBytes) == 0 {
		t.Fatal("original output changed")
	}
}

func TestExportPassthroughRetagAndFormatProbe(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	work := t.TempDir()
	// Source MP3 already at the target compact profile with matching ID3v2.3 tags
	// and no requested cover -> passthrough bytes.
	passSrc := filepath.Join(work, "pass.mp3")
	makeExportTone(t, passSrc, 2, "-c:a", "libmp3lame", "-b:a", "128k",
		"-id3v2_version", "3", "-write_id3v1", "0",
		"-metadata", "title=晴天", "-metadata", "artist=周杰伦", "-metadata", "album=叶惠美")
	info, err := probeExportAudio(passSrc)
	if err != nil {
		t.Fatalf("source probe: %v", err)
	}
	if info.Ext != "mp3" || info.SampleRate != 44100 || info.Channels != 2 ||
		info.ID3Version != 3 || info.Title != "晴天" || info.Artist != "周杰伦" {
		t.Fatalf("source probe = %+v", info)
	}
	song := model.Song{ID: "local:" + passSrc, Source: "local", Name: "晴天", Artist: "周杰伦", Album: "叶惠美", Duration: 2, Ext: "mp3", Extra: map[string]string{"path": passSrc}}
	dest := filepath.Join(work, "out-pass")
	noCover := false
	job, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 128, To: dest, EmbedCover: &noCover,
		Songs: []model.Song{song}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("passthrough export: %v", err)
	}
	if job.Status != ExportStatusDone || len(job.Items) != 1 {
		t.Fatalf("passthrough job = %+v", job)
	}
	if job.Items[0].Decision != "passthrough" {
		t.Fatalf("decision = %+v", job.Items[0])
	}
	srcBytes, _ := os.ReadFile(passSrc)
	outBytes, _ := os.ReadFile(job.Items[0].OutputPath)
	if !bytes.Equal(srcBytes, outBytes) {
		t.Fatal("passthrough output is not byte-identical to source")
	}
	if job.Items[0].OutputBytes != int64(len(srcBytes)) {
		t.Fatalf("output bytes = %d, source = %d", job.Items[0].OutputBytes, len(srcBytes))
	}

	// Same bitrate/format but missing tags -> stream-copy retag, not transcode.
	untagged := filepath.Join(work, "untagged.mp3")
	makeExportTone(t, untagged, 2, "-c:a", "libmp3lame", "-b:a", "128k")
	untaggedSong := model.Song{ID: "local:" + untagged, Source: "local", Name: "晴天", Artist: "周杰伦", Album: "叶惠美", Duration: 2, Ext: "mp3", Extra: map[string]string{"path": untagged}}
	retagDest := filepath.Join(work, "out-retag")
	retagJob, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 128, To: retagDest, EmbedCover: &noCover,
		Songs: []model.Song{untaggedSong}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("retag export: %v", err)
	}
	if retagJob.Status != ExportStatusDone {
		t.Fatalf("retag job = %+v", retagJob)
	}
	retagItem := retagJob.Items[0]
	if retagItem.Decision != "retag" {
		t.Fatalf("retag decision = %+v", retagItem)
	}
	retagInfo := ffprobeTestFile(t, retagItem.OutputPath)
	if retagInfo.Format.Tags["title"] != "晴天" || retagInfo.Format.Tags["artist"] != "周杰伦" {
		t.Fatalf("retag tags = %+v", retagInfo.Format.Tags)
	}
	assertMP3CBR(t, retagItem.OutputPath, 128, 44100, 2)
	if retagItem.OutputBytes != int64(len(srcBytes)) && retagItem.OutputBytes <= 0 {
		t.Fatalf("retag output bytes = %d", retagItem.OutputBytes)
	}

	// Synthetic OGG/M4A/FLAC/WAV/MP3 fixtures probe and choose transcode paths.
	formats := []struct {
		name string
		path string
		args []string
		ext  string
	}{
		{"ogg", filepath.Join(work, "probe.ogg"), []string{"-c:a", "libvorbis", "-q:a", "4"}, "ogg"},
		{"m4a", filepath.Join(work, "probe.m4a"), []string{"-c:a", "aac", "-b:a", "128k"}, "m4a"},
		{"flac", filepath.Join(work, "probe.flac"), []string{"-c:a", "flac"}, "flac"},
		{"wav", filepath.Join(work, "probe.wav"), []string{"-c:a", "pcm_s16le"}, "wav"},
		{"mp3", filepath.Join(work, "probe.mp3"), []string{"-c:a", "libmp3lame", "-b:a", "320k"}, "mp3"},
	}
	opts := ExportOptions{Preset: "tf-card-mp3", Format: "mp3", Lossy: true, BitrateKbps: 192,
		SampleRate: 44100, Channels: "stereo", TagVersion: "ID3v2.3", EmbedCover: false, SidecarLyrics: false}
	for _, tc := range formats {
		makeExportTone(t, tc.path, 1, tc.args...)
		probed, err := probeExportAudio(tc.path)
		if err != nil {
			t.Fatalf("%s probe: %v", tc.name, err)
		}
		if probed.Ext != tc.ext || probed.DurationMs <= 0 || probed.FileSize <= 0 {
			t.Fatalf("%s probe = %+v", tc.name, probed)
		}
		decision, reason := decideExportAudio(song, probed, opts, "")
		if decision != "transcode" {
			t.Fatalf("%s -> mp3 decision = %s (%s), want transcode", tc.name, decision, reason)
		}
	}
}

func TestExportPartialFailureRetryResume(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	work := t.TempDir()
	valid := filepath.Join(work, "valid.wav")
	makeExportTone(t, valid, 1, "-c:a", "pcm_s16le")
	missing := filepath.Join(work, "missing.wav")
	validSong := model.Song{ID: "local:" + valid, Source: "local", Name: "Valid", Artist: "Tester", Album: "A", Duration: 1, Ext: "wav", Extra: map[string]string{"path": valid}}
	missingSong := model.Song{ID: "local:" + missing, Source: "local", Name: "Missing", Artist: "Tester", Album: "A", Duration: 1, Ext: "wav", Extra: map[string]string{"path": missing}}
	dest := filepath.Join(work, "resume-out")
	job, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 192, To: dest,
		Songs: []model.Song{validSong, missingSong}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("partial export: %v", err)
	}
	if job.Status != ExportStatusPartial || job.Summary.Done != 1 || job.Summary.Failed != 1 {
		t.Fatalf("partial job = %+v", job)
	}
	validItem := job.Items[0]
	missingItem := job.Items[1]
	if validItem.Status != ExportStatusDone || missingItem.Status != ExportStatusFailed || missingItem.Code != "file_missing" {
		t.Fatalf("partial items = %+v", job.Items)
	}
	if validItem.Index != 1 || missingItem.Index != 2 {
		t.Fatalf("partial indexes = %+v", job.Items)
	}
	before, err := os.ReadFile(validItem.OutputPath)
	if err != nil {
		t.Fatal(err)
	}
	statBefore, err := os.Stat(validItem.OutputPath)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(dest, validItem.OutputRel)); err != nil {
		t.Fatal(err)
	}

	// Fix the missing source and retry only the failed item. The already
	// exported file must keep its bytes and timestamp.
	if err := os.MkdirAll(filepath.Dir(missing), 0o755); err != nil {
		t.Fatal(err)
	}
	makeExportTone(t, missing, 1, "-c:a", "pcm_s16le")
	retried, err := s.Exports.Retry(job.ID)
	if err != nil {
		t.Fatalf("retry: %v", err)
	}
	if retried.Status != ExportStatusQueued {
		t.Fatalf("retry status = %s", retried.Status)
	}
	again := waitExportJob(t, s.Exports, job.ID, 60*time.Second)
	if again.Status != ExportStatusDone || again.Summary.Done != 2 || again.Summary.Failed != 0 {
		t.Fatalf("resumed job = %+v", again)
	}
	if again.Items[0].Attempts != 0 || again.Items[1].Attempts != 1 {
		t.Fatalf("attempts = %+v", again.Items)
	}
	after, err := os.ReadFile(again.Items[0].OutputPath)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(before, after) {
		t.Fatal("retry modified an already exported file")
	}
	statAfter, _ := os.Stat(again.Items[0].OutputPath)
	if statAfter == nil || !statAfter.ModTime().Equal(statBefore.ModTime()) || statAfter.Size() != statBefore.Size() {
		t.Fatalf("retry overwrote existing output: before=%+v after=%+v", statBefore, statAfter)
	}
	if _, err := os.Stat(again.Items[1].OutputPath); err != nil {
		t.Fatalf("retried missing item output absent: %v", err)
	}
	if again.Items[1].OutputRel != "02 - Tester - Missing.mp3" {
		t.Fatalf("retried output rel = %q", again.Items[1].OutputRel)
	}
	if again.ManifestRel == "" || again.ManifestRel == job.ManifestRel {
		t.Fatalf("manifest paths old=%q new=%q", job.ManifestRel, again.ManifestRel)
	}
	if _, err := os.Stat(filepath.Join(dest, job.ManifestRel)); err != nil {
		t.Fatalf("old manifest should remain untouched: %v", err)
	}
	entries, _ := os.ReadDir(dest)
	for _, entry := range entries {
		if strings.Contains(entry.Name(), ".part") || strings.HasPrefix(entry.Name(), ".soundisle") {
			t.Fatalf("temp file left behind: %s", entry.Name())
		}
	}
	if _, err := s.Exports.Retry(job.ID); err == nil {
		t.Fatal("retrying a completed export with no failed items must fail")
	}
}

func TestExportCancelRunningDownloadAndRetryResumes(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	work := t.TempDir()
	mp3Path := filepath.Join(work, "slow.mp3")
	makeExportTone(t, mp3Path, 3, "-c:a", "libmp3lame", "-b:a", "128k",
		"-id3v2_version", "3", "-write_id3v1", "0",
		"-metadata", "title=晴天", "-metadata", "artist=周杰伦", "-metadata", "album=叶惠美")
	payload, _ := os.ReadFile(mp3Path)
	var mu sync.Mutex
	slow := true
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		isSlow := slow
		mu.Unlock()
		w.Header().Set("Content-Length", strconv.Itoa(len(payload)))
		w.Header().Set("Content-Type", "audio/mpeg")
		if !isSlow {
			_, _ = w.Write(payload)
			return
		}
		flusher, _ := w.(http.Flusher)
		for offset := 0; offset < len(payload); offset += 512 {
			select {
			case <-r.Context().Done():
				return
			default:
			}
			end := offset + 512
			if end > len(payload) {
				end = len(payload)
			}
			if _, err := w.Write(payload[offset:end]); err != nil {
				return
			}
			if flusher != nil {
				flusher.Flush()
			}
			time.Sleep(60 * time.Millisecond)
		}
	}))
	defer server.Close()
	hook := func(source string) (*provider, error) {
		if source != "qq" {
			return &provider{id: source, name: source, search: func(string) ([]model.Song, error) { return nil, nil }}, nil
		}
		return &provider{
			id: source, name: "QQ",
			search: func(string) ([]model.Song, error) { return nil, nil },
			availableQualities: func() ([]model.AudioQualityOption, error) {
				return []model.AudioQualityOption{{Value: model.AudioQualityStandard, Label: "Standard", Format: "mp3", Bitrate: 128}}, nil
			},
			downloadURL: func(*model.Song) (string, error) { return server.URL + "/slow.mp3", nil },
			downloadURLWithQuality: func(*model.Song, string) (string, error) {
				return server.URL + "/slow.mp3", nil
			},
		}, nil
	}
	s.providerHook = hook
	s.Streams.providerHook = hook
	s.Qualities = NewQualityCatalog(s.provider)
	s.Streams.SetQualityCatalog(s.Qualities)
	song := model.Song{ID: "qq-cancel", Source: "qq", Name: "晴天", Artist: "周杰伦", Album: "叶惠美", Duration: 3, Ext: "mp3", Bitrate: 128}
	dest := filepath.Join(work, "cancel-out")
	job, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 128, To: dest, Songs: []model.Song{song}, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("queue export: %v", err)
	}
	if job.Status != ExportStatusQueued {
		t.Fatalf("queued status = %s", job.Status)
	}
	deadline := time.Now().Add(10 * time.Second)
	sawDownloading := false
	for time.Now().Before(deadline) {
		current, ok := s.Exports.Get(job.ID)
		if ok && len(current.Items) == 1 {
			if current.Items[0].Status == "downloading" || current.Items[0].DownloadTaskID != "" {
				sawDownloading = true
				break
			}
			if exportTerminal(current.Status) {
				t.Fatalf("export finished before cancel: %+v", current)
			}
		}
		time.Sleep(30 * time.Millisecond)
	}
	if !sawDownloading {
		t.Fatalf("export never entered downloading stage: %+v", func() ExportJob { j, _ := s.Exports.Get(job.ID); return j }())
	}
	canceled, err := s.Exports.Cancel(job.ID)
	if err != nil {
		t.Fatalf("cancel export: %v", err)
	}
	if canceled.Status != ExportStatusCanceled || canceled.Summary.Canceled != 1 {
		t.Fatalf("canceled job = %+v", canceled)
	}
	if _, err := os.Stat(dest); !os.IsNotExist(err) {
		// Destination may exist only if something was written; cancellation in
		// the download stage must not leave exported audio behind.
		entries, _ := os.ReadDir(dest)
		for _, entry := range entries {
			if strings.HasSuffix(entry.Name(), ".mp3") || strings.Contains(entry.Name(), ".part") {
				t.Fatalf("canceled export left file %s", entry.Name())
			}
		}
	}

	// Let the same job retry once the source is fast again; it resumes and completes.
	mu.Lock()
	slow = false
	mu.Unlock()
	retried, err := s.Exports.Retry(job.ID)
	if err != nil {
		t.Fatalf("retry canceled export: %v", err)
	}
	if retried.Status != ExportStatusQueued {
		t.Fatalf("retried status = %s", retried.Status)
	}
	final := waitExportJob(t, s.Exports, job.ID, 60*time.Second)
	if final.Status != ExportStatusDone || final.Summary.Done != 1 || final.Summary.Canceled != 0 {
		t.Fatalf("resumed export = %+v", final)
	}
	if final.Items[0].Attempts != 1 || final.Items[0].Decision != "passthrough" {
		t.Fatalf("resumed item = %+v", final.Items[0])
	}
	if _, err := os.Stat(final.Items[0].OutputPath); err != nil {
		t.Fatalf("resumed output missing: %v", err)
	}
}

func TestExportOnlinePrefersDirectMP3TierAndTranscodesOGGOnce(t *testing.T) {
	requireFFmpeg(t)
	s := newExportTestService(t)
	work := t.TempDir()
	mp3Path := filepath.Join(work, "tier.mp3")
	makeExportTone(t, mp3Path, 2, "-c:a", "libmp3lame", "-b:a", "128k",
		"-id3v2_version", "3", "-write_id3v1", "0",
		"-metadata", "title=晴天", "-metadata", "artist=周杰伦", "-metadata", "album=叶惠美")
	oggPath := filepath.Join(work, "tier.ogg")
	makeExportTone(t, oggPath, 2, "-c:a", "libvorbis", "-q:a", "5")
	mp3Bytes, _ := os.ReadFile(mp3Path)
	oggBytes, _ := os.ReadFile(oggPath)
	var mu sync.Mutex
	var requested []string
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		requested = append(requested, r.URL.Path)
		mu.Unlock()
		switch r.URL.Path {
		case "/standard.mp3":
			_, _ = w.Write(mp3Bytes)
		case "/ultra.ogg":
			_, _ = w.Write(oggBytes)
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	hook := func(source string) (*provider, error) {
		switch source {
		case "qq":
			return &provider{
				id: source, name: "QQ",
				search: func(string) ([]model.Song, error) { return nil, nil },
				availableQualities: func() ([]model.AudioQualityOption, error) {
					return []model.AudioQualityOption{
						{Value: model.AudioQualityUltra, Label: "Ultra", Format: "ogg", Bitrate: 640, VIP: true},
						{Value: model.AudioQualityStandard, Label: "Standard", Format: "mp3", Bitrate: 128},
					}, nil
				},
				downloadURL: func(*model.Song) (string, error) { return server.URL + "/ultra.ogg", nil },
				downloadURLWithQuality: func(_ *model.Song, quality string) (string, error) {
					if quality == string(model.AudioQualityStandard) {
						return server.URL + "/standard.mp3", nil
					}
					return server.URL + "/ultra.ogg", nil
				},
			}, nil
		case "kugou":
			return &provider{
				id: source, name: "Kugou",
				search: func(string) ([]model.Song, error) { return nil, nil },
				availableQualities: func() ([]model.AudioQualityOption, error) {
					return []model.AudioQualityOption{
						{Value: model.AudioQualityUltra, Label: "Ultra", Format: "ogg", Bitrate: 640},
					}, nil
				},
				downloadURL: func(*model.Song) (string, error) { return server.URL + "/ultra.ogg", nil },
				downloadURLWithQuality: func(_ *model.Song, quality string) (string, error) {
					return server.URL + "/ultra.ogg", nil
				},
			}, nil
		default:
			return &provider{id: source, name: source}, nil
		}
	}
	s.providerHook = hook
	s.Streams.providerHook = hook
	s.Qualities = NewQualityCatalog(s.provider)
	s.Streams.SetQualityCatalog(s.Qualities)
	noCover := false
	dest := filepath.Join(work, "online-out")
	qqSong := model.Song{ID: "qq-1", Source: "qq", Name: "晴天", Artist: "周杰伦", Album: "叶惠美", Duration: 2, Ext: "mp3", Bitrate: 128}
	job, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 128, To: dest, EmbedCover: &noCover,
		Songs: []model.Song{qqSong}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("online export: %v", err)
	}
	if job.Status != ExportStatusDone || len(job.Items) != 1 {
		t.Fatalf("online job = %+v", job)
	}
	item := job.Items[0]
	if item.Decision != "passthrough" {
		t.Fatalf("direct mp3 tier should passthrough after matching tags: %+v", item)
	}
	if item.DownloadQuality == nil || item.DownloadQuality.ChosenTier != string(model.AudioQualityStandard) ||
		item.DownloadQuality.SourceFormat != "mp3" {
		t.Fatalf("download quality report = %+v", item.DownloadQuality)
	}
	mu.Lock()
	paths := append([]string(nil), requested...)
	mu.Unlock()
	if len(paths) != 1 || paths[0] != "/standard.mp3" {
		t.Fatalf("requested URLs = %v, want only /standard.mp3 (direct tier preferred over OGG)", paths)
	}
	outBytes, _ := os.ReadFile(item.OutputPath)
	if !bytes.Equal(outBytes, mp3Bytes) {
		t.Fatal("direct mp3 tier output differs from served mp3")
	}

	// An OGG-only source is downloaded once and transcoded once to MP3.
	requested = nil
	dest2 := filepath.Join(work, "online-ogg-out")
	kgSong := model.Song{ID: "kg-1", Source: "kugou", Name: "晴天", Artist: "周杰伦", Album: "叶惠美", Duration: 2, Ext: "ogg"}
	job2, err := s.Exports.CreateExport(context.Background(), ExportRequest{
		Preset: "tf-card-mp3", Bitrate: 128, To: dest2, EmbedCover: &noCover,
		Songs: []model.Song{kgSong}, Wait: true, TimeoutSeconds: 60,
	})
	if err != nil {
		t.Fatalf("ogg export: %v", err)
	}
	if job2.Status != ExportStatusDone || len(job2.Items) != 1 {
		t.Fatalf("ogg job = %+v", job2)
	}
	item2 := job2.Items[0]
	if item2.Decision != "transcode" || item2.SourceFormat != "ogg" || item2.TargetFormat != "mp3" {
		t.Fatalf("ogg item = %+v", item2)
	}
	if item2.DownloadQuality == nil || item2.DownloadQuality.ChosenTier != string(model.AudioQualityUltra) {
		t.Fatalf("ogg download quality = %+v", item2.DownloadQuality)
	}
	mu.Lock()
	paths = append([]string(nil), requested...)
	mu.Unlock()
	if len(paths) != 1 || paths[0] != "/ultra.ogg" {
		t.Fatalf("ogg requested URLs = %v", paths)
	}
	assertMP3CBR(t, item2.OutputPath, 128, 44100, 2)
	if _, err := os.Stat(item2.OutputPath); err != nil {
		t.Fatalf("mp3 output missing: %v", err)
	}
	if strings.HasSuffix(strings.ToLower(item2.OutputRel), ".ogg") {
		t.Fatalf("universal export left an OGG name: %q", item2.OutputRel)
	}
}
