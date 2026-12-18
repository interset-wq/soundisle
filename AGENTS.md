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

## Platform status

| Platform | Status |
| --- | --- |
| Windows | Active; `1.0.13` released; portable x64 zip |
| Android | Released at `1.0.13`; arm64-v8a only |
| Linux | Builds and runs; release and CI paused |
| iOS/macOS | Not started; gomobile entry points kept |

Unless asked otherwise, assume Windows desktop is the active target.

## Repository map

```text
app/                  Flutter UI (package id app.soundisle.music)
  lib/core/           App state, backend bridge, player controller, media session
  lib/ui/             Shell, pages, widgets, theme
  test/               Widget and logic tests
backend/              Go core: HTTP/JSON API + gomobile entry points
  internal/api/       Routes, auth, persistence, downloads, local library, loudness
  cmd/soundisle-cli/  CLI and MCP server
  mobile/             gomobile Start/Stop/Version
packages/             Vendored Flutter packages (source copies, path: deps)
scripts/              Build, signing, and release scripts
docs/                 Roadmap, changelog, platform verification, agent docs
```

Read `README.md` first. `docs/README.md` is the documentation index.

## Build and verify

Prerequisites: Go 1.26+, Flutter 3.50+, and the platform toolchains.

```bash
# Go core
cd backend && go test ./...

# Flutter app
cd app && flutter pub get && flutter analyze && flutter test

# Windows release (sidecar + Flutter + zip)
./scripts/build_windows.ps1

# Windows development: generate the core, then run
cd app && flutter run -d windows
```

Android requires rebuilding the gomobile core after **any** `backend/` change:

```bash
./scripts/build_mobile_core.sh android   # -> app/android/app/libs/musiccore.aar
cd app && flutter build apk --release
```

CI (`.github/workflows/`) runs `go test ./...`, `flutter analyze`,
`flutter test`, then the platform build.

### Verification expectations

- Run the affected test suites before claiming a fix; report the actual result.
- Go changes: `go test -count=1 ./...` in `backend/`.
- Flutter changes: `flutter analyze` (no new errors/warnings) and `flutter test`.
- Do not run whole-repo formatters. The worktree uses CRLF, so `gofmt -w` or
  `dart format` on a file rewrites every line. Use targeted edits.
- `flutter build windows` regenerates plugin registrants under `app/linux`,
  `app/macos`, and `app/windows`. If the build was only for verification,
  restore them: `git checkout -- app/linux app/macos app/windows`.

## Architecture notes

- The Go core listens on `127.0.0.1` and writes a discovery file (Linux:
  `~/.local/state/soundisle/core.json`, Windows: `%APPDATA%\soundisle\core.json`)
  containing `baseUrl`, `token`, `pid`, `dataDir`, `version`, `managedBy`.
  That file is the official discovery contract for CLI, MCP, and external agents.
- External clients should use the stable `/api/v1` prefix; it mirrors `/api`.
- All routes except health/version/openapi/streams require the token
  (`X-Music-Token` header or `?token=`).
- Desktop runs the `soundisle-core` sidecar; Android/iOS start the gomobile core
  in-process. Playback commands from CLI/MCP are relayed to the running app.
- With `--headless` the core plays audio itself (`backend/internal/headless`):
  it consumes the same `PlayerBroker` commands, decodes mp3/flac/wav/ogg with
  beep, and shells out to `ffmpeg` for m4a/aac. The app's `PUT /api/player`
  reports are rejected with 409 while headless. `engine.go` mirrors
  `app/lib/core/player_controller.dart`; change both together.
- State (settings, collections, cookies, download records and index, play
  history, ratings, local metadata overrides, loudness cache) lives in one
  SQLite database (`soundisle.db`) in the app data directory.
  `backend/internal/api/db.go` owns the schema; legacy JSON sidecars are
  imported once on first open and renamed to `*.json.bak`. Desktop uses the
  pure-Go `modernc.org/sqlite` driver; Android uses cgo `mattn/go-sqlite3`
  because modernc's transpiled musl libc issues legacy stat syscalls that
  Android's seccomp filter rejects on x86_64.
- `packages/just_audio_media_kit` is a vendored fork, not a pub.dev dependency.
  See its `FORK.md` before changing or updating it.

## Domain rules to preserve

- **All provider access goes through `music-lib`.** Never hand-roll a crawler or
  a provider API client inside `backend/`. If a source cannot be served by
  `music-lib`, leave the feature out (or upstream it) instead of adding
  provider-specific HTTP code here. Aggregating existing `music-lib` search
  results is fine; scraping is not.
- **Normal playlists accept local songs only** (`source=local`). The built-in
  `favorites` collection may hold online songs. App, CLI, MCP, and core enforce
  the same rule; keep them in sync.
- **Downloads are strict by default**: `studio` quality, every query term must
  appear in title/artist/album, previews are rejected, the real container format
  is sniffed from bytes, and Bilibili downloads require user-confirmed metadata.
- **Same-name reuse requires matching identity** (song id+source or matching
  tags/duration); otherwise write a numbered copy and never overwrite existing
  lyrics/cover.
- **Loudness**: `off`/`track`/`album`; mobile attenuates only, desktop uses the
  vendored package's mpv `af=loudnorm`.
- **Playback end handling is fragile**: engine auto-idle at track end must not be
  mistaken for an external stop that clears the queue.
- **Local library** scans public `Music` directories; duration/bitrate are read
  from file headers and cached per modtime/size.

## Agent-facing surfaces stay in sync

When changing search, downloads, playlists, events, or settings, update every
consumer in the same change:

- CLI: `backend/cmd/soundisle-cli/*.go`
- MCP tool schemas/descriptions: `backend/cmd/soundisle-cli/mcp.go`
- Embedded skill: `backend/cmd/soundisle-cli/skilldata/SKILL.md`
- Docs: `docs/agent-cli.md`, `docs/changelog.md`
- App entry points (e.g. add-to-playlist sheets) when UX rules change

The event type whitelist in `events.go` must match what core publishes
(`download.*`, `playback.changed`, `settings.changed`, `collection.changed`).

## Documentation conventions

- `docs/roadmap.md` holds only unfinished work. Completed items move to
  `docs/changelog.md` and are removed from the roadmap.
- `docs/testing-guide.md` keeps current valid cases only; per-version notes go
  to the changelog.
- Keep platform notes in their own files (Windows vs Android); do not mix them.
- The version has a single source: `version` in `app/pubspec.yaml`. Verify it
  before citing a version in docs.
- `docs/feedback/`, `temp/`, `.atomcode/`, and `.workbuddy/` are git-ignored
  local scratch areas. Never commit them.

## Git conventions

- Make small, atomic commits with Conventional Commit prefixes
  (`feat:`, `fix:`, `docs:`, `chore:`, `build:`, `test:`).
- Stage only files related to the task; leave unrelated working-tree changes
  alone.
- Do not commit build artifacts (`app/build/`, `dist/`, `backend/bin/`, AARs) or
  generated plugin registrants unless the change is intentional.

## Release convention

- Releases are tagged and named `v<version>-<build>` from `app/pubspec.yaml`,
  for example `v1.0.14-15`.
- Do not publish prereleases. Every released tag is a normal Release with the
  platform assets CI builds from that tag (`scripts/publish_release.sh`).

## License

AGPL-3.0. Bundled `music-lib` is also AGPL-3.0; distribution, including network
use, must satisfy AGPL obligations. See `LICENSE` and `NOTICE`.
