#!/usr/bin/env bash
# Build the Linux desktop release bundle with the Go sidecar included.
#
#   ./scripts/build_linux.sh
#
# Produces dist/soundisle-linux-x64.tar.gz (or -arm64), which can be unpacked
# and run directly. The Flutter bundle itself lands in
# app/build/linux/<arch>/release/bundle and is packed as bundle/ inside the
# archive.
#
# Runtime requirement: libmpv (Debian/Ubuntu: `sudo apt install libmpv2`).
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
need python3

VERSION="$(sed -n 's/^version: \([^+]*\).*/\1/p' "$APP/pubspec.yaml")"
if [[ -z "$VERSION" ]]; then
  echo "cannot read version from app/pubspec.yaml" >&2
  exit 1
fi

case "$(uname -m)" in
  x86_64)
    FLUTTER_ARCH="x64"
    FFMPEG_TARGET="linux-x64"
    ;;
  aarch64 | arm64)
    FLUTTER_ARCH="arm64"
    FFMPEG_TARGET="linux-arm64"
    ;;
  *)
    echo "unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

echo "==> Building Go sidecar"
"$ROOT/scripts/build_backend.sh"

echo "==> Fetching bundled LGPL ffmpeg ($FFMPEG_TARGET)"
python3 "$ROOT/scripts/fetch_ffmpeg.py" "$FFMPEG_TARGET"

echo "==> Building Flutter Linux bundle ($FLUTTER_ARCH)"
(
  cd "$APP"
  flutter build linux --release
)

BUNDLE="$APP/build/linux/$FLUTTER_ARCH/release/bundle"
if [[ ! -x "$BUNDLE/soundisle" ]]; then
  echo "Flutter bundle not found at $BUNDLE" >&2
  exit 1
fi
if [[ ! -x "$ROOT/backend/bin/soundisle-core" || ! -x "$ROOT/backend/bin/soundisle-cli" ]]; then
  echo "Go sidecar binaries were not built" >&2
  exit 1
fi

echo "==> Bundling soundisle-core and soundisle-cli"
cp "$ROOT/backend/bin/soundisle-core" "$BUNDLE/soundisle-core"
chmod +x "$BUNDLE/soundisle-core"
cp "$ROOT/backend/bin/soundisle-cli" "$BUNDLE/soundisle-cli"
chmod +x "$BUNDLE/soundisle-cli"

echo "==> Bundling LGPL ffmpeg"
rm -rf "$BUNDLE/ffmpeg"
cp -R "$ROOT/backend/bin/ffmpeg" "$BUNDLE/ffmpeg"
chmod +x "$BUNDLE/ffmpeg/bin/ffmpeg" "$BUNDLE/ffmpeg/bin/ffprobe"

# A single-face CJK fallback keeps text layout cheap on Linux; see
# app/lib/main.dart. It lives next to the app instead of in Flutter assets so
# the Android build stays small.
echo "==> Bundling CJK fallback font"
mkdir -p "$BUNDLE/data/fonts"
cp "$APP/linux/assets/fonts/DroidSansFallbackFull.ttf" "$BUNDLE/data/fonts/"
cp "$APP/linux/assets/fonts/LICENSE.txt" "$BUNDLE/data/fonts/"

echo "==> Bundling agent skill"
mkdir -p "$BUNDLE/data/skills/soundisle"
cp "$ROOT/backend/cmd/soundisle-cli/skilldata/SKILL.md" "$BUNDLE/data/skills/soundisle/SKILL.md"

mkdir -p "$ROOT/dist"
ARCHIVE="$ROOT/dist/soundisle-linux-$FLUTTER_ARCH.tar.gz"
echo "==> Packing $ARCHIVE"
tar -C "$(dirname "$BUNDLE")" -czf "$ARCHIVE" bundle

echo "built $ARCHIVE"
