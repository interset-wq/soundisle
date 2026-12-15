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

// M3UImport mirrors POST /api/import/m3u.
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
	err := a.client.sendJSON(ctx, http.MethodPost, "/api/import/m3u", nil, body, &out)
	return out, err
}

// cmdImport implements `import m3u <文件>`. The default is a dry run that
// reports what matched; --create saves the result as a new playlist, which is
// the only case where this command writes anything.
func cmdImport(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 || args[0] != "m3u" {
		printImportUsage(os.Stderr)
		return 2
	}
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
	fmt.Fprintln(w, `用法: soundisle-cli import m3u <播放列表文件> [--create <歌单名>]

把 .m3u/.m3u8 里的曲目对照本地曲库匹配（相对路径按播放列表所在目录解析）。
默认只报告匹配结果，不动任何数据；加 --create 才会新建歌单并放入匹配到的歌。
在线链接（http/https 等）会被跳过，因为本地歌单只收本地文件。`)
}
