# MCP task tools

`soundisle-cli mcp` serves the Model Context Protocol over stdio (one JSON-RPC
message per line). The surface is task-oriented: tools model what a user wants
to do (find, play, download, export device folders, manage playlists, edit the local
library, control the player, inspect jobs, run media tools, manage the system) instead of
wrapping one HTTP endpoint per tool. Batch inputs are first-class, so an agent
does not need to loop in bash or Python to handle a list of tracks.

The server is additive during 1.x: the raw HTTP endpoints and their
`music-lib` field fidelity stay unchanged, and `soundisle-cli` keeps its
existing commands. `docs/agent-cli.md` documents the underlying HTTP/CLI
behavior.

## Server instructions, resources, prompts and capabilities

`initialize` returns a short guide and advertises `tools`, `resources` and
`prompts` capabilities. Tool definitions include MCP annotations
(`readOnlyHint`, `destructiveHint`, `idempotentHint`, `openWorldHint`) and a
JSON `outputSchema` for the structured result shape.

Resources provide both guidance and live read-only snapshots without spending a
tool call on polling:

- `soundisle://skill` — the same bundled Markdown as `soundisle-cli skill`
  (the full operating guide);
- `soundisle://sources` — available sources with detailed static
  capabilities, caveats/credential hints, the `capabilities` matrix and
  configured default search sources (read `GET /api/v1/sources/status` for
  runtime login/config/degraded state and probes);
- `soundisle://player` — current player state and queue;
- `soundisle://jobs` — download, media toolbox and device export jobs;
- `soundisle://settings` — current download, quality, theme and search
  preferences.

Prompt templates cover common workflows: `play_music`, `download_music`,
`import_playlist`, `organize_local_library`, `convert_media` and
`diagnose_setup`. Clients can fetch them with `prompts/list` and `prompts/get`.

The server is transport-stdio and supports JSON-RPC request cancellation:
notifications with method `notifications/cancelled` and `params.requestId`
cancel the in-flight call context. Long `download {wait:true}` waits emit
`notifications/progress` when the request includes `_meta.progressToken`,
reporting bytes/tasks while polling; the queued downloads keep running in the
core if the wait is canceled. `tools/call` returns:

- `content: [{type:"text", text: <pretty JSON>}]` for compatibility with
  clients that only read text;
- `structuredContent: <object>` when the tool result is an object;
- on failure `isError: true`, text containing the structured error object, and
  `structuredContent: {"error": {"code", "message", "hint", "nextAction"}}`.
  `details` may carry per-item failures.

Raw HTTP errors from `/api/v1/*` keep `error` as a readable string and add
`code`, `hint` and `nextAction` top-level fields. The unversioned `/api` alias
was removed in v2.0.0 and now returns a structured 404 with
`nextAction: use_versioned_api` (see [`docs/hardening.md`](hardening.md)).

Common error codes: `invalid_arguments`, `no_match`, `no_trustworthy_match`,
`no_local_match`, `unknown_ref`, `needs_metadata`, `player_unavailable`,
`player_idle`, `confirm_required`, `not_found`, `not_local`, `canceled`,
`unsupported_feature`, `unknown_tool`, `tool_error`.

## Tools

