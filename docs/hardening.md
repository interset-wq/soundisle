# Hardening, API consistency and release readiness (v1.11.0)

This document records the M11 audit before changing behavior and the resulting
1.x hardening changes. It is agent-facing documentation; breaking changes stay
deferred to v2.0.0.

## Audit findings (before M11 changes)

| Area | Finding | Action |
| --- | --- | --- |
| Raw HTTP errors | `/api/v1/*` errors returned only `{ "error": "text" }`; clients had no stable code/hint even though `/api/v1/actions/*` already returned structured errors. | Add additive `code`, `hint` and `nextAction` to every raw error envelope while keeping the readable `error` string unchanged. |
| Unversioned alias | `/api` worked like `/api/v1` with no deprecation signal. | Add `Deprecation`, `Warning` and `Link` response headers on `/api/v1/*`; document `/api/v1` as the stable surface; keep `/api` through 1.x. |
| OpenAPI coverage | `openapi.json` missed 15 server routes (`cookies`, `playlist`, `album`, `parse`, `lyric`, M3U, stream/cover, local library delete/stream, login) and referenced an undeclared `ActionSelector` schema; tests checked only a subset. | Document every route, declare missing schemas, update `Error`/`SourceInfo`/`SourceStatus`/`UnsupportedFeatureError`, and add a contract test that walks every `mux.HandleFunc` route, validates response descriptions/content schemas and resolves every `$ref`. |
| CLI error parity | CLI converted structured action errors but treated raw HTTP errors as plain strings. | Parse additive top-level error fields into `APIError` (`code`/`hint`/`nextAction`) while keeping `Error()` as the readable message. |
| `doctor` | Reported discovery, health, write dirs, library, player, sources and cookies, but not core/CLI version parity, ffmpeg/bundled tool status or MCP readiness. | Add `version`, `ffmpeg` and `mcp` checks in one pass; keep warnings non-fatal. |
| Code health | Three source files exceeded the 1,500-line rule: `player_controller.dart`, `home_page.widgets.dart`, `downloads.go`. | Split into focused part/package files and add `scripts/check_line_limits.py` to CI. |
| Search partial failures | A failed source group could only be recovered by re-running the whole search. | Add 「重试失败音源」 on partial results, querying only failed sources and merging raw groups back without dropping successful rows. |
| Playback/download/library | Existing M7-M9 work already provides queue snapshots, download resume/partial metadata, library scan/meta/duplicates/trash and action-layer fallback; gaps found were not data-loss issues. | Keep behavior; list intentional v2 breaking work below. |

## Implemented in v1.11.0

### Raw HTTP error envelope

All raw handlers using `writeError` now return:

```json
{
  "error": "source and id are required",
  "code": "invalid_arguments",
  "hint": "Check the required parameters and their formats.",
  "nextAction": "fix_request"
}
```

The original `error` string remains exactly the human-readable message, so
existing app/CLI/script clients keep working. Stable codes cover
`invalid_arguments`, `unauthorized`, `forbidden`, `not_found`,
`method_not_allowed`, `conflict`, `unsupported_feature`, `invalid_request`,
`rate_limited`, `upstream_error`, `service_unavailable`, `insufficient_space`,
`internal_error`, `request_failed`. `unsupported_feature` keeps the nested
`error` object with `alternatives`, `source` and `feature`.

### Unversioned `/api` alias retired in v2.0.0

During 1.x, `/api/*` returned `Deprecation: true`, a `Warning` and a `Link`
header while still behaving like `/api/v1/*`. In v2.0.0 that alias is
retired: `/api/v1` is the only API prefix, and requests under `/api` return
HTTP 404 with `code: not_found`, `nextAction: use_versioned_api` and a hint.
There are no deprecation headers anymore. All bundled app/CLI/HTTP routes and
generated stream/cover URLs use `/api/v1`.

### CLI and `doctor`

- `soundisle-cli` parses the additive raw error fields into `APIError` while
  preserving message text.
- `soundisle-cli doctor` reports cli/core version parity (`version`),
  `ffmpeg`/ffprobe availability with bundled/system source, tool details and
  `mcp` readiness (`N tools, embedded skill/resources ready`) alongside the
  existing checks. Only `fail` checks make it exit non-zero.
- `sources` text/JSON keeps rich capabilities from M10.

