#!/usr/bin/env bash
# Publish or update the release for a build.
#
#   ./scripts/publish_release.sh <asset> [<asset> ...]
#
# Both the Android and Linux workflows call this with their own assets. The
# tag is derived the same way in each job so the assets land in one release:
#
#   - tag push:        use the pushed tag, which must be v<version>-<build>
#   - workflow_dispatch: v<version>-<build>, read from app/pubspec.yaml
#
# Every release is tagged and named `v<version>-<build>`, for example
# `v1.0.14-15`; the project does not publish prereleases. The release is
# created by whichever job finishes first; the other uploads into it with
# --clobber. Concurrent creates are handled by falling back to an upload when gh
# reports that the tag already exists.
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
VERSION_CODE="$(sed -n 's/^version: *//p' app/pubspec.yaml | cut -d+ -f2)"
if [[ -z "$VERSION" ]]; then
  echo "cannot read version from app/pubspec.yaml" >&2
  exit 1
fi
if [[ -z "$VERSION_CODE" ]]; then
  echo "app/pubspec.yaml has no +build number, cannot publish update.json" >&2
  exit 1
fi

REF_TYPE="${GITHUB_REF_TYPE:-}"
EVENT_NAME="${GITHUB_EVENT_NAME:-}"
EXPECTED_TAG="v${VERSION}-${VERSION_CODE}"
if [[ "$REF_TYPE" == "tag" ]]; then
  TAG="${GITHUB_REF_NAME:?GITHUB_REF_NAME is required for tag builds}"
  CREATE_TARGET_ARGS=(--verify-tag)
  if [[ "$TAG" != "$EXPECTED_TAG" ]]; then
    echo "tag $TAG does not match v<version>-<build>: expected $EXPECTED_TAG" >&2
    echo "bump app/pubspec.yaml or re-tag, for example: git tag $EXPECTED_TAG" >&2
    exit 1
  fi
elif [[ "$EVENT_NAME" == "workflow_dispatch" ]]; then
  TAG="$EXPECTED_TAG"
  CREATE_TARGET_ARGS=(--target "${GITHUB_SHA:?GITHUB_SHA is required}")
else
  echo "publish_release.sh only runs for tags or workflow_dispatch" >&2
  exit 1
fi

TITLE="声屿 Soundisle $TAG"
NOTES="$(mktemp)"
trap 'rm -f "$NOTES"' EXIT

cat > "$NOTES" <<EOF
声屿 Soundisle $TAG 发布包：桌面端与移动端共用这一份 Release 资产。

- 版本：$VERSION
- 构建号：$VERSION_CODE
- 提交：\`${GITHUB_SHA:-unknown}\`
- 平台：Android（arm64-v8a / armeabi-v7a / x86_64）、Linux x64、Windows x64

## 资产

- \`soundisle-android.apk\`：Android 通用 APK，包含 arm64-v8a、armeabi-v7a 与 x86_64。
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

安装包由 CI 从同一提交构建；升级时覆盖旧目录即可，数据目录不受影响。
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
  case "$asset" in
    *.apk) MANIFEST_ARGS+=("android-arm64=$asset") ;;
    *windows*x64*.zip) MANIFEST_ARGS+=("windows-x64=$asset") ;;
    *linux*x64*.tar.gz) MANIFEST_ARGS+=("linux-x64=$asset") ;;
  esac
done

if [[ ${#MANIFEST_ARGS[@]} -gt 0 ]]; then
  WORK="$(mktemp -d)"
  trap 'rm -f "$NOTES"; rm -rf "$WORK"' EXIT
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
    gh release upload "$TAG" "$WORK/next.json" --clobber >/dev/null
    # Re-read what the release now serves: a concurrent job may have uploaded
    # between our download and our upload.
    rm -f "$WORK/verify.json"
    if gh release download "$TAG" --pattern update.json --dir "$WORK" >/dev/null 2>&1; then
      mv "$WORK/update.json" "$WORK/verify.json"
      if python3 - "$WORK/verify.json" "${MANIFEST_ARGS[@]}" <<'PY'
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
