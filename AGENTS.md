# AGENTS.md

Guide for coding agents. Keep in sync with `README.md`, `docs/`, and build
scripts when behavior or commands change.

## Product

Soundisle (声屿) is an agent-friendly, local-first music player and aggregation
platform built on [music-lib](https://github.com/guohuiyuan/music-lib).
Flutter provides the UI; an embedded Go core exposes a loopback HTTP/JSON API.
The desktop app also ships a CLI, an MCP server, and an installable agent skill.

Goals:

1. **Agent-friendly** — CLI/MCP/skill/HTTP surfaces stay stable and self-describing.
2. **Local-first** — the local library is the primary asset; online sources are
   search/acquisition channels, not long-term storage.
3. **Aggregation** — search and playback span multiple providers via `music-lib`.

## Roadmap

[`docs/roadmap.md`](docs/roadmap.md) is the plan of record: release train,
version numbers, per-milestone scope. Requirements for the current feature are
in [`docs/tools.md`](docs/tools.md) — a toolbox page plus a shared media job
engine, with library batch actions and CLI/MCP reusing the same engine.

## Documentation language

Agent-facing documents are written in English: `AGENTS.md`, `docs/`, build and
script comments. User-facing text stays Chinese: `README.md`, release notes,
in-app strings, and the skill text that quotes what a user would say.

## Data fidelity with `music-lib`

`music-lib` is the source of truth for provider data. The core is a relay, not
a filter:

- Every provider field must survive to the HTTP API, CLI, MCP tools, and
  Flutter models. Add fields, never subtract.
- Unknown or provider-specific data passes through as-is (maps/JSON), so new
  upstream fields need no core change.
- If a struct must be narrowed, keep and expose the raw payload alongside it,
  and document the omission.
- Client models mirror the API without trimming it.

## UI quality

- Polish is required, not optional: real spacing, typography, motion, and
  empty/loading/error states on every screen, for both mobile and desktop.
  "Ugly but working" is unfinished.
- Compose Flutter's built-in widgets (Material 3 / Cupertino, `Scaffold`,
  `NavigationBar`/`NavigationRail`, `ListView`, `SliverAppBar`, dialogs,
  sheets, …). When a built-in widget is close, restyle or wrap it — never
  hand-roll bespoke replacements.

## Code size

No Go or Dart file may exceed 1,500 lines. Split into focused modules before
reaching the limit; prefer many small files.

## Dependencies and tooling

- Adding a dependency is allowed when it replaces work we would otherwise
  hand-roll. Prefer small, maintained, permissively licensed libraries.
- Vendoring or forking is allowed; the maintainer creates the fork. Record the
  fork URL and the reason in the commit message and in `NOTICE`.
- `gh` CLI commands need the maintainer's explicit approval. Once approved, use
  it sparingly — at most 10 calls per minute — so the account stays clear of
  rate limiting and abuse detection. CI may call `gh`; an agent working in the
  repo may not, without approval.

## Refactoring

Refactoring and breaking internal changes are allowed — the codebase has not
consistently followed these rules yet, so fixing that is part of the work. Two
things survive any refactor: the data-fidelity rule with `music-lib`, and the
1,500-line file limit.

## Git conventions

Every change goes through a branch; never commit directly to `main`, including
documentation-only edits. `main` only receives merges. Working branches stay
local — never push them.

1. `git checkout -b <type>/<short-slug>` from up-to-date `main` (`type` =
   Conventional Commit type: feat, fix, docs, chore, refactor…).
2. Make the change, format Go and Dart, stage only task-related files.
3. Commit: `<type>: <english summary>`.
4. Repeat step 2 and 3.
5. `git checkout main && git merge --no-ff <branch>`.
6. `git push origin main`.
7. `git branch -d <branch>`

You can commit and push without the user's approval.

## Releases

One version lives in `app/pubspec.yaml` as `X.Y.Z+N`: SemVer plus a build
number that only ever increases and doubles as the Android `versionCode`. The
Go core reports the same `X.Y.Z`, and a test fails when the two drift.

Tags are `vX.Y.Z`. No build suffix, no `-preview`, no per-platform variants —
a suffix makes a stable release look like a prerelease to every SemVer parser.

Releases are gated by checklists, not calendars: a version ships when its
milestone checklist in [`docs/roadmap.md`](docs/roadmap.md) is fully checked and
the release gate passes. Stable releases only; testing builds are CI artifacts
and never create a release, and publishing happens on tag push only. Security or
data-loss fixes may ship early as a `Z` bump.

Before any release, check whether [music-lib](https://github.com/guohuiyuan/music-lib)
has published a new version. If it has, update the dependency immediately as
part of the release.

| Platform | Assets |
| --- | --- |
| Android | `arm64-v8a` build + universal APK |
| iOS | IPA / unsigned build |
| Windows | Windows 10/11 build |
| Linux | builds for Ubuntu 24.04 and 26.04 |
| macOS | macOS build |

### Asset naming

Every release asset is named `soundisle-<os>[-<arch>][-<version>].<ext>` — the
OS prefix always follows the `soundisle-` prefix. Examples:

| Platform | Name |
| --- | --- |
| Android | `soundisle-android-arm64.apk`, `soundisle-android-universal.apk` |
| iOS | `soundisle-ios.ipa` |
| Windows | `soundisle-windows-x64.zip` |
| Linux | `soundisle-linux-x64.tar.gz` |
| macOS | `soundisle-macos.dmg` |

Checksums and metadata files keep the same base name, e.g.
`soundisle-windows-x64.zip.sha256`.