### OpenAPI and contract tests

- Every route registered in `server.go` is present under `/api/v1` in
  `openapi.json` with at least one described response and schema.
- `ActionSelector`, `SourceCapabilityMatrix`, `SourceStatus` and
  `UnsupportedFeatureError` are declared; every `$ref` resolves.
- `TestOpenAPICoversEveryRouteAndResponseShape` parses the routes from
  `server.go` and enforces coverage/response shape/reference resolution.

### Source file size and modularity

- `backend/internal/api/downloads.go` → `download_assets.go` (asset/transfer
  helpers).
- `app/lib/ui/pages/home_page.widgets.dart` → `home_page.widgets_extra.dart`.
- `app/lib/core/player_controller.dart` → `player_controller.playback.dart`,
  `player_controller.queue.dart`, `player_controller.lyrics.dart` via
  same-library parts/extensions.
- `scripts/check_line_limits.py` checks every Go/Dart file under `backend/`,
  `app/lib/` and `app/test/` against the 1,500-line limit; CI runs it before Go
  tests.

### Search recovery

When one source fails in a multi-source search, results still show the raw
successful groups and a 「重试失败音源」 action. Retrying requests only the
failed source ids, replaces their groups with the retry response and keeps the
other raw provider rows unchanged.

## Intentionally deferred to v2.0.0

These breaking changes were deferred to v2.0.0; the unversioned alias and
platform codec/toolbox integration landed in M12 (see `docs/mobile-tools.md`):

- Reworking navigation/shell structure and retiring legacy theme/UI shims.
- Retiring legacy compatibility fields and error string-only envelopes.
- Any change that narrows `music-lib` raw provider fields, row order/count or
  additive capability/error contracts.

## v2.0.0 (M12) hardening follow-up

- Retired the unversioned `/api` alias entirely; `/api/v1` is the only prefix
  and old paths get a structured 404 (`next_action: use_versioned_api`).
- Added the platform codec worker protocol (`/api/v1/tools/runtime`,
  `/api/v1/tools/jobs/next`, job read/progress/complete/fail) and capability
  fields (`available`, `engine`, `platform`, `engineVersion`,
  `cancelRequested`) while keeping all raw provider data untouched.
- Mobile toolbox verification is implementation-level on this Windows host;
  see `docs/mobile-tools.md` for remaining Android/iOS device checks.
- Windows real-core smoke passed after the cutover: `/api/health` returned
  structured 404 `use_versioned_api`; `/api/v1/health` and
  `/api/v1/tools/capabilities` (`available:true, engine:ffmpeg`),
  inspect/convert and CLI `doctor`/`tools capabilities` all succeeded over
  `/api/v1`.
- `scripts/smoke_bundle.py` was updated to `/api/v1`; the Windows release
  bundle built with `scripts/build_windows.ps1` passes the cleared-`PATH`
  smoke. A full Android debug APK also builds after rebuilding
  `musiccore.aar`.
- The running-job cancel endpoint now returns the job snapshot (with
  `cancelRequested` for platform worker jobs) instead of an empty object;
  covered by the model test and a real-core external worker smoke.

## Verification

- `python3 scripts/check_line_limits.py` — 298 Go/Dart files under the limit.
- `go test ./...` — all backend packages pass, including raw error envelope,
  deprecation header, CLI client parsing and OpenAPI contract tests.
- `flutter analyze --no-fatal-infos` and full `flutter test` pass.
- Windows real-core smoke (2026-12-22, isolated headless core + CLI built from
  current sources): raw `/api/v1/playlist` returned HTTP 400 with
  `error`/`code`/`hint`/`nextAction` and deprecation headers while
  `/api/v1/playlist` had no deprecation header; `doctor --json` passed
  version/health/sources/ffmpeg/mcp checks with expected warnings for
  data-dir/player/cookies; local scan saw the seeded WAV; toolbox capabilities,
  inspect and convert produced an MP3; action `find` returned a resolved Kugou
  song, `play` queued/replaced it (HTTP 200), `download` with compact/MP3
  finished a 128 kbps MP3 and a rescan saw 2 local songs; MCP stdio returned
  10 tools and `system sources` succeeded; CLI `discover toplist --source
  qianqian` exited non-zero with the readable unsupported message.
