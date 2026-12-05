# MyConverter

A native Apple-platform media converter for **macOS, iPhone, and iPad** with batch video, audio, and image conversion plus an on-device Apple Intelligence **Studio** workspace for multi-step media and document workflows.

Combining native Apple frameworks (`AVFoundation`, `VideoToolbox`, `ImageIO`, `Vision`, `SoundAnalysis`, `Speech`, `PDFKit`, `FoundationModels`) with an LGPL-compliant `ffmpeg` build, MyConverter delivers hardware-accelerated conversion and broad format coverage—all running locally on your device.

## Key Features

### Batch Media Conversion (Video · Audio · Image)
- **Video**: MP4, MOV, M4V, MKV (Matroska), WebM, AVI, FLV, 3GP, MPEG-TS, Ogg Video, GIF
- **Audio**: M4A, MP3, WAV, FLAC, Ogg, Opus, AAC, AIFF, CAF, MKA (including audio extraction from video)
- **Image**: PNG, JPEG, HEIC, WebP, AVIF, GIF, APNG, JPEG XL, JPEG 2000, TIFF, BMP (with animated GIF/WebP/APNG preservation)
- **Workflow & Ergonomics**:
  - Per-file estimated output size preview and live metadata badges (codec, resolution, HDR, alpha channel)
  - Drag and drop (including recursive folder import), macOS Finder "Open With", and keyboard shortcuts
  - iOS/iPadOS Photo Library (`PhotosUI`) and Files integration, continued background conversion, and instant import via Share Extension

### Studio (Apple Intelligence Autonomous Workspace)
- An on-device `FoundationModels` agent interprets natural-language prompts and chains multiple native tools to complete complex media and document pipelines.
- **Video & Audio Editing**: Automatic silence removal (jump-cut), target file size (MB) compression, trim/split/merge/speed/reverse/boomerang, 9:16 reframe and crop, subtitle burn-in, logo/text overlays, scene detection and highlight clips, voice enhancement, sound event classification, iPhone ringtone (`.m4r`) export, and waveform videos
- **Image & Vision AI**: Background removal and portrait bokeh blur, face mosaic and sensitive-text redaction, perspective document scanning, horizon straightening, 2x/4x upscaling, similar-photo grouping and best-shot selection, collages, stitching, slideshows, app icon sets, mockups, and QR/barcode generation
- **Documents, Text & Visuals**: Vision OCR, speech transcription and `.srt` subtitle generation, PDF merge/split/rotate/watermark/sign/encrypt/decrypt/searchable OCR PDF/Dark Mode PDF, CSV/JSON data analysis, charts, slide decks, checklists, invoices, `.ics`/`.vcf` export, and ZIP archiving/extraction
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
- **Apple Intelligence**: On-device `FoundationModels` powers the Studio autonomous agent and Smart Presets on eligible devices with Apple Intelligence enabled; deterministic fallbacks handle environments where it is unavailable.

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
