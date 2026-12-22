# Mobile tools and platform codecs

Soundisle v2.0.0 turns the media toolbox into a top-level destination on every
platform and runs encode/trim/extract jobs on Android and iOS without bundling
ffmpeg or spawning a subprocess (iOS forbids it).

## Engine model

The core owns the job queue, persistence, events and HTTP/CLI/MCP surface. The
encode engine is selected by capability registration:

| Engine | Where | Output formats | Notes |
| --- | --- | --- | --- |
| `ffmpeg` | Desktop (bundled LGPL or system fallback) | mp3, m4a, flac, wav, ogg | Unchanged 1.x behavior |
| `platform` | Android app (MediaExtractor / MediaCodec / MediaMuxer) | m4a (AAC), wav (PCM 16-bit) | Registered by the in-app worker; MP3/FLAC/OGG output unavailable on phones |
| `platform` | iOS app (AVFoundation AVAssetReader / AVAssetWriter) | m4a (AAC), wav (PCM 16-bit) | Registered by the in-app worker; same input/format limits apply |

`GET /api/v1/tools/capabilities` is engine-neutral and additive:

```json
{
  "available": true,
  "engine": "platform",
  "platform": "android",
  "engineVersion": "Android 15 (API 35)",
  "ffmpegAvailable": false,
  "outputFormats": [
    { "id": "m4a", "available": true, "encoder": "MediaCodec AAC", "lossy": true, "supportsCover": false },
    { "id": "wav", "available": true, "encoder": "PCM 16-bit", "lossy": false, "supportsCover": false }
  ],
  "message": "使用 Android 平台编解码器…"
}
```

Unavailable formats are still listed with a `reason`; UI controls are disabled
with the reason instead of silently changing the user's choice. Existing
`ffmpegAvailable` fields stay for desktop clients and older app builds.

## External worker protocol

On Android/iOS the Flutter app owns the platform codecs and the Go core owns
jobs. The worker is sequential and best-effort cancellable:

1. `POST /api/v1/tools/runtime` registers the native capability report
   (`engine: "platform"`, platform, engine version, output/input formats,
   message). The core switches the queue to external execution.
2. `POST /api/v1/tools/jobs/next` claims the oldest queued job and returns
   `{ job, outputPath }` (or `{ job: null }`). `outputPath` uses the same
   sanitized/collision-safe naming rules as the desktop executor.
3. The worker runs the native codec method through `app.soundisle/tools` and
   reports `POST /api/v1/tools/jobs/{id}/progress` with `{ progress }`.
4. Completion calls `POST /api/v1/tools/jobs/{id}/complete` with
   `{ output, notes }`; failures call `POST /api/v1/tools/jobs/{id}/fail` with
   `{ errorKind, error }`.
5. `GET /api/v1/tools/jobs/{id}`, progress responses and the cancel response
   expose `cancelRequested` (cancel returns the running job snapshot rather
   than an empty object). The worker polls it, calls native cancel, stops the
   codec loop and reports `errorKind: "canceled"`; a cancel that races
   completion resolves the job as canceled.

Jobs keep the existing queue semantics and `tools.*` events. A native failure
removes the partial unique output file before reporting; originals are never
modified. Platform codecs do not write title/cover tags, which is returned as
a job note (`平台编解码器不写入标题与内嵌封面标签`).

## Native implementation

### Android

`app/android/app/src/main/kotlin/app/soundisle/music/PlatformTools.kt`
registers method channel `app.soundisle/tools`:

- `capabilities`: probes `MediaCodecList` encoders/decoders and reports only
  formats the platform actually provides plus truthful reasons for missing
  ones.
- `inspect`: `MediaMetadataRetriever` + `MediaExtractor` audio track list.
- `stageInput`: copies a `content://` picker URI into `cacheDir/tool-inputs`
  preserving the file extension so the core can validate a real path.
- `execute`: decodes the chosen audio track to PCM, applies trim range, fades,
  channel mixing and optional linear resampling, then writes WAV directly or
  feeds MediaCodec AAC into MediaMuxer as M4A. `cancel` flips an atomic flag
  checked in every loop.

### iOS

`app/ios/Runner/PlatformTools.swift` registers the same method channel and
uses `AVAssetReaderAudioMixOutput` with PCM settings plus:

- manual streaming WAV writer with a standard RIFF header;
- `AVAssetWriter` AAC M4A encoding with bitrate/sample-rate/channel options;
- `AVMutableAudioMix` volume ramps for fade in/out;
- `timeRange` trimming and selected audio track extraction;
- the same progress/cancel/error codes as Android.

