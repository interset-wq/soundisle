package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

type repeatStringFlag []string

func (r *repeatStringFlag) String() string { return strings.Join(*r, ",") }
func (r *repeatStringFlag) Set(value string) error {
	value = strings.TrimSpace(value)
	if value != "" {
		*r = append(*r, value)
	}
	return nil
}

func cmdExport(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 {
		printExportUsage(os.Stderr)
		return 2
	}
	switch args[0] {
	case "m3u":
		return cmdExportM3U(ctx, opts, args[1:])
	case "list", "jobs":
		return cmdExportList(ctx, opts)
	case "presets":
		return cmdExportPresets(ctx, opts, args[1:])
	case "show", "status":
		return cmdExportShow(ctx, opts, args[1:])
	case "cancel":
		return cmdExportCancel(ctx, opts, args[1:])
	case "retry":
		return cmdExportRetry(ctx, opts, args[1:])
	case "help", "-h", "--help":
		printExportUsage(os.Stdout)
		return 0
	}
	return cmdExportDevice(ctx, opts, args)
}

func parseExportSelectorFlag(kind, raw string) (map[string]string, error) {
	index := strings.IndexAny(raw, ":/")
	if index <= 0 || index >= len(raw)-1 {
		return nil, fmt.Errorf("%s must use source:id form (for example qq:pl_123)", kind)
	}
	source := strings.TrimSpace(raw[:index])
	id := strings.TrimSpace(raw[index+1:])
	if source == "" || id == "" {
		return nil, fmt.Errorf("%s must use source:id form", kind)
	}
	return map[string]string{"source": source, "id": id}, nil
}

func parseExportSelectorFlags(kind string, values []string) ([]map[string]string, error) {
	out := make([]map[string]string, 0, len(values))
	for _, raw := range values {
		selector, err := parseExportSelectorFlag(kind, raw)
		if err != nil {
			return nil, err
		}
		out = append(out, selector)
	}
	return out, nil
}

