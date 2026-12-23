# CLI, MCP, and agent access

Soundisle's core capabilities now have three layers of entry points:

1. **HTTP/JSON**: the loopback interface of `soundisle-core`, shared by the desktop app and the CLI;
2. **CLI**: `soundisle-cli`, covering search, download, tasks, local library, status, and playback control;
3. **MCP**: `soundisle-cli mcp`, exposing the same capabilities as tools an agent can call directly.

All three layers locate the core through the same discovery file; there is no need to run `ss -tlnp` or dig a token out of `ps`.

## Discovery file

The core writes it after startup:

```text
Linux:   $XDG_STATE_HOME/soundisle/core.json   # Default ~/.local/state/soundisle/core.json
Windows: %APPDATA%\soundisle\core.json
macOS:   ~/Library/Application Support/soundisle/core.json
```

Example contents:

```json
{
  "port": 35871,
  "token": "…",
  "pid": 12345,
  "baseUrl": "http://127.0.0.1:35871",
  "dataDir": "/home/user/.local/share/soundisle/cli",
  "version": "1.0.14",
  "managedBy": "cli",
  "startedAt": "2026-12-03T10:00:00Z"
}
```

Here `version` is the core/CLI version. It is the app version `X.Y.Z` from `app/pubspec.yaml` (the example above shows the version at the time of writing), so the core, the CLI and the app always report the same `X.Y.Z`; only the app's `+N` build number is app-only. `doctor` shows this same version.

- On POSIX, file permissions are `0600` and directory permissions are `0700`, because the file contains the API token.
- The core deletes the file on normal exit; both writes and deletes verify the pid, so an old process cannot delete a new instance's file by mistake.
- When the desktop app starts the core, it passes `--parent-pid`; after the app exits (including when its process is killed directly on Windows), the core exits on its own within 2 seconds and cleans up the discovery file.
- `managedBy` is `app`, `cli`, or `core`, distinguishing a desktop-app-managed core, a CLI-managed core, and a manually started core.

You can use `SOUNDISLE_STATE_DIR` to override the directory, for testing or isolating multiple instances.

## Installation locations

Desktop release bundles place the two executables alongside the app:

```text
Linux:   bundle/soundisle, bundle/soundisle-core, bundle/soundisle-cli
Windows: soundisle.exe, soundisle-core.exe, soundisle-cli.exe
macOS:   Soundisle.app/Contents/MacOS/Soundisle, Soundisle.app/Contents/MacOS/soundisle-core, Soundisle.app/Contents/MacOS/soundisle-cli
```

For development, first run `./scripts/build_backend.sh` (or `.\scripts\build_windows.ps1` on Windows); output goes to `backend/bin/`.

## Basic usage

```bash
soundisle-cli search "周杰伦 七里香" --source qq,kugou --limit 5
soundisle-cli download "周杰伦 七里香" --wait
soundisle-cli download "七里香" "稻香" --source kugou --wait
soundisle-cli downloads --status done
soundisle-cli downloads --json
soundisle-cli downloads retry <id>
soundisle-cli status
soundisle-cli doctor
soundisle-cli doctor --json
soundisle-cli settings
soundisle-cli settings --theme dark --sources netease,qq
soundisle-cli discover toplists --source qq,kugou
soundisle-cli library --scan
soundisle-cli tools capabilities
soundisle-cli tools convert a.flac --format mp3 --wait
soundisle-cli playlists
soundisle-cli playlists create "通勤"
soundisle-cli playlists add pl_xxx "周杰伦 七里香"
soundisle-cli playlists show pl_xxx
soundisle-cli sources
soundisle-cli resolve "周杰伦 七里香"
soundisle-cli player
soundisle-cli player play
soundisle-cli player next
soundisle-cli player volume 60
soundisle-cli stop
```

`library --json` returns only the first 50 tracks by default (the `total` in the response is the total library size); to get all of them, add `--limit 0` or paginate with `--offset`. Do not just count the `songs` array.

Global options can be placed before the subcommand:

| Option | Description |
| --- | --- |
| `--json` | Output structured JSON, convenient for script parsing |
| `--core <url>` | Connect directly to the specified core, skipping the discovery file |
| `--token <token>` | Token in `--core` mode; defaults to reading `SOUNDISLE_TOKEN` |
| `--core-bin <path>` | Executable to use when a core needs to be started |
| `--data-dir <dir>` | Data directory for the CLI-managed core |
| `--state-dir <dir>` | Discovery file directory |

Subcommand options can be placed before or after keywords; for example, the following two forms are equivalent:

```bash
soundisle-cli search --source qq "七里香"
soundisle-cli search "七里香" --source qq
```

### search

```text
--source qq,kugou      Specify sources; defaults to the app settings
--type song|playlist|album
--limit N              Number of results
--quality studio       Filter out Live / Remix / Demo / ringtone / cover / sheet music versions, etc.
```

`groups` relays each source's raw provider rows unchanged: provider order, row
count and every field (including `extra`, invalid/VIP flags, links, cover,
bitrate, size and provider-specific keys) survive the HTTP response. `--limit`
only caps the additive `results` list; it never truncates `groups`, and `--type
playlist|album` returns every provider playlist/album.

`results` is the additive cross-source ranking, stably sorted by "artist match
→ version type → duration → bitrate", so repeated runs keep the same order.
`results` adds `extra.preview` (`"true"` / `"false"`) only when the provider
omitted it, never overwrites provider keys, and never mutates `groups`. Preview
sources from Apple Music and Spotify are `"true"`, full versions are `"false"`;
the CLI displays "试听", and download strict mode rejects such clips outright.
Bilibili is a video site and its uploads are complete audio, so its `results`
entry is always `"false"`.

Typed search (`--type song|playlist|album`) only queries sources whose static
capability matrix implements that search type; requested sources that do not
are returned with `skipped:true` and `skipReason` (never as provider errors and
never queried). Check `soundisle-cli sources --json` or
`GET /api/v1/sources` for per-source capabilities before choosing `--source`.

