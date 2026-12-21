#!/usr/bin/env python3
"""Build or merge the update.json release manifest.

The Android, Windows, Linux, macOS and iOS workflows publish into the same
release, and each runner only sees its own artifacts, so the manifest is merged
instead of written from scratch: read the manifest already attached to the
release (if any), add or replace this job's entries, print the result.

Usage:
    update_manifest.py --repo owner/name --tag v1.0.15 --version 1.0.15 \
        --version-code 16 [--notes-file notes.md] [--existing old.json] \
        android-arm64=path/to/app.apk windows-x64=path/to/bundle.zip \
        linux-x64=path/to/bundle.tar.gz macos=path/to/app.dmg ios=path/to/app.ipa

The schema matches what the app parses (app/lib/core/update_manifest.dart):
small `versionCode`/`versionName`/`tag` plus a per-platform url/size/sha256.
Clients downloading an asset still get its size and digest, so a truncated or
tampered download is rejected before it reaches the system installer.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys

SCHEMA = "soundisle.update/v1"


def asset_digest(path: str) -> tuple[int, str]:
    digest = hashlib.sha256()
    size = 0
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(1 << 20)
            if not chunk:
                break
            digest.update(chunk)
            size += len(chunk)
    return size, digest.hexdigest()


def read_notes(path: str | None) -> list[str]:
    if not path or not os.path.exists(path):
        return []
    lines: list[str] = []
    for raw in open(path, encoding="utf-8"):
        line = raw.strip()
        for token in ("##", "#", "**", "`", "- "):
            if line.startswith(token):
                line = line[len(token):].strip()
        line = line.replace("**", "").replace("`", "")
        if line:
            lines.append(line)
    return lines


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--version-code", type=int, default=0)
    parser.add_argument("--channel", default="stable")
    parser.add_argument("--notes-file")
    parser.add_argument("--existing")
    parser.add_argument("--published-at")
    parser.add_argument("assets", nargs="*", help="platform-key=path")
    args = parser.parse_args()

    assets: dict[str, dict[str, object]] = {}
    if args.existing and os.path.exists(args.existing):
        try:
            previous = json.load(open(args.existing, encoding="utf-8"))
        except (ValueError, OSError):
            previous = {}
        if isinstance(previous, dict) and previous.get("schema") == SCHEMA:
            for key, value in (previous.get("assets") or {}).items():
                if isinstance(value, dict) and value.get("url"):
                    assets[str(key)] = value

    for item in args.assets:
        if "=" not in item:
            sys.exit(f"bad asset argument: {item}")
        key, path = item.split("=", 1)
        if not os.path.isfile(path):
            sys.exit(f"missing asset: {path}")
        size, sha = asset_digest(path)
        name = os.path.basename(path)
        assets[key] = {
            "url": f"https://github.com/{args.repo}/releases/download/{args.tag}/{name}",
            "size": size,
            "sha256": sha,
        }

    if not assets:
        sys.exit("no assets to publish")

    manifest = {
        "schema": SCHEMA,
        "channel": args.channel,
        "versionCode": args.version_code,
        "versionName": args.version,
        "tag": args.tag,
        "publishedAt": args.published_at or "",
        "assets": assets,
        "notes": read_notes(args.notes_file),
    }
    # Windows runners default stdout to a legacy code page (cp1252), which
    # cannot encode Chinese notes or titles. Always emit UTF-8 bytes so the
    # manifest is identical on every platform.
    payload = json.dumps(manifest, ensure_ascii=False, indent=2) + "\n"
    sys.stdout.buffer.write(payload.encode("utf-8"))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())