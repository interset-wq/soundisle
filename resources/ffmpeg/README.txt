Bundled FFmpeg (LGPL builds)
============================

Soundisle desktop packages ship standalone ffmpeg and ffprobe executables under
ffmpeg/bin/, plus the license and provenance files in this directory. They are
not linked into Soundisle; the Go core runs them as child processes and falls
back to ffmpeg on PATH when the bundled copies are removed.

Windows x64 and Linux x64
-------------------------
Source: BtbN/FFmpeg-Builds, release tag autobuild-2026-12-20-12-53.
Version: FFmpeg n9.1-55-g7b14643730 (commit 7b146437302f8fa39c94e26a088cc1b9ca0483fc).
Variant: lgpl (configured without --enable-gpl, --enable-nonfree, libx264 or libx265).
License: GNU Lesser General Public License v3 or later; see LICENSE.txt.

  https://github.com/BtbN/FFmpeg-Builds/releases/tag/autobuild-2026-12-20-12-53
  https://github.com/FFmpeg/FFmpeg/tree/7b146437302f8fa39c94e26a088cc1b9ca0483fc

Windows archive:
  ffmpeg-n9.1-55-g7b14643730-win64-lgpl-9.1.zip
  sha256 73d47bd4e22331c0512db0c772e449aec9c623d70dbc94fe8fc4981cabe5204c

Linux archive:
  ffmpeg-n9.1-55-g7b14643730-linux64-lgpl-9.1.tar.xz
  sha256 55cfe5680ac9c1319e11d7f1023e88fd5e7c8d3dfbcb8e50ea419a7785fe0a31

Linux arm64 archive:
  ffmpeg-n9.1-55-g7b14643730-linuxarm64-lgpl-9.1.tar.xz
  sha256 e74c562b706e12e00b62430942608bd8023e19e631c0b6674ee85e8547d0ffd2

macOS universal (arm64 + x86_64)
--------------------------------
Source: dfloresc/ffmpeg-macos-builds, release tag v9.0.1-1 (lgpl variants).
Version: FFmpeg 9.0.1 with LAME 4.0, Opus 1.6.1, dav1d 1.5.4, libvpx 1.17.0 and libaom 3.15.0.
License: GNU LGPL v2.1 or later for FFmpeg; component licenses are in LICENSES/.
Builds use no GPL or nonfree code. The two architecture archives are merged with
lipo into universal executables and dylibs.

  https://github.com/dfloresc/ffmpeg-macos-builds/releases/tag/v9.0.1-1
  https://github.com/dfloresc/ffmpeg-macos-builds/tree/e95a80ee4eeaf8bdb4f208ccbc1952eb79e0b08a

arm64 archive:
  ffmpeg-9.0.1-1-lgpl-macos-arm64.tar.xz
  sha256 d0ea5ea43a5adfa5d01d4137c9e5a61728b800a812f12917a26fd7af0c14c03a

x86_64 archive:
  ffmpeg-9.0.1-1-lgpl-macos-x86_64.tar.xz
  sha256 d63ad731cbf1eb71c2055130fedfbd7e49edd60a9815ab763e72ba802c1ac666

Corresponding source
--------------------
The exact FFmpeg sources and build scripts for each build are available at the
release and repository URLs above. The Windows, Linux and macOS archives are
unmodified upstream binaries; the only transformation on macOS is lipo merging
the per-architecture Mach-O files.
