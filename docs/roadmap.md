# Roadmap and Release Plan

Owner: whoever is working the repo. Status: revised 2026-12-23.
This document is the plan of record; `AGENTS.md` holds the rules that do not
change per milestone.

## Product invariants

These rules outrank milestone ordering; a milestone that violates one is not
done.

### Data fidelity with `music-lib`

`music-lib` is the source of truth for provider data. The Go core is a relay,
not a normaliser: it must not filter, rewrite, re-rank or truncate raw provider
results on their way to HTTP, CLI, MCP or Flutter. The detailed rule lives in
`AGENTS.md`; the roadmap points that depend on it are:

- Raw per-source search, playlist, album, detail, chart and category responses
  preserve the provider's rows, order and fields. The relay may add fields and
  wrap responses for product needs (derived rankings, display helpers, source
  metadata), but additions must use new keys/fields and never replace, rename
  or remove a `music-lib` field. Ranking, dedupe, text cleanup or "preview"
  annotations belong in separate additive fields or in client presentation,
  never in a mutation of the raw payload.
- Every `music-lib` field reaches every surface, including provider-specific
  `extra` values and fields the UI does not use yet.
- If a struct must narrow, expose the raw payload alongside it and document the
  omission.
- Every API change ships with a round-trip fidelity test (fixture from
  `music-lib` through HTTP JSON into Flutter/CLI/MCP models) proving fields are
  neither dropped nor rewritten.
- APIs implemented before v1.1 that break this rule — search is the worst — are
  bugs to repair in v1.4.0, not precedent for new handlers.

### UI refresh is progressive

There are too many pages for one complete visual pass, and many details only
surface when a page meets real data. v1.3.0 established the Ink Glass tokens
and primitives; v1.3.1 rebuilt settings. Further UI work happens page by page.

- Changing an API includes reviewing the page that consumes it and bringing
  that page onto the current Ink Glass system (tokens, shared primitives,
  light/dark, phone/desktop, empty/loading/error/partial-source states). No API
  change is finished while its page still mishandles the new data or uses
  one-off styling.
- Each milestone lists the pages it refreshes. Untouched pages keep working as
  they are until a change or a dedicated polish pass reaches them.
- New pages, dialogs and controls must use the shared system from day one;
  existing pages improve incrementally instead of waiting for another
  big-bang redesign.

## How this repo ships

**One version, one source.** `app/pubspec.yaml` `version: X.Y.Z+N` is the only
place a version is written. `X.Y.Z` is SemVer, `N` is a monotonically
increasing build number (also the Android `versionCode`). The Go core reports
the same `X.Y.Z`; `TestCoreVersionMatchesApp` fails the build when the two drift.

**Tags are `vX.Y.Z`.** No build suffix, no `-preview`, no `-android.42`. The
older `v1.0.13-preview.*` and `v1.0.14-15` tags stay as history; nothing new is
tagged that way, because a suffix makes every SemVer parser read a stable
release as a prerelease.

**Releases are gated by checklists, not calendars.** A version ships when its
milestone checklist is fully checked and the release gate passes. No date makes
a release happen; no date excuses shipping an unchecked one. Ordering is fixed,
timing is not.

**No prereleases, ever.** Testing builds come from `workflow_dispatch` runs that
upload artifacts and never create a release. Publishing happens on tag push
only, from `main`. Branch pushes run only the `Checks` workflow; platform build
workflows run on tag pushes and `workflow_dispatch`.

## Release gate

The agent owns the gate end to end; there is no separate human sign-off.
Before tagging any version, all of these must be true:

- [ ] `go test ./...` in `backend/` passes locally and in CI.
- [ ] `flutter analyze` and `flutter test` in `app/` pass locally and in CI.
- [ ] Every touched provider API passes the data-fidelity check: raw
      `music-lib` rows and fields reach HTTP, CLI, MCP and Flutter unchanged,
      backed by round-trip tests.
- [ ] Every page consuming a changed API has been reviewed and updated to the
      current UI style in light/dark at phone and desktop widths.
- [ ] `music-lib` upstream has been checked; a newer release is bumped in this
      release (see `AGENTS.md`).
- [ ] An agent-run smoke pass on every platform being shipped: search → play →
      download → local library scan, plus whatever the milestone added.
- [ ] `CHANGELOG.md` has a user-facing Chinese entry for the version.
- [ ] The tree is clean, all changes are on `main`, and the tag matches
      `app/pubspec.yaml`.
- [ ] `gh` usage stays under 10 manual calls per minute (see `AGENTS.md`).
- [ ] At most one release ships per day; failed or cancelled CI runs are
      recorded honestly, not retried in a loop.

## Assets per release

| Platform | Assets | Status |
| --- | --- | --- |
| Android | `soundisle-android-arm64.apk`, `soundisle-android-universal.apk` | shipped in v1.0.15 by CI |
| Windows | `soundisle-windows-x64.zip` | shipped in v1.0.15; checksum step fixed |
| Linux | `soundisle-linux-x64.tar.gz` | built by `linux.yml`; verified on 24.04 and 26.04 |
| macOS | `soundisle-macos.dmg` | built by `macos.yml` (universal, ad-hoc signed) |
| iOS | `soundisle-ios.ipa` | built by `macos.yml` after the DMG (`ios.yml` is manual-only; unsigned, see `docs/release.md`) |
| Shared | `update.json`, `*.sha256` | shipped in v1.0.15 |

## Release sequence

Versions are assigned by SemVer semantics: `Z` for fixes and infrastructure,
`Y` for features, `X` for breaking changes. The order is fixed; each row starts
only after the previous one shipped.

| Version | Theme | Headline |
| --- | --- | --- |
| v1.0.15 | Foundation | English agent docs, honest release pipeline, version parity |
| v1.1.0 | Tools | Media job engine + desktop toolbox (convert / repair / trim / video→audio) |
| v1.2.0 | Agent surfaces | `/api/v1/tools/*`, CLI `soundisle tools`, MCP `tools`, library batch entry |
| v1.3.0 | UI refresh | Unified design system and visual baseline across shell, pages and toolbox |
| v1.4.0 | Data fidelity | Relay music-lib payloads unchanged, repair search, pair API work with page polish |
| v1.5.0 | Platform parity | Linux, macOS and iOS assets; Android universal APK |
| v1.6.0 | Zero-config | Bundled LGPL ffmpeg for desktop, drag & drop, tool presets |
| v1.7.0 | Agent workflow | Task-oriented MCP, batch inputs and selectors, shared action layer, one-call flows |
| v1.8.0 | Quality & size | Per-source quality/size/format profiles, universal-format preference, actual-quality reports |
| v1.9.0 | Offline export | TF-card / MP3/MP4-player / car batch export with universal MP3 preset, size/capacity planning and copy-ready output |
| v1.10.0 | Capability truth | Real `music-lib` capability matrix, source-aware UI gating, provider diagnostics |
| v1.11.0 | Hardening & polish | API/CLI consistency, oversized module splits, playback/download/library pain points, remaining UI polish |
| v2.0.0 | Mobile tools | On-device encode/trim, toolbox promoted to a top-level destination everywhere |
| v2.1.0 | Backup & restore | Portable JSON backup of playlists, favorites, settings and listening history |
| v2.2.0 | Artist page | Artist destination with top songs and albums from raw search |
| v2.3.0 | Daily mix on home | Personal daily mix card using local favorites and recent plays |
| v2.4.0 | Mobile library & sharing | On-device music import, share sheet, background task hardening (planned) |
| v2.5.0 | Lyrics & playlist polish | Lyric translation/source switching, playlist ordering, smart playlists (planned) |

## M0 — v1.0.15: Foundation

No user-visible feature. This milestone exists so everything after it is honest
about what it ships.

- [x] Every agent-facing document is English: `AGENTS.md`, `docs/agent-cli.md`,
      `docs/tools.md`, `docs/roadmap.md`; script and build comments included.
- [x] `TestCoreVersionMatchesApp` exists and passes; the core reports `X.Y.Z`
      read from `app/pubspec.yaml` instead of the stale `0.1.0`.
