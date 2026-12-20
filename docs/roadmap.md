# Roadmap and Release Plan

Owner: whoever is working the repo. Status: agreed 2026-12-20.
This document is the plan of record; `AGENTS.md` holds the rules that do not
change per milestone.

## How this repo ships

**One version, one source.** `app/pubspec.yaml` `version: X.Y.Z+N` is the only
place a version is written. `X.Y.Z` is SemVer, `N` is a monotonically
increasing build number (also the Android `versionCode`). The Go core reports
the same `X.Y.Z`; `TestCoreVersionMatchesApp` fails the build when the two drift.

**Tags are `vX.Y.Z`.** No build suffix, no `-preview`, no `-android.42`. The
older `v1.0.13-preview.*` and `v1.0.14-15` tags stay as history; nothing new is
tagged that way, because a suffix makes every SemVer parser read a stable
release as a prerelease.

**Cadence: every four weeks, Friday, from `main`.** The branch is merged, CI is
green, the tag is pushed, the workflows attach the assets. A release is never
cut from an unmerged branch and never from a dirty tree.

**Off-cycle patch releases are allowed** for security or data-loss fixes; they
bump `Z` and follow the same gate.

**No prereleases, ever.** Testing builds come from `workflow_dispatch` runs that
upload artifacts and never create a release. `workflow_dispatch` must not be
able to publish: publishing happens on tag push only.

## Release gate

Before tagging, all of these must hold:

1. `go test ./...` in `backend/` and `flutter analyze` + `flutter test` in
   `app/` pass locally and in CI.
2. `music-lib` upstream has been checked for a newer release; if there is one,
   it is bumped in the same release (see `AGENTS.md`).
3. A manual smoke pass on the platforms being shipped: search → play →
   download → local library scan; plus whatever the milestone adds.
4. `CHANGELOG.md` has an entry for the version (user-facing, Chinese).
5. The tree is clean, the merge into `main` is complete, and the tag matches
   `app/pubspec.yaml`.
6. No `gh` command was run without the maintainer's explicit approval.

## Assets per release

| Platform | Assets | Status |
| --- | --- | --- |
| Android | `soundisle-android-arm64.apk`, `soundisle-android-universal.apk` | arm64 exists; universal is missing |
| Windows | `soundisle-windows-x64.zip` | exists |
| Linux | `soundisle-linux-x64.tar.gz` | workflow missing |
| macOS | `soundisle-macos.dmg` | workflow missing |
| iOS | `soundisle-ios.ipa` | workflow missing |
| Shared | `update.json`, `*.sha256` | exists |

## Release train

Dates are Fridays. Versions after v1.3.0 are provisional and may slide one
cycle; the version numbers are not.

| Version | Date | Theme | Headline |
| --- | --- | --- | --- |
| v1.0.15 | 2027-01-08 | Foundation | English agent docs, honest release pipeline, version parity |
| v1.1.0 | 2027-02-05 | Tools | Media job engine + desktop toolbox (convert / repair / trim / video→audio) |
| v1.2.0 | 2027-03-05 | Agent surfaces | `/api/tools/*`, CLI `soundisle tools`, MCP `tools`, library batch entry |
| v1.3.0 | 2027-04-02 | Platform parity | Linux, macOS and iOS assets; Android universal APK |
| v1.4.0 | 2027-04-30 | Zero-config | Bundled LGPL ffmpeg for desktop, drag & drop, tool presets |
| v2.0.0 | 2027-05-28 | Mobile tools | On-device encode/trim, toolbox promoted to a top-level destination everywhere |

## Milestones

### M0 — v1.0.15, 2027-01-08: Foundation

No user-visible feature. This milestone exists so that everything after it is
honest about what it ships.

- Rewrite every agent-facing document in English: `AGENTS.md`,
  `docs/agent-cli.md`, `docs/tools.md`, `docs/roadmap.md`. User-facing text
  (`README.md`, release notes, in-app strings) stays Chinese.
- Version parity: `TestCoreVersionMatchesApp`, core reports `X.Y.Z` from
  `app/pubspec.yaml`, `scripts/publish_release.sh` validates `vX.Y.Z`.
