#!/usr/bin/env python3
"""Fetch the pinned LGPL ffmpeg/ffprobe binaries bundled with desktop builds.

Usage:
  python scripts/fetch_ffmpeg.py windows-x64
  python scripts/fetch_ffmpeg.py linux-x64
  python scripts/fetch_ffmpeg.py macos-universal

The script verifies every archive against a pinned SHA-256, copies only the
binaries and license/provenance files, and writes them to
backend/bin/ffmpeg/bin by default.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile
from pathlib import Path

BTBN_TAG = "autobuild-2026-12-20-12-53"
BTBN_BASE = f"https://github.com/BtbN/FFmpeg-Builds/releases/download/{BTBN_TAG}"
DFLORESC_BASE = (
    "https://github.com/dfloresc/ffmpeg-macos-builds/releases/download/v9.0.1-1"
)

TARGETS = {
    "windows-x64": {
        "archives": [
            (
                f"{BTBN_BASE}/ffmpeg-n9.1-55-g7b14643730-win64-lgpl-9.1.zip",
                "73d47bd4e22331c0512db0c772e449aec9c623d70dbc94fe8fc4981cabe5204c",
                "zip",
            )
        ],
    },
    "linux-x64": {
        "archives": [
            (
                f"{BTBN_BASE}/ffmpeg-n9.1-55-g7b14643730-linux64-lgpl-9.1.tar.xz",
                "55cfe5680ac9c1319e11d7f1023e88fd5e7c8d3dfbcb8e50ea419a7785fe0a31",
                "tar.xz",
            )
        ],
    },
    "linux-arm64": {
        "archives": [
            (
                f"{BTBN_BASE}/ffmpeg-n9.1-55-g7b14643730-linuxarm64-lgpl-9.1.tar.xz",
                "e74c562b706e12e00b62430942608bd8023e19e631c0b6674ee85e8547d0ffd2",
                "tar.xz",
            )
        ],
    },
    "macos-universal": {
        "archives": [
            (
                f"{DFLORESC_BASE}/ffmpeg-9.0.1-1-lgpl-macos-arm64.tar.xz",
                "d0ea5ea43a5adfa5d01d4137c9e5a61728b800a812f12917a26fd7af0c14c03a",
                "tar.xz",
            ),
            (
                f"{DFLORESC_BASE}/ffmpeg-9.0.1-1-lgpl-macos-x86_64.tar.xz",
                "d63ad731cbf1eb71c2055130fedfbd7e49edd60a9815ab763e72ba802c1ac666",
                "tar.xz",
            ),
        ],
    },
}


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download(url: str, expected: str, cache_dir: Path) -> Path:
    name = url.rsplit("/", 1)[-1]
    target = cache_dir / name
    if target.exists() and sha256_file(target) == expected:
        print(f"cached {name}")
        return target
    cache_dir.mkdir(parents=True, exist_ok=True)
    partial = target.with_suffix(target.suffix + ".part")
    last_error: Exception | None = None
    for attempt in range(1, 5):
        try:
            print(f"downloading {name} (attempt {attempt})")
            request = urllib.request.Request(
                url, headers={"User-Agent": "soundisle-build"}
            )
            with urllib.request.urlopen(request, timeout=120) as response:
                with partial.open("wb") as handle:
                    shutil.copyfileobj(response, handle, length=1024 * 1024)
            actual = sha256_file(partial)
            if actual != expected:
                raise RuntimeError(
                    f"checksum mismatch for {name}: expected {expected}, got {actual}"
                )
            os.replace(partial, target)
            return target
        except Exception as error:  # noqa: BLE001 - retried below
            last_error = error
            partial.unlink(missing_ok=True)
            if attempt < 4:
                time.sleep(2 * attempt)
    raise RuntimeError(f"failed to download {url}: {last_error}")


def write_bytes(path: Path, data: bytes, executable: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    if executable:
        path.chmod(0o755)


def pack_common(out_dir: Path, root: Path) -> None:
    resources = root / "resources" / "ffmpeg"
    shutil.copyfile(resources / "README.txt", out_dir / "README.txt")
    shutil.copyfile(
        resources / "COPYING.LGPLv2.1", out_dir / "COPYING.LGPLv2.1"
    )


def extract_windows(archive: Path, out_dir: Path) -> None:
    wanted = {
        "ffmpeg.exe": ("bin", "ffmpeg.exe"),
        "ffprobe.exe": ("bin", "ffprobe.exe"),
        "LICENSE.txt": ("LICENSE.txt",),
    }
    found: set[str] = set()
    with zipfile.ZipFile(archive) as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            base = info.filename.rsplit("/", 1)[-1]
            if base not in wanted:
                continue
            if base in ("ffmpeg.exe", "ffprobe.exe") and "/bin/" not in info.filename:
                continue
            if base == "LICENSE.txt" and "/LICENSE.txt" not in info.filename:
                continue
            dest = out_dir.joinpath(*wanted[base])
            dest.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info) as src, dest.open("wb") as dst:
                shutil.copyfileobj(src, dst)
            if base.endswith(".exe"):
                dest.chmod(0o755)
            found.add(base)
    missing = set(wanted) - found
    if missing:
        raise RuntimeError(f"archive is missing {sorted(missing)}")


def extract_linux(archive: Path, out_dir: Path) -> None:
    wanted = {
        "ffmpeg": ("bin", "ffmpeg"),
        "ffprobe": ("bin", "ffprobe"),
        "LICENSE.txt": ("LICENSE.txt",),
    }
    found: set[str] = set()
    with tarfile.open(archive, "r:xz") as tf:
        for member in tf.getmembers():
            if not member.isfile():
                continue
            base = member.name.rsplit("/", 1)[-1]
            if base not in wanted:
                continue
            if base in ("ffmpeg", "ffprobe") and "/bin/" not in member.name:
                continue
            stream = tf.extractfile(member)
            if stream is None:
                continue
            dest = out_dir.joinpath(*wanted[base])
            write_bytes(dest, stream.read(), executable=base != "LICENSE.txt")
            found.add(base)
    missing = set(wanted) - found
    if missing:
        raise RuntimeError(f"archive is missing {sorted(missing)}")


def extract_tar(archive: Path, dest: Path) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive, "r:xz") as tf:
        try:
            tf.extractall(dest, filter="data")
        except TypeError:
            tf.extractall(dest)
    roots = [entry for entry in dest.iterdir() if entry.is_dir()]
    if len(roots) != 1:
        raise RuntimeError(f"unexpected archive layout in {archive.name}")
    return roots[0]


def lipo_create(inputs: list[Path], output: Path) -> None:
    output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(
        ["lipo", "-create", *[str(item) for item in inputs], "-output", str(output)],
        check=True,
    )


def extract_macos(archives: list[Path], out_dir: Path) -> None:
    if sys.platform != "darwin":
        raise RuntimeError("macos-universal must be fetched on macOS for lipo")
    with tempfile.TemporaryDirectory(prefix="soundisle-ffmpeg-") as tmp:
        work = Path(tmp)
        arm_root = extract_tar(archives[0], work / "arm64")
        x64_root = extract_tar(archives[1], work / "x86_64")
        for binary in ("ffmpeg", "ffprobe"):
            lipo_create(
                [arm_root / "bin" / binary, x64_root / "bin" / binary],
                out_dir / "bin" / binary,
            )
            (out_dir / "bin" / binary).chmod(0o755)
        lib_out = out_dir / "lib"
        lib_out.mkdir(parents=True, exist_ok=True)
        arm_lib = arm_root / "lib"
        x64_lib = x64_root / "lib"
        for entry in sorted(arm_lib.iterdir()):
            dest = lib_out / entry.name
            if entry.is_symlink():
                os.symlink(os.readlink(entry), dest)
                continue
            counterpart = x64_lib / entry.name
            if not counterpart.exists():
                raise RuntimeError(f"missing macOS counterpart for {entry.name}")
            lipo_create([entry, counterpart], dest)
            dest.chmod(0o644)
        shutil.copytree(arm_root / "LICENSES", out_dir / "LICENSES")
        shutil.copyfile(arm_root / "BUILDINFO.txt", out_dir / "BUILDINFO.txt")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=sorted(TARGETS))
    parser.add_argument(
        "--out",
        default=str(Path(__file__).resolve().parent.parent / "backend" / "bin" / "ffmpeg"),
        help="destination directory (default: backend/bin/ffmpeg)",
    )
    parser.add_argument(
        "--cache",
        default=str(Path(tempfile.gettempdir()) / "soundisle-ffmpeg-cache"),
        help="download cache directory",
    )
    args = parser.parse_args()

    root = Path(__file__).resolve().parent.parent
    out_dir = Path(args.out)
    cache_dir = Path(args.cache)
    if out_dir.exists():
        shutil.rmtree(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    downloads = [
        download(url, sha, cache_dir) for url, sha, _ in TARGETS[args.target]["archives"]
    ]
    if args.target == "windows-x64":
        extract_windows(downloads[0], out_dir)
    elif args.target in ("linux-x64", "linux-arm64"):
        extract_linux(downloads[0], out_dir)
    else:
        extract_macos(downloads, out_dir)
    pack_common(out_dir, root)
    print(f"bundled {args.target} ffmpeg at {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