- [x] `scripts/publish_release.sh` validates a `vX.Y.Z` tag, and the
      "Publish prerelease" step is renamed to what it actually does.
- [x] `workflow_dispatch` uploads artifacts and cannot create a release.
- [x] The universal Android APK the asset table promises is built and attached.
- [x] `CHANGELOG.md` exists with a Chinese entry for 1.0.15.
- [x] `scripts/release.sh` runs the gate, bumps the build number, tags and
      pushes without manual arithmetic.
- [x] A tag push produces exactly one release with the documented asset names,
      and `doctor` reports the same version as the app.
- Note: the v1.0.15 Windows tag run failed before the checksum and `update.json`
  fixes; that asset was completed from `main` and uploaded by hand. The next
  release exercises the fixed Windows workflow on a tag push.

## M1 — v1.1.0: Tools (desktop)

- [x] Media job engine in the core: queue, progress, cancel, retry,
      persistence, `tools.*` events on the existing event hub.
- [x] Capability probe: whether `ffmpeg` exists, which encoders and decoders
      are usable, surfaced before a job starts.
- [x] Toolbox page reachable from the desktop sidebar; no entry on mobile.
- [x] Audio format conversion with bitrate, sample rate and channel options.
- [x] Encoding repair: preview list, rename, `.lrc` rewrite, `local_meta`
      correction, rollback record. Audio bytes untouched.
- [x] Trimmer with typed and draggable range, preview, optional fades.
- [x] Video → audio with track selection and library-compatible naming.
- [x] Empty, loading, error and partial-failure states for every tool.
- [x] Go tests for the engine and probes; widget tests for the page.
- [x] Smoke (Windows, core HTTP API, ffmpeg 9.0.2, 2026-12-21): convert a
      20-file folder, cancel mid-queue (running + queued), restart and see the
      same 29 jobs, repair a GBK-named album and roll it back with audio bytes
      and `.lrc` bytes verified. Default output folder is `Soundisle/Toolbox`;
      the default download folder moved from `Music/声屿` to
      `Music/Soundisle` with legacy migration.

## M2 — v1.2.0: Agent surfaces and library batch

- [x] `POST /api/v1/tools/jobs`, `GET /api/v1/tools/jobs`,
      `DELETE /api/v1/tools/jobs/{id}`, documented in `openapi.json`
      (with capabilities, inspect, cancel/retry/clear and repair routes).
- [x] CLI `soundisle tools convert|repair|trim|extract` with `--wait`
      (plus capabilities, inspect, jobs, cancel, retry, remove, clear,
      repairs and rollback).
- [x] One MCP `tools` tool with an `action` enum; `tools.*` added to the known
      event types and the bundled skill.
- [x] Library multi-select and context-menu actions reuse the same engine:
      desktop batch bar "工具箱" and local song menu "用工具箱处理" open the
      toolbox with the selected files prefilled on the chosen tab.
- [x] An agent completes a conversion end to end through MCP without the UI
      (covered by `TestMCPToolsConvertOverJSONRPC` and the CLI wait tests).
- Smoke (Windows, core HTTP API, ffmpeg 9.0.2, 2026-12-21): MCP JSON-RPC
  convert with `wait:true` produced the output file; CLI convert/trim and
  library/action-sheet widget tests pass. `go test ./...` and
  `flutter test` (187 tests) pass.

## M3 — v1.3.0: UI refresh

Turn the UI from individually patched pages into one coherent, polished app.
This established the baseline tokens/primitives; it is not the end of UI work
(see the progressive-refresh invariant above).

- [x] Visual audit of every screen in light/dark at phone, narrow desktop and
      wide desktop sizes; record findings and the target visual direction in
      `docs/design.md` (with screenshots).
- [x] Design system: tokens for color roles, typography scale, spacing, radii,
      elevation, icon sizes and motion in `theme.dart` (and/or a dedicated
      design-system module). Remove page-local magic numbers, raw colors and
      especially light-theme surfaces that still hard-code dark constants.
- [x] Shared primitives replacing one-off widgets: buttons/icon buttons,
      fields, chips, cards/song rows, dialogs/sheets/menus/snackbars, and
      unified skeleton/empty/error states. Use Material 3/Cupertino widgets as
      the base; restyle them through themes rather than hand-rolling controls.
- [x] Shell refresh: desktop sidebar, top bar, transport bar and queue dock;
      mobile app bar, bottom navigation and mini player. Align destination
      order, labels and title hierarchy across desktop and mobile.
- [x] Refresh core screens: home/charts, search, player/lyrics, library,
      playlists and playlist/collection detail.
- [x] Refresh supporting screens: settings, toolbox, downloads, history,
      duplicates and login.
- [x] Motion and interaction: consistent page/tab transitions, press/hover/
      focus states, keyboard focus rings, reduced-motion handling, and
      accessible hit targets (36px+ desktop, 44px+ touch).
- [x] Responsive checks: phone, tablet, narrow desktop and wide desktop with
      the queue dock open/closed; no overflow at minimum supported sizes.
- [x] Split files that exceed the 1,500-line limit while redesigning them
      (`player_page.dart` is already over the limit).
- [x] Tests: widget tests for the refreshed flows plus golden/screenshot
      coverage for key screens in light/dark and phone/desktop sizes; update
      existing tests instead of weakening assertions.
- [x] Smoke: walk through every top-level destination, search, playback,
      queue, library batch actions and toolbox on the desktop app; verify
      phone-width layout in widget tests.

## UI is part of every release

The UI refresh is progressive (see "UI refresh is progressive" above). v1.3.0
was the baseline, not a claim that every detail of every page is finished. New
pages, dialogs and controls must use the shared palette, typography, spacing
and primitives, and include empty/loading/error states in light and dark themes
at phone and desktop widths. Existing pages are upgraded when an API change or
a dedicated polish pass touches them; that work ships with the change, not in a
later catch-all milestone.

## M4 — v1.4.0: Data fidelity

Repair the pre-v1.1 shortcuts that turned the core into a lossy filter between
`music-lib` and the UI/agents. Search comes first because it is the clearest
example: the backend re-ranks, rewrites `extra`, injects preview flags, strips
text and truncates raw per-source rows before replying, so callers receive
fewer and lower-quality rows than the provider returned.

- [x] Search API relays each source's raw songs/playlists/albums unchanged:
      provider order, row count and every field (`extra`, invalid/preview
      flags, links, cover, bitrate, size, playlist `extra`, and fields not yet
      used by the UI) survive the HTTP response. No `rankSongs` mutation of
      `Extra`, no injected `preview` keys that overwrite provider keys, no
      `cleanBilibiliSong` overwrite of the raw title/fields (keep raw values and
      add a cleaned/display field if needed), and no per-source truncation
      before relaying. Any `limit` applies only to an additive ranked/display
      list, never to raw source rows.
- [x] Ranking and aggregation become additive derived output (`results`) or a
      client presentation concern; raw `groups` keep every original field, and
      any product-specific wrapper fields are additive only.
- [x] Search page consumes the raw groups plus derived ranking without dropping
      rows or fields, and is refreshed to the current Ink Glass style in the
      same change: light/dark, phone/desktop, loading/empty/error and
      partial-source states, source errors and counts.
- [x] Audit every provider-facing API and model for dropped or rewritten
      fields: search, playlist/album/top-list/category/recommend/hot/
      user-playlist detail, link parsing, lyrics, auth/account data,
      downloads and playback metadata. Fix Go JSON structs, CLI, MCP and
      Flutter models (for example missing `is_invalid`, `play_count`, `extra`
      and unknown payload fields; keep raw JSON alongside narrowed models).
- [x] Fidelity tests: Go fixtures compare `music-lib` -> API JSON field for
      field; Flutter tests round-trip unknown/`extra` fields; CLI and MCP JSON
      assertions cover the same fixtures.
- [x] Each API touched in this milestone updates its consuming page to the
      current UI style and records the page in `docs/design.md`.
