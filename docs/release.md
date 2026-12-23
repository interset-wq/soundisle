# Release assets and signing notes

A release is produced by pushing a `vX.Y.Z` tag from `main` (see
`scripts/release.sh` and `docs/roadmap.md`). Tag pushes run every platform
workflow, which build from the same commit, upload workflow artifacts, and
merge their assets plus `update.json` into the GitHub release.
`workflow_dispatch` runs upload artifacts only and never create a release.
Apple runners allow only one concurrent macOS job, so `macos.yml` builds
the DMG and then the IPA in the same job; `ios.yml` stays available for
manual iOS-only artifact builds.

| Platform | Asset | Workflow | `update.json` key |
| --- | --- | --- | --- |
| Android | `soundisle-android-arm64.apk`, `soundisle-android-universal.apk`, `soundisle-android-certs.txt` | `.github/workflows/android.yml` | `android-arm64`, `android-universal` |
| Windows | `soundisle-windows-x64.zip`, `soundisle-windows-x64.zip.sha256` | `.github/workflows/windows.yml` | `windows-x64` |
| Linux | `soundisle-linux-x64.tar.gz`, `soundisle-linux-x64.tar.gz.sha256` | `.github/workflows/linux.yml` | `linux-x64` |
| macOS | `soundisle-macos.dmg`, `soundisle-macos.dmg.sha256` | `.github/workflows/macos.yml` | `macos` |
| iOS | `soundisle-ios.ipa`, `soundisle-ios.ipa.sha256` | `.github/workflows/macos.yml` (after the DMG; `ios.yml` is manual-only) | `ios` |
| Shared | `update.json` | merged by `scripts/publish_release.sh` | — |

`update_manifest.py` records the exact URL, byte size and SHA-256 of each
asset, and `publish_release.sh` retries the merge so concurrent platform jobs
do not drop each other's entries.

## Bundled FFmpeg

Desktop packages bundle pinned LGPL `ffmpeg` and `ffprobe` binaries under
`ffmpeg/bin` next to `soundisle-core`. `scripts/fetch_ffmpeg.py` verifies each
archive's SHA-256 (pins and corresponding-source URLs are in
`resources/ffmpeg/README.txt`), and refuses to package any GPL or nonfree
configuration. The binaries are standalone processes; remove them from the
bundle to fall back to `ffmpeg` on `PATH` (or set `SOUNDISLE_FFMPEG`).

- Windows/Linux x64/arm64: BtbN `FFmpeg-Builds` tag
  `autobuild-2026-12-20-12-53`, FFmpeg `n9.1-55-g7b14643730`, `lgpl` variant
  (`--enable-version3`, no `--enable-gpl`/`--enable-nonfree`/x264/x265).
- macOS universal: `dfloresc/ffmpeg-macos-builds` `v9.0.1-1`, `lgpl` archives
  for `arm64` and `x86_64` lipo-merged into universal `ffmpeg`/`ffprobe` and
  dylibs; signed ad-hoc with the rest of the app bundle.

Each workflow runs `scripts/smoke_bundle.py` against the built bundle with
`PATH` cleared and `SOUNDISLE_FFMPEG` unset: it asserts the core reports
`ffmpegSource: bundled`, converts a generated WAV to MP3, inspects the output
with `ffprobe`, and rejects GPL-only encoders.

## Linux

- The published tarball is built on Ubuntu 24.04 so its glibc baseline runs on
  both Ubuntu 24.04 and 26.04. A second CI job builds and smoke-tests the same
  sources on Ubuntu 26.04.
- Unpack it and run `bundle/soundisle`. The bundle ships `soundisle-core`,
  `soundisle-cli`, the bundled LGPL `ffmpeg/`, the CJK fallback font and
  `data/skills/soundisle/SKILL.md`.
- Runtime requirement: `libmpv2` for playback and `libappindicator3-1` for the
  system tray plugin (`sudo apt install libmpv2 libappindicator3-1`).
  Headless playback also needs ALSA (`libasound2` / `libasound2t64`).