func cmdExportDevice(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("export", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	var target, preset, to, destination, name, layout, filenameTemplate string
	var bitrate, limit, historyLimit int
	var sources, quality, query, songJSON, songsJSON, text, m3uContent, libraryQuery string
	var idempotencyKey string
	var timeout int
	var embedCover, sidecarLyrics, playlistFile, stdinInput, dryRun, wait, continueOnError bool
	var ascii, allowInsufficient, library, downloads, queue, history bool
	var playlists, onlinePlaylists, toplists, albums, downloadIDs, localPaths, m3uPaths, urls repeatStringFlag

	fs.StringVar(&target, "target", "tf-card-mp3", "export preset: tf-card-mp3, tf-card-compact, mp3-hifi, m4a-advanced, flac-lossless or a custom preset")
	fs.StringVar(&preset, "preset", "", "alias for --target")
	fs.StringVar(&to, "to", "", "destination folder (for example E:\\Music or a TF card folder)")
	fs.StringVar(&destination, "destination", "", "alias for --to")
	fs.StringVar(&name, "name", "", "export name used for manifest/playlist files and playlist layout")
	fs.IntVar(&bitrate, "bitrate", 0, "lossy target bitrate in kbps (preset options, for example 128/192/256/320)")
	fs.StringVar(&layout, "layout", "", "folder layout: flat (default), artist_album or playlist")
	fs.StringVar(&filenameTemplate, "filename-template", "", "filename template, e.g. '{index} - {artist} - {title}'")
	fs.BoolVar(&embedCover, "embed-cover", true, "embed JPEG cover art when available (--embed-cover=false to disable)")
	fs.BoolVar(&sidecarLyrics, "sidecar-lyrics", true, "write .lrc lyrics sidecar when available (--sidecar-lyrics=false to disable)")
	fs.BoolVar(&playlistFile, "playlist-file", true, "write a relative .m3u8 playlist (--playlist-file=false to disable)")
	fs.BoolVar(&ascii, "ascii", false, "use ASCII-safe filenames for devices with limited menus")
	fs.BoolVar(&ascii, "ascii-filenames", false, "alias for --ascii")

	fs.StringVar(&query, "query", "", "single search query to resolve")
	fs.StringVar(&songJSON, "song-json", "", "explicit song object as JSON")
	fs.StringVar(&songsJSON, "songs-json", "", "batch song JSON array, '-' for stdin, or a file path")
	fs.BoolVar(&stdinInput, "stdin", false, "read batch song JSON from stdin (same as --songs-json -)")
	fs.Var(&playlists, "playlist", "local playlist/collection id or unique name (repeatable)")
	fs.Var(&playlists, "collection", "alias for --playlist")
	fs.Var(&onlinePlaylists, "online-playlist", "online playlist source:id (repeatable)")
	fs.Var(&toplists, "toplist", "chart source:id (repeatable)")
	fs.Var(&albums, "album", "album source:id (repeatable)")
	fs.Var(&downloadIDs, "download-id", "finished download task id (repeatable)")
	fs.BoolVar(&downloads, "downloads", false, "export all finished downloads whose files still exist")
	fs.BoolVar(&library, "library", false, "export the whole local library")
	fs.StringVar(&libraryQuery, "library-query", "", "filter local library songs when --library is set")
	fs.Var(&localPaths, "local-path", "local audio file path or local: song id (repeatable)")
	fs.Var(&m3uPaths, "m3u", "M3U/M3U8 file path on the core machine (repeatable)")
	fs.StringVar(&m3uContent, "m3u-content", "", "literal M3U/M3U8 playlist content")
	fs.StringVar(&text, "text", "", "pasted song list, one 'artist - title' per line")
	fs.Var(&urls, "url", "share link or supported music URL (repeatable)")
	fs.BoolVar(&history, "history", false, "export recent play history")
	fs.IntVar(&historyLimit, "history-limit", 0, "maximum history entries when --history is set (default 50)")
	fs.BoolVar(&queue, "queue", false, "export the current playback queue")

	fs.StringVar(&sources, "source", "", "comma-separated sources for query resolution")
	fs.StringVar(&quality, "quality", "", "studio (default) or any for query resolution")
	fs.IntVar(&limit, "limit", 0, "candidates searched per query (default 10)")
	fs.BoolVar(&continueOnError, "continue-on-error", true, "continue past failed items in a batch")
	fs.StringVar(&idempotencyKey, "idempotency-key", "", "stable key so retried export calls do not duplicate jobs")
	fs.BoolVar(&dryRun, "dry-run", false, "resolve selectors and print the plan/estimated size without writing files")
	fs.BoolVar(&wait, "wait", false, "wait until the export job finishes")
	fs.IntVar(&timeout, "timeout", 1800, "seconds to wait with --wait")
	fs.BoolVar(&allowInsufficient, "allow-insufficient-space", false, "start even when the free-space check reports insufficient space")

	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	if stdinInput {
		if strings.TrimSpace(songsJSON) != "" {
			return failJSON(fmt.Errorf("use either --stdin or --songs-json, not both"), opts.json)
		}
		songsJSON = "-"
	}
	if strings.TrimSpace(songJSON) != "" && strings.TrimSpace(songsJSON) != "" {
		return failJSON(fmt.Errorf("use either --song-json or --songs-json, not both"), opts.json)
	}
	appliedTarget := strings.TrimSpace(target)
	if strings.TrimSpace(preset) != "" {
		appliedTarget = strings.TrimSpace(preset)
	}
	dest := strings.TrimSpace(to)
	if dest == "" {
		dest = strings.TrimSpace(destination)
	}
	body := map[string]any{
		"preset":          appliedTarget,
		"continueOnError": continueOnError,
	}
	if dest != "" {
		body["to"] = dest
	}
	if strings.TrimSpace(name) != "" {
		body["name"] = strings.TrimSpace(name)
	}
	if bitrate > 0 {
		body["bitrate"] = bitrate
	}
	if strings.TrimSpace(layout) != "" {
		body["layout"] = strings.TrimSpace(layout)
	}
	if strings.TrimSpace(filenameTemplate) != "" {
		body["filenameTemplate"] = strings.TrimSpace(filenameTemplate)
	}
	changed := map[string]bool{}
	fs.Visit(func(f *flag.Flag) { changed[f.Name] = true })
	if changed["embed-cover"] {
		body["embedCover"] = embedCover
	}
	if changed["sidecar-lyrics"] {
		body["sidecarLyrics"] = sidecarLyrics
	}
	if changed["playlist-file"] {
		body["playlistFile"] = playlistFile
	}
	if ascii {
		body["asciiFilenames"] = true
	}
	if strings.TrimSpace(query) != "" {
		body["query"] = strings.TrimSpace(query)
	}
	if queries := fs.Args(); len(queries) > 0 {
		clean := make([]string, 0, len(queries))
		for _, q := range queries {
			if q = strings.TrimSpace(q); q != "" {
				clean = append(clean, q)
			}
		}
		if len(clean) > 0 {
			body["queries"] = clean
		}
	}
	if strings.TrimSpace(songsJSON) != "" {
		loaded, err := loadSongsJSON(songsJSON)
		if err != nil {
			return failJSON(err, opts.json)
		}
		if len(loaded) == 0 {
			return failJSON(fmt.Errorf("no songs in --songs-json"), opts.json)
		}
		body["songs"] = loaded
	} else if strings.TrimSpace(songJSON) != "" {
		var song model.Song
		if err := json.Unmarshal([]byte(songJSON), &song); err != nil {
			return failJSON(fmt.Errorf("invalid --song-json: %w", err), opts.json)
		}
		body["songs"] = []model.Song{song}
	}
	if len(playlists) > 0 {
		body["playlists"] = []string(playlists)
	}
	if len(onlinePlaylists) > 0 {
		selectors, err := parseExportSelectorFlags("--online-playlist", onlinePlaylists)
		if err != nil {
			return failJSON(err, opts.json)
		}
		body["onlinePlaylists"] = selectors
	}
	if len(toplists) > 0 {
		selectors, err := parseExportSelectorFlags("--toplist", toplists)
		if err != nil {
			return failJSON(err, opts.json)
		}
		body["toplists"] = selectors
	}
	if len(albums) > 0 {
		selectors, err := parseExportSelectorFlags("--album", albums)
		if err != nil {
			return failJSON(err, opts.json)
		}
		body["albums"] = selectors
	}
	if len(downloadIDs) > 0 {
		body["downloadIds"] = []string(downloadIDs)
	}
	if len(localPaths) > 0 {
		body["localPaths"] = []string(localPaths)
	}
	if len(m3uPaths) > 0 {
		body["m3uPaths"] = []string(m3uPaths)
	}
	if strings.TrimSpace(m3uContent) != "" {
		body["m3uContent"] = m3uContent
	}
	if strings.TrimSpace(text) != "" {
		body["text"] = text
	}
	if len(urls) > 0 {
		body["urls"] = []string(urls)
	}
	if library {
		body["library"] = true
		if strings.TrimSpace(libraryQuery) != "" {
			body["libraryQuery"] = strings.TrimSpace(libraryQuery)
		}
	}
	if downloads {
		body["downloads"] = true
	}
	if queue {
		body["queue"] = true
	}
	if history {
		body["history"] = true
		if historyLimit > 0 {
			body["historyLimit"] = historyLimit
		}
	}
	if list := splitList(sources); len(list) > 0 {
		body["sources"] = list
	}
	if strings.TrimSpace(quality) != "" {
		body["quality"] = strings.TrimSpace(quality)
	}
	if limit > 0 {
		body["limit"] = limit
	}
	if strings.TrimSpace(idempotencyKey) != "" {
		body["idempotencyKey"] = strings.TrimSpace(idempotencyKey)
	}
	if allowInsufficient {
		body["allowInsufficientSpace"] = true
	}

	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	keepRunning := false
	defer func() { client.Close(!keepRunning) }()
	api := newAPI(client)

	var job coreapi.ExportJob
	if dryRun {
		body["dryRun"] = true
		job, err = api.PreviewExport(ctx, body)
	} else {
		if wait {
			body["wait"] = true
			body["timeoutSeconds"] = timeout
		}
		job, err = api.CreateExport(ctx, body)
	}
	if err != nil {
		return failJSON(err, opts.json)
	}
	if !dryRun && !wait && job.Status == coreapi.ExportStatusQueued {
		keepRunning = true
	}
	if opts.json {
		if code := printJSON(job); code != 0 {
			return code
		}
	} else {
		printExportJobHuman(job)
	}
	if dryRun {
		return 0
	}
	if job.TimedOut {
		fmt.Fprintf(os.Stderr, "export %s is still running after %ds; use `soundisle-cli export show %s`\n", job.ID, timeout, job.ID)
		return 1
	}
	if job.Status == coreapi.ExportStatusPartial || job.Status == coreapi.ExportStatusFailed || job.Status == coreapi.ExportStatusCanceled {
		return 1
	}
	return 0
}

// printExportJobHuman renders the same job/preview fields for CLI humans.

func printExportJobHuman(job coreapi.ExportJob) {
	title := "导出"
	if job.DryRun || job.Status == coreapi.ExportStatusPlanned {
		title = "导出计划（未写入）"
	}
	fmt.Printf("%s: %s (%s)\n", title, job.Options.PresetName, job.Options.Preset)
	fmt.Printf("  目标: %s\n", job.Destination)
	fmt.Printf("  状态: %s  %d 完成 / %d 跳过 / %d 失败 / %d 取消 / %d 待处理\n",
		exportStatusLabel(job.Status), job.Summary.Done, job.Summary.Skipped,
		job.Summary.Failed, job.Summary.Canceled, job.Summary.Pending)
	fmt.Printf("  预计大小: %s  实际大小: %s", formatBytes(job.EstimatedBytes), formatBytes(job.ActualBytes))
	if job.FreeSpaceKnown {
		fmt.Printf("  可用空间: %s", formatBytes(job.FreeSpaceBytes))
		if !job.SufficientSpace {
			fmt.Printf("  [空间不足]")
		}
	}
	fmt.Println()
	for _, warning := range job.Warnings {
		fmt.Printf("  警告: %s\n", warning)
	}
	for _, item := range job.Items {
		switch item.Status {
		case coreapi.ExportStatusDone:
			line := fmt.Sprintf("  [完成] %s (%s)", item.OutputRel, formatBytes(item.OutputBytes))
			if item.Decision != "" {
				line += " [" + item.Decision + "]"
			}
			if item.LyricsRel != "" {
				line += " + " + item.LyricsRel
			}
			fmt.Println(line)
		case "skipped":
			fmt.Printf("  [跳过] %s (%s)\n", firstNonEmptyCLI(item.Ref, item.Input), firstNonEmptyCLI(item.Error, item.Code))
		case coreapi.ExportStatusFailed:
			fmt.Printf("  [失败] %s - %s (%s)\n", firstNonEmptyCLI(item.Ref, item.Input), item.Error, item.Code)
		case coreapi.ExportStatusCanceled:
			fmt.Printf("  [取消] %s - %s\n", firstNonEmptyCLI(item.Ref, item.Input), item.Error)
		default:
			line := fmt.Sprintf("  [%s] %02d %s", item.Status, item.Index, item.OutputRel)
			if item.Decision != "" {
				line += " [" + item.Decision + "]"
			}
			if item.EstimatedBytes > 0 {
				line += " ~" + formatBytes(item.EstimatedBytes)
			}
			fmt.Println(line)
		}
	}
	if job.PlaylistPath != "" {
		fmt.Printf("  播放列表: %s\n", job.PlaylistPath)
	}
	if job.ManifestPath != "" {
		fmt.Printf("  清单: %s\n", job.ManifestPath)
	}
	if job.ManifestTxtPath != "" {
		fmt.Printf("  文本清单: %s\n", job.ManifestTxtPath)
	}
}

func firstNonEmptyCLI(values ...string) string {
	for _, value := range values {
		if strings.TrimSpace(value) != "" {
			return value
		}
	}
	return ""
}

func exportStatusLabel(status string) string {
	switch status {
	case coreapi.ExportStatusPlanned:
		return "计划"
	case coreapi.ExportStatusQueued:
		return "排队中"
	case coreapi.ExportStatusRunning:
		return "进行中"
	case coreapi.ExportStatusDone:
		return "已完成"
	case coreapi.ExportStatusPartial:
		return "部分完成"
	case coreapi.ExportStatusFailed:
		return "失败"
	case coreapi.ExportStatusCanceled:
		return "已取消"
	default:
		return status
	}
}

func cmdExportList(ctx context.Context, opts globalOptions) int {
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	jobs, err := newAPI(client).ExportJobs(ctx)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]any{"jobs": jobs, "total": len(jobs)})
	}
	if len(jobs) == 0 {
		fmt.Println("没有导出任务")
		return 0
	}
	for _, job := range jobs {
		fmt.Printf("%s  %s  %s  %s  (%d完成/%d失败)\n", job.ID, exportStatusLabel(job.Status),
			job.Options.Preset, job.Destination, job.Summary.Done, job.Summary.Failed)
	}
	return 0
}