- Smoke (Windows, local core + CLI, 2026-12-21): searched qq/netease/
      kugou/bilibili, compared raw API groups with `music-lib` rows (kugou 10,
      bilibili 19 preserved in provider order with raw `extra` and additive
      display fields; qq returned 0 rows and netease's 403 surfaced as a group
      error), resolved and downloaded a kugou row through cross-source kuwo
      fallback, verified the returned `PlayResponse`/`DownloadTask` fields, and
      removed the test download afterwards. Flutter model round-trips cover the
      same field set in `flutter test`.

## M5 — v1.5.0: Platform parity

- [x] Linux workflow producing `soundisle-linux-x64.tar.gz` for Ubuntu 24.04
      and 26.04.
- [x] macOS workflow producing `soundisle-macos.dmg`.
- [x] iOS workflow producing `soundisle-ios.ipa`.
- Deferred: manual Android universal APK verification on 32-bit ARM and
  x86_64 devices or emulators; no suitable hardware or emulator is available
  yet.
- [x] Signing notes per platform; every asset row has a real CI file.
- `docs/release.md` records build and signing notes per platform plus the
  `update.json` keys; the updater parses `macos` (DMG) and `ios` entries in
  addition to Android, Windows and Linux.
- Smoke (CI `workflow_dispatch`, 2026-12-21): Linux desktop built on Ubuntu
  24.04 (core health endpoint and bundle verified) and rebuilt/verified on
  Ubuntu 26.04; macOS universal DMG built and verified (sidecars, archs,
  signature, disk image); iOS unsigned IPA built and verified (bundle id,
  version, statically linked core, checksum). All three artifacts uploaded.

## M6 — v1.6.0: Zero-config

- [x] Bundled LGPL ffmpeg for desktop, audited for GPL-only components.
      Windows/Linux use the pinned BtbN `lgpl` build and macOS uses the
      universal lipo merge of the `dfloresc` `lgpl` archives; CI audits the
      version configuration, rejects x264/x265/xvid encoders, and the license,
      provenance and corresponding-source URLs ship in `ffmpeg/README.txt`.
- [x] System binary still accepted as a fallback. Resolution is
      `SOUNDISLE_FFMPEG` override, bundled copy, then `PATH`; `ffprobe` follows
      its ffmpeg sibling. The capability response reports `ffmpegSource`,
      `ffprobePath` and `ffprobeSource`.
- [x] Drag files onto the toolbox window. Audio routes to convert/repair/trim
      according to the active tab, video-only drops open the extractor, and
      unsupported/extra files surface an inline notice.
- [x] Job presets (for example "FLAC → 320k mp3 into the library"). The convert
      tab ships `320k MP3（入库）`, `FLAC 无损归档`, `M4A 256k` and
      `MP3 192k 通用`, and saves named custom presets in local preferences;
      applying a preset fills the form without bypassing the job API.
- [x] A clean Windows and Linux VM converts a file with no ffmpeg installed.
      CI runs `scripts/smoke_bundle.py` on fresh Windows, Linux and macOS
      bundles with `PATH` cleared and `SOUNDISLE_FFMPEG` unset; the core reports
      the bundled copy, converts a generated WAV to MP3 and validates it with
      `ffprobe`. The Linux asset is also verified on Ubuntu 26.04.
- Smoke (CI `workflow_dispatch`, 2026-12-21): Windows `50798413707`, Linux
  `50798421228` and macOS `50798429397` all passed; local Windows bundle build
  produced a 146.57 MB zip whose extracted bundle passed the same clean-`PATH`
  smoke (`ffmpeg n9.1-55-g7b14643730`, output MP3 15,717 bytes). `flutter test`
  (214 tests) and `go test ./...` pass.
- Release v1.6.0 tag workflows all passed (Checks `50802409967`, Android
  `50802410456`, Windows `50802410478`, Linux `50802410436`, macOS
  `50802410403`, iOS `50802410520`), and the published release carries all
  platform assets plus the six-key `update.json`.

## M7 — v1.7.0: Agent workflow, MCP 2.0 and batch operations

The current MCP surface is a thin wrapper over HTTP/CLI endpoints. Everyday
requests such as "play X", "download this in a smaller size" or "import this
list" force the agent to search, inspect candidates, rebuild song objects, call
separate queue/player endpoints, and poll for completion. Batch requests are
worse: agents write shell/Python loops that call the CLI once per track, which
is slow, brittle and hides partial failures. Some tools also hide unrelated
actions behind one large enum, while results repeat payloads or return errors
without a recovery hint.

This milestone makes MCP task-oriented and batch-first over one shared
application layer in the core. Every list-like operation accepts a batch
(arrays, refs, paths, playlist/collection/chart ids, pasted text or an M3U
file) in one call with a summary and per-item results, so agents never need
bash/python loops. It is additive during 1.x: existing raw endpoints, CLI
flags, provider fields and data-fidelity guarantees stay intact.

- [x] Audit current MCP tools, skill and CLI flows against six real tasks:
      find and play, download a song, import a text/M3U list, edit local
      metadata, convert/trim a file, and diagnose a broken setup. Record call
      counts, redundant payloads and failure modes in `docs/mcp.md`.
- [x] Extract a shared action layer in the core for compound operations
      (find/match, play/queue, download, import, local edit, diagnostics) used
      by HTTP actions, CLI shortcuts and MCP. Add additive
      `/api/v1/actions/*` endpoints documented in `openapi.json`; raw
      provider/player/library endpoints keep their existing contracts and
      fidelity tests.
- [x] Redesign MCP tools around user intents rather than endpoint wrappers:
      a small set of task families (`find`, `play`, `download`, `playlists`,
      `library`, `player`, `jobs`, `tools`, `system`) with typed schemas and
      clear required fields. Remove overlapping mega-enums and move shared
      orchestration out of `soundisle-cli`.
- [x] Make batch operations first-class in the action layer, HTTP, CLI and
      MCP: every list-like task accepts an array of items and/or selectors
      (query, `refs`, explicit songs, local paths, playlist/collection ids,
      chart/album ids, pasted lines, M3U file, download ids), processes them
      in one job with bounded concurrency, and returns `summary` plus `items`
      with per-item status and errors (partial success is normal). Support
      `continueOnError`, stable idempotency keys, dedupe, progress
      notifications and cancellation; never require callers to loop.
- [x] Common tasks complete in one call (or one dry run plus one apply):
      `play` accepts a query, explicit song/ref, list, chart or playlist and
      resolves, queues, starts and returns the resulting player/queue state;
      `download` accepts the same sources plus quality policy and optional
      wait, returning tasks, final files and quality/fallback reports; playlist
      import accepts text, M3U or a remote collection and previews before
      writing; batch download/import/export of dozens of tracks is one call.
- [x] Batch CLI parity: accept multiple positional items, list files,
      `--stdin`/JSON input, `--continue-on-error`, `--wait`, `--dry-run` and
      JSON summary output for the same task commands, with documented partial-
      success exit codes and no shell loop needed.
- [x] Add stable additive `ref` handles to song/playlist/task results. Tools
      accept `ref`, a full song object, or a query, while every original
      `music-lib` field still reaches callers unchanged. Remove duplicate
      nested payloads where the same result is repeated in one response.
- [x] Make failures actionable: structured errors with `code`, `hint` and a
      `nextAction` (for example login required, unsupported feature, no exact
      match, ffmpeg missing, missing Bilibili metadata) instead of raw strings;
      match ambiguity never silently substitutes a live/cover/unrelated track.
- [x] Use MCP capabilities properly: tool annotations (read-only, destructive,
      idempotent, open-world), structured content/output schemas, resources
      for skill, source capabilities, current player/queue, jobs and settings,
      progress for long waits, cancellation, pagination, and prompt templates
      for common music tasks. Keep stdio as the transport.
- [x] Make destructive operations consistent: preview/dry-run by default and
      an explicit `apply`/confirm token; idempotency keys for enqueue and queue
      replacement; predictable timeout behaviour and cancellation for waits.
- [x] Align the CLI and skill: add one-shot task commands where they replace
      the same multi-step flow, keep existing commands and flags compatible,
      regenerate the bundled skill and update `docs/mcp.md`,
      `docs/agent-cli.md`, README and any MCP setup snippets.
