package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
	"github.com/interset-wq/soundisle/backend/internal/mediaexec"
)

func printToolsUsage(w *os.File) {
	fmt.Fprintf(w, `soundisle-cli tools - desktop media toolbox

Usage:
  soundisle-cli tools capabilities [--refresh]
  soundisle-cli tools inspect <path>
  soundisle-cli tools jobs
  soundisle-cli tools cancel <id>
  soundisle-cli tools retry <id>
  soundisle-cli tools remove <id>
  soundisle-cli tools clear
  soundisle-cli tools convert <input...> --format <mp3|m4a|flac|wav|ogg>
      [--bitrate 192] [--sample-rate 0] [--channels keep|mono|stereo]
  soundisle-cli tools trim <input...> --start <mm:ss.mmm> --end <mm:ss.mmm>
      [--fade-in <seconds>] [--fade-out <seconds>] [--format <ext>]
  soundisle-cli tools extract <input...> [--format mp3|m4a|flac|wav]
      [--track 0] [--title <title>]
  soundisle-cli tools repair <path...> [--ops rename,lrc,meta]
      [--conflict skip|number|abort] [--apply]
  soundisle-cli tools repairs
  soundisle-cli tools rollback <record-id>

Shared run flags:
  --output-dir <dir>   Output folder (default: library's Soundisle/Toolbox)
  --wait               Wait until queued jobs finish
  --timeout <seconds>  Wait timeout (default 600)

Repair previews by default; pass --apply to write changes. Audio bytes are
never rewritten: repair renames files, rewrites .lrc as UTF-8 and updates
local_meta, and rollback restores the previous state.
`)
}

func cmdTools(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) == 0 || args[0] == "help" || args[0] == "-h" || args[0] == "--help" {
		printToolsUsage(os.Stdout)
		return 0
	}
	sub, rest := args[0], args[1:]
	switch sub {
	case "capabilities":
		return cmdToolsCapabilities(ctx, opts, rest)
	case "inspect":
		return cmdToolsInspect(ctx, opts, rest)
	case "jobs":
		return cmdToolsJobs(ctx, opts, rest)
	case "cancel", "retry":
		return cmdToolsJobAction(ctx, opts, sub, rest)
	case "remove":
		return cmdToolsRemove(ctx, opts, rest)
	case "clear":
		return cmdToolsClear(ctx, opts, rest)
	case "convert", "trim", "extract":
		return cmdToolsEnqueue(ctx, opts, sub, rest)
	case "repair":
		return cmdToolsRepair(ctx, opts, rest)
	case "repairs":
		return cmdToolsRepairs(ctx, opts, rest)
	case "rollback":
		return cmdToolsRollback(ctx, opts, rest)
	default:
		fmt.Fprintf(os.Stderr, "unknown tools command %q\n\n", sub)
		printToolsUsage(os.Stderr)
		return 2
	}
}

func cmdToolsCapabilities(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("tools capabilities", flag.ContinueOnError)
	var refresh bool
	fs.BoolVar(&refresh, "refresh", false, "bypass the probe cache")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	caps, err := newAPI(client).ToolCapabilities(ctx, refresh)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(caps)
	}
	if !caps.FFmpegAvailable {
		fmt.Printf("ffmpeg: unavailable (%s)\n", firstNonEmpty(caps.Message, "not found"))
	} else {
		source := caps.FFmpegSource
		if source == "" {
			source = mediaexec.SourceSystem
		}
		fmt.Printf("ffmpeg: %s (%s, %s)\n", caps.FFmpegPath, caps.FFmpegVersion, source)
	}
	for _, format := range caps.OutputFormats {
		state := "unavailable"
		if format.Available {
			state = "ok"
		}
		fmt.Printf("  output %-4s %-12s %s\n", format.ID, format.Encoder, state)
	}
	fmt.Printf("default output: %s\n", caps.DefaultOutputDir)
	return 0
}

