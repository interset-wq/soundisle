#!/usr/bin/env bash
# Publish or update the shared prerelease for a build.
#
#   ./scripts/publish_prerelease.sh <asset> [<asset> ...]
#
# Both the Android and Linux workflows call this with their own assets. The
# tag is derived the same way in each job so the assets land in one release:
#
#   - tag push:        use the pushed tag, for example v1.0.13
#   - workflow_dispatch: v<version>-preview.<short-sha>, for example
#                        v1.0.13-preview.2d9d7fa
#
# The release is created by whichever job finishes first; the other uploads
# into it with --clobber. Concurrent creates are handled by falling back to an
# upload when gh reports that the tag already exists.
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

VERSION="$(sed -n 's/^version: *//p' app/pubspec.yaml | cut -d+ -f1)"
if [[ -z "$VERSION" ]]; then
  echo "cannot read version from app/pubspec.yaml" >&2
  exit 1
fi

REF_TYPE="${GITHUB_REF_TYPE:-}"
EVENT_NAME="${GITHUB_EVENT_NAME:-}"
if [[ "$REF_TYPE" == "tag" ]]; then
  TAG="${GITHUB_REF_NAME:?GITHUB_REF_NAME is required for tag builds}"
  CREATE_TARGET_ARGS=(--verify-tag)
elif [[ "$EVENT_NAME" == "workflow_dispatch" ]]; then
  TAG="v${VERSION}-preview.${GITHUB_SHA:0:7}"
  CREATE_TARGET_ARGS=(--target "${GITHUB_SHA:?GITHUB_SHA is required}")
else
  echo "publish_prerelease.sh only runs for tags or workflow_dispatch" >&2
  exit 1
fi

TITLE="声屿 Soundisle $TAG"
NOTES="$(mktemp)"
trap 'rm -f "$NOTES"' EXIT

cat > "$NOTES" <<EOF
声屿 Soundisle $TAG 预发布包，用于验收本轮桌面与移动端功能。

- 版本：$VERSION
- 提交：\`${GITHUB_SHA:-unknown}\`
- 平台：Android（arm64-v8a）、Linux x64、Windows x64

## 资产

- \`soundisle-android.apk\`：Android 单包通用 APK，仅支持 arm64 真机。
- \`apk-certs.txt\`：APK 签名证书信息，便于核对稳定签名。
- \`soundisle-$VERSION-linux-x64.tar.gz\`：Linux 桌面端，解压后直接运行 \`bundle/soundisle\`。
- \`soundisle-$VERSION-linux-x64.tar.gz.sha256\`：Linux 包校验值。
- \`soundisle-$VERSION-windows-x64.zip\`：Windows 桌面端，解压后直接运行 \`soundisle.exe\`。
- \`soundisle-$VERSION-windows-x64.zip.sha256\`：Windows 包校验值。

## 安装与运行

\`\`\`bash
adb install -r soundisle-android.apk
\`\`\`

\`\`\`bash
tar -xzf soundisle-$VERSION-linux-x64.tar.gz
./bundle/soundisle
\`\`\`

Linux 需要系统安装 \`libmpv\`（Debian/Ubuntu：\`sudo apt install libmpv2\`）。

Windows 解压 \`soundisle-$VERSION-windows-x64.zip\` 后双击 \`soundisle.exe\`；音频库与 DLL 已随包分发，无需额外安装。

这是预发布版本，正式 Release 仍待整体验收后发布。
EOF

upload() {
  gh release upload "$TAG" "$@" --clobber
}

if gh release view "$TAG" >/dev/null 2>&1; then
  upload "$@"
else
  if ! gh release create "$TAG" "$@" \
    "${CREATE_TARGET_ARGS[@]}" \
    --title "$TITLE" \
    --notes-file "$NOTES" \
    --prerelease \
    --latest=false; then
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
  --notes-file "$NOTES" \
  --prerelease \
  --latest=false

echo "published $TAG"
