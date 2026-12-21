---
name: soundisle
description: Use when searching, downloading, organizing, or playing music with Soundisle (声屿), via the soundisle MCP tools or soundisle-cli. Covers tool selection, passing song objects, strict download verification, playback/queue prerequisites, media toolbox, Bilibili metadata, and failure handling.
---

# Soundisle (声屿) Operating Guide

## Choose the entry point

- If MCP `soundisle` is configured: prefer MCP tools. Arguments are structured and errors are clear.
- If only the CLI is available: use `soundisle-cli` (shipped as `bundle/soundisle-cli`; below referred to as `soundisle-cli`).
- If you only control desktop playback and the App is running: MPRIS/media keys also work, but agents should prefer `player_control`.
- Do not read `core.json` by hand or guess the port/token; the CLI/MCP discovers or starts the core automatically.

## User intent -> tool

| User wants | MCP | CLI |
| --- | --- | --- |
| Search songs / find a version | `search` | `soundisle-cli search "..."` |
| Download | `download` | `soundisle-cli download "..."` |
| Inspect / wait for downloads | `downloads`, `wait_downloads` | `soundisle-cli downloads` |
| Cancel / retry / repair downloads | `download_manage` | `soundisle-cli downloads cancel/retry/repair` |
| Playback control | `player_status` -> `player_control` | `soundisle-cli player ...` |
| Queue | `queue_status`, `queue_control` | `soundisle-cli queue ...` |
| Media toolbox | `tools` | `soundisle-cli tools ...` |
| Local library | `library`, `library_edit`, `library_cleanup` | `soundisle-cli library ...` |
| Playlists / favorites | `playlists` | `soundisle-cli playlists ...` |
| Home discovery / charts | `discover` | `soundisle-cli discover ...` |
| Settings | `settings` | `soundisle-cli settings ...` |
| Events / progress | `events` | `soundisle-cli events` |
| Recent play history / stats | `history` | `soundisle-cli history ...` |
| Export M3U | `export_m3u` | `soundisle-cli export m3u --collection <id\|name>` |
| Import M3U | `import_m3u` | `soundisle-cli import m3u <file> [--create <playlist-name>]` |
| Import a text list | `import_list` | `soundisle-cli import list <file> [--create <playlist-name>]` |
| Troubleshooting / self-check | `doctor` | `soundisle-cli doctor --json` |

## Hard rules

1. **Pass song objects through unchanged.** Objects returned by `search` contain at least `id`, `source`, `name`, and `artist`, and may contain `extra` (Bilibili needs `bvid`/`cid`). `groups` keep the raw provider rows in provider order/count; `results` is the additive ranked list capped by `limit`. Do not rebuild an object from the title/artist you saw, or download/playback cannot locate the source.
2. **Search omits `quality` by default and returns every version, including Live/covers; `download` and `library complete` default to `studio`.** To exclude those while searching, pass `quality=studio` explicitly. Do not switch to `any` just to get "more results"; loosen it only when the user explicitly asks for Live, instrumental, cover, or Remix versions.
3. **Never download a result with `extra.preview="true"`**; it is a preview clip. Only preview-only sources such as Apple Music and Spotify produce these. Bilibili is a video site: its uploaded video is the full audio and is never a preview. Words like "试听" (preview) in the title are marketing and are cleaned into the additive display fields; they do not mean `preview`.
4. **Always verify after downloading.** Use `wait:true` or `wait_downloads` and confirm `status=done`, `preview=false`, then inspect `fallback`, `actualSource`, `actualBitrate`, and `lossless`. If it fails, report the reason; do not silently retry with another version.
5. **Check `player_status` before controlling playback/queue.** `desktop app is not connected` means no player is running (the desktop App is not open and the core was not started with `--headless`). Ask the user to open the App or run `soundisle-core --headless`; do not retry in a loop.
6. **Queue indices are zero-based.** `index` in `remove`/`jump`/`insert` is a position, not a song id. `replace` works even when the player is empty, so it can start playback from scratch.
7. **Confirm destructive operations first.** Deleting playlists, `library_cleanup apply=true`, canceling download tasks, and similar actions require explicit user consent. `library_cleanup` is a dry run by default. To remove local songs, prefer `library_cleanup {action:"trash", paths:[...], apply:true}`: it renames files to `*.trash` rather than deleting them permanently, and it refuses paths outside the music directory.
8. **Run a self-check before guessing.** For connection, playback, login, or download-directory problems, run `doctor` (`soundisle-cli doctor --json`). It reports health, discovery, directory writability, App connection, sources, and cookies item by item; do not treat warnings as failures.
9. **Do not poll.** Wait with `wait_downloads` or the `since` cursor on `events` instead of repeatedly calling `downloads`.
10. **The media toolbox is a desktop feature.** Before calling `tools`, run `action:"capabilities"` to confirm ffmpeg is available and which output formats work. For convert/trim/extract, use `wait:true` to get the result in one call instead of polling `jobs`. `repair_preview` only previews; `repair_apply` renames files/edits `.lrc`/edits `local_meta`, so always show the preview to the user and get confirmation before applying. To undo, use `repair_rollback` with the record id. The toolbox never overwrites source files and never rewrites audio bytes.

