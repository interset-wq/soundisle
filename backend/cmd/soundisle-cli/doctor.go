package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/interset-wq/soundisle/backend/internal/corepath"
)

// doctorCheck is one line of the readiness report. Status is ok, warn or
// fail; only failures make the command exit non-zero.
type doctorCheck struct {
	Name   string `json:"name"`
	Status string `json:"status"`
	Detail string `json:"detail,omitempty"`
	Hint   string `json:"hint,omitempty"`
}

type doctorReport struct {
	OK        bool          `json:"ok"`
	CLI       string        `json:"cliVersion"`
	BaseURL   string        `json:"baseUrl,omitempty"`
	DataDir   string        `json:"dataDir,omitempty"`
	Discovery string        `json:"discovery"`
	Checks    []doctorCheck `json:"checks"`
}

func (r *doctorReport) add(name, status, detail, hint string) {
	r.Checks = append(r.Checks, doctorCheck{Name: name, Status: status, Detail: detail, Hint: hint})
	if status == "fail" {
		r.OK = false
	}
}

func (r *doctorReport) counts() (ok, warn, fail int) {
	for _, check := range r.Checks {
		switch check.Status {
		case "ok":
			ok++
		case "warn":
			warn++
		case "fail":
			fail++
		}
	}
	return
}

func cmdDoctor(ctx context.Context, opts globalOptions) int {
	report := doctorReport{
		OK:        true,
		CLI:       cliVersion,
		Discovery: corepath.DiscoveryFile(),
	}
	discovery, discoveryErr := corepath.ReadDiscovery()
	if discoveryErr != nil {
		report.add("discovery", "warn", "未发现运行中的 core", "CLI 会自行启动一个；桌面 App 启动后也会写入发现文件")
	} else {
		report.add("discovery", "ok", fmt.Sprintf("%s (pid %d, %s)", discovery.BaseURL, discovery.PID, discovery.ManagedBy), "")
	}

	client, err := opts.connect()
	if err != nil {
		report.add("core", "fail", err.Error(), "确认 soundisle-core 在 PATH 或包内，或传 --core <url>")
		printDoctor(report, opts.json)
		return 1
	}
	defer client.Close(true)
	report.BaseURL = client.BaseURL
	report.DataDir = client.DataDir
	switch {
	case client.ManagedBy == "external":
		report.add("core", "ok", "使用 --core 指定的 core", "")
	case discoveryErr == nil && discovery.BaseURL == client.BaseURL:
		report.add("core", "ok", "复用了发现文件中的 core", "")
	case discoveryErr == nil:
		report.add("core", "warn", "发现文件已失效，CLI 启动了新的 core", "重启桌面 App 以刷新发现文件")
	default:
		report.add("core", "warn", "桌面 App 未运行，CLI 启动了临时 core（使用 CLI 数据目录）", "要检查 App 的下载目录/曲库，先打开桌面 App 再运行 doctor")
	}
	buildDoctor(ctx, &report, client, newAPI(client))
	printDoctor(report, opts.json)
	if !report.OK {
		return 1
	}
	return 0
}

