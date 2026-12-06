package main

import (
	"context"
	"flag"
	"fmt"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// cmdDiscover exposes the browsing surfaces that previously only existed in
// the desktop home page: recommendations, charts, categories and hot songs.
func cmdDiscover(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("discover", flag.ContinueOnError)
	var source, id string
	var limit, page int
	fs.StringVar(&source, "source", "", "source id such as netease, qq or kugou")
	fs.StringVar(&id, "id", "", "chart or category id")
	fs.IntVar(&limit, "limit", 0, "maximum songs or playlists")
	fs.IntVar(&page, "page", 0, "category page")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	action := "recommend"
	rest := fs.Args()
	if len(rest) > 0 {
		action = strings.ToLower(rest[0])
		rest = rest[1:]
	}
	if len(rest) > 0 {
		return fail(fmt.Errorf("unexpected argument %q", rest[0]))
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)
	sources := splitList(source)

	switch action {
	case "recommend", "recommendations":
		playlists, err := api.Recommend(ctx, firstNonEmpty(source, "netease"))
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"playlists": playlists, "total": len(playlists)})
		}
		printPlaylistList("推荐歌单", playlists)
		return 0
	case "toplists", "toplist", "charts":
		if id != "" {
			if source == "" {
				return fail(fmt.Errorf("--source is required with --id"))
			}
			songs, err := api.TopListSongs(ctx, source, id)
			if err != nil {
				return fail(err)
			}
			if opts.json {
				return printJSON(map[string]any{"songs": songs, "total": len(songs)})
			}
			printDiscoverSongs(songs, limit)
			return 0
		}
		groups, err := api.TopLists(ctx, sources)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"groups": groups})
		}
		for _, group := range groups {
			fmt.Printf("%s (%s)\n", firstNonEmpty(group.Name, group.Source), group.Source)
			if group.Error != "" {
				fmt.Printf("  error: %s\n", group.Error)
				continue
			}
			for _, list := range group.Lists {
				fmt.Printf("  %-12s %-28s %s\n", list.ID, truncateText(list.Name, 28), list.UpdateFrequency)
			}
		}
		return 0
	case "categories":
		groups, err := api.Categories(ctx, sources)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"groups": groups})
		}
		for _, group := range groups {
			fmt.Printf("%s (%s)\n", firstNonEmpty(group.Name, group.Source), group.Source)
			if group.Error != "" {
				fmt.Printf("  error: %s\n", group.Error)
				continue
			}
			for _, category := range group.Categories {
				fmt.Printf("  %-16s %-24s %d\n", category.ID, truncateText(category.Name, 24), category.Count)
			}
		}
		return 0
	case "category":
		if source == "" {
			return fail(fmt.Errorf("--source is required"))
		}
		playlists, err := api.CategoryPlaylists(ctx, source, id, page, limit)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"playlists": playlists, "total": len(playlists)})
		}
		printPlaylistList("分类歌单", playlists)
		return 0
	case "hot", "hotsongs":
		songs, err := api.HotSongs(ctx, source, limit)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"songs": songs})
		}
		printDiscoverSongs(songs, limit)
		return 0
	case "user", "mine":
		playlists, err := api.UserPlaylists(ctx, source)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"playlists": playlists})
		}
		printPlaylistList("我的歌单", playlists)
		return 0
	default:
		return fail(fmt.Errorf("unknown discover action %q", action))
	}
}

func printPlaylistList(title string, playlists []model.Playlist) {
	fmt.Printf("%s (%d)\n", title, len(playlists))
	for i, playlist := range playlists {
		fmt.Printf("%2d. %-32s %-10s %-12s tracks=%d\n",
			i+1, truncateText(playlist.Name, 32), playlist.Source, playlist.ID, playlist.TrackCount)
	}
}

func printDiscoverSongs(songs []model.Song, limit int) {
	if limit > 0 && len(songs) > limit {
		songs = songs[:limit]
	}
	for i, song := range songs {
		fmt.Printf("%2d. %-24s %-32s %-18s %s\n",
			i+1, truncateText(song.Artist, 24), truncateText(song.Name, 32),
			song.Source, formatDuration(song.Duration))
	}
}

func truncateText(value string, width int) string {
	runes := []rune(value)
	if len(runes) <= width {
		return value
	}
	if width <= 1 {
		return string(runes[:width])
	}
	return string(runes[:width-1]) + "…"
}