Bilibili raw provider fields are preserved: `name` stays the raw video title,
`artist` the uploader and `album` the provider value. Additive `extra` fields
`display_name`, `display_artist`, `raw_title`, `uploader` and
`extra.needs_metadata="true"` carry the cleaned/display metadata; the app and
CLI text output use those display fields. Title styles vary by uploader; the
core never guesses song name/artist. Before downloading, the user must fill in
the real song name and artist and set `extra.meta_confirmed="true"` on the song
object, otherwise `/api/v1/download` returns `「B站视频标题不是可靠的歌曲信息」`
and refuses. In-app downloads pop up an edit-info dialog.

### download

```text
--source qq,kugou      Search sources
--limit N              Take the first N candidates per keyword
--quality studio       Default; pass any to allow non-studio versions
--wait                 Wait synchronously for completion
--timeout 600          Timeout in seconds for --wait
--song-json '<json>'   Directly submit a song object returned by search
--songs-json <value>   Batch: JSON array, results/groups wrapper, '-' stdin, or file path
--stdin                Read batch song JSON from stdin (same as --songs-json -)
--dry-run              Resolve queries and print songs without enqueueing downloads
--min-bitrate 320      Hard floor: versions below this bitrate are not saved
--prefer-lossless      Prefer flac/wav/ape; when no lossless version is found, still use the best lossy version
--profile <profile>    Quality profile: compact, standard, high, lossless or best (default from settings)
--format mp3           Optional required target container; prefers a direct compatible tier
--tier <value>         Explicit source tier override such as lossless, hires, high or low
--bitrate 192          Optional lossy target bitrate cap in kbps
--continue-on-error    Continue past failed items in a batch (default true)
--idempotency-key KEY  Replay the first result on retry instead of queueing from scratch
```

Multiple positional queries are resolved in one invocation (no shell loop needed). A failed query is reported in `failed` and does not abort the remaining queries or downloads; the command still exits `1` when any query failed or any requested download task failed, while successful items are kept. With `--json`, `--dry-run` prints `{dryRun, total, songs, failed}` and enqueueing prints the core response; `--songs-json` cannot be combined with positional queries or `--song-json`; `--stdin` is an alias for `--songs-json -`.

Downloads go through the shared core action `POST /api/v1/actions/download`, so the CLI, MCP, app and HTTP scripts use the same strict resolution, partial-failure, dry-run and idempotency rules.

`download` searches by default, selects the highest-ranked studio version, and hands it to the core to download. The core's cross-source fallback is **strict mode**:

- The artist must match (exact or contained; empty artist is not allowed);
- The title must match, and must not contain Live / 现场 / Remix / DJ / Demo / 片段 / 铃声 / 翻唱 / cover / 伴奏 / Instrumental or similar markers not present in the requested title;
- A duration difference over 20 seconds, preview clips, and invalid entries are rejected outright;
- If no trustworthy version is found, the task fails with the message `「已停止下载（避免写入错误版本）」`.

When fallback succeeds, the task record includes:

```json
{
  "fallback": true,
  "actualSource": "kugou",
  "actualName": "七里香",
  "actualArtist": "周杰伦",
  "actualExt": "flac",
  "actualBitrate": 892,
  "lossless": true,
  "preview": false
}
```

`--min-bitrate` is a hard floor: when a candidate's bitrate is known at search time it is filtered immediately; when the source doesn't provide a bitrate, after download completes the actual average bitrate is calculated from file size and song duration, and if it is below the floor (about 10% tolerance) the just-written file is deleted and the task fails—low-quality versions are never silently kept. `--prefer-lossless` only affects selection order; when no lossless version exists it still saves the best lossy version. Preview clips are unconditionally rejected in download strict mode.

#### Quality profiles and format compatibility

Product quality profiles replace raw bitrate guesses while keeping the legacy `--min-bitrate`/`--prefer-lossless`/`preferredQuality` inputs working as aliases:

| Profile | Intended band / formats | Fallback and reporting |
| --- | --- | --- |
| `compact` | Smallest lossy stream, typically 64–128 kbps | If nothing fits the band, uses the next available tier and marks `upgraded: true` |
| `standard` | Lossy, typically 128–192 kbps | Prefers in-band tiers; out-of-band tiers fall back deterministically |
| `high` | Lossy, typically 256–320 kbps | Prefers direct `--format` compatible tiers such as MP3 over larger OGG/FLAC |
| `lossless` | FLAC/WAV/ALAC and hi-res when entitled | Falls back to high-quality lossy and marks `downgraded: true` when no lossless tier exists |
| `best` | Source default: prefer lossless then highest bitrate | Keeps legacy behaviour |

- `--format mp3` is the universal compatibility choice (TF card, car unit, MP3/MP4 player). When a source exposes a direct MP3 tier that fits the profile, the resolver selects it instead of downloading a larger OGG/FLAC just to transcode. If only a mismatched container exists, the task records `transcodeNeeded: true`, `sourceFormat`, `requestedFormat` and `outputFormat`.
- `--bitrate` caps lossy target bitrate; `--tier` pins an explicit source tier value. All profile/format/tier/bitrate fields are accepted by `/api/v1/download`, `/api/v1/actions/download`, MCP `download`, `/api/v1/play`, `/api/v1/actions/stream` and the CLI.
- Download tasks persist the requested policy and resolution report (`profile`, `requestedFormat`, `chosenTier`, `chosenTierLabel`, `sourceFormat`, `outputFormat`, `downgraded`, `upgraded`, `transcodeNeeded`, `fallbackSteps`, `qualityReason`) so retries use the same policy and the UI can show actual quality and warnings.
- `GET /api/v1/qualities?source=qq[,kugou]&refresh=true` probes each source's `AudioQualityProvider` for the current account, cached with a 10-minute TTL. Each report carries `status` (`available`, `preview_only`, `login_required`, `unsupported`, `unavailable`, `error`), `tier` values with label/format/bitrate/VIP flags and hints. Preview-only sources (Apple/Spotify) and cookie/VIP-gated tiers are reported honestly instead of being treated as full downloads.
- Settings expose independent `downloadProfile`, `preferredFormat` and `playbackQuality` values; old `preferredQuality` (`best`/`high`/`lossless`) migrates to the matching download profile without changing existing downloads.

