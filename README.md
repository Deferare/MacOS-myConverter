# MyConverter

A native Apple-platform media converter for **macOS, iPhone, and iPad** with batch video, audio, and image conversion plus an on-device Apple Intelligence **Studio** workspace for natural-language media conversion and FFmpeg pipelines.

Combining native Apple frameworks (`AVFoundation`, `VideoToolbox`, `ImageIO`, `Vision`, `SoundAnalysis`, `FoundationModels`) with an LGPL-compliant `ffmpeg` build, MyConverter delivers hardware-accelerated conversion and broad format coverage—all running locally on your device.

## Key Features

### Batch Media Conversion (Video · Audio · Image)
- **Video**: MP4, MOV, M4V, MKV (Matroska), WebM, AVI, FLV, 3GP, MPEG-TS, Ogg Video, GIF
- **Audio**: M4A, MP3, WAV, FLAC, Ogg, Opus, AAC, AIFF, CAF, MKA (including audio extraction from video)
- **Image**: PNG, JPEG, HEIC, WebP, AVIF, GIF, APNG, JPEG XL, JPEG 2000, TIFF, BMP (with animated GIF/WebP/APNG preservation)
- **Workflow & Ergonomics**:
  - Per-file estimated output size preview and live metadata badges (codec, resolution, HDR, alpha channel)
  - Drag and drop (including recursive folder import), macOS Finder "Open With", and keyboard shortcuts
  - iOS/iPadOS Photo Library (`PhotosUI`) and Files integration, continued background conversion, and instant import via Share Extension

### Studio (Apple Intelligence Media & FFmpeg Assistant)
- Powered by a pure single-session on-device `FoundationModels` agent (`LanguageModelSession.DynamicProfile` + `Tool`) with zero hardcoded keyword routing, live FFmpeg encoding progress (`-progress pipe:1`), automatic output self-verification, FFmpeg spec & size-delta step traces, and interactive clarification pills.
- **Universal FFmpeg Pipelines**: Lean core conversion (`runCustomFFmpeg`) and advanced pipelines (`runAdvancedFFmpeg`) supporting wide container/codec output (`mp4`, `mov`, `mkv`, `webm`, `avi`, `flv`, `wmv`, `mxf`, `3gp`, `ts`, `gif`, `apng`, `mp3`, `m4a`, `m4r`, `wav`, `flac`, `opus`, `ogg`, `aiff`, `caf`, `ac3`, `srt`, `vtt`, `ass`), ProRes (`Proxy`/`LT`/`422`/`HQ`/`4444`) and H.264/HEVC profiles, multi-input `-filter_complex`, explicit `-map` stream selection, soft subtitle muxing with ISO language tags, `-itsoffset` audio/subtitle sync delay, HDR-to-SDR tone-mapping, container metadata tagging/stripping, and album cover art embedding.
- **Video & Audio Editing**: 2-pass automatic black-bar letterbox cropping (`cropdetect`), lossless keyframe segment splitting (`-f segment -c copy`), silence jump-cut, target MB compression, trim/split/merge/speed/reverse/boomerang, 9:16 reframe and crop, subtitle burn-in, logo/text overlays, voice enhancement, loudness normalization, iPhone ringtone (`.m4r`) export, and waveform PNG/video rendering.
- **Image Conversion & Composition**: Format conversion and resizing (`WebP`, `PNG`, `JPEG`, `HEIC`, `AVIF`), smart crop and aspect-fit padding, background removal to transparent PNG, 2x/4x upscaling, auto-enhance/filters, horizon straightening, margin trimming, EXIF/GPS stripping, watermarks, App Icon sets, and multi-image PDF/GIF/collage/slideshow composition.
- **Media Inspection & Packaging**: Exact FFmpeg stream/track/language/chapter inspection (`inspectStreams`), objective `SSIM`/`PSNR` video quality comparison, photo EXIF/GPS inspection, side-by-side file comparison, SHA-256 checksums, ZIP archive/extract, and batch file renaming.
- **Smart Presets**: Describe your goal in natural language inside the conversion tabs to configure output options automatically or ask about queued files and compatibility warnings.

