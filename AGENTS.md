# AGENTS.md

Project guide for coding agents. Keep this file in sync with `README.md`,
`docs/`, and build scripts when behavior or commands change.

## Product

Soundisle (声屿) is an agent-friendly, local-first music player and music
aggregation platform built on [music-lib](https://github.com/guohuiyuan/music-lib).
Flutter provides the UI; an embedded Go core exposes a loopback HTTP/JSON API.
The desktop app also ships a CLI, an MCP server, and an installable agent skill.

Three goals drive most decisions:

1. Agent-friendly: CLI/MCP/skill/HTTP surfaces stay stable and self-describing.
2. Local-first: the user's local library is the primary asset; online sources
   are search and acquisition channels, not long-term storage.
3. Aggregation: search and playback span multiple providers via `music-lib`.

## Data fidelity with `music-lib`

`music-lib` is the source of truth for provider data. The Go core is a relay, not
a filter: never drop, rename away, or ignore a field that `music-lib` returns.

- Every field returned by a provider (song, artist, album, playlist, lyric,
  search result, stream/quality info, extra metadata maps) must survive the trip
  to the HTTP API, CLI, MCP tools, and Flutter models. Add fields, do not
  subtract them.
- Unknown or provider-specific data goes through as-is (passthrough maps/JSON)
  instead of being modeled away, so a new upstream field needs no core change to
  reach the client.
- When a struct must be narrowed, keep the raw payload alongside it and expose
  it; document any deliberate omission and its reason.
- Client models mirror the API rather than trimming it, so the UI and agents can
  use whatever the provider supplied.


## UI quality

The app must look and feel polished, not merely functional. Every screen ships
with real spacing, typography, motion, empty/loading/error states, and works on
both mobile and desktop layouts. Treat "ugly but working" as unfinished work.

Built-in Flutter UI comes first: every surface is built by composing and
adapting Flutter's own widgets (Material 3 / Cupertino, `Scaffold`,
`NavigationBar`/`NavigationRail`, `ListView`, `SliverAppBar`, dialogs, sheets,
etc.). Do not hand-roll bespoke controls detached from the built-in widget set;
when the built-in widget is close, restyle or wrap it instead of replacing it.

## Code size

No Go or Dart file may exceed 1,500 lines. Split large files into focused
modules before they reach that limit; prefer many small files over one large one.

## Autonomy

The user delegates implementation decisions to the agent and does not review
work in progress. Do not stop for routine confirmation: decide, verify, and
report what was done at the end of the task. Escalate only for actions that are
destructive or irreversible outside the normal workflow (force push, history
rewrite, deleting user data or unrelated work).

## Git conventions

Every code change goes through a branch; never commit code directly to
`main`. Documentation-only edits may go straight onto `main`. Branch names are
local only: never push a working branch to the remote.

1. `git checkout -b <type>/<short-slug>` from an up-to-date `main`, where
   `type` is the Conventional Commit type (feat, fix, docs, chore, refactor…).
2. Make the change, format Go and Dart code, then run `git status` and stage
   only files related to the task; leave unrelated working-tree changes alone.
3. `git commit -m "<type>: <english summary>"` — Conventional Commit prefixes
   and English commit messages.
4. `git checkout main && git merge --no-ff <branch>`.
5. `git push origin main`.
6. `git branch -d <branch>` — local deletion only; nothing to remove remotely.

The user has authorized the agent to commit, push, merge, and delete branches on
its own initiative; these steps need no separate approval.

## Releases

Releases are versioned with **SemVer** (`vMAJOR.MINOR.PATCH`) and tagged on
`main`. Only stable releases are published — never publish a prerelease,
release candidate, alpha, beta, or preview build. A release must publish these
assets:

| Platform | Assets |
| --- | --- |
| Android | `arm64-v8a` build + universal APK |
| iOS | IPA / unsigned build |
| Windows | Windows 10/11 build |
| Linux | builds for Ubuntu 24.04 and 26.04 |
| macOS | macOS build |

