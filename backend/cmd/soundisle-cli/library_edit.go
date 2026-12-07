package main

import (
	"context"
	"encoding/json"
	"fmt"
	"path/filepath"
	"strings"

	"github.com/guohuiyuan/music-lib/model"
)

// normalizeLocalPath accepts either a filesystem path or the `local:<path>`
// song id returned by the library list.
func normalizeLocalPath(value string) (string, error) {
	path := strings.TrimSpace(value)
	path = strings.TrimPrefix(path, "local:")
	if path == "" {
		return "", fmt.Errorf("a local path or local: song id is required")
	}
	absolute, err := filepath.Abs(path)
	if err != nil {
		return "", err
	}
	return absolute, nil
}

// localSongForPath finds the library entry for an absolute path. It tries the
// file's base name first, then pages through the whole library, because metadata
// overrides can make the current artist/title stop matching the file name.
func localSongForPath(ctx context.Context, api *API, path string) (model.Song, bool) {
	base := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
	if song, ok := matchLocalSong(ctx, api, base, path); ok {
		return song, true
	}
	offset := 0
	for {
		out, err := api.Library(ctx, "", offset, 500)
		if err != nil {
			return model.Song{}, false
		}
		for _, song := range out.Songs {
			if song.Extra != nil && song.Extra["path"] == path {
				return song, true
			}
			if song.ID == "local:"+path {
				return song, true
			}
		}
		if len(out.Songs) == 0 {
			return model.Song{}, false
		}
		offset += len(out.Songs)
		if offset >= out.Total {
			return model.Song{}, false
		}
	}
}

func matchLocalSong(ctx context.Context, api *API, query, path string) (model.Song, bool) {
	out, err := api.Library(ctx, query, 0, 200)
	if err != nil {
		return model.Song{}, false
	}
	for _, song := range out.Songs {
		if song.Extra != nil && song.Extra["path"] == path {
			return song, true
		}
		if song.ID == "local:"+path {
			return song, true
		}
	}
	return model.Song{}, false
}

func runLibraryMeta(ctx context.Context, opts globalOptions, api *API, target string, changed map[string]bool, name, artist, album string) int {
	path, err := normalizeLocalPath(target)
	if err != nil {
		return fail(err)
	}
	current, _ := localSongForPath(ctx, api, path)
	nextName, nextArtist, nextAlbum := current.Name, current.Artist, current.Album
	if changed["name"] {
		nextName = name
	}
	if changed["artist"] {
		nextArtist = artist
	}
	if changed["album"] {
		nextAlbum = album
	}
	if !changed["name"] && !changed["artist"] && !changed["album"] {
		return fail(fmt.Errorf("at least one of --name, --artist or --album is required"))
	}
	song, err := api.LibraryMeta(ctx, path, nextName, nextArtist, nextAlbum)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(map[string]any{"song": song})
	}
	fmt.Printf("%s - %s\n", song.Artist, song.Name)
	fmt.Printf("  album: %s\n", firstNonEmpty(song.Album, "-"))
	fmt.Printf("  path:  %s\n", path)
	return 0
}

func runLibraryComplete(ctx context.Context, opts globalOptions, api *API, target, query, source, songJSON, quality string, limit int) int {
	path, err := normalizeLocalPath(target)
	if err != nil {
		return fail(err)
	}
	var online model.Song
	if strings.TrimSpace(songJSON) != "" {
		if err := json.Unmarshal([]byte(songJSON), &online); err != nil {
			return fail(fmt.Errorf("invalid --song-json: %w", err))
		}
	} else {
		local, found := localSongForPath(ctx, api, path)
		if strings.TrimSpace(query) == "" {
			if !found {
				return fail(fmt.Errorf("cannot infer a search query for %s; pass --query", path))
			}
			query = strings.TrimSpace(local.Artist + " " + local.Name)
		}
		if strings.TrimSpace(query) == "" {
			return fail(fmt.Errorf("--query cannot be empty"))
		}
		resp, err := api.Search(ctx, query, splitList(source), "song", limit, quality)
		if err != nil {
			return fail(err)
		}
		if len(resp.Results) == 0 {
			return fail(fmt.Errorf("no online match for %q", query))
		}
		online = resp.Results[0]
	}
	if online.Source == "" || online.Source == "local" {
		return fail(fmt.Errorf("--song-json needs an online song with a source"))
	}
	song, err := api.LibraryAssets(ctx, path, online)
	if err != nil {
		return fail(err)
	}
	if opts.json {
		return printJSON(map[string]any{"song": song, "usedOnline": online})
	}
	fmt.Printf("%s - %s\n", song.Artist, song.Name)
	fmt.Printf("  cover: %s\n", firstNonEmpty(song.Cover, "-"))
	fmt.Printf("  path:  %s\n", path)
	return 0
}