func cmdToolsInspect(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) != 1 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli tools inspect <path>")
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	info, err := newAPI(client).InspectToolMedia(ctx, args[0])
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(info)
	}
	fmt.Printf("path: %s\n", info.Path)
	if info.Title != "" {
		fmt.Printf("title: %s\n", info.Title)
	}
	fmt.Printf("duration: %s\n", formatClock(float64(info.DurationMs)/1000))
	for _, track := range info.AudioTracks {
		fmt.Printf("track %d: %s %dch %dkbps %s %s\n", track.Index, track.Codec,
			track.Channels, track.BitrateKbps, track.Language, track.Title)
	}
	return 0
}

func cmdToolsJobs(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("tools jobs", flag.ContinueOnError)
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	out, err := newAPI(client).ToolJobs(ctx)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(out)
	}
	if len(out.Jobs) == 0 {
		fmt.Println("no tool jobs")
		return 0
	}
	for _, job := range out.Jobs {
		printToolJob(job)
	}
	return 0
}

func printToolJob(job coreapi.ToolJob) {
	line := fmt.Sprintf("%s  %-8s %-7s %3.0f%%  %s", job.ID, job.Status, job.Kind,
		job.Progress*100, filepath.Base(job.Input))
	fmt.Println(line)
	if job.Output != "" {
		fmt.Printf("  output: %s\n", job.Output)
	}
	if len(job.Notes) > 0 {
		fmt.Printf("  notes:  %s\n", strings.Join(job.Notes, "; "))
	}
	if job.Error != "" {
		fmt.Printf("  error:  %s (%s)\n", job.Error, job.ErrorKind)
	}
}

func cmdToolsJobAction(ctx context.Context, opts globalOptions, action string, args []string) int {
	if len(args) != 1 {
		fmt.Fprintf(os.Stderr, "usage: soundisle-cli tools %s <id>\n", action)
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	api := newAPI(client)
	var job coreapi.ToolJob
	if action == "cancel" {
		job, err = api.CancelToolJob(ctx, args[0])
	} else {
		job, err = api.RetryToolJob(ctx, args[0])
	}
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(job)
	}
	printToolJob(job)
	return 0
}

func cmdToolsRemove(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) != 1 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli tools remove <id>")
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	if err := newAPI(client).RemoveToolJob(ctx, args[0]); err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]any{"removed": true})
	}
	fmt.Printf("removed %s\n", args[0])
	return 0
}

func cmdToolsClear(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("tools clear", flag.ContinueOnError)
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	removed, err := newAPI(client).ClearFinishedToolJobs(ctx)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]int{"removed": removed})
	}
	fmt.Printf("cleared %d finished tool jobs\n", removed)
	return 0
}