- Build-time requirements on Debian/Ubuntu: `clang cmake ninja-build`,
  `pkg-config libgtk-3-dev liblzma-dev libasound2-dev libappindicator3-dev`.
- Linux binaries are not signed; verify the published `.sha256` checksum
  before running a downloaded archive.

## Windows

- The release zip is self-contained: unpack it and run `soundisle.exe`. The
  bundle includes `soundisle-core.exe`, `soundisle-cli.exe`, the bundled LGPL
  `ffmpeg\` folder, the media DLLs, the embedded skill, and the Flutter
  runtime.
- Binaries are unsigned. SmartScreen may warn on first launch; publishing a
  trusted build requires signing `soundisle.exe`, `soundisle-core.exe`,
  `soundisle-cli.exe` and the bundled DLLs with an Authenticode certificate
  (`signtool sign /fd SHA256 /tr <timestamp-url> ...`) before archiving.
- Verify `soundisle-windows-x64.zip.sha256` before extracting.

## macOS

- `soundisle-macos.dmg` contains `Soundisle.app` and an Applications shortcut.
  Flutter builds a universal binary and the workflow lipo-merges the Go
  `soundisle-core` and `soundisle-cli` sidecars for `x86_64` and `arm64`.
- The app sidecar layout puts `soundisle-core`, `soundisle-cli`,
  `ffmpeg/` (universal LGPL binaries, dylibs and licenses) and
  `data/skills/soundisle/SKILL.md` under `Soundisle.app/Contents/MacOS` so the
  Flutter core discovery finds them next to the executable.
- CI signs the bundle ad-hoc (`codesign --force --deep --sign -`) and does not
  notarize it, so Gatekeeper requires right-click → Open on first launch (or
  `xattr -dr com.apple.quarantine /Applications/Soundisle.app`).
- For a Developer ID distribution, import a Developer ID Application
  certificate into a temporary keychain on the runner, sign the helper
  binaries and the app with `codesign --force --options runtime --sign
  "Developer ID Application: ..."`, then submit the DMG with
  `xcrun notarytool submit ... --wait` and staple the ticket with
  `xcrun stapler staple`. The ad-hoc signing step in `scripts/build_macos.sh`
  is the single place to replace.

## iOS

- `scripts/build_mobile_core.sh ios` runs `gomobile bind` to produce
  `app/ios/Frameworks/MusicCore.xcframework`; the Xcode project links the
  static XCFramework into Runner with `-ObjC` (no embed phase), and
  `AppDelegate.swift` starts the embedded loopback core.
- CI builds with `flutter build ios --release --no-codesign` and packs
  `Payload/Runner.app` into `soundisle-ios.ipa`, so no Apple Developer
  certificate is stored in the repository or required for the asset to exist.
- The published IPA is unsigned. To install it, re-sign with a development or
  distribution identity, for example with AltStore/Sideloadly, or open
  `app/ios/Runner.xcworkspace` in Xcode, select a team and run on a device.
- For App Store/TestFlight builds, set the team and signing profile in Xcode
  (or import a distribution certificate and provisioning profile on a macOS
  runner) and use `flutter build ipa --release --export-method app-store`.
- The IPA contains `Payload/Runner.app/Runner` and `App.framework`; CI checks
  the bundle identifier/version and that MusicCore is linked statically (not
  embedded as a dynamic framework).

## Android

- Release signing uses four repository secrets:
  `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
  `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Tag builds fail when the
  keystore secret is missing instead of silently falling back to a throwaway
  key, because a changed signature breaks in-place upgrades.
- `soundisle-android-certs.txt` records the signing certificate for
  verification. Release builds strip plugin ABIs for the arm64 APK; the
  universal APK opts into `armeabi-v7a` and `x86_64` and is verified with
  `apksigner` and `unzip` in CI.