The method channel is registered in `AppDelegate` and the Swift file is part of
the Runner target in `project.pbxproj`.

## UI and API changes in v2.0.0

- **Phone navigation**: 工具 is the fifth bottom-navigation destination on
  phones/narrow windows and remains in the desktop sidebar. Selecting a local
  song's 「用工具箱处理」 or library multi-select toolbox action switches to it
  on every platform.
- **Mobile toolbox layout**: no nested mini player; engine status line shows
  `平台编解码器 · <platform/version>` or the ffmpeg source. Convert and extract
  scan for the first available output format (M4A on phones); trim keeps the
  original container when possible and falls back to an available format with
  a matching predicted output name.
- **File picking**: Android content URIs are staged into app cache before
  validation. Sharing/importing already writes files into app storage and
  works unchanged.
- **Breaking API cleanup**: the unversioned `/api` alias is removed. `/api/v1`
  is the only prefix; `/api/...` returns HTTP 404 with `code: not_found`,
  `nextAction: use_versioned_api`. All app/CLI/tests/generated URLs now use
  `/api/v1`.
- **OpenAPI**: documents `/api/v1/tools/runtime`, `/api/v1/tools/jobs/next`,
  `GET /api/v1/tools/jobs/{id}`, worker report actions and the new capability
  fields.

## Verification status

Verified on the Windows development host:

- `go test ./...` (platform runtime capabilities, external claim/progress/
  complete/fail/cancel races, API contract and alias retirement tests).
- `flutter analyze` and `flutter test` (worker registration/progress/complete/
  failure/cancel tests, phone toolbox layout and M4A fallback test, all
  existing suites).
- `app/android/gradlew :app:compileDebugKotlin` succeeds against the local
  Android SDK; `scripts/build_mobile_core.ps1 android` rebuilds
  `musiccore.aar`, and `flutter build apk --debug` produces
  `app/build/app/outputs/flutter-apk/app-debug.apk`.
- `python3 scripts/check_line_limits.py` passes for all Go/Dart files.
- Real-core external worker smoke on Windows: registers a platform runtime,
  confirms the retired `/api` alias returns structured 404, claims/records
  progress/completes a convert job with notes, cancels a running job (cancel
  response carries `cancelRequested`; worker fail resolves canceled), and
  resolves a cancel/complete race as canceled.
- Desktop release bundle smoke: `scripts/build_windows.ps1` builds
  `dist/soundisle-windows-x64.zip` with the bundled LGPL ffmpeg, and
  `scripts/smoke_bundle.py` passes with `PATH` cleared (`/api/v1` endpoints).

Release waiver for v2.0.0: physical Android/iOS device smoke was explicitly
skipped by the maintainer because no physical device was available on this
Windows host. The release therefore relies on the automated Go/Flutter suites,
the Android AAR + debug APK build, the real-core platform worker protocol
smoke, the cleared-`PATH` Windows bundle smoke, and the tag-push CI.

v2.0.0 tag CI verification: all platform workflows (Android, Windows, Linux,
macOS, iOS) completed successfully. The iOS Runner compiled `PlatformTools.swift`
in Xcode after binding the optional `AVAssetTrack.languageCode` before
`.isEmpty`, and the published `v2.0.0` release contains every asset plus a
complete `update.json` (`linux-x64`, `windows-x64`, `ios`, `macos`,
`android-arm64`, `android-universal`).

Android emulator verification (Medium_Phone AVD, API 37, x86_64, real platform
codecs through the in-app worker):

- Format conversion of a library MP3 to M4A (AAC 44.1 kHz stereo, 192 kbps)
  completed; `ffprobe` reported a valid 166.5 s M4A.
- Video to audio: a picked MP4 was inspected (`aac · mono`), extracted to
  M4A and the output probed as valid 6.06 s AAC.
- Trim with 1.9 s fade in/out produced a valid M4A; `volumedetect` measured
  about -91 dB in the first 0.3 s, -15 dB mid-track and -79 dB in the last
  0.3 s, confirming both fades.
- The running job card showed live progress and a cancel action, and the
  output files stayed under `files/soundisle/downloads/Toolbox/`.

Item deferred to physical device testing (not claimed as verified):

1. The same flows on a physical Android phone and iPhone, including the
   system picker, audible output, and a queued job resuming after reopening
   the app.