### Siri, Shortcuts (App Intents) & Share Extension
- **App Intents & App Shortcuts**: Run video, image, and audio conversions, smart conversion, target-size compression, active queue controls, and Studio agent prompts directly from Siri and Shortcuts.
- **Siri AI App Skills**: Includes 7 domain skill bundles under `MyConverter/SiriAISkills/Skills.skillsbundle`.
- **Share Extension (iOS/iPadOS)**: Send media files or folders directly from Photos, Files, or other apps into MyConverter with automatic media-tab routing.

### Localization
Localized into **10 languages** via String Catalogs (`Localizable.xcstrings`, `AppShortcuts.xcstrings`, `InfoPlist.xcstrings`):
- English (`en`), Korean (`ko`), Japanese (`ja`), Simplified Chinese (`zh-Hans`), Traditional Chinese (`zh-Hant`), German (`de`), Spanish (`es`), French (`fr`), Italian (`it`), Portuguese (`pt-BR`)

## Requirements

- **Swift**: 6.0
- **macOS**: 26.0+ (bundled `arm64` FFmpeg for Apple Silicon)
- **iOS / iPadOS**: 26.0+
- **Apple Intelligence**: On-device `FoundationModels` (macOS 27 / iOS 27 `DynamicProfile` + `Tool`) powers the Studio media & FFmpeg assistant on eligible devices with Apple Intelligence enabled; Smart Presets in the conversion tabs include deterministic fallbacks where unavailable.

## Targets

All five targets live in a single Xcode project (`MyConverter/MyConverter.xcodeproj`):

- `MyConverter`: macOS app combining native Apple frameworks with a bundled `ffmpeg` binary.
- `MyConverteriPad`: Universal iPhone and iPad app combining `AVFoundation`/`AVAssetWriter` hardware pipelines with the in-process `FFmpeg-iOS` bridge.
- `MyConverterShareExtension`: iOS/iPadOS Share Extension for importing shared files and folders into the host app.
- `MyConverterCore`: Shared macOS/iOS core framework (FFmpeg runtime, bridge, encoding, parsing, staging, output path allocation, batch planner, concurrency/caching, platform services).
- `MyConverterCoreTests`: Unit test suite for `MyConverterCore` built with Swift Testing.

## Project Structure

```text
.
├── MyConverter/
│   ├── MyConverter.xcodeproj     # macOS · iOS/iPadOS · ShareExtension · Core · Tests project
│   ├── MyConverter/              # macOS app & shared app layer
│   │   ├── App/                  # macOS entry point, root view, menu commands
│   │   ├── ViewModels/           # @Observable ContentViewModel, StudioAgent, StudioWorkspaceModel, StudioNativeEngines
│   │   ├── Engines/              # Video/Image engines, iOS AVAssetWriter pipelines, SmartPresetAssistant
│   │   ├── Models/               # Video/Audio/Image format catalogs, codec options, settings models
│   │   ├── Intents/              # Siri & Shortcuts App Intents, App Shortcuts, Spotlight entity indexing
│   │   └── Views/                # About, Converter, FileList, Shared, Studio (Liquid Glass UI)
│   ├── MyConverterCore/          # Shared macOS & iOS core framework
│   │   ├── FFmpeg/               # FFmpeg runtime, bridge, encoding, parsing, staging
│   │   ├── Files/                # Output path allocation, file utilities, security-scoped access
│   │   ├── Batch/                # Batch conversion types & source selection planner
│   │   ├── Concurrency/          # LRU cache, in-flight deduplication, process runner
│   │   └── Platform/             # Platform services, output coordinators, thumbnails, signposts
│   ├── MyConverteriOS/           # iPhone & iPad specific layer
│   │   ├── App/                  # iOS/iPadOS entry point, root views, layout helpers
│   │   ├── Views/                # About, Converter, FileList views
│   │   └── PhotoLibrary/         # PhotosUI picker & temporary import support
│   ├── MyConverterShareExtension/# iOS/iPadOS Share Extension
│   ├── SiriAISkills/             # App Skills bundle (Skills.skillsbundle)
│   └── Scripts/                  # macOS ffmpeg embedding & GPL guard script
├── MyConverterCoreTests/         # Core unit tests (encoding, size estimation, parsing, concurrency, etc.)
├── Tools/ffmpeg/                 # LGPL + BSD static FFmpeg build script & macOS binary
└── PRIVACY.md                    # Privacy Policy
```