| Tool | Purpose | Key arguments |
| --- | --- | --- |
| `find` | Search and browse discovery surfaces; read-only | `action` (`search` default, `toplists`, `toplist_songs`, `recommend`, `categories`, `category`, `hot`, `user_playlists`), `query`/`queries[]`, `type`, `sources[]`/`source`, `id`, `page`, `limit`, `quality` |
| `play` | Resolve inputs, edit/start the player queue in one call | `query`/`queries[]`/`songs[]`/`refs[]`, `playlist`, `toplist:{source,id}`, `album:{source,id}`, `sources[]`, `quality`, `mode` (`replace` default, `append`, `insert`), `startIndex`, `index`, `loop`, `continueOnError`, `idempotencyKey` |
| `download` | Resolve and download one or many songs | Same input selectors as `play`; `quality`, `minBitrate`, `preferLossless`, `profile`, `format`, `tier`, `bitrate`, `dryRun`, `wait`, `timeoutSeconds`, `continueOnError`, `idempotencyKey` |
| `export` | Plan or run a TF-card/device export folder in one call; manage jobs/presets | `action` (`create` default, `preview`, `list`, `status`, `cancel`, `retry`, `presets`), `preset`/`target` (`tf-card-mp3` default, `tf-card-compact`, `mp3-hifi`, non-universal `m4a-advanced`/`flac-lossless`, custom), `to`/`destination`, `bitrate`, `layout`, `name`, `embedCover`, `sidecarLyrics`, `playlistFile`, `asciiFilenames`, `filenameTemplate`, selectors (`songs[]`/`refs[]`/`query`/`queries[]`/`playlist`/`playlists[]`/`onlinePlaylists[]`/`toplists[]`/`albums[]`/`downloadIds[]`/`downloads`/`queue`/`history`/`library`/`libraryQuery`/`localPaths[]`/`text`/`m3uPaths[]`/`m3uContent`/`urls[]`), `dryRun`, `wait`, `timeoutSeconds`, `allowInsufficientSpace`, `idempotencyKey`, `id` |
| `playlists` | Local collections + text/M3U import + M3U export | `action` (`list`, `show`, `create`, `rename`, `delete`, `add`, `remove_song`, `import_list`, `import_m3u`, `export_m3u`), `id`, `name`, `query`/`queries[]`/`songs[]`/`refs[]`, `sources`, `quality`, `limit`, `songId`, `source`, `text`, `path`, `create`, `collection`, `queue`, `confirm`, `continueOnError`, `idempotencyKey` |
| `library` | Local library list/scan/edit/complete/duplicates/dedupe/trash | `action`, `query`, `offset`, `limit`, `path`/`paths[]`, `songId`, `name`, `artist`, `album`, `sources`, `quality`, `song`, `apply`, `continueOnError`, `idempotencyKey` |
| `player` | Player transport, queue read/edit | `action` (`status`, `queue`, `play`, `pause`, `toggle`, `next`, `previous`, `stop`, `seek`, `volume`, `replace`, `append`, `insert`, `set`, `remove`, `jump`, `shuffle`, `clear`), plus song selectors/`index`/`indices`/`startIndex`/`loop`/`position`/`volumePercent`/`enabled` |
| `jobs` | Download task list/wait/manage | `action` (`downloads` default, `wait`, `cancel`, `retry`, `repair`, `repair_all`), `status`, `ids[]`/`id`, `timeoutSeconds`, `confirm` |
| `tools` | Media toolbox (desktop ffmpeg or Android/iOS platform codecs) | `action` (`capabilities`, `inspect`, `jobs`, `convert`, `trim`, `extract`, `repair_preview`, `repair_apply`, `repairs`, `repair_rollback`, `cancel`, `retry`, `remove`, `clear`), `inputs[]`/`paths[]`/`path`, format/bitrate/trim/repair options, `wait`, `timeoutSeconds` |
| `system` | Status, diagnostics, settings, events, history/stats, stream resolve | `action` (`status` default, `doctor`, `sources`, `settings`, `update_settings`, `events`, `history`, `stats`, `resolve`), settings fields (`downloadProfile`, `downloadTier`, `preferredFormat`, `playbackQuality`, legacy `preferredQuality`), `limit`/`mode`/`days` for history and stats, event cursor/filter, song selectors + quality policy for `resolve` |

## Batch inputs

Every list-like tool accepts a batch in one call:

- `queries[]` (plus single `query`) resolves each phrase and reports per-item
  status; failures do not abort the rest.
- `songs[]` accepts JSON song objects returned by `find` unchanged.
- `refs[]` accepts `source:id` refs remembered by the core from earlier search,
  discovery and action results in the same core process. The server also
  exposes `refs`/`ref` additively in action results and accepts refs wherever
  songs are accepted.
