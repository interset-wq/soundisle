package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strconv"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset/music-app/backend/internal/api"
)

// cmdQueue reads and edits the desktop app's playback queue. Writes become
// commands that the app applies on its next poll, so the API stays useful even
// though the app owns the actual player.
func cmdQueue(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("queue", flag.ContinueOnError)
	var sources, quality, songJSON, loop string
	var limit, start, insertAt int
	fs.StringVar(&sources, "source", "", "comma-separated source ids for search")
	fs.StringVar(&quality, "quality", "studio", "studio (default) or any")
	fs.IntVar(&limit, "limit", 10, "candidates to search per query")
	fs.StringVar(&songJSON, "song-json", "", "explicit song object as JSON")
	fs.StringVar(&loop, "loop", "", "none, playlist or track")
	fs.IntVar(&start, "start", 0, "queue position to start playing")
	fs.IntVar(&insertAt, "index", -1, "insert position (default: after the current track)")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	rest := fs.Args()
	if len(rest) == 0 {
		rest = []string{"list"}
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	action := strings.ToLower(rest[0])
	rest = rest[1:]
	switch action {
	case "list", "show", "status":
		state, err := api.Queue(ctx)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(state)
		}
		printQueue(state)
		return 0

	case "replace", "play":
		songs, err := queueSongs(ctx, api, rest, songJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		index := start
		command, err := api.QueueCommand(ctx, "queue_replace", songs, &index, loop)
		return queueResult(opts, command, err)

	case "add", "append":
		songs, err := queueSongs(ctx, api, rest, songJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		command, err := api.QueueCommand(ctx, "queue_append", songs, nil, "")
		return queueResult(opts, command, err)

	case "insert":
		songs, err := queueSongs(ctx, api, rest, songJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		index := insertAt
		command, err := api.QueueCommand(ctx, "queue_insert", songs, &index, "")
		return queueResult(opts, command, err)

	case "remove", "rm":
		if len(rest) == 0 {
			return usageError("soundisle queue remove <index>")
		}
		index, err := strconv.Atoi(rest[0])
		if err != nil || index < 0 {
			return fail(fmt.Errorf("index must be zero or greater"))
		}
		command, err := api.QueueCommand(ctx, "queue_remove", nil, &index, "")
		return queueResult(opts, command, err)

	case "jump", "goto":
		if len(rest) == 0 {
			return usageError("soundisle queue jump <index>")
		}
		index, err := strconv.Atoi(rest[0])
		if err != nil || index < 0 {
			return fail(fmt.Errorf("index must be zero or greater"))
		}
		command, err := api.QueueCommand(ctx, "queue_jump", nil, &index, "")
		return queueResult(opts, command, err)

	case "next", "prev", "previous":
		if action == "prev" {
			action = "previous"
		}
		command, err := api.QueueCommand(ctx, action, nil, nil, "")
		return queueResult(opts, command, err)

	case "shuffle":
		enabled := true
		if len(rest) > 0 {
			switch strings.ToLower(rest[0]) {
			case "on", "true", "1":
				enabled = true
			case "off", "false", "0":
				enabled = false
			case "toggle":
				state, err := api.Queue(ctx)
				if err != nil {
					return fail(err)
				}
				enabled = !state.Shuffle
			default:
				return fail(fmt.Errorf("shuffle expects on, off or toggle"))
			}
		} else {
			state, err := api.Queue(ctx)
			if err != nil {
				return fail(err)
			}
			enabled = !state.Shuffle
		}
		command, err := api.QueueShuffle(ctx, enabled)
		return queueResult(opts, command, err)

	case "clear":
		index := -1
		command, err := api.QueueCommand(ctx, "queue_replace", []model.Song{}, &index, "")
		return queueResult(opts, command, err)

	default:
		fmt.Fprintf(os.Stderr, "unknown queue action %q\n\n", action)
		printQueueUsage(os.Stderr)
		return 2
	}
}

func queueResult(opts globalOptions, command coreapi.PlayerCommand, err error) int {
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(command)
	}
	fmt.Printf("%s\n", command.Action)
	return 0
}

// queueSongs resolves positional queries to the best ranked match, or accepts
// one explicit --song-json object. It mirrors download selection so the queue
// never silently gets a live/remix substitute.
func queueSongs(ctx context.Context, api *API, queries []string, songJSON, sources, quality string, limit int, opts globalOptions) ([]model.Song, error) {
	if strings.TrimSpace(songJSON) != "" {
		var song model.Song
		if err := json.Unmarshal([]byte(songJSON), &song); err != nil {
			return nil, fmt.Errorf("invalid --song-json: %w", err)
		}
		if song.ID == "" || song.Source == "" {
			return nil, fmt.Errorf("song needs at least id and source")
		}
		return []model.Song{song}, nil
	}
	if len(queries) == 0 {
		return nil, fmt.Errorf("provide a query or --song-json")
	}
	songs := make([]model.Song, 0, len(queries))
	for _, query := range queries {
		query = strings.TrimSpace(query)
		if query == "" {
			continue
		}
		resp, err := api.Search(ctx, query, splitList(sources), "song", limit, quality)
		if err != nil {
			return nil, fmt.Errorf("search %q: %w", query, err)
		}
		if len(resp.Results) == 0 {
			return nil, fmt.Errorf("no match for %q", query)
		}
		chosen := resp.Results[0]
		if !opts.json {
			fmt.Fprintf(os.Stderr, "selected: %s - %s [%s]\n", chosen.Artist, chosen.Name, chosen.Source)
		}
		songs = append(songs, chosen)
	}
	if len(songs) == 0 {
		return nil, fmt.Errorf("provide a query or --song-json")
	}
	return songs, nil
}

func printQueue(state QueueState) {
	if !state.Available {
		fmt.Println("player   not connected (open the Soundisle desktop app)")
		return
	}
	if len(state.Queue) == 0 {
		fmt.Println("queue    empty")
		return
	}
	status := "paused"
	if state.Playing {
		status = "playing"
	}
	fmt.Printf("queue    %d songs, %s\n", len(state.Queue), status)
	for i, song := range state.Queue {
		marker := " "
		if i == state.Index {
			marker = ">"
		}
		fmt.Printf("%s %s\n", marker, formatSong(i+1, song))
	}
	if state.Loop != "" || state.Shuffle {
		mode := state.Loop
		if mode == "" {
			mode = "none"
		}
		if state.Shuffle {
			mode += " +shuffle"
		}
		fmt.Printf("loop     %s\n", mode)
	}
}

func printQueueUsage(w *os.File) {
	fmt.Fprint(w, `Usage:
  soundisle queue                          Show the current queue
  soundisle queue replace [query...]       Replace the queue and start playing
  soundisle queue add [query...]           Append songs to the queue
  soundisle queue insert [query...]        Insert after the current track
  soundisle queue remove <index>           Remove one queue entry
  soundisle queue jump <index>             Play a queue entry
  soundisle queue next|prev                Step the queue
  soundisle queue shuffle [on|off|toggle]  Toggle shuffle playback
  soundisle queue clear                    Empty the queue and stop

Options:
  --song-json '<json>'  Use an explicit song object instead of searching
  --source qq,kugou     Search sources
  --quality studio      Default; any allows non-studio versions
  --loop none|playlist|track
  --start N             Start position for replace (default 0)
  --index N             Insert position for insert (default: after current)
  --json                Machine-readable output
`)
}