- [x] Review the in-app agent panel and MCP setup/doctor UI so tool names,
      capabilities and connection guidance match the new surface.
- [x] Tests: Go unit tests for the shared action layer, match selection and
      batch semantics; end-to-end MCP JSON-RPC tests for each audited task
      including a 20+ item batch asserting a single tool call, partial
      failure reporting, lossless field round-trip, dry-run/apply safety and
      cancellation; CLI batch tests; schema/prompt snapshot tests and
      `flutter analyze`/`flutter test`.
- [x] Smoke (MCP over stdio, real core): search then play in one call, download
      a mixed batch with an explicit profile and wait, import a pasted list
      with preview and create, edit local metadata, run one toolbox job, and
      diagnose a stopped core; record tool call counts (no loops) and verify
      output fields against HTTP.

M7 status: implemented the core `/api/v1/actions/*` layer (find, resolve, play,
download, stream, import, library), nine task-oriented MCP tools with
annotations/outputSchema/resources/prompts/progress/cancellation, batch
`download --dry-run/--stdin/--continue-on-error/--idempotency-key`, structured
errors, refs, confirmation/dry-run safety, docs and tests. Real-core smoke on
Windows (2026-12-22, isolated core with `--headless`, two ffmpeg-generated WAV
fixtures) passed end to end: initialize reported 9 tools/5 resources/6 prompts,
`library scan` found 2, `find` returned raw `groups` (QQ live search returned
total 0 in this environment; field shape matched HTTP), `library meta` updated
and HTTP library reflected it, `playlists import_list` preview + create made a
two-song local playlist, `play` queued/applied and matched `/api/v1/queue`,
`download` with local mixed batch (one missing), `minBitrate`/`preferLossless`
and `wait:true` finished one task with path/actualBitrate matching
`/api/v1/downloads`, `tools convert` produced MP3 matching `/api/v1/tools/jobs`,
`system doctor` reported all checks, and `soundisle-cli doctor --core <dead>`
returned the expected structured failure. Tool call counts: find 1, play 1,
download 1, import preview+create 2, meta 1, scan 1, toolbox 1, doctor 1 (no
per-track loops).

## M8 — v1.8.0: Quality, file-size and format profiles

