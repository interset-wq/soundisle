package api

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

// toolError carries a stable error kind plus a user-facing Chinese reason.
type toolError struct {
	kind    string
	message string
}

func (e *toolError) Error() string { return e.message }

func newToolError(kind, message string) error { return &toolError{kind: kind, message: message} }

type toolRunResult struct {
	Output string
	Notes  []string
}

// execute runs one job's ffmpeg command, writing to a hidden temp file in the
// output directory and renaming it into place only after ffmpeg succeeds.
func (m *ToolJobManager) execute(ctx context.Context, job ToolJob, progress func(float64)) (toolRunResult, error) {
	caps := m.Capabilities(false)
	if !caps.FFmpegAvailable || caps.FFmpegPath == "" {
		return toolRunResult{}, newToolError("missing_ffmpeg", "未找到 ffmpeg，请使用桌面安装包或安装 ffmpeg 后重试")
	}
	input := job.Input
	info, err := os.Stat(input)
	if err != nil || info.IsDir() {
		return toolRunResult{}, newToolError("io", "输入文件不存在")
	}
	spec, ok := formatSpecFor(job.Options.Format)
	if !ok {
		return toolRunResult{}, newToolError("unsupported", "不支持的输出格式")
	}
	outputState, found := formatOutputState(caps, spec.ID)
	if !found || !outputState.Available {
		reason := "当前 ffmpeg 不支持该输出格式"
		if found && outputState.Reason != "" {
			reason = outputState.Reason
		}
		return toolRunResult{}, newToolError("unsupported", reason)
	}
	encoder := outputState.Encoder

	stem := strings.TrimSuffix(filepath.Base(input), filepath.Ext(input))
	baseName := ""
	progressMs := int64(0)
	resolvedDuration := false
	notes := []string{}

	args := []string{"-nostdin", "-y", "-hide_banner", "-loglevel", "error", "-progress", "pipe:1", "-nostats"}
	switch job.Kind {
	case "convert":
		baseName = sanitizeFilename(stem) + "." + spec.ID
		progressMs = probeDurationMs(input)
		resolvedDuration = true
		args = append(args, "-i", input, "-map", "0:a:0", "-map", "0:v:0?")
		args = append(args, toolCoverArgs(spec, &notes)...)
		if job.Options.SampleRate > 0 {
			args = append(args, "-ar", strconv.Itoa(job.Options.SampleRate))
		}
		switch job.Options.Channels {
		case "mono":
			args = append(args, "-ac", "1")
		case "stereo":
			args = append(args, "-ac", "2")
		}
		args = append(args, toolCodecArgs(spec, encoder, job.Options.BitrateKbps)...)
	case "trim":
		clipMs := job.Options.EndMs - job.Options.StartMs
		if clipMs <= 0 {
			return toolRunResult{}, newToolError("unsupported", "选区为空")
		}
		if !resolvedDuration {
			progressMs = int64(clipMs)
		}
		baseName = sanitizeFilename(stem) + " - 剪辑." + spec.ID
		startSec := formatToolSeconds(job.Options.StartMs)
		clipSec := formatToolSeconds(clipMs)
		args = append(args, "-ss", startSec, "-i", input, "-t", clipSec, "-map", "0:a:0", "-map", "0:v:0?")
		args = append(args, toolCoverArgs(spec, &notes)...)
		if filters := trimFadeFilters(job.Options, clipMs); filters != "" {
			args = append(args, "-af", filters)
		}
		args = append(args, toolCodecArgs(spec, encoder, job.Options.BitrateKbps)...)
	case "extract":
		title := strings.TrimSpace(job.Options.Title)
		if title == "" {
			title = stem
		}
		baseName = sanitizeFilename(title) + "." + spec.ID
		progressMs = probeDurationMs(input)
		args = append(args, "-i", input, "-vn", "-map", fmt.Sprintf("0:a:%d", job.Options.Track))
		args = append(args, "-map_metadata", "0")
		args = append(args, "-metadata", "title="+title)
		args = append(args, toolCodecArgs(spec, encoder, job.Options.BitrateKbps)...)
	default:
		return toolRunResult{}, newToolError("unsupported", "不支持的工具类型")
	}

	outDir := filepath.Clean(job.OutputDir)
	if outDir == "" || outDir == "." {
		return toolRunResult{}, newToolError("io", "输出目录无效")
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		return toolRunResult{}, newToolError("io", "无法创建输出目录："+err.Error())
	}
	finalPath := uniquePath(filepath.Join(outDir, baseName))
	if filepath.Clean(filepath.Dir(finalPath)) != outDir {
		return toolRunResult{}, newToolError("io", "输出路径超出输出目录")
	}
	tmpPath := filepath.Join(outDir, "."+newToolID("")+"."+spec.ID)
	args = append(args, tmpPath)

	runCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	cmd := exec.CommandContext(runCtx, caps.FFmpegPath, args...)
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return toolRunResult{}, newToolError("io", "无法读取 ffmpeg 输出："+err.Error())
	}
	if err := cmd.Start(); err != nil {
		return toolRunResult{}, newToolError("io", "无法启动 ffmpeg："+err.Error())
	}

	durationSec := float64(progressMs) / 1000
	lastReported := -1.0
	scanner := bufio.NewScanner(stdout)
	scanner.Buffer(make([]byte, 64*1024), 1024*1024)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		var raw string
		switch {
		case strings.HasPrefix(line, "out_time_us="):
			raw = strings.TrimPrefix(line, "out_time_us=")
		case strings.HasPrefix(line, "out_time_ms="):
			// ffmpeg's out_time_ms is documented as microseconds as well.
			raw = strings.TrimPrefix(line, "out_time_ms=")
		default:
			continue
		}
		value, err := strconv.ParseInt(strings.TrimSpace(raw), 10, 64)
		if err != nil || value < 0 || durationSec <= 0 {
			continue
		}
		p := float64(value) / 1e6 / durationSec
		if p > 0.99 {
			p = 0.99
		}
		if p-lastReported >= 0.01 {
			lastReported = p
			progress(p)
		}
	}
	waitErr := cmd.Wait()
	if waitErr != nil || ctx.Err() != nil {
		_ = os.Remove(tmpPath)
		if ctx.Err() != nil {
			if errors.Is(ctx.Err(), context.DeadlineExceeded) {
				return toolRunResult{}, newToolError("timeout", "处理超时")
			}
			return toolRunResult{}, newToolError("canceled", "已取消")
		}
		kind, message := classifyFFmpegFailure(stderr.String(), waitErr)
		return toolRunResult{}, newToolError(kind, message)
	}
	if err := os.Rename(tmpPath, finalPath); err != nil {
		_ = os.Remove(tmpPath)
		return toolRunResult{}, newToolError("io", "无法写入输出文件："+err.Error())
	}
	progress(1)
	return toolRunResult{Output: finalPath, Notes: notes}, nil
}

