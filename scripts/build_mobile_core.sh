#!/usr/bin/env bash
# Build the embedded Go music core for mobile platforms with gomobile.
#
#   ./scripts/build_mobile_core.sh android            # -> app/android/app/libs/musiccore.aar (arm64-v8a)
#   ./scripts/build_mobile_core.sh android x86_64     # 模拟器调试用的 amd64 变体
#   ./scripts/build_mobile_core.sh android arm64-v8a x86_64   # 多变体，输出 musiccore-arm64-v8a.aar 等
#   ./scripts/build_mobile_core.sh ios       # -> app/ios/Frameworks/MusicCore.xcframework
#
# Android ABI 参数映射：arm64-v8a -> android/arm64，x86_64 -> android/amd64，
# armeabi-v7a -> android/arm。不传默认 arm64-v8a（发布口径不变）。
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
    # 默认只发 arm64-v8a；传参可加构建 x86_64（模拟器）等其他 ABI。
    ABIS=("${@:2}")
    if [ ${#ABIS[@]} -eq 0 ]; then
      ABIS=("arm64-v8a")
    fi
    for abi in "${ABIS[@]}"; do
      case "$abi" in
        arm64-v8a) goarch=android/arm64 ;;
        x86_64) goarch=android/amd64 ;;
        armeabi-v7a) goarch=android/arm ;;
        *)
          echo "unknown android ABI: $abi (expected arm64-v8a|x86_64|armeabi-v7a)" >&2
          exit 2
          ;;
      esac
      # 单 ABI 保持原文件名 musiccore.aar，发布链路不变；多变体加后缀区分。
      if [ ${#ABIS[@]} -eq 1 ]; then
        OUT="$ROOT/app/android/app/libs/musiccore.aar"
      else
        OUT="$ROOT/app/android/app/libs/musiccore-$abi.aar"
      fi
      mkdir -p "$(dirname "$OUT")"
      gomobile bind \
        -target="$goarch" \
        -androidapi 24 \
        -javapkg=app.soundisle.core \
        -ldflags "-s -w" \
        -o "$OUT" \
        ./mobile
      echo "built $OUT ($abi)"
    done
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