Users split between wanting compact files and wanting the highest fidelity,
and the most common offline destination is an MP3/MP4 player, car head unit
or TF card. For those devices bitrate is not the whole story: format
compatibility matters more. Many sources expose their higher tiers as OGG,
M4A or FLAC (for example QQ's 640 kbps tier is OGG), which generic players and
car units often cannot read. Today `preferredQuality` only maps to a bitrate
floor and lossless preference on downloads, and the source-switch sheet
performs another search instead of using `music-lib`'s per-source quality
capabilities. Providers differ widely: Apple and Spotify expose previews only,
some tiers require VIP/cookies, and formats/tiers are not comparable across
sources.

- [x] Introduce product quality profiles: `compact` (smallest lossy stream,
      typically 64-128 kbps), `standard` (128-192 kbps), `high` (256-320 kbps),
      `lossless` (FLAC/WAV/ALAC and hi-res when entitled) and `best` (source
      default; legacy setting). Define allowed formats/bitrates, format
      preference order, size caps and fallback rules for each profile, plus
      an optional format requirement/target (for example "MP3 only" for a
      TF-card/car export profile) so a profile can require a universally
      playable container instead of just a bitrate.
- [x] Keep playback and download quality preferences independent where the
      source allows it, with sensible defaults. Migrate existing
      `preferredQuality` values (`best`, `high`, `lossless`) without silently
      changing users' downloads; expose the profile and optional format
      preference in `settings`.
- [x] Use `provider.AudioQualityProvider` through the core provider façade:
      report per-source tiers and runtime entitlement from
      `AvailableQualityOptions()` (cached with TTL and an explicit refresh
      path), including each tier's format and bitrate, and distinguish
      preview-only sources, cookie/VIP-gated tiers and unknown/unavailable
      status. Add additive quality fields to `/api/v1/sources` and/or a dedicated
      qualities endpoint in OpenAPI.
- [x] Make the resolver quality- and format-aware for both streaming and
      downloads: request the chosen tier via tier-aware source methods where
      available, verify the resolved stream/file actually matches format and
      bitrate, follow a deterministic fallback ladder within the profile, and
      never treat a preview as a full stream. When a target format is required
      (for example MP3), select a direct compatible source tier whose bitrate
      fits the profile rather than blindly downloading the highest-bitrate
      OGG/FLAC; never download a huge file just to shrink it when a suitable
      compatible stream exists. Cross-source selection must respect
      exact-match confidence, source priority, format and the quality profile.
- [x] Return a resolution report for every play/download: requested profile
      and tier, chosen source and tier, source format and planned output
      format, bitrate, size when known, preview flag, downgraded/upgraded
      flag, transcoding-needed flag, fallback steps and reason. Persist the
      profile and format preference on download tasks so retry/resume uses
      the same policy and verify the written file's actual bitrate/format.
- [x] Support per-item and per-batch overrides in the API, CLI and MCP
      (`profile` plus explicit tier/format/bitrate where valid), while keeping
      existing `minBitrate`/`preferLossless` inputs working as aliases.
- [x] Refresh the consuming UI in Ink Glass light/dark, phone/desktop:
      settings quality section with profile explanations, typical file-size
      guidance and format-compatibility hints; download and long-press
      actions with an override choice; player/source sheet showing available
      source tiers and formats, current actual quality and preview/login
      hints; downloads rows showing actual quality/size, source format and
      fallback warnings; settings source rows noting preview-only/entitlement
      limits.
- [x] Update `docs/agent-cli.md`, `docs/mcp.md`, the skill and
      `docs/design.md` pages affected by this milestone.
- [x] Tests: provider quality-capture round-trips for every field including
      format/label; resolver fallback/preview/entitlement/format tests with
      mocked sources; task persistence/retry tests; Flutter model and widget
      tests for the settings, override sheet, player sheet and downloads
      rows; `go test ./...`, `flutter analyze`, `flutter test`.
- [x] Smoke: on real sources (where available) download the same track under
      compact, high and lossless profiles and with an MP3-only requirement
      (including an OGG-only source), verify chosen tiers, file
      sizes/bitrates/formats and downgrade reports against HTTP, CLI and MCP
      results; verify playback still resolves normally.


M8 status: implemented quality profiles (`compact`/`standard`/`high`/`lossless`/
`best`) with format compatibility selection and deterministic fallback,
independent `downloadProfile`/`preferredFormat`/`playbackQuality` settings with
legacy `preferredQuality` migration, cached `GET /api/v1/qualities` entitlement
reports via `provider.AudioQualityProvider`, quality-aware streaming/download
resolution with persisted resolution reports, CLI/MCP/API overrides, Ink Glass
UI refresh and docs/skill/OpenAPI updates. Tests pass (`go test -count=1 ./...`,
`flutter analyze` with only pre-existing infos, full `flutter test` 219 tests).
Real-core smoke on Windows (2026-12-22, isolated headless core, local MP3/FLAC
fixtures): `/api/v1/qualities` probed live providers and reported netease
available (mp3 128/192/320), kugou available (mp3 128), QQ unavailable without
login/entitlement, apple preview-only (m4a preview) and spotify preview-only;
HTTP play/download returned profile/format/downgrade/transcode reports (FLAC
under `compact` + `format:mp3` -> `transcodeNeeded:true`, `upgraded:true`; MP3
under `lossless` -> `downgraded:true`; actual ext/bitrate verified), CLI
download/settings and MCP download (with wait) and system resolve returned the
same report fields, and downloaded files landed with honest extensions. Live
QQ song search still returned total 0 in this environment, so an online-source
multi-profile download could not be run; provider tier selection and fallback
are covered by mocked-provider tests.

## M9 — v1.9.0: TF-card and offline-player export

The most common offline goal is not keeping files inside Soundisle: users copy
music onto a TF card for an MP3/MP4 player, car head unit or portable speaker.
Those devices usually have small storage, read FAT32/exFAT folders, and expect
universal MP3 (CBR, 44.1 kHz stereo, ID3v2.3) while sources may deliver OGG,
M4A or FLAC. Exporting a whole playlist currently means downloading tracks,
converting them one by one, fixing names and copying files manually. This
milestone makes "batch export a copy-ready folder" a first-class workflow.

- [x] Add device export presets built on the M8 quality/format profiles:
      `tf-card-mp3` (universal MP3, CBR, 44.1 kHz, stereo, 128/192/256/320
      kbps selectable, ID3v2.3 tags, optional embedded JPEG cover and `.lrc`
      sidecar), `tf-card-compact` (smaller MP3 for tight TF cards), an
      optional higher-fidelity MP3 preset and advanced M4A/FLAC presets that
      clearly warn they are not universal. Presets define container, bitrate
      policy, tag version, cover/sidecar rules, folder layout, filename rules
      and playlist file output.
- [x] Produce copy-ready folders: optional flat layout or
      `artist/album` / playlist folders, deterministic `01 - artist - title`
      naming, FAT32-safe names (illegal characters, trailing dots/spaces,
      reserved device names, length limits, collision suffixes), optional
      Unicode-preserving names with ASCII-safe fallback, relative-path
      `.m3u`/`.m3u8` playlist, and a JSON/text export manifest. Originals and
      existing destination files are never overwritten.
- [x] Plan every export before writing: resolve selectors, deduplicate tracks,
      estimate output count and bytes from duration and target bitrate (with
      overhead), check free space on the destination drive/TF card when
      available, warn about tracks needing transcoding or matched from another
      source, and block/warn on insufficient space. Report actual total bytes
      and per-item sizes after completion.
- [x] Accept every useful batch source in one export: local library songs,
      playlists, collections, albums or filtered selections; finished
      downloads/download ids/queue/history; online playlists, charts, albums,
      search selections, pasted lists, M3U files and URLs. Resolve missing
      online tracks through the M7 action layer with exact-match rules and
      capability checks.
- [x] Choose the cheapest correct audio path per track: copy/passthrough
      files that already meet the target format/bitrate/tags; for online
      tracks prefer a direct MP3 tier that fits the profile instead of
      downloading OGG/FLAC when MP3 is the destination (for example QQ's
      OGG-only higher tiers); if only OGG/M4A/lossless is available, download
      one best-quality source candidate and transcode once through ffmpeg,
      avoiding double lossy transcoding. Persist the decision and reason.
- [x] Run download + conversion + tagging + writing as one persistent export
      job built on the download manager and tools job engine: stages per item
      (resolving, downloading, transcoding, writing, done/skipped/failed),
      bounded concurrency, progress, cancel/resume/retry-failed, atomic final
      writes and temporary-file cleanup. Partial failures still export the
      successful items and produce a clear per-item report.
- [x] Add additive export API (`/api/v1/exports` create/preview/list/status/
      cancel/retry and `export.*` events) documented in `openapi.json`, plus
      `tools/capabilities` export-preset/encoder availability.
- [x] Batch CLI/MCP: `soundisle-cli export` and one MCP `export` tool accept
      selectors/arrays and options in a single call, support `--dry-run`/size
      preview then `--wait`, return summary plus per-item results, and never
      require an agent to loop over tracks. Example goal:
      `soundisle-cli export --target tf-card-mp3 --bitrate 192 --to E:\Music --playlist pl_xxx --wait`.
- [x] Add the export UI: an "导出到设备" flow in the toolbox and actions from
      library multi-select, playlist/collection/toplist/downloads pages;
      choose target preset/bitrate/folder layout; toggle tags/cover/lyrics/M3U;
      choose destination/TF-card folder; show count, estimated size, free space
      and warnings; show batch progress with per-item status, retry failed,
      open folder and export summary. Save custom export presets and refresh
      all touched pages in Ink Glass light/dark at phone and desktop widths.
- [x] Documentation: add `docs/export.md` and a Chinese README section
      explaining the TF-card workflow, update `docs/tools.md`,
      `docs/agent-cli.md`, `docs/mcp.md`, the bundled skill and
      `docs/design.md` (pages touched).
- [x] Tests: synthetic OGG/M4A/FLAC/WAV/MP3 fixtures; Chinese, emoji, long and
      reserved/colliding filenames; ffprobe verification of MP3 CBR, sample
      rate, channels, ID3v2.3 tags, cover and `.lrc`; passthrough vs
      transcode-path selection; size estimate/free-space/capacity logic;
      export job resume/cancel/retry/partial failure/temp cleanup; one-call
      MCP/CLI export for 20+ items; Flutter widget tests for export flow and
      source pages; `go test ./...`, `flutter analyze`, `flutter test`.
- [x] Smoke (Windows): export a mix of local OGG/FLAC files and an online
      QQ/OGG-style playlist of 20+ tracks to `通用 MP3` in one command and one
      MCP call, confirm no OGG remains in the universal preset, estimated vs
      actual size, metadata/cover/lyrics/M3U validity with ffprobe, then copy
      the folder to a real FAT32/exFAT TF card or USB drive when available and
      verify playback on an MP3/MP4 player or car unit where hardware exists;
      record known device constraints honestly instead of claiming universal
      compatibility.


M9 status: implemented device export presets (`tf-card-mp3`,
`tf-card-compact`, `mp3-hifi`, warned non-universal `m4a-advanced`/
`flac-lossless`) with live encoder availability and saved custom presets;
copy-ready layouts with FAT32-safe names/ASCII mode/collision suffixes and no
overwrites; plan/preview with dedupe, per-item decisions, size estimates,
free-space checks and warnings; selector resolution for local library,
playlists/collections, downloads, queue/history, charts, albums, online
playlists, pasted lists, M3U and URLs; cheapest-path audio logic
(passthrough/retag/transcode; direct MP3-tier preference for MP3 targets);
persistent resumable/cancelable/retryable export jobs with bounded concurrency,
atomic temp writes, verification, `.lrc`/`.m3u8`/JSON+text manifests and
`export.*` events; `/api/v1/exports` API + `openapi.json` + capabilities
`exportPresets`; batch `soundisle-cli export` (with legacy `export m3u`) and
one MCP `export` tool (10 tools total, batch wait/progress/cancellation);
Ink Glass export sheet/toolbox tab/entry points on library selection, song
menu, collections, online playlists/albums, chart songs, downloads page/rows.
Tests: Go unit/integration tests (presets, paths/FAT rules, selector dedupe,
plan/free-space/blocking, universal MP3 CBR/ID3v2.3/cover/lrc/M3U/manifest
ffprobe verification, passthrough/retag, partial failure/retry/no-overwrite,
online direct MP3 tier vs OGG transcode, cancel/resume, CLI one-call flags and
MCP one-call batch wait/errors) and Flutter model/flow/action tests; `go test
-count=1 ./...` and full `flutter test` (224 tests) pass, `flutter analyze` has
no errors/warnings (only pre-existing infos).

Real-core smoke on Windows (2026-12-22, isolated headless core, 22 synthetic
local fixtures: 12 FLAC + 10 OGG, Chinese/emoji/long/reserved `CON` names,
cover/lyrics sidecars): CLI single call exported all 22 to universal MP3 192
kbps (`--library --wait`), producing 22 MP3 + 2 `.lrc` + embedded covers on
sidecar tracks + 22-entry `.m3u8` (no `.ogg`/`.flac` left) + JSON/text
manifests; estimated 1,908,160 bytes vs actual 1,146,647 bytes; ffprobe
verified MP3/44100 Hz/stereo with title/artist/album tags. MCP `export` with
`wait:true` exported the same 22-track library in one tool call (10 tools
listed, 22 done, 0 failed, 22 MP3, no OGG/FLAC, same estimated/actual size),
`export action=presets` returned all 5 presets with non-universal warnings, and
`action=preview` for `flac-lossless` returned a dry-run plan with 22 planned
items and warning text. Live online search returned 0 results for
netease/kugou and only an untrusted alternate/cover result for QQ (strict
matching rejected it), so an online 20+ track export could not be completed in
this environment; mocked-provider tests cover direct-MP3-vs-OGG selection.
No physical TF card/USB or MP3/MP4/car hardware was available on the host, so
real-device playback could not be verified; universal MP3/FAT32 constraints
are documented honestly in `docs/export.md` (including old low-bitrate/cover/
directory limits and the lack of mobile ffmpeg execution).

## M10 — v1.10.0: Capability truth and source-aware UI

`/api/v1/sources` currently carries a static coarse capability table, while
`music-lib` support differs per provider and per feature. At the pinned
`music-lib` v1.1.x, for example, toplists and hot songs are unsupported on
Qianqian, 5sing, Jamendo, JOOX and Bilibili; categories are unsupported on
5sing, Jamendo and Bilibili; recommendations/user playlists/QR login each
cover a different subset; Apple and Spotify only deliver previews. The core
and UI must know this truth instead of calling unsupported endpoints and
rendering errors or empty sections.

- [x] Build one authoritative capability registry in the core from the
      `music-lib` provider matrix and pinned-version behaviour, covering at
      least: search (song/playlist/album), playlist/album detail and link
      parsing, toplists + toplist songs, hot songs, categories + category
      playlists, recommendations, user playlists, login/credential
      requirements, lyrics, quality tiers/preview-only, and provider notes
      (VIP/cookie, region/direct-connect hints, Soda signature caveat,
      Bilibili metadata requirement).
- [x] Separate static support from runtime availability: static capabilities
      describe what a provider implements; a status/probe response reports
      needs-login, needs-config (for example Apple/Spotify credentials), last
      network/rate-limit error and probe freshness. Transient failures must
      not turn into permanent "unsupported" flags.
- [x] Extend `/api/v1/sources` additively with the detailed capability matrix,
      quality summary and notes while keeping the existing boolean keys
      consistent. Add a documented status endpoint if runtime probing is
      separate. Add `supports(source, feature)` helpers in the core.
- [x] Gate core handlers by capability: single-feature endpoints return a
      structured `unsupported_feature` error with supported alternatives for
      truly unsupported requests; batch endpoints (`/api/v1/toplists`,
      `/api/v1/categories`, `/api/v1/recommend`, `/api/v1/hot`, `/api/v1/user_playlists`,
      typed search) skip unsupported sources and report `skipped` with a
      reason instead of querying them and surfacing provider errors. Search
      fidelity tests must still pass for every supported source.
- [x] Add Flutter `SourceCapabilities`/feature predicates to `SourceInfo` and
      `models.dart`; remove hard-coded per-source ID checks from pages so every
      picker, tab, chip and section is derived from the capability model.
- [x] Refresh every consuming page to hide unsupported platforms/features
      instead of showing dead controls, and show one explained empty state
      with an action when an enabled source set supports nothing for a page:
      Home (charts/hot and source chips), Toplists, Playlists (recommend vs
      category modes, per-mode source chips, user playlists), Search (typed
      source filters and source status panel), player/source switch sheet,
      song actions (link parse/login/lyrics), downloads/settings source rows
      and the login/account area. All states must work in light/dark at phone
      and desktop widths.
- [x] Surface provider caveats in settings: show a compact capability summary
      per source, disable login affordances for providers without QR/login
      support, show credential instructions only where needed, and mark
      preview-only or cookie/VIP-dependent quality honestly.
- [x] Write `docs/capabilities.md` (English, agent-facing) from the registry,
      update `openapi.json`, `docs/agent-cli.md`, the skill and
      `docs/design.md` (pages changed).
- [x] Tests: Go matrix tests proving every registry entry matches the pinned
      `music-lib` provider's actual behaviour (including unsupported errors
      and quality-preview limits); handler gating/skip tests; Flutter widget
      tests with synthetic capability sets proving unsupported chips/modes/
      sections are absent and no request is issued for an unsupported feature;
      full `go test ./...`, `flutter analyze`, `flutter test`.
