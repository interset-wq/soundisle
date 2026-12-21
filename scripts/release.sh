#!/usr/bin/env bash
# Release a version: run the gate, bump the build number on main, tag vX.Y.Z
# and push.
#
#   ./scripts/release.sh <X.Y.Z>
#
# Must run from a clean main branch. The script:
#   1. requires a CHANGELOG.md entry for X.Y.Z and X.Y.Z newer than the current
#      app/pubspec.yaml version;
#   2. bumps app/pubspec.yaml to X.Y.Z+(N+1) and syncs the Go core/CLI and
#      OpenAPI version through scripts/sync_version.sh;
#   3. runs the automated gate: go test ./... in backend/, then
#      flutter pub get, flutter analyze and flutter test in app/;
#   4. commits to main, creates annotated tag vX.Y.Z and pushes main and the
#      tag atomically.
#
# Agent-owned gate items outside this script (the music-lib upstream check and
# the platform smoke pass) are described in docs/roadmap.md.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

usage() {
  echo "usage: $0 <X.Y.Z>" >&2
  exit 2
}

if [[ $# -ne 1 ]]; then
  usage
fi
VERSION="${1#v}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "version must be X.Y.Z, got: $1" >&2
  usage
fi
TAG="v$VERSION"

for tool in git go flutter; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "missing required command: $tool" >&2
    exit 1
  fi
done

if [[ -n "$(git status --porcelain)" ]]; then
  echo "working tree is not clean; commit or stash changes before releasing" >&2
  exit 1
fi
if [[ "$(git rev-parse --abbrev-ref HEAD)" != "main" ]]; then
  echo "release must start from main (current branch: $(git rev-parse --abbrev-ref HEAD))" >&2
  exit 1
fi
git fetch --quiet origin main
if ! git merge-base --is-ancestor origin/main HEAD; then
  echo "local main is behind origin/main; pull or fast-forward first" >&2
  exit 1
fi
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "tag $TAG already exists locally" >&2
  exit 1
fi
REMOTE_TAG="$(git ls-remote --tags origin "refs/tags/$TAG")"
if [[ -n "$REMOTE_TAG" ]]; then
  echo "tag $TAG already exists on origin" >&2
  exit 1
fi

CURRENT="$(tr -d '\r' < app/pubspec.yaml | sed -n 's/^version: *//p' | head -n 1)"
if [[ "$CURRENT" != *+* ]]; then
  echo "app/pubspec.yaml has no version: X.Y.Z+N line" >&2
  exit 1
fi
CURRENT_VERSION="${CURRENT%%+*}"
CURRENT_BUILD="${CURRENT#*+}"
if [[ ! "$CURRENT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$CURRENT_BUILD" =~ ^[0-9]+$ ]]; then
  echo "cannot parse app/pubspec.yaml version: $CURRENT" >&2
  exit 1
fi

version_gt() {
  local IFS=.
  local -a a=($1) b=($2)
  local i
  for i in 0 1 2; do
    if ((10#${a[i]:-0} > 10#${b[i]:-0})); then return 0; fi
    if ((10#${a[i]:-0} < 10#${b[i]:-0})); then return 1; fi
  done
  return 1
}
if ! version_gt "$VERSION" "$CURRENT_VERSION"; then
  echo "version $VERSION must be greater than current $CURRENT_VERSION" >&2
  exit 1
fi

if ! tr -d '\r' < CHANGELOG.md | grep -Eq "^## \\[?v?${VERSION//./\\.}\\]?([[:space:]]|$)"; then
  echo "CHANGELOG.md has no entry for $VERSION (expected a '## $VERSION' heading)" >&2
  exit 1
fi

NEW_BUILD=$((10#$CURRENT_BUILD + 1))

echo "==> Preparing $TAG (version $VERSION, build $NEW_BUILD)"

PUBSPEC_TMP="$(mktemp)"
trap 'rm -f "$PUBSPEC_TMP"' EXIT
tr -d '\r' < app/pubspec.yaml |
  sed "s/^version: .*/version: $VERSION+$NEW_BUILD/" > "$PUBSPEC_TMP"
mv "$PUBSPEC_TMP" app/pubspec.yaml
./scripts/sync_version.sh

echo "==> Running Go tests"
(cd backend && go test ./...)

echo "==> Running Flutter gate"
(
  cd app
  flutter pub get
  flutter analyze --no-fatal-infos
  flutter test
)

echo "==> Committing version bump to main"
git add app/pubspec.yaml backend/internal/appversion/version.go backend/internal/api/openapi.json
git commit -q -m "chore: release $TAG"
git tag -a "$TAG" -m "Soundisle $TAG"

echo "==> Pushing main and $TAG"
git push --atomic origin main "refs/tags/$TAG"

echo "released $TAG"
