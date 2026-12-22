package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"net/http"
	"os"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// M3UImport mirrors POST /api/v1/import/m3u.
type M3UImport struct {
	Name    string       `json:"name"`
	Total   int          `json:"total"`
	Matched []model.Song `json:"matched"`
	Missing []string     `json:"missing"`
	Online  int          `json:"online"`
}

// ImportM3U reads a playlist file on the core machine and matches it to the
// scanned library.
func (a *API) ImportM3U(ctx context.Context, path string) (M3UImport, error) {
	var out M3UImport
	body := map[string]any{"path": path}
	err := a.client.sendJSON(ctx, http.MethodPost, "/api/v1/import/m3u", nil, body, &out)
	return out, err
}

// cmdImport implements `import m3u <文件>` and `import list <文件>`. The
// default is a dry run that reports what matched; --create saves the result as
// a new playlist, which is the only case where this command writes anything.
func cmdImport(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 {
		printImportUsage(os.Stderr)
		return 2
	}
	switch args[0] {
	case "m3u":
		return cmdImportM3U(ctx, opts, args)
	case "list":
		return cmdImportList(ctx, opts, args)
	default:
		printImportUsage(os.Stderr)
		return 2
	}
}

func cmdImportM3U(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("import m3u", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	var create string
	fs.StringVar(&create, "create", "", "save the matched songs as a new playlist with this name")
	fs.Usage = func() { printImportUsage(os.Stderr) }
	if err := parseInterspersed(fs, args[1:]); err != nil {
		return 2
	}
	rest := fs.Args()
	if len(rest) == 0 {
		printImportUsage(os.Stderr)
		return 2
	}
	path := strings.Join(rest, " ")

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	out, err := api.ImportM3U(ctx, path)
	if err != nil {
		return fail(err)
	}

	var created any
	if create != "" {
		if len(out.Matched) == 0 {
			return fail(errors.New("没有匹配到本地歌曲，未创建歌单"))
		}
		collection, err := api.CreateCollection(ctx, create)
		if err != nil {
			return fail(err)
		}
		if _, err := api.AddCollectionSongs(ctx, collection.ID, out.Matched); err != nil {
			return fail(err)
		}
		created = map[string]any{
			"id": collection.ID, "name": create, "songs": len(out.Matched),
		}
	}

	if opts.json {
		return printJSON(map[string]any{
			"name":     out.Name,
			"total":    out.Total,
			"matched":  out.Matched,
			"missing":  out.Missing,
			"online":   out.Online,
			"playlist": created,
		})
	}
	fmt.Printf("匹配 %d 首", len(out.Matched))
	if len(out.Missing) > 0 {
		fmt.Printf("，本地找不到 %d 首", len(out.Missing))
	}
	if out.Online > 0 {
		fmt.Printf("，在线链接 %d 首（已跳过）", out.Online)
	}
	fmt.Println()
	for i, song := range out.Matched {
		if i >= 20 {
			fmt.Printf("… 还有 %d 首\n", len(out.Matched)-20)
			break
		}
		fmt.Printf("  %s - %s\n", song.Artist, song.Name)
	}
	if len(out.Missing) > 0 {
		fmt.Println("找不到的文件：")
		for i, path := range out.Missing {
			if i >= 10 {
				fmt.Printf("… 还有 %d 个\n", len(out.Missing)-10)
				break
			}
			fmt.Printf("  %s\n", path)
		}
	}
	if created != nil {
		fmt.Printf("已创建歌单「%s」，收录 %d 首\n", create, len(out.Matched))
	}
	return 0
}

func printImportUsage(w *os.File) {
	fmt.Fprintln(w, `用法:
  soundisle-cli import m3u <播放列表文件> [--create <歌单名>]
  soundisle-cli import list <文本文件> [--create <歌单名>] [--limit <每行候选数>]

import m3u 把 .m3u/.m3u8 里的曲目对照本地曲库匹配（相对路径按播放列表所在目录解析）。
import list 每行一条「歌手 - 歌名」或纯歌名，逐行在线搜索取第一个结果。

两种导入默认只报告匹配结果，不动任何数据；加 --create 才会新建歌单并放入匹配到的歌。
import m3u 会跳过在线链接，因为本地歌单只收本地文件。`)
}

// parseListLines reads one song per line: "歌手 - 歌名", "歌手 - 歌名 - 专辑"
// or a bare title. Blank lines and comments are dropped.
func parseListLines(content string) []string {
	var lines []string
	for _, raw := range strings.Split(content, "\n") {
		line := strings.TrimSpace(raw)
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "//") {
			continue
		}
		lines = append(lines, line)
	}
	return lines
}