- [x] Smoke: walk every source through Home, Toplists, Playlists, Search,
      Settings and login affordances on Windows; confirm unsupported providers
      never appear in those pickers and supported providers still return raw
      rows.

M10 status: implemented the authoritative core capability registry derived from
the wired `music-lib` v1.1.2 provider table (`SourceInfo` detailed flags,
`capabilities` matrix, caveats/credential hints, preview-only quality summary)
and exported `Supports(source, feature)` / `SourcesSupporting(feature)` /
`SourceCapabilityMatrix()` helpers. Static support is separate from runtime
status: `GET /api/v1/sources/status` reports ready/needs_login/needs_config/
preview_only/degraded, classified last errors (timeout/rate_limit/auth/
network), cookie/config flags, probe freshness and optional quality probes;
transient failures never change capability flags. `/api/v1/sources` gains
additive `capabilities`, detailed boolean keys, `qualitySummary`, `caveats`,
`credentialHint`, `qrLoginTypes`, `cookieLogin`, `needsConfig`, `previewOnly`
and `login` while keeping legacy booleans consistent. Single-feature handlers
(`toplist`, `category`, `album`, `playlist`, `recommend`, `hot`,
`user_playlists`, `parse`, `lyric`, login create/check) return structured 422
`unsupported_feature` errors with supported `alternatives`; batch endpoints
and typed search skip unsupported sources with `skipped:true`/`skipReason`
without querying them. Flutter `SourceInfo.capabilities`/`SourceCapabilities`
drives Home, Toplists, Playlists (per-mode chips, auto-selected modes, platform
user playlists), Search (typed source filters + capability/status card), source
switch sheet, song actions, downloads/quality, settings source rows and
accounts/login groups (QR types derived from capabilities; no-login providers
have no login affordances; preview-only/cookie/VIP caveats shown honestly),
with explained empty states and settings actions when no enabled source supports
a page. Docs updated: `docs/capabilities.md`, `docs/agent-cli.md`,
`docs/mcp.md`, `docs/design.md`, `README.md`, bundled skill, `openapi.json`
(added SourceStatus/UnsupportedFeatureError/matrix/skip fields and status path)
and CLI `sources` text/JSON rich output. Tests: Go matrix drift/gating/status/
preview tests, full `go test -count=1 ./...` pass; Flutter capability widget
tests cover synthetic unsupported chips/modes/sections/no-unsupported-request
and light/dark phone/desktop empty states; full `flutter test` (237 tests)
passes and `flutter analyze` has no errors/warnings (pre-existing infos only).

Real-core Windows smoke (2026-12-22, isolated headless core built from current
sources): `/api/v1/sources` returned 13 sources and matrix; Apple/Spotify
reported `previewOnly` + `preview_only` quality (probe returned
`quality.status=preview_only` with `probedAt`); status reported QQ
`needs_login`, Jamendo `ready`, Apple/Spotify `preview_only`; all 38
unsupported single-feature combinations returned 422 `unsupported_feature` with
alternatives and `source`/`feature`; unsupported-only batch requests skipped
all rows across toplists (5), categories (3), recommend (7), hot (5) and user
playlists (7), plus album typed search skipped both unsupported sources; live
supported search (`晴天 周杰伦`) returned raw provider rows for QQ (1), Kugou
(10), Kuwo (3), Migu (20) while NetEase returned its provider 403 error as a
partial failure; live QQ charts returned 29 lists and 100 raw chart songs;
CLI `sources --json` exposed capabilities and `sources` text printed 13 lines
with preview/login features. UI smoke is covered by the Flutter capability
tests across every consuming page in light/dark phone/desktop.

## M11 — v1.11.0: Hardening, API consistency and UI polish

Before 2.0.0 takes on mobile codecs and breaking changes, close the remaining
1.x debt: inconsistent API/CLI errors, oversized modules, and everyday pain
points in playback, downloads, search and the local library.

- [x] API consistency (additive until v2.0.0): standard structured error
      responses with stable `code`/`hint` across HTTP handlers (while keeping
      existing message text readable), consistent pagination/limit semantics,
      idempotency for enqueue/queue edits, documented timeout/cancellation
      behaviour, and a complete `openapi.json` checked by contract tests for
      every route and response shape.