// buildDoctor fills the checks shared by the CLI command and the MCP doctor
// tool. Network calls are best-effort: one failure never hides the others.
func buildDoctor(ctx context.Context, report *doctorReport, client *Client, api *API) {
	health, err := api.Health(ctx)
	if err != nil {
		report.add("health", "fail", err.Error(), "core 进程可能已退出；重新运行命令会自动拉起")
	} else {
		version := health.Version
		if version == "" {
			version = "unknown"
		}
		detail := version
		if health.APIVersion != "" {
			detail += " (api " + health.APIVersion + ")"
		}
		report.add("health", "ok", detail, "")
		if health.Version != "" {
			if health.Version == cliVersion {
				report.add("version", "ok", cliVersion, "")
			} else {
				report.add("version", "warn", fmt.Sprintf("CLI %s, core %s", cliVersion, health.Version),
					"Update soundisle-cli and the core together; versions should match X.Y.Z")
			}
		}
	}

	if client.DataDir == "" {
		report.add("data-dir", "warn", "外部 core 未报告数据目录", "使用 --core 时无法检查本地写入权限")
	} else if err := probeWritable(client.DataDir); err != nil {
		report.add("data-dir", "fail", client.DataDir+": "+err.Error(), "检查目录权限或磁盘空间")
	} else {
		report.add("data-dir", "ok", client.DataDir, "")
	}

	settings, err := api.Settings(ctx)
	if err != nil {
		report.add("settings", "fail", err.Error(), "确认 core 版本与 CLI 匹配")
		report.add("download-dir", "fail", "设置读取失败，无法确认下载目录", "")
	} else {
		report.add("settings", "ok", "quality="+firstNonEmpty(settings.PreferredQuality, "default"), "")
		checkDownloadDir(report, settings.DownloadDir)
	}

	library, err := api.Library(ctx, "", 0, 1)
	if err != nil {
		report.add("library", "fail", err.Error(), "")
	} else if library.Total == 0 {
		report.add("library", "warn", "曲库为空", "运行 `soundisle library --scan` 或先下载一首歌")
	} else {
		report.add("library", "ok", fmt.Sprintf("%d songs", library.Total), "")
	}

	state, err := api.PlayerState(ctx)
	if err != nil {
		report.add("player", "warn", err.Error(), "播放/队列控制需要桌面 App")
	} else if !state.Available {
		report.add("player", "warn", "desktop app is not connected", "打开声屿桌面 App 后再使用 player/queue；无显示器时用 soundisle-core --headless")
	} else {
		detail := "desktop app connected"
		if state.Playing {
			detail += ", playing"
		}
		if state.Song != nil {
			detail += ": " + state.Song.Artist + " - " + state.Song.Name
		}
		report.add("player", "ok", detail, "")
	}

	sources, err := api.Sources(ctx)
	if err != nil {
		report.add("sources", "fail", err.Error(), "")
	} else if len(sources.Sources) == 0 {
		report.add("sources", "fail", "没有可用音源", "检查 core 构建是否包含 music-lib 音源")
	} else {
		ids := make([]string, 0, len(sources.Sources))
		for _, source := range sources.Sources {
			ids = append(ids, source.ID)
		}
		detail := fmt.Sprintf("%d sources: %s", len(ids), strings.Join(ids, ", "))
		if len(sources.Defaults) > 0 {
			detail += "; default " + strings.Join(sources.Defaults, ",")
		} else {
			detail += "; no default sources"
		}
		report.add("sources", "ok", detail, "")
	}

	cookies, err := api.Cookies(ctx)
	if err != nil {
		report.add("cookies", "warn", err.Error(), "")
	} else if len(cookies) == 0 {
		report.add("cookies", "warn", "没有登录凭证", "需要会员音质或私有歌单时，在 App 设置页扫码登录")
	} else {
		ids := make([]string, 0, len(cookies))
		for id := range cookies {
			ids = append(ids, id)
		}
		sort.Strings(ids)
		report.add("cookies", "ok", "signed in: "+strings.Join(ids, ", "), "")
	}

	caps, err := api.ToolCapabilities(ctx, false)
	if err != nil {
		report.add("ffmpeg", "warn", err.Error(), "Check the core tools endpoint and restart the core")
	} else if !caps.FFmpegAvailable {
		report.add("ffmpeg", "warn", "ffmpeg not found"+formatSource(caps.FFmpegSource),
			"Install ffmpeg or bundle it with the desktop app to enable media toolbox/export conversion")
	} else {
		detail := strings.TrimSpace(strings.Join([]string{caps.FFmpegSource, caps.FFmpegVersion, caps.FFmpegPath}, " "))
		if caps.FFprobeAvailable {
			detail += "; ffprobe ready"
		}
		report.add("ffmpeg", "ok", detail, "")
	}
	report.add("mcp", "ok", fmt.Sprintf("%d tools, embedded skill/resources ready", len(mcpTools())), "")
}

func formatSource(source string) string {
	if strings.TrimSpace(source) == "" {
		return ""
	}
	return " (" + source + ")"
}

func checkDownloadDir(report *doctorReport, dir string) {
	dir = strings.TrimSpace(dir)
	if dir == "" {
		report.add("download-dir", "fail", "下载目录未设置", "运行 `soundisle settings --download-dir <path>` 或在 App 设置页选择目录")
		return
	}
	if info, err := os.Stat(dir); err == nil {
		if !info.IsDir() {
			report.add("download-dir", "fail", dir+" 不是目录", "")
			return
		}
		if err := probeWritable(dir); err != nil {
			report.add("download-dir", "fail", dir+": "+err.Error(), "检查目录权限或磁盘空间")
			return
		}
		report.add("download-dir", "ok", dir, "")
		return
	} else if !os.IsNotExist(err) {
		report.add("download-dir", "fail", dir+": "+err.Error(), "")
		return
	}
	// A missing download folder is created on the first download. Only fail
	// when the parent cannot be written, which would make that first download
	// fail with a confusing error.
	if err := probeWritable(filepath.Dir(dir)); err != nil {
		report.add("download-dir", "fail", dir+" 不存在且父目录不可写: "+err.Error(), "")
		return
	}
	report.add("download-dir", "warn", dir+" 尚不存在，首次下载会自动创建", "")
}

// probeWritable creates and removes a temp file so permissions are tested the
// same way the downloader will use them.
func probeWritable(dir string) error {
	f, err := os.CreateTemp(dir, ".soundisle-doctor-*")
	if err != nil {
		return err
	}
	name := f.Name()
	if err := f.Close(); err != nil {
		_ = os.Remove(name)
		return err
	}
	return os.Remove(name)
}

func printDoctor(report doctorReport, asJSON bool) {
	if asJSON {
		_ = printJSON(report)
		return
	}
	fmt.Printf("soundisle-cli doctor (cli %s)\n\n", report.CLI)
	for _, check := range report.Checks {
		fmt.Printf("  %-13s %-4s %s\n", check.Name, check.Status, check.Detail)
		if check.Hint != "" && check.Status != "ok" {
			fmt.Printf("  %-13s      hint: %s\n", "", check.Hint)
		}
	}
	ok, warn, fail := report.counts()
	fmt.Printf("\n%d ok, %d warning, %d failure\n", ok, warn, fail)
	if fail == 0 && warn == 0 {
		fmt.Println("everything looks ready")
	}
}
