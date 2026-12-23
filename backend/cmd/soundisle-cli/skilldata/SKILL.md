---
name: soundisle
description: Use when searching, downloading, exporting, organizing, or playing music with Soundisle, via the soundisle MCP tools or soundisle-cli. Covers task-oriented tools, batch inputs, refs, passing song objects, strict download verification, playback/queue prerequisites, media toolbox, Bilibili metadata, and failure handling.
---

# Soundisle Operating Guide

## Choose the entry point

- If MCP `soundisle` is configured: prefer MCP tools. Arguments are structured and errors include `code`, `hint` and `nextAction`.
- If only the CLI is available: use `soundisle-cli` (shipped as `bundle/soundisle-cli`).
- Do not read `core.json` by hand or guess the port/token; the CLI/MCP discovers or starts the core automatically.
- Read the full guide over MCP with `resources/read {uri:"soundisle://skill"}` when only MCP is available.

## MCP tools: task families, not endpoints

| User wants | MCP tool | CLI |
| --- | --- | --- |
| Search songs / playlists / albums, browse charts, categories, recommendations, hot songs, user playlists | `find` | `soundisle-cli search`, `soundisle-cli discover` |
| Play or enqueue music (query, batch, song, ref, playlist, chart, album) | `play` | `soundisle-cli play`, `soundisle-cli queue ...` |
| Download one song or a batch | `download` | `soundisle-cli download ...` |
| Export a TF-card/car/offline-player folder, manage export jobs/presets | `export` | `soundisle-cli export --target tf-card-mp3 --to DIR --wait`, `soundisle-cli export list|presets|show|cancel|retry` |
| List/wait/cancel/retry/repair downloads | `jobs` | `soundisle-cli downloads ...`, `events` |
| Player status, transport controls, queue reads/edits | `player` | `soundisle-cli player ...`, `soundisle-cli queue ...` |
| Local playlists, import list/M3U, export M3U | `playlists` | `soundisle-cli playlists ...`, `import ...`, `export m3u` |
| Local library list, scan, metadata edit, complete assets, dedupe, trash | `library` | `soundisle-cli library ...` |
| Media toolbox (desktop ffmpeg / mobile platform codecs; convert, trim, extract, repair) | `tools` | `soundisle-cli tools ...` |
| Status, doctor, sources, settings, events, history, resolve streams | `system` | `soundisle-cli status/doctor/sources/settings/events/history/resolve` |

## Batch-first rules

1. **One call handles a batch.** `find`, `play`, `download`, `export`, `player` queue edits, `library complete`, `playlists add` and `tools` accept arrays (`queries`, `songs`, `refs`, `paths`, `inputs`, `indices`, `ids`). Do not write bash/Python loops calling the CLI or MCP once per track. Use `continueOnError:false` when the batch must stop on the first failure; duplicates inside one batch are reported as skipped.
2. **Partial success is normal.** Batch results include `summary` and `items` with per-item `status` (`resolved`/`failed`/`skipped`), `ref`, `code`, `error` and `hint`. Report which items failed instead of retrying blindly.
- **Retries use idempotency keys.** Pass a stable `idempotencyKey` on `play`/`download`/import/library writes when a retry could duplicate work; never reuse the same key for a different request. The HTTP header is `Idempotency-Key`.
3. **Refs avoid copying song objects repeatedly.** Songs returned by `find`/discovery/search are remembered by the core as `source:id` refs for the same core process. Pass `refs:["qq:1234"]` anywhere `songs` are accepted. If a ref is unknown, call `find` again or pass the full song object. Action results return `refs` on find items and `ref` on resolved items.
4. **Pass song objects unchanged.** Objects returned by `find` contain `id`, `source`, `name`, `artist` and may contain `extra` (Bilibili needs `bvid`/`cid`, plus display helpers). Do not rebuild objects from displayed titles or drop `extra`.
5. **Search and quality.** `find` search returns raw provider `groups` in provider order/count plus additive ranked `results`; `quality:"studio"` drops live/remix/ringtone-style versions. Omit quality only if the user wants every version. Never download results with `extra.preview="true"` (preview clips from Apple Music/Spotify; Bilibili is never preview).
6. **Downloads.** `download` resolves `query`, `queries[]`, `songs`, `refs`, `playlist`, `toplist` or `album` and enqueues them in one call. Use `wait:true` and verify every task has `status:"done"`, `preview:false`; check `fallback`, `actualSource`, `actualBitrate`, `lossless` and final `path`. Do not poll with repeated `jobs downloads`; use `jobs {action:"wait", ids:[...]}` or `system {action:"events"}`.
7. **Destructive actions need confirmation first.** `playlists delete` requires `confirm:true`; `library dedupe`/`trash` are dry runs by default and only apply with `apply:true` after showing the preview; `jobs cancel` requires `confirm:true`. Library trash renames files to `*.trash`; it never hard-deletes audio.
8. **Playback prerequisites.** `play` queues and starts in one call, but the desktop app or a core started with `--headless` must be running. Check `player {action:"status"}` if unsure. Queue indices are zero-based. `replace` works from an empty/idle player; `player` returns `{command, applied, queue}` so do not call `player {action:"queue"}` again.
9. **Run `system {action:"doctor"}` before guessing** when connection, playback, login, download directory or tools fail. Doctor reports warnings without failing the whole check. Do not treat warnings as failures.
10. **Media toolbox uses the active encode engine.** On desktop it is ffmpeg; on Android/iOS the app's platform codec worker (MediaCodec/AVFoundation) handles M4A/WAV output while the app is open. Call `tools {action:"capabilities"}` first and read `available`, `engine`, `engineVersion` and format availability. `convert`/`trim`/`extract` accept `inputs:[...]` and `wait:true`. Repairs are preview-first: `repair_preview` -> show the plan -> get user confirmation -> `repair_apply` -> `repair_rollback` with the record id if needed. Originals and audio bytes are never overwritten. The unversioned `/api` alias was removed in v2.0.0; use `/api/v1`.

