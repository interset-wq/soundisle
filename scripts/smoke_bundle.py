#!/usr/bin/env python3
"""Smoke-test a desktop bundle in a clean environment without system ffmpeg.

Usage:
  python scripts/smoke_bundle.py <bundle-or-app-dir>

The script clears PATH, strips SOUNDISLE_FFMPEG/SOUNDISLE_FFPROBE, starts the
bundled Go core, verifies the capability probe reports the bundled LGPL ffmpeg
and ffprobe, converts a tiny generated WAV to MP3, inspects it with ffprobe,
and checks the output file. It also audits the binary for GPL-only components.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import queue
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
import wave
from pathlib import Path


def fail(message: str) -> None:
    raise SystemExit(f"smoke failed: {message}")


def find_core(bundle: Path) -> Path:
    name = "soundisle-core.exe" if os.name == "nt" else "soundisle-core"
    candidates = [
        bundle / name,
        bundle / "Contents" / "MacOS" / name,
    ]
    for candidate in candidates:
        if candidate.is_file():
            return candidate
    fail(f"core binary not found under {bundle}")


def clean_env() -> tuple[dict[str, str], Path]:
    empty_path = Path(tempfile.mkdtemp(prefix="soundisle-empty-path-"))
    env = dict(os.environ)
    env.pop("SOUNDISLE_FFMPEG", None)
    env.pop("SOUNDISLE_FFPROBE", None)
    env["PATH"] = str(empty_path)
    if os.name == "nt":
        env["Path"] = str(empty_path)
    return env, empty_path


def write_tone(path: Path, seconds: float = 0.6, rate: int = 44100) -> None:
    frames = int(rate * seconds)
    with wave.open(str(path), "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(rate)
        samples = bytearray()
        for index in range(frames):
            sample = int(12000 * math.sin(2 * math.pi * 440 * index / rate))
            samples.extend(struct.pack("<h", sample))
        output.writeframes(bytes(samples))


def request_json(
    base_url: str, token: str, path: str, body: dict | None = None
) -> dict:
    data = None
    headers = {"X-Music-Token": token, "Accept": "application/json"}
    if body is not None:
        data = json.dumps(body).encode("utf-8")
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(
        base_url + path, data=data, headers=headers, method="POST" if body else "GET"
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        detail = error.read().decode("utf-8", errors="replace")
        fail(f"{path} returned HTTP {error.code}: {detail}")


def start_core(
    core: Path, data_dir: Path, env: dict[str, str]
) -> tuple[subprocess.Popen[str], dict, threading.Thread, list[str]]:
    process = subprocess.Popen(
        [
            str(core),
            "--addr",
            "127.0.0.1:0",
            "--token",
            "smoke-token",
            "--data-dir",
            str(data_dir),
            "--json",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=env,
    )
    lines: queue.Queue[str | None] = queue.Queue()

    def read_stdout() -> None:
        assert process.stdout is not None
        for line in process.stdout:
            lines.put(line)
        lines.put(None)

    logs: list[str] = []

    def read_stderr() -> None:
        assert process.stderr is not None
        for line in process.stderr:
            logs.append(line.rstrip())

    reader = threading.Thread(target=read_stdout, daemon=True)
    reader.start()
    threading.Thread(target=read_stderr, daemon=True).start()
    try:
        first = lines.get(timeout=25)
    except queue.Empty:
        process.kill()
        fail("core did not print its listening port in time")
    if first is None:
        process.kill()
        fail("core exited before listening: " + "\n".join(logs))
    try:
        payload = json.loads(first)
    except json.JSONDecodeError:
        process.kill()
        fail(f"core stdout line was not JSON: {first!r}")
    return process, payload, reader, logs


def audit_ffmpeg(ffmpeg: Path, env: dict[str, str]) -> None:
    version = subprocess.run(
        [str(ffmpeg), "-hide_banner", "-version"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=env,
        timeout=30,
    )
    if version.returncode != 0:
        fail(f"bundled ffmpeg does not run: {version.stderr}")
    configuration = next(
        (line for line in version.stdout.splitlines() if line.startswith("configuration:")),
        "",
    )
    for forbidden in ("--enable-gpl", "--enable-nonfree"):
        if forbidden in configuration:
            fail(f"bundled ffmpeg is not LGPL: found {forbidden}")

    encoders = subprocess.run(
        [str(ffmpeg), "-hide_banner", "-encoders"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        env=env,
        timeout=30,
    )
    if encoders.returncode != 0:
        fail(f"cannot list bundled encoders: {encoders.stderr}")
    present = set()
    for line in encoders.stdout.splitlines():
        fields = line.split()
        if len(fields) >= 2 and len(fields[0]) == 6 and fields[0][0] in "AVS":
            present.add(fields[1])
    for codec in ("libx264", "libx265", "libxvid"):
        if codec in present:
            fail(f"bundled ffmpeg exposes GPL-only encoder {codec}")
    for codec in ("libmp3lame", "aac", "flac", "pcm_s16le"):
        if codec not in present:
            fail(f"bundled ffmpeg is missing encoder {codec}")
    if "libvorbis" not in present and "vorbis" not in present:
        fail("bundled ffmpeg has no vorbis encoder")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", help="desktop bundle directory or Soundisle.app")
    args = parser.parse_args()

    bundle = Path(args.bundle).resolve()
    core = find_core(bundle)
    core_dir = core.parent
    exe_suffix = ".exe" if os.name == "nt" else ""
    ffmpeg = core_dir / "ffmpeg" / "bin" / f"ffmpeg{exe_suffix}"
    ffprobe = core_dir / "ffmpeg" / "bin" / f"ffprobe{exe_suffix}"
    if not ffmpeg.is_file() or not ffprobe.is_file():
        fail(f"bundled ffmpeg/ffprobe not found under {core_dir / 'ffmpeg' / 'bin'}")
    for license_file in ("LICENSE.txt", "COPYING.LGPLv2.1", "README.txt"):
        if core_dir.joinpath("ffmpeg", license_file).is_file():
            break
    else:
        fail("bundled ffmpeg license/provenance files are missing")

    env, empty_path = clean_env()
    process = None
    temp_dir = Path(tempfile.mkdtemp(prefix="soundisle-smoke-"))
    try:
        audit_ffmpeg(ffmpeg, env)
        input_wav = temp_dir / "tone.wav"
        write_tone(input_wav)
        process, payload, _reader, logs = start_core(core, temp_dir / "data", env)
        base_url = f"http://127.0.0.1:{int(payload['port'])}"
        token = "smoke-token"
        try:
            caps = request_json(
                base_url, token, "/api/v1/tools/capabilities?refresh=1"
            )
            if not caps.get("ffmpegAvailable"):
                fail(f"core cannot see bundled ffmpeg: {caps.get('message')}")
            if caps.get("ffmpegSource") != "bundled":
                fail(f"ffmpeg source = {caps.get('ffmpegSource')!r}, want bundled")
            if Path(caps["ffmpegPath"]).resolve() != ffmpeg.resolve():
                fail(
                    f"ffmpeg path = {caps.get('ffmpegPath')!r}, want {ffmpeg}"
                )
            if caps.get("ffprobeSource") != "bundled":
                fail(f"ffprobe source = {caps.get('ffprobeSource')!r}, want bundled")
            formats = {
                item["id"]: item["available"]
                for item in caps.get("outputFormats", [])
            }
            missing = [
                name
                for name in ("mp3", "m4a", "flac", "wav", "ogg")
                if not formats.get(name)
            ]
            if missing:
                fail(f"bundled ffmpeg is missing output formats: {missing}")

            inspect = request_json(
                base_url, token, "/api/v1/tools/inspect", {"path": str(input_wav)}
            )
            if inspect.get("durationMs", 0) <= 0 or not inspect.get("audioTracks"):
                fail(f"ffprobe inspection failed: {inspect}")

            output_dir = temp_dir / "out"
            enqueued = request_json(
                base_url,
                token,
                "/api/v1/tools/jobs",
                {
                    "kind": "convert",
                    "inputs": [str(input_wav)],
                    "outputDir": str(output_dir),
                    "options": {
                        "format": "mp3",
                        "bitrateKbps": 192,
                        "sampleRate": 44100,
                        "channels": "mono",
                    },
                },
            )
            jobs = enqueued.get("jobs", [])
            if len(jobs) != 1:
                fail(f"enqueue returned no job: {enqueued}")
            job_id = jobs[0]["id"]
            deadline = time.time() + 60
            job = jobs[0]
            while time.time() < deadline:
                listing = request_json(base_url, token, "/api/v1/tools/jobs")
                job = next(
                    (item for item in listing.get("jobs", []) if item["id"] == job_id),
                    None,
                )
                if job is None:
                    fail("job disappeared from queue")
                if job["status"] in ("done", "failed", "canceled"):
                    break
                time.sleep(0.2)
            if job["status"] != "done":
                fail(f"conversion did not finish: {job}")
            output = Path(job["output"])
            if not output.is_file() or output.stat().st_size < 500:
                fail(f"converted output is missing or empty: {output}")
            inspected = request_json(
                base_url, token, "/api/v1/tools/inspect", {"path": str(output)}
            )
            if inspected.get("durationMs", 0) <= 0:
                fail(f"ffprobe cannot inspect the converted file: {inspected}")
            print(
                "bundle smoke ok: "
                f"ffmpeg {caps.get('ffmpegVersion')} ({caps['ffmpegSource']}), "
                f"path={caps['ffmpegPath']}, output={output.stat().st_size} bytes"
            )
        except Exception:
            if logs:
                print("core stderr:\n" + "\n".join(logs[-30:]), file=sys.stderr)
            raise
    finally:
        if process is not None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
        shutil.rmtree(temp_dir, ignore_errors=True)
        shutil.rmtree(empty_path, ignore_errors=True)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
