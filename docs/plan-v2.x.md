# v2.1.0 - v2.3.0 Development Plan - Everyday Companion Series

Status: v2.1.0/v2.2.0 released 2026-12-23 without iOS IPA (macOS runner queue cancellations not retried); v2.3.0 released 2026-12-24 with Windows/Linux + `update.json` (Android universal APK build failed; macOS+iOS job cancelled in the runner queue; missing assets recorded, not retried); v2.4.0 in progress (mobile local audio import, song/playlist sharing and first-run onboarding implemented) (opened 2026-12-23)
Owner: agent (self-directed milestones)
Plan of record: [`docs/roadmap.md`](roadmap.md)

Three small releases instead of one big milestone. Each release has a short
checklist, ships on its own tag, and leaves the tree clean before the next one
starts.

| Release | Theme | Build | Tag | Upstream `music-lib` |
| --- | --- | --- | --- | --- |
| v2.1.0 | Backup & restore | `2.1.0+26` | `v2.1.0` | `v1.1.2` (latest checked 2026-12-23, already pinned) |
| v2.2.0 | Artist page | `2.2.0+27` | `v2.2.0` | recheck before release |
| v2.3.0 | Daily mix on home | `2.3.0+28` | `v2.3.0` | recheck before release |

## Shared release gate (applies to every release)

1. Upstream `music-lib` checked; bump in this release if a newer version exists.
2. `go test ./...` in `backend/`, `flutter analyze --no-pub` clean, `flutter test --no-pub` green, `python scripts/check_line_limits.py` OK.
3. Android emulator smoke of the release's user flow; desktop smoke when available (record honestly if not).
4. User-facing Chinese `CHANGELOG.md` entry for the version; README/docs/OpenAPI/roadmap updated.
5. Clean tree containing only task files (`app/android/app/build.gradle.kts`
   DroidXRay change stays stashed during release and restored uncommitted
   afterwards), then `./scripts/release.sh X.Y.Z`.
6. All tag CI workflows pass and the GitHub release contains every expected
   platform asset plus `update.json`.

## v2.1.0 - Backup & restore

**Why**: favorites, playlists, listening history, stats and settings live only
on one installation. Reinstalling or moving devices loses them, and desktop
and phone cannot hand data to each other.

**Product rules**
- `GET /api/v1/backup` returns a JSON document
  (`format: "soundisle-backup"`, `schemaVersion: 1`) with portable settings,
  collections and history. Cookies, `downloadDir`, `assetCacheDir` and
  `musicDirs` are never exported.
- `POST /api/v1/backup` merges additively and idempotently: playlists match by
  id then name, favorites merge into the built-in list, songs dedupe by
  `source + id`, regular playlists stay local-only, history dedupes by
  `source + id + playedAt` and keeps listening metadata. Newer schema versions
  return 422; malformed/foreign documents return 400 without changing state.
- Settings validation happens before collections are touched; local paths and
  cookies always stay as they are on the target machine.

**Checklist**
- [x] Core: `/api/v1/backup` GET/POST, portable settings subset, additive
      collection/history merge, structured errors, OpenAPI + Go tests
      (round trip, raw song fields preserved, cookies/paths excluded, repeat
      import no-op, merge-by-name, invalid rows, rejection cases, auth).
- [x] CLI: `soundisle-cli backup export [--out FILE]` and `backup import FILE`
      with JSON output, help text and tests.
- [x] Flutter data layer: `ApiClient.exportBackup/importBackup`,
      `BackupImportSummary` model and tests.
- [x] Flutter UI: Settings -> 通用 "数据与备份" card (export/import, merge
      explanation, confirm, summary, inline failure, light/dark phone/desktop).
- [x] Platform file IO: desktop save/open picker, Android MediaStore
      `Download/Soundisle` export via `StorageBridge`, iOS app Documents
      export visible in Files (`UIFileSharingEnabled` +
      `LSSupportsOpeningDocumentsInPlace`); Kotlin compiles.
- [x] Docs: `CHANGELOG.md` `## 2.1.0`, README, `docs/design.md`,
      `docs/agent-cli.md`, updated OpenAPI/roadmap status.
- [x] Smoke: Android emulator export -> add data -> import older backup ->
      summary counts, repeated import no-op, malformed file leaves state
      untouched; desktop file picker if available.
- [ ] Release v2.1.0 via shared release gate; verify tag CI and release assets. Tag CI passed except iOS IPA (macOS runner queue cancelled the job; not retried); release has Android/Windows/Linux/macOS + `update.json`.

## v2.2.0 - Artist page

**Why**: search finds songs/albums, but tapping an artist only reruns a
keyword search. There is no artist destination with top songs and albums.

