#!/usr/bin/env bash
# Publish the GitHub release for a tag push.
#
#   ./scripts/publish_release.sh <asset> [<asset> ...]
#
# Both the Android and Windows workflows call this on a vX.Y.Z tag push with
# their own assets. The tag must match the X.Y.Z version in app/pubspec.yaml;
# the project does not publish prereleases. workflow_dispatch runs never call
# this script: they only upload workflow artifacts.
#
# The release is created by whichever job finishes first; the others upload
# into it with --clobber. Concurrent creates are handled by falling back to an
# upload when gh reports that the tag already exists. Every job writes identical
# notes, built from the CHANGELOG.md section for this version.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if [[ $# -eq 0 ]]; then
  echo "usage: $0 <asset> [<asset> ...]" >&2
  exit 2
fi

for asset in "$@"; do
  if [[ ! -f "$asset" ]]; then
    echo "missing release asset: $asset" >&2
    exit 1
  fi
done

VERSION="$(tr -d '\r' < app/pubspec.yaml | sed -n 's/^version: *\([^+ ]*\)+[0-9][0-9]* *$/\1/p' | head -n 1)"
VERSION_CODE="$(tr -d '\r' < app/pubspec.yaml | sed -n 's/^version: *[^+ ]*+\([0-9][0-9]*\) *$/\1/p' | head -n 1)"
if [[ -z "$VERSION" ]]; then
  echo "cannot read version from app/pubspec.yaml" >&2
  exit 1
fi
if [[ -z "$VERSION_CODE" ]]; then
  echo "app/pubspec.yaml has no +build number, cannot publish update.json" >&2
  exit 1
fi

EVENT_NAME="${GITHUB_EVENT_NAME:-}"
REF_TYPE="${GITHUB_REF_TYPE:-}"
if [[ "$EVENT_NAME" != "push" || "$REF_TYPE" != "tag" ]]; then
  echo "publish_release.sh only runs for tag pushes; workflow_dispatch only uploads artifacts" >&2
  exit 1
