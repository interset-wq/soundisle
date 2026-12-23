package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/guohuiyuan/music-lib/model"
	"github.com/interset-wq/soundisle/backend/internal/appversion"
	"github.com/interset-wq/soundisle/backend/internal/corepath"
)

const cliVersion = appversion.Version

type globalOptions struct {
	json      bool
	coreURL   string
	token     string
	tokenFile string
	coreBin   string
	dataDir   string
	stateDir  string
	version   bool
}

func main() {
	os.Exit(run(os.Args[1:]))
}

func run(args []string) int {
	var opts globalOptions
	// --json is accepted before or after the subcommand. Remove it before the
	// global flag parse so subcommand flag sets do not reject it.
	args, jsonAnywhere := extractBoolFlag(args, "json")
	fs := flag.NewFlagSet("soundisle", flag.ContinueOnError)
	fs.SetOutput(os.Stderr)
	fs.BoolVar(&opts.json, "json", false, "print machine-readable JSON")
	fs.StringVar(&opts.coreURL, "core", "", "connect to this core base URL instead of discovering one")
	fs.StringVar(&opts.token, "token", "", "API token for --core (defaults to SOUNDISLE_TOKEN)")
	fs.StringVar(&opts.tokenFile, "token-file", "", "read the API token from this file (or SOUNDISLE_TOKEN_FILE)")
	fs.StringVar(&opts.coreBin, "core-bin", "", "path to soundisle-core when a core must be started")
	fs.StringVar(&opts.dataDir, "data-dir", "", "data directory for a CLI-managed core")
	fs.StringVar(&opts.stateDir, "state-dir", "", "directory holding the core discovery file")
	fs.BoolVar(&opts.version, "version", false, "print the CLI version")
	fs.Usage = func() { printUsage(os.Stderr) }
	if err := fs.Parse(args); err != nil {
		return 2
	}
	opts.json = opts.json || jsonAnywhere
	if opts.stateDir != "" {
		_ = os.Setenv("SOUNDISLE_STATE_DIR", opts.stateDir)
	}
	rest := fs.Args()
	if opts.version || (len(rest) > 0 && rest[0] == "version") {
		fmt.Printf("soundisle-cli %s\n", cliVersion)
		return 0
	}
	if len(rest) == 0 {
		printUsage(os.Stderr)
		return 2
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	command, commandArgs := rest[0], rest[1:]
	switch command {
	case "help", "-h", "--help":
		printUsage(os.Stdout)
		return 0
	case "search":
		return cmdSearch(ctx, opts, commandArgs)
	case "download":
		return cmdDownload(ctx, opts, commandArgs)
	case "downloads":
		return cmdDownloads(ctx, opts, commandArgs)
	case "status":
		return cmdStatus(ctx, opts)
	case "doctor":
		return cmdDoctor(ctx, opts)
	case "settings":
		return cmdSettings(ctx, opts, commandArgs)
	case "discover":
		return cmdDiscover(ctx, opts, commandArgs)
	case "library":
		return cmdLibrary(ctx, opts, commandArgs)
	case "tools":
		return cmdTools(ctx, opts, commandArgs)
	case "history":
		return cmdHistory(ctx, opts, commandArgs)
	case "backup":
		return cmdBackup(ctx, opts, commandArgs)
	case "export":
		return cmdExport(ctx, opts, commandArgs)
	case "import":
		return cmdImport(ctx, opts, commandArgs)
	case "events":
		return cmdEvents(ctx, opts, commandArgs)
	case "playlists", "playlist":
		return cmdPlaylists(ctx, opts, commandArgs)
	case "sources":
		return cmdSources(ctx, opts)
	case "resolve":
		return cmdResolve(ctx, opts, commandArgs)
	case "player":
		return cmdPlayer(ctx, opts, commandArgs)
	case "queue":
		return cmdQueue(ctx, opts, commandArgs)
	case "play", "pause", "toggle", "next", "prev", "previous", "volume", "seek":
		if command == "play" && len(commandArgs) > 0 {
			return cmdQueue(ctx, opts, append([]string{"replace"}, commandArgs...))
		}
		return cmdPlayer(ctx, opts, append([]string{command}, commandArgs...))
	case "stop":
		return cmdStop(opts)
	case "mcp":
		return cmdMCP(ctx, opts)
	case "skill":
		return cmdSkill(ctx, opts, commandArgs)
	default:
		fmt.Fprintf(os.Stderr, "unknown command %q\n\n", command)
		printUsage(os.Stderr)
		return 2
	}
}

func (o globalOptions) connect() (*Client, error) {
	token := o.token
	if token == "" {
		token = os.Getenv("SOUNDISLE_TOKEN")
	}
	if token == "" {
		path := o.tokenFile
		if path == "" {
			path = os.Getenv("SOUNDISLE_TOKEN_FILE")
		}
		if path != "" {
			raw, err := os.ReadFile(path)
			if err != nil {
				return nil, fmt.Errorf("read token file: %w", err)
			}
			token = strings.TrimSpace(string(raw))
			if token == "" {
				return nil, fmt.Errorf("token file %s is empty", path)
			}
		}
	}
	return connect(connectOptions{
		CoreURL: o.coreURL,
		Token:   token,
		CoreBin: o.coreBin,
		DataDir: o.dataDir,
	})
}

func cmdSearch(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("search", flag.ContinueOnError)
	var sources string
	var typ, quality string
	var limit int
	fs.StringVar(&sources, "source", "", "comma-separated source ids (qq,kugou,...)")
	fs.StringVar(&typ, "type", "song", "song, playlist or album")
	fs.StringVar(&quality, "quality", "", "set to studio to drop live/remix/ringtone versions")
	fs.IntVar(&limit, "limit", 20, "maximum results")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	query := strings.Join(fs.Args(), " ")
	if strings.TrimSpace(query) == "" {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli search <query> [--source qq,kugou] [--limit 10]")
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)
	resp, err := api.Search(ctx, query, splitList(sources), typ, limit, quality)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(resp)
	}
	printSearch(resp)
	return 0
}