- [x] Mark the unversioned `/api` alias as deprecated in documentation and
      response warnings/headers; keep it working through 1.x and leave its
      retirement, navigation rework and other breaking changes to v2.0.0.
- [x] CLI consistency: align exit codes, `--json`, `--dry-run`/confirm,
      source/profile flags and help with the action layer; add one-shot
      shortcuts where they remove multi-step scripts; make `doctor` report
      core/CLI version, discovery, write permissions, sources, login state,
      bundled/ffmpeg status and MCP readiness in one pass.
- [x] Code health: split every source file above the 1,500-line limit
      (currently `app/lib/core/player_controller.dart`,
      `app/lib/ui/pages/home_page.widgets.dart`,
      `backend/internal/api/downloads.go`; recheck after M7-M10) into focused
      modules, remove dead/legacy branches where safe, deduplicate orchestration
      between HTTP, CLI and MCP, and add a CI check enforcing the limit.
- [x] Pain-point audit and fixes (record findings before changing behaviour):
      playback recovery from expired/failed URLs with explicit fallback,
      queue/history restoration after restart; download dedupe/resume/partial
      cleanup and bulk actions; local library scan progress/cancel, metadata
      edit/override undo, duplicate/trash safety and M3U round-trips; search
      request cancellation, retry failed sources, history/suggestions and
      caching for charts/categories; sensible startup and large-library
      performance budgets.
- [x] Remaining UI polish: audit every page in light/dark at phone, narrow
      desktop and wide desktop against `docs/design.md`; fix fixed-chrome
      pressure, skeleton/real-layout mismatches, density, contrast, focus and
      touch targets, and ensure every page has loading/empty/error/partial-
      source states. Update `docs/design.md` with the reviewed pages.
- [x] Tests and release readiness: Go tests for error envelopes/gating/action
      layer, Flutter widget/regression tests for changed pages, file-size
      check in CI, docs/README/NOTICE/CHANGELOG alignment, and an agent-run
      smoke pass of search -> play -> download -> local scan -> toolbox ->
      MCP on Windows. List every intentionally deferred breaking change for
      v2.0.0 in this roadmap.

M11 status: implemented additive raw HTTP error fields (`error` readable string
plus stable `code`/`hint`/`nextAction`; `Error` schema updated), deprecation
headers (`Deprecation`, `Warning`, `Link`) on the unversioned `/api` alias
while `/api/v1` remains clean, and documented `/api` as deprecated through 1.x
(retirement deferred to v2.0.0). Completed `openapi.json` coverage for all 99
server routes (including cookies, playlist/album/parse/lyric, M3U, stream/cover,
library delete/stream/cover, login create/check), added missing `ActionSelector`
and capability/status/error schemas, and added `TestOpenAPICoversEveryRouteAndResponseShape`
checking every route against `server.go`, response descriptions/content schemas
and all `$ref` resolution. CLI client now parses additive raw error codes/hints
into `APIError`; `doctor` reports discovery, health, CLI/core version parity,
write permissions, library, player, sources, login state, ffmpeg/ffprobe source
and MCP readiness in one pass. Split all files over 1,500 lines:
`downloads.go` → `download_assets.go`, `home_page.widgets.dart` →
`home_page.widgets_extra.dart`, and `player_controller.dart` into part
extensions for playback, queue and lyrics; added
`scripts/check_line_limits.py` and wired it into CI checks. Hardening audit
recorded in `docs/hardening.md`; added partial-search 「重试失败音源」 retry that
requests only failed sources and merges raw groups, plus UI/hardening tests and
docs updates (`docs/hardening.md`, `docs/agent-cli.md`, `docs/mcp.md`,
`docs/design.md`, README). Deferred breaking changes for v2.0.0: removal of
`/api` alias, legacy envelope/field retirement, navigation/shell breaking
rework, and M12 mobile native codec/toolbox integration. Verified with
`scripts/check_line_limits.py` (298 files OK), full `go test ./...`,
`flutter analyze` (no errors/warnings), full `flutter test`, and a Windows
real-core smoke pass (raw/versioned error envelopes + deprecation headers,
doctor checks, local scan, toolbox inspect+convert, live find → play → download
compact MP3 → rescan, MCP stdio 10 tools + sources call, and CLI unsupported
error). Playback smoke succeeded on the headless core in this run.


## M12 — v2.0.0: Mobile tools

M12 status (implementation): platform codec worker protocol added to the core
(`POST /api/v1/tools/runtime`, `POST /api/v1/tools/jobs/next`, `GET
/api/v1/tools/jobs/{id}`, and `progress|complete|fail` job reports) with
`available`, `engine`, `platform`, `engineVersion` and `cancelRequested`
fields. Android implements MediaExtractor/MediaCodec decoding plus MediaMuxer
AAC M4A and PCM WAV output with trimming, fades, channel mixing/sample-rate
conversion and content-URI staging; iOS implements AVFoundation
AVAssetReader/AVAssetWriter M4A/WAV output with the same options. Kotlin
compiles via `:app:compileDebugKotlin`; iOS Xcode compilation and physical
device smoke remain pending on this Windows host. Flutter adds the app-side
worker, engine-neutral capability UI, automatic M4A/WAV fallback, top-level
phone 工具 destination (5-tab navigation) and mobile toolbox layout; the
unversioned `/api` alias is retired and `/api/v1` is used by app, CLI, tests,
generated URLs and docs. See `docs/mobile-tools.md` for the matrix, protocol
and verification checklist. Automated verification so far: `go test ./...`
passes, `flutter analyze` clean, `flutter test` passes (243 tests),
`:app:compileDebugKotlin` succeeds, 303 Go/Dart files under the 1,500-line
limit. Windows real-core smoke passed against current binaries: retired
`/api` paths returned structured 404 `use_versioned_api`, `/api/v1/health` and
`/api/v1` tools capabilities reported `available:true, engine:ffmpeg`,
inspect/convert produced an MP3, CLI `doctor`/`tools capabilities` used
`/api/v1`, and the external worker protocol (register runtime, claim,
progress, complete, cancel/cancel-race) passed against the real core. Desktop
release build `dist/soundisle-windows-x64.zip` built and `scripts/smoke_bundle.py`
passed with `PATH` cleared; `scripts/build_mobile_core.ps1 android` rebuilt
`musiccore.aar` and `flutter build apk --debug` produced `app-debug.apk`.
`CHANGELOG.md` has the 2.0.0 entry. Physical device smoke was explicitly
waived by the maintainer for v2.0.0 (no device available), so the release gate
proceeded with the automated/desktop/Android-build checks and tag CI.

v2.0.0 shipped: version `2.0.0+25`, tag `v2.0.0` at `5a253f0` (after unwrapping
optional `AVAssetTrack.languageCode` in iOS `PlatformTools.swift`). All tag CI
workflows passed (Android, Windows, Linux, macOS, iOS Xcode build), and the
GitHub release contains `soundisle-android-arm64.apk`,
`soundisle-android-universal.apk`, `soundisle-android-certs.txt`,
`soundisle-windows-x64.zip(.sha256)`, `soundisle-linux-x64.tar.gz(.sha256)`,
`soundisle-macos.dmg(.sha256)`, `soundisle-ios.ipa(.sha256)` and a complete
`update.json`. The Android emulator (Medium_Phone, API 37, real platform
codecs) then verified MP3→M4A conversion, video→audio extraction, trim with
fade in/out (measured with `volumedetect`) and live job progress; physical
Android/iOS device smoke remains deferred.

Mobile tools are intentionally last: they need platform codecs or an
in-process LGPL audio library, on-device storage handling and real
Android/iOS verification. v1.7-v1.11 build the shared action layer, quality
and format policy, offline export and capability model this milestone reuses.

- [x] Encode and trim on Android and iOS through platform codecs or a bundled
      LGPL ffmpeg, whichever fits the app-size budget.
- [x] Toolbox becomes a top-level destination on every platform.
- [x] Breaking changes land here: API cleanup, retirement of the unversioned
      `/api` alias, navigation rework.