func cmdToolsEnqueue(ctx context.Context, opts globalOptions, kind string, args []string) int {
	fs := flag.NewFlagSet("tools "+kind, flag.ContinueOnError)
	var outputDir, format, channels, title, startText, endText string
	var bitrate, sampleRate, track, timeout int
	var fadeIn, fadeOut float64
	var wait bool
	fs.StringVar(&outputDir, "output-dir", "", "output folder")
	fs.StringVar(&format, "format", "", "output format")
	fs.IntVar(&bitrate, "bitrate", 0, "lossy bitrate in kbps")
	fs.IntVar(&sampleRate, "sample-rate", 0, "sample rate in Hz (0 keeps it)")
	fs.StringVar(&channels, "channels", "keep", "keep, mono or stereo")
	fs.StringVar(&startText, "start", "", "trim start (mm:ss.mmm)")
	fs.StringVar(&endText, "end", "", "trim end (mm:ss.mmm)")
	fs.Float64Var(&fadeIn, "fade-in", 0, "fade-in seconds (0-5)")
	fs.Float64Var(&fadeOut, "fade-out", 0, "fade-out seconds (0-5)")
	fs.IntVar(&track, "track", 0, "zero-based audio track for extract")
	fs.StringVar(&title, "title", "", "output title for extract")
	fs.BoolVar(&wait, "wait", false, "wait until every queued job finishes")
	fs.IntVar(&timeout, "timeout", 600, "seconds to wait with --wait")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	inputs := fs.Args()
	if len(inputs) == 0 {
		return failJSON(fmt.Errorf("at least one input file is required"), opts.json)
	}
	req := coreapi.ToolEnqueueRequest{
		Kind:      kind,
		Inputs:    inputs,
		OutputDir: outputDir,
		Options: coreapi.ToolOptions{
			Format:      format,
			BitrateKbps: bitrate,
			SampleRate:  sampleRate,
			Track:       track,
			Title:       title,
		},
	}
	if kind == "convert" {
		req.Options.Channels = channels
	}
	switch kind {
	case "convert":
		if strings.TrimSpace(format) == "" {
			return failJSON(fmt.Errorf("--format is required (mp3, m4a, flac, wav or ogg)"), opts.json)
		}
	case "trim":
		if startText == "" || endText == "" {
			return failJSON(fmt.Errorf("--start and --end are required (mm:ss.mmm)"), opts.json)
		}
		startMs, ok := parseClockMs(startText)
		if !ok {
			return failJSON(fmt.Errorf("invalid --start %q: use mm:ss.mmm", startText), opts.json)
		}
		endMs, ok := parseClockMs(endText)
		if !ok {
			return failJSON(fmt.Errorf("invalid --end %q: use mm:ss.mmm", endText), opts.json)
		}
		if fadeIn < 0 || fadeIn > 5 || fadeOut < 0 || fadeOut > 5 {
			return failJSON(fmt.Errorf("--fade-in and --fade-out must be between 0 and 5 seconds"), opts.json)
		}
		req.Options.StartMs = startMs
		req.Options.EndMs = endMs
		req.Options.FadeInMs = int(fadeIn*1000 + 0.5)
		req.Options.FadeOutMs = int(fadeOut*1000 + 0.5)
	case "extract":
		req.Options.Title = title
	}

	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	keepCore := false
	defer func() { client.Close(!keepCore) }()
	api := newAPI(client)
	result, err := api.EnqueueTools(ctx, req)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if len(result.Rejected) > 0 && !opts.json {
		for _, rejected := range result.Rejected {
			fmt.Fprintf(os.Stderr, "rejected %s: %s\n", rejected.Input, rejected.Reason)
		}
	}
	if opts.json && !wait {
		return printJSON(result)
	}
	if !opts.json {
		for _, job := range result.Jobs {
			fmt.Printf("queued %s  %s  %s\n", job.ID, job.Kind, filepath.Base(job.Input))
		}
	}
	if !wait {
		keepCore = len(result.Jobs) > 0
		if !opts.json {
			fmt.Println("check with: soundisle-cli tools jobs")
		}
		return 0
	}
	ids := make([]string, 0, len(result.Jobs))
	for _, job := range result.Jobs {
		ids = append(ids, job.ID)
	}
	final, waitErr := api.WaitToolJobs(ctx, ids, timeout, nil)
	if waitErr != nil && waitErr != errTimeout {
		return failJSON(waitErr, opts.json)
	}
	if opts.json {
		payload := map[string]any{"queued": result, "final": final}
		if waitErr == errTimeout {
			payload["timedOut"] = true
		}
		if code := printJSON(payload); code != 0 {
			return code
		}
	} else {
		wanted := make(map[string]bool, len(ids))
		for _, id := range ids {
			wanted[id] = true
		}
		for _, job := range final.Jobs {
			if wanted[job.ID] {
				printToolJob(job)
			}
		}
	}
	if waitErr == errTimeout {
		fmt.Fprintf(os.Stderr, "still running after %ds; use `soundisle-cli tools jobs` to check\n", timeout)
		return 1
	}
	for _, job := range final.Jobs {
		for _, id := range ids {
			if job.ID == id && job.Status == coreapi.ToolStatusFailed {
				return 1
			}
		}
	}
	return 0
}

