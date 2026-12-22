# In-app tools: conversion, encoding repair, trimming, video/audio and device export

Status: implemented in v1.1.0 (desktop), v1.2.0 (CLI, MCP, OpenAPI, library actions) and v2.0.0 (Android/iOS platform codecs; see [`mobile-tools.md`](mobile-tools.md)).
Schedule and versions: [`roadmap.md`](roadmap.md). Rules: [`AGENTS.md`](../AGENTS.md).

## Why

Libraries are rarely built by one app. Files arrive with mismatched formats,
GBK/Big5 filenames and tags, half-remembered timestamps, or as video only.
Today the app can play and organise those files but cannot clean them up, so
users leave for a converter. The tools close that gap: pick files, pick an
operation, watch one honest progress row.

## Scope

v1.1.0 (desktop):

- one shared media job engine (queue, progress, cancel, retry, persistence,
  `tools.*` events);
- one toolbox page: choose files → choose operation → output directory.

Later milestones reuse the engine instead of rebuilding it:

- v1.2.0: HTTP / CLI / MCP surfaces and library multi-select actions;
- v1.6.0: bundled LGPL ffmpeg for desktop, drag-and-drop file input and
  one-click/saved job presets;
- v1.7.0-v1.11.0: tool jobs join the shared action layer and batch
  orchestration, quality/format profiles, TF-card/offline-player export and
  capability/hardening work; no mobile execution yet;
- v2.0.0: mobile execution through Android MediaCodec / iOS AVFoundation,
  top-level destination on every platform and retirement of the unversioned
  `/api` alias.

## Functional requirements

### Audio format conversion

- Inputs: mp3, m4a/aac, flac, wav, ogg, opus, wma, ape. Anything the probe
  cannot decode is listed as unavailable with the reason, not failed after
  the fact.
- Outputs: mp3, m4a, flac, wav, ogg.
- Options: lossy bitrate, sample rate, channels (keep / mono / stereo). Bitrate
  is ignored for lossless targets.
- Keep metadata and cover art where the target container allows it; when it
  does not, say so in the job result instead of silently dropping them.
- Never overwrite: a collision becomes `name (1).ext`, matching the download
  naming rules.

### Encoding repair

- Case 1: filenames stored as GBK/Big5 bytes, rendered as mojibake.
- Case 2: ID3v2.3 frames declared ISO-8859-1 but written as GBK — the most
  common broken-Chinese-tag case.
- Case 3: `.lrc` files that are not UTF-8.
- Always preview first: a list of `original → repaired` per file, applied only
  after confirmation.
- Operations are separable and combinable: rename, rewrite `.lrc`, correct
  `local_meta`.
- **Audio bytes are not rewritten in 1.x.** The repo has never written tags;
  this tool keeps that property. Tags inside the file stay untouched, and the
  corrected names come from the filename plus `local_meta`, which is what the
  library already displays. Tag rewriting is a v2 decision and needs a writer
  dependency.
- Conflicts are reported per file with an explicit choice: skip, number, or
  abort the batch.

### Trimmer

- Start/end typed as `mm:ss.mmm` and draggable; preview the selection.
- Optional fade in/out, 0–5 s.
- Output is always a new file, default name `<name> - 剪辑.<ext>`.
- Precision is stated in the UI: cut on samples, not keyframes.

### Video → audio

- Inputs: mp4, mkv, mov, flv, webm, ts.
- Outputs: mp3, m4a, flac, wav; pick a track when the container has several.
- Reuse the container title as metadata and the download naming rules so the
  result drops straight into the library.

### Jobs

- Queue, percentage, cancel, failure reason, retry, clear finished.
- Failure reasons distinguish corrupt input, unsupported format and missing
  ffmpeg/platform codec capability.
- Jobs persist across restarts with their result paths.
- Event types: `tools.queued|started|progress|done|failed|canceled` on the
  existing event hub, so SSE and long-poll clients work unchanged.

### Bundled ffmpeg (v1.6.0)

- Windows, Linux and macOS desktop bundles ship pinned LGPL `ffmpeg` and
  `ffprobe` executables under `ffmpeg/bin` next to `soundisle-core`, with the
  license and provenance files (`ffmpeg/README.txt`, `ffmpeg/LICENSE.txt` or
  `ffmpeg/COPYING.LGPLv2.1` + `LICENSES/`). No GPL-only encoder is included.
- Binary resolution is `SOUNDISLE_FFMPEG` override, then the bundled copy,
  then `ffmpeg` on `PATH`; `ffprobe` prefers the sibling of the resolved
  `ffmpeg`. `SOUNDISLE_FFPROBE` overrides the probe independently. Playback
  decoding of non-pure-Go formats uses the same resolver.
- The capability response reports `ffmpegSource` (`bundled`, `system`, `env`),
  `ffmpegPath`, `ffprobePath` and `ffprobeSource`, and the toolbox header shows
  whether the bundled LGPL binary is active.
- Full desktop builds provide `libvorbis`; builds with only FFmpeg's native
  `vorbis` encoder are accepted as an OGG fallback (encoded with `-strict -2`).
- `scripts/fetch_ffmpeg.py` downloads the pinned archives, verifies SHA-256,
  and extracts only the binaries/licenses. `scripts/smoke_bundle.py` starts the
  core with `PATH` cleared, asserts the capability probe reports `bundled`, and
  converts a generated WAV to MP3 in CI on Windows, Linux and macOS.