- `playlist` accepts a local collection id or unique name.
- `toplist:{source,id}` and `album:{source,id}` expand a chart or album.
- `paths[]` supports batch `library action=complete/meta`; `indices[]` removes
  several queue positions atomically; `ids[]` waits for multiple download
  tasks; `inputs[]` converts/trims several files in the toolbox.
- `continueOnError` defaults to `true` and lets a batch continue past failed
  items; set `false` to stop on the first failure.
- `idempotencyKey` (or the HTTP `Idempotency-Key` header) makes retried
  `play`, `download`, import and library write calls replay the first result
  for ten minutes instead of enqueueing or creating duplicates.

Batch results carry `summary` and `items`; queue/play results also include
`command`, `applied`, `queue` and compact `player` state; download results
include `tasks` (final tasks when `wait:true`) and `timedOut`. Items include
`ref`, `status`, `code`, `error` and `hint`; duplicate inputs in one batch are
reported as skipped (`code:"duplicate"`).

Every action is backed by the core's shared action layer, so HTTP clients, CLI
shortcuts and MCP use the same resolution and safety rules:

| Endpoint | Purpose |
| --- | --- |
| `POST /api/v1/actions/find` | Batch search queries with complete per-query search responses |
| `POST /api/v1/actions/resolve` | Resolve batch inputs to songs |
| `POST /api/v1/actions/play` | Resolve, queue and start playback; returns state |
| `POST /api/v1/actions/download` | Resolve and enqueue/wait downloads; supports `dryRun` |
| `POST /api/v1/actions/stream` | Batch stream URL resolution |
| `POST /api/v1/actions/import` | Preview/apply text-list or M3U import |
| `POST /api/v1/actions/library` | Batch metadata edits, asset completion, dedupe/trash |
| `GET /api/v1/qualities` | Runtime per-source quality tiers, format/bitrate, preview/login/VIP entitlement reports (cached; `refresh=true`) |

Action failures use structured errors `{error:{code,message,hint,nextAction},
details}` while raw endpoints keep their existing contracts.

Example: search two phrases and download both selected tracks in one call.

```json
// 1) find
{"queries":["artist - song a","artist - song b"],"quality":"studio","limit":5}

// 2) download (songs or refs from step 1)
{"refs":["qq:123","kugou:456"],"wait":true}
```

Example: one-call batch query play:

```json
{"queries":["artist - song a","artist - song b"],"mode":"replace","loop":"playlist"}
```

## Quality profiles and format compatibility

`download` accepts `profile: compact|standard|high|lossless|best` and optional
`format` (for example `mp3`), `tier` or `bitrate`; legacy `minBitrate` and
`preferLossless` still work. `system action=resolve` accepts the same policy
fields and returns a `quality` report per stream. The defaults come from
`settings.downloadProfile` / `settings.preferredFormat`, independent from
`settings.playbackQuality`. When `settings.downloadTier` is set (an exact tier
remembered in the app's per-song download version sheet, for example `ultra`
for QQ OGG 640k or `lossless`), it takes precedence over the generic profile
and carries its own container format; an explicit request `profile`/`format`/
`tier` still overrides the saved default.

- `compact` picks the smallest lossy stream; `standard` stays around 128–192
  kbps; `high` prefers 256–320 kbps; `lossless` prefers FLAC/WAV/ALAC/hi-res
  and marks downgrade when only lossy is available; `best` is the source
  default (prefer lossless then highest bitrate).
- With `format:"mp3"`, direct MP3 tiers are preferred over larger OGG/FLAC
  tiers; if no compatible tier exists the task reports `transcodeNeeded:true`,
  `sourceFormat`, `requestedFormat` and `outputFormat` instead of pretending
  the container already matches.
- Download tasks returned by `wait:true` include `profile`, `requestedFormat`,
  `chosenTier`, `chosenTierLabel`, `sourceFormat`, `outputFormat`, `downgraded`,
  `upgraded`, `transcodeNeeded`, `fallbackSteps` and `qualityReason` alongside
  existing `actualExt` / `actualBitrate` / `lossless` / `preview` / `fallback`.
