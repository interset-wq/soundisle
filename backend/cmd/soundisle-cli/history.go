package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"strconv"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// HistoryResponse mirrors GET /api/v1/history.
type HistoryResponse struct {
	History []coreapi.HistoryEntry `json:"history"`
}

// HistoryStatsResponse mirrors GET /api/v1/stats.
type HistoryStatsResponse struct {
	TotalPlays  int                   `json:"totalPlays"`
	UniqueSongs int                   `json:"uniqueSongs"`
	Top         []coreapi.HistoryStat `json:"top"`
}

func (a *API) History(ctx context.Context, limit int) (HistoryResponse, error) {
	values := map[string][]string{}
	if limit > 0 {
		values["limit"] = []string{strconv.Itoa(limit)}
	}
	var out HistoryResponse
	err := a.client.getJSON(ctx, "/api/v1/history", values, &out)
	return out, err
}

func (a *API) Stats(ctx context.Context) (map[string]any, error) {
	var out map[string]any
	err := a.client.getJSON(ctx, "/api/v1/stats", nil, &out)
	return out, err
}

func cmdHistory(ctx context.Context, opts globalOptions, args []string) int {
	mode := "recent"
	if len(args) > 0 {
		mode = args[0]
	}
	fs := flag.NewFlagSet("history", flag.ContinueOnError)
	var limit int
	fs.IntVar(&limit, "limit", 50, "maximum recent entries (recent mode)")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	switch mode {
	case "recent":
		out, err := api.History(ctx, limit)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(out)
		}
		if len(out.History) == 0 {
			fmt.Println("暂无播放记录")
			return 0
		}
		for i, e := range out.History {
			song := e.Song
			artist, name, source := "", "", ""
			if song != nil {
				artist, name, source = songDisplayArtist(*song), songDisplayName(*song), song.Source
			}
			fmt.Printf("%3d. %s - %s  [%s %s]\n", i+1, artist, name, source, e.PlayedAt.Format("2006-01-02 15:04"))
		}
	case "stats":
		out, err := api.Stats(ctx)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(out)
		}
		fmt.Fprintf(os.Stdout, "总播放 %v 次，共 %v 首不同歌曲\n", out["totalPlays"], out["uniqueSongs"])
		if top, ok := out["top"].([]any); ok {
			for i, t := range top {
				if m, ok := t.(map[string]any); ok {
					fmt.Printf("%3d. %v - %v ×%v\n", i+1, m["artist"], m["name"], m["playCount"])
				}
			}
		}
	default:
		fmt.Fprintln(os.Stderr, "未知模式:支持 recent 或 stats")
		return 2
	}
	return 0
}