## Encoding & Quality Policy (LGPL-Focused)

- **Auto Mode Defaults**: Prefers lossless stream copy (`-c copy`) or lossless passthrough whenever container/codec compatibility allows and no resize or filter re-encoding is required.
- **Video**: Uses VideoToolbox hardware encoders (`h264_videotoolbox`, `hevc_videotoolbox`, ProRes, etc.) alongside LGPL/BSD-compatible software encoders (`libvpx`, `libsvtav1`, etc.), preserving 10-bit SDR/HDR where supported and applying HDR-to-SDR tone mapping (with `zscale` fallback) for non-HDR targets. GPL-only encoders such as `libx264` are excluded from the default path.
- **Audio**: Preserves lossless PCM bit depth (including 32-bit float headroom) and cover art mapping.
- **Image**: Combines `ImageIO` and `ffmpeg` for animated GIF/WebP/APNG, alpha channel and Display P3 fidelity, and lossless passthrough.

## Bundling `ffmpeg` (macOS)

The macOS app embeds an `arm64` `ffmpeg 9.1` binary built with a strict LGPL + permissive BSD static profile. See [`Tools/ffmpeg/README.md`](Tools/ffmpeg/README.md) for full build details and static library verification.

1. Build `Tools/ffmpeg/ffmpeg` using `Tools/ffmpeg/build_ffmpeg_lgpl.sh` (or place a compatible LGPL binary there).
2. Ensure execute permission is set (`chmod +x Tools/ffmpeg/ffmpeg`).
3. During Xcode builds, the `Embed ffmpeg` Build Phase (`MyConverter/Scripts/EmbedFFmpegInApp.sh`) verifies the binary is not GPL-enabled and copies it to `MyConverter.app/Contents/Resources/ffmpeg`.
4. At runtime, the app searches bundle locations (`Contents/Resources/ffmpeg`, `Contents/Resources/bin/ffmpeg`, `Contents/MacOS/ffmpeg`) first, falling back to `ffmpeg` on `PATH` only if no bundled binary is found.

## Building & Testing

### Resolve Swift Package Dependencies
```sh
xcodebuild -resolvePackageDependencies \
  -project MyConverter/MyConverter.xcodeproj \
  -scheme MyConverteriPad
```

### Build for macOS
```sh
xcodebuild -project MyConverter/MyConverter.xcodeproj \
  -scheme MyConverter \
  -destination 'platform=macOS' build
```

### Build for iPhone & iPad (In-Process iOS FFmpeg Bridge)
On iOS and iPadOS, MyConverter does not spawn external processes; instead it invokes `FFmpeg_main` in-process through the `FFmpegSupport` bridge provided by the `FFmpeg-iOS` Swift Package.

```sh
# iPhone Simulator
xcodebuild -project MyConverter/MyConverter.xcodeproj \
  -scheme MyConverteriPad \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.4' build

# iPad Simulator
xcodebuild -project MyConverter/MyConverter.xcodeproj \
  -scheme MyConverteriPad \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M5),OS=26.4' build
```

### Run Core Unit Tests
```sh
xcodebuild test \
  -project MyConverter/MyConverter.xcodeproj \
  -scheme MyConverterCore \
  -destination 'platform=macOS'
```

## Privacy & Licensing

- **Privacy Policy**: MyConverter does not collect personal data or upload files to external servers—all media conversion and on-device AI processing occur locally. See [`PRIVACY.md`](PRIVACY.md) for details.
- **FFmpeg (macOS)**: The bundled binary targets an LGPL v2.1+ profile statically linking `libmp3lame` (LGPL v2+), `libogg`, `libvorbis`, `libopus`, `libwebp`, `libvpx`, `dav1d`, `SVT-AV1` (BSD 2/3-Clause), and `zimg` (WTFPL). Verify actual build flags (`--enable-gpl` disabled) and license notices before public or commercial distribution.
- **FFmpeg-iOS (iOS/iPadOS)**: Depends on [`FFmpeg-iOS`](https://github.com/kewlbear/FFmpeg-iOS.git) and [`FFmpeg-iOS-Support`](https://github.com/kewlbear/FFmpeg-iOS-Support.git) (LGPL v2.1+). Ensure compliance with LGPL attribution and source-availability requirements when distributing.