When `download` is run without `--wait` and the CLI started the core itself, it leaves it running in the background to continue downloading; the next command of any kind reuses it through the discovery file. Use `soundisle-cli stop` to shut it down. CLI-managed core logs are written to `core.log` in the data directory and do not occupy the caller's stdout/stderr.

### downloads management

`downloads` lists tasks by default; with an action you can handle failed tasks directly without going back to the app:

```bash
soundisle-cli downloads --status failed
soundisle-cli downloads cancel <id>       # Stop and remove the task, clean up .part; does not delete completed files
soundisle-cli downloads retry <id>        # Requeue failed/interrupted tasks
soundisle-cli downloads repair <id>       # Fill in lyrics and cover for that task
soundisle-cli downloads repair --all      # Fill in lyrics/cover for all completed tasks missing them
```

`cancel` first confirms the task exists; a wrong id explicitly reports `not found` instead of silently succeeding. `retry` only accepts failed or interrupted tasks; tasks that are downloading or already completed return an error.

### settings

Settings share the same data as the desktop app. With no arguments the command only reads; with arguments it reads first and merges, without clearing fields that were not specified:

```bash
soundisle-cli settings                                      # View
soundisle-cli settings --download-dir ~/Music/Soundisle
soundisle-cli settings --filename-template '{artist} - {name}'
soundisle-cli settings --sources netease,qq --theme dark
soundisle-cli settings --embed-lyrics=false
soundisle-cli settings --export-assets
soundisle-cli settings --preferred-quality best
soundisle-cli settings --download-profile high --preferred-format mp3
soundisle-cli settings --download-tier ultra
soundisle-cli settings --playback-quality standard
soundisle-cli settings --loudness-mode track --loudness-target -14
```

`--theme` only accepts `system` / `light` / `dark`. `--download-dir` creates the directory on the core side and verifies that it is under an allowed music root. `--sources` requires at least one source. `--embed-lyrics=false` turns off lyrics/cover downloads (audio only); `--export-assets` writes assets as `.lrc`/`.cover.*` next to the audio as well, by default they only go into the app cache; `--asset-cache-dir` can change the cache directory. `--loudness-mode` accepts `off` / `track` / `queue` / `album` (`queue` uses the whole play queue as one reference, keeping relative dynamics inside a playlist), and `--loudness-target` is in LUFS, limited to -18 ~ -12; both are shared with the app settings page, and the player compensates volume using "attenuation only".

Quality settings: `--download-profile` accepts `compact` / `standard` / `high` / `lossless` / `best`; `--download-tier` remembers an exact source tier (for example `ultra` for QQ OGG or `lossless`, empty clears it) and takes precedence over the profile/format because the tier carries its own container format; `--preferred-format` accepts a format such as `mp3` or empty for any; `--playback-quality` independently selects the playback stream profile. The legacy `--preferred-quality best|high|lossless` still maps onto the matching download profile. In the app, tapping download on a single song opens the actual per-source version sheet (format, kbps, estimated size, VIP badge) with a "以后都用这个版本" toggle that sets `downloadTier`.

### export (device export)

`soundisle-cli export` plans or runs a copy-ready TF-card/car/MP3-player export
folder in one batch call; legacy `export m3u` remains available under the same
command. Full workflow and preset details: [`export.md`](export.md).

```bash
soundisle-cli export --target tf-card-mp3 --bitrate 192 --to E:\Music --playlist pl_xxx --wait
soundisle-cli export --target tf-card-mp3 --to D:\Music --library --dry-run --json
soundisle-cli export --target tf-card-mp3 --to D:\Music --songs-json songs.json --wait
soundisle-cli export --target tf-card-mp3 --to D:\Music --download-id dl_xxx --m3u mix.m3u8 --wait
soundisle-cli export list
soundisle-cli export presets
soundisle-cli export show <id>
soundisle-cli export cancel <id>
soundisle-cli export retry <id>
```

Selectors (combinable): positional queries/`--query`, `--song-json`,
`--songs-json`/`--stdin`, repeatable `--playlist`/`--collection`,
`--online-playlist source:id`, `--toplist source:id`, `--album source:id`,
`--download-id`/`--downloads`, `--library [--library-query q]`,
`--local-path`, `--queue`, `--history [--history-limit N]`, `--text`,
`--m3u`, `--m3u-content`, `--url`. Options: `--target`/`--preset`
(`tf-card-mp3` default, `tf-card-compact`, `mp3-hifi`, `m4a-advanced`,
`flac-lossless` or a saved custom preset), `--to`/`--destination`,
`--bitrate`, `--layout flat|artist_album|playlist`, `--name`,
`--filename-template`, `--embed-cover=false`, `--sidecar-lyrics=false`,
`--playlist-file=false`, `--ascii`, `--dry-run`, `--wait`, `--timeout 1800`,
`--allow-insufficient-space`, `--continue-on-error`, `--idempotency-key`.

`--dry-run` resolves selectors and returns the plan (count, estimated size,
free space, warnings, per-item decisions/output names) without creating a job
or writing files. `--wait` returns the final job with per-item paths, actual
bytes, decisions and failures; exit code is 1 for partial/failed/canceled jobs
or a wait timeout (the JSON still contains the job). `m4a-advanced` and
`flac-lossless` return non-universal warnings; prefer `tf-card-mp3` unless the
target device is known to support them. Existing destination files are never
overwritten—collisions get ` (2)`, ` (3)`… suffixes. Cancel keeps completed
files and `export retry <id>` resumes unfinished items.

### discover

`discover` corresponds to the desktop home page's discovery section, so an agent can do more than keyword search:

