package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
	coreapi "github.com/interset-wq/soundisle/backend/internal/api"
)

// cmdSettings reads or updates the preferences shared with the desktop app.
// The core treats PUT /api/v1/settings as a full replacement, so every update
// starts by reading the current object and merging only the supplied flags.
func cmdSettings(ctx context.Context, opts globalOptions, args []string) int {
	fs := flag.NewFlagSet("settings", flag.ContinueOnError)
	var downloadDir, filenameTemplate, sources, quality, theme, assetCacheDir string
	var loudnessMode string
	var loudnessTarget float64
	var embedLyrics, exportAssets bool
	fs.StringVar(&downloadDir, "download-dir", "", "folder new downloads are written to")
	fs.StringVar(&filenameTemplate, "filename-template", "", "file name pattern, e.g. '{artist} - {name}'")
	fs.BoolVar(&embedLyrics, "embed-lyrics", true, "download lyrics/cover art into the asset cache (--embed-lyrics=false to disable)")
	fs.BoolVar(&exportAssets, "export-assets", false, "also write .lrc/.cover files next to downloaded audio")
	fs.StringVar(&assetCacheDir, "asset-cache-dir", "", "folder for cached lyrics/cover art")
	fs.StringVar(&loudnessMode, "loudness-mode", "", "off, track, queue or album")
	fs.Float64Var(&loudnessTarget, "loudness-target", 0, "target loudness in LUFS (-18..-12)")
	fs.StringVar(&sources, "sources", "", "comma-separated default search sources")
	fs.StringVar(&quality, "preferred-quality", "", "legacy preferred download quality, e.g. best or studio")
	var downloadProfile, downloadTier, preferredFormat, playbackQuality string
	fs.StringVar(&downloadProfile, "download-profile", "", "download quality profile: compact, standard, high, lossless or best")
	fs.StringVar(&downloadTier, "download-tier", "", "remembered exact download tier such as ultra or lossless (empty clears)")
	fs.StringVar(&preferredFormat, "preferred-format", "", "preferred target format such as mp3, or empty for any")
	fs.StringVar(&playbackQuality, "playback-quality", "", "playback quality profile: compact, standard, high, lossless or best")
	fs.StringVar(&theme, "theme", "", "system, light or dark")
	if err := parseInterspersed(fs, args); err != nil {
		return 2
	}
	if len(fs.Args()) > 0 {
		fmt.Fprintln(os.Stderr, "usage: soundisle-cli settings [--download-dir DIR] [--filename-template T] [--sources qq,kugou] [--theme system|light|dark]")
		return 2
	}
	changed := map[string]bool{}
	fs.Visit(func(f *flag.Flag) { changed[f.Name] = true })
	if value := strings.ToLower(strings.TrimSpace(theme)); changed["theme"] && value != "system" && value != "light" && value != "dark" {
		return fail(fmt.Errorf("--theme must be system, light or dark"))
	}
	if value := strings.ToLower(strings.TrimSpace(loudnessMode)); changed["loudness-mode"] &&
		value != "off" && value != "track" && value != "album" && value != "queue" {
		return fail(fmt.Errorf("--loudness-mode must be off, track, queue or album"))
	}
	if changed["loudness-target"] && (loudnessTarget > -12 || loudnessTarget < -18) {
		return fail(fmt.Errorf("--loudness-target must be between -18 and -12 LUFS"))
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
	if changed["export-assets"] {
		current.ExportAssetsToSongFolder = exportAssets
	}
	if changed["asset-cache-dir"] {
		current.AssetCacheDir = strings.TrimSpace(assetCacheDir)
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
	if changed["download-profile"] {
		current.DownloadProfile = strings.ToLower(strings.TrimSpace(downloadProfile))
	}
	if changed["download-tier"] {
		if value := strings.ToLower(strings.TrimSpace(downloadTier)); value != "" {
			normalized, ok := model.NormalizeAudioQuality(value)
			if !ok || normalized == model.AudioQualityAuto || normalized == model.AudioQualityPreview {
				return fail(fmt.Errorf("--download-tier must be a supported source tier or empty"))
			}
			current.DownloadTier = string(normalized)
		} else {
			current.DownloadTier = ""
		}
	}
	if changed["preferred-format"] {
		current.PreferredFormat = strings.ToLower(strings.TrimSpace(preferredFormat))
	}
	if changed["playback-quality"] {
		current.PlaybackQuality = strings.ToLower(strings.TrimSpace(playbackQuality))
	}
	if changed["theme"] {
		current.ThemeMode = strings.ToLower(strings.TrimSpace(theme))
	}
	if changed["loudness-mode"] {
		current.LoudnessMode = strings.ToLower(strings.TrimSpace(loudnessMode))
	}
	if changed["loudness-target"] {
		current.LoudnessTarget = loudnessTarget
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
	fmt.Printf("saveAssets:         %t\n", settings.EmbedLyrics)
	fmt.Printf("exportAssetsToSongFolder: %t\n", settings.ExportAssetsToSongFolder)
	fmt.Printf("assetCacheDir:      %s\n", settings.AssetCacheDir)
	fmt.Printf("loudnessMode:       %s\n", settings.LoudnessMode)
	fmt.Printf("loudnessTarget:     %.0f LUFS\n", settings.LoudnessTarget)
	fmt.Printf("defaultSources:     %s\n", strings.Join(settings.DefaultSearch, ", "))
	fmt.Printf("preferredQuality:   %s\n", settings.PreferredQuality)
	fmt.Printf("downloadProfile:    %s\n", settings.DownloadProfile)
	if settings.DownloadTier != "" {
		fmt.Printf("downloadTier:       %s\n", settings.DownloadTier)
	}
	if settings.PreferredFormat != "" {
		fmt.Printf("preferredFormat:    %s\n", settings.PreferredFormat)
	}
	fmt.Printf("playbackQuality:    %s\n", settings.PlaybackQuality)
	fmt.Printf("themeMode:          %s\n", settings.ThemeMode)
}
