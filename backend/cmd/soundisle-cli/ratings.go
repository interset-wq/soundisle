package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"net/http"
	"os"
	"sort"
	"strings"
)

// RatingsResponse mirrors GET /api/ratings.
type RatingsResponse struct {
	Ratings map[string]int `json:"ratings"`
}

func (a *API) Ratings(ctx context.Context) (RatingsResponse, error) {
	var out RatingsResponse
	err := a.client.getJSON(ctx, "/api/ratings", nil, &out)
	return out, err
}

// SetRating writes one rating; 0 clears it.
func (a *API) SetRating(ctx context.Context, key string, stars int) error {
	body := map[string]any{"key": key, "rating": stars}
	return a.client.sendJSON(ctx, http.MethodPut, "/api/ratings", nil, body, nil)
}

// cmdRating implements `rating list|set|clear`. Keys are `source\0id`, the same
// identity downloads and history use, so an agent can rate the result of a
// library query without a second lookup.
func cmdRating(ctx context.Context, opts globalOptions, args []string) int {
	mode := "list"
	if len(args) > 0 {
		mode = args[0]
	}
	fs := flag.NewFlagSet("rating", flag.ContinueOnError)
	fs.Usage = func() {
		fmt.Fprintln(os.Stderr, "用法: soundisle-cli rating [list | set <source> <id> <1-5> | clear <source> <id>]")
	}
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	rest := fs.Args()
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	switch mode {
	case "list":
		out, err := api.Ratings(ctx)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(out)
		}
		if len(out.Ratings) == 0 {
			fmt.Println("还没有评分")
			return 0
		}
		keys := make([]string, 0, len(out.Ratings))
		for key := range out.Ratings {
			keys = append(keys, key)
		}
		sort.Slice(keys, func(i, j int) bool { return out.Ratings[keys[i]] > out.Ratings[keys[j]] })
		for _, key := range keys {
			// The key is `source\0id`; show it split so the invisible separator
			// does not run the two halves together in the terminal.
			source, id, _ := strings.Cut(key, "\x00")
			fmt.Printf("%d 星  %s  %s\n", out.Ratings[key], source, id)
		}
	case "set", "clear":
		if len(rest) < 3 {
			return fail(errors.New("需要 <source> <id>"))
		}
		stars := 0
		if mode == "set" {
			if len(rest) < 4 {
				return fail(errors.New("需要 <source> <id> <1-5>"))
			}
			if _, err := fmt.Sscanf(rest[3], "%d", &stars); err != nil {
				return fail(fmt.Errorf("评分必须是 1-5 的整数: %w", err))
			}
		}
		source, id := rest[1], rest[2]
		key := source + "\x00" + id
		if err := api.SetRating(ctx, key, stars); err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"key": key, "rating": stars})
		}
		if stars == 0 {
			fmt.Println("已清除评分")
		} else {
			fmt.Printf("已评 %d 星\n", stars)
		}
	default:
		fmt.Fprintln(os.Stderr, "未知模式:支持 list、set 或 clear")
		return 2
	}
	return 0
}