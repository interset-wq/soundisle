# AGENTS.md

Guide for coding agents. Keep `README.md`, `docs/`, and build scripts in sync
when behavior or commands change.

## Product

Soundisle (声屿) is an agent-friendly, local-first music player and aggregation
platform built on [music-lib](https://github.com/guohuiyuan/music-lib). Flutter
provides the UI; an embedded Go core exposes a loopback HTTP/JSON API; the
desktop app also ships a CLI, an MCP server, and an agent skill.

- **Agent-friendly** — CLI/MCP/skill/HTTP surfaces stay stable and self-describing.
- **Local-first** — the library is the primary asset; online sources are search
  and acquisition channels.
- **Aggregation** — search and playback span providers via `music-lib`.

Plan of record: [`docs/roadmap.md`](docs/roadmap.md).

## Data fidelity with `music-lib`

`music-lib` is the source of truth for provider data; the core relays, never
filters or discards fields. It may add fields or wrap responses to serve
product needs, as long as every original field survives unchanged.

- Every provider field reaches the HTTP API, CLI, MCP tools, and Flutter
  models. Add fields, never subtract or overwrite.
- Unknown or provider-specific data passes through as JSON.
- If a struct must narrow, expose the raw payload alongside it and document
  the omission.
- Client models mirror the API untrimmed.
- Raw provider collections (search groups, charts, details) are relayed in the
  provider's order and count; ranking, dedupe, text cleanup and display flags
  are additive or client-derived and never overwrite the raw rows.

## UI quality

Polish is required on every screen, mobile and desktop: spacing, typography,
motion, and empty/loading/error states. "Ugly but working" is unfinished.
Compose Flutter's built-in widgets (Material 3 / Cupertino, `Scaffold`,
`NavigationBar`/`NavigationRail`, `SliverAppBar`, dialogs, sheets); restyle or
wrap one when it is close — never hand-roll a replacement.

UI refresh work is progressive, page by page. Changing an API includes reviewing
the page that consumes it and bringing that page onto the current Ink Glass
system in the same change.

## Code size

No Go or Dart file exceeds 1,500 lines. Split into focused modules before the
limit.

## Docs language

Agent-facing docs and comments are English (`AGENTS.md`, `docs/`, scripts).
User-facing text is Chinese (`README.md`, release notes, in-app strings, skill
text quoting users).

## Dependencies and tooling

- Adding a dependency is fine when it replaces hand-rolled work; prefer small,
  maintained, permissively licensed ones.
- Vendoring or forking is allowed — the maintainer creates the fork. Record the
  fork URL and reason in the commit message and `NOTICE`.
- Forbit use `gh` wiithout approval; keep manual invocations under 10
  calls per minute.
- Use the `personal_github` MCP sparingly: only for targeted GitHub data that
  local git or public web sources cannot provide. Batch reads, avoid parallel
  bursts, polling or bulk pagination, and spread calls out so GitHub rate
  limits and account risk controls are never triggered. 

## Refactoring

Refactoring and breaking internal changes are allowed; the codebase has not
consistently followed these rules yet. The `music-lib` fidelity rule and the
1,500-line limit always hold.

## Git workflow

Commit and push directly to `main` (docs included); do not create working
branches. If a branch already exists, merge it into `main` and delete it.

1. Pull `main` up to date before starting.
2. Change, format Go and Dart, stage only task files.
3. Commit `<type>: <english summary>`; repeat 2–3 as needed.
4. `git push origin main`.

Commit and push without asking.

## Releases

One version lives in `app/pubspec.yaml` (`X.Y.Z+N`: SemVer plus a monotonic
build number that doubles as the Android `versionCode`). The Go core reports
the same `X.Y.Z`, and a test enforces the parity.

Tags are `vX.Y.Z` — no suffixes, no previews, no per-platform variants. A
release ships when the milestone checklist and release gate in
[`docs/roadmap.md`](docs/roadmap.md) pass, not on a date. Only tag pushes
publish; CI builds never create a release. Security or data-loss fixes may
ship early as a `Z` bump.

Before any release, bump [music-lib](https://github.com/guohuiyuan/music-lib) if
upstream published a new version.

Ship at most one release per day. Do not retry a failed or cancelled CI run in
a loop: record the missing asset honestly in the plan and fix it in a later
release window.

The agent owns the release gate end to end: it checks upstream `music-lib`,
runs the automated tests and the platform smoke checks it can perform, and
drives `scripts/release.sh` and the tag-push CI release. There is no separate
human sign-off gate.

| Platform | Assets |
| --- | --- |
| Android | `soundisle-android-arm64.apk`, `soundisle-android-universal.apk` |
| iOS | `soundisle-ios.ipa` |
| Windows | `soundisle-windows-x64.zip` |
| Linux | `soundisle-linux-x64.tar.gz` (Ubuntu 24.04 and 26.04) |
| macOS | `soundisle-macos.dmg` |

Asset names are `soundisle-<os>[-<arch>][-<version>].<ext>`; checksums and
metadata keep the same base name, e.g. `soundisle-windows-x64.zip.sha256`.
