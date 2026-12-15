package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

func cmdPlaylists(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("playlists", flag.ContinueOnError)
	var sources, quality, songJSON string
	var limit int
	fs.StringVar(&sources, "source", "", "comma-separated source ids for add")
	fs.StringVar(&quality, "quality", "studio", "studio (default) or any")
	fs.IntVar(&limit, "limit", 10, "candidates to search per query")
	fs.StringVar(&songJSON, "song-json", "", "add an explicit song object as JSON")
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
	case "list", "ls":
		collections, err := api.Collections(ctx)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"collections": collections})
		}
		printCollections(collections)
		return 0

	case "show":
		if len(rest) == 0 {
			return usageError("soundisle-cli playlists show <id>")
		}
		collection, err := api.Collection(ctx, rest[0])
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(collection)
		}
		printCollection(collection)
		return 0

	case "create", "new":
		name := strings.TrimSpace(strings.Join(rest, " "))
		if name == "" {
			return usageError("soundisle-cli playlists create <name>")
		}
		collection, err := api.CreateCollection(ctx, name)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(collection)
		}
		printCollectionBrief(collection, "created")
		return 0

	case "rename":
		if len(rest) < 2 {
			return usageError("soundisle-cli playlists rename <id> <name>")
		}
		collection, err := api.RenameCollection(ctx, rest[0], strings.Join(rest[1:], " "))
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(collection)
		}
		printCollectionBrief(collection, "renamed")
		return 0

	case "delete", "rm":
		if len(rest) == 0 {
			return usageError("soundisle-cli playlists delete <id>")
		}
		if err := api.DeleteCollection(ctx, rest[0]); err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"ok": true, "id": rest[0]})
		}
		fmt.Printf("deleted %s\n", rest[0])
		return 0

	case "add":
		if len(rest) == 0 {
			return usageError("soundisle-cli playlists add <id> <query...> [--song-json ...]")
		}
		id := rest[0]
		// Normal playlists only hold local files, so do not silently add an
		// online fallback version that would expire. Favorites stay open.
		collection, err := api.Collection(ctx, id)
		if err != nil {
			return fail(err)
		}
		localOnly := !collection.IsFav
		songs, err := playlistSongs(ctx, api, strings.Join(rest[1:], " "), songJSON, sources, quality, limit, opts, localOnly)
		if err != nil {
			return fail(err)
		}
		collection, err = api.AddCollectionSongs(ctx, id, songs)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(collection)
		}
		printCollectionBrief(collection, fmt.Sprintf("added %d", len(songs)))
		return 0

	case "remove", "rm-song":
		if len(rest) == 0 {
			return usageError("soundisle-cli playlists remove <id> <song-id> [--source qq]")
		}
		id := rest[0]
		songID := ""
		if len(rest) > 1 {
			songID = rest[1]
		}
		if songID == "" {
			return usageError("soundisle-cli playlists remove <id> <song-id> [--source qq]")
		}
		source := ""
		if parts := splitList(sources); len(parts) > 0 {
			source = parts[0]
		}
		if source == "" {
			source, err = lookupSongSource(ctx, api, id, songID)
			if err != nil {
				return fail(err)
			}
		}
		collection, err := api.RemoveCollectionSong(ctx, id, source, songID)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(collection)
		}
		printCollectionBrief(collection, "removed")
		return 0

	default:
		fmt.Fprintf(os.Stderr, "unknown playlists action %q\n\n", action)
		printPlaylistsUsage(os.Stderr)
		return 2
	}
}