```bash
soundisle-cli discover recommend --source netease
soundisle-cli discover toplists --source qq,kugou
soundisle-cli discover toplist --source qq --id <chart-id>
soundisle-cli discover hot --source netease --limit 50
soundisle-cli discover categories --source netease
soundisle-cli discover category --source qq --id <category-id> --page 1 --limit 30
soundisle-cli discover user --source netease
```

Returned playlist / song objects can be passed directly to `download --song-json`, `playlists add`, or `queue replace`. Charts, categories, and `「我的歌单」` depend on the source's static capability and login state. Batch discovery endpoints return unsupported requested sources as `skipped:true` with `skipReason` without querying them; single-source endpoints return a structured `unsupported_feature` error (HTTP 422) with supported `alternatives` when the provider does not implement the feature. Public/no-login sources stay usable without cookies; credential/preview caveats are reported by `soundisle-cli sources` and `GET /api/v1/sources/status`.

`GET /api/v1/sources` (and `soundisle-cli sources --json`) now returns detailed static capabilities per source plus a `capabilities` matrix. `soundisle-cli sources` prints a compact feature summary per source. `GET /api/v1/sources/status?source=qq&probe=true&refresh=true` separates runtime availability (`ready`, `needs_login`, `needs_config`, `preview_only`, `degraded`), classified last errors (`timeout`, `rate_limit`, `auth`, `network`) and probe freshness from static support; transient failures never rewrite capability booleans. See [`docs/capabilities.md`](capabilities.md) for the full matrix, caveats and error shape.

### playlists

Local playlists directly reuse the app's `「收藏 / 歌单」` data; after a download completes, an agent can archive the song, or it can create a playlist first and add songs gradually. `favorites` is the built-in `「我喜欢的音乐」`.

```text
soundisle-cli playlists                      List playlists (full id, name, song count)
soundisle-cli playlists show <id>            Show songs
soundisle-cli playlists create <name>        Create
soundisle-cli playlists rename <id> <name>   Rename
soundisle-cli playlists delete <id>          Delete
soundisle-cli playlists add <id> <query...>  Search and add the best-matching studio version
soundisle-cli playlists add <id> --song-json '<json>'
soundisle-cli playlists remove <id> <song-id> [--source qq]
```

`add` supports `--source`, `--limit`, and `--quality`, with the same song-selection behavior as `download`. A search result's song name/artist/album must cover every word in the query to be added; when it does not match, it explicitly reports an error and suggests using `--song-json`, rather than stuffing unrelated songs into the playlist.

**Regular playlists only contain local music** (`source=local`). Online URLs expire; putting online results into a playlist ultimately only plays back fallback versions, so `add` prompts you to run `soundisle-cli download` first when no local file is found, and the core also rejects online sources. The built-in `favorites` (Liked Music) is exempt from this restriction and can still include online songs. MCP's `playlists add` and the app's "add to playlist" follow the same rule.

`remove` without `--source` first looks within that playlist; if the same id appears in multiple sources it explicitly errors and asks for `--source`, rather than guessing which one to delete. `--json` outputs the same structure as the HTTP collection.

### HTTP API and versioning

You can also talk HTTP directly instead of going through CLI/MCP. External clients should use the stable `/api/v1` prefix:

```text
GET /api/v1/version        # {name, version, apiVersion}, no token required
GET /api/v1/openapi.json   # OpenAPI 3.1 document, no token required
GET /api/v1/health         # Running status and apiVersion, no token required
```

`/api/v1` is the only HTTP API prefix since v2.0.0. The unversioned `/api` alias was deprecated through 1.x and is now removed: requests under `/api/...` return HTTP 404 with `code: not_found`, `nextAction: use_versioned_api` and a hint to use `/api/v1`. Authentication still uses `X-Music-Token` or `?token=`; the only public paths are health, version, OpenAPI, audio streams, and local file streams.

Raw HTTP errors keep the readable `error` string and add stable `code`, `hint` and `nextAction` fields (for example `invalid_arguments`, `not_found`, `upstream_error`, `unsupported_feature`, `insufficient_space`); `/api/v1/actions/*` errors remain nested under `error: {code,message,hint,nextAction}`. See [`docs/hardening.md`](hardening.md) for the full error envelope and v2 deferrals.

Source capability truth is exposed by `/api/v1/sources` and `/api/v1/sources/status` and documented in [`docs/capabilities.md`](capabilities.md). Task-oriented `/api/v1/actions/*` endpoints wrap the same compound operations used by MCP and CLI shortcuts: `find`, `resolve`, `play`, `download`, `stream`, `import` and `library`. They accept batch arrays/selectors, return `summary` plus per-item `items`, support `continueOnError` and `Idempotency-Key`/`idempotencyKey`, and report failures as `{error:{code,message,hint,nextAction},details}` instead of raw strings. Raw provider/player/library endpoints keep their existing contracts and `music-lib` field fidelity. See [`docs/mcp.md`](mcp.md) for the request/response shapes.

### player

Playback control is relayed through the core; actual audio output still comes from the desktop app's player, so queue, media keys, audio focus, and notifications stay unchanged. When started with `soundisle-core --headless`, the core decodes and outputs sound itself instead (see "Headless mode" below), with identical commands and status fields; in that case the app can no longer report playback state, and `PUT /api/v1/player` returns 409.

```bash
soundisle-cli player                 # Current song, playback state, progress, volume, queue position
soundisle-cli player play
soundisle-cli player pause
soundisle-cli player toggle
soundisle-cli player next
soundisle-cli player previous
soundisle-cli player stop
soundisle-cli player seek 1:30       # Also accepts plain seconds: 90
soundisle-cli player volume 60       # 0-100
soundisle-cli play                   # Shortcut for the player subcommand
```

