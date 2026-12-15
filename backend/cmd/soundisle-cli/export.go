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
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// M3UExport mirrors POST /api/export/m3u.
type M3UExport struct {
	Path       string `json:"path"`
	Dir        string `json:"dir"`
	Written    int    `json:"written"`
	Skipped    int    `json:"skipped"`
	ExportedAt string `json:"exportedAt"`
}

// ExportM3U writes songs as an extended M3U playlist on the core machine.
func (a *API) ExportM3U(ctx context.Context, name string, songs []model.Song) (M3UExport, error) {
	var out M3UExport
	body := map[string]any{"name": name, "songs": songs}
	err := a.client.sendJSON(ctx, http.MethodPost, "/api/export/m3u", nil, body, &out)
	return out, err
}

// cmdExport implements `export m3u`. The song source is exactly one of a
// collection, the current queue, or a songs JSON array, which keeps the surface
// small while covering the two things an agent has at hand: something it just
// queued, and something the user already collected.
func cmdExport(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 || args[0] != "m3u" {
		printExportUsage(os.Stderr)
		return 2
	}
	fs := flag.NewFlagSet("export m3u", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	var name, collection, songsJSON string
	var fromQueue bool
	fs.StringVar(&name, "name", "", "playlist name (defaults to the collection or queue name)")
	fs.StringVar(&name, "n", "", "shorthand for --name")
	fs.StringVar(&collection, "collection", "", "export this collection (id, or unique name)")
	fs.StringVar(&collection, "c", "", "shorthand for --collection")
	fs.BoolVar(&fromQueue, "queue", false, "export the current play queue")
	fs.StringVar(&songsJSON, "songs", "", "export this JSON array of songs (\"-\" reads stdin)")
	fs.Usage = func() { printExportUsage(os.Stderr) }
	if err := parseInterspersed(fs, args[1:]); err != nil {
		return 2
	}
	// A bare trailing argument is a convenience name, so
	// `export m3u --queue 我的队列` does the obvious thing.
	if rest := fs.Args(); len(rest) > 0 && name == "" {
		name = strings.Join(rest, " ")
	}

	sources := 0
	for _, set := range []bool{collection != "", fromQueue, songsJSON != ""} {
		if set {
			sources++
		}
	}
	if sources != 1 {
		return fail(errors.New("需要且只能指定一个来源：--collection、--queue 或 --songs"))
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	var songs []model.Song
	switch {
	case collection != "":
		col, err := findCollection(ctx, api, collection)
		if err != nil {
			return fail(err)
		}
		songs = col.Songs
		if name == "" {
			name = col.Name
		}
	case fromQueue:
		state, err := api.Queue(ctx)
		if err != nil {
			return fail(err)
		}
		songs = state.Queue
		if name == "" {
			name = "播放队列"
		}
	case songsJSON != "":
		parsed, err := loadSongsJSON(songsJSON)
		if err != nil {
			return fail(err)
		}
		songs = parsed
	}
	if len(songs) == 0 {
		return fail(errors.New("来源里没有歌曲"))
	}
	if name == "" {
		name = "导出"
	}

	out, err := api.ExportM3U(ctx, name, songs)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(out)
	}
	fmt.Printf("已写入 %d 首：%s\n", out.Written, out.Path)
	if out.Skipped > 0 {
		fmt.Printf("跳过 %d 首（没有文件路径或链接）\n", out.Skipped)
	}
	return 0
}

// findCollection resolves a collection by exact id first, then by unique name.
// findCollection resolves a collection by exact id first, then by unique name.
func findCollection(ctx context.Context, api *API, query string) (coreapi.Collection, error) {
	list, err := api.Collections(ctx)
	if err != nil {
		return coreapi.Collection{}, err
	}
	for _, col := range list {
		if col.ID == query {
			return api.Collection(ctx, col.ID)
		}
	}
	var matches []coreapi.Collection
	for _, col := range list {
		if strings.EqualFold(strings.TrimSpace(col.Name), strings.TrimSpace(query)) {
			matches = append(matches, col)
		}
	}
	if len(matches) == 0 {
		return coreapi.Collection{}, fmt.Errorf("没有名为 %q 的收藏/歌单", query)
	}
	if len(matches) > 1 {
		return coreapi.Collection{}, fmt.Errorf("%q 匹配到 %d 个歌单，请用 id 指定", query, len(matches))
	}
	return api.Collection(ctx, matches[0].ID)
}

func printExportUsage(w *os.File) {
	fmt.Fprintln(w, `用法: soundisle-cli export m3u [--name <名字>] <来源>

来源（三选一）:
  --collection, -c <id|名字>   导出某个收藏/歌单
  --queue                      导出当前播放队列
  --songs <json|->             直接给一个歌曲 JSON 数组（"-" 读标准输入）

输出: 核心数据目录下的 exports/<名字>.m3u8（UTF-8，同名覆盖）。
没有文件路径也没有链接的歌曲会被跳过，跳过数量会打印出来。`)
}
