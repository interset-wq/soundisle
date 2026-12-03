#!/usr/bin/env bash
# Build the Soundisle Go sidecar and CLI.
#
#   ./scripts/build_backend.sh              # build for the host platform
#   GOOS=windows ./scripts/build_backend.sh # cross compile
#
# The binaries are written to backend/bin/soundisle-core and
# backend/bin/soundisle-cli (or .exe on Windows).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="$ROOT/backend/bin"
EXT=""
if [[ "${GOOS:-$(go env GOOS)}" == "windows" ]]; then
  EXT=".exe"
fi

mkdir -p "$OUT_DIR"
cd "$ROOT/backend"

go build -trimpath -ldflags "-s -w" -o "$OUT_DIR/soundisle-core$EXT" .
echo "built $OUT_DIR/soundisle-core$EXT"

go build -trimpath -ldflags "-s -w" -o "$OUT_DIR/soundisle-cli$EXT" ./cmd/soundisle-cli
echo "built $OUT_DIR/soundisle-cli$EXT"
