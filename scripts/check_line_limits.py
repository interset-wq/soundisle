#!/usr/bin/env python3
"""Fail CI when a Go or Dart source file grows past the repository limit."""

from __future__ import annotations

import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
LIMIT = 1500


def source_files() -> list[pathlib.Path]:
    files: list[pathlib.Path] = []
    backend = ROOT / "backend"
    if backend.exists():
        files.extend(p for p in backend.rglob("*.go") if p.is_file())
    app = ROOT / "app"
    for sub in ("lib", "test"):
        directory = app / sub
        if directory.exists():
            files.extend(p for p in directory.rglob("*.dart") if p.is_file())
    return sorted(set(files))


def main() -> int:
    violations: list[tuple[int, pathlib.Path]] = []
    for path in source_files():
        try:
            lines = len(path.read_text(encoding="utf-8").splitlines())
        except (OSError, UnicodeDecodeError) as error:
            print(f"cannot read {path}: {error}", file=sys.stderr)
            return 2
        if lines > LIMIT:
            violations.append((lines, path))
    for lines, path in sorted(violations, reverse=True):
        print(f"{path.relative_to(ROOT)}: {lines} lines (limit {LIMIT})")
    if violations:
        print(f"{len(violations)} source file(s) exceed {LIMIT} lines", file=sys.stderr)
        return 1
    print(f"OK: {len(source_files())} Go/Dart source files are <= {LIMIT} lines")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