## Standard workflows

### Search and download

1. `search {query, quality:"studio", limit:5}`. `limit` caps `results`; raw `groups` still contain every provider row. For Bilibili results, raw `artist` and additive `extra.display_artist` are the uploader (UP主), not the singer.
2. Choose results by: artist match, non-preview. Bilibili results have no reliable version marker, so judge titles yourself; do not skip a result merely because its title contains "试听" (preview).
3. Pass the selected full song object back:
   - MCP: `download {songs:[song], wait:true}`
   - CLI: `soundisle-cli download --song-json '<song>' --wait`
4. Add quality constraints when needed:
   - `minBitrate` / `--min-bitrate` is a hard floor; if it is not met, the task fails and deletes the file from this attempt.
   - `preferLossless` / `--prefer-lossless` only affects ranking; without a lossless source it still uses the best lossy version.
5. Verify the job result; if it fails, tell the user the `error`/`message` verbatim.

### Play from scratch

- MCP: `queue_control {action:"replace", songs:[...], startIndex:0, loop:"playlist"}`
- CLI: `soundisle-cli queue replace --song-json '<song>'` or `soundisle-cli play "周杰伦 七里香"`
- Queue edit commands return `{command, applied, queue}` (the CLI prints a one-line summary); the result is already included, so **do not call `queue_status` again**. Use it only when you need to re-read the queue from disk.

### Queue editing (zero-based indices)

Each `queue` row carries `[N]`, which is the position accepted by commands. Use a single `set` to swap a song; do not combine insert+remove:

```bash
soundisle-cli queue set 9 "Nocturne"                 # replace track 10 in place
soundisle-cli queue set 9 --song-json '<song>'       # use the full object from search
soundisle-cli queue remove 2 5                       # remove multiple positions at once
soundisle-cli queue remove --song-id qq:1234         # remove by id
soundisle-cli queue replace --songs-json batch.json  # replace whole queue (JSON array)
soundisle-cli search "周杰伦" --json | soundisle-cli queue replace --songs-json -
```

- `--songs-json` accepts an array, `-` (stdin), or a file, and also unwraps `results`/`groups` from `search --json`.
- Out-of-range indices fail with a clear error; do not guess using `-1` or the displayed row number.

### Playback control

1. Use `player_status` to confirm a player is online (desktop App or core with `--headless`), along with the current song and volume.
2. `player_control {action:"play"|"pause"|"toggle"|"next"|"previous"|"stop"|"seek"|"volume", position?, volumePercent?}`.
3. When the queue is empty, `play` fails (`nothing is loaded...`); call `queue_control replace` first.
4. A non-empty `error` in `player_status` means the previous track failed to play (missing ffmpeg, unavailable audio device, etc.); report the cause instead of retrying repeatedly.

### Playlists and local library