### Drag and drop and job presets (v1.6.0)

- Dropping files onto the toolbox window classifies them by extension. Audio
  files follow the active convert, repair or trim tab (other tabs fall back to
  convert); a video-only drop opens the extractor with the first video.
  Unsupported files and extra videos are reported in an inline notice.
- The convert tab offers built-in presets (`320k MP3（入库）`, `FLAC 无损归档`,
  `M4A 256k`, `MP3 192k 通用`) and saves the current convert settings as a
  named custom preset in local preferences. Presets only fill the form; the job
  still runs through the same enqueue API, and the default output stays
  `<library root>/Toolbox`.

## Engine and platform constraints

- Desktop transcoding uses `ffmpeg`: bundled pinned LGPL build (v1.6.0) with a
  system binary on `PATH` as fallback.
- Android/iOS register the in-app platform codec worker (`/api/v1/tools/runtime`)
  and execute claimed jobs through MediaCodec/MediaMuxer or AVFoundation.
  Mobile output is M4A (AAC) or WAV (PCM 16-bit); MP3/FLAC/OGG output is not
  available on phones and is shown with a reason. Platform codecs do not write
  title/cover tags (job `notes` says so).
- Capabilities (`available`, `engine`, `platform`, `engineVersion`, output/input
  formats) are probed before a job starts, so the UI explains unavailable
  engines/formats instead of failing mid-run.
- Playback, search and download must not depend on any of this.

## UI placement

- Desktop: a sidebar destination, wired through `app_shell.dart`,
  `app_sidebar.dart` and the desktop shortcut table.
- Mobile: top-level fifth bottom-navigation destination (工具) and reachable
  from local song/library toolbox actions; platform capabilities gate formats.
- Long jobs are not page-local spinners: follow the `UpdateService` +
  `UpdatePill` pattern so work continues after leaving the page.
- File input uses `file_selector`; desktop also accepts native file drops via
  `desktop_drop` (v1.6.0). On Android, content URIs are staged into app cache by
  `PlatformTools.stageInput` before validation/native decoding.
- Android paths are app-private, so any produced file that must be visible
  outside the app goes through `StorageBridge` into `Music/Soundisle`.

## Safety

- Writes stay inside the chosen output directory or a validated library root.
- Every output is written to `.tmp` and renamed; failures clean up.
- Originals are never modified in place; renames keep a record so the operation
  can be rolled back.
- Jobs carry a timeout and are cancellable; they never block playback.

## Agent surfaces (v1.2.0)

Implemented in v1.2.0:

- `POST /api/v1/tools/jobs`, `GET /api/v1/tools/jobs`, `DELETE /api/v1/tools/jobs/{id}`,
  together with capabilities, inspect, cancel/retry/clear and repair
  preview/apply/records/rollback (all under `/api/v1`; the unversioned `/api`
  alias was retired in v2.0.0). Mobile worker endpoints are documented in
  [`mobile-tools.md`](mobile-tools.md) and `openapi.json`.
- `soundisle tools ...` subcommand with `--wait`.
- One MCP `tools` tool with an `action` enum; updated the bundled skill and the
  known event types.
- Job payloads keep `id / status / progress / error / input / output` so all
  three surfaces map one to one.

## Acceptance

- Windows, Linux and macOS each complete a real conversion with visible
  progress, working cancel and a readable failure reason.
- Encoding repair is preview-first and reversible.
- Missing `ffmpeg` is explained up front; the rest of the app is unaffected.
- Windows, Linux and macOS bundles convert a generated WAV with `PATH` cleared
  and no system ffmpeg installed (`scripts/smoke_bundle.py` in CI).
- Every new Go and Dart file stays under 1,500 lines; the page has empty,
  loading and error states.
- Android/iOS platform codecs encode/trim through the worker protocol and
  report M4A/WAV availability truthfully (device smoke tracked in
  `docs/mobile-tools.md`).

## Device export (v1.9.0)

The toolbox adds a sixth tab, **导出到设备**, backed by the shared
device export engine in [`export.md`](export.md). It follows the same rules as
conversion: ffmpeg is probed before controls are enabled, unsupported encoders
are explained with a capability reason, work runs in a persistent core job with
progress/cancel/retry, and outputs never overwrite existing files.

- Presets: `tf-card-mp3` (universal CBR MP3 44.1 kHz stereo ID3v2.3), plus
  `tf-card-compact`, `mp3-hifi`, and clearly warned non-universal
  `m4a-advanced`/`flac-lossless`. Users can save custom presets from the flow.
- Selectors in the toolbox: local library, finished downloads, queue, history
  and local playlists; other pages launch the same flow with a fixed selection
  (library multi-select, playlist/collection actions, chart page, downloads
  page/rows and the song menu).
- Planning shows count, estimated size, free space and warnings (transcoding,
  downloads, non-universal formats) before writing. The sheet shows per-item
  stages/decisions, retry failed items, cancel, open folder, and the final
  playlist/manifest paths.
- `GET /api/v1/tools/capabilities` includes `exportPresets` with live encoder
  availability; `POST /api/v1/exports`, preview/list/status/cancel/retry and
  `export.*` events are documented in `openapi.json` and `docs/export.md`.
