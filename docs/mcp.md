# MCP task tools

`soundisle-cli mcp` serves the Model Context Protocol over stdio (one JSON-RPC
message per line). The surface is task-oriented: tools model what a user wants
to do (find, play, download, manage playlists, edit the local library, control
the player, inspect jobs, run media tools, manage the system) instead of
wrapping one HTTP endpoint per tool. Batch inputs are first-class, so an agent
does not need to loop in bash or Python to handle a list of tracks.

The server is additive during 1.x: the raw HTTP endpoints and their
`music-lib` field fidelity stay unchanged, and `soundisle-cli` keeps its
existing commands. `docs/agent-cli.md` documents the underlying HTTP/CLI
behavior.

## Server instructions and resources

`initialize` returns a short guide and advertises the `resources` capability.
`resources/read {uri:"soundisle://skill"}` returns the same bundled Markdown as
`soundisle-cli skill` (the full operating guide). Tool definitions include MCP
annotations (`readOnlyHint`, `destructiveHint`, `idempotentHint`,
`openWorldHint`).

`tools/call` returns:

- `content: [{type:"text", text: <pretty JSON>}]` for compatibility with
  clients that only read text;
- `structuredContent: <object>` when the tool result is an object;
- on failure `isError: true`, text containing the structured error object, and
  `structuredContent: {"error": {"code", "message", "hint", "nextAction"}}`.
  `details` may carry per-item failures.

Common error codes: `invalid_arguments`, `no_match`, `no_trustworthy_match`,
`no_local_match`, `unknown_ref`, `confirm_required`, `unknown_tool`,
`tool_error`.

## Tools

| Tool | Purpose | Key arguments |
| --- | --- | --- |
| `find` | Search and browse discovery surfaces; read-only | `action` (`search` default, `toplists`, `toplist_songs`, `recommend`, `categories`, `category`, `hot`, `user_playlists`), `query`/`queries[]`, `type`, `sources[]`/`source`, `id`, `page`, `limit`, `quality` |
| `play` | Resolve inputs, edit/start the player queue in one call | `query`/`queries[]`/`songs[]`/`refs[]`, `playlist`, `toplist:{source,id}`, `album:{source,id}`, `sources[]`, `quality`, `mode` (`replace` default, `append`, `insert`), `startIndex`, `index`, `loop` |
| `download` | Resolve and download one or many songs | Same input selectors as `play`; `quality`, `minBitrate`, `preferLossless`, `wait`, `timeoutSeconds` |
| `playlists` | Local collections + text/M3U import + M3U export | `action` (`list`, `show`, `create`, `rename`, `delete`, `add`, `remove_song`, `import_list`, `import_m3u`, `export_m3u`), `id`, `name`, `query`/`queries[]`/`songs[]`/`refs[]`, `sources`, `quality`, `limit`, `songId`, `source`, `text`, `path`, `create`, `collection`, `queue`, `confirm` |
| `library` | Local library list/scan/edit/complete/duplicates/dedupe/trash | `action`, `query`, `offset`, `limit`, `path`/`paths[]`, `songId`, `name`, `artist`, `album`, `sources`, `quality`, `song`, `apply` |
| `player` | Player transport, queue read/edit | `action` (`status`, `queue`, `play`, `pause`, `toggle`, `next`, `previous`, `stop`, `seek`, `volume`, `replace`, `append`, `insert`, `set`, `remove`, `jump`, `shuffle`, `clear`), plus song selectors/`index`/`indices`/`startIndex`/`loop`/`position`/`volumePercent`/`enabled` |
| `jobs` | Download task list/wait/manage | `action` (`downloads` default, `wait`, `cancel`, `retry`, `repair`, `repair_all`), `status`, `ids[]`/`id`, `timeoutSeconds`, `confirm` |
| `tools` | Desktop media toolbox (ffmpeg) | `action` (`capabilities`, `inspect`, `jobs`, `convert`, `trim`, `extract`, `repair_preview`, `repair_apply`, `repairs`, `repair_rollback`, `cancel`, `retry`, `remove`, `clear`), `inputs[]`/`paths[]`/`path`, format/bitrate/trim/repair options, `wait`, `timeoutSeconds` |
| `system` | Status, diagnostics, settings, events, history, stream resolve | `action` (`status` default, `doctor`, `sources`, `settings`, `update_settings`, `events`, `history`, `stats`, `resolve`), settings fields, event cursor/filter, song selectors |

## Batch inputs

Every list-like tool accepts a batch in one call:

- `queries[]` (plus single `query`) resolves each phrase and reports per-item
  status; failures do not abort the rest.
- `songs[]` accepts JSON song objects returned by `find` unchanged.
- `refs[]` accepts `source:id` refs remembered from earlier results in the same
  MCP session. The server registers songs returned by `find`, discovery calls,
  `play`, `download` and `playlists add`.
- `playlist` accepts a local collection id or unique name.
- `toplist:{source,id}` and `album:{source,id}` expand a chart or album.
- `paths[]` supports batch `library action=complete`; `indices[]` removes
  several queue positions atomically; `ids[]` waits for multiple download
  tasks; `inputs[]` converts/trims several files in the toolbox.

Batch results carry `summary` and `items`; queue/play results also include
`command`, `applied` and the resulting `queue`; download results include
`tasks` (final tasks when `wait:true`) and `timedOut`.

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

## Safety and confirmation

- `playlists {action:"delete"}` requires `confirm:true` after the user agrees.
- `jobs {action:"cancel"}` requires `confirm:true` after the user agrees.
- `library {action:"dedupe"}` and `library {action:"trash"}` are dry runs by
  default; only `apply:true` quarantines (`*.dup` / `*.trash`). Trash never
  hard-deletes audio and rejects paths outside music roots.
- `tools {action:"repair_apply"}` must follow a `repair_preview` shown to the
  user; `repair_rollback` restores the previous state.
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

`tools` mirrors `/api/tools/*` with the same fields. Start with
`action=capabilities` to check ffmpeg and output formats. `convert`, `trim` and
`extract` accept `inputs[]` and `wait:true`. Repairs are preview-first and never
rewrite audio bytes. Job payloads keep `id / status / progress / error / input /
output`.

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
| `settings`, `status`, `doctor`, `sources`, `events`, `history`, `resolve` | `system` actions `settings`, `update_settings`, `status`, `doctor`, `sources`, `events`, `history`, `stats`, `resolve` |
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