func cmdDownload(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("download", flag.ContinueOnError)
	var sources, quality, songJSON, songsJSON, idempotencyKey string
	var limit, timeout, minBitrate int
	var wait, preferLossless, dryRun, continueOnError, stdinInput bool
	fs.StringVar(&sources, "source", "", "comma-separated source ids")
	fs.StringVar(&quality, "quality", "studio", "studio (default) or any")
	fs.IntVar(&limit, "limit", 10, "how many candidates to search per query")
	fs.BoolVar(&wait, "wait", false, "wait until every download finishes")
	fs.IntVar(&timeout, "timeout", 600, "seconds to wait with --wait")
	fs.StringVar(&songJSON, "song-json", "", "download an explicit song object as JSON")
	fs.StringVar(&songsJSON, "songs-json", "", "batch song JSON array, '-' for stdin, or a file path")
	fs.BoolVar(&stdinInput, "stdin", false, "read batch song JSON from stdin (same as --songs-json -)")
	fs.BoolVar(&dryRun, "dry-run", false, "resolve and print songs without enqueueing downloads")
	var profile, format, tier string
	var bitrate int
	fs.StringVar(&profile, "profile", "", "quality profile: compact, standard, high, lossless or best")
	fs.StringVar(&format, "format", "", "require a target format such as mp3 (prefer direct compatible tiers)")
	fs.StringVar(&tier, "tier", "", "explicit source tier value such as lossless or high")
	fs.IntVar(&bitrate, "bitrate", 0, "optional target bitrate cap in kbps for lossy profiles")
	fs.IntVar(&minBitrate, "min-bitrate", 0, "reject versions below this kbps")
	fs.BoolVar(&preferLossless, "prefer-lossless", false, "prefer flac/wav/ape when available")
	fs.BoolVar(&continueOnError, "continue-on-error", true, "continue processing a batch after one item fails")
	fs.StringVar(&idempotencyKey, "idempotency-key", "", "stable key so retries do not enqueue duplicate downloads")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	if minBitrate < 0 || minBitrate > 10000 {
		return failJSON(fmt.Errorf("--min-bitrate must be between 0 and 10000"), opts.json)
	}
	if stdinInput {
		if strings.TrimSpace(songsJSON) != "" {
			return failJSON(fmt.Errorf("use either --stdin or --songs-json, not both"), opts.json)
		}
		songsJSON = "-"
	}
	if strings.TrimSpace(songJSON) != "" && strings.TrimSpace(songsJSON) != "" {
		return failJSON(fmt.Errorf("use either --song-json or --songs-json, not both"), opts.json)
	}
	if strings.TrimSpace(songsJSON) != "" && len(fs.Args()) > 0 {
		return failJSON(fmt.Errorf("--songs-json cannot be combined with query arguments"), opts.json)
	}

	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	// Leave a core we started running when there is a background download to
	// finish; otherwise shut it down so no stray process remains.
	keepRunning := false
	defer func() { client.Close(!keepRunning) }()
	api := newAPI(client)

	body := map[string]any{
		"quality":         quality,
		"limit":           limit,
		"dryRun":          dryRun,
		"wait":            wait,
		"timeoutSeconds":  timeout,
		"minBitrate":      minBitrate,
		"preferLossless":  preferLossless,
		"continueOnError": continueOnError,
	}
	if list := splitList(sources); len(list) > 0 {
		body["sources"] = list
	}
	if strings.TrimSpace(idempotencyKey) != "" {
		body["idempotencyKey"] = strings.TrimSpace(idempotencyKey)
	}
	if strings.TrimSpace(profile) != "" {
		body["profile"] = strings.TrimSpace(profile)
	}
	if strings.TrimSpace(format) != "" {
		body["format"] = strings.TrimSpace(format)
	}
	if strings.TrimSpace(tier) != "" {
		body["tier"] = strings.TrimSpace(tier)
	}
	if bitrate > 0 {
		body["bitrate"] = bitrate
	}
	switch {
	case strings.TrimSpace(songsJSON) != "":
		loaded, loadErr := loadSongsJSON(songsJSON)
		if loadErr != nil {
			return failJSON(loadErr, opts.json)
		}
		if len(loaded) == 0 {
			return failJSON(fmt.Errorf("no songs in --songs-json"), opts.json)
		}
		body["songs"] = loaded
	case strings.TrimSpace(songJSON) != "":
		var song model.Song
		if err := json.Unmarshal([]byte(songJSON), &song); err != nil {
			return failJSON(fmt.Errorf("invalid --song-json: %w", err), opts.json)
		}
		if strings.TrimSpace(song.ID) == "" || strings.TrimSpace(song.Source) == "" {
			return failJSON(fmt.Errorf("--song-json needs at least id and source"), opts.json)
		}
		body["songs"] = []model.Song{song}
	default:
		queries := make([]string, 0, len(fs.Args()))
		for _, query := range fs.Args() {
			if strings.TrimSpace(query) != "" {
				queries = append(queries, query)
			}
		}
		if len(queries) == 0 {
			fmt.Fprintln(os.Stderr, "usage: soundisle-cli download <query...> [--source qq,kugou] [--wait]")
			return 2
		}
		body["queries"] = queries
	}

	out, err := api.Action(ctx, "download", body)
	if err != nil {
		return failJSON(err, opts.json)
	}
	items, _ := out["items"].([]any)
	failedPayload := make([]map[string]any, 0)
	failedCount := 0
	for _, raw := range items {
		item, ok := raw.(map[string]any)
		if !ok || item["status"] != "failed" {
			continue
		}
		failedCount++
		input, _ := item["input"].(string)
		failedItem := map[string]any{"query": input, "input": input, "kind": item["kind"]}
		if code, ok := item["code"]; ok {
			failedItem["code"] = code
		}
		if message, ok := item["error"]; ok {
			failedItem["error"] = message
		}
		if hint, ok := item["hint"]; ok {
			failedItem["hint"] = hint
		}
		failedPayload = append(failedPayload, failedItem)
	}
	summary, _ := out["summary"].(map[string]any)
	timedOut, _ := out["timedOut"].(bool)

	if dryRun {
		songs := make([]model.Song, 0)
		if raw, ok := out["songs"]; ok && raw != nil {
			if data, marshalErr := json.Marshal(raw); marshalErr == nil {
				_ = json.Unmarshal(data, &songs)
			}
		}
		if opts.json {
			if code := printJSON(map[string]any{
				"dryRun": true, "total": len(songs), "songs": songs,
				"failed": failedPayload, "summary": summary,
			}); code != 0 {
				return code
			}
			if failedCount > 0 {
				return 1
			}
			return 0
		}
		for i, song := range songs {
			fmt.Println(formatSong(i+1, song))
		}
		for _, failure := range failedPayload {
			fmt.Fprintf(os.Stderr, "failed: %s\n", failure["error"])
		}
		if failedCount > 0 {
			return 1
		}
		return 0
	}

	tasks, decodeErr := decodeActionTasks(out["tasks"])
	if decodeErr != nil {
		return failJSON(decodeErr, opts.json)
	}
	skipped := summaryNumber(summary, "skipped")
	needsMetadata := summaryNumber(summary, "needsMetadata")

	if !wait {
		if opts.json {
			if code := printJSON(map[string]any{
				"tasks": tasks, "total": len(tasks), "skipped": skipped,
				"needsMetadata": needsMetadata, "summary": summary,
				"items": items, "timedOut": timedOut,
			}); code != 0 {
				return code
			}
			keepRunning = len(tasks) > 0 || timedOut
			if failedCount > 0 {
				return 1
			}
			return 0
		}
		if !opts.json {
			printDownloadQueued(DownloadResponse{
				Tasks: tasks, Total: len(tasks), Skipped: skipped, NeedsMetadata: needsMetadata,
			})
		}
		for _, failure := range failedPayload {
			fmt.Fprintf(os.Stderr, "failed: %s\n", failure["error"])
		}
		keepRunning = len(tasks) > 0 || timedOut
		if failedCount > 0 {
			return 1
		}
		return 0
	}

	if opts.json {
		if code := printJSON(map[string]any{
			"tasks": tasks, "summary": summary, "items": items, "timedOut": timedOut,
		}); code != 0 {
			return code
		}
	} else {
		for _, failure := range failedPayload {
			fmt.Fprintf(os.Stderr, "failed: %s\n", failure["error"])
		}
		printDownloads(DownloadsResponse{Tasks: tasks}, "")
	}
	if timedOut {
		fmt.Fprintf(os.Stderr, "still running after %ds; use `soundisle downloads` to check\n", timeout)
		keepRunning = true
		return 1
	}
	for _, task := range tasks {
		if task.Status == "failed" {
			return 1
		}
	}
	if failedCount > 0 {
		return 1
	}
	return 0
}

