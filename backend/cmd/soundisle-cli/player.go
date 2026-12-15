package main

import (
	"context"
	"fmt"
	"os"
	"strconv"
	"strings"

	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// cmdPlayer reads and controls the desktop player through the core. The app
// long-polls the core for these commands, so playback keeps using the platform
// player (queue, media keys, audio focus) instead of a second audio engine.
func cmdPlayer(ctx context.Context, opts globalOptions, args []string) int {
	action := "status"
	var value string
	if len(args) > 0 {
		action = strings.ToLower(args[0])
		if len(args) > 1 {
			value = strings.Join(args[1:], " ")
		}
	}
	if action == "prev" {
		action = "previous"
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	if action == "status" {
		state, err := api.PlayerState(ctx)
		if err != nil {
			return fail(err)
		}
		if opts.json {
			return printJSON(state)
		}
		printPlayer(state)
		return 0
	}

	var position, volume *float64
	switch action {
	case "play", "pause", "toggle", "next", "previous", "stop":
		if value != "" {
			fmt.Fprintf(os.Stderr, "player %s does not take a value\n", action)
			return 2
		}
	case "seek":
		if strings.TrimSpace(value) == "" {
			fmt.Fprintln(os.Stderr, "usage: soundisle-cli player seek <seconds|mm:ss>")
			return 2
		}
		seconds, err := parseClock(value)
		if err != nil {
			return fail(err)
		}
		position = &seconds
	case "volume":
		if strings.TrimSpace(value) == "" {
			fmt.Fprintln(os.Stderr, "usage: soundisle-cli player volume <0-100>")
			return 2
		}
		percent, err := strconv.ParseFloat(strings.TrimSuffix(strings.TrimSpace(value), "%"), 64)
		if err != nil || percent < 0 || percent > 100 {
			return fail(fmt.Errorf("volume must be a percentage between 0 and 100"))
		}
		level := percent / 100
		volume = &level
	default:
		fmt.Fprintf(os.Stderr, "unknown player action %q\n", action)
		fmt.Fprintln(os.Stderr, "actions: status, play, pause, toggle, next, previous, stop, seek, volume")
		return 2
	}

	command, err := api.PlayerCommand(ctx, action, position, volume)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(command)
	}
	fmt.Printf("%s\n", action)
	return 0
}

func printPlayer(state coreapi.PlayerSnapshot) {
	if !state.Available {
		fmt.Println("player   not connected (open the Soundisle desktop app)")
		return
	}
	status := "paused"
	if state.Song == nil {
		status = "idle"
	} else if state.Playing {
		status = "playing"
	}
	fmt.Printf("player   %s\n", status)
	if state.Song != nil {
		artist := state.Song.Artist
		if artist == "" {
			artist = "未知歌手"
		}
		name := state.Song.Name
		if name == "" {
			name = "未知歌曲"
		}
		fmt.Printf("song     %s - %s\n", artist, name)
		if state.Song.Source != "" {
			fmt.Printf("source   %s\n", state.Song.Source)
		}
	}
	if state.Duration > 0 {
		fmt.Printf("position %s / %s\n", formatClock(state.Position), formatClock(state.Duration))
	} else if state.Position > 0 {
		fmt.Printf("position %s\n", formatClock(state.Position))
	}
	fmt.Printf("volume   %.0f%%\n", state.Volume*100)
	if state.QueueLength > 0 {
		fmt.Printf("queue    %d/%d\n", state.Index+1, state.QueueLength)
	}
}

func formatClock(seconds float64) string {
	if seconds < 0 {
		seconds = 0
	}
	total := int(seconds + 0.5)
	hours := total / 3600
	minutes := (total % 3600) / 60
	secs := total % 60
	if hours > 0 {
		return fmt.Sprintf("%d:%02d:%02d", hours, minutes, secs)
	}
	return fmt.Sprintf("%d:%02d", minutes, secs)
}

// parseClock accepts plain seconds (90, 90.5) and colon forms (1:30, 1:02:03).
func parseClock(value string) (float64, error) {
	value = strings.TrimSpace(value)
	if value == "" {
		return 0, fmt.Errorf("empty time")
	}
	parts := strings.Split(value, ":")
	if len(parts) == 1 {
		seconds, err := strconv.ParseFloat(parts[0], 64)
		if err != nil || seconds < 0 {
			return 0, fmt.Errorf("invalid time %q", value)
		}
		return seconds, nil
	}
	if len(parts) > 3 {
		return 0, fmt.Errorf("invalid time %q", value)
	}
	total := 0.0
	for index, part := range parts {
		number, err := strconv.ParseFloat(strings.TrimSpace(part), 64)
		if err != nil || number < 0 {
			return 0, fmt.Errorf("invalid time %q", value)
		}
		// The last component may be fractional seconds; the others are whole
		// minutes/hours.
		if index < len(parts)-1 && number != float64(int(number)) {
			return 0, fmt.Errorf("invalid time %q", value)
		}
		total = total*60 + number
	}
	return total, nil
}
