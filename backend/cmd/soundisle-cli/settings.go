package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"strings"

	coreapi "github.com/interset/music-app/backend/internal/api"
)

// cmdSettings reads or updates the preferences shared with the desktop app.
// The core treats PUT /api/settings as a full replacement, so every update
// starts by reading the current object and merging only the supplied flags.
func cmdSettings(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("settings", flag.ContinueOnError)
	var downloadDir, filenameTemplate, sources, quality, theme string
	var embedLyrics bool
	fs.StringVar(&downloadDir, "download-dir", "", "folder new downloads are written to")
	fs.StringVar(&filenameTemplate, "filename-template", "", "file name pattern, e.g. '{artist} - {name}'")
	fs.BoolVar(&embedLyrics, "embed-lyrics", true, "embed lyrics into downloaded files (--embed-lyrics=false to disable)")
	fs.StringVar(&sources, "sources", "", "comma-separated default search sources")
	fs.StringVar(&quality, "preferred-quality", "", "preferred download quality, e.g. best or studio")
	fs.StringVar(&theme, "theme", "", "system, light or dark")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	if len(fs.Args()) > 0 {
		fmt.Fprintln(os.Stderr, "usage: soundisle settings [--download-dir DIR] [--filename-template T] [--sources qq,kugou] [--theme system|light|dark]")
		return 2
	}
	changed := map[string]bool{}
	fs.Visit(func(f *flag.Flag) { changed[f.Name] = true })
	if value := strings.ToLower(strings.TrimSpace(theme)); changed["theme"] && value != "system" && value != "light" && value != "dark" {
		return fail(fmt.Errorf("--theme must be system, light or dark"))
	}

	client, err := opts.connect()
	if err != nil {
		return fail(err)
	}
	defer client.Close(true)
	api := newAPI(client)

	current, err := api.Settings(ctx)
	if err != nil {
		return fail(err)
	}
	if len(changed) == 0 {
		if opts.json {
			return printJSON(current)
		}
		printSettings(current)
		return 0
	}

	if changed["download-dir"] {
		current.DownloadDir = strings.TrimSpace(downloadDir)
	}
	if changed["filename-template"] {
		current.FilenameTemplate = strings.TrimSpace(filenameTemplate)
	}
	if changed["embed-lyrics"] {
		current.EmbedLyrics = embedLyrics
	}
	if changed["sources"] {
		list := splitList(sources)
		if len(list) == 0 {
			return fail(fmt.Errorf("--sources cannot be empty"))
		}
		current.DefaultSearch = list
	}
	if changed["preferred-quality"] {
		current.PreferredQuality = strings.TrimSpace(quality)
	}
	if changed["theme"] {
		current.ThemeMode = strings.ToLower(strings.TrimSpace(theme))
	}

	updated, err := api.UpdateSettings(ctx, current)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(updated)
	}
	printSettings(updated)
	return 0
}

func printSettings(settings coreapi.Settings) {
	fmt.Printf("downloadDir:        %s\n", settings.DownloadDir)
	fmt.Printf("filenameTemplate:   %s\n", settings.FilenameTemplate)
	fmt.Printf("embedLyrics:        %t\n", settings.EmbedLyrics)
	fmt.Printf("defaultSources:     %s\n", strings.Join(settings.DefaultSearch, ", "))
	fmt.Printf("preferredQuality:   %s\n", settings.PreferredQuality)
	fmt.Printf("themeMode:          %s\n", settings.ThemeMode)
}