// playlistSongs accepts an explicit song object or searches for the best
// studio match, mirroring the download command. localOnly enforces the rule
// that a normal playlist holds local files only; it then fails with a hint
// instead of adding an online song the core would reject anyway.
func playlistSongs(ctx context.Context, api *API, query, songJSON, sources, quality string, limit int, opts globalOptions, localOnly bool) ([]model.Song, error) {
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
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, fmt.Errorf("provide a query or --song-json")
	}
	// Match the queue commands: the local library is the desktop app's core
	// asset, so a local copy wins unless the caller asked for online sources.
	plan := parseQueueSources(splitList(sources))
	if plan.allowLocal {
		song, ok, err := findLocalSong(ctx, api, query)
		if err != nil {
			if plan.localOnly {
				return nil, fmt.Errorf("search local library: %w", err)
			}
			// A broken library index should not block online searches.
		} else if ok {
			if !opts.json {
				fmt.Fprintf(os.Stderr, "selected: %s - %s [local]\n", song.Artist, song.Name)
			}
			return []model.Song{song}, nil
		}
	}
	if localOnly {
		return nil, fmt.Errorf(
			"no local match for %q: a playlist only accepts local music, so download it first (soundisle download %q)",
			query, query,
		)
	}
	if plan.localOnly {
		return nil, fmt.Errorf(
			"no local match for %q (use --source online to search online)",
			query,
		)
	}
	resp, err := api.Search(ctx, query, plan.online, "song", limit, quality)
	if err != nil {
		return nil, fmt.Errorf("search %q: %w", query, err)
	}
	if len(resp.Results) == 0 {
		return nil, fmt.Errorf("no match for %q", query)
	}
	chosen, ok := trustworthySong(resp.Results, query)
	if !ok {
		return nil, fmt.Errorf(
			"no trustworthy match for %q: the search results do not contain all query words. "+
				"Pass the exact song object with --song-json instead of guessing",
			query,
		)
	}
	if !opts.json {
		fmt.Fprintf(os.Stderr, "selected: %s - %s [%s]\n", chosen.Artist, chosen.Name, chosen.Source)
	}
	return []model.Song{chosen}, nil
}

// lookupSongSource finds the only source for a song id inside a collection.
// IDs can collide across providers, so an ambiguous id asks for --source
// instead of guessing.
func lookupSongSource(ctx context.Context, api *API, id, songID string) (string, error) {
	collection, err := api.Collection(ctx, id)
	if err != nil {
		return "", err
	}
	sources := make([]string, 0, 1)
	for _, song := range collection.Songs {
		if song.ID != songID {
			continue
		}
		found := false
		for _, existing := range sources {
			if existing == song.Source {
				found = true
				break
			}
		}
		if !found {
			sources = append(sources, song.Source)
		}
	}
	switch len(sources) {
	case 0:
		return "", fmt.Errorf("song %s is not in playlist %s", songID, id)
	case 1:
		return sources[0], nil
	default:
		return "", fmt.Errorf("song %s exists in several sources (%s); pass --source", songID, strings.Join(sources, ", "))
	}
}

func usageError(usage string) int {
	fmt.Fprintln(os.Stderr, "usage: "+usage)
	return 2
}

func printCollections(collections []coreapi.Collection) {
	if len(collections) == 0 {
		fmt.Println("no playlists")
		return
	}
	for _, collection := range collections {
		name := collection.Name
		if collection.IsFav {
			name += " (favorites)"
		}
		fmt.Printf("%s  %s  %d songs\n", collection.ID, name, len(collection.Songs))
	}
}

func printCollectionBrief(collection coreapi.Collection, prefix string) {
	if prefix != "" {
		fmt.Printf("%s %s\n", prefix, collection.ID)
	}
	fmt.Printf("%s  %d songs\n", collection.Name, len(collection.Songs))
}

func printCollection(collection coreapi.Collection) {
	name := collection.Name
	if collection.IsFav {
		name += " (favorites)"
	}
	fmt.Printf("%s\n", name)
	fmt.Printf("id %s\n", collection.ID)
	if len(collection.Songs) == 0 {
		fmt.Println("no songs")
		return
	}
	for i, song := range collection.Songs {
		fmt.Println(formatSong(i+1, song))
	}
}

func printPlaylistsUsage(w *os.File) {
	fmt.Fprint(w, `Usage:
  soundisle playlists                     List local playlists
  soundisle playlists show <id>           Show songs in a playlist
  soundisle playlists create <name>       Create a playlist
  soundisle playlists rename <id> <name>  Rename a playlist
  soundisle playlists delete <id>         Delete a playlist
  soundisle playlists add <id> <query...> Add the best studio match
  soundisle playlists add <id> --song-json '<json>'
  soundisle playlists remove <id> <song-id> [--source qq]

"favorites" is the built-in liked-songs playlist.
`)
}