func toolCodecArgs(spec toolFormatSpec, encoder string, bitrateKbps int) []string {
	if bitrateKbps <= 0 {
		bitrateKbps = 192
	}
	switch spec.ID {
	case "mp3":
		return []string{"-c:a", "libmp3lame", "-b:a", fmt.Sprintf("%dk", bitrateKbps)}
	case "m4a":
		return []string{"-c:a", "aac", "-b:a", fmt.Sprintf("%dk", bitrateKbps)}
	case "ogg":
		if encoder == "vorbis" {
			return []string{"-c:a", "vorbis", "-strict", "-2", "-b:a", fmt.Sprintf("%dk", bitrateKbps)}
		}
		return []string{"-c:a", "libvorbis", "-b:a", fmt.Sprintf("%dk", bitrateKbps)}
	case "flac":
		return []string{"-c:a", "flac"}
	case "wav":
		return []string{"-c:a", "pcm_s16le"}
	}
	return nil
}

// toolCoverArgs maps metadata and (where the container allows it) embedded
// cover art. Formats that cannot carry a cover get a result note instead of a
// silent drop.
func toolCoverArgs(spec toolFormatSpec, notes *[]string) []string {
	if spec.SupportsCover {
		return []string{"-map_metadata", "0", "-c:v", "copy", "-disposition:v", "attached_pic"}
	}
	*notes = append(*notes, spec.Label+" 不支持内嵌封面，已省略封面")
	return []string{"-map_metadata", "0"}
}

func formatToolSeconds(ms int) string {
	return strconv.FormatFloat(float64(ms)/1000, 'f', 3, 64)
}

func trimFadeFilters(opts ToolOptions, clipMs int) string {
	parts := make([]string, 0, 2)
	if opts.FadeInMs > 0 {
		parts = append(parts, fmt.Sprintf("afade=t=in:st=0:d=%s", formatToolSeconds(opts.FadeInMs)))
	}
	if opts.FadeOutMs > 0 {
		startMs := clipMs - opts.FadeOutMs
		if startMs < 0 {
			startMs = 0
		}
		parts = append(parts, fmt.Sprintf("afade=t=out:st=%s:d=%s", formatToolSeconds(startMs), formatToolSeconds(opts.FadeOutMs)))
	}
	return strings.Join(parts, ",")
}

func classifyFFmpegFailure(stderr string, waitErr error) (string, string) {
	lower := strings.ToLower(stderr)
	last := lastNonEmptyLine(stderr)
	if len(last) > 300 {
		last = last[:300]
	}
	detail := ""
	if last != "" {
		detail = "：" + last
	} else if waitErr != nil {
		detail = "：" + waitErr.Error()
	}
	if containsAny(lower,
		"invalid data found", "moov atom not found", "error while decoding",
		"corrupt", "invalid nal", "could not find codec parameters",
	) {
		return "corrupt", "输入文件损坏或无法解析" + detail
	}
	if containsAny(lower,
		"unknown encoder", "encoder not found", "does not support",
		"not currently supported in container", "codec not currently supported",
		"unable to find a suitable output format", "unrecognized option",
		"no decoder", "decoder (",
	) {
		return "unsupported", "不支持的目标格式或编码" + detail
	}
	return "io", "处理失败" + detail
}

func lastNonEmptyLine(text string) string {
	lines := strings.Split(text, "\n")
	for i := len(lines) - 1; i >= 0; i-- {
		if line := strings.TrimSpace(lines[i]); line != "" {
			return line
		}
	}
	return ""
}

func containsAny(haystack string, needles ...string) bool {
	for _, needle := range needles {
		if strings.Contains(haystack, needle) {
			return true
		}
	}
	return false
}