## Standard workflows

### Find and choose a song

1. `find {query:"artist title", quality:"studio", limit:5}`.
2. Judge `results`/raw `groups` by artist, title, duration and flags. Bilibili raw `artist` is the uploader (UP); use additive `extra.display_name`/`display_artist` for display only.
3. Pass the chosen full song object unchanged or its `source:id` ref to `play`/`download`/`player`.

### Play from scratch or edit the queue

- One call: `play {query:"artist title", mode:"replace", startIndex:0, loop:"playlist"}`.
- Batch: `play {queries:["song a","song b"], mode:"replace"}`.
- Append/insert: `play {songs:[song], mode:"append"}`; `player {action:"insert", songs:[song], index:1}`.
- Queue edits: `player {action:"remove", indices:[2,5]}`, `player {action:"set", index:2, songs:[song]}`, `player {action:"jump", index:1}`, `player {action:"shuffle", enabled:true}`, `player {action:"clear"}`.
- Transport: `player {action:"play"|"pause"|"toggle"|"next"|"previous"|"stop"|"seek", position:90|"volume", volumePercent:60}`.
- CLI shortcuts: `soundisle-cli play "artist title"` is queue replace; `soundisle-cli queue ...` edits positions; `soundisle-cli player ...` controls transport.

### Download a batch

- `download {queries:["song a","song b"], wait:true}` resolves and downloads all matches in one call; inspect `summary`, `items`, `tasks`.
- With chosen songs: `download {songs:[song1, song2], wait:true}` or `download {refs:["qq:1","kugou:2"], wait:true}`.
- With a local playlist/chart/album: `download {playlist:"pl_xxx", wait:true}`, `download {toplist:{source:"qq", id:"26"}, wait:true}`, `download {album:{source:"netease", id:"..."}, wait:true}`.
- Quality constraints: `minBitrate` (hard floor) and `preferLossless` (preference, lossy fallback allowed). Profile/format rules: `profile: compact|standard|high|lossless|best`, `format: mp3` for universal MP3/MP4/car/TF-card compatibility (prefers a direct MP3 tier over a larger OGG/FLAC), `tier` for an explicit source tier, `bitrate` for a lossy target cap; download tasks return `chosenTier`, `sourceFormat`, `outputFormat`, `downgraded`, `upgraded`, `transcodeNeeded`, `fallbackSteps` and `qualityReason`. Check source runtime tiers with `/api/v1/qualities` (Apple/Spotify are preview-only; VIP/login tiers are reported honestly). Preview clips are always rejected for download.
- CLI: `soundisle-cli download "song a" "song b" --wait`; `soundisle-cli download --song-json '<object>' --wait`; `soundisle-cli download --songs-json songs.json --wait`; `soundisle-cli download --stdin --wait`; add `--profile high --format mp3` for a quality/format override, `--dry-run` to preview resolution, `--continue-on-error=false` to stop on first failure, or `--idempotency-key KEY` for safe retries. Partial query failures are reported per item and the matched items still download (exit code 1 when anything failed).

### Playlists, imports, exports

