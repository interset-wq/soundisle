package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"strings"
	"time"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// cmdEvents streams core notifications (download progress/completion and
// playback changes) so an agent can react without polling the whole list.
func cmdEvents(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("events", flag.ContinueOnError)
	var typeList string
	var since int64
	var limit, timeout int
	fs.StringVar(&typeList, "type", "", "comma-separated types, e.g. download,download.done,playback.changed")
	fs.Int64Var(&since, "since", -1, "replay events after this sequence number (-1 = live only)")
	fs.IntVar(&limit, "limit", 0, "stop after N events (0 = until interrupted)")
	fs.IntVar(&timeout, "timeout", 0, "stop after N seconds (0 = until interrupted)")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	if fs.NArg() > 0 {
		return usageError("soundisle-cli events takes no arguments")
	}
	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	types := splitList(typeList)
	if err := validateEventTypes(types); err != nil {
		return fail(err)
	}
	var sincePtr *int64
	if since >= 0 {
		value := since
		sincePtr = &value
	}
	var deadline time.Time
	if timeout > 0 {
		deadline = time.Now().Add(time.Duration(timeout) * time.Second)
	}
	printed := 0
	for {
		wait := 20
		if !deadline.IsZero() {
			remaining := int(time.Until(deadline).Seconds())
			if remaining <= 0 {
				return 0
			}
			if remaining < wait {
				wait = remaining
			}
			if wait <= 0 {
				wait = 1
			}
		}
		resp, err := api.Events(ctx, sincePtr, types, wait, 0)
		if err != nil {
			if ctx.Err() != nil {
				return 0
			}
			return fail(err)
		}
		for _, event := range resp.Events {
			printEvent(opts, event)
			printed++
			cursor := event.Seq
			sincePtr = &cursor
			if limit > 0 && printed >= limit {
				return 0
			}
		}
		if len(resp.Events) == 0 {
			cursor := resp.Cursor
			sincePtr = &cursor
		}
		if !deadline.IsZero() && !time.Now().Before(deadline) {
			return 0
		}
	}
}

func printEvent(opts globalOptions, event Event) {
	if opts.json {
		_ = printJSON(event)
		return
	}
	switch {
	case strings.HasPrefix(event.Type, "download."):
		var payload struct {
			Task     coreapi.DownloadTask `json:"task"`
			Progress float64              `json:"progress"`
		}
		if json.Unmarshal(event.Data, &payload) == nil {
			printDownloadEvent(event.Type, payload.Task, payload.Progress)
			return
		}
	case event.Type == "playback.changed":
		var payload struct {
			Player coreapi.PlayerSnapshot `json:"player"`
		}
		if json.Unmarshal(event.Data, &payload) == nil {
			printPlaybackEvent(payload.Player)
			return
		}
	}
	fmt.Printf("%s  %s\n", event.Type, compactJSON(event.Data))
}

func printDownloadEvent(typ string, task coreapi.DownloadTask, progress float64) {
	line := fmt.Sprintf("%-19s %s  %s", typ, task.ID, task.Status)
	if task.Name != "" {
		song := task.Song
		if song.Name == "" {
			song.Name, song.Artist, song.Source = task.Name, task.Artist, task.Source
		}
		line += "  " + formatSong(0, song)
	}
	if task.Fallback {
		line += fmt.Sprintf(" <- %s", task.ActualSource)
	}
	if task.ActualBitrate > 0 {
		line += fmt.Sprintf(" %dkbps", task.ActualBitrate)
	}
	if typ == "download.progress" && task.Total > 0 {
		line += fmt.Sprintf(" %.0f%%", progress*100)
	}
	if task.Error != "" {
		line += "  " + task.Error
	}
	fmt.Println(line)
}

func printPlaybackEvent(player coreapi.PlayerSnapshot) {
	status := "idle"
	switch {
	case !player.Available:
		status = "disconnected"
	case player.Playing:
		status = "playing"
	default:
		status = "paused"
	}
	line := fmt.Sprintf("%-19s %s", "playback.changed", status)
	if player.Song != nil {
		line += "  " + formatSong(0, *player.Song)
	}
	fmt.Println(line)
}

func compactJSON(raw json.RawMessage) string {
	if len(raw) == 0 {
		return ""
	}
	var value any
	if json.Unmarshal(raw, &value) != nil {
		return string(raw)
	}
	encoded, err := json.Marshal(value)
	if err != nil {
		return string(raw)
	}
	return string(encoded)
}

// knownEventTypes mirrors the types the core publishes.
var knownEventTypes = []string{
	"download.queued",
	"download.started",
	"download.progress",
	"download.done",
	"download.failed",
	"download.canceled",
	"export.queued",
	"export.started",
	"export.progress",
	"export.item",
	"export.done",
	"export.partial",
	"export.failed",
	"export.canceled",
	"tools.queued",
	"tools.started",
	"tools.progress",
	"tools.done",
	"tools.failed",
	"tools.canceled",
	"playback.changed",
	"settings.changed",
	"collection.changed",
}

// validateEventTypes rejects typos instead of silently streaming nothing. The
// core accepts exact types, bare group prefixes ("download") and wildcards
// ("download.*"); all three forms stay valid here.
func validateEventTypes(types []string) error {
	for _, typ := range types {
		if eventTypeKnown(typ) {
			continue
		}
		return fmt.Errorf(
			"unknown event type %q (available: %s)",
			typ,
			strings.Join(knownEventTypes, ", "),
		)
	}
	return nil
}

func eventTypeKnown(pattern string) bool {
	p := strings.TrimSpace(pattern)
	if p == "" {
		return true
	}
	p = strings.TrimSuffix(p, "*")
	p = strings.TrimSuffix(p, ".")
	for _, known := range knownEventTypes {
		if p == known {
			return true
		}
		if !strings.Contains(p, ".") && strings.HasPrefix(known, p+".") {
			return true
		}
	}
	return false
}