func cmdExportPresets(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("export presets", flag.ContinueOnError)
	var refresh bool
	fs.BoolVar(&refresh, "refresh", false, "bypass cached ffmpeg capability probe")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	presets, err := newAPI(client).ExportPresets(ctx, refresh)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]any{"presets": presets, "total": len(presets)})
	}
	for _, preset := range presets {
		status := "可用"
		if !preset.Available {
			status = "不可用: " + preset.Reason
		}
		bitrates := ""
		if preset.Lossy {
			bitrates = fmt.Sprintf(" 比特率 %d", preset.BitrateDefault)
			if len(preset.BitrateOptions) > 0 {
				parts := make([]string, len(preset.BitrateOptions))
				for i, option := range preset.BitrateOptions {
					parts[i] = fmt.Sprintf("%d", option)
				}
				bitrates += " (" + strings.Join(parts, "/") + ")"
			}
		}
		universal := ""
		if !preset.Universal {
			universal = " [非通用]"
		}
		fmt.Printf("%s  %s  %s%s  默认=%d  %s", preset.ID, preset.Name, strings.ToUpper(preset.Format), bitrates, preset.BitrateDefault, status)
		if universal != "" {
			fmt.Printf("  %s", universal)
		}
		fmt.Println()
		if preset.Warning != "" {
			fmt.Printf("  警告: %s\n", preset.Warning)
		}
	}
	return 0
}