- `play/pause/toggle/next/previous/seek/volume` can also be used directly as top-level commands.
- `player --json` outputs the same structure as the HTTP interface, convenient for scripts.
- These commands require a running player: the desktop app, or a `--headless` core; if neither exists they return `desktop app is not connected` rather than silently succeeding.
- Under `--headless`, if a song cannot be decoded (missing ffmpeg, audio device unavailable), the command still enqueues successfully; the failure reason appears in the `error` field of `player`.
- On Linux, MPRIS is also registered, so desktop media keys and `playerctl` drive the same player directly without going through the CLI.
- `play` / `next` etc. need an existing song: when the player is empty they return `nothing is loaded in the desktop player`; `volume` and `stop` still work.
- Commands are only valid within the app's polling window; after the app restarts it does not replay old toggle/next commands.
- `soundisle-cli player stop` stops playback; `soundisle-cli stop` still only shuts down the CLI-managed core.

Corresponding HTTP endpoints:

```text
GET    /api/v1/player                 Read status
PUT    /api/v1/player                 App reports status (includes clientId)
DELETE /api/v1/player                 Disconnect when the app exits
GET    /api/v1/player/commands        App long-polls commands (since / timeout)
POST   /api/v1/player/commands        Enqueue play/pause/toggle/next/previous/stop/seek/volume
```

### queue

The queue is likewise owned by the app; CLI/MCP only send commands. Unlike playback control, replacing or appending to the queue also works when the app is idle with no current song, so an agent can start playing a specified song or album from scratch.

**All indices are 0-based**, matching the `[N]` column in the `queue` list; `set`/`remove`/`jump`/`insert --index` all use this number.

```bash
soundisle-cli queue                          # List: [N] per line, current track marked with >
soundisle-cli queue replace "周杰伦 七里香"   # Replace everything and start playing from track 1
soundisle-cli play "周杰伦 七里香"            # Shortcut for queue replace
soundisle-cli queue add "稻香"                # Append to the end
soundisle-cli queue insert "晴天"             # Insert after the current track
soundisle-cli queue insert "夜曲" --index 0   # Insert at a specific position
soundisle-cli queue set 2 "夜曲"              # Replace track 3 in place, all in one command
soundisle-cli queue remove 2 5                # Remove multiple positions at once
soundisle-cli queue remove --song-id qq:1234     # Remove by song id
soundisle-cli queue jump 1                    # Jump to and play track 2
soundisle-cli queue next                      # Switch to the next track
soundisle-cli queue prev                      # Switch to the previous track
soundisle-cli queue shuffle on|off|toggle
soundisle-cli queue clear
```

- Editing commands wait for the app to apply them by default and echo a one-line queue summary (song count, playback state, current track); on timeout they only print on stderr that it is still queued, not treated as failure.
- `--song-json '<json>'` accepts a single song object; `--songs-json` accepts a JSON array, `-` (stdin), or a file path, and can also directly consume the `results`/`groups` wrapper object from `search --json`, for feeding a whole batch of songs into `replace`/`add`/`insert`/`set`. Neither can be combined with positional queries.
- `--loop none|playlist|track` only applies to `replace`.
- `--start N` specifies the start position for `replace`; `--index N` specifies the position for `insert`, defaulting to inserting after the current track when omitted.
- `--json` outputs `{command, applied, queue}`, where `queue` is the complete queue after the command is applied; with `--no-wait` it only outputs `command`.
- When the queue is empty `next`/`prev` do nothing; out-of-range `jump`/`remove`/`set` explicitly error instead of pretending to succeed.

Corresponding HTTP endpoints:

```text
GET    /api/v1/queue                    Read the queue, including lastCommandId
POST   /api/v1/queue/replace            Replace everything {songs, startIndex, loop}
POST   /api/v1/queue/append             Append {songs}
POST   /api/v1/queue/insert             Insert {songs, index?}
POST   /api/v1/queue/jump/{index}       Jump to track N
POST   /api/v1/queue/next|previous      Switch tracks
DELETE /api/v1/queue/{index}            Remove track N
```

Batch and in-place edits go through the app's long-polling command channel `POST /api/v1/player/commands`: `queue_set` (`songs` with one item + `index`), `queue_remove` (`indices` array), `queue_insert`, etc., have the same names as the CLI commands. `lastCommandId` in `GET /api/v1/queue` indicates the latest command id the app has applied; CLI/MCP uses it to confirm whether an edit took effect.

MPRIS also fills in `OpenUri`, `TrackList`, and `LoopStatus=Playlist`: desktop environments can hand `file://`, `http(s)`, or core `/api/v1/...` addresses directly to the player and manage the queue via `playerctl`.

### events

Download and playback state can be subscribed to through an event stream, so there is no need to repeatedly poll `downloads` or `player`. Events carry a monotonically increasing `seq`; after a disconnect, just resume from the last `seq` and no events are missed.

```bash
soundisle-cli events                                  # Stream download and playback events in real time
soundisle-cli events --type download                  # Only downloads
soundisle-cli events --type download.done,download.failed
soundisle-cli events --since 0 --limit 50             # Replay the buffer and exit
soundisle-cli events --timeout 30                     # Listen for at most 30 seconds
soundisle-cli events --json                           # One complete event object per line
```

```text
download.started     started    <download task>
download.progress    progress   <task> 42%
download.done        done       <task> 320kbps
playback.changed     playing    周杰伦 - 稻香
```

When `--since` is omitted only new events are received; passing `0` replays the core buffer (up to 500 entries) first and then switches to live. Event types: `download.queued`, `download.started`, `download.progress`, `download.done`, `download.failed`, `download.canceled`, `tools.queued`, `tools.started`, `tools.progress`, `tools.done`, `tools.failed`, `tools.canceled`, `playback.changed`, `settings.changed`, `collection.changed`. `settings.changed` is published when settings such as the download directory and loudness are modified by the app/CLI/MCP, and `collection.changed` is published when a playlist is created, renamed, deleted, or has songs added/removed. `playback.changed` is only published when the song, play/pause, load state, queue position, or loop/shuffle changes, so it does not spam every second with progress reports; read `player` with `action:"status"` when you need exact progress.

Corresponding HTTP endpoints:

```text
GET /api/v1/events             SSE event stream, supports since / Last-Event-ID / type / limit
GET /api/v1/events/recent      JSON long-polling, supports since / type / wait / limit
```

SSE example:

```bash
curl -N -H "X-Music-Token: $TOKEN" \
  "http://127.0.0.1:35871/api/v1/events?type=download.done"
```

### doctor

When connection, playback, download, or login is abnormal, run a self-check first instead of having the agent guess repeatedly:

```bash
soundisle-cli doctor
soundisle-cli doctor --json
```

Checks in one pass: discovery file and core health, CLI/core version parity (`version`), write permissions for the data directory and download directory, library count, whether the desktop app is connected, available sources and default sources, sources with logged-in cookies (reports presence only, never prints cookie values), ffmpeg/ffprobe availability and bundled/system source (`ffmpeg`), and MCP readiness (`mcp`, tool/resource count). Only `fail` makes the command exit non-zero; `warn` means the feature works but needs user action, for example the app is not running, the library is empty, you are not logged in, or ffmpeg is missing for media conversion. `cliVersion` and the `health` check's version are the same `X.Y.Z` as `app/pubspec.yaml`. The corresponding MCP tool is `system {action:"doctor"}`.

### library dedupe

Downloading the same song multiple times from different sources creates duplicate files in the library. `library dedupe` groups by **normalized artist + song title** (case-insensitive, extra whitespace ignored) and only does a dry run by default:

```bash
soundisle-cli library dedupe                 # Only list duplicate groups, do not move files
soundisle-cli library dedupe --apply         # Rename extra copies to *.dup
soundisle-cli library dedupe --json          # Machine-readable result
```

The keep order is: lossless first → larger file first (bitrate proxy) → lexicographic path order, ensuring stable results across repeated runs. `--apply` renames in place rather than deleting; `*.dup` is ignored by the scanner and can be manually renamed back if needed. Files that are in use or lack permissions are recorded in `skipped`; files are never silently lost.

Corresponding HTTP endpoints:

```text
GET  /api/v1/library/duplicates     List duplicate groups and suggested keeps
POST /api/v1/library/dedupe         Dry run by default; {"apply":true} performs quarantine
```

### library trash

When you need to remove local songs, do not hand the hard delete of `POST /api/v1/library/delete` directly to an agent. `library trash` uses recoverable quarantine: preview by default, and only with `--apply` renames files in place to `*.trash`, which the scanner ignores and the user can manually rename back.

```bash
soundisle-cli library trash "/music/周杰伦 - 七里香.mp3"            # dry run
soundisle-cli library trash "local:/music/周杰伦 - 七里香.mp3" --apply
soundisle-cli library trash path1 path2 --json                     # Batch, machine-readable
```

Safety boundary: only accepts files inside the music root directory with supported extensions; paths outside the directory, non-audio files such as `soundisle.db`, and nonexistent files all go into `skipped`. If the target name already exists it automatically switches to `*.trash2`, never overwriting old quarantined files.

Corresponding HTTP endpoint:

```text
POST /api/v1/library/trash    {paths, apply}  Dry run by default; apply=true renames to quarantine
```

### library meta / complete

`library` can also correct the display metadata of a single local file, or fill in missing cover and lyrics from online matches. Neither rewrites the audio itself: metadata is stored in `soundisle.db` in the data directory, and covers/lyrics are written as same-name sidecars.

```bash
soundisle-cli library meta "/music/周杰伦 - 七里香.mp3" --artist 周杰伦 --album 七里香
soundisle-cli library meta "local:/music/song.mp3" --name "七里香"
soundisle-cli library complete "/music/song.mp3"                 # Search using local artist + song title
soundisle-cli library complete "/music/song.mp3" --query "周杰伦 七里香"
soundisle-cli library complete "/music/song.mp3" --song-json '<song object returned by search>'
```

`meta` first reads the current entry and only overwrites explicitly passed fields; title/artist/album not passed remain unchanged. `complete` searches by local tags by default, and `--quality studio` avoids Live/covers; you can also use `--song-json` to specify an exact online source. If the file is not inside the music directory, the path does not exist, or no usable cover/lyrics are found, it explicitly fails.

Corresponding HTTP endpoints:

```text
PATCH /api/v1/library/meta      {path, name, artist, album}
POST  /api/v1/library/assets    {path, song}
```

### tools (media toolbox)

The toolbox is reachable from the CLI, MCP and the HTTP API without opening the toolbox page. Check `capabilities` first; it reports `available`, `engine` (`ffmpeg` on desktop or `platform` on Android/iOS), engine version/platform, which encoders/decoders work and the default output directory (`<first library root>/Soundisle/Toolbox`). Desktop uses bundled/system ffmpeg; the mobile app registers Android MediaCodec / iOS AVFoundation capabilities and executes claimed jobs in the app process (output formats M4A/WAV).

```bash
soundisle-cli tools capabilities
soundisle-cli tools inspect /video/live.mkv
soundisle-cli tools convert /music/a.flac --format mp3 --bitrate 320 --wait
soundisle-cli tools trim /music/a.mp3 --start 00:30.000 --end 01:15.000 --fade-in 0.5 --fade-out 1 --wait
soundisle-cli tools extract /video/live.mkv --format mp3 --track 1 --title "演唱会 现场" --wait
soundisle-cli tools repair "/music/乱码文件.mp3"            # Preview only (default)
soundisle-cli tools repair "/music/乱码文件.mp3" --apply    # Apply after confirmation
soundisle-cli tools repairs                                 # Applied repair records
soundisle-cli tools rollback <record-id>                    # Restore names/.lrc/local_meta
soundisle-cli tools jobs
soundisle-cli tools cancel <id>
soundisle-cli tools retry <id>
soundisle-cli tools remove <id>
soundisle-cli tools clear
```