// splitTitleArtist splits "歌手 - 歌名" into its parts. A line without the
// separator is treated as a bare song title.
func splitTitleArtist(line string) (query, artist string) {
	if sep := strings.Index(line, " - "); sep > 0 {
		return strings.TrimSpace(line), strings.TrimSpace(line[:sep])
	}
	return line, ""
}

// cmdImportList implements `import list <文件>`: every line becomes one online
// search, the first result is the match. Nothing is written unless --create is
// given, in which case the matched songs go into a new playlist.
func cmdImportList(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("import list", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	var create string
	var limit int
	fs.StringVar(&create, "create", "", "save the matched songs as a new playlist with this name")
	fs.IntVar(&limit, "limit", 3, "search candidates considered per line")
	fs.Usage = func() { printImportUsage(os.Stderr) }
	if err := parseInterspersed(fs, args[1:]); err != nil {
		return 2
	}
	rest := fs.Args()
	if len(rest) == 0 {
		printImportUsage(os.Stderr)
		return 2
	}
	path := strings.Join(rest, " ")

	raw, err := os.ReadFile(path)
	if err != nil {
		return fail(err)
	}
	lines := parseListLines(string(raw))
	if len(lines) == 0 {
		return fail(errors.New("文件里没有可导入的行"))
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	type entry struct {
		line   string
		song   model.Song
		failed bool
	}
	matched := make([]model.Song, 0, len(lines))
	missing := make([]string, 0)
	entries := make([]entry, 0, len(lines))
	for _, line := range lines {
		query, _ := splitTitleArtist(line)
		resp, err := api.Search(ctx, query, nil, "song", limit, "")
		if err != nil || len(resp.Results) == 0 {
			entries = append(entries, entry{line: line, failed: true})
			missing = append(missing, line)
			continue
		}
		song := resp.Results[0]
		matched = append(matched, song)
		entries = append(entries, entry{line: line, song: song})
	}

	var created any
	if create != "" {
		if len(matched) == 0 {
			return fail(errors.New("没有匹配到歌曲，未创建歌单"))
		}
		collection, err := api.CreateCollection(ctx, create)
		if err != nil {
			return fail(err)
		}
		if _, err := api.AddCollectionSongs(ctx, collection.ID, matched); err != nil {
			return fail(err)
		}
		created = map[string]any{
			"id": collection.ID, "name": create, "songs": len(matched),
		}
	}

	if opts.json {
		return printJSON(map[string]any{
			"total":    len(lines),
			"matched":  matched,
			"missing":  missing,
			"playlist": created,
		})
	}
	fmt.Printf("匹配 %d / %d 首\n", len(matched), len(lines))
	for i, e := range entries {
		status := "✓"
		detail := ""
		if e.failed {
			status = "✗"
			detail = "（搜索无结果）"
		} else {
			detail = fmt.Sprintf("%s - %s", e.song.Artist, e.song.Name)
		}
		fmt.Printf("  %s %s → %s\n", status, e.line, detail)
		if i >= 19 {
			fmt.Printf("… 还有 %d 行\n", len(entries)-20)
			break
		}
	}
	if created != nil {
		fmt.Printf("已创建歌单「%s」，收录 %d 首\n", create, len(matched))
	} else {
		fmt.Println("以上只是预览；加 --create <歌单名> 才会真正创建歌单")
	}
	return 0
}
