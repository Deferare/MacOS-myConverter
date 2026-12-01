# Bundled ffmpeg

`MyConverter` copies `Tools/ffmpeg/ffmpeg` into the app bundle at build time:

- `MyConverter.app/Contents/Resources/ffmpeg`

Notes:

- Keep the filename exactly `ffmpeg`.
- Ensure it has execute permission (`chmod +x Tools/ffmpeg/ffmpeg`).
- The binary is `ffmpeg 9.1` for `arm64` targeting macOS 14.0+.
- The project targets a strict LGPL + permissive BSD static profile (no `--enable-gpl`, no third-party `.dylib` dependencies).

## Rebuild (LGPL + BSD Static Profile)

Use the helper script:

```sh
Tools/ffmpeg/build_ffmpeg_lgpl.sh
```

Optional version override:

```sh
Tools/ffmpeg/build_ffmpeg_lgpl.sh 9.1
```

By default (`ENABLE_MP3_ENCODER=1`, `ENABLE_BSD_CODECS=1`), the script downloads and builds static archives from source (bootstrapping temporary build tools inside a clean scratch directory if `cmake`, `meson`, `ninja`, or `pkg-config` are not installed on the host) and links them into `Tools/ffmpeg/ffmpeg`:

- `libmp3lame` (LGPL v2+) — MP3 encoding
- `libogg` & `libvorbis` (BSD-3-Clause) — Ogg / Vorbis audio encoding
- `libopus` (BSD-3-Clause) — Opus audio encoding
- `libwebp` (BSD-3-Clause) — static & animated WebP (`libwebp`, `libwebp_anim`)
- `libvpx` (BSD-3-Clause) — WebM / Matroska VP8 & VP9 (8/10-bit) encoding
- `dav1d` (BSD-2-Clause) — fast software AV1 video & AVIF decoding on all Macs (including M1/M2)
- `SVT-AV1` (BSD-2-Clause) — AV1 video & AVIF encoding (`libsvtav1`)
- `zimg` (WTFPL, LGPL-compatible) — high-quality scaling and colorspace/HDR→SDR conversion (`zscale` filter)
- Apple system frameworks (`VideoToolbox`, `AudioToolbox`, `AVFoundation`, `CoreImage`)

The script replaces `Tools/ffmpeg/ffmpeg` and validates:

- `-version` does not contain `--enable-gpl`
- `-L` reports `GNU Lesser General Public License`
- `otool -L` links exclusively against macOS `/System/Library/` and `/usr/lib/` libraries
- Required static encoders and decoders (`libmp3lame`, `libopus`, `libvorbis`, `libwebp`, `libwebp_anim`, `libvpx`, `libvpx-vp9`, `libsvtav1`, `libdav1d`) are present

## Build-time GPL guard

`MyConverter/Scripts/EmbedFFmpegInApp.sh` refuses to embed a GPL FFmpeg binary by default.

To bypass intentionally (not recommended for App Store release), set:

```sh
ALLOW_GPL_FFMPEG=1
```