func summaryNumber(summary map[string]any, key string) int {
	if summary == nil {
		return 0
	}
	switch value := summary[key].(type) {
	case float64:
		return int(value)
	case int:
		return value
	}
	return 0
}

func cmdDownloads(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("downloads", flag.ContinueOnError)
	var status string
	var all bool
	fs.StringVar(&status, "status", "", "filter by done, failed, waiting or downloading")
	fs.BoolVar(&all, "all", false, "with repair, repair every finished task missing lyrics or cover")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	action := ""
	rest := fs.Args()
	if len(rest) > 0 {
		action = strings.ToLower(rest[0])
		rest = rest[1:]
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	switch action {
	case "":
		out, err := api.Downloads(ctx)
		if err != nil {
			return fail(err)
		}
		if status != "" {
			filtered := out
			filtered.Tasks = nil
			for _, task := range out.Tasks {
				if task.Status == status {
					filtered.Tasks = append(filtered.Tasks, task)
				}
			}
			out = filtered
		}
		if opts.json {
			return printJSON(out)
		}
		printDownloads(out, status)
		return 0
	case "cancel", "remove", "rm", "delete":
		if len(rest) != 1 || strings.TrimSpace(rest[0]) == "" {
			return fail(fmt.Errorf("usage: soundisle-cli downloads cancel <id>"))
		}
		if err := api.CancelDownload(ctx, rest[0]); err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(map[string]any{"ok": true, "id": rest[0]})
		}
		fmt.Printf("Removed download task %s\n", rest[0])
		return 0
	case "retry":
		if len(rest) != 1 || strings.TrimSpace(rest[0]) == "" {
			return fail(fmt.Errorf("usage: soundisle-cli downloads retry <id>"))
		}
		task, err := api.RetryDownload(ctx, rest[0])
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(task)
		}
		fmt.Printf("Retrying %s (%s)\n", task.Name, task.ID)
		return 0
	case "repair":
		if all {
			queued, err := api.RepairDownloads(ctx)
			if err != nil {
				return fail(err)
			}
			if opts.json {
				return printJSON(map[string]any{"queued": queued})
			}
			fmt.Printf("Queued sidecar repair for %d downloads\n", queued)
			return 0
		}
		if len(rest) != 1 || strings.TrimSpace(rest[0]) == "" {
			return fail(fmt.Errorf("usage: soundisle-cli downloads repair <id> | --all"))
		}
		task, err := api.RepairDownload(ctx, rest[0])
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(task)
		}
		fmt.Printf("Repairing sidecars for %s (%s)\n", task.Name, task.ID)
		return 0
	default:
		return fail(fmt.Errorf("unknown downloads action %q", action))
	}
}

