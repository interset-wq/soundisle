package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"strconv"
	"time"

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
	return a.StatsWithDays(ctx, 0)
}

// StatsWithDays aggregates stats over all history or the recent N days.
func (a *API) StatsWithDays(ctx context.Context, days int) (map[string]any, error) {
	values := map[string][]string{}
	if days > 0 {
		values["days"] = []string{strconv.Itoa(days)}
	}
	_, offset := time.Now().Zone()
	values["tzOffset"] = []string{strconv.Itoa(offset / 60)}
	var out map[string]any
	err := a.client.getJSON(ctx, "/api/v1/stats", values, &out)
	return out, err
}

func cmdHistory(ctx context.Context, opts globalOptions, args []string) int {
	mode := "recent"
	if len(args) > 0 {
		mode = args[0]
	}
	fs := flag.NewFlagSet("history", flag.ContinueOnError)
	var limit, days int
	fs.IntVar(&limit, "limit", 50, "maximum recent entries (recent mode)")
	fs.IntVar(&days, "days", 0, "stats window in recent days (0 = all history)")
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
		out, err := api.StatsWithDays(ctx, days)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(out)
		}
		fmt.Fprintf(os.Stdout, "总播放 %v 次，共 %v 首不同歌曲，累计收听 %s\n",
			out["totalPlays"], out["uniqueSongs"], formatHistoryDuration(out["totalListenedSeconds"]))
		if rate, present := out["completionRate"]; present {
			fmt.Fprintf(os.Stdout, "完整听完 %v 次，跳过 %v 次，完整率 %.0f%%\n",
				out["completedPlays"], out["skippedPlays"], numFloat(rate)*100)
		}
		if top, ok := out["top"].([]any); ok {
			for i, t := range top {
				if m, ok := t.(map[string]any); ok {
					fmt.Printf("%3d. %v - %v ×%v (%s)\n", i+1, m["artist"], m["name"], m["playCount"],
						formatHistoryDuration(m["listenedSeconds"]))
				}
			}
		}
		if artists, ok := out["topArtists"].([]any); ok && len(artists) > 0 {
			fmt.Print("常听歌手: ")
			for i, a := range artists {
				if m, ok := a.(map[string]any); ok {
					if i > 0 {
						fmt.Print(" / ")
					}
					fmt.Printf("%v ×%v", m["name"], m["playCount"])
				}
			}
			fmt.Println()
		}
	default:
		fmt.Fprintln(os.Stderr, "未知模式:支持 recent 或 stats")
		return 2
	}
	return 0
}

func numFloat(v any) float64 {
	if f, ok := v.(float64); ok {
		return f
	}
	return 0
}

func formatHistoryDuration(v any) string {
	seconds := int(numFloat(v) + 0.5)
	if seconds <= 0 {
		return "0 分钟"
	}
	if seconds < 60 {
		return fmt.Sprintf("%d 秒", seconds)
	}
	hours := seconds / 3600
	minutes := (seconds % 3600) / 60
	if hours > 0 {
		return fmt.Sprintf("%d 小时 %d 分钟", hours, minutes)
	}
	return fmt.Sprintf("%d 分钟", minutes)
}