func repairRequestFromFlags(paths []string, opsText, conflict string) (coreapi.RepairRequest, error) {
	normalized := make([]string, 0, len(paths))
	for _, raw := range paths {
		path, err := normalizeLocalPath(raw)
		if err != nil {
			return coreapi.RepairRequest{}, err
		}
		normalized = append(normalized, path)
	}
	if len(normalized) == 0 {
		return coreapi.RepairRequest{}, fmt.Errorf("at least one path is required")
	}
	return coreapi.RepairRequest{
		Paths:    normalized,
		Ops:      splitList(opsText),
		Conflict: conflict,
	}, nil
}

func cmdToolsRepair(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("tools repair", flag.ContinueOnError)
	var ops, conflict string
	var apply bool
	fs.StringVar(&ops, "ops", "", "comma-separated ops: rename,lrc,meta (default all)")
	fs.StringVar(&conflict, "conflict", "skip", "skip, number or abort")
	fs.BoolVar(&apply, "apply", false, "apply the repair instead of only previewing")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	req, err := repairRequestFromFlags(fs.Args(), ops, conflict)
	if err != nil {
		return failJSON(err, opts.json)
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	api := newAPI(client)
	if !apply {
		plan, err := api.ToolRepairPreview(ctx, req)
		if err != nil {
			return failJSON(err, opts.json)
		}
		if opts.json {
			return printJSON(plan)
		}
		printRepairPlan(plan)
		return 0
	}
	record, plan, err := api.ToolRepairApply(ctx, req)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]any{"record": record, "plan": plan})
	}
	printRepairPlan(plan)
	fmt.Printf("applied repair %s (%d changes); rollback with: soundisle-cli tools rollback %s\n",
		record.ID, len(record.Changes), record.ID)
	return 0
}

func printRepairPlan(plan coreapi.RepairPlan) {
	if len(plan.Changes) == 0 {
		fmt.Println("nothing to repair")
		return
	}
	for _, change := range plan.Changes {
		state := ""
		if change.Skipped {
			state = " [skipped: " + change.Reason + "]"
		}
		field := change.Op
		if change.Field != "" {
			field += "." + change.Field
		}
		fmt.Printf("%-12s %s: %s -> %s%s\n", field, filepath.Base(change.Path),
			change.Before, change.After, state)
	}
	fmt.Printf("pending: %d, conflicts: %d, aborted: %v\n", plan.Pending, plan.Conflicts, plan.Aborted)
}

func cmdToolsRepairs(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("tools repairs", flag.ContinueOnError)
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	records, err := newAPI(client).ToolRepairRecords(ctx)
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]any{"records": records})
	}
	if len(records) == 0 {
		fmt.Println("no repair records")
		return 0
	}
	for _, record := range records {
		state := "active"
		if record.RolledBack {
			state = "rolled back"
		}
		fmt.Printf("%s  %s  ops=%s  changes=%d  %s\n", record.ID,
			record.CreatedAt.Format(time.RFC3339), strings.Join(record.Ops, ","),
			len(record.Changes), state)
	}
	return 0
}

func cmdToolsRollback(ctx context.Context, opts globalOptions, args []string) int {
	if len(args) != 1 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli tools rollback <record-id>")
		return 2
	}
	client, err := opts.connect()
	if err != nil {
		return failJSON(err, opts.json)
	}
	defer client.Close(true)
	record, err := newAPI(client).ToolRepairRollback(ctx, args[0])
	if err != nil {
		return failJSON(err, opts.json)
	}
	if opts.json {
		return printJSON(map[string]any{"record": record})
	}
	fmt.Printf("rolled back repair %s (%d changes)\n", record.ID, len(record.Changes))
	return 0
}
