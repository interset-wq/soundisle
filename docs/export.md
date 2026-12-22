# Device export (TF cards, car units and MP3/MP4 players)

Status: implemented in v1.9.0 (desktop/HTTP/CLI/MCP). Schedule and versions:
[`roadmap.md`](roadmap.md). Rules: [`AGENTS.md`](../AGENTS.md).

## Why

Offline listening usually means copying files onto a TF card, USB drive, car
head unit or cheap MP3/MP4 player. Those devices often expect universal MP3
(CBR, 44.1 kHz stereo, ID3v2.3) with FAT-safe filenames, while online sources
may deliver OGG, M4A or FLAC, and a playlist may mix local files with finished
downloads and online albums/charts. Device export turns that into one planned,
resumable batch job that writes a copy-ready folder without overwriting
existing files.

## Presets

Presets are returned by `GET /api/v1/exports/presets` and embedded in
`GET /api/v1/tools/capabilities` (`exportPresets`, with live encoder availability
and reasons). Custom presets can be saved and deleted with the same endpoints.

| Preset | Container / policy | Bitrates | Universal? |
| --- | --- | --- | --- |
| `tf-card-mp3` | CBR MP3, 44.1 kHz, stereo, ID3v2.3, JPEG cover, `.lrc`, `.m3u8` | 128/192/256/320 (default 192) | Yes |
| `tf-card-compact` | Smaller CBR MP3, same compatibility rules | 64/96/128/160/192 (default 128) | Yes |
| `mp3-hifi` | High-fidelity CBR MP3, same compatibility rules | 256/320 (default 320) | Yes |
| `m4a-advanced` | AAC/M4A, 44.1 kHz stereo; returns an explicit non-universal warning | 128/192/256/320 (default 256) | No |
| `flac-lossless` | FLAC; returns an explicit non-universal warning | lossless | No |

Request overrides: `bitrate`, `layout` (`flat`, `artist_album`, `playlist`),
`embedCover`, `sidecarLyrics`, `playlistFile`, `asciiFilenames`,
`filenameTemplate`. The default filename template is
`{index} - {artist} - {title}` (`{album}` is also supported).

A saved custom preset stores the container/bitrate policy, tag/cover/lyrics
flags, layout and naming rule. Non-universal formats always carry a warning in
the API and UI instead of claiming universal compatibility.

## Copy-ready folder rules

- Layouts: flat (default), `artist/album` folders, or a per-playlist folder
  named from the selector/request `name`.
- FAT32/exFAT-safe names: illegal characters (`< > : " / \ | ? *`) and control
  characters are replaced, trailing dots/spaces are removed, DOS device names
  (`CON`, `PRN`, `AUX`, `NUL`, `COM1-9`, `LPT1-9`) are prefixed with `_`, and
  names are truncated well below the FAT 255-unit limit (Unicode preserved by
  default). `asciiFilenames:true` strips non-ASCII with an ASCII fallback for
  devices with limited menus.
- Collisions receive deterministic ` (2)`, ` (3)` … suffixes before the
  extension. Existing files in the destination are **never overwritten**,
  including manifests/playlists and `.lrc` sidecars.
- Each successful export writes audio files, optional `.lrc` sidecars, a
  relative-path `.m3u8` playlist (controlled by `playlistFile`), and JSON/text
  manifests (`export-manifest.json` / `.txt`, unique names on retries).
- Audio and ffmpeg outputs are written to a hidden temp file in the target
  folder and renamed only after verification; failed/canceled items clean up
  temp files.

## Planning before writing

`POST /api/v1/exports/preview` or `POST /api/v1/exports` with `dryRun:true`
returns a plan without creating a job or writing files:

- resolved count, duplicates skipped, failed selector entries, per-item
  decision (`passthrough`, `retag`, `transcode`, or `pending` for online tracks
  not downloaded yet), output relative path and estimated bytes;
- warnings for non-universal presets, transcoding, downloads needed, duplicate
  or failed inputs, unknown durations (4-minute fallback estimate), and
  insufficient destination free space when the filesystem reports it;
- `freeSpaceKnown`, `freeSpaceBytes`, `sufficientSpace` and `blocked`.
  Non-dry-run creation is blocked with HTTP 507 `insufficient_space` unless
  `allowInsufficientSpace:true` is passed; the preview still shows the warning.

Estimates use duration × target bitrate (plus tag/cover/lyrics overhead; real
file size for known passthrough files) with manifest/playlist overhead. Final
jobs report per-item `outputBytes` and total `actualBytes`.

## Selectors

All selectors can be mixed in one request/CLI call/MCP `export` call and are
deduplicated by song identity/path:

- explicit `songs`, remembered `refs`, `queries[]`/`query` (strict trustworthy
  matching; local-first by default unless `sources` says otherwise);
- local playlists/collections: `playlist` or `playlists[]` (id or unique name);
- online playlists: `onlinePlaylists:[{source,id}]`;
- charts: `toplist` / `toplists[]`; albums: `album` / `albums[]`;
- finished downloads: `downloadIds[]` or `downloads:true`;
- current playback queue (`queue:true`), recent history (`history:true`,
  `historyLimit`), local library (`library:true`, optional `libraryQuery`,
  `localPaths[]` for selected files);
- pasted song lists (`text`), M3U files/content (`m3uPath`, `m3uPaths[]`,
  `m3uContent`), and supported share links (`urls[]`).

Failed selector entries are reported per item and do not abort successful
items unless `continueOnError:false`.

## Cheapest correct audio path

- Local/downloaded files already matching the target container and parameters
  (for MP3: CBR bitrate, 44.1 kHz stereo, ID3v2.3, matching tags, cover policy)
  are copied byte-for-byte (`passthrough`).
