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

## Autonomy

The user delegates implementation decisions and does not review work in
progress: decide, verify, and report at the end. Escalate only for destructive
or irreversible actions outside the normal workflow (force push, history
rewrite, deleting user data or unrelated work).

## Git conventions

Code changes go through a branch; never commit code directly to `main`
(documentation-only edits may). Working branches stay local — never push them.

1. `git checkout -b <type>/<short-slug>` from up-to-date `main` (`type` =
   Conventional Commit type: feat, fix, docs, chore, refactor…).
2. Make the change, format Go and Dart, stage only task-related files.
3. Commit: `<type>: <english summary>`.
4. `git checkout main && git merge --no-ff <branch>`.
5. `git push origin main`.
6. `git branch -d <branch>` (local only).

Commit, push, merge, and branch deletion are pre-authorized; no per-step
approval needed.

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