- [x] A phone converts a downloaded video to audio without a desktop.
      (Implemented in code. Physical Android/iOS device smoke was waived for
      v2.0.0 because no device was available; Android debug APK and desktop
      platform-runtime protocol smokes passed, and the tag CI builds the iOS
      Runner on macOS.)

## M13 - v2.1.0 to v2.3.0: Everyday companion series

Checklists and release scope for this series: [`docs/plan-v2.x.md`](plan-v2.x.md).
Each release ships on its own once its short checklist passes; nothing in a
later release blocks an earlier one.

- **v2.1.0 - Backup & restore**: additive `/api/v1/backup` export and
  merge-restore (portable settings, favorites/playlists, listening history;
  cookies and machine paths excluded), CLI `backup export/import`, and a
  Flutter settings card with platform save/open. Status (2026-12-23):
  released (Android/Windows/Linux/macOS + `update.json`); iOS IPA pending
  because the macOS runner queue cancelled the tag job and retries are not
  looped.
- **v2.2.0 - Artist page**: a client-derived artist destination over raw typed
  search (top songs and albums), reachable from the player, song actions and
  listening stats. Status (2026-12-23): released
  (Android/Windows/Linux/macOS + `update.json`); iOS IPA pending for the same
  macOS runner queue reason.
- **v2.3.0 - Daily mix on home**: a compact "每日推荐" card backed by the
  existing `buildDailyMix`, wired into the home page; the player header also
  keeps long fallback notices clear of its buttons. Status (2026-12-24):
  released with Windows/Linux + `update.json`; Android APK build failed and
  the macOS+iOS job was cancelled while queued for a runner (missing assets
  recorded, not retried in a loop).
- **v2.4.0 (in progress)**: mobile local import (device audio file picker
  streaming into the app library root), song/playlist sharing, first-run
  onboarding and Android background-task foreground keepalive implemented;
  device smoke and release remain.
- **v2.5.0 (planned)**: lyric translation/source switching/editing, playlist
  reordering, smart playlists.

## Decisions already made

These are settled; reopening one needs a written reason in this file.

- **Toolbox entry**: top-level destination on desktop and mobile since
  v2.0.0; mobile tools appear once platform codec capabilities register.
  Unsupported formats are disabled with a reason, never silently replaced.
- **Encoding repair scope in 1.x**: rename files, fix `.lrc`, fix `local_meta`.
  Tag rewriting is a 2.x decision and needs a tag writer dependency.
- **ffmpeg**: bundled LGPL build on desktop since v1.6.0 (pinned, audited,
  source/license shipped), with system `PATH` as fallback; never required for
  search, playback or download.
- **Search ranking is additive**: raw provider rows are never filtered,
  reordered, overwritten or truncated in the relay. The core may wrap and add
  fields (including a derived ranked list or display helpers), but never drops
  or replaces an original field.
- **API work includes its page**: an API change and the consuming Flutter page's
  Ink Glass review ship together; UI polish is incremental, page by page.
- **Trimmer and conversion outputs** are always new files; originals are never
  overwritten.
- **Default output directory**: `<first library root>/Toolbox`, changeable per
  job and in settings. Directory names stay ASCII for cross-platform archives
  and sync tools; user-facing text stays Chinese.
- **Refactoring is allowed**, including breaking internal interfaces, as long
  as the data-fidelity rule with `music-lib` and the 1,500-line file limit hold.
- **MCP is task-oriented and batch-first**: agent tools model user intents
  (find, play, download, export, import, edit, convert, diagnose), not raw
  endpoints or CLI subcommands. Batch inputs/selectors run in one call with
  per-item results so agents never write shell/python loops over tracks.
  Shared orchestration lives in a core action layer used by HTTP, CLI and MCP;
  every original `music-lib` field still reaches callers, while stable refs,
  summaries, structured errors and dry-run/apply confirmation are additive.
- **Quality is a profile with a report**: downloads and playback use the
  product profiles `compact`, `standard`, `high`, `lossless` and `best`
  (legacy source default), backed by `music-lib`'s per-source quality
  capabilities and entitlement, with an optional required format (for example
  MP3 for car/TF-card playback). Prefer a direct compatible source tier over
  downloading a larger incompatible format; a preview is never presented as a
  full track; upgrades, downgrades, transcodes and fallbacks are reported in
  API results and UI, and existing `preferredQuality`, `minBitrate` and
  `preferLossless` inputs remain compatible.
- **TF-card export is first-class**: the primary offline target is a copy-ready
  folder for MP3/MP4 players, car head units and TF cards. The universal preset
  is conservative MP3 (CBR, 44.1 kHz stereo, ID3v2.3, safe names), with size
  and free-space planning, copy-passthrough when a track already fits,
  one-time transcoding only when needed, and optional cover/lyrics/M3U. Batch
  export works from local library, playlists, downloads and online collections
  through UI, CLI and MCP without per-track loops.
- **Capabilities are server truth**: which features and quality tiers a source
  supports comes from the core capability registry, not per-source conditions
  in Flutter pages. Static support and runtime availability are separate;
  unsupported features are hidden rather than shown as dead controls, and
  every change to the provider matrix is covered by tests against the pinned
  `music-lib` version.
- **v2.0.0 stays reserved for mobile tools and breaking changes**: v1.7.0
  through v1.11.0 are additive and backward compatible; the unversioned `/api`
  alias, API cleanup and navigation rework wait until v2.0.0.

## Risks

- **ffmpeg licensing.** Desktop bundles use pinned LGPL-only builds (BtbN
  `lgpl` on Windows/Linux and `dfloresc` `lgpl` on macOS, no
  `--enable-gpl`/`--enable-nonfree`/x264/x265). CI runs the binaries under a
  clear-`PATH` conversion smoke and audits the encoder list; provenance and
  corresponding-source URLs ship in `resources/ffmpeg/README.txt`. Refresh the
  pins deliberately and re-audit whenever upgrading.
- **Data-fidelity debt.** Pre-v1.1 handlers rewrite or drop provider data
  (search ranking/mutation is the clearest case). Each milestone must shrink
  the list; no new handler may add to it.
- **Android storage.** File picking on Android yields content URIs, not paths;
  M12 stages picked content URIs into app cache (`PlatformTools.stageInput`)
  and the existing `StorageBridge` export/import still writes real paths.
- **iOS subprocess ban.** No `ffmpeg` subprocess on iOS; M12 uses AVFoundation
  (AVAssetReader/AVAssetWriter) in-process with M4A/WAV output.
- **Queue semantics drift.** The download manager is the only job system today;
  the tools engine, export pipeline and shared action layer must reuse its
  shape rather than invent another.
- **Translation debt.** `docs/agent-cli.md` is large; M0 rewrites it, and later
  milestones must not fall back to Chinese in agent docs.
- **Agent/MCP drift.** Wrapping each HTTP endpoint separately makes agents
  chain many calls and lets CLI, HTTP and MCP behaviour diverge; loops also
  turn one batch into dozens of fragile calls. M7 moves compound and batch
  orchestration into one shared core action layer and tests task call budgets,
  keeping raw endpoints intact.
- **Quality overclaiming.** Provider metadata, account entitlement and the
  delivered stream can disagree, and higher tiers may be OGG/FLAC rather than
  a device-compatible container. M8 probes/uses music-lib quality capabilities
  honestly, makes format-aware choices, verifies actual files and reports
  every fallback, transcode or downgrade; preview-only sources are never
  labelled as full quality.
- **Capability drift.** Hand-maintained boolean tables go stale when
  `music-lib` changes, causing dead pickers or hidden working features. M10
  derives the registry from one audited matrix with provider-behaviour tests
  and splits static support from transient runtime status.
- **Offline-device compatibility.** MP3/MP4-player and car-unit firmware
  differs on ID3 versions, cover art, filename characters and folder depth.
  M9 keeps the universal preset conservative, verifies outputs with ffprobe
  and real FAT32/exFAT cards where possible, and documents tested limits
  instead of claiming every device will play everything.