func cmdStatus(ctx context.Context, opts globalOptions) int {
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	health, err := newAPI(client).Health(ctx)
	if err != nil {
		return fail(err)
	}
	info := map[string]any{
		"cliVersion":  cliVersion,
		"coreVersion": health.Version,
		"apiVersion":  health.APIVersion,
		"baseUrl":     client.BaseURL,
		"dataDir":     client.DataDir,
		"managedBy":   client.ManagedBy,
	}
	if d, err := corepath.ReadDiscovery(); err == nil {
		info["pid"] = d.PID
		info["discoveryFile"] = corepath.DiscoveryFile()
	}
	if opts.json {
		return printJSON(info)
	}
	fmt.Printf("core     %s\n", health.Version)
	if health.APIVersion != "" {
		fmt.Printf("api      %s\n", health.APIVersion)
	}
	fmt.Printf("base URL %s\n", client.BaseURL)
	if client.DataDir != "" {
		fmt.Printf("data dir %s\n", client.DataDir)
	}
	if pid, ok := info["pid"]; ok {
		fmt.Printf("pid      %v\n", pid)
	}
	fmt.Printf("discovery %s\n", corepath.DiscoveryFile())
	return 0
}

func cmdLibrary(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("library", flag.ContinueOnError)
	var query, name, artist, album, songJSON, source, quality string
	var offset, limit int
	var scan, apply bool
	fs.StringVar(&query, "query", "", "filter local songs, or search keywords for complete")
	fs.IntVar(&offset, "offset", 0, "pagination offset")
	fs.IntVar(&limit, "limit", 50, "maximum songs")
	fs.BoolVar(&scan, "scan", false, "rescan the music folders first")
	fs.BoolVar(&apply, "apply", false, "with dedupe/trash: actually rename instead of a dry run")
	fs.StringVar(&name, "name", "", "with meta: override the song title")
	fs.StringVar(&artist, "artist", "", "with meta: override the artist")
	fs.StringVar(&album, "album", "", "with meta: override the album")
	fs.StringVar(&songJSON, "song-json", "", "with complete: online song object used for cover/lyrics")
	fs.StringVar(&source, "source", "", "with complete: comma-separated search sources")
	fs.StringVar(&quality, "quality", "studio", "with complete: studio (default) or any")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	changed := map[string]bool{}
	fs.Visit(func(f *flag.Flag) { changed[f.Name] = true })
	rest := fs.Args()
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)
	if len(rest) > 0 {
		switch strings.ToLower(rest[0]) {
		case "dedupe", "deduplicate", "duplicates":
			return runLibraryDedupe(ctx, opts, api, apply)
		case "trash", "quarantine":
			if len(rest) < 2 {
				return usageError("soundisle-cli library trash <path|local:id>... [--apply]")
			}
			return runLibraryTrash(ctx, opts, api, rest[1:], apply)
		case "meta", "edit":
			if len(rest) != 2 {
				return usageError("soundisle-cli library meta <path|local:id> [--name ...] [--artist ...] [--album ...]")
			}
			return runLibraryMeta(ctx, opts, api, rest[1], changed, name, artist, album)
		case "complete", "assets":
			if len(rest) != 2 {
				return usageError("soundisle-cli library complete <path|local:id> [--query ...] [--song-json ...]")
			}
			return runLibraryComplete(ctx, opts, api, rest[1], query, source, songJSON, quality, limit)
		default:
			return usageError("soundisle-cli library [dedupe|trash|meta|complete] [--scan] [--query ...]")
		}
	}
	var out LibraryResponse
	if scan {
		out, err = api.ScanLibrary(ctx)
	} else {
		out, err = api.Library(ctx, query, offset, limit)
	}
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(out)
	}
	printLibrary(out)
	return 0
}

