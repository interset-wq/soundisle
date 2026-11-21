# Agent Work Log (AGENT_WORKLOG)

> This file is maintained by all AI agents working on this project. It records who did what, when, what changed, and how it was verified — so humans and other agents have a shared, append-only history of agent work.
>
> **Rules for future agents:**
> 1. Before starting work, add a new entry under "Session Log" below identifying yourself (agent name / model).
> 2. Append only — never delete or rewrite other agents' entries. If you correct your own mistake, add a new correction entry.
> 3. Any destructive operation (deleting, reverting, or overwriting existing changes) requires explicit human approval — record the approval source in the entry.
> 4. One entry = one self-contained unit of work (investigation / change / verification / blocker).
> 5. Commit messages use Conventional Commits; explanations in any clear language.

---

## Project Overview (for new agents)

- **Repo**: `music-proj`
- **`app/`**: Flutter client (android / ios / linux / macos / windows).
  - Core logic: `lib/core/` (`api_client.dart`, `app_state.dart`, `models.dart`, `player_controller.dart`)
  - UI: `lib/ui/pages/`, `lib/ui/widgets/`
  - Tests: `test/` (`local_grouping_test.dart`, `player_logic_test.dart`, `widget_test.dart`)
- **`backend/`**: Go backend. `internal/api/` (including `downloads.go`); `mobile/mobile.go` (mobile module).
- **`scripts/`**: build scripts (`build_android.sh`, `build_backend.sh`, `build_mobile_core.sh`).
- **`docs/`**: testing & release docs (`roadmap.md`, `testing-guide.md`, `signing.md`, etc.).
- **Current branch**: `main`

---

## Session Log

### 2026-11-21 · AtomCode (qwen3.8-27b)

- **[INVESTIGATION] Picked up the project; surveyed structure and current state.**
  - Confirmed the project is a Flutter client + Go backend.
  - `git log` (recent): work on download de-duplication, local song sorting, and player session restore (latest commit `ab54c97 fix(download): stop duplicate copies and mark downloaded songs`).
  - Working tree: `main` has **uncommitted changes** (ownership unknown — no revert/clean performed). They concentrate on the "download de-dup + downloaded-marking" line:
    - `app/lib/core/api_client.dart` (large change, ~288 lines diff)
    - `app/lib/core/models.dart`, `player_controller.dart`, `app_state.dart`
    - `app/lib/ui/pages/player_page.dart`, `app/lib/ui/widgets/song_tile.dart`
    - `backend/internal/api/downloads.go`
    - Tests: `player_logic_test.dart`, `widget_test.dart`
  - Conclusion: workspace is dirty; agents should only touch changes they can identify as their own, and must not run `reset` / `checkout` / `clean` / `stash` without explicit human authorization.

- **[CREATED] Established this work log file.**
  - Added `AGENT_WORKLOG.md` at repo root for cross-agent work tracking.

- **[PENDING / HANDOFF]**
  - The uncommitted changes are **not yet verified** (`flutter test` / `go test` have not been run in this session). Suggested next step: run the test suites to establish a baseline, then continue or finish the "download de-dup" line.
  - Waiting for the human to confirm the task direction.

- **[INVESTIGATION] Compared go-music-dl's feature set against our backend.**
  - Context: human asked whether go-music-dl's extra features (over music-lib) can be ported into this project.
  - Key fact: both projects pin the **same** music-lib version (`v1.1.2-0.20261109063824-af5e6d8e0479`). go-music-dl's extra features live in its own `core/` + `internal/web/`, not in the library.
  - Feature-by-feature verification against `backend/internal/api/`:
    - Text normalization: **implemented** (`normalizeTitle` in `stream.go`, `normalizeSongSources` in `service.go`)
    - Source switch/fallback: **implemented** (source-fallback loop in `stream.go`)
    - Playability pre-check: **implemented** (`entry.Preview`, `preview_only` handling)
    - Lyrics export: **implemented** (`saveLyric` writes `.lrc` sidecar; `RepairMissingAssets` backfills)
    - Download queue: **implemented** (`DownloadManager` queue / `Enqueue` / `Retry` / `Repair`, identity-based dedup, `.part` files + interrupted tasks surfaced as failed on restart)
    - WebDAV upload: **NOT implemented** (confirmed absent by grep)
  - Conclusion: the only real gap is **WebDAV upload** (`core/webdav.go`, ~165 lines + tests).
  - **Decision (human, 2026-11-21): do NOT port WebDAV.** Maintaining agents have not planned this feature; leaving it out to avoid dead code. No further porting work from go-music-dl is in scope.

- **[FEATURE] Added a "Playlist Plaza" (歌单广场) discovery page** — human requested stronger playlist browsing (go-music-dl's list-based discovery; QQ Music 歌单广场 / Apple Music Browse pattern).
  - Backend already had everything needed: `GET /api/categories` + `GET /api/category` (paginated, `limit<=100`) and `SourceInfo.category` flags — no backend changes.
  - New: `app/lib/ui/pages/playlists_page.dart` — `PlaylistsPage`: source chips (category-capable sources) → category chips → paginated playlist list (30/page, load-more, dedupe by key, stale-response token guard, refresh, error/empty states, load-more footer); tapping a row opens the existing `PlaylistPage` via `openPlaylist`.
  - `app/lib/ui/pages/home_page.dart`: added a "歌单广场" entry card between 最近播放 and 为你推荐.
  - Self-review fix: source fallback in `build` defers the reload via `addPostFrameCallback` (a synchronous `setState` during build would throw — latent in `TopListsPage` too, same pattern).
  - **Verification: PASSED (2026-11-21)**
    - Environment: local Flutter SDK was 3.44.2 (Dart 3.12.2), too old for the project's `^3.13.7` constraint (present since the first commit). Upgraded `/home/interset/app/flutter` (git checkout, revertible via `git checkout 3.44.2`) to **Flutter 3.50.1 / Dart 3.14.0**. Note: the upgrade job's tail failed on a transient TLS error fetching the optional `goldens` repo — harmless for local dev/test.
    - `flutter analyze`: no errors/warnings in new code. 21 `info`-level notes: `package:flutter/material.dart` deprecated in favor of `package:material_ui/material_ui.dart` (new in Flutter 3.50; hits EVERY existing file identically — a project-wide migration decision, not caused by this change).
    - `flutter test`: **all 30 tests passed** (player_logic, widget, local_grouping).
