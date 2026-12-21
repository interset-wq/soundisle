package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// cmdQueue reads and edits the desktop app's playback queue. Writes become
// commands that the app applies on its next poll, so the API stays useful even
// though the app owns the actual player.
func cmdQueue(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("queue", flag.ContinueOnError)
	var sources, quality, songJSON, songsJSON, songID, loop string
	var limit, start, insertAt int
	var noWait bool
	fs.StringVar(&sources, "source", "", "comma-separated source ids for search")
	fs.StringVar(&quality, "quality", "studio", "studio (default) or any")
	fs.IntVar(&limit, "limit", 10, "candidates to search per query")
	fs.StringVar(&songJSON, "song-json", "", "explicit song object as JSON")
	fs.StringVar(&songsJSON, "songs-json", "", "batch song objects: JSON array, '-' for stdin, or a file path")
	fs.StringVar(&songID, "song-id", "", "for remove: drop entries with this song id")
	fs.StringVar(&loop, "loop", "", "none, playlist or track")
	fs.IntVar(&start, "start", 0, "queue position to start playing")
	fs.IntVar(&insertAt, "index", -1, "insert position (default: after the current track)")
	fs.BoolVar(&noWait, "no-wait", false, "do not wait for the app to apply the edit")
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
		songs, err := queueSongs(ctx, api, rest, songJSON, songsJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		index := start
		command, err := api.QueueCommand(ctx, "queue_replace", songs, &index, loop)
		return queueResult(ctx, api, opts, command, err, noWait)

	case "add", "append":
		songs, err := queueSongs(ctx, api, rest, songJSON, songsJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		command, err := api.QueueCommand(ctx, "queue_append", songs, nil, "")
		return queueResult(ctx, api, opts, command, err, noWait)

	case "insert":
		songs, err := queueSongs(ctx, api, rest, songJSON, songsJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		index := insertAt
		command, err := api.QueueCommand(ctx, "queue_insert", songs, &index, "")
		return queueResult(ctx, api, opts, command, err, noWait)

	case "set":
		if len(rest) == 0 {
			return usageError("soundisle-cli queue set <index> \"<query>\" | --song-json '<json>'")
		}
		index, err := parseQueueIndex(rest[0])
		if err != nil {
			return fail(err)
		}
		var queries []string
		if query := strings.TrimSpace(strings.Join(rest[1:], " ")); query != "" {
			queries = []string{query}
		}
		songs, err := queueSongs(ctx, api, queries, songJSON, songsJSON, sources, quality, limit, opts)
		if err != nil {
			return fail(err)
		}
		if len(songs) != 1 {
			return fail(fmt.Errorf("queue set replaces one entry, got %d songs", len(songs)))
		}
		command, err := api.QueueEdit(ctx, QueueEditRequest{Action: "queue_set", Songs: songs, Index: &index})
		return queueResult(ctx, api, opts, command, err, noWait)

	case "remove", "rm":
		var command coreapi.PlayerCommand
		var err error
		removeAt := func(indices []int) (coreapi.PlayerCommand, error) {
			// A single position still travels as `index` so a slightly older
			// desktop build keeps handling it; batches use `indices`.
			if len(indices) == 1 {
				index := indices[0]
				return api.QueueCommand(ctx, "queue_remove", nil, &index, "")
			}
			return api.QueueEdit(ctx, QueueEditRequest{Action: "queue_remove", Indices: indices})
		}
		if strings.TrimSpace(songID) != "" {
			state, queueErr := api.Queue(ctx)
			if queueErr != nil {
				return fail(queueErr)
			}
			indices := queueSongIndices(state, songID)
			if len(indices) == 0 {
				return fail(fmt.Errorf("no queue entry with song id %q", songID))
			}
			command, err = removeAt(indices)
		} else {
			if len(rest) == 0 {
				return usageError("soundisle-cli queue remove <index...> | --song-id <id>")
			}
			indices := make([]int, 0, len(rest))
			for _, raw := range rest {
				index, parseErr := parseQueueIndex(raw)
				if parseErr != nil {
					return fail(parseErr)
				}
				indices = append(indices, index)
			}
			command, err = removeAt(indices)
		}
		return queueResult(ctx, api, opts, command, err, noWait)

	case "jump", "goto":
		if len(rest) == 0 {
			return usageError("soundisle-cli queue jump <index>")
		}
		index, err := parseQueueIndex(rest[0])
		if err != nil {
			return fail(err)
		}
		command, err := api.QueueCommand(ctx, "queue_jump", nil, &index, "")
		return queueResult(ctx, api, opts, command, err, noWait)

	case "next", "prev", "previous":
		if action == "prev" {
			action = "previous"
		}
		command, err := api.QueueCommand(ctx, action, nil, nil, "")
		return queueResult(ctx, api, opts, command, err, noWait)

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
		return queueResult(ctx, api, opts, command, err, noWait)

	case "clear":
		index := -1
		command, err := api.QueueCommand(ctx, "queue_replace", []model.Song{}, &index, "")
		return queueResult(ctx, api, opts, command, err, noWait)

	default:
		fmt.Fprintf(os.Stderr, "unknown queue action %q\n\n", action)
		printQueueUsage(os.Stderr)
		return 2
	}
}

// queueResult reports an edit. Unless --no-wait is set it blocks until the app
// confirms the command, then prints one compact queue summary (or includes the
// full queue state in --json), so callers do not need a follow-up read.
func queueResult(ctx context.Context, api *API, opts globalOptions, command coreapi.PlayerCommand, err error, noWait bool) int {
	if err != nil {
		return fail(err)
	}
	var state QueueState
	applied := false
	if !noWait {
		state, applied = api.WaitQueueApplied(ctx, command.ID, 0)
	}
	if opts.json {
		payload := map[string]any{"command": command}
		if !noWait {
			payload["applied"] = applied
			if applied {
				payload["queue"] = state
			}
		}
		return printJSON(payload)
	}
	if noWait {
		fmt.Printf("%s queued (command %d)\n", command.Action, command.ID)
		return 0
	}
	if !applied {
		fmt.Fprintf(os.Stderr, "%s queued; the app has not applied it yet\n", command.Action)
		return 0
	}
	printQueueSummary(state)
	return 0
}

func parseQueueIndex(raw string) (int, error) {
	index, err := strconv.Atoi(strings.TrimSpace(raw))
	if err != nil || index < 0 {
		return 0, fmt.Errorf("index %q must be zero or greater (queue indexes are zero-based)", raw)
	}
	return index, nil
}

func queueSongIndices(state QueueState, id string) []int {
	indices := make([]int, 0, 1)
	for i, song := range state.Queue {
		if song.ID == id {
			indices = append(indices, i)
		}
	}
	return indices
}

// queueSongs resolves positional queries to the best ranked match, or accepts
// one --song-json object / a --songs-json batch. It mirrors download selection
// so the queue never silently gets a live/remix substitute.
func queueSongs(ctx context.Context, api *API, queries []string, songJSON, songsJSON, sources, quality string, limit int, opts globalOptions) ([]model.Song, error) {
	if strings.TrimSpace(songJSON) != "" && strings.TrimSpace(songsJSON) != "" {
		return nil, fmt.Errorf("use either --song-json or --songs-json, not both")
	}
	if strings.TrimSpace(songsJSON) != "" {
		if len(queries) > 0 {
			return nil, fmt.Errorf("--songs-json cannot be combined with query arguments")
		}
		return loadSongsJSON(songsJSON)
	}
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
		return nil, fmt.Errorf("provide a query, --song-json or --songs-json")
	}
	songs := make([]model.Song, 0, len(queries))
	for _, query := range queries {
		query = strings.TrimSpace(query)
		if query == "" {
			continue
		}
		chosen, err := resolveQueueSong(ctx, api, query, splitList(sources), quality, limit)
		if err != nil {
			return nil, err
		}
		if !opts.json {
			fmt.Fprintf(os.Stderr, "selected: %s - %s [%s]\n", chosen.Artist, chosen.Name, chosen.Source)
		}
		songs = append(songs, chosen)
	}
	if len(songs) == 0 {
		return nil, fmt.Errorf("provide a query, --song-json or --songs-json")
	}
	return songs, nil
}

// loadSongsJSON accepts an inline JSON array, '-' for stdin, or a file path.
// Objects may wrap the songs under results/songs/queue/groups so the output of
// `search --json` can be piped in directly.
func loadSongsJSON(raw string) ([]model.Song, error) {
	raw = strings.TrimSpace(raw)
	var data []byte
	switch {
	case raw == "-":
		stdin, err := io.ReadAll(os.Stdin)
		if err != nil {
			return nil, fmt.Errorf("read --songs-json from stdin: %w", err)
		}
		data = stdin
	case strings.HasPrefix(raw, "[") || strings.HasPrefix(raw, "{"):
		data = []byte(raw)
	default:
		content, err := os.ReadFile(raw)
		if err != nil {
			return nil, fmt.Errorf("read --songs-json file: %w", err)
		}
		data = content
	}
	var songs []model.Song
	if err := json.Unmarshal(data, &songs); err != nil {
		var wrapper struct {
			Results []model.Song `json:"results"`
			Songs   []model.Song `json:"songs"`
			Queue   []model.Song `json:"queue"`
			Groups  []struct {
				Source string       `json:"source"`
				Songs  []model.Song `json:"songs"`
			} `json:"groups"`
		}
		if wrapErr := json.Unmarshal(data, &wrapper); wrapErr != nil {
			return nil, fmt.Errorf("--songs-json must be a song array or an object with results/songs: %w", err)
		}
		switch {
		case len(wrapper.Results) > 0:
			songs = wrapper.Results
		case len(wrapper.Songs) > 0:
			songs = wrapper.Songs
		case len(wrapper.Queue) > 0:
			songs = wrapper.Queue
		default:
			for _, group := range wrapper.Groups {
				for _, song := range group.Songs {
					if strings.TrimSpace(song.Source) == "" {
						song.Source = group.Source
					}
					songs = append(songs, song)
				}
			}
		}
	}
	if len(songs) == 0 {
		return nil, fmt.Errorf("--songs-json contains no songs")
	}
	for i, song := range songs {
		if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
			return nil, fmt.Errorf("song %d needs at least id and source", i+1)
		}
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
	fmt.Printf("queue    %d songs, %s · zero-based indexes\n", len(state.Queue), status)
	for i, song := range state.Queue {
		marker := " "
		if i == state.Index {
			marker = ">"
		}
		// Print the index commands accept, so a visible row number never has to
		// be converted (the old 1-based list caused wrong removals).
		fmt.Printf("%s [%2d] %s\n", marker, i, formatSong(0, song))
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

// printQueueSummary is the one-line confirmation printed after an edit. It
// keeps the command's round trip useful: no second `queue` call is needed to
// learn the new length or current track.
func printQueueSummary(state QueueState) {
	if !state.Available {
		fmt.Println("player   not connected")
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
	current := ""
	if state.Index >= 0 && state.Index < len(state.Queue) {
		current = fmt.Sprintf(" · [%d] %s", state.Index, formatSong(0, state.Queue[state.Index]))
	}
	fmt.Printf("queue    %d songs, %s%s\n", len(state.Queue), status, current)
}

func printQueueUsage(w *os.File) {
	fmt.Fprint(w, `Usage:
  soundisle queue                          Show the current queue
  soundisle queue replace [query...]       Replace the queue and start playing
  soundisle queue add [query...]           Append songs to the queue
  soundisle queue insert [query...]        Insert after the current track
  soundisle queue set <index> [query]      Replace one entry in place
  soundisle queue remove <index...>        Remove one or more entries
  soundisle queue remove --song-id <id>    Remove entries by song id
  soundisle queue jump <index>             Play a queue entry
  soundisle queue next|prev                Step the queue
  soundisle queue shuffle [on|off|toggle]  Toggle shuffle playback
  soundisle queue clear                    Empty the queue and stop

Indexes are zero-based and match the [N] column in the queue list.

Options:
  --song-json '<json>'  Use an explicit song object instead of searching
  --songs-json <src>    Batch songs: JSON array, '-' for stdin, or a file path
  --song-id <id>        For remove: match queue entries by song id
  --source qq,kugou     Search sources
  --quality studio      Default; any allows non-studio versions
  --loop none|playlist|track
  --start N             Start position for replace (default 0)
  --index N             Insert position for insert (default: after current)
  --no-wait             Do not wait for the app to apply the edit
  --json                Machine-readable output (command, applied, queue)
`)
}