func runLibraryDedupe(ctx context.Context, opts globalOptions, api *API, apply bool) int {
	result, err := api.LibraryDedupe(ctx, apply)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(result)
	}
	if len(result.Groups) == 0 {
		fmt.Println("no duplicate files")
		return 0
	}
	for _, group := range result.Groups {
		fmt.Printf("%s - %s\n", group.Artist, group.Name)
		for _, file := range group.Files {
			marker := "remove"
			if file.Keep {
				marker = "keep  "
			}
			lossless := ""
			if file.Lossless {
				lossless = " lossless"
			}
			fmt.Printf("  %s %-10s %s%s\n", marker, formatBytes(file.Size), file.Path, lossless)
		}
	}
	if !result.Applied {
		fmt.Printf("%d duplicate groups; dry run, use --apply to rename extras to *.dup\n", len(result.Groups))
		return 0
	}
	fmt.Printf("moved %d files to *.dup\n", len(result.Moved))
	for _, skip := range result.Skipped {
		fmt.Fprintf(os.Stderr, "skipped %s: %s\n", skip.Path, skip.Reason)
	}
	return 0
}

func runLibraryTrash(ctx context.Context, opts globalOptions, api *API, paths []string, apply bool) int {
	result, err := api.LibraryTrash(ctx, paths, apply)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(result)
	}
	if len(result.Items) == 0 && len(result.Skipped) == 0 {
		fmt.Println("nothing to quarantine")
		return 0
	}
	for _, item := range result.Items {
		label := item.Name
		if item.Artist != "" && item.Name != "" {
			label = item.Artist + " - " + item.Name
		}
		if label == "" {
			label = item.Path
		}
		fmt.Printf("%s\n  -> %s\n", label, item.Target)
	}
	for _, skip := range result.Skipped {
		fmt.Fprintf(os.Stderr, "skipped %s: %s\n", skip.Path, skip.Reason)
	}
	if !result.Applied {
		fmt.Printf("%d files selected; dry run, use --apply to rename them to *.trash\n", len(result.Items))
		return 0
	}
	fmt.Printf("moved %d files to *.trash\n", len(result.Moved))
	return 0
}