- `GET /api/v1/sources/status?source=qq&probe=true&refresh=true` reports runtime
  `ready` / `needs_login` / `needs_config` / `preview_only` / `degraded`
  status, classified last error (`timeout`, `rate_limit`, `auth`, `network`),
  probe freshness and static capabilities; transient errors never flip static
  support. `find` discovery actions return unsupported requested sources as
  `skipped:true` with `skipReason`; single-source HTTP calls return
  `unsupported_feature` with `alternatives`. See
  [`docs/capabilities.md`](capabilities.md) for the matrix.
- `GET /api/v1/qualities?source=qq&refresh=true` reports runtime tiers for the
  configured account: `status` is `available`, `preview_only`,
  `login_required`, `unsupported`, `unavailable` or `error`; tiers carry
  `label`, `format`, `bitrate`, `vip` and `available`. Apple/Spotify are
  preview-only; cookie/VIP gated sources report login/entitlement hints. Use
  this before promising a lossless/MP3 tier; never treat a preview result as a
  full download.

## Device export

The `export` tool exposes the full TF-card/offline-player workflow ([`export.md`](export.md)). Provide batch selectors and options in one call: `action:"preview"` or `dryRun:true` returns a plan with count, estimated size, free space and warnings (no files written); `wait:true` queues once, polls locally with progress notifications and returns per-item paths/decisions/failed items. If a wait is canceled via MCP `notifications/cancelled`, the core job is asked to cancel while completed files stay; `action:"retry"` resumes unfinished items without overwriting existing outputs.

- `preset:"tf-card-mp3"` (default) is universal CBR MP3 44.1 kHz stereo ID3v2.3 with cover/lyrics/M3U; `tf-card-compact` and `mp3-hifi` are also universal. `m4a-advanced` and `flac-lossless` are non-universal and include explicit warnings in every result/plan; never promise they will play on a device when a warning is returned.
- MP3 targets prefer direct compatible MP3 tiers during download instead of fetching OGG/FLAC then transcoding; one transcode occurs only when no compatible tier exists. `passthrough`/`retag`/`transcode` decisions and reasons are persisted per item.
- Existing destination files, manifests, playlists and `.lrc` files are never overwritten; collision suffixes are added. Destination free-space checks block creation with structured `insufficient_space` (HTTP 507) unless `allowInsufficientSpace:true`; warnings are always included in previews.
- Management actions: `list`, `status` (`id`), `cancel` (`id`), `retry` (`id`), `presets` (`refresh:true`). `soundisle://jobs` includes `exports`; events are `export.queued|started|progress|item|done|partial|failed|canceled`.

Example single-call export:

```json
{"action":"create","preset":"tf-card-mp3","bitrate":192,"to":"E:\\Music",
 "playlist":"我的歌单","downloadIds":["dl_abc"],"wait":true,"timeoutSeconds":600}
```

## Safety and confirmation

- `playlists {action:"delete"}` requires `confirm:true` after the user agrees.
- `jobs {action:"cancel"}` requires `confirm:true` after the user agrees.
- `library {action:"dedupe"}` and `library {action:"trash"}` are dry runs by
  default; only `apply:true` quarantines (`*.dup` / `*.trash`). Trash never
  hard-deletes audio and rejects paths outside music roots.
- `tools {action:"repair_apply"}` must follow a `repair_preview` shown to the
  user; `repair_rollback` restores the previous state.
- `playlists {action:"import_list"}` matches local songs first; without `create`
  it is a dry run. With `create`, only local matches can be written to a
  regular playlist; online-only matches are listed as needing download.
- A stable `idempotencyKey` lets an agent safely retry a mutating task call
  after a transport failure; don't reuse a key for a different request.
- Every `play`/`download`/`playlists add` search rejects untrustworthy matches
  instead of silently substituting a live/remix/unrelated track. Preview clips
  (`extra.preview="true"`) are never downloaded.

## Field fidelity and display helpers

- `find` returns raw per-source `groups` (provider order/count and every field,
  including unknown `extra` keys) plus the additive ranked `results` list.
