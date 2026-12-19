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
