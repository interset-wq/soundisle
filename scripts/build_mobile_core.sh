#!/usr/bin/env bash
# Build the embedded Go music core for mobile platforms with gomobile.
#
#   ./scripts/build_mobile_core.sh android            # -> app/android/app/libs/musiccore.aar (arm64-v8a)
#   ./scripts/build_mobile_core.sh android x86_64     # amd64 variant for emulator debugging
#   ./scripts/build_mobile_core.sh android armeabi-v7a x86_64
#   ./scripts/build_mobile_core.sh ios       # -> app/ios/Frameworks/MusicCore.xcframework
#
# Android ABI mapping: arm64-v8a -> android/arm64, x86_64 -> android/amd64,
# armeabi-v7a -> android/arm. With no extra arguments only arm64-v8a is
# built, producing a single AAR.
#
# Requirements:
#   * Go >= 1.26
#   * gomobile + gobind on PATH (go install golang.org/x/mobile/cmd/...@latest)
#   * ANDROID_HOME + ANDROID_NDK_HOME for Android
#   * Xcode for iOS (macOS only)
#
# gomobile needs golang.org/x/mobile in the module graph. The backend go.mod
# keeps it as a tool dependency, so no extra setup is required.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TARGET="${1:-android}"

need() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "missing required command: $1" >&2
    exit 1
  }
}

need go
need gomobile
need gobind

cd "$ROOT/backend"

case "$TARGET" in
  android)
    : "${ANDROID_HOME:?ANDROID_HOME is not set}"
    : "${ANDROID_NDK_HOME:?ANDROID_NDK_HOME is not set}"
    # Only arm64-v8a by default; pass extra ABIs (x86_64 for emulators, etc.).
    ABIS=("${@:2}")
    if [ ${#ABIS[@]} -eq 0 ]; then
      ABIS=("arm64-v8a")
    fi
    GOARCHES=()
    for abi in "${ABIS[@]}"; do
      case "$abi" in
        arm64-v8a) GOARCHES+=("android/arm64") ;;
        x86_64) GOARCHES+=("android/amd64") ;;
        armeabi-v7a) GOARCHES+=("android/arm") ;;
        *)
          echo "unknown android ABI: $abi (expected arm64-v8a|x86_64|armeabi-v7a)" >&2
          exit 2
          ;;
      esac
    done
    TARGETS="$(IFS=,; echo "${GOARCHES[*]}")"
    OUT="$ROOT/app/android/app/libs/musiccore.aar"
    mkdir -p "$(dirname "$OUT")"
    gomobile bind \
      -target="$TARGETS" \
      -androidapi 24 \
      -javapkg=app.soundisle.core \
      -ldflags "-s -w" \
      -o "$OUT" \
      ./mobile
    echo "built $OUT ($TARGETS)"
    ;;
  ios)
    OUT="$ROOT/app/ios/Frameworks/MusicCore.xcframework"
    mkdir -p "$(dirname "$OUT")"
    rm -rf "$OUT"
    gomobile bind \
      -target=ios/arm64,ios/amd64 \
      -o "$OUT" \
      ./mobile
    echo "built $OUT"
    ;;
  *)
    echo "usage: $0 [android|ios]" >&2
    exit 2
    ;;
esac