func formatBytes(size int64) string {
	const unit = 1024
	if size < unit {
		return fmt.Sprintf("%d B", size)
	}
	div, exp := int64(unit), 0
	for n := size / unit; n >= unit; n /= unit {
		div *= unit
		exp++
	}
	return fmt.Sprintf("%.1f %cB", float64(size)/float64(div), "KMGTPE"[exp])
}

func cmdSources(ctx context.Context, opts globalOptions) int {
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	out, err := newAPI(client).Sources(ctx)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(out)
	}
	printSources(out)
	return 0
}

func cmdResolve(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("resolve", flag.ContinueOnError)
	var songJSON, sources string
	var limit int
	fs.StringVar(&songJSON, "song-json", "", "resolve an explicit song object as JSON")
	fs.StringVar(&sources, "source", "", "comma-separated source ids")
	fs.IntVar(&limit, "limit", 10, "candidates to search")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	var song model.Song
	if strings.TrimSpace(songJSON) != "" {
		if err := json.Unmarshal([]byte(songJSON), &song); err != nil {
			return fail(fmt.Errorf("invalid --song-json: %w", err))
		}
	} else {
		query := strings.Join(fs.Args(), " ")
		if query == "" {
			fmt.Fprintln(os.Stderr, "usage: soundisle-cli resolve <query> [--source qq]")
			return 2
		}
		resp, err := api.Search(ctx, query, splitList(sources), "song", limit, "studio")
		if err != nil {
			return fail(err)
		}
		if len(resp.Results) == 0 {
			return fail(fmt.Errorf("no match for %q", query))
		}
		song = resp.Results[0]
	}
	out, err := api.Resolve(ctx, song)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(out)
	}
	fmt.Printf("%s\n", client.BaseURL+out.URL)
	return 0
}