- Song objects preserve all `music-lib` fields end to end. `quality:"studio"`
  filters ranked results/query candidates as documented; it never truncates raw
  groups.
- Bilibili raw `name`/`artist` stay the video title/uploader; additive
  `extra.display_name`, `extra.display_artist` and `extra.raw_title` are for
  display only. Never parse song metadata from video titles; the user must
  provide the real title/artist and set `extra.meta_confirmed="true"` before
  download.
- `system action=resolve` accepts batch inputs and returns stream entries plus
  fallback metadata (`fallback`, `resolvedSource`, `resolvedName`, ...).

## Media toolbox notes

`tools` mirrors `/api/v1/tools/*` with the same fields. Start with
`action=capabilities` and check `available`, `engine` (`ffmpeg` or `platform`),
engine details and the output formats; mobile platform codecs support M4A/WAV
output while desktop ffmpeg supports the full list. `convert`, `trim` and
`extract` accept `inputs[]` and `wait:true`. Repairs are preview-first and never
rewrite audio bytes. Job payloads keep `id / status / progress / error / input /
output / options / notes`; platform workers also read `cancelRequested`.

## Migration from the pre-v1.7 tool names

The task tools are a redesign, not a layer over the old names. The bundled
skill and client configs should use the new names:

| Old tool(s) | New tool |
| --- | --- |
| `search`, `discover` | `find` (`action=search` default, discovery actions) |
| `downloads`, `download_manage`, `wait_downloads` | `jobs` (`downloads`, `cancel`, `retry`, `repair`, `repair_all`, `wait`) |
| `player_status`, `player_control`, `queue_status`, `queue_control` | `player` (`status`, `queue`, transport and queue actions) |
| `download` (single) | `download` (batch inputs; result has `summary`/`items`/`tasks`) |
| `playlists`, `import_list`, `import_m3u`, `export_m3u` | `playlists` actions `import_list`, `import_m3u`, `export_m3u` |
| `library`, `library_edit`, `library_cleanup` | `library` actions `list`, `scan`, `meta`, `complete`, `duplicates`, `dedupe`, `trash` |
| `settings`, `status`, `doctor`, `sources`, `events`, `history`, `resolve` | `system` actions `settings`, `update_settings`, `status`, `doctor`, `sources`, `events`, `history`, `stats`, `resolve`; `system {action:"stats", days:7}` returns listening time, completion and breakdowns |
| `tools` | `tools` (same action names) |

## Pre-v1.7 workflow audit

Six representative tasks were traced through the old endpoint-wrapper tool
surface before the redesign:

| Task | Old flow | Main failure modes fixed |
| --- | --- | --- |
| Find and play | `search` → copy song fields → `queue_control` replace (or `player_control` on an empty queue) → `player_status`, 3-4 calls | Rebuilding song objects dropped provider fields; a separate start call raced the queue; no structured error when the player was not connected |
| Download a song | `search` → `download_manage` queue → poll `downloads` / `wait_downloads`; 3-5 calls plus looping for lists | Strictness rules lived only in the CLI, previews could be queued, and partial failures were lost; one call per song for batches |
| Import a text/M3U list | `import_list` / `import_m3u` dry run → repeat with `create`, one song lookup per line | Callers looped over lines; ambiguous matches had no per-line status or hint |
| Edit local metadata | list → pick path → `library_edit` → `library` rescan/read, 3+ calls | One call per path for `complete`; no preview-first safety convention for cleanup |
| Convert or trim a file | `tools` capabilities → inspect/convert → poll job, 3+ calls | Output payloads repeated full job lists; no batch `inputs[]`; repair flow lacked an explicit preview/apply contract |
| Diagnose a broken setup | `doctor` → `status` → `sources` → `settings`, 4 calls | Raw string errors with no `code`/`hint`/`nextAction`; unclear which fields were core vs provider state |

The task tools and shared orchestration cut these to one call (or a dry run plus
one apply) and return a `summary` plus per-item `items` instead of repeating
nested job/song payloads.