- `playlists {action:"list"}` gives ids; `show`, `create`, `rename`, `add`, `remove_song` manage local collections. `favorites` is the built-in liked-songs playlist.
- **Regular playlists hold local music only** (`source=local`). If `add` has no local match, download the song first (or use search results); `favorites` may hold online songs. Batch `add` accepts `queries`/`songs`/`refs`.
- `playlists {action:"delete", id:"...", confirm:true}` only after the user agrees.
- `playlists {action:"import_list", text:"artist - title\n...", create:"Name"}`: dry run without `create`; lines match the local library first, otherwise online search reports matches. With `create`, only local matches are written to the regular playlist; online-only matches are reported as needing download. `import_m3u` takes `path` on the core machine and likewise dry-runs without `create`.
- `playlists {action:"export_m3u", collection:"id"|name}` or `queue:true` or `songs:[...]` returns the written path; choose exactly one source.

### Export to TF card / car / MP3 player

- One call: `export {action:"create", preset:"tf-card-mp3", bitrate:192, to:"E:\\Music", playlist:"pl_xxx", wait:true}`. Selectors combine freely: `songs`, `refs`, `queries`/`query`, `playlist`/`playlists`, `onlinePlaylists:[{source,id}]`, `toplist`/`toplists`, `album`/`albums`, `downloadIds`/`downloads`, `queue`, `history`, `library`/`libraryQuery`, `localPaths`, `text`, `m3uPaths`/`m3uContent`, `urls`.
- Plan before writing: `export {action:"preview", ...}` or `dryRun:true` returns count, estimated size, free space and warnings (no files). Non-dry-run creation blocks with `insufficient_space` unless `allowInsufficientSpace:true`; show the warning and ask before overriding. Use `wait:true` and report per-item `status`, `decision`/`reason`, `outputRel`/`outputPath`, `outputBytes`, failures and manifest/playlist paths.
- Presets: `tf-card-mp3` (universal CBR MP3 44.1 kHz stereo ID3v2.3, 128/192/256/320), `tf-card-compact`, `mp3-hifi`; `m4a-advanced` and `flac-lossless` are non-universal and return explicit warnings—never claim they are universally supported. `GET /api/v1/exports/presets` lists live availability; custom presets can be saved via the UI.
- MP3 targets prefer direct MP3 tiers over downloading OGG/FLAC then transcoding; if only OGG/FLAC exists, one download is transcoded once. Destination checks prevent overwriting existing files (collision suffixes) and keep metadata/cover/lyrics/M3U/manifest per item. `action:"cancel"` keeps completed files; `action:"retry"` resumes failed/canceled items.
- CLI: `soundisle-cli export --target tf-card-mp3 --bitrate 192 --to E:\Music --playlist pl_xxx --wait`; add `--dry-run --json` to plan, `--songs-json`/`--library`/`--downloads`/`--local-path`/`--m3u`/`--url` for other sources; `soundisle-cli export list|presets|show|cancel|retry` manages jobs. Legacy `export m3u` still writes M3U playlists only.
- If ffmpeg/encoder is unavailable, report the structured capability error instead of promising an export; mobile format conversion/trim/extract use platform codecs with M4A/WAV output only.

### Local library

- `library {action:"list", query:"...", offset:0, limit:50}`; use `limit:0` for all rows.
- `library {action:"scan"}` rescans roots.
- `library {action:"meta", path:"...", artist:"...", album:"...", name:"..."}` overrides display metadata (audio untouched).
- `library {action:"complete", path:"..."}` or `paths:["...","..."]` fills missing cover/lyrics from an online match; pass `song` to choose an exact source, or `query`.
- `library {action:"duplicates"}` previews duplicate groups; `dedupe {apply:true}` renames extras to `*.dup` after user confirmation.
- `library {action:"trash", paths:[...]}` previews quarantine; `apply:true` renames to `*.trash` (recoverable) and refuses paths outside music roots.

### Discover

- `find {action:"toplists", sources:["qq","kugou"]}`, `find {action:"toplist_songs", source:"qq", id:"26"}`.
- `find {action:"recommend", source:"netease"}`, `find {action:"categories", sources:[...]}`, `find {action:"category", source:"qq", id:"...", page:1}`, `find {action:"hot", source:"netease", limit:50}`, `find {action:"user_playlists", source:"netease"}`.
- Capability truth comes from `system {action:"sources"}` or `soundisle://sources` (or HTTP `GET /api/v1/sources`): detailed static booleans plus a `capabilities` matrix derived from pinned `music-lib`. Batch discovery and typed `find` return unsupported sources as `skipped:true` with `skipReason` without querying them; single-source endpoints return structured `unsupported_feature` (HTTP 422) with supported `alternatives`. Never loop retrying an unsupported feature or fabricate data.
- Runtime availability is separate: `GET /api/v1/sources/status` reports `ready`/`needs_login`/`needs_config`/`preview_only`/`degraded`, last classified error (`timeout`, `rate_limit`, `auth`, `network`), credentials and probe freshness. Transient failures never change static capabilities; Apple/Spotify are preview-only.

### Media toolbox