- Pipeline: publishing only on tag push; rename the "Publish prerelease" step;
  artifacts-only `workflow_dispatch`; add `CHANGELOG.md`.
- Add the universal Android APK the asset table promises.
- `scripts/release.sh`: bump build number, run gates, tag, push — one command,
  no manual tag arithmetic.

Exit: a tag push produces exactly one release with the documented asset names,
and `doctor` reports the same version as the app.

### M1 — v1.1.0, 2027-02-05: Tools (desktop)

- Media job engine in the core: queue, progress, cancel, retry, persistence,
  `tools.*` events on the existing event hub.
- Capability probe: does `ffmpeg` exist, which encoders, which decoders.
- Toolbox page (desktop sidebar; hidden on mobile with no dead controls):
  format conversion, encoding repair with preview and rollback, trimmer,
  video→audio.
- Encoding repair writes names, `.lrc` and `local_meta` only. Audio bytes are
  not rewritten in 1.x — the repo has never written tags and this release does
  not start.
- Output goes to `<library>/工具输出` by default, overridable per job.

Exit: convert a 20-file folder, cancel mid-queue, restart the app and see the
same job list; repair a GBK-named album and roll it back.

### M2 — v1.2.0, 2027-03-05: Agent surfaces and library batch

- HTTP: `POST/GET/DELETE /api/tools/jobs`, documented in `openapi.json`.
- CLI: `soundisle tools convert|repair|trim|extract`, `--wait` like downloads.
- MCP: one `tools` tool with an `action` enum, plus `tools.*` in the known
  event types and the bundled skill.
- Library: multi-select and context-menu actions reuse the same engine.

Exit: an agent converts a file end to end through MCP without touching the UI.

### M3 — v1.3.0, 2027-04-02: Platform parity

- Linux (`ubuntu-24.04`, `ubuntu-26.04`), macOS and iOS workflows with the
  documented asset names.
- Android universal APK alongside arm64.
- Store-ready signing notes for each platform.

Exit: every row of the asset table has a real file from CI.

### M4 — v1.4.0, 2027-04-30: Zero-config

- Bundle an LGPL ffmpeg build for desktop so the tools work without a system
  install; keep the system binary as a fallback.
- Drag files onto the toolbox window; job presets.

Exit: a clean Windows and Linux VM converts a file with no ffmpeg installed.

### M5 — v2.0.0, 2027-05-28: Mobile tools

- Encode/trim on Android and iOS through platform codecs or a bundled LGPL
  ffmpeg, whichever survives the app-size budget.
- Toolbox becomes a top-level destination on every platform.
- Breaking changes land here: any API cleanup, the unversioned `/api` alias
  retirement, and the navigation rework.

Exit: a phone converts a downloaded video to audio without a desktop.

## Decisions already made

These are settled; reopening one needs a written reason in this file.

- **Toolbox entry**: desktop sidebar item in 1.x; hidden on mobile until the
  tools can actually run there. No disabled buttons.
- **Encoding repair scope in 1.x**: rename files, fix `.lrc`, fix `local_meta`.
  Tag rewriting is a 2.x decision and needs a tag writer dependency.
- **ffmpeg**: system binary on desktop in 1.x, probed and reported up front;
  bundled in 1.4.0; never required for search, playback or download.
- **Trimmer and conversion outputs** are always new files; originals are never
  overwritten.
- **Default output directory**: `<first library root>/工具输出`, changeable per
  job and in settings.
- **Refactoring is allowed**, including breaking internal interfaces, as long
  as the data-fidelity rule with `music-lib` and the 1,500-line file limit hold.

## Risks

- **ffmpeg licensing.** Bundling must use an LGPL build without GPL-only
  components; the 1.4.0 milestone is where this gets audited.
- **Android storage.** File picking on Android yields content URIs, not paths;
  the tools need a copy-into-app step or the existing `StorageBridge` export.
- **iOS subprocess ban.** No `ffmpeg` subprocess on iOS; M5 depends on
  AVFoundation or an in-process library.
- **Queue semantics drift.** The download manager is the only job system today;
  the tools engine must reuse its shape rather than invent a second one.
- **Translation debt.** `docs/agent-cli.md` is large; M0 rewrites it, and later
  milestones must not fall back to Chinese in agent docs.
