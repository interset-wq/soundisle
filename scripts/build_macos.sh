#!/usr/bin/env bash
# Build the macOS release disk image with universal Go sidecars included.
#
#   ./scripts/build_macos.sh
#
# Produces dist/soundisle-macos.dmg containing Soundisle.app and an
# Applications shortcut. The Flutter bundle itself lands in
# app/build/macos/Build/Products/Release/Soundisle.app.
#
# The app is ad-hoc signed (`codesign --sign -`) so it runs locally without an
# Apple Developer certificate. See docs/release.md for Developer ID signing
# and notarization notes.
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
need python3
need lipo
need codesign
need hdiutil

VERSION="$(sed -n 's/^version: \([^+]*\).*/\1/p' "$APP/pubspec.yaml")"
if [[ -z "$VERSION" ]]; then
  echo "cannot read version from app/pubspec.yaml" >&2
  exit 1
fi

TMP="$(mktemp -d)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$TMP" "$STAGE"' EXIT
mkdir -p "$ROOT/backend/bin"

build_universal() {
  local name="$1"
  local pkg="$2"
  echo "==> Building universal $name (darwin/amd64 + darwin/arm64)"
  (
    cd "$ROOT/backend"
    for arch in amd64 arm64; do
      CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" go build \
        -trimpath -ldflags "-s -w" \
        -o "$TMP/$name-$arch" "$pkg"
    done
  )
  lipo -create "$TMP/$name-amd64" "$TMP/$name-arm64" \
    -output "$ROOT/backend/bin/$name"
  chmod +x "$ROOT/backend/bin/$name"
}

build_universal soundisle-core .
build_universal soundisle-cli ./cmd/soundisle-cli

echo "==> Fetching bundled LGPL ffmpeg (universal)"
python3 "$ROOT/scripts/fetch_ffmpeg.py" macos-universal

echo "==> Building Flutter macOS bundle (universal)"
(
  cd "$APP"
  flutter build macos --release
)

BUNDLE="$APP/build/macos/Build/Products/Release/Soundisle.app"
if [[ ! -x "$BUNDLE/Contents/MacOS/Soundisle" ]]; then
  echo "Flutter bundle not found at $BUNDLE" >&2
  exit 1
fi

echo "==> Bundling soundisle-core and soundisle-cli"
cp "$ROOT/backend/bin/soundisle-core" "$BUNDLE/Contents/MacOS/soundisle-core"
cp "$ROOT/backend/bin/soundisle-cli" "$BUNDLE/Contents/MacOS/soundisle-cli"
chmod +x "$BUNDLE/Contents/MacOS/soundisle-core" "$BUNDLE/Contents/MacOS/soundisle-cli"

echo "==> Bundling LGPL ffmpeg"
FFMPEG_BUNDLE="$BUNDLE/Contents/MacOS/ffmpeg"
rm -rf "$FFMPEG_BUNDLE"
cp -R "$ROOT/backend/bin/ffmpeg" "$FFMPEG_BUNDLE"
chmod +x "$FFMPEG_BUNDLE/bin/ffmpeg" "$FFMPEG_BUNDLE/bin/ffprobe"

echo "==> Bundling agent skill"
mkdir -p "$BUNDLE/Contents/MacOS/data/skills/soundisle"
cp "$ROOT/backend/cmd/soundisle-cli/skilldata/SKILL.md" \
  "$BUNDLE/Contents/MacOS/data/skills/soundisle/SKILL.md"

# Apple Silicon refuses to execute unsigned binaries inside a bundle, and
# changing bundle contents invalidates the Flutter signature. Sign the helper
# binaries first, then the app bundle itself (ad-hoc unless a future release
# pipeline swaps in a Developer ID identity).
echo "==> Signing bundle (ad-hoc)"
codesign --force --sign - "$BUNDLE/Contents/MacOS/soundisle-core"
codesign --force --sign - "$BUNDLE/Contents/MacOS/soundisle-cli"
find "$FFMPEG_BUNDLE" -type f \( -perm -u+x -o -name '*.dylib' \) \
  -exec codesign --force --sign - --timestamp=none {} +
codesign --force --deep --sign - "$BUNDLE"

echo "==> Building disk image"
cp -R "$BUNDLE" "$STAGE/Soundisle.app"
ln -s /Applications "$STAGE/Applications"
mkdir -p "$ROOT/dist"
DMG="$ROOT/dist/soundisle-macos.dmg"
rm -f "$DMG"
hdiutil create \
  -volname "Soundisle $VERSION" \
  -srcfolder "$STAGE" \
  -ov \
  -format UDZO \
  "$DMG"

echo "built $DMG"