func cmdExportShow(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 {
		return failJSON(fmt.Errorf("usage: soundisle-cli export show <id>"), opts.json)
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	job, err := newAPI(client).ExportJob(ctx, args[0])
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(job)
	}
	printExportJobHuman(job)
	return 0
}

func cmdExportCancel(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 {
		return failJSON(fmt.Errorf("usage: soundisle-cli export cancel <id>"), opts.json)
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	job, err := newAPI(client).CancelExport(ctx, args[0])
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(job)
	}
	printExportJobHuman(job)
	return 0
}

func cmdExportRetry(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 {
		return failJSON(fmt.Errorf("usage: soundisle-cli export retry <id>"), opts.json)
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	job, err := newAPI(client).RetryExport(ctx, args[0])
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(job)
	}
	printExportJobHuman(job)
	return 0
}

func printExportUsage(w *os.File) {
	fmt.Fprintln(w, `用法:
  soundisle-cli export --target <预设> --to <目标目录> [选择器] [选项]
  soundisle-cli export list|presets|show <id>|cancel <id>|retry <id>
  soundisle-cli export m3u ...   (旧版 M3U 播放列表导出)

设备导出示例:
  soundisle-cli export --target tf-card-mp3 --bitrate 192 --to E:\Music --playlist pl_xxx --wait
  soundisle-cli export --target tf-card-mp3 --to D:\Music --local-path D:\a.flac --download-id dl_xxx
  soundisle-cli export --target tf-card-mp3 --to D:\Music --songs-json songs.json --dry-run --json

选择器（可组合）:
  <query...> / --query <q>      搜索并精确匹配在线歌曲
  --song-json / --songs-json / --stdin  显式歌曲对象/JSON 数组
  --playlist / --collection     本地收藏/歌单（id 或唯一名称，可重复）
  --online-playlist source:id   在线歌单（可重复）
  --toplist source:id           在线榜单（可重复）
  --album source:id             在线专辑（可重复）
  --download-id <id> / --downloads  已完成下载任务
  --library [--library-query q] / --local-path <path>
  --queue / --history [--history-limit N]
  --text <多行列表> / --m3u <文件> / --m3u-content <内容> / --url <链接>

选项:
  --target / --preset <id>      默认 tf-card-mp3；可选 tf-card-compact、mp3-hifi、m4a-advanced、flac-lossless 或自定义预设
  --to / --destination <目录>   目标文件夹/TF 卡目录
  --bitrate <kbps>              预设支持的码率（通用 MP3：128/192/256/320）
  --layout flat|artist_album|playlist  文件夹布局
  --name <名称>                 清单/播放列表文件名与 playlist 布局目录
  --embed-cover=false --sidecar-lyrics=false --playlist-file=false --ascii
  --dry-run                     只解析并预览数量、预计大小、空间与警告，不写文件
  --wait --timeout <秒>         等待任务完成（默认 1800 秒）
  --allow-insufficient-space    空间不足时仍继续
  --continue-on-error=false --idempotency-key <key> --json

预设说明: 通用 MP3 为 CBR 44.1 kHz 立体声 + ID3v2.3，适配 TF 卡/车载/MP3/MP4 播放器；
M4A/FLAC 为非通用进阶格式，会在结果中附带警告。已有目标文件永不覆盖，重名自动追加序号。`)
}