1. `tools {action:"capabilities"}` checks the active engine (`ffmpeg` on desktop, `platform` on mobile), output formats and default output directory.
2. Convert/trim/extract accept `inputs:[...]` and `wait:true`; outputs are new files and never overwrite originals.
3. Inspect a video first (`tools {action:"inspect", path:"..."}`) to pick audio `track`, then `extract`.
4. `repair_preview {paths:[...], ops:["rename","lrc","meta"], conflict:"number"}` -> show plan -> user confirms -> `repair_apply`; `repairs` lists records; `repair_rollback {id:"..."}` restores.
5. Jobs carry `id/status/progress/error/input/output`; `tools {action:"jobs", status:"failed"}` filters.

### System

- `system {action:"status"}`, `system {action:"doctor"}`, `system {action:"sources"}` (rich capabilities/caveats), `system {action:"events", since:0, waitSeconds:25, types:["download.done"]}`.
- `system {action:"settings"}` reads; `system {action:"update_settings", downloadProfile:"high", downloadTier:"ultra", preferredFormat:"mp3", playbackQuality:"standard", ...}` merges fields onto current settings. `downloadProfile` and `playbackQuality` are independent; legacy `preferredQuality` maps to the matching download profile. `downloadTier` optionally remembers an exact source tier (empty clears it) and wins over the profile/format because its container format is part of the tier. Use `GET /api/v1/qualities` (or the app source sheet and per-song download version sheet) to check preview-only/login/VIP tiers, format, kbps and estimated size before promising a version.
- `soundisle-cli backup export --out FILE` / `backup import FILE --json` (or HTTP `GET/POST /api/v1/backup`) backs up and merge-restores playlists, favorites, portable settings and listening history; cookies and machine paths are excluded and repeated imports are no-ops.
- `system {action:"history", mode:"recent"|"stats"}` for recent plays or listening statistics (`days` limits stats to recent local days; 0 = all). Stats include actual `totalListenedSeconds`, today/week listening, completion/skip counts and rate, `top` songs, `topArtists`, `topAlbums`, `topSources`, 14-day `daily` and 24-hour `hourly` buckets. On phones the embedded core records the same history while the app plays; no account or network upload is involved.
- `system {action:"resolve", songs:[...]}` or `queries:[...]` resolves playable stream URLs in one batch; report fallback fields honestly.

## Bilibili results

- `name` is the raw video title, raw `artist`/`extra.uploader` is the uploader (UP); `extra.needs_metadata="true"`. Additive `extra.display_name`/`extra.display_artist`/`extra.raw_title` are for display only.
- Never parse song title/artist from video titles. Before downloading, the user must provide a real title/artist; rebuild the song object with those values and set `extra.meta_confirmed="true"`. The core rejects unconfirmed Bilibili metadata.
- Bilibili is never a preview clip; "preview" in a title is marketing text.

## Common errors

| Error / code | Meaning | What to do |
| --- | --- | --- |
| `desktop app is not connected` | No player is running | Ask user to open the App or run `soundisle-core --headless`; do not retry in a loop |
| `nothing is loaded in the desktop player` | Empty queue | Call `play` first |
| `no_match` / `no_trustworthy_match` | Strict matching rejected candidates | Call `find` to inspect versions, then pass the chosen song object/ref; loosen `quality` only with user consent |
| `confirm_required` | Destructive call without confirmation | Show the target to the user and retry with `confirm:true` only after agreement |
| `unknown_ref` | Ref not seen in this MCP session | Call `find` again or pass the full song object |
| `min bitrate` failure | Source cannot meet the floor | Report actual bitrate; do not lower the floor on your own |
| `insufficient_space` | Export destination lacks free space | Show estimated vs free size and ask; free space or pass `allowInsufficientSpace:true` only with user consent |
| `ffmpeg_unavailable` / `unsupported_format` | Export encoder unavailable | Report the capability reason; don't promise M4A/FLAC/MP3 conversion |
| `preview=true` | Preview clip | Choose a full-version result; Bilibili is never preview |
| `unsupported_feature` | Provider does not implement that feature | Read `alternatives` from the error or `system {action:"sources"}`; choose a supported source; do not retry the same call |
| `cookies: not logged in` / platform limitation | Login or provider limitation | Run `system {action:"doctor"}` or check `GET /api/v1/sources/status`; log in via the App or choose another source |

## Examples

MCP batch download:

```json
{"queries":["artist - song a","artist - song b"],"quality":"studio","wait":true}
```

MCP play from scratch:

```json
{"query":"artist - song a","mode":"replace","loop":"playlist"}
```

CLI batch:

```bash
soundisle-cli download "artist - song a" "artist - song b" --wait
soundisle-cli play "artist - song a"
soundisle-cli queue remove 2 5
soundisle-cli doctor --json
```