- Jobs keep the same field names everywhere (`id / status / progress / error / input / output` / `options` / `notes` / `cancelRequested`), share the same queue across desktop and mobile, persist across restarts and publish `tools.queued|started|progress|done|failed|canceled` on the event stream. `--wait` (MCP `wait: true`) waits for completion and exits nonzero if any requested job failed; `--timeout` defaults to 600 seconds. On Android/iOS the app worker claims jobs with `POST /api/v1/tools/jobs/next`, reports progress and completes/fails them; jobs queued while the mobile app is not running wait until the app registers again (interrupted running jobs are marked failed on restart).
- `convert` supports mp3/m4a/flac/wav/ogg; `trim` outputs a new `<name> - 剪辑.<ext>` file with optional 0–5 second fades; `extract` supports mp3/m4a/flac/wav and zero-based `--track`; originals and existing files are never overwritten.
- `repair` previews by default: `--ops rename,lrc,meta` selects operations (default all), `--conflict skip|number|abort` handles rename collisions, and `--apply` writes the plan and returns a rollback record. Audio bytes are never rewritten.
- MCP uses one `tools` tool with an `action` enum covering `capabilities`, `inspect`, `jobs`, `convert`, `trim`, `extract`, `repair_preview`, `repair_apply`, `repairs`, `repair_rollback`, `cancel`, `retry`, `remove` and `clear`.

Corresponding HTTP endpoints:

```text
GET    /api/v1/tools/capabilities
POST   /api/v1/tools/inspect
GET    /api/v1/tools/jobs
POST   /api/v1/tools/jobs
POST   /api/v1/tools/jobs/clear
DELETE /api/v1/tools/jobs/{id}
POST   /api/v1/tools/jobs/{id}/{action}   action = cancel | retry | progress | complete | fail
POST   /api/v1/tools/runtime              Register the in-app platform codec worker
POST   /api/v1/tools/jobs/next            Claim the next queued job for the platform worker
GET    /api/v1/tools/jobs/{id}             Read one job (including cancelRequested)
POST   /api/v1/tools/repair/preview
POST   /api/v1/tools/repair/apply
GET    /api/v1/tools/repairs
POST   /api/v1/tools/repairs/{id}/rollback
```

### Listening history and statistics

`soundisle-cli history recent [--limit N]` lists recent plays with optional
`listenedSeconds`, `durationSeconds`, `completed` and `skipped` metadata;
`soundisle-cli history stats [--days N]` aggregates actual listening time,
today/week totals, completion rate, top songs/artists/albums/sources, 14-day
daily activity and 24-hour listening rhythm. `days` limits rankings to the recent
local N days (`0` keeps all retained history); the API accepts `tzOffset` in
minutes east of UTC so charts match the client timezone. Both the desktop app
and the phone's embedded core report playback state, so mobile listening is
recorded too. History stays in local SQLite (up to 1000 plays) and is never
uploaded. The same data drives the app's 收听记录 → 听歌统计 screen and the MCP
`system {action:"stats", days:7}` call.

### Backup and restore

`soundisle-cli backup export [--out FILE]` downloads a portable backup of
local collections (playlists and favorites), portable settings and listening
history. Without `--out` stdout is the backup JSON itself, so it can be piped;
with `--out` it writes the file and reports path/counts (machine-readable with
`--json`). `soundisle-cli backup import <FILE|->` merge-imports a backup and
prints created/merged collections, added/skipped songs, added/skipped history
rows and whether settings were applied. Restores are additive and idempotent:
existing data is kept, playlists match by id then name, songs dedupe by
source + id, history dedupes by source + id + playedAt and keeps listening
metadata. Backups never contain login cookies or machine-specific folders, so
importing on another device keeps that device's paths and login state. The
same API is available at `GET/POST /api/v1/backup`; the app exposes it under
设置 → 通用 → 数据与备份.

```bash
soundisle-cli backup export --out soundisle-backup.json
soundisle-cli backup export --json > soundisle-backup.json
soundisle-cli backup import soundisle-backup.json --json
```

## Headless mode (headless)

On machines without a desktop session (NAS, mini PC, servers running only agents), the core can decode and output sound itself without opening the Flutter app:

```bash
soundisle-core --headless
```

- The core writes the discovery file as usual; CLI, MCP, and HTTP clients need no changes; queue, loop, shuffle, and `lastCommandId` have the same semantics as the desktop app, and `player_*` / `queue_*` tools work as usual.
- mp3/flac/wav/ogg are decoded in pure Go; m4a/aac/wma/ape/opus and other containers are handed to ffmpeg to convert to PCM for playback. Desktop packages bundle an LGPL ffmpeg; development/headless runs fall back to `ffmpeg` on `PATH`. If none is available, the reason is reported in the `error` field of player status for that track; other features such as search and download are unaffected.
- Without a sound card the core still starts: search, download, playlists, and the local library work as usual, and playback commands return the error reason.
- Headless mode gives the core exclusive playback ownership; the desktop app reporting playback state receives `409`. To switch back to the UI, first stop the `--headless` core, then open the app or start the core normally.
- Exit with `Ctrl+C` (SIGINT/SIGTERM); the core cleans up the discovery file.
- Use `soundisle-cli status` or `soundisle-cli player --json` to confirm the player is online, and read the `error` field to troubleshoot decoding or sound card issues.
- Linux's ALSA output backend is compiled with cgo and requires `libasound2-dev` at build time; Windows uses the system default output device.

## MCP server

```bash
soundisle-cli mcp
```

MCP uses stdio transport: one JSON-RPC message per line, and all logs go to stderr so they never pollute protocol output. Client configuration example (adjust paths to the actual extraction location; on Windows use `C:\\path\\to\\soundisle-cli.exe`, args are still `["mcp"]`):

```json
{
  "mcpServers": {
    "soundisle": {
      "command": "/path/to/bundle/soundisle-cli",
      "args": ["mcp"]
    }
  }
}
```

The MCP server likewise discovers or starts the core on startup; when the MCP process exits, it shuts down the core too if it started it.

### Tools

MCP exposes ten task-oriented tools over one action surface. Full schemas,
batch inputs, refs, confirmation rules and examples live in
[`docs/mcp.md`](mcp.md).