- Playlists: first call `playlists {action:"list"}` to get full ids, then `add` (accepts `query` or `songs`). `favorites` is the built-in favorites playlist. Every term in `query` must appear in the result's title/artist/album; if it does not match, call `search` and pass full song objects via `songs` instead of guessing other keywords.
- **Regular playlists only hold local music**: `add` accepts only tracks with `source=local`. If the local file is missing, `download` first and then `add`; do not force online song objects into a playlist (the core rejects them). `favorites` is the exception and may include online songs.
- Local library: `library` to view, `library_cleanup scan=true` to rescan; `library_edit {action:"meta"|"complete"}` to fix tags or fill in cover art and lyrics.
- Deduplication: preview with `library_cleanup {action:"duplicates"}`; only after user confirmation run `action:"dedupe", apply:true`.
- Trash isolation: first get `path` (or the `local:` id) from `library`, then preview with `library_cleanup {action:"trash", paths:[...]}`; after user confirmation add `apply:true`. Files are renamed to `*.trash` and can be restored manually.
- CLI equivalent: `soundisle-cli library trash <path|local:id>... [--apply]`.

### Browse and discover

Song/playlist objects returned by `discover` actions `recommend`/`toplists`/`category`/`hot`/`user` can be passed directly to `download`, `queue_control`, or `playlists add`. Sources that need login return an explicit error when not logged in; do not fabricate results.

### Media toolbox (desktop)

MCP uses a single `tools` tool with an `action` enum: `capabilities`, `inspect`, `jobs`, `convert`, `trim`, `extract`, `repair_preview`, `repair_apply`, `repairs`, `repair_rollback`, `cancel`, `retry`, `remove`, `clear`. The CLI equivalent is `soundisle-cli tools <subcommand>`.

1. Start with `tools {action:"capabilities"}` (CLI `soundisle-cli tools capabilities`) to confirm `ffmpegAvailable`, output formats, and the default output directory. If ffmpeg is missing, relay `message` verbatim and do not retry.
2. Convert: `tools {action:"convert", inputs:["/music/a.flac"], format:"mp3", bitrateKbps:320, wait:true}`; optional `sampleRate`, `channels` (`keep`/`mono`/`stereo`), `outputDir`. Output goes to a new file; collisions get numbered; neither source files nor existing files are overwritten.
3. Trim: `tools {action:"trim", inputs:["/music/a.mp3"], start:"00:30.000", end:"01:15.000", fadeInMs:500, fadeOutMs:1000, wait:true}` (`startMs`/`endMs` also work); output is named `<name> - 剪辑.<format>`.
4. Video to audio: first `tools {action:"inspect", path:"/video/live.mkv"}` to read `audioTracks` and the container title, then `tools {action:"extract", inputs:["/video/live.mkv"], format:"mp3", track:1, title:"Concert Live", wait:true}`.
5. Tag/encoding repair: `repair_preview` shows the before -> after list (`ops` may include `rename`, `lrc`, `meta`; `conflict` is `skip`/`number`/`abort`). **Show the preview summary to the user and get confirmation** before `repair_apply`. Applying returns `record.id`; use `repairs` to list records and `repair_rollback {id:"..."}` to roll back.
6. Jobs use the same fields everywhere: `id / status / progress / error / input / output`; `jobs` accepts a `status` filter. Events match downloads: `tools.queued|started|progress|done|failed|canceled`. Inspect `jobs` to get an id before canceling/retrying/removing a job.

CLI examples:

```bash
soundisle-cli tools capabilities
soundisle-cli tools convert a.flac --format mp3 --bitrate 320 --wait
soundisle-cli tools trim a.mp3 --start 00:30.000 --end 01:15.000 --fade-in 0.5 --wait
soundisle-cli tools extract live.mkv --format mp3 --track 1 --title "Concert Live" --wait
soundisle-cli tools repair "music/..."           # preview only
soundisle-cli tools repair "music/..." --apply   # apply after confirmation
soundisle-cli tools repairs
soundisle-cli tools rollback <record-id>
```

## Headless mode (no desktop App)

When `player_status` reports `desktop app is not connected`, no player is running. On a machine without a display (NAS, server) or when the user only uses Soundisle through an agent, ask the user to run:

```bash
soundisle-core --headless
```

