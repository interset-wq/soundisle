#!/usr/bin/env bash
# Build the unsigned iOS IPA with the embedded Go music core included.
#
#   ./scripts/build_ios.sh
#
# Produces dist/soundisle-ios.ipa. A macOS host with Xcode is required;
# gomobile and gobind must already be on PATH (CI installs them).
#
# The archive is intentionally built with --no-codesign so CI can publish a
# reproducible asset without storing an Apple Developer certificate. Users
# sign it with their own team when sideloading; see docs/release.md.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/app"

need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "missing required command: $1" >&2
    exit 1
  }
}

need flutter
need go
need gomobile
need gobind

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "iOS builds require a macOS host with Xcode" >&2
  exit 1
fi

echo "==> Building embedded Go music core (MusicCore.xcframework)"
"$ROOT/scripts/build_mobile_core.sh" ios

echo "==> Building Flutter iOS app (unsigned)"
(
  cd "$APP"
  flutter build ios --release --no-codesign
)

APP_BUNDLE="$APP/build/ios/iphoneos/Runner.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Flutter iOS bundle not found at $APP_BUNDLE" >&2
  exit 1
fi
if [[ ! -f "$ROOT/app/ios/Frameworks/MusicCore.xcframework/Info.plist" ]]; then
  echo "MusicCore.xcframework was not generated" >&2
  exit 1
fi

echo "==> Packing unsigned IPA"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP_BUNDLE" "$STAGE/Payload/Runner.app"
mkdir -p "$ROOT/dist"
IPA="$ROOT/dist/soundisle-ios.ipa"
rm -f "$IPA"
(
  cd "$STAGE"
  zip -qry "$IPA" Payload
)

echo "built $IPA (unsigned)"