- Same container/audio parameters but missing/different tags, ID3 version or
  cover are stream-copied while rewriting tags/cover (`retag`); if a
  container/cover combination cannot be remuxed, it falls back to one
  transcode.
- Online MP3 targets resolve downloads with the M8 quality policy pinned to
  `format:"mp3"` and a profile/bitrate fitting the preset, preferring direct
  MP3 tiers over larger OGG/FLAC tiers. If only an incompatible tier exists
  (for example QQ OGG-only high fidelity), one best-quality candidate is
  downloaded and transcoded once through ffmpeg.
- FLAC/M4A presets use the matching M8 lossless/high profile and transcode
  only when the resolved source container differs.
- Written MP3 output is verified with ffprobe (MP3 codec, 44.1 kHz, stereo,
  bitrate near target, ID3v2.3, embedded cover when requested); other formats
  are verified for container and target parameters. Verification failures are
  reported honestly (`verify_failed`).

## Job engine and API

`POST /api/v1/exports` creates a persistent job (built on the download manager,
tools ffmpeg capabilities and the shared event hub) with bounded per-item
concurrency (2), per-item stages (`resolving`, `downloading`, `transcoding`,
`writing`, `done`/`failed`/`skipped`/`canceled`), progress, cancellation and
retry-failed/resume. Completed items keep their files; retry resets failed or
canceled items with metadata and avoids existing outputs.

| Endpoint | Purpose |
| --- | --- |
| `GET /api/v1/exports` | List jobs newest first |
| `POST /api/v1/exports` | Preview (`dryRun`) or create; `wait:true` + `timeoutSeconds` waits synchronously |
| `POST /api/v1/exports/preview` | Plan with count/estimate/free space/warnings |
| `GET /api/v1/exports/{id}` | Job status with per-item report/paths |
| `POST /api/v1/exports/{id}/cancel` | Cancel queued/running job, keeping completed files |
| `POST /api/v1/exports/{id}/retry` | Resume failed/canceled items without overwriting done files |
| `GET/POST /api/v1/exports/presets` | List/save presets with encoder availability |
| `DELETE /api/v1/exports/presets/{id}` | Delete a saved custom preset |
| `GET /api/v1/tools/capabilities` | Includes `exportPresets` availability |

Events: `export.queued`, `export.started`, `export.progress`, `export.item`,
`export.done`, `export.partial`, `export.failed`, `export.canceled`.

Structured errors (same contract as actions): examples `invalid_arguments`,
`no_songs`, `ffmpeg_unavailable`, `unsupported_format`, `insufficient_space`
(HTTP 507 with plan details), `not_found`, `conflict`.

## CLI

```bash
# Plan only (count, estimated size, free space, warnings; writes nothing)
soundisle-cli export --target tf-card-mp3 --bitrate 192 --to /media/TF --library --dry-run --json

# One-call batch export: local playlist, finished downloads, queries and M3U mix
soundisle-cli export --target tf-card-mp3 --bitrate 192 --to 'E:\Music' \
  --playlist pl_xxx --download-id dl_abc --text '周杰伦 - 晴天' \
  --m3u mix.m3u8 --wait

# Manage jobs / presets
soundisle-cli export list
soundisle-cli export presets
soundisle-cli export show <job-id>
soundisle-cli export cancel <job-id>
soundisle-cli export retry <job-id>
```

`export` also accepts `--song-json`, `--songs-json`, `--stdin`, `--query`,
positional queries, `--playlist/--collection` (repeatable),
`--online-playlist source:id`, `--toplist source:id`, `--album source:id`,
`--download-id`, `--downloads`, `--library [--library-query q]`,
`--local-path`, `--queue`, `--history [--history-limit N]`, `--text`, `--m3u`,
`--m3u-content`, `--url`, `--layout`, `--name`, `--filename-template`,
`--embed-cover=false`, `--sidecar-lyrics=false`, `--playlist-file=false`,
`--ascii`, `--allow-insufficient-space`, `--timeout`, `--continue-on-error`,
`--idempotency-key`. Exit code is `1` for partial/failed/canceled jobs or a
wait timeout while JSON still carries the job; legacy `export m3u` remains.

## MCP

The tenth task tool `export` takes `action` (`create` default, `preview`,
`list`, `status`, `cancel`, `retry`, `presets`) and the same selectors/options
in one call. `action=preview` or `dryRun:true` returns the plan (no job).
`wait:true` queues once, polls the job locally with progress notifications and
handles `notifications/cancelled` by asking the core to cancel the job while
completed files stay for `retry`. `soundisle://jobs` includes `exports`.
Advanced presets return their non-universal warnings in every result; never
promise M4A/FLAC will play on a device when a warning was returned.

Example:

```json
{
  "action": "create",
  "preset": "tf-card-mp3",
  "bitrate": 192,
  "to": "E:\\Music",
  "playlist": "我的歌单",
  "downloadIds": ["dl_abc"],
  "wait": true,
  "timeoutSeconds": 600
}
```

## Device compatibility notes

Universal presets target CBR MP3, 44.1 kHz stereo, ID3v2.3 with JPEG cover and
FAT32-safe names because that combination is the broadest baseline for TF
cards, car units and MP3/MP4 players. It is still a baseline, not a guarantee:
some very old players only accept lower bitrates, ID3v2.3 without large
embedded art, or specific folder depths, and some devices cap FAT32 at 32 GB or
use exFAT differently. Verify on the actual hardware when possible; use
`tf-card-compact`/ASCII names for limited devices. M4A/AAC and FLAC presets
warn clearly because support is far from universal. Mobile builds without
ffmpeg cannot transcode/export audio (the API returns honest capability
errors); mobile codecs/execution remain v2.0.0 work.