fi
TAG="${GITHUB_REF_NAME:?GITHUB_REF_NAME is required for tag builds}"
if [[ ! "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "tag $TAG is not vX.Y.Z (no suffixes, previews or per-platform variants)" >&2
  exit 1
fi
EXPECTED_TAG="v${VERSION}"
if [[ "$TAG" != "$EXPECTED_TAG" ]]; then
  echo "tag $TAG does not match app/pubspec.yaml version: expected $EXPECTED_TAG" >&2
  echo "bump app/pubspec.yaml or create tag $EXPECTED_TAG" >&2
  exit 1
fi

TITLE="声屿 Soundisle $TAG"
NOTES="$(mktemp)"
CHANGELOG_BODY="$(mktemp)"
trap 'rm -f "$NOTES" "$CHANGELOG_BODY"' EXIT

tr -d '\r' < CHANGELOG.md | awk -v ver="$VERSION" '
  $0 == "## " ver || $0 ~ ("^## v" ver "([[:space:]]|$)") || $0 ~ ("^## \\[" ver "\\]([[:space:]]|$)") { found = 1; next }
  found && /^## / { exit }
  found { print }
' > "$CHANGELOG_BODY"
if [[ ! -s "$CHANGELOG_BODY" ]]; then
  echo "CHANGELOG.md has no ## $VERSION entry" >&2
  exit 1
fi

{
  printf '声屿 Soundisle %s 发布包：桌面端与移动端共用这一份 Release 资产。\n\n' "$TAG"
  printf -- '- 版本：%s\n' "$VERSION"
  printf -- '- 构建号：%s\n' "$VERSION_CODE"
  printf -- '- 提交：`%s`\n' "${GITHUB_SHA:-unknown}"
  printf -- '- 平台：Android（arm64-v8a、通用包）、Windows x64、Linux x64、macOS 通用包、iOS\n\n'
  cat "$CHANGELOG_BODY"
  printf '\n'
  cat <<'EOF'
## 资产

- `soundisle-android-arm64.apk`：Android arm64 APK，默认仅支持 arm64 真机。
- `soundisle-android-universal.apk`：Android 通用 APK，包含 arm64-v8a、armeabi-v7a、x86_64。
- `soundisle-android-certs.txt`：APK 签名证书信息，便于核对稳定签名。
- `soundisle-windows-x64.zip`：Windows 桌面端，解压后直接运行 `soundisle.exe`。
- `soundisle-windows-x64.zip.sha256`：Windows 包校验值。
- `soundisle-linux-x64.tar.gz`：Linux 桌面端（Ubuntu 24.04 构建，兼容 24.04 与 26.04），解压后运行 `bundle/soundisle`。
- `soundisle-linux-x64.tar.gz.sha256`：Linux 包校验值。
- `soundisle-macos.dmg`：macOS 通用磁盘映像（Intel 与 Apple Silicon），拖入「应用程序」即可。
- `soundisle-macos.dmg.sha256`：macOS 包校验值。
- `soundisle-ios.ipa`：iOS 未签名安装包，需自行签名后安装，详见 `docs/release.md`。
- `soundisle-ios.ipa.sha256`：iOS 包校验值。
- `update.json`：应用内更新使用的版本清单，包含各平台安装包的地址与校验值。

## 安装与运行

```bash
adb install -r soundisle-android-arm64.apk
```

Windows 解压 `soundisle-windows-x64.zip` 后双击 `soundisle.exe`；音频库与 DLL 已随包分发，无需额外安装。

Linux 解压 `soundisle-linux-x64.tar.gz` 后运行 `bundle/soundisle`，需要系统安装 `libmpv2` 与 `libappindicator3-1`。

macOS 打开 `soundisle-macos.dmg`，将 Soundisle 拖入「应用程序」；当前为本地签名，首次打开请右键选择「打开」。

iOS 安装包未签名，可使用 Xcode、AltStore 或 Sideloadly 以自己的开发者账号签名后安装。

安装包由 CI 从同一提交构建；Windows / Linux 升级时覆盖旧目录即可，数据目录不受影响。各平台签名说明见 `docs/release.md`。
EOF
} > "$NOTES"

upload() {
  gh release upload "$TAG" "$@" --clobber
}

if gh release view "$TAG" >/dev/null 2>&1; then
  upload "$@"
else
  if ! gh release create "$TAG" "$@" \
    --verify-tag \
    --title "$TITLE" \
    --notes-file "$NOTES"; then
    # Another job may have created the release between the view and create
    # calls. GitHub can take a moment to expose it, so retry briefly before
    # giving up.
    created=false
    for _ in 1 2 3; do
      if gh release view "$TAG" >/dev/null 2>&1; then
        created=true
        break
      fi
      sleep 2
    done
    if [[ "$created" != "true" ]]; then
      echo "failed to create release $TAG" >&2
      exit 1
    fi
    upload "$@"
  fi
fi

# Both jobs write identical notes, so the last one to finish does not clobber
# platform-specific information.
gh release edit "$TAG" \
  --title "$TITLE" \
  --notes-file "$NOTES"

# Attach the machine-readable manifest the in-app updater reads. Each job only
# sees its own artifacts, so merge with whatever the other job already wrote and
# retry until our own entries are visible in the published file.
REPO="${GITHUB_REPOSITORY:-interset-wq/soundisle}"
MANIFEST_ARGS=()
for asset in "$@"; do
  name="$(basename "$asset")"
  case "$name" in
    *universal*.apk) MANIFEST_ARGS+=("android-universal=$asset") ;;
    *arm64*.apk) MANIFEST_ARGS+=("android-arm64=$asset") ;;
    *windows*x64*.zip) MANIFEST_ARGS+=("windows-x64=$asset") ;;
    *linux*x64*.tar.gz) MANIFEST_ARGS+=("linux-x64=$asset") ;;
    *macos*.dmg) MANIFEST_ARGS+=("macos=$asset") ;;
    *ios*.ipa) MANIFEST_ARGS+=("ios=$asset") ;;
  esac
done

if [[ ${#MANIFEST_ARGS[@]} -gt 0 ]]; then
  WORK="$(mktemp -d)"
  trap 'rm -f "$NOTES" "$CHANGELOG_BODY"; rm -rf "$WORK"' EXIT
  published=false
  for attempt in 1 2 3 4 5; do
    rm -f "$WORK/update.json"
    gh release download "$TAG" --pattern update.json --dir "$WORK" >/dev/null 2>&1 || true
    python3 scripts/update_manifest.py \
      --repo "$REPO" \
      --tag "$TAG" \
      --version "$VERSION" \
      --version-code "$VERSION_CODE" \
      --notes-file "$NOTES" \
      --published-at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --existing "$WORK/update.json" \
      "${MANIFEST_ARGS[@]}" > "$WORK/next.json"
    # Upload under the asset name the updater requests: update.json.
    mv "$WORK/next.json" "$WORK/update.json"
    gh release upload "$TAG" "$WORK/update.json" --clobber >/dev/null
    # Re-read what the release now serves: a concurrent job may have uploaded
    # between our download and our upload.
    if gh release download "$TAG" --pattern update.json --dir "$WORK" --clobber >/dev/null 2>&1; then
      if python3 - "$WORK/update.json" "${MANIFEST_ARGS[@]}" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1], encoding="utf-8"))
assets = manifest.get("assets") or {}
missing = [item.split("=", 1)[0] for item in sys.argv[2:] if item.split("=", 1)[0] not in assets]
sys.exit(1 if missing else 0)
PY
      then
        published=true
        break
      fi
    fi
    sleep 3
  done
  if [[ "$published" != "true" ]]; then
    echo "warning: update.json is missing some platform entries; the in-app updater falls back to the GitHub API" >&2
  fi
fi

echo "published $TAG"