- The core decodes and plays audio itself; `player_*`, `queue_*`, and HTTP endpoints behave identically. Once started it is discovered automatically; do not read `core.json` or guess the port/token.
- mp3/flac/wav/ogg work natively; m4a/aac/wma and similar formats need ffmpeg (desktop packages bundle an LGPL copy; PATH is the fallback). If it is missing, that track reports the reason in `player_status`'s `error`, while other tools keep working.
- It starts even without a sound card: search, download, playlists, and library work normally, while playback commands return the error reason.
- Headless mode owns playback exclusively; a desktop App reporting state receives 409. To return to the UI, stop the `--headless` core first.

## Reading Bilibili results

- `name` is the raw video title; raw `artist` and `extra.uploader` are the uploader (UP主); `extra.needs_metadata` is `"true"`. The core preserves those raw fields and adds cleaned display helpers `extra.display_name` / `extra.display_artist` (also `extra.raw_title`). Bilibili title styles vary by uploader, so **never try to parse song title/artist from the video title**; that would mistake bad metadata for real metadata. Use the display helpers when showing a result to the user, but pass the full song object unchanged when downloading.
- **Before downloading, the user must fill in the real song title and artist**; then rebuild the song object with `--song-json`/a song object and set `extra.meta_confirmed="true"`, otherwise the core rejects the download. Clicking "Download to local" in the App pops up a dialog asking for the missing info first.
- Video titles are often too long to use as filenames, so downloading with an unmodified title is disallowed.
- **Bilibili has no preview clips.** The video itself is the full audio and its ranked `results` entry sets `extra.preview` to `"false"`; raw `groups` keep provider keys unchanged. "试听" (preview) in titles is marketing and does not mean preview.
- The player page shows "UP主: xxx" and lets you view the original title. Do not treat the uploader as the real artist, and do not overwrite user-entered titles with the video title.

## Common errors

| Error/status | Meaning | What to do |
| --- | --- | --- |
| `desktop app is not connected` | No player is running (App closed and core not started with `--headless`) | Ask the user to open the App or start the core with `--headless`; do not retry in a loop |
| `nothing is loaded in the desktop player` | Queue is empty | Call `queue_control replace` first |
| `no trustworthy match` / `已停止下载` | Strict fallback rejected an untrustworthy version | Report the reason; use `quality=any` only with explicit user consent |
| `min bitrate` failure | Source cannot meet the hard floor | Report the actual bitrate; do not lower `minBitrate` on your own |
| `not found` | Wrong id or the task was cleared | Call `downloads` / `playlists list` again to get ids |
| `该平台不支持` | Source lacks this capability | Switch source or action; do not assume empty results |
| `preview=true` | Preview clip (Apple/Spotify etc. only) | Choose a full-version result; Bilibili never produces these |
| Directory not writable / `cookies: 没有登录凭证` | Environment not ready | Run `doctor`; fix the directory per hint or log in by QR code in the App |

## Examples

MCP download:

```json
{"query":"周杰伦 七里香","quality":"studio","limit":5}
{"songs":[{"id":"...","source":"qq","name":"七里香","artist":"周杰伦","extra":{}}],"wait":true}
```

CLI download and wait:

```bash
soundisle-cli search "周杰伦 七里香" --quality studio --limit 5 --json
soundisle-cli download --song-json '<song returned by search>' --wait
```

CLI play from scratch:

```bash
soundisle-cli queue replace "周杰伦 七里香" --loop playlist
soundisle-cli queue
```

Troubleshooting:

```bash
soundisle-cli doctor           # human-readable
soundisle-cli doctor --json    # agent reads checks[].status and hint
```

If only MCP is configured and no CLI is on PATH, the same guide is still available through MCP `resources/list` and `resources/read` for `soundisle://skill`.

Installing this skill (adjust paths for your agent):

```bash
soundisle-cli skill install --agent opencode   # ~/.config/opencode/skills/soundisle/SKILL.md
soundisle-cli skill install --agent claude     # ~/.claude/skills/soundisle/SKILL.md
soundisle-cli skill install --dir ~/some/skills
```