func cmdStop(opts globalOptions) int {
	d, err := corepath.ReadDiscovery()
	if err != nil {
		if opts.json {
			return printJSON(map[string]any{"ok": true, "stopped": false, "reason": "no running core"})
		}
		fmt.Println("no running core")
		return 0
	}
	if d.ManagedBy != "cli" {
		return fail(fmt.Errorf("the running core belongs to %s; refusing to stop it", firstNonEmpty(d.ManagedBy, "another process")))
	}
	process, err := os.FindProcess(d.PID)
	if err != nil {
		return fail(err)
	}
	_ = process.Signal(os.Interrupt)
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if err := process.Signal(syscall.Signal(0)); err != nil {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	_ = process.Kill()
	corepath.RemoveDiscovery(d.PID)
	if opts.json {
		return printJSON(map[string]any{"ok": true, "stopped": true, "pid": d.PID})
	}
	fmt.Printf("stopped core (pid %d)\n", d.PID)
	return 0
}

// extractBoolFlag removes --name / -name from anywhere in args and reports
// whether it was present.
func extractBoolFlag(args []string, name string) ([]string, bool) {
	out := make([]string, 0, len(args))
	found := false
	for _, arg := range args {
		if arg == "--"+name || arg == "-"+name {
			found = true
			continue
		}
		out = append(out, arg)
	}
	return out, found
}

// parseInterspersed lets flags appear before or after positional arguments.
// Go's flag package stops at the first positional, which would silently treat
// `search "周杰伦" --source qq` as one long query.
func parseInterspersed(fs *flag.FlagSet, args []string) error {
	flags := make([]string, 0, len(args))
	positional := make([]string, 0, len(args))
	for i := 0; i < len(args); i++ {
		arg := args[i]
		if arg == "--" {
			positional = append(positional, args[i+1:]...)
			break
		}
		if len(arg) < 2 || arg[0] != '-' || arg == "-" {
			positional = append(positional, arg)
			continue
		}
		name := strings.TrimLeft(arg, "-")
		if eq := strings.IndexByte(name, '='); eq >= 0 {
			flags = append(flags, arg)
			continue
		}
		flags = append(flags, arg)
		defined := fs.Lookup(name)
		if defined == nil {
			// Let fs.Parse produce the usual "flag provided but not defined"
			// error instead of consuming the next positional as its value.
			continue
		}
		if boolFlag, ok := defined.Value.(interface{ IsBoolFlag() bool }); ok && boolFlag.IsBoolFlag() {
			continue
		}
		if i+1 < len(args) {
			i++
			flags = append(flags, args[i])
		}
	}
	return fs.Parse(append(flags, positional...))
}

func splitList(value string) []string {
	if strings.TrimSpace(value) == "" {
		return nil
	}
	parts := strings.Split(value, ",")
	out := make([]string, 0, len(parts))
	for _, part := range parts {
		if part = strings.TrimSpace(part); part != "" {
			out = append(out, part)
		}
	}
	return out
}

func fail(err error) int {
	fmt.Fprintln(os.Stderr, "error:", err)
	return 1
}

// failJSON keeps stdout machine-readable when --json is set. The error object
// goes to stdout, the human-readable copy still goes to stderr.
func failJSON(err error, jsonMode bool) int {
	if jsonMode {
		_ = json.NewEncoder(os.Stdout).Encode(map[string]string{"error": err.Error()})
	}
	return fail(err)
}

func printJSON(value any) int {
	encoder := json.NewEncoder(os.Stdout)
	encoder.SetIndent("", "  ")
	if err := encoder.Encode(value); err != nil {
		return fail(err)
	}
	return 0
}

func printUsage(w *os.File) {
	fmt.Fprintf(w, `soundisle-cli %s - script and agent access to Soundisle

Usage:
  soundisle-cli [global flags] <command> [command flags]

Commands:
  search <query>       Search songs across music sources
  download <query...>  Search and enqueue downloads (batch queries, --song-json,
                       --songs-json, --dry-run, --wait, --profile, --format,
                       --tier, --bitrate, --min-bitrate, --prefer-lossless,
                       --continue-on-error, --idempotency-key)
  downloads [action]   List tasks, or cancel/retry/repair one (repair --all)
  status               Show core version and connection details
  doctor               Check core, app, sources, cookies and write access
  settings             Show download/theme/search preferences, or update them
  discover [action]    Recommendations, charts, categories and hot songs
  library [action]     List or rescan local music; dedupe, trash, meta or complete
  tools [action]       Desktop media toolbox: convert, trim, extract, repair jobs
  history [mode]       Recent plays (recent) or listening stats (stats, --days N)
  backup export|import Back up playlists, favorites, settings and history, or
                       merge-import a backup file (export [--out FILE] | import FILE)
  export [action]      Export to a TF-card/device folder (--target tf-card-mp3
                       --to DIR --wait), or manage jobs (list, presets, show,
                       cancel, retry); see "export help"
  export m3u           Write a collection, the queue or a songs JSON as .m3u8
  import m3u           Match an .m3u/.m3u8 against the library (--create saves)
  events               Stream download/playback events (--type, --since)
  playlists [action]   List, show, create, rename, delete, add or remove
                       songs in local playlists
  sources              List available music sources
  resolve <query>      Resolve a song to a playable stream URL
  player [action]      Show or control playback (play, pause, toggle, next,
                       previous, stop, seek <time>, volume <0-100>)
  queue [action]       Show or edit the playback queue (replace, add, insert,
                       set, remove, jump, next, prev, shuffle, clear)
  stop                 Stop a core started by the CLI
  mcp                  Run an MCP server on stdin/stdout
  skill [action]       Print or install the agent skill (show, path, install)
  version              Print the CLI version

Global flags:
  --json               Machine-readable output
  --core <url>         Connect to a running core instead of discovering one
  --token <token>      Token for --core (or SOUNDISLE_TOKEN)
  --token-file <path>  Read the token from a file (or SOUNDISLE_TOKEN_FILE)
  --core-bin <path>    soundisle-core path (or SOUNDISLE_CORE_BIN)
  --data-dir <dir>     Data directory for a CLI-managed core
  --state-dir <dir>    Directory holding the discovery file

Examples:
  soundisle-cli search "周杰伦 七里香" --source qq,kugou --limit 5
  soundisle-cli download "周杰伦 七里香" --wait
  soundisle-cli downloads --status done --json
  soundisle-cli library --scan

The CLI reuses a core advertised in %s.
If none is running it starts one; downloads keep it alive so they can finish
in the background. Use "soundisle-cli stop" to shut it down.
`, cliVersion, corepath.DiscoveryFile())
}
