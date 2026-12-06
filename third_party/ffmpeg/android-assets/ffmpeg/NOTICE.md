# FFmpeg AV3A tools for Android

The Android Beta ARM64 build packages two FFmpeg 9.1 programs as executable
native-library files. The programs run as separate processes. They decode a
selected official AV3A recording and use lossless FLAC to deliver discrete
channels to the existing player. Android owns spatialization and output routing.

- [FFmpeg 9.1 source archive](https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz)
- [Peter Ross's AVS3-P3 decoder patch](https://code.ffmpeg.org/FFmpeg/FFmpeg/pulls/25207)
- The source archive and local patch hashes are pinned in
  `tool/build_android_vivid_decoder.ps1`. Build with Android NDK r28c and an
  MSYS2 shell with GNU Make, GCC and diffutils available.
- License is LGPL 2.1 or later. See `COPYING.LGPLv2.1`.

The decoder carries no NetEase account data and reads its input from a private
temporary file. The Android build script enables local file and pipe protocols.