| Tool | Description |
| --- | --- |
| `find` | Search songs/playlists/albums (single `query` or batch `queries[]`) and browse charts, recommendations, categories, hot songs, user playlists (`action`). Raw `groups` preserve provider rows; `results` is the additive ranked list. |
| `play` | Resolve queries, batch queries, songs, refs, a local playlist, a chart or an album and queue/start playback in one call (`mode` replace/append/insert, `startIndex`, `loop`). Returns command, applied state and queue. |
| `download` | Resolve the same batch inputs and enqueue downloads in one call; `wait:true` returns final tasks, paths and actual bitrate/fallback fields; supports `minBitrate` / `preferLossless`. |
| `export` | Plan or run a TF-card/car/offline-player export folder in one batch call (`preview`/`dryRun` for count, estimated size, free space and warnings; `wait:true` for final per-item paths/decisions/failures), plus `list`/`status`/`cancel`/`retry`/`presets`. Prefers direct MP3 tiers for universal MP3 presets; warns for non-universal M4A/FLAC presets. |
| `playlists` | Local playlists (`list`/`show`/`create`/`rename`/`delete`/`add`/`remove_song`), batch `add`, `import_list`, `import_m3u`, `export_m3u`. |
| `library` | Local library `list`/`scan`/`meta`/`complete` (batch `paths[]`)/`duplicates`/`dedupe`/`trash`. Dedupe/trash default to dry run; `apply:true` quarantines. |
| `player` | Player `status`/`queue`, transport controls (`play`/`pause`/`toggle`/`next`/`previous`/`stop`/`seek`/`volume`) and queue edits (`replace`/`append`/`insert`/`set`/`remove`/`jump`/`shuffle`/`clear`) with one-call confirmation. |
| `jobs` | Download tasks `downloads`, `wait` (blocks for `ids` or all active), `cancel`, `retry`, `repair`, `repair_all`. |
| `tools` | Media toolbox through one `action` enum (desktop ffmpeg or mobile platform codecs): `capabilities`, `inspect`, `jobs`, `convert`, `trim`, `extract`, `repair_preview`, `repair_apply`, `repairs`, `repair_rollback`, `cancel`, `retry`, `remove`, `clear`. Batch `inputs[]`; job fields keep `id/status/progress/error/input/output`. |
| `system` | `status`, `doctor`, `sources`, `settings`, `update_settings`, `events`, `history`, `stats` (`days` window), `resolve` (batch stream resolution). |

Task tools return a `summary` plus per-item `items` for batch inputs, follow
MCP annotations and `outputSchema`, and use structured errors (`code`, `hint`,
`nextAction`) in their `structuredContent`. Pass full song objects unchanged or
`source:id` refs remembered from earlier `find` results in the same core
process. Prefer one batch call over a shell/Python loop; partial failures are
reported per item. Mutating calls accept `idempotencyKey`; `download`
`wait:true` (and `export` `wait:true`) supports progress notifications
(`_meta.progressToken`) and request cancellation (`notifications/cancelled`). Resources expose the skill,
sources, player/queue, jobs and settings snapshots, and prompts provide common
workflow templates.

Typical agent flow for `download`:

1. Use `find` with `query` or `queries[]` to get `results` (never download results with `extra.preview=true`);
2. Pass the selected song objects or `refs` to `download`, or pass `query`/`queries[]` directly;
3. Add `minBitrate` / `preferLossless` when needed;
4. Use `wait:true` on `download` (or `jobs {action:"wait", ids:[...]}`) instead of polling;
5. Check `status`, `fallback`, `actualBitrate`, `lossless`, `preview` and final `path`;
6. Use `library` to confirm the file is in the library.

### Skill (agent operating guide)

The MCP `initialize` result includes a short `instructions`; the full guide is built into the CLI as a skill, covering "user intent → tool" selection, passing song objects as-is, download verification, playback/queue prerequisites, confirmation of destructive operations, and common error handling. The content is embedded in the binary and needs no network:

```bash
soundisle-cli skill                           # Print the full markdown
soundisle-cli skill path                      # Show the default install location
soundisle-cli skill install --agent opencode  # ~/.config/opencode/skills/soundisle/SKILL.md
soundisle-cli skill install --agent claude    # ~/.claude/skills/soundisle/SKILL.md
soundisle-cli skill install --dir ~/skills    # Any skills root directory; the file goes under <dir>/soundisle/
soundisle-cli skill install ... --force       # Overwrite an existing version
```

After installation, a new agent session discovers it automatically. Desktop release bundles (Linux, Windows and macOS) also ship `data/skills/soundisle/SKILL.md`, which can be copied directly into the skills directory of whichever agent you use.

Clients configured only with MCP can get the same guide too: `initialize` declares the `resources` capability, `resources/list` returns `soundisle://skill` plus read-only `sources`, `player`, `jobs` and `settings` resources, and `resources/read` returns them. That way, even if `soundisle-cli` is not on PATH, the agent can still use the guide to choose tools.

## Environment variables

| Variable | Effect |
| --- | --- |
| `SOUNDISLE_CORE_BIN` | Path to `soundisle-core` |
| `SOUNDISLE_CORE_URL` | Equivalent to `--core` |
| `SOUNDISLE_TOKEN` | Equivalent to `--token` |
| `SOUNDISLE_TOKEN_FILE` | Equivalent to `--token-file`; reads the token from a 0600 file |
| `SOUNDISLE_DATA_DIR` | Data directory for the CLI-managed core |
| `SOUNDISLE_STATE_DIR` | Discovery file directory |
| `SOUNDISLE_MUSIC_DIR` | Shared music directory, used for isolation in tests |

## Security notes

- The core only listens on `127.0.0.1`, and the token is still checked for all non-whitelisted endpoints.
- When the app and CLI start the core they pass the token via `--token-file`, so the token is not visible in `ps`; `--token` and `SOUNDISLE_TOKEN` are kept for compatibility.
- The discovery file is readable and writable only by the current user; the token file uses 0600 and is deleted immediately after startup completes.
- Do not commit `core.json` or token files to the repository or send them to public channels.
- `soundisle-cli stop` only stops cores with `managedBy=cli`; a core started by the desktop app must be shut down by exiting the app.
