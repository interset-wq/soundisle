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

- Built-in tools (audio format conversion, filename/tag encoding repair,
  trimmer, video→audio): requirements in [`docs/tools.md`](docs/tools.md).
  Start with a standalone toolbox page plus a shared media job engine; library
  batch actions and CLI/MCP reuse the same engine later.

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

SemVer (`vMAJOR.MINOR.PATCH`), tagged on `main`. Stable releases only — never
publish prerelease/RC/alpha/beta/preview builds.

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
