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

## Git conventions

- Format go and dart codes before commit.
- Conventional Commit prefixes and English commit message.
- Stage only files related to the task; leave unrelated working-tree changes
  alone.