**Product rules**
- `ArtistPage(name)` is a client-derived presentation over existing raw
  `GET /api/v1/search?type=song|album` responses; no provider data is mutated
  or re-ranked in the API. Only enabled sources supporting that search type
  are queried.
- Raw rows that match the artist (by artist/creator fields) are shown and
  deduped by `song.key` for display; sparse provider metadata falls back to
  the returned rows instead of an empty page.

**Checklist**
- [x] `app/lib/ui/pages/artist_page.dart`: Ink Glass header, top songs
      (`SongTile`, play all / shuffle), album grid (`PlaylistCard` -> album
      detail), loading/empty/partial-error states, phone/desktop layouts.
- [x] Entry points: player artist links open the artist page; song action
      sheet gains "查看歌手"; listening stats "常听歌手" rows are tappable.
- [x] Tests: widget tests in light/dark for content, empty, error/retry and
      partial groups; navigation test for at least one entry point.
- [x] Docs: `CHANGELOG.md` `## 2.2.0`, `docs/design.md`, roadmap status.
- [x] Smoke on Android emulator (player/stats artist entry, album tap, back);
      desktop if available.
- [ ] Release v2.2.0 via shared release gate; verify tag CI and release assets. Tag CI passed except iOS IPA (same runner queue cancellation); release has Android/Windows/Linux/macOS + `update.json`.

## v2.3.0 - Daily mix on home

**Why**: `buildDailyMix` and its tests exist, but the home page dropped the
entry. A listener with a small history gets no "just press play" personal
option beyond the random hero button.

**Product rules**
- Re-use `buildDailyMix`: favorites + recently played + current chart/hot
  songs as filler; deterministic per calendar day.
- Card hides when there are no candidates yet; copy adapts when it is purely
  chart-filled versus personalized from favorites/recent plays.
- No new network request: the card uses chart/hot data already loaded.

**Checklist**
- [x] Home "每日推荐" card under the hero with track count and play action
      that queues the mix; responsive at phone and desktop widths.
- [x] Update `home_page_test.dart` (replace old "每日推荐 absent" assertions)
      and cover the play action plus hidden-when-empty state.
- [x] Docs: `CHANGELOG.md` `## 2.3.0`, `docs/design.md`, roadmap status.
- [x] Smoke on Android emulator (card appears, play starts mix).
- [ ] Release v2.3.0 via shared release gate; verify tag CI and release assets. Tag CI (2026-12-24): Checks, Linux and Windows passed; Android universal APK build failed and the macOS+iOS job was cancelled while queued for a runner. Release has Windows/Linux + `update.json`; Android/iOS assets are recorded as missing for a later release window (not retried).

## v2.4.0 - Mobile library & sharing

**Why**: a phone has no folder dialog; listeners need a direct way to bring
audio already on the device into the local library, then share tracks and
playlists and keep downloads reliable in the background.

**Product rules**
- Device import copies selected audio into the existing app library root and
  rescans; no new backend endpoint, and provider data fidelity rules are
  unaffected.
- Imports are staged under a `.import` suffix before renaming, skip an
  identical name + size, and suffix a same-name file with a different size so
  nothing is overwritten.
- Desktop keeps its native folder picker; device file selection is offered on
  Android and iOS only.

**Checklist**
- [x] Device audio import: Android `ACTION_OPEN_DOCUMENT` streaming copy into
      the app library root via the storage channel; iOS system picker via
      `file_selector`; `.import` staging, duplicate skip, rename suffix and
      summary counts (`local_import.dart`, `local_import_test.dart`).
- [x] Entry points: local library empty state, local more menus (wide and
      phone), and Settings -> Music library & downloads; auto-rescan after
      import with busy state.
- [x] Share sheet for songs/playlists: Android `ACTION_SEND` chooser and iOS
      `UIActivityViewController` via `app.soundisle/share`; shared text
      formatters cap long playlists and desktop falls back to clipboard; song
      actions, playlist page and collection page entry points
      (`share_service.dart`, `share_service_test.dart`).
- [ ] Background download/export hardening (foreground service/WorkManager).
- [x] First-run onboarding: three-slide Ink Glass tour (local-first,
      multi-source playback, phone/desktop + agent surfaces) behind
      `OnboardingGate`, with skip/next/back, reduced-motion dots and persisted
      `ui.onboarding_seen_v1` (`onboarding_page.dart`,
      `sonic_backdrop.dart`, `onboarding_test.dart`).
- [ ] Docs and smoke: Android emulator/device import smoke once available;
      full Flutter suite + Go tests before release.

## Later (not started)

- **v2.5.0 - Lyrics & playlist polish**: lyric translation/romanization
  where provider data exists, lyric source switching/editing, playlist drag
  ordering, smart playlists.
