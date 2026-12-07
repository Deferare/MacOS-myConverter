import AppIntents
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - On-Device NaturalLanguage Detector

enum StudioLanguageDetector {
    nonisolated static func bcp47LanguageCode(for text: String) -> String {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(1_000)))
        switch recognizer.dominantLanguage {
        case .korean: return "ko-KR"
        case .english: return "en-US"
        case .japanese: return "ja-JP"
        case .simplifiedChinese: return "zh-CN"
        case .traditionalChinese: return "zh-TW"
        case .spanish: return "es-ES"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .italian: return "it-IT"
        case .portuguese: return "pt-BR"
        default:
            return Locale.preferredLanguages.first ?? "en-US"
        }
    }
}

// MARK: - Multi-Turn Conversational Memory

nonisolated struct StudioAgentTurnMemory: Sendable {
    let userPrompt: String
    let actionLabel: String
    let summary: String
    let outputFilenames: [String]
    let textSnippet: String?
}

// MARK: - On-Device LanguageModel Provider (100% Local, Zero Cloud / Zero PCC)

#if canImport(FoundationModels)
/// Local-only model provider built on Apple's `LanguageModel` protocol.
/// Defaults to Apple's on-device `SystemLanguageModel.default` with zero network or
/// Private Cloud Compute usage, while providing a clean protocol seam for future local
/// on-device `LanguageModel` backends (e.g. `MLXLanguageModel` or `CoreAILanguageModel`).
enum StudioOnDeviceModelProvider {
    nonisolated static var primaryModel: SystemLanguageModel {
        SystemLanguageModel.default
    }

    /// On-device model configured with `.permissiveContentTransformations` guardrails
    /// for summarizing, translating, or transforming user-supplied media transcripts,
    /// OCR text, and documents without false-positive refusals. Still 100% local.
    nonisolated static var permissiveContentModel: SystemLanguageModel {
        let permissive = SystemLanguageModel(
            useCase: .general,
            guardrails: .permissiveContentTransformations
        )
        if case .available = permissive.availability {
            return permissive
        }
        return SystemLanguageModel.default
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var localLanguageModel: any LanguageModel {
        SystemLanguageModel.default
    }

    nonisolated static var contextSizeTokens: Int {
        primaryModel.contextSize
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsVisionInput: Bool {
        primaryModel.capabilities.contains(.vision)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsReasoning: Bool {
        primaryModel.capabilities.contains(.reasoning)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var supportsToolCalling: Bool {
        primaryModel.capabilities.contains(.toolCalling)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static var isAdvancedOnDeviceVariant: Bool {
        primaryModel.variant == .coreAdvanced3
    }

    nonisolated static func verifyAvailability() throws {
        switch primaryModel.availability {
        case .available:
            return
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                throw StudioAgentError.deviceNotEligible
            case .appleIntelligenceNotEnabled:
                throw StudioAgentError.appleIntelligenceNotEnabled
            case .modelNotReady:
                throw StudioAgentError.modelNotReady
            @unknown default:
                throw StudioAgentError.modelUnavailable(String(describing: reason))
            }
        }
    }

    nonisolated static func makeSession(
        model: SystemLanguageModel = .default,
        instructions: String
    ) -> LanguageModelSession {
        LanguageModelSession(model: model, instructions: instructions)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static func makeSession<M: LanguageModel>(
        model: M,
        instructions: String
    ) -> LanguageModelSession {
        LanguageModelSession(model: model, dynamicInstructions: Instructions(instructions))
    }

    nonisolated static func makeSession(
        model: SystemLanguageModel = .default,
        tools: [any Tool],
        instructions: String
    ) -> LanguageModelSession {
        LanguageModelSession(model: model, tools: tools, instructions: instructions)
    }

    @available(iOS 27.0, macOS 27.0, *)
    nonisolated static func makeDynamicSession<P: LanguageModelSession.DynamicProfile>(
        profile: sending P
    ) -> LanguageModelSession {
        LanguageModelSession(profile: profile)
    }
}
#endif

// MARK: - Studio Media Domains & Single-Source-of-Truth Capability Registry

nonisolated enum StudioMediaKind: String, Hashable, Sendable {
    case video
    case audio
    case image
    case pdf
    case zip
    case text
}

/// On-demand Apple native, media, document, speech & creative tool domains mounted dynamically via `DynamicProfile`.
/// Zero keyword routing: the on-device model decides autonomously when to load or swap any domain.
nonisolated enum StudioMediaDomain: String, CaseIterable, Hashable, Sendable {
    case videoEdit
    case videoVisual
    case imageEdit
    case proColorAndRAW
    case visionMedia
    case audioEdit
    case proAudioDSP
    case mediaCompose
    case pdfTools
    case documentAndText
    case speechAndSubtitles
    case creativeAnd3D
    case archiveAndRename
    case presetsAndBatch
    case mediaAILab
    case designAndMotionLab
    case devAndDataLab
    case knowledgeAndResearchLab
    case templatesAndUtilities
}

nonisolated struct StudioToolDescriptor: Sendable {
    let id: String
    let toolName: String
    let domain: StudioMediaDomain? // nil = core tool always mounted in Tier 1
    let supportedKinds: Set<StudioMediaKind>
    let minFileCount: Int
    let agentCatalogSummary: String
    let suggestionCapabilityLine: String
}

/// Single Source of Truth synchronizing:
/// 1) `activateMediaToolkit` domain catalog & `DynamicInstructions`
/// 2) `suggestInitialPrompts`
/// 3) `suggestLiveCompletions`
/// 4) `suggestFollowUpPrompts`
/// 5) `enhancePrompt`
/// Any tool or domain added/changed here automatically stays in sync across agent & suggestions.
enum StudioCapabilityRegistry {
    nonisolated static let descriptors: [StudioToolDescriptor] = [
        // --- Tier 1 Core Tools (always mounted) ---
        StudioToolDescriptor(
            id: "core-transcode",
            toolName: "transcodeMedia",
            domain: nil,
            supportedKinds: [.video, .audio, .image, .text],
            minFileCount: 1,
            agentCatalogSummary: "Unified FFmpeg, VideoToolbox, AudioToolbox & ImageIO converter: any video/audio/image container (MP4, MOV, M4V, MKV, WebM, AVI, FLV, WMV, MXF, 3GP, TS, high-quality/transparent palette GIF, animated WebP, APNG, MP3, M4A, M4R, AAC, WAV, FLAC, Opus, OGG, AIFF, CAF, AC3, PNG, JPG, WebP, HEIC, HEIF, AVIF, TIFF, BMP), hardware codecs/profiles (H.264/HEVC VideoToolbox, 10-bit HDR preserve, alpha-channel ProRes 4444/HEVC/VP9/GIF/APNG, VP9, AV1, AudioToolbox AAC/ALAC, lossless video+audio stream copy), targetSizeMB auto-bitrate (video & audio), quality/bitrate/FPS/sample-rate/channels/trim, -vf/-af/-filter_complex, -map tracks, subtitle extract/soft-mux, sync delay (-itsoffset), HDR-to-SDR tone-mapping, metadata tags/strip, and cover art.",
            suggestionCapabilityLine: "Format & FFmpeg/VideoToolbox/AudioToolbox/ImageIO: convert or losslessly remux any video/audio/image container (MP4, MOV, M4V, MKV, WebM, AVI, TS, high-quality/transparent GIF, animated WebP, APNG, MP3, M4A, M4R, AAC, WAV, FLAC, Opus, OGG, AIFF, CAF, PNG, JPEG, WebP, HEIC, AVIF, TIFF, BMP), select codecs/profiles (H.264, HEVC, 10-bit HDR preserve, alpha-channel ProRes 4444/HEVC/VP9, VP9, AV1, AudioToolbox AAC/ALAC), compress video or audio under target MB, adjust quality/bitrate/FPS/sample-rate/channels, HDR-to-SDR tone-mapping, extract or soft-mux subtitles (.srt/.vtt/.ass), adjust sync delay, edit/strip metadata, and embed cover art."
        ),
        StudioToolDescriptor(
            id: "core-inspect",
            toolName: "inspectOrCompareMedia",
            domain: nil,
            supportedKinds: [.video, .audio, .image, .pdf, .zip, .text],
            minFileCount: 1,
            agentCatalogSummary: "Inspect codecs/resolution/HDR/duration, exact FFmpeg stream indices (0:v:0, 0:a:0, 0:s:0) & chapters, objective SSIM/PSNR video quality comparison (2 videos), photo EXIF/GPS telemetry, semantic content tags, file comparison, format compatibility, and SHA-256 checksums.",
            suggestionCapabilityLine: "Inspection & Quality: inspect codecs/resolution/HDR/streams/tracks/chapters, measure SSIM/PSNR quality between 2 videos, inspect photo EXIF/GPS details, check format compatibility, compare files, or compute SHA-256 checksums."
        ),
        // --- Tier 2 Dynamic Domains (loaded autonomously by the model via activateMediaToolkit) ---
        StudioToolDescriptor(
            id: "domain-video-edit",
            toolName: "editVideoTimeline / styleAndMixVideo",
            domain: .videoEdit,
            supportedKinds: [.video, .audio, .image, .text],
            minFileCount: 1,
            agentCatalogSummary: "videoEdit (`editVideoTimeline`, `styleAndMixVideo`): AVFoundation/CoreImage/FFmpeg editing — trim, lossless keyframe split, equal clips, jump-cut silence removal, compress under target MB, speed/loop/reverse/boomerang, fade in/out, remux, GIF, merge, mute, auto-crop black bars, GPU filters, text/logo/subtitle burn-in, rotate/flip, 9:16/1:1/4:5/16:9 reframe or crop, split-screen, PiP, mux audio, mix BGM, or 2.5D depth-parallax video.",
            suggestionCapabilityLine: "Video Editing (AVFoundation/CoreImage): auto-crop black bars, lossless keyframe split, jump-cut silent pauses, compress under target MB, trim, split, speed/loop/reverse/boomerang, GPU filters, fade in/out, text/logo/subtitle burn-in, mute, rotate/flip, reframe/crop 9:16 or 1:1, merge, split-screen, PiP, replace audio or mix BGM, and 2.5D depth-parallax video."
        ),
        StudioToolDescriptor(
            id: "domain-video-visual",
            toolName: "extractVideoVisuals",
            domain: .videoVisual,
            supportedKinds: [.video],
            minFileCount: 1,
            agentCatalogSummary: "videoVisual (`extractVideoVisuals`): Vision FeaturePrint scene/slide cut detection, interactive HTML storyboard, AI best thumbnail & smart thumbnail pack, highlight clip extraction, cover title thumbnail, frame capture at timestamp, multi-frame extraction, and storyboard grid.",
            suggestionCapabilityLine: "Video Visuals (Vision): detect scene/slide cuts, pick AI sharpest thumbnail or thumbnail pack, extract highlight clip, design cover title thumbnail, capture frame at timestamp, or build video storyboard."
        ),
        StudioToolDescriptor(
            id: "domain-image-edit",
            toolName: "transformImages / styleImages",
            domain: .imageEdit,
            supportedKinds: [.image],
            minFileCount: 1,
            agentCatalogSummary: "imageEdit (`transformImages`, `styleImages`): ImageIO/CoreImage/Metal editing — resize/convert (WebP/PNG/JPEG/HEIC/AVIF), smart crop or aspect-fit pad, rotate/flip, filters, pro auto-enhance, 2x/4x Metal upscale, trim margins, straighten horizon, strip EXIF/GPS, remove/blur/replace background color, extract transparent handwritten signature PNG, extract animated GIF/APNG frames, encode image as Base64 Data URI (toBase64DataURI), text/tiled/logo watermark, App Icon set ZIP, social crop pack, circular avatar, rounded corners, grid split, polaroid/border/mockup frame, ID photo sheet, die-cut stickers, or retro film date stamp.",
            suggestionCapabilityLine: "Image Editing (ImageIO/CoreImage/Metal): resize/convert (WebP, PNG, JPEG, HEIC, AVIF), smart crop or pad (1:1, 16:9, 9:16, 4:5), rotate/flip, auto-enhance/filters, 2x/4x Metal upscale, trim margins, straighten horizon, strip EXIF/GPS, remove/blur/replace background, extract transparent signature, encode Base64 Data URI, watermark/logo, App Icon set, extract animated frames, social crop pack, avatar/rounded corners/grid split, polaroid/border/mockup frame, ID photo sheet, die-cut stickers, or film date stamp."
        ),
        StudioToolDescriptor(
            id: "domain-pro-color-raw",
            toolName: "proColorAndRAW",
            domain: .proColorAndRAW,
            supportedKinds: [.image, .video],
            minFileCount: 1,
            agentCatalogSummary: "proColorAndRAW (`proColorAndRAW`): Pro imaging & color — Camera RAW development (Display P3/EV/presets), 3D .cube cinematic LUT extraction & GPU color grading, ICC color profile inspect/convert (Display P3/sRGB/CMYK), macOS dynamic Light/Dark HEIC wallpaper, Vision-aligned computational long exposure, cinematic depth bokeh, brightness/contrast/saturation grading, selective color pop, studio portrait backdrop, product studio packshot, dominant color palette PNG/HEX, SVG vectorization, and creative CoreImage styles (duotone/vintage film/tilt-shift/pixel art/comic/line-art).",
            suggestionCapabilityLine: "Pro Color, RAW & CoreImage Metal: develop Camera RAW (DNG/CR3/NEF/ARW), extract or apply 3D .cube cinematic LUT, inspect/convert ICC color space (Display P3, sRGB, CMYK), create macOS dynamic Light/Dark HEIC wallpaper, blend computational long exposure, apply cinematic depth bokeh, fine-tune brightness/contrast/saturation, selective color pop, studio backdrop, product packshot, extract color palette, vectorize to SVG, or apply duotone/vintage film/tilt-shift styles."
        ),
        StudioToolDescriptor(
            id: "domain-vision-media",
            toolName: "visionMedia",
            domain: .visionMedia,
            supportedKinds: [.image, .video, .pdf, .text],
            minFileCount: 0,
            agentCatalogSummary: "visionMedia (`visionMedia`): Apple Vision AI — 1-click Privacy Shield (anonymize faces + redact sensitive text + scrub EXIF/GPS), face blur/mosaic, sensitive text redaction, best-shot curation & similar/duplicate photo clustering, Vision aesthetics & quality report, separate individual foreground subjects to transparent PNGs, QR/barcode scan, QR/barcode/Wi-Fi QR card generation (works even with 0 files), document perspective scan/deskew, image scene classification, and Vision OCR text extraction (images/videos/PDFs).",
            suggestionCapabilityLine: "Apple Vision AI: 1-click Privacy Shield (blur faces + redact sensitive text + scrub EXIF/GPS), face blur/mosaic, pick best shots or find similar/duplicate photos, evaluate photo aesthetics/quality, separate individual foreground subjects, scan or generate QR/barcodes/Wi-Fi QR cards, deskew/scan documents, or run Vision OCR."
        ),
        StudioToolDescriptor(
            id: "domain-audio-edit",
            toolName: "editAudio",
            domain: .audioEdit,
            supportedKinds: [.audio, .video],
            minFileCount: 1,
            agentCatalogSummary: "audioEdit (`editAudio`): AVFoundation/SoundAnalysis audio editing — extract/convert (MP3/M4A/FLAC/WAV/Opus), iPhone .m4r ringtone, trim, speed, loop, split, normalize loudness, trim silence, merge or DJ crossfade, volume/fade, enhance spoken voice clarity, LUFS/FFT spectrum analysis, SoundAnalysis event classification & highlight clip, waveform PNG/1080p video, and podcast preset.",
            suggestionCapabilityLine: "Audio Editing (AVFoundation/SoundAnalysis): extract/convert audio (MP3, M4A, FLAC, WAV, Opus), create iPhone ringtone (.m4r), trim, split, speed/loop, normalize loudness, trim silence, merge/crossfade, volume/fade, enhance voice clarity, analyze LUFS/FFT spectrum, classify sound events or extract sound highlight, and render waveform PNG/video."
        ),
        StudioToolDescriptor(
            id: "domain-pro-audio-dsp",
            toolName: "proAudioDSP",
            domain: .proAudioDSP,
            supportedKinds: [.audio, .video, .text],
            minFileCount: 1,
            agentCatalogSummary: "proAudioDSP (`proAudioDSP`): Accelerate vDSP / AVAudioEngine / CoreHaptics — broadcast/streaming LUFS audio mastering, STFT vocal & instrumental stem separation, HRTF binaural 3D spatial audio, forensic frequency spectrogram PNG, 32-band FFT beat-synced visualizer video, audio-to-MIDI transcription & MIDI-to-audio synthesis, CoreHaptics .ahap pattern, synced lyric video, and .lrc lyrics export.",
            suggestionCapabilityLine: "Pro Audio DSP (Accelerate vDSP / Spatial / CoreHaptics): LUFS streaming/broadcast mastering, separate vocal & instrumental stems, render 3D spatial binaural audio, generate forensic spectrogram PNG, create beat-synced visualizer video, convert audio↔MIDI, generate CoreHaptics .ahap pattern, or create synced lyric video/.lrc."
        ),
        StudioToolDescriptor(
            id: "domain-media-compose",
            toolName: "composeImages",
            domain: .mediaCompose,
            supportedKinds: [.image, .pdf, .audio],
            minFileCount: 2,
            agentCatalogSummary: "mediaCompose (`composeImages`): Combine 2+ images into multi-page PDF, 2x2/3x3 contact-sheet PDF, grid collage, before/after side-by-side comparison, vertical or horizontal stitch, animated GIF sequence, or 1080p slideshow MP4 (auto-muxing attached audio).",
            suggestionCapabilityLine: "Media Composition (2+ files): combine images into PDF, contact-sheet PDF, collage, side-by-side before/after comparison, vertical/horizontal stitch, animated GIF, or 1080p slideshow video."
        ),
        StudioToolDescriptor(
            id: "domain-pdf-tools",
            toolName: "editPDF",
            domain: .pdfTools,
            supportedKinds: [.pdf, .image],
            minFileCount: 1,
            agentCatalogSummary: "pdfTools (`editPDF`): PDFKit & Vision OCR suite — merge PDFs, compress PDF, render PDF pages to PNG/JPEG/HEIC, extract text or Vision OCR from scanned PDFs, embed searchable Vision OCR text layer into scanned PDFs (makeSearchablePDF), inspect PDF structure/metadata/TOC (inspectStructure), highlight keywords across PDF pages (highlightKeywords), stamp a signature image onto a PDF page (signWithImage), add header/footer text (addHeaderFooter), prepend a styled cover page (prependCoverPage), extract/split page ranges, reverse or remove pages, rotate pages, add page numbers, add text watermark, strip PDF metadata, convert to Dark Mode PDF, create 2-up landscape handout, and password-encrypt or decrypt PDF.",
            suggestionCapabilityLine: "PDF Tools (PDFKit & Vision OCR): merge or compress PDFs, render pages to PNG/JPEG/HEIC, extract text or OCR scanned pages, make scanned PDFs text-searchable, inspect PDF structure, highlight keywords, stamp a signature image, header/footer, or cover page, split/extract/rotate/remove pages, add page numbers or watermark, strip metadata, Dark Mode or 2-up handout PDF, or encrypt/decrypt with password."
        ),
        StudioToolDescriptor(
            id: "domain-document-text",
            toolName: "processDocuments",
            domain: .documentAndText,
            supportedKinds: [.text, .pdf, .image, .video, .audio],
            minFileCount: 0,
            agentCatalogSummary: "documentAndText (`processDocuments`): Read/search text or code, synthesize/summarize long extracted text via on-device Map-Reduce (analyzeLongText), find & replace text (findAndReplace), merge text documents (mergeTextDocs), generate unified .diff patch between 2 text/code files (unifiedDiff), analyze CSV/JSON statistics (analyzeData), document word/entity metrics (textMetrics), or sentiment & tone (sentimentTone), save AI-synthesized summary/note/report as .md/.txt/.pdf/.html (saveTextFile, works even with 0 files), redact sensitive PII in text docs (redactSensitiveDoc), convert documents to Markdown, create/convert Word (.docx), Excel (.xlsx), PowerPoint (.pptx), convert structured configs (JSON/YAML/TOML/CSV/XML/Plist), extract tables to CSV (extractTableToCSV), extract structured JSON or expense CSV ledger, AI document comparison & risk/action audit, publish eBook (.epub), SQLite report, encrypted vault, or clean scanned document image.",
            suggestionCapabilityLine: "Documents, Office & Data: read/search/find-replace/merge text, summarize long documents on-device, generate unified .diff patch, analyze CSV/JSON stats, document metrics, or sentiment/tone, redact sensitive PII, save summaries or reports as Markdown/TXT/PDF/HTML, convert to Markdown/DOCX/XLSX/PPTX/EPUB, transform JSON/YAML/TOML/CSV/XML/Plist, extract tables or expenses to CSV/JSON, compare or audit documents, export SQLite reports, clean document scans, or encrypt/decrypt files."
        ),
        StudioToolDescriptor(
            id: "domain-speech-subtitles",
            toolName: "speechAndSubtitles",
            domain: .speechAndSubtitles,
            supportedKinds: [.video, .audio, .text, .pdf, .image],
            minFileCount: 0,
            agentCatalogSummary: "speechAndSubtitles (`speechAndSubtitles`): Apple Speech & Translation — on-device speech-to-text transcript, generate SRT subtitles from speech, convert/shift/polish/strip subtitles (SRT/VTT/ASS), translate documents/PDFs/images or create bilingual subtitles, synthesize speech audio (TTS, works even with 0 files), spoken audio briefing, two-host AI podcast audio (twoHostPodcast), audiogram quote video, and media chapters/brief.",
            suggestionCapabilityLine: "Speech, Subtitles & Translation: transcribe audio/video to text or SRT subtitles, edit/shift/convert subtitles (SRT/VTT/ASS), translate documents/PDFs/images or create bilingual subtitles, synthesize voice audio (TTS), create spoken briefing, two-host AI podcast, or audiogram video, or generate media chapters."
        ),
        StudioToolDescriptor(
            id: "domain-creative-3d",
            toolName: "creativeStudio",
            domain: .creativeAnd3D,
            supportedKinds: [.image, .video, .audio, .text, .pdf],
            minFileCount: 0,
            agentCatalogSummary: "creativeAnd3D (`creativeStudio`): Apple native creative & spatial engines — Vision body-pose biomechanics HUD, depth cover poster, 3D USDZ / 3D-printable STL sculpture, Adobe .ase color swatch, invisible image watermark seal, MusicXML score, GPS route GPX map from geotagged photos (gpsRouteGPX), gradient poster or animated intro title video (gradientPoster / introTitleVideo, works even with 0 files or BGM), and interactive HTML outputs (briefing, data dashboard, study sheet, travel photo journal, brand color system).",
            suggestionCapabilityLine: "Creative, 3D & Interactive HTML: generate 3D USDZ or STL relief, Vision body-pose HUD, depth cover/gradient poster or animated intro title video, GPS route GPX map, .ase color swatch, invisible image seal, MusicXML score, or interactive HTML briefing/dashboard/study sheet/photo journal."
        ),
        StudioToolDescriptor(
            id: "domain-archive-rename",
            toolName: "bundleFilesAsZIP / renameFiles",
            domain: .archiveAndRename,
            supportedKinds: [.video, .audio, .image, .pdf, .zip, .text],
            minFileCount: 1,
            agentCatalogSummary: "archiveAndRename (`bundleFilesAsZIP`, `renameFiles`): Create/extract/inspect ZIP archives, and batch-rename files sequentially or automatically by EXIF capture date + Vision AI content.",
            suggestionCapabilityLine: "Packaging & Batch Rename: create, extract, or inspect ZIP archives, and smart-rename files by EXIF date + Vision AI content or sequential prefix/slug."
        ),
        StudioToolDescriptor(
            id: "domain-presets-batch",
            toolName: "convertMedia",
            domain: .presetsAndBatch,
            supportedKinds: [.video, .audio, .image],
            minFileCount: 1,
            agentCatalogSummary: "presetsAndBatch (`convertMedia`): Apply one-shot use-case presets (Discord, YouTube, Apple HEVC, Smooth GIF, WebP, Transparent PNG, Podcast Voice, Lossless Audio) or convert a mixed batch of video/image/audio together.",
            suggestionCapabilityLine: "Presets & Mixed Batch: apply one-click presets (Discord, YouTube, Apple HEVC, WebP, Podcast, Lossless Audio) or batch-convert mixed videos, images, and audio together."
        ),
        StudioToolDescriptor(
            id: "domain-media-ai-lab",
            toolName: "mediaAILab",
            domain: .mediaAILab,
            supportedKinds: [.video, .audio, .image],
            minFileCount: 1,
            agentCatalogSummary: "mediaAILab (`mediaAILab`): Interactive Apple native media AI labs — ShazamKit audio ID (audioID), Speech speaker diarization (speechDiarize), Vision+CoreImage Relight Studio (relightStudio), Photo Composition Coach (photoCoach), Face Cast clustering (faceCast), Best-Shot Curator (bestShotCurator), EXIF Forensics (exifForensics), Privacy Shield Lab (privacyShieldLab), 3D Parallax Card (parallaxCard / spatialParallaxHTML), Video Highlights (videoHighlights), Pace Director (paceDirector), Smart Chapters (smartChapters), Vocal IQ EQ mastering (vocalIQ), Sound Event Radar (soundRadar), 3D Spatial Soundstage (spatialSoundstage), Beat Grid (beatGrid), Ambient Soundscape (soundscape), Podcast Show Notes HTML (podcastShowNotesHTML), or Comic CBZ archive (comicCBZ).",
            suggestionCapabilityLine: "Media AI Labs (ShazamKit/Vision/Speech/vDSP): identify music with ShazamKit, diarize speakers, relight portraits, coach photo composition, cluster faces, forensics EXIF, curate best shots, analyze video highlights/pacing/chapters, inspect Vocal IQ/Beat Grid/Sound Radar/3D Soundstage, create podcast show notes, or build/inspect Comic CBZ."
        ),
        StudioToolDescriptor(
            id: "domain-design-motion-lab",
            toolName: "designAndMotionLab",
            domain: .designAndMotionLab,
            supportedKinds: [.image, .text, .pdf],
            minFileCount: 0,
            agentCatalogSummary: "designAndMotionLab (`designAndMotionLab`): Visual design, motion & 3D/CAD labs — Image Playground artwork (imagePlaygroundArt), UI Design WCAG Audit HTML (uiDesignAuditHTML), Design Tokens (designTokens), WCAG Contrast Lab (contrastLab), Color Harmony Lab (colorHarmony), Mesh Gradient (meshGradient), Kinetic Poster (kineticPoster), Liquid Glass App Icon Kit (appIconKit), CoreText Font Specimen (fontSpecimen), Lottie Motion Studio (lottieAnimation), Metal Shader Studio (metalShader), MaterialX PBR (materialXPBR), CAD DXF Blueprint (dxfBlueprint), G-Code Toolpath Lab (gcodeLab), or ChordPro Lead Sheet (chordProSheet).",
            suggestionCapabilityLine: "Design, Motion & Shader Labs: generate Image Playground art, audit UI contrast/WCAG, extract Design Tokens or Color Harmony, build Mesh Gradients, Kinetic Posters, Liquid Glass Icon Kits, Font Specimens, Lottie animations, Metal shaders, MaterialX PBR, DXF CAD blueprints, G-Code, or ChordPro sheets."
        ),
        StudioToolDescriptor(
            id: "domain-dev-data-lab",
            toolName: "devAndDataLab",
            domain: .devAndDataLab,
            supportedKinds: [.text, .pdf, .image, .zip],
            minFileCount: 0,
            agentCatalogSummary: "devAndDataLab (`devAndDataLab`): Developer, diagram & technical file labs — JavaScriptCore Code Forge (codeForge), TabularData DataScope (dataScope), Vision Table Forge (tableForge), File X-Ray (fileXRay), Code Architecture Blueprint HTML (codeArchitectureHTML), Mermaid Diagram (mermaidDiagram), Excalidraw Sketch (excalidrawDiagram), Regex Pattern Lab (regexLab), Cron Schedule Lab (cronSchedule), SQL ER Schema (sqlSchema), HTTP Playground (httpCollection), GraphQL Schema (graphqlSchema), Protobuf Schema (protobufSchema), OpenAPI/Config Spec (configSpec), HAR Network Audit/Sanitize (harAudit), X.509 Certificate Lab (certificateLab), Jupyter Notebook (.ipynb) (jupyterNotebook), Plist/String Catalog Audit (plistOrCatalog), Email .eml Studio (emailEML), or Math Lab (mathLab).",
            suggestionCapabilityLine: "Developer & Data Labs: run sandboxed JS Code Forge, profile tables with TabularData/Table Forge, inspect File X-Ray, generate Mermaid/Excalidraw/SQL ER/Code Blueprints, test Regex/Cron/HTTP/GraphQL/Protobuf/OpenAPI, audit HAR/X.509/Plist/xcstrings, process Jupyter/.eml, or open Math Lab."
        ),
        StudioToolDescriptor(
            id: "domain-knowledge-research-lab",
            toolName: "knowledgeAndResearchLab",
            domain: .knowledgeAndResearchLab,
            supportedKinds: [.text, .pdf, .image, .audio, .video],
            minFileCount: 0,
            agentCatalogSummary: "knowledgeAndResearchLab (`knowledgeAndResearchLab`): Research, study & workflow synthesis — Multi-Document Cited Research Matrix (researchMatrix), Interactive Knowledge Graph HTML (knowledgeGraphHTML), Semantic Atlas (semanticAtlas), Weighted Decision Matrix (decisionMatrix), Legal Clause Risk X-Ray (clauseXRay), Meeting Action Hub (actionHub), Interactive Kanban Board HTML (kanbanBoardHTML), Interactive Timeline (timelineLab), Writing Style Lab (writingStyleLab), Smart Receipt Splitter (receiptSplitter), Draft Share/Reply Message (draftShareMessage), Anki Flashcard Deck .apkg (ankiDeck), OPML Mind Map (mindMapOPML), Citation/Bibliography (bibliography), LaTeX Paper Studio (latexPaper), RSS Feed Studio (rssFeed), or Extract Calendar Event from content (extractCalendarEvent).",
            suggestionCapabilityLine: "Research, Study & Workflow Labs: synthesize multi-document Research Matrix, Knowledge Graph, Semantic Atlas, Decision Matrix, Clause Risk X-Ray, Meeting Action Hub, Kanban Board, Timeline, Writing Style Lab, Receipt Splitter, Share Message Draft, Anki .apkg deck, OPML Mind Map, Citations, LaTeX, RSS Feed, or Calendar Event extraction."
        ),
        StudioToolDescriptor(
            id: "domain-templates-utilities",
            toolName: "chartsAndCards / pdfTemplates",
            domain: .templatesAndUtilities,
            supportedKinds: [.text, .pdf, .image],
            minFileCount: 0,
            agentCatalogSummary: "templatesAndUtilities (`chartsAndCards`, `pdfTemplates`): High-res Charts (bar/pie/line PNG), Apple Calendar (.ics), Contact vCard (.vcf), Apple Wallet Pass (.pkpass), Quote Card, Visual Business Card, Multi-QR Link Card, Social Carousel PNGs, Mind Map diagram, plus printable PDF templates (Presentation Slides, Invoice, Checklist, Flashcards, Resume, Award Certificate, Timeline Infographic, Comparison Matrix, Notes Template, Weekly Planner — all work even with 0 files).",
            suggestionCapabilityLine: "Charts, Cards & PDF Templates: create Bar/Pie/Line charts, Calendar .ics, Contact .vcf, Apple Wallet .pkpass, Quote/Business/Multi-QR cards, Social Carousels, Mind Maps, or printable PDFs (Slides, Invoice, Checklist, Flashcards, Resume, Certificate, Timeline, Comparison Matrix, Notes, Weekly Planner)."
        )
    ]

    /// Returns the ordered list of Tier-2 domains relevant to the currently attached files
    /// (supports `fileCount == 0` for file-free creation workflows like QR, TTS, posters, or docs).
    nonisolated static func relevantDomains(
        attachedKinds: Set<StudioMediaKind>,
        fileCount: Int = 1
    ) -> [StudioMediaDomain] {
        let effectiveCount = max(0, fileCount)
        return descriptors.compactMap { desc -> StudioMediaDomain? in
            guard let domain = desc.domain else { return nil }
            guard effectiveCount >= desc.minFileCount else { return nil }
            guard attachedKinds.isEmpty || !desc.supportedKinds.isDisjoint(with: attachedKinds) else { return nil }
            return domain
        }
    }

    /// Compact domain menu injected into the agent's Tier-1 instructions so the on-device
    /// model knows every capability it can activate on demand for the currently attached files.
    nonisolated static func domainCatalogForAgent(
        attachedKinds: Set<StudioMediaKind>,
        fileCount: Int = 1
    ) -> String {
        let effectiveCount = max(0, fileCount)
        let relevant = descriptors.filter { desc in
            guard desc.domain != nil else { return false }
            guard effectiveCount >= desc.minFileCount else { return false }
            return attachedKinds.isEmpty || !desc.supportedKinds.isDisjoint(with: attachedKinds)
        }
        let maxSummaryChars: Int? = {
            #if canImport(FoundationModels)
            if StudioOnDeviceModelProvider.contextSizeTokens >= 8_192 { return nil }
            #endif
            return relevant.count >= 10 ? 220 : nil
        }()
        return relevant.map { desc in
            let summary = desc.agentCatalogSummary
            if let cap = maxSummaryChars, summary.count > cap {
                return "- \(String(summary.prefix(cap)))…"
            }
            return "- \(summary)"
        }.joined(separator: "\n")
    }

    /// Dynamically builds the exact supported-capabilities summary for recommendation,
    /// autocomplete, follow-up, and prompt-enhancement sessions directly from `descriptors`.
    nonisolated static func capabilitiesSummary(
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool = false,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool = false,
        fileCount: Int = 1
    ) -> String {
        var kinds = Set<StudioMediaKind>()
        if hasVideos { kinds.insert(.video) }
        if hasImages { kinds.insert(.image) }
        if hasAudio { kinds.insert(.audio) }
        if hasPDFs { kinds.insert(.pdf) }
        if hasZIPs { kinds.insert(.zip) }
        if hasTextDocuments { kinds.insert(.text) }

        let effectiveCount = max(0, fileCount)
        let matching = descriptors.filter { desc in
            guard effectiveCount >= desc.minFileCount else { return false }
            return kinds.isEmpty || !desc.supportedKinds.isDisjoint(with: kinds)
        }
        let maxLineChars: Int = {
            #if canImport(FoundationModels)
            let ctxTokens = StudioOnDeviceModelProvider.contextSizeTokens
            if ctxTokens >= 8_192 { return 420 }
            #endif
            return matching.count >= 8 ? 220 : 340
        }()
        var lines = matching.map { desc -> String in
            let line = desc.suggestionCapabilityLine
            return line.count > maxLineChars ? String(line.prefix(maxLineChars)) + "…" : line
        }
        if effectiveCount == 0 {
            lines.append("Note: No files are attached — suggest file-free creation (QR code, voice TTS, intro video, charts, slides/invoice/planner PDF, diagrams, dev labs, or docs) or media format/codec questions.")
        } else if effectiveCount < 2 {
            lines.append("Note: Only 1 file is attached — avoid suggesting multi-file merge, collage, side-by-side comparison, or 2-video SSIM comparison.")
        }
        return lines.joined(separator: "\n")
    }

    /// Single source of truth for classifying output/attached file extensions into Studio media flags
    /// so initial suggestions, live autocomplete, and follow-up prompts stay 100% synchronized with tools.
    nonisolated static func classifyExtensions(_ extensions: [String]) -> (
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool,
        hasTextDocuments: Bool
    ) {
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "wmv", "mxf", "3gp", "ts", "m2ts", "mpg", "mpeg", "ogv", "gif", "apng"]
        let audioExts: Set<String> = ["mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "aif", "caf", "ac3", "mid", "midi", "wma"]
        let imageExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "heif", "heics", "avif", "tiff", "tif", "bmp", "svg", "gif", "apng", "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw", "cbz", "otf", "ttf", "woff", "woff2"]
        let textExts: Set<String> = ["txt", "md", "markdown", "srt", "vtt", "ass", "ssa", "lrc", "json", "csv", "tsv", "yaml", "yml", "toml", "plist", "xcstrings", "xml", "html", "htm", "css", "js", "jsx", "tsx", "swift", "py", "sh", "ini", "log", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "diff", "patch", "mmd", "mermaid", "excalidraw", "tex", "bib", "opml", "har", "eml", "ipynb", "rtf", "docx", "xlsx", "pptx", "epub", "gpx", "geojson", "kml", "cube", "ahap", "ics", "vcf", "sql", "sqlite", "sqlite3", "db", "http", "rest", "proto", "graphql", "gql", "dxf", "gcode", "mtlx", "metal", "lottie", "pem", "cer", "crt", "der", "cho", "chordpro", "rss", "atom", "apkg", "pkpass"]

        var hasVideos = false
        var hasImages = false
        var hasAudio = false
        var hasPDFs = false
        var hasZIPs = false
        var hasTextDocuments = false

        for rawExt in extensions {
            let ext = rawExt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if videoExts.contains(ext) { hasVideos = true }
            if audioExts.contains(ext) { hasAudio = true }
            if imageExts.contains(ext) { hasImages = true }
            if ext == "pdf" { hasPDFs = true }
            if ext == "zip" { hasZIPs = true }
            if textExts.contains(ext) { hasTextDocuments = true }
        }
        return (hasVideos, hasImages, hasAudio, hasPDFs, hasZIPs, hasTextDocuments)
    }
}

// MARK: - Studio Agent Context (Shared Across Autonomous Tool Calls)

/// Thread-safe execution context shared by all `FoundationModels.Tool` invocations within
/// a single Studio request. Each tool operates on `currentFiles`, records its step result,
/// and automatically feeds newly produced files forward so Apple Intelligence can chain
/// arbitrary multi-step pipelines across FFmpeg and Apple native frameworks.
actor StudioAgentContext {
    private(set) var currentFiles: [IntentFile]
    private let initialFiles: [IntentFile]
    private let previousOutputFiles: [IntentFile]
    let originalPrompt: String
    private(set) var steps: [StudioExecutionResult] = []
    private(set) var stepTrace: [StudioLiveStep] = []
    private(set) var activeProducedOutputs: [StudioOutputFile] = []
    private(set) var branchCollectedOutputs: [StudioOutputFile] = []
    private(set) var didSwitchFileBranch: Bool = false
    private(set) var customFFmpegFailureCount: Int = 0
    private(set) var recoverableToolFailureCount: Int = 0
    private var lastToolStepWasRecoverableFailure: Bool = false
    private(set) var fullExtractedText: String = ""
    private(set) var pendingClarification: StudioClarificationRequest? = nil
    private let startedAt = Date()
    private let onProgress: @Sendable (String) -> Void
    private let onPhaseChanged: @Sendable (StudioExecutionPhase) -> Void
    private let onStepStarted: @Sendable (String, String) -> Void
    private let onSubProgress: @Sendable (Double) -> Void
    private let onStepCompleted: @Sendable (StudioLiveStep) -> Void
    private let onStreamingText: @Sendable (String) -> Void

    init(
        initialFiles: [IntentFile],
        previousOutputFiles: [IntentFile] = [],
        usePreviousOutputsInitially: Bool = false,
        originalPrompt: String,
        onProgress: @escaping @Sendable (String) -> Void,
        onPhaseChanged: @escaping @Sendable (StudioExecutionPhase) -> Void = { _ in },
        onStepStarted: @escaping @Sendable (String, String) -> Void = { _, _ in },
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStepCompleted: @escaping @Sendable (StudioLiveStep) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.initialFiles = initialFiles
        self.previousOutputFiles = previousOutputFiles
        self.currentFiles = (usePreviousOutputsInitially && !previousOutputFiles.isEmpty) ? previousOutputFiles : initialFiles
        self.originalPrompt = originalPrompt
        self.onProgress = onProgress
        self.onPhaseChanged = onPhaseChanged
        self.onStepStarted = onStepStarted
        self.onSubProgress = onSubProgress
        self.onStepCompleted = onStepCompleted
        self.onStreamingText = onStreamingText
    }

    func readFullExtractedText() -> String {
        fullExtractedText
    }

    func executedStepCount() -> Int {
        steps.count
    }

    func currentWorkspaceState() -> (kinds: Set<StudioMediaKind>, fileCount: Int) {
        var kinds = Set<StudioMediaKind>()
        for file in currentFiles {
            if StudioWorkspaceModel.isVideoFile(file) { kinds.insert(.video) }
            if StudioWorkspaceModel.isImageFile(file) { kinds.insert(.image) }
            if StudioWorkspaceModel.isAudioFile(file) { kinds.insert(.audio) }
            if StudioWorkspaceModel.isPDFFile(file) { kinds.insert(.pdf) }
            if StudioWorkspaceModel.isZIPFile(file) { kinds.insert(.zip) }
            if StudioWorkspaceModel.isTextDocumentFile(file) { kinds.insert(.text) }
        }
        return (kinds, currentFiles.count)
    }

    func reportProgress(_ message: String) {
        onProgress(message)
    }

    func reportSubProgress(_ fraction: Double) {
        onSubProgress(fraction)
    }

    func reportStreamingText(_ text: String) {
        onStreamingText(text)
    }

    /// Selects specific files by name or 1-based index, reorders files, restores all
    /// original files, or switches to previous turn outputs.
    func manageWorkspaceFiles(
        operation: String,
        filenames: [String]?,
        indices: [Int]?
    ) -> String {
        let op = operation.trimmingCharacters(in: .whitespacesAndNewlines)
        let pool = initialFiles.isEmpty ? currentFiles : initialFiles
        let resolvedSelection: [IntentFile]

        switch op {
        case "selectByNames":
            let queries = (filenames ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            var matched: [IntentFile] = []
            var seen = Set<String>()
            for q in queries {
                if let exact = pool.first(where: { $0.filename.lowercased() == q })
                    ?? pool.first(where: { $0.filename.lowercased().contains(q) })
                    ?? currentFiles.first(where: { $0.filename.lowercased().contains(q) }) {
                    let key = exact.fileURL?.standardizedFileURL.path(percentEncoded: false) ?? exact.filename
                    if seen.insert(key).inserted {
                        matched.append(exact)
                    }
                }
            }
            guard !matched.isEmpty else {
                let available = pool.map(\.filename).joined(separator: ", ")
                return "No files matched \(queries). Available files: \(available)"
            }
            resolvedSelection = matched
        case "selectByIndices":
            var picks: [IntentFile] = []
            var seenZeroIndices = Set<Int>()
            for idx in (indices ?? []) {
                let zero = idx - 1
                guard zero >= 0 && zero < pool.count, seenZeroIndices.insert(zero).inserted else { continue }
                picks.append(pool[zero])
            }
            guard !picks.isEmpty else {
                return "Invalid 1-based file indices. Valid range is 1...\(pool.count)."
            }
            resolvedSelection = picks
        case "usePreviousOutputs":
            guard !previousOutputFiles.isEmpty else {
                return "No previous turn output files are available; keeping current files."
            }
            resolvedSelection = previousOutputFiles
        default:
            resolvedSelection = initialFiles.isEmpty ? currentFiles : initialFiles
        }

        let branchSnapshot = !activeProducedOutputs.isEmpty
            ? activeProducedOutputs
            : (steps.last(where: { !$0.outputFiles.isEmpty })?.outputFiles ?? [])
        if !branchSnapshot.isEmpty {
            var seen = Set(branchCollectedOutputs.map { $0.url.standardizedFileURL })
            for out in branchSnapshot {
                if seen.insert(out.url.standardizedFileURL).inserted {
                    branchCollectedOutputs.append(out)
                }
            }
            didSwitchFileBranch = true
            activeProducedOutputs = []
        }
        currentFiles = resolvedSelection

        let names = currentFiles.map(\.filename).joined(separator: ", ")
        return "Active working files (\(currentFiles.count)): \(names)"
    }

    func consumeRecoverableFailureFlag() -> Bool {
        let value = lastToolStepWasRecoverableFailure
        lastToolStepWasRecoverableFailure = false
        return value
    }

    /// Executes the unified FFmpeg pipeline with self-healing error feedback:
    /// up to 2 failures return concise FFmpeg diagnostics to the on-device LLM so it can
    /// fix filter syntax, codec, or parameters and retry automatically.
    func executeCustomFFmpegWithRecovery(_ request: StudioCustomFFmpegRequest) async throws -> String {
        do {
            let output = try await executeAction(.runCustomFFmpeg(request: request), allowGeneralRecovery: false)
            lastToolStepWasRecoverableFailure = false
            return output
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ConversionError {
            if case let .ffmpegFailed(_, detail) = error, customFFmpegFailureCount < 2 {
                customFFmpegFailureCount += 1
                lastToolStepWasRecoverableFailure = true
                let clipped = detail
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .suffix(2)
                    .joined(separator: " | ")
                let reason = clipped.isEmpty ? error.localizedDescription : String(clipped.prefix(220))
                return "FFmpeg attempt \(customFFmpegFailureCount)/2 failed: \(reason). Adjust videoFilter/audioFilter/filterComplex, codec (use h264_videotoolbox/hevc_videotoolbox/prores_videotoolbox/aac/libmp3lame), pixelFormat, or outputExtension and retry `transcodeMedia`, or activate a native Apple media toolkit."
            }
            throw error
        } catch let error as StudioAdvancedEngineError {
            if customFFmpegFailureCount < 2 {
                customFFmpegFailureCount += 1
                lastToolStepWasRecoverableFailure = true
                let reason = String(error.localizedDescription.prefix(220))
                return "Media transcode attempt \(customFFmpegFailureCount)/2 failed: \(reason). Call `inspectOrCompareMedia(operation: \"inspectStreams\")` to verify streams, adjust parameters, or activate a native Apple media toolkit."
            }
            throw error
        }
    }

    private func totalBytes(of files: [IntentFile]) -> Int64 {
        files.reduce(0) { sum, file in
            guard let url = file.fileURL else { return sum }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) else {
                return sum
            }
            return sum + Int64(bytes)
        }
    }

    /// Probes newly generated output files on disk (exact size, delta vs input, resolution,
    /// duration, codecs) and flags 0-byte/missing anomalies so the on-device model can
    /// self-verify user constraints before finishing.
    private func verifyProducedOutputs(_ outputs: [StudioOutputFile], inputBytes: Int64) async -> String {
        guard !outputs.isEmpty else { return "" }
        let fm = FileManager.default
        var warnings: [String] = []
        var totalOutBytes: Int64 = 0
        var intentOutputs: [IntentFile] = []

        for out in outputs {
            let path = out.url.path(percentEncoded: false)
            let attrs = try? fm.attributesOfItem(atPath: path)
            let diskBytes = (attrs?[.size] as? NSNumber)?.int64Value ?? out.sizeBytes ?? 0
            if !fm.fileExists(atPath: path) {
                warnings.append("WARNING: \(out.filename) is missing on disk.")
            } else if diskBytes == 0 {
                warnings.append("WARNING: \(out.filename) is empty (0 bytes).")
            } else {
                totalOutBytes += diskBytes
            }
            let ext = out.url.pathExtension
            let type = UTType(filenameExtension: ext) ?? .item
            intentOutputs.append(IntentFile(fileURL: out.url, filename: out.filename, type: type))
        }

        let probed = await StudioFileContextProber.buildRichContext(for: intentOutputs)
        var lines: [String] = [probed]
        if totalOutBytes > 0 {
            let sizeText = ByteCountFormatter.string(fromByteCount: totalOutBytes, countStyle: .file)
            if inputBytes > 0 {
                let pct = Int(((Double(totalOutBytes) - Double(inputBytes)) / Double(inputBytes) * 100).rounded())
                let sign = pct > 0 ? "+" : ""
                lines.append("Total output: \(sizeText) (\(sign)\(pct)% vs input)")
            } else {
                lines.append("Total output: \(sizeText)")
            }
        }
        lines.append(contentsOf: warnings)
        return lines.joined(separator: "\n")
    }

    func executeAction(
        _ action: StudioResolvedAction,
        allowGeneralRecovery: Bool = true
    ) async throws -> String {
        try Task.checkCancellation()
        let inputBytesBeforeStep = totalBytes(of: currentFiles)
        onStepStarted(action.progressLabel, action.stepSymbol)
        let stepStart = Date()

        let result: StudioExecutionResult
        do {
            result = try await StudioWorkspaceModel.execute(
                action: action,
                files: currentFiles,
                originalPrompt: originalPrompt,
                onSubProgress: onSubProgress
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if allowGeneralRecovery && recoverableToolFailureCount < 2 {
                recoverableToolFailureCount += 1
                lastToolStepWasRecoverableFailure = true
                let detail = String(error.localizedDescription.prefix(220))
                return "Tool step failed (\(recoverableToolFailureCount)/2): \(detail). Inspect the error, adjust parameters or switch to a more suitable tool (or `transcodeMedia` for custom FFmpeg transforms), and retry."
            }
            throw error
        }
        lastToolStepWasRecoverableFailure = false
        let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
        let liveDetail: String = {
            guard !result.outputFiles.isEmpty else { return result.summary }
            let outBytes: Int64 = result.outputFiles.reduce(0) { sum, out in
                let disk = (try? FileManager.default.attributesOfItem(atPath: out.url.path(percentEncoded: false))[.size] as? NSNumber)?.int64Value
                return sum + (disk ?? out.sizeBytes ?? 0)
            }
            guard outBytes > 0 else { return result.summary }
            let outStr = ByteCountFormatter.string(fromByteCount: outBytes, countStyle: .file)
            if inputBytesBeforeStep > 0 {
                let inStr = ByteCountFormatter.string(fromByteCount: inputBytesBeforeStep, countStyle: .file)
                let pct = Int(((Double(outBytes - inputBytesBeforeStep) / Double(inputBytesBeforeStep)) * 100).rounded())
                let sign = pct >= 0 ? "+" : ""
                return "\(result.summary) · \(inStr) → \(outStr) (\(sign)\(pct)%)"
            }
            return "\(result.summary) · \(outStr)"
        }()
        let liveStep = StudioLiveStep(
            label: result.actionLabel,
            detail: liveDetail,
            systemImage: result.systemImage,
            durationSeconds: elapsed,
            outputCount: result.outputFiles.count,
            outputURLs: result.outputFiles.map(\.url)
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)

        // Action-aware output chaining: feed newly generated files forward while preserving
        // complementary media types (e.g., audio stays available while video is processed),
        // and keep non-superseded complementary outputs across multi-step pipelines.
        if !result.outputFiles.isEmpty {
            let nextFiles = result.outputFiles.map { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
            let asIntent: (StudioOutputFile) -> IntentFile = { out in
                let ext = out.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: out.url, filename: out.filename, type: type)
            }
            switch action {
            case .createZIPArchive:
                currentFiles = nextFiles
                activeProducedOutputs = result.outputFiles
            case .extractZIPArchive:
                let preservedNonZIP = currentFiles.filter { !StudioWorkspaceModel.isZIPFile($0) }
                currentFiles = nextFiles + preservedNonZIP
                activeProducedOutputs = result.outputFiles + activeProducedOutputs.filter { !StudioWorkspaceModel.isZIPFile(asIntent($0)) }
            case .combineImagesToPDF, .createImageContactSheetPDF:
                let preserved = currentFiles.filter {
                    !StudioWorkspaceModel.isImageFile($0) && !StudioWorkspaceModel.isPDFFile($0)
                }
                currentFiles = nextFiles + preserved
                activeProducedOutputs = result.outputFiles + activeProducedOutputs.filter {
                    let f = asIntent($0)
                    return !StudioWorkspaceModel.isImageFile(f) && !StudioWorkspaceModel.isPDFFile(f)
                }
            case .createSlideshowVideo, .createAnimatedGIFFromImages:
                let preserved = currentFiles.filter {
                    !StudioWorkspaceModel.isImageFile($0) && !StudioWorkspaceModel.isVideoFile($0)
                }
                currentFiles = nextFiles + preserved
                activeProducedOutputs = result.outputFiles + activeProducedOutputs.filter {
                    let f = asIntent($0)
                    return !StudioWorkspaceModel.isImageFile(f) && !StudioWorkspaceModel.isVideoFile(f)
                }
            case .renderPDFToImages:
                let preserved = currentFiles.filter {
                    !StudioWorkspaceModel.isPDFFile($0) && !StudioWorkspaceModel.isImageFile($0)
                }
                currentFiles = nextFiles + preserved
                activeProducedOutputs = result.outputFiles + activeProducedOutputs.filter {
                    let f = asIntent($0)
                    return !StudioWorkspaceModel.isPDFFile(f) && !StudioWorkspaceModel.isImageFile(f)
                }
            case .generateSubtitlesSRT:
                let preserved = currentFiles.filter { !StudioWorkspaceModel.isTextDocumentFile($0) }
                currentFiles = nextFiles + preserved
                activeProducedOutputs = result.outputFiles + activeProducedOutputs.filter { !StudioWorkspaceModel.isTextDocumentFile(asIntent($0)) }
            default:
                let producedHasImages = nextFiles.contains { StudioWorkspaceModel.isImageFile($0) }
                let producedHasVideos = nextFiles.contains { StudioWorkspaceModel.isVideoFile($0) }
                let producedHasAudio = nextFiles.contains { StudioWorkspaceModel.isAudioFile($0) }
                let producedHasPDFs = nextFiles.contains { StudioWorkspaceModel.isPDFFile($0) }
                let producedHasText = nextFiles.contains { StudioWorkspaceModel.isTextDocumentFile($0) }
                let producedHasZIP = nextFiles.contains { StudioWorkspaceModel.isZIPFile($0) }

                func isNotSuperseded(_ existing: IntentFile) -> Bool {
                    if producedHasImages && StudioWorkspaceModel.isImageFile(existing) { return false }
                    if producedHasVideos && StudioWorkspaceModel.isVideoFile(existing) { return false }
                    if producedHasAudio && StudioWorkspaceModel.isAudioFile(existing) { return false }
                    if producedHasPDFs && StudioWorkspaceModel.isPDFFile(existing) { return false }
                    if producedHasText && StudioWorkspaceModel.isTextDocumentFile(existing) { return false }
                    if producedHasZIP && StudioWorkspaceModel.isZIPFile(existing) { return false }
                    return true
                }
                currentFiles = nextFiles + currentFiles.filter(isNotSuperseded)
                activeProducedOutputs = result.outputFiles + activeProducedOutputs.filter { isNotSuperseded(asIntent($0)) }
            }
        }

        var report = "Completed \(result.actionLabel): \(result.summary)"
        if !result.outputFiles.isEmpty {
            let verified = await verifyProducedOutputs(result.outputFiles, inputBytes: inputBytesBeforeStep)
            report += " Produced \(result.outputFiles.count) file(s).\nVerified outputs:\n\(verified)"
        }
        if let text = result.textOutput, !text.isEmpty {
            let maxStored = 60_000
            if fullExtractedText.count < maxStored {
                let remaining = maxStored - fullExtractedText.count
                let addition = text.count > remaining ? String(text.prefix(remaining)) : text
                fullExtractedText = fullExtractedText.isEmpty ? addition : (fullExtractedText + "\n\n" + addition)
            }
            let budget: Int = {
                #if canImport(FoundationModels)
                let ctxTokens = StudioOnDeviceModelProvider.contextSizeTokens
                if ctxTokens >= 8_192 { return 5_200 }
                if ctxTokens >= 6_144 { return 3_600 }
                #endif
                return 2_200
            }()
            let snippet = text.count > budget
                ? String(text.prefix(budget)) + "\n…[truncated: showing first \(budget) of \(text.count) chars — call `processDocuments(operation: \"analyzeLongText\")` to synthesize the full extracted text on-device]"
                : text
            report += "\nOutput text:\n\(snippet)"
        }
        return report
    }

    func synthesizeLongExtractedText(
        instruction: String,
        title: String,
        saveAsFile: Bool,
        fileExtension: String
    ) async throws -> String {
        let source = fullExtractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else {
            return "No extracted text is available yet. Read or extract text from a document, PDF, image, or audio file first."
        }
        #if canImport(FoundationModels)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd (EEE)"
        let dateLine = formatter.string(from: .now)
        onPhaseChanged(.synthesizing)
        let synthesized = try await StudioMapReduceIntelligence.analyze(
            fullText: source,
            instruction: instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? originalPrompt : instruction,
            currentDateLine: dateLine,
            onProgress: onProgress,
            onSubProgress: onSubProgress,
            onStreamingText: onStreamingText
        )
        guard !synthesized.isEmpty else {
            return "On-device synthesis returned empty text."
        }
        return try await recordTextIntelligence(
            title: title,
            content: synthesized,
            saveAsFile: saveAsFile,
            fileExtension: fileExtension
        )
        #else
        return "On-device synthesis is unavailable on this OS."
        #endif
    }

    func recordTextIntelligence(
        title: String,
        content: String,
        saveAsFile: Bool,
        fileExtension: String
    ) async throws -> String {
        try Task.checkCancellation()
        let stepStart = Date()
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = cleanTitle.isEmpty ? String(localized: "Apple Intelligence") : cleanTitle
        onPhaseChanged(.synthesizing)
        onStepStarted(String(localized: "Preparing \(label)…"), "sparkles")

        var savedFiles: [StudioOutputFile] = []
        if saveAsFile {
            let extLower = fileExtension.lowercased()
            if extLower == "pdf" {
                let saved = try StudioAdvancedEngines.createTextPDF(title: label, content: content)
                savedFiles = [saved]
            } else if extLower == "html" {
                let saved = try StudioAdvancedEngines.createStyledHTMLDocument(title: label, content: content)
                savedFiles = [saved]
            } else {
                let saved = try StudioAdvancedEngines.saveTextDocument(
                    title: label,
                    content: content,
                    fileExtension: fileExtension
                )
                savedFiles = [saved]
            }
        }

        let summaryText = saveAsFile
            ? String(localized: "Generated \(label) and saved as \(savedFiles.first?.filename ?? "note").")
            : String(localized: "Generated \(label) with Apple Intelligence.")

        let result = StudioExecutionResult(
            summary: summaryText,
            actionLabel: label,
            systemImage: "sparkles",
            textOutput: content,
            outputFiles: savedFiles,
            completedAt: .now,
            executedSteps: [label]
        )
        if let savedFile = savedFiles.first {
            let extLower = savedFile.url.pathExtension.lowercased()
            let type = UTType(filenameExtension: extLower) ?? .plainText
            let savedIntentFile = IntentFile(fileURL: savedFile.url, filename: savedFile.filename, type: type)
            let asIntent: (StudioOutputFile) -> IntentFile = { out in
                let e = out.url.pathExtension
                return IntentFile(fileURL: out.url, filename: out.filename, type: UTType(filenameExtension: e) ?? .item)
            }
            if extLower == "pdf" {
                let preserved = currentFiles.filter { !StudioWorkspaceModel.isPDFFile($0) }
                currentFiles = [savedIntentFile] + preserved
                activeProducedOutputs = [savedFile] + activeProducedOutputs.filter { !StudioWorkspaceModel.isPDFFile(asIntent($0)) }
            } else {
                let preserved = currentFiles.filter { !StudioWorkspaceModel.isTextDocumentFile($0) }
                currentFiles = [savedIntentFile] + preserved
                activeProducedOutputs = [savedFile] + activeProducedOutputs.filter { !StudioWorkspaceModel.isTextDocumentFile(asIntent($0)) }
            }
        }

        let elapsed = max(0.05, Date().timeIntervalSince(stepStart))
        let liveStep = StudioLiveStep(
            label: label,
            detail: summaryText,
            systemImage: "sparkles",
            durationSeconds: elapsed,
            outputCount: savedFiles.count,
            outputURLs: savedFiles.map(\.url)
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)
        if !savedFiles.isEmpty {
            let verified = await verifyProducedOutputs(savedFiles, inputBytes: 0)
            return "Delivered text result '\(label)' (\(content.count) chars) and saved file.\nVerified outputs:\n\(verified)"
        }
        return "Delivered text result '\(label)' (\(content.count) chars)."
    }

    func recordClarification(question: String, options: [String]) -> String {
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        let cleanOptions = options
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .prefix(4)
        let finalQuestion = cleanQuestion.isEmpty
            ? String(localized: "Could you clarify how you would like to proceed?")
            : cleanQuestion
        let request = StudioClarificationRequest(
            question: finalQuestion,
            options: Array(cleanOptions),
            originalPrompt: originalPrompt
        )
        pendingClarification = request
        let result = StudioExecutionResult(
            summary: finalQuestion,
            actionLabel: String(localized: "Needs Clarification"),
            systemImage: "questionmark.bubble.fill",
            textOutput: nil,
            outputFiles: [],
            completedAt: .now,
            executedSteps: [String(localized: "Needs Clarification")],
            clarification: request
        )
        let liveStep = StudioLiveStep(
            label: String(localized: "Needs Clarification"),
            detail: finalQuestion,
            systemImage: "questionmark.bubble.fill",
            durationSeconds: 0.05,
            outputCount: 0
        )
        steps.append(result)
        stepTrace.append(liveStep)
        onStepCompleted(liveStep)
        return "Clarification question shown to user with \(request.options.count) option(s). Stop calling tools now and reply with one short sentence asking them to pick an option."
    }

    func buildFinalResult(agentSummary: String?) -> StudioExecutionResult? {
        if let clarification = pendingClarification {
            return StudioExecutionResult(
                summary: clarification.question,
                actionLabel: String(localized: "Needs Clarification"),
                systemImage: "questionmark.bubble.fill",
                textOutput: nil,
                outputFiles: [],
                completedAt: .now,
                executedSteps: [String(localized: "Needs Clarification")],
                stepTrace: stepTrace,
                totalDurationSeconds: max(0.05, Date().timeIntervalSince(startedAt)),
                clarification: clarification
            )
        }
        guard let lastStep = steps.last else { return nil }

        let latestStepFiles = steps.last(where: { !$0.outputFiles.isEmpty })?.outputFiles ?? []
        let baseProducedFiles = activeProducedOutputs.isEmpty ? latestStepFiles : activeProducedOutputs
        let finalFiles: [StudioOutputFile]
        if didSwitchFileBranch && !branchCollectedOutputs.isEmpty {
            var merged = branchCollectedOutputs
            var seen = Set(merged.map { $0.url.standardizedFileURL })
            for out in baseProducedFiles {
                if seen.insert(out.url.standardizedFileURL).inserted {
                    merged.append(out)
                }
            }
            finalFiles = merged
        } else {
            var deduped: [StudioOutputFile] = []
            var seen = Set<URL>()
            for out in baseProducedFiles {
                if seen.insert(out.url.standardizedFileURL).inserted {
                    deduped.append(out)
                }
            }
            finalFiles = deduped
        }

        let cleanAgentSummary = agentSummary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isRawJSONSummary = cleanAgentSummary.map { $0.hasPrefix("{") || $0.hasPrefix("[") } ?? false

        let useDirectAgentAnswer: Bool = {
            guard let answer = cleanAgentSummary, !answer.isEmpty, !isRawJSONSummary else { return false }
            guard finalFiles.isEmpty, lastStep.systemImage != "sparkles", answer.count >= 20 else { return false }
            guard let rawText = lastStep.textOutput, !rawText.isEmpty else { return false }
            return true
        }()

        let combinedText: String?
        if useDirectAgentAnswer, let answer = cleanAgentSummary {
            combinedText = answer
        } else if let lastText = lastStep.textOutput, !lastText.isEmpty, steps.count > 1, lastStep.systemImage == "sparkles" {
            combinedText = lastText
        } else {
            let allTextOutputs = steps.compactMap { step -> String? in
                guard let text = step.textOutput, !text.isEmpty else { return nil }
                return text
            }
            combinedText = allTextOutputs.isEmpty ? nil : allTextOutputs.joined(separator: "\n\n")
        }

        let stepNames = steps.map(\.actionLabel)

        let actionLabel: String
        if useDirectAgentAnswer {
            actionLabel = "\(lastStep.actionLabel) → \(String(localized: "Apple Intelligence"))"
        } else if steps.count == 1 {
            actionLabel = lastStep.actionLabel
        } else if steps.count == 2 {
            actionLabel = "\(steps[0].actionLabel) → \(steps[1].actionLabel)"
        } else {
            actionLabel = String(localized: "\(steps.count)-Step Workflow")
        }

        let resolvedSummary: String
        if useDirectAgentAnswer {
            resolvedSummary = String(localized: "Analyzed with Apple Intelligence.")
        } else if let cleanAgentSummary, !cleanAgentSummary.isEmpty, !isRawJSONSummary, cleanAgentSummary.count <= 360 {
            resolvedSummary = cleanAgentSummary
        } else if steps.count > 1 {
            resolvedSummary = steps.map(\.summary).joined(separator: " ")
        } else {
            resolvedSummary = lastStep.summary
        }

        return StudioExecutionResult(
            summary: resolvedSummary,
            actionLabel: actionLabel,
            systemImage: (steps.count > 1 || useDirectAgentAnswer) ? "sparkles" : lastStep.systemImage,
            textOutput: combinedText,
            outputFiles: finalFiles,
            completedAt: .now,
            executedSteps: stepNames,
            stepTrace: stepTrace,
            totalDurationSeconds: max(0.05, Date().timeIntervalSince(startedAt))
        )
    }
}

// MARK: - Studio Autonomous Agent Runner (100% On-Device FoundationModels + 2-Tier DynamicProfile)

enum StudioAgentError: LocalizedError, Sendable {
    case unsupportedOS
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case modelUnavailable(String)
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedOS:
            return String(localized: "MyConverter Studio requires OS 27 or later.")
        case .deviceNotEligible:
            return String(localized: "This device does not support Apple Intelligence.")
        case .appleIntelligenceNotEnabled:
            return String(localized: "Apple Intelligence is turned off. Enable it in System Settings to use Studio.")
        case .modelNotReady:
            return String(localized: "Apple Intelligence on-device model is still downloading or preparing. Try again shortly.")
        case .modelUnavailable(let reason):
            return String(localized: "Apple Intelligence is currently unavailable (\(reason)).")
        case .generationFailed(let detail):
            return String(localized: "Apple Intelligence could not complete this request: \(detail)")
        }
    }
}

enum StudioAgentRunner {
    /// Shared KV-cache instruction prefix used by both `StudioSessionPrewarmer` and `StudioAgentRunner.run`
    /// so on-device Apple Silicon prewarming reuses cached prefix tokens on the first prompt.
    fileprivate nonisolated static let sharedAgentSystemHeader = "You are the on-device Apple Intelligence all-purpose file studio agent in MyConverter Studio."

    /// Runs the 100% on-device `FoundationModels` autonomous agent with a 2-Tier
    /// `LanguageModelSession.DynamicProfile`:
    /// - Tier 1 starts lean with core conversion/inspection tools + `activateMediaToolkit`.
    /// - Tier 2 dynamically mounts any Apple native media domain (`videoEdit`, `videoVisual`,
    ///   `imageEdit`, `proColorAndRAW`, `visionMedia`, `audioEdit`, `proAudioDSP`, `mediaCompose`,
    ///   `archiveAndRename`, `presetsAndBatch`) solely from the model's autonomous tool decision.
    /// Zero keyword-hardcoded routing; zero cloud / zero Private Cloud Compute.
    nonisolated static func run(
        prompt: String,
        files: [IntentFile],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasTextDocuments: Bool = false,
        recentTurns: [StudioAgentTurnMemory] = [],
        previousOutputFiles: [IntentFile] = [],
        onProgress: @escaping @Sendable (String) -> Void,
        onPhaseChanged: @escaping @Sendable (StudioExecutionPhase) -> Void = { _ in },
        onStepStarted: @escaping @Sendable (String, String) -> Void = { _, _ in },
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStepCompleted: @escaping @Sendable (StudioLiveStep) -> Void = { _ in },
        onPlanReady: @escaping @Sendable (String) -> Void = { _ in },
        onPlannedSteps: @escaping @Sendable ([String]) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void = { _ in },
        onReasoningWhisper: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> StudioExecutionResult? {
        #if canImport(FoundationModels)
        guard #available(iOS 27.0, macOS 27.0, *) else {
            throw StudioAgentError.unsupportedOS
        }
        try StudioOnDeviceModelProvider.verifyAvailability()

        let workingFiles = files
        let effZIPs = workingFiles.contains { StudioWorkspaceModel.isZIPFile($0) }

        var attachedKinds = Set<StudioMediaKind>()
        if hasVideos { attachedKinds.insert(.video) }
        if hasImages { attachedKinds.insert(.image) }
        if hasAudio { attachedKinds.insert(.audio) }
        if hasPDFs { attachedKinds.insert(.pdf) }
        if effZIPs { attachedKinds.insert(.zip) }
        if hasTextDocuments { attachedKinds.insert(.text) }

        if !workingFiles.isEmpty {
            onPhaseChanged(.inspecting)
            onProgress(String(localized: "Inspecting attached files…"))
        }
        let richFileContext = await StudioFileContextProber.buildRichContext(for: workingFiles)
        try Task.checkCancellation()

        let context = StudioAgentContext(
            initialFiles: files,
            previousOutputFiles: previousOutputFiles,
            usePreviousOutputsInitially: false,
            originalPrompt: prompt,
            onProgress: onProgress,
            onPhaseChanged: onPhaseChanged,
            onStepStarted: onStepStarted,
            onSubProgress: onSubProgress,
            onStepCompleted: onStepCompleted,
            onStreamingText: onStreamingText
        )
        onPhaseChanged(.executing)

        let contextWindowTokens = StudioOnDeviceModelProvider.contextSizeTokens
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.dateFormat = "yyyy-MM-dd (EEE)"
        let currentDateLine = todayFormatter.string(from: .now)

        let memoryBlock: String
        if recentTurns.isEmpty {
            memoryBlock = ""
        } else {
            let lines = recentTurns.suffix(2).map { turn -> String in
                let clippedPrompt = turn.userPrompt.count > 100 ? String(turn.userPrompt.prefix(100)) + "…" : turn.userPrompt
                let clippedSummary = turn.summary.count > 140 ? String(turn.summary.prefix(140)) + "…" : turn.summary
                var line = "- Previous: \"\(clippedPrompt)\" -> \(turn.actionLabel): \(clippedSummary)"
                if !turn.outputFilenames.isEmpty {
                    line += " [outputs: \(turn.outputFilenames.prefix(3).joined(separator: ", "))]"
                }
                return line
            }
            memoryBlock = "\nRecent turns:\n" + lines.joined(separator: "\n") + "\n"
        }

        let planHint = previousOutputFiles.isEmpty
            ? ""
            : "\nPrevious outputs available (\(previousOutputFiles.count)): call `manageWorkspaceFiles(operation: \"usePreviousOutputs\")` if the user refers to the previous turn's output."

        let domainMenu = StudioCapabilityRegistry.domainCatalogForAgent(
            attachedKinds: attachedKinds,
            fileCount: workingFiles.count
        )
        let coreSystemPrompt: String
        if workingFiles.isEmpty {
            coreSystemPrompt = """
            \(Self.sharedAgentSystemHeader)
            Current date: \(currentDateLine)
            Workspace files: none attached.\(memoryBlock)

            Rules:
            1. For questions about media formats, codecs, FFmpeg, Apple media frameworks, or MyConverter, answer clearly and concisely in the user's language without calling tools.
            2. When the user asks to CREATE or GENERATE something file-free (QR code, voice TTS audio, gradient poster, Markdown/PDF/HTML/Office note or document), call `activateMediaToolkit(domains: [...])` to mount the appropriate toolkit, execute the tool, verify `Verified outputs:`, and finish with one crisp sentence in the user's language.
            3. Only when a critical parameter is genuinely ambiguous, call `askUserClarification` with 1 short question and 2-4 clickable options.
            """
        } else {
            coreSystemPrompt = """
            \(Self.sharedAgentSystemHeader)
            Current date: \(currentDateLine)
            Workspace files (\(workingFiles.count)):
            \(richFileContext)\(planHint)\(memoryBlock)

            Rules:
            1. ALWAYS call tools to process, convert, inspect, analyze, or edit attached files — never claim a task was completed without calling a tool.
            2. For any video/audio/image format or codec conversion, VideoToolbox encoding (H.264/HEVC/10-bit HDR/ProRes), bitrate/quality/FPS/trim, -vf/-af/-filter_complex, -map tracks, subtitle extraction/muxing, sync delay, HDR-to-SDR, metadata, or cover art, call `transcodeMedia` directly (leave unmentioned options nil for Auto). Call `inspectOrCompareMedia(operation: "inspectStreams")` first when picking a specific stream index or language.
            3. Chain multiple tools in order whenever needed — each step automatically passes its output files forward while preserving complementary media types. Use `manageWorkspaceFiles` when targeting specific files or branching per file.
            4. Self-verify `Verified outputs:` after every step against the requested format, extension, resolution, codec, duration, and size. If anything mismatches, immediately run a corrective step before finishing.
            5. Only when a critical parameter or target file is genuinely ambiguous, call `askUserClarification` with 1 short question and 2-4 clickable options in the user's language.
            6. After all tool calls finish, reply with one crisp sentence in the same language as the user's prompt.
            """
        }
        let tier1Instructions = """
        \(coreSystemPrompt)

        On-demand native toolkits — call `activateMediaToolkit(domains: [...])` to mount any specialized workflow on the next step (set `replaceExisting: true` when switching stages):
        \(domainMenu)
        """

        let hasExpandedOnDeviceBudget = contextWindowTokens >= 8_192 || StudioOnDeviceModelProvider.isAdvancedOnDeviceVariant
        let visualAttachments: [(image: CGImage, filename: String)] = StudioOnDeviceModelProvider.supportsVisionInput
            ? await loadDownscaledVisionAttachments(
                from: workingFiles,
                hasImages: hasImages,
                hasVideos: hasVideos,
                maxImageAttachments: hasExpandedOnDeviceBudget ? 2 : 1
            )
            : []

        var coreTools = buildCoreTools(
            context: context,
            fileCount: workingFiles.count,
            attachedKinds: attachedKinds,
            hasPreviousOutputs: !previousOutputFiles.isEmpty
        )
        coreTools = await trimToolsToFitContextBudget(
            tools: coreTools,
            instructions: tier1Instructions,
            prompt: prompt,
            contextSize: contextWindowTokens,
            visionAttachmentCount: visualAttachments.count
        )

        let requireInitialToolCall = !coreTools.isEmpty
            && !workingFiles.isEmpty
            && StudioOnDeviceModelProvider.supportsToolCalling
        let reasoningLevel = selectCodexReasoningLevel(
            fileCount: workingFiles.count,
            promptLength: prompt.count
        )
        let maxTier2Tools = hasExpandedOnDeviceBudget ? 6 : 4
        let codexProfile = StudioCodexDynamicProfile(
            model: StudioOnDeviceModelProvider.localLanguageModel,
            coreSystemPrompt: coreSystemPrompt,
            tier1DomainMenu: domainMenu,
            coreTools: coreTools,
            context: context,
            attachedKinds: attachedKinds,
            fileCount: workingFiles.count,
            requireInitialToolCall: requireInitialToolCall,
            maxToolCalls: 8,
            maxTier2Tools: maxTier2Tools,
            reasoningLevel: reasoningLevel,
            compactHistoryMaxChars: hasExpandedOnDeviceBudget ? 480 : 320,
            onReasoningWhisper: onReasoningWhisper,
            onPlanReady: onPlanReady,
            onPlannedSteps: onPlannedSteps
        )
        var session = StudioOnDeviceModelProvider.makeDynamicSession(profile: codexProfile)
        let agentOptions = GenerationOptions(samplingMode: .greedy)

        do {
            let finalResponseText: String
            if workingFiles.isEmpty {
                var streamed = ""
                for try await snapshot in session.streamResponse(
                    to: prompt,
                    options: agentOptions
                ) {
                    try Task.checkCancellation()
                    streamed = snapshot.content
                    if !streamed.isEmpty {
                        onStreamingText(streamed)
                    }
                }
                finalResponseText = streamed
            } else if !visualAttachments.isEmpty {
                let names = visualAttachments.map(\.filename).joined(separator: ", ")
                onReasoningWhisper(String(localized: "Vision · Inspecting \(names)"))
                do {
                    let multimodalPrompt = Prompt {
                        prompt
                        for visual in visualAttachments {
                            Attachment(visual.image).label(visual.filename)
                        }
                    }
                    let response = try await session.respond(
                        to: multimodalPrompt,
                        options: agentOptions
                    )
                    finalResponseText = response.content
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    // If tool steps already ran before throwing, surface to partial-result synthesis instead of double-running.
                    guard await context.executedStepCount() == 0 else {
                        throw error
                    }
                    // Retry text-only on a fresh session so preserved failed multimodal transcript entries do not pollute context.
                    session = StudioOnDeviceModelProvider.makeDynamicSession(profile: codexProfile)
                    let response = try await session.respond(
                        to: prompt,
                        options: agentOptions
                    )
                    finalResponseText = response.content
                }
            } else {
                let response = try await session.respond(
                    to: prompt,
                    options: agentOptions
                )
                finalResponseText = response.content
            }
            try Task.checkCancellation()

            if let whisper = extractLatestReasoningWhisper(from: session.transcript) {
                onReasoningWhisper(whisper)
            }

            if let built = await context.buildFinalResult(agentSummary: finalResponseText) {
                return built
            }

            let directText = finalResponseText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !directText.isEmpty {
                return StudioExecutionResult(
                    summary: String(localized: "Answered with Apple Intelligence."),
                    actionLabel: String(localized: "Apple Intelligence"),
                    systemImage: "sparkles",
                    textOutput: directText,
                    outputFiles: [],
                    completedAt: .now,
                    executedSteps: [String(localized: "Apple Intelligence")]
                )
            }
            throw StudioAgentError.generationFailed(String(localized: "The on-device model returned an empty response."))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let primaryError = error
            if let partial = await context.buildFinalResult(agentSummary: nil) {
                if partial.outputFiles.isEmpty,
                   let rawExtracted = partial.textOutput,
                   !rawExtracted.isEmpty,
                   partial.systemImage != "sparkles" {
                    let fullText = await context.readFullExtractedText()
                    let sourceText = fullText.count > rawExtracted.count ? fullText : rawExtracted
                    let polished: String?
                    if sourceText.count > 3_200 {
                        onPhaseChanged(.synthesizing)
                        polished = try? await StudioMapReduceIntelligence.analyze(
                            fullText: sourceText,
                            instruction: prompt,
                            currentDateLine: currentDateLine,
                            onProgress: onProgress,
                            onSubProgress: onSubProgress,
                            onStreamingText: onStreamingText
                        )
                    } else {
                        let clipped = rawExtracted.count > 3_800
                            ? String(rawExtracted.prefix(3_800)) + "\n…[truncated]"
                            : rawExtracted
                        let synthesisInstructions = """
                        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
                        Fulfill the user's request directly using the extracted content below.
                        Reply clearly and concisely in the same language as the user's request.
                        """
                        let synthesisQuery = """
                        User request: "\(prompt)"

                        Extracted content:
                        \(clipped)
                        """
                        let synthSession = StudioOnDeviceModelProvider.makeSession(
                            model: StudioOnDeviceModelProvider.permissiveContentModel,
                            instructions: synthesisInstructions
                        )
                        let synthOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
                        var streamedSynth = ""
                        do {
                            for try await snapshot in synthSession.streamResponse(
                                to: synthesisQuery,
                                options: synthOptions
                            ) {
                                try Task.checkCancellation()
                                streamedSynth = snapshot.content
                                onStreamingText(streamedSynth)
                            }
                            polished = streamedSynth.trimmingCharacters(in: .whitespacesAndNewlines)
                        } catch {
                            polished = nil
                        }
                    }

                    if let polished, !polished.isEmpty {
                        _ = try? await context.recordTextIntelligence(
                            title: String(localized: "Apple Intelligence"),
                            content: polished,
                            saveAsFile: false,
                            fileExtension: "md"
                        )
                        if let upgraded = await context.buildFinalResult(agentSummary: nil) {
                            return upgraded
                        }
                    }
                }
                return partial
            }

            // Compact DynamicProfile recovery session under context-window pressure (zero keyword routing)
            let shortNames = workingFiles.prefix(6).map(\.filename).joined(separator: ", ")
            let compactSystemPrompt: String
            if workingFiles.isEmpty {
                compactSystemPrompt = """
                You are MyConverter Studio on-device AI. No files attached.
                Answer media questions directly in the user's language, or call `activateMediaToolkit(domains: [...])` to generate QR codes, voice TTS, posters, or documents.
                """
            } else {
                compactSystemPrompt = """
                You are MyConverter Studio on-device AI. Files (\(workingFiles.count)): \(shortNames).
                Call `transcodeMedia` for FFmpeg/VideoToolbox/ImageIO conversion, `inspectOrCompareMedia` to inspect, or `activateMediaToolkit(domains: [...])` to mount native Apple tools, then reply with one short sentence in the user's language.
                """
            }
            let relevantRecoveryDomains = StudioCapabilityRegistry.relevantDomains(
                attachedKinds: attachedKinds,
                fileCount: workingFiles.count
            )
            let resolvedRecoveryDomains = relevantRecoveryDomains.isEmpty ? StudioMediaDomain.allCases : relevantRecoveryDomains
            let compactDomainList = resolvedRecoveryDomains
                .map(\.rawValue)
                .joined(separator: ", ")
            let recoveryAllowedDomains = resolvedRecoveryDomains.map(\.rawValue)
            var recoveryCoreTools: [any Tool] = []
            if !workingFiles.isEmpty && (attachedKinds.isEmpty
                || attachedKinds.contains(.video)
                || attachedKinds.contains(.audio)
                || attachedKinds.contains(.image)
                || attachedKinds.contains(.text)) {
                recoveryCoreTools.append(StudioTranscodeMediaTool(context: context))
            }
            recoveryCoreTools.append(StudioActivateToolkitTool(context: context, allowedDomainNames: recoveryAllowedDomains))
            if !workingFiles.isEmpty {
                recoveryCoreTools.append(StudioMediaInspectTool(context: context))
            }
            if workingFiles.count >= 2 || !previousOutputFiles.isEmpty {
                recoveryCoreTools.append(StudioWorkspaceFilesTool(context: context))
            }
            let recoveryModel: any LanguageModel = {
                if case .guardrailViolation = primaryError as? LanguageModelSession.GenerationError {
                    return StudioOnDeviceModelProvider.permissiveContentModel
                }
                return StudioOnDeviceModelProvider.localLanguageModel
            }()
            let recoveryProfile = StudioCodexDynamicProfile(
                model: recoveryModel,
                coreSystemPrompt: compactSystemPrompt,
                tier1DomainMenu: "Domains: \(compactDomainList)",
                coreTools: recoveryCoreTools,
                context: context,
                attachedKinds: attachedKinds,
                fileCount: workingFiles.count,
                requireInitialToolCall: !workingFiles.isEmpty && StudioOnDeviceModelProvider.supportsToolCalling,
                maxToolCalls: 4,
                maxTier2Tools: workingFiles.count >= 2 ? 4 : 3,
                reasoningLevel: nil,
                compactHistoryMaxChars: 180,
                onReasoningWhisper: onReasoningWhisper,
                onPlanReady: onPlanReady,
                onPlannedSteps: onPlannedSteps
            )
            let retrySession = StudioOnDeviceModelProvider.makeDynamicSession(profile: recoveryProfile)
            do {
                let retryContent: String
                if workingFiles.isEmpty {
                    var streamedRetry = ""
                    for try await snapshot in retrySession.streamResponse(
                        to: prompt,
                        options: GenerationOptions(samplingMode: .greedy)
                    ) {
                        try Task.checkCancellation()
                        streamedRetry = snapshot.content
                        if !streamedRetry.isEmpty {
                            onStreamingText(streamedRetry)
                        }
                    }
                    retryContent = streamedRetry
                } else {
                    let retryResponse = try await retrySession.respond(
                        to: prompt,
                        options: GenerationOptions(samplingMode: .greedy)
                    )
                    retryContent = retryResponse.content
                }
                try Task.checkCancellation()
                if let built = await context.buildFinalResult(agentSummary: retryContent) {
                    return built
                }
                let retryText = retryContent.trimmingCharacters(in: .whitespacesAndNewlines)
                if !retryText.isEmpty {
                    return StudioExecutionResult(
                        summary: String(localized: "Answered with Apple Intelligence."),
                        actionLabel: String(localized: "Apple Intelligence"),
                        systemImage: "sparkles",
                        textOutput: retryText,
                        outputFiles: [],
                        completedAt: .now,
                        executedSteps: [String(localized: "Apple Intelligence")]
                    )
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw friendlyGenerationError(from: primaryError)
            }
            throw friendlyGenerationError(from: primaryError)
        }
        #else
        throw StudioAgentError.unsupportedOS
        #endif
    }

    /// Prewarms and retains an on-device `FoundationModels` session so the first
    /// Studio prompt starts responding with minimal latency.
    nonisolated static func prewarmSession() {
        #if canImport(FoundationModels)
        guard case .available = StudioOnDeviceModelProvider.primaryModel.availability else { return }
        Task {
            await StudioSessionPrewarmer.shared.prewarmIfNeeded()
        }
        #endif
    }

    #if canImport(FoundationModels)
    /// Builds Tier-1 lean core tools that stay comfortably inside the 4,096-token on-device window.
    /// Supports both file-attached workflows and file-free creation (QR, TTS, posters, docs).
    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func buildCoreTools(
        context: StudioAgentContext,
        fileCount: Int,
        attachedKinds: Set<StudioMediaKind>,
        hasPreviousOutputs: Bool
    ) -> [any Tool] {
        let relevantDomains = StudioCapabilityRegistry.relevantDomains(
            attachedKinds: attachedKinds,
            fileCount: fileCount
        )
        let allowedDomainNames = (relevantDomains.isEmpty ? StudioMediaDomain.allCases : relevantDomains)
            .map(\.rawValue)

        if fileCount == 0 {
            return [
                StudioActivateToolkitTool(context: context, allowedDomainNames: allowedDomainNames),
                StudioClarificationTool(context: context)
            ]
        }

        var tools: [any Tool] = []
        if attachedKinds.isEmpty
            || attachedKinds.contains(.video)
            || attachedKinds.contains(.audio)
            || attachedKinds.contains(.image)
            || attachedKinds.contains(.text) {
            tools.append(StudioTranscodeMediaTool(context: context))
        }
        tools.append(StudioActivateToolkitTool(context: context, allowedDomainNames: allowedDomainNames))
        tools.append(StudioMediaInspectTool(context: context))
        if fileCount >= 2 || hasPreviousOutputs {
            tools.append(StudioWorkspaceFilesTool(context: context))
        }
        tools.append(StudioClarificationTool(context: context))
        return tools
    }

    /// Instantiates the concrete Apple native `Tool`(s) for a dynamically activated `StudioMediaDomain`.
    fileprivate nonisolated static func buildDomainTools(
        for domain: StudioMediaDomain,
        context: StudioAgentContext
    ) -> [any Tool] {
        switch domain {
        case .videoEdit:
            return [StudioVideoTimelineTool(context: context), StudioVideoFrameAndMixTool(context: context)]
        case .videoVisual:
            return [StudioVideoVisualTool(context: context)]
        case .imageEdit:
            return [StudioImageTransformTool(context: context), StudioImageDesignTool(context: context)]
        case .proColorAndRAW:
            return [StudioProColorAndRAWTool(context: context)]
        case .visionMedia:
            return [StudioVisionMediaTool(context: context)]
        case .audioEdit:
            return [StudioAudioEditTool(context: context)]
        case .proAudioDSP:
            return [StudioProAudioDSPTool(context: context)]
        case .mediaCompose:
            return [StudioImageComposeTool(context: context)]
        case .pdfTools:
            return [StudioPDFToolsTool(context: context)]
        case .documentAndText:
            return [StudioDocumentAndTextTool(context: context)]
        case .speechAndSubtitles:
            return [StudioSpeechAndSubtitlesTool(context: context)]
        case .creativeAnd3D:
            return [StudioCreativeAnd3DTool(context: context)]
        case .archiveAndRename:
            return [StudioArchiveTool(context: context), StudioBatchRenameTool(context: context)]
        case .presetsAndBatch:
            return [StudioMediaConvertTool(context: context)]
        case .mediaAILab:
            return [StudioMediaAILabTool(context: context)]
        case .designAndMotionLab:
            return [StudioDesignAndMotionLabTool(context: context)]
        case .devAndDataLab:
            return [StudioDevAndDataLabTool(context: context)]
        case .knowledgeAndResearchLab:
            return [StudioKnowledgeLabTool(context: context)]
        case .templatesAndUtilities:
            return [StudioChartsAndCardsTool(context: context), StudioPDFTemplatesTool(context: context)]
        }
    }

    /// Loads up to `maxImageAttachments` compact downscaled `CGImage` attachments from attached images
    /// (512px when constrained or multiple images are attached, 768px for a single image on 8K+ devices),
    /// OR extracts 1 representative video keyframe via `AVAssetImageGenerator` when a video is attached
    /// without images so visual instructions on videos are also multimodally grounded on-device.
    private nonisolated static func loadDownscaledVisionAttachments(
        from files: [IntentFile],
        hasImages: Bool,
        hasVideos: Bool,
        maxImageAttachments: Int = 2
    ) async -> [(image: CGImage, filename: String)] {
        if hasImages {
            let limit = max(1, min(maxImageAttachments, 2))
            let imageFiles = files.filter {
                StudioWorkspaceModel.isImageFile($0)
                    && URL(filePath: $0.filename).pathExtension.lowercased() != "svg"
            }.prefix(limit)
            let maxPixelSize = (limit == 1 || imageFiles.count >= 2) ? 512 : 768
            var loaded: [(image: CGImage, filename: String)] = []
            for target in imageFiles {
                if Task.isCancelled { return loaded }
                guard let url = target.fileURL else { continue }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { continue }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    loaded.append((cgImage, target.filename))
                }
            }
            if !loaded.isEmpty { return loaded }
        }

        if hasVideos,
           let videoFile = files.first(where: { StudioWorkspaceModel.isVideoFile($0) }),
           let url = videoFile.fileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 640, height: 640)
            let durationSec = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            let sampleSec = (durationSec.isFinite && durationSec > 1.5) ? min(durationSec * 0.2, 5.0) : 0.2
            let time = CMTime(seconds: sampleSec, preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: time).image {
                return [(cgImage, "\(videoFile.filename) (frame)")]
            }
        }

        return []
    }

    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func extractLatestReasoningWhisper(from transcript: Transcript) -> String? {
        for entry in transcript.reversed() {
            if case .reasoning(let reasoning) = entry {
                if let snippet = extractReasoningSnippet(from: reasoning) {
                    return snippet
                }
            }
        }
        return nil
    }

    @available(iOS 27.0, macOS 27.0, *)
    fileprivate nonisolated static func extractReasoningSnippet(from reasoning: Transcript.Reasoning) -> String? {
        let text = reasoning.segments.compactMap { seg -> String? in
            if case .text(let t) = seg { return t.content }
            return nil
        }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        return String(firstLine.prefix(120))
    }

    @available(iOS 27.0, macOS 27.0, *)
    private nonisolated static func selectCodexReasoningLevel(
        fileCount: Int,
        promptLength: Int
    ) -> ContextOptions.ReasoningLevel? {
        guard StudioOnDeviceModelProvider.supportsReasoning else {
            return nil
        }
        if fileCount >= 4 || promptLength >= 160 {
            return .deep
        }
        if fileCount >= 2 || promptLength >= 65 {
            return .moderate
        }
        return .light
    }

    /// Compacts older verbose tool outputs and prunes older reasoning traces in a `Transcript`
    /// history while preserving critical `Verified outputs:` / `Active working files` chaining lines
    /// verbatim so multi-step on-device pipelines stay accurate inside the 4,096-token window.
    @available(iOS 27.0, macOS 27.0, *)
    fileprivate nonisolated static func compactTranscriptEntries(
        _ entries: [Transcript.Entry],
        maxOlderToolOutputChars: Int = 360
    ) -> [Transcript.Entry] {
        let toolOutputIndices = entries.indices.filter { idx in
            if case .toolOutput = entries[idx] { return true }
            return false
        }
        let reasoningIndices = entries.indices.filter { idx in
            if case .reasoning = entries[idx] { return true }
            return false
        }
        guard toolOutputIndices.count > 2 || reasoningIndices.count > 1 else { return entries }

        let protectedToolOutputs = Set(toolOutputIndices.suffix(2))
        let latestReasoningIndex = reasoningIndices.last

        return entries.enumerated().compactMap { idx, entry -> Transcript.Entry? in
            if case .reasoning = entry, idx != latestReasoningIndex {
                return nil
            }
            guard !protectedToolOutputs.contains(idx),
                  case .toolOutput(let output) = entry else {
                return entry
            }
            let rawText = output.segments.compactMap { seg -> String? in
                if case .text(let t) = seg { return t.content }
                return nil
            }.joined(separator: "\n")
            guard rawText.count > maxOlderToolOutputChars else { return entry }

            // Preserve structured output-file verification & active-file lines before truncating
            let lines = rawText.components(separatedBy: .newlines)
            let priorityLines = lines.filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return trimmed.hasPrefix("Verified outputs:")
                    || trimmed.hasPrefix("Total output:")
                    || trimmed.hasPrefix("Active working files")
                    || trimmed.hasPrefix("WARNING:")
                    || trimmed.hasPrefix("- ")
            }.prefix(4)
            let compacted: String
            if !priorityLines.isEmpty {
                let head = String(rawText.prefix(140)).trimmingCharacters(in: .whitespacesAndNewlines)
                let preserved = priorityLines.joined(separator: "\n")
                compacted = String("\(head)\n\(preserved)".prefix(maxOlderToolOutputChars)) + " …[compacted]"
            } else {
                compacted = String(rawText.prefix(maxOlderToolOutputChars)) + " …[compacted]"
            }
            return .toolOutput(
                Transcript.ToolOutput(
                    id: output.id,
                    toolName: output.toolName,
                    segments: [.text(Transcript.TextSegment(content: compacted))]
                )
            )
        }
    }

    /// Uses Apple FoundationModels' exact `tokenCount(for:)` API to keep
    /// instructions + tools + prompt + vision attachments comfortably inside the on-device context window.
    @available(iOS 26.4, macOS 26.4, *)
    private nonisolated static func trimToolsToFitContextBudget(
        tools: [any Tool],
        instructions: String,
        prompt: String,
        contextSize: Int,
        visionAttachmentCount: Int = 0
    ) async -> [any Tool] {
        guard tools.count > 2 else { return tools }
        let model = StudioOnDeviceModelProvider.primaryModel
        let maxInputBudget = max(1_800, Int(Double(contextSize) * 0.66))
        let baseInstructions = (try? await model.tokenCount(for: Instructions(instructions))) ?? 420
        let promptTokens = (try? await model.tokenCount(for: prompt)) ?? 120
        let visionTokens = max(0, visionAttachmentCount) * 380
        var candidate = tools
        while candidate.count > 2 {
            let toolTokens = (try? await model.tokenCount(for: candidate)) ?? (candidate.count * 240)
            if baseInstructions + promptTokens + visionTokens + toolTokens <= maxInputBudget {
                break
            }
            candidate.removeLast()
        }
        return candidate
    }

    private nonisolated static func friendlyGenerationError(from error: Error) -> StudioAgentError {
        if let genError = error as? LanguageModelSession.GenerationError {
            switch genError {
            case .exceededContextWindowSize:
                return .generationFailed(String(localized: "The request or attached files exceeded the on-device model context window. Try fewer files or split into shorter steps."))
            case .guardrailViolation:
                return .generationFailed(String(localized: "On-device safety guardrails blocked this request. Try rephrasing your instruction."))
            case .assetsUnavailable:
                return .modelNotReady
            default:
                break
            }
        }
        return .generationFailed(error.localizedDescription)
    }
    #endif
}

// MARK: - macOS 27 Multi-Profile On-Device DynamicProfile (3-State Orchestrator)

#if canImport(FoundationModels)
@available(iOS 27.0, macOS 27.0, *)
private extension SessionPropertyValues {
    @SessionPropertyEntry
    nonisolated var studioToolCallCount: Int = 0

    /// Tracks `activateMediaToolkit` swaps separately from media execution steps so
    /// mounting a toolkit never prematurely triggers the Finalize profile.
    @SessionPropertyEntry
    nonisolated var studioToolkitSwapCount: Int = 0

    /// Tracks `manageWorkspaceFiles` subset/reorder switches separately so selecting
    /// target files never burns a media execution slot or drops `.required` before processing.
    @SessionPropertyEntry
    nonisolated var studioWorkspaceSwitchCount: Int = 0

    /// Strict 2-slot LRU queue of dynamically mounted `StudioMediaDomain`s updated
    /// natively by `StudioActivateToolkitTool` via `@SessionProperty`.
    @SessionPropertyEntry
    nonisolated var studioActiveDomainQueue: [StudioMediaDomain] = []

    @SessionPropertyEntry
    nonisolated var studioClarificationAsked: Bool = false

    /// Set true immediately after `activateMediaToolkit` mounts or swaps a toolkit and cleared
    /// once a mounted execution tool runs, so multi-stage pipelines enforce `.required` on the
    /// next turn instead of letting the on-device model exit prematurely.
    @SessionPropertyEntry
    nonisolated var studioAwaitingMountedToolExecution: Bool = false

    /// Live media kinds & file count of `context.currentFiles`, refreshed after each tool step
    /// so `DynamicProfile` and `activateMediaToolkit`'s dynamic schema adapt automatically
    /// during multi-stage pipelines (e.g. PDF → images → imageEdit, video → audio → proAudioDSP).
    @SessionPropertyEntry
    nonisolated var studioLiveMediaKinds: Set<StudioMediaKind>? = nil

    @SessionPropertyEntry
    nonisolated var studioLiveFileCount: Int? = nil

    /// Tracks whether the most recent `activateMediaToolkit` call actually mounted/swapped a domain
    /// so invalid or duplicate toolkit calls never burn a swap slot or lock `.required`.
    @SessionPropertyEntry
    nonisolated var studioLastToolkitSwapApplied: Bool = false

    /// Set true when a tool step returns a recoverable diagnostic error so DynamicProfile
    /// keeps `.required` active for self-healing retry without burning an execution slot.
    @SessionPropertyEntry
    nonisolated var studioLastToolCallFailed: Bool = false

    /// Live human-readable step labels emitted as the on-device agent mounts and executes tools.
    @SessionPropertyEntry
    nonisolated var studioPlannedStepLabels: [String] = []
}

/// Declarative macOS 27 `LanguageModelSession.DynamicProfile` orchestrating 3 distinct
/// on-device execution profiles without keyword hardcoding or manual lock bridges:
/// 1. **Core Profile (Tier 1)**: Starts lean with `transcodeMedia`, `inspectOrCompareMedia`,
///    `activateMediaToolkit`, `manageWorkspaceFiles`, and `askUserClarification`. Enforces
///    `ToolCallingMode.required` on turn 0 when files are attached.
/// 2. **Domain-Expanded Profile (Tier 2)**: Activated automatically as soon as `activateMediaToolkit`
///    updates `@SessionProperty(\.studioActiveDomainQueue)`, mounting only the requested Apple
///    native media tools alongside core conversion tools within the device's context budget.
/// 3. **Finalize Profile**: Activated on clarification (`@SessionProperty(\.studioClarificationAsked)`)
///    or `maxToolCalls` with `.disallowed` to guarantee clean termination.
@available(iOS 27.0, macOS 27.0, *)
private nonisolated struct StudioCodexDynamicProfile: LanguageModelSession.DynamicProfile {
    let model: any LanguageModel
    let coreSystemPrompt: String
    let tier1DomainMenu: String
    let coreTools: [any Tool]
    let context: StudioAgentContext
    let attachedKinds: Set<StudioMediaKind>
    let fileCount: Int
    let requireInitialToolCall: Bool
    let maxToolCalls: Int
    let maxTier2Tools: Int
    let reasoningLevel: ContextOptions.ReasoningLevel?
    let compactHistoryMaxChars: Int

    private var effectiveReasoningLevel: ContextOptions.ReasoningLevel? {
        model.capabilities.contains(.reasoning) ? reasoningLevel : nil
    }

    private var effectiveFinalizeReasoningLevel: ContextOptions.ReasoningLevel? {
        nil
    }
    let onReasoningWhisper: @Sendable (String) -> Void
    let onPlanReady: @Sendable (String) -> Void
    let onPlannedSteps: @Sendable ([String]) -> Void

    private let toolCallCount = SessionProperty(\.studioToolCallCount)
    private let toolkitSwapCount = SessionProperty(\.studioToolkitSwapCount)
    private let workspaceSwitchCount = SessionProperty(\.studioWorkspaceSwitchCount)
    private let activeDomainQueue = SessionProperty(\.studioActiveDomainQueue)
    private let clarificationAsked = SessionProperty(\.studioClarificationAsked)
    private let awaitingMountedToolExecution = SessionProperty(\.studioAwaitingMountedToolExecution)
    private let liveMediaKinds = SessionProperty(\.studioLiveMediaKinds)
    private let liveFileCount = SessionProperty(\.studioLiveFileCount)
    private let lastToolkitSwapApplied = SessionProperty(\.studioLastToolkitSwapApplied)
    private let lastToolCallFailed = SessionProperty(\.studioLastToolCallFailed)
    private let plannedStepLabels = SessionProperty(\.studioPlannedStepLabels)
    private let maxToolkitSwaps = 6
    private let maxWorkspaceSwitches = 4

    private var liveSupportsTranscode: Bool {
        effectiveFileCount > 0 && (
            effectiveKinds.isEmpty
                || effectiveKinds.contains(.video)
                || effectiveKinds.contains(.audio)
                || effectiveKinds.contains(.image)
                || effectiveKinds.contains(.text)
        )
    }

    private var effectiveKinds: Set<StudioMediaKind> {
        liveMediaKinds.wrappedValue ?? attachedKinds
    }

    private var effectiveFileCount: Int {
        liveFileCount.wrappedValue ?? fileCount
    }

    private var liveRelevantDomains: [StudioMediaDomain] {
        let relevant = StudioCapabilityRegistry.relevantDomains(
            attachedKinds: effectiveKinds,
            fileCount: effectiveFileCount
        )
        return relevant.isEmpty ? StudioMediaDomain.allCases : relevant
    }

    private func makeLiveActivateToolkitTool() -> StudioActivateToolkitTool {
        StudioActivateToolkitTool(
            context: context,
            allowedDomainNames: liveRelevantDomains.map(\.rawValue)
        )
    }

    private var tier1ToolsLive: [any Tool] {
        let liveActivate = makeLiveActivateToolkitTool()
        var tools = coreTools.map { tool in
            tool.name == "activateMediaToolkit" ? liveActivate : tool
        }
        // Respect trimToolsToFitContextBudget on turn 0; only dynamically mount additional
        // core tools once a prior step mutates the workspace (e.g., 0 files -> generated file,
        // or ZIP/PDF -> multiple images) while staying strictly within maxTier2Tools.
        guard liveMediaKinds.wrappedValue != nil || liveFileCount.wrappedValue != nil else {
            return tools
        }
        var seen = Set(tools.map(\.name))
        if liveSupportsTranscode, tools.count < maxTier2Tools, seen.insert("transcodeMedia").inserted {
            tools.append(StudioTranscodeMediaTool(context: context))
        }
        if effectiveFileCount > 0, tools.count < maxTier2Tools, seen.insert("inspectOrCompareMedia").inserted {
            tools.append(StudioMediaInspectTool(context: context))
        }
        if effectiveFileCount >= 2, tools.count < maxTier2Tools, seen.insert("manageWorkspaceFiles").inserted {
            tools.append(StudioWorkspaceFilesTool(context: context))
        }
        return tools
    }

    private var tier1InstructionsText: String {
        let dynamicMenu: String
        if liveMediaKinds.wrappedValue != nil || liveFileCount.wrappedValue != nil {
            dynamicMenu = StudioCapabilityRegistry.domainCatalogForAgent(
                attachedKinds: effectiveKinds,
                fileCount: effectiveFileCount
            )
        } else {
            dynamicMenu = tier1DomainMenu
        }
        return """
        \(coreSystemPrompt)

        On-demand native toolkits — call `activateMediaToolkit(domains: [...])` to mount any specialized workflow on the next step (set `replaceExisting: true` when switching stages):
        \(dynamicMenu)
        """
    }

    private var finalizeInstructionsText: String {
        """
        \(coreSystemPrompt)
        Tool execution is complete. Reply with one crisp final sentence in the same language as the user's prompt.
        """
    }

    /// Mounts newly activated native domain tools first (most recently activated prioritized),
    /// guarantees `activateMediaToolkit` stays available for stage switching, and strictly
    /// enforces `maxTier2Tools` so on-device 4K/8K context budgets are never exceeded.
    private func buildExpandedTools(for orderedDomains: [StudioMediaDomain]) -> [any Tool] {
        var combined: [any Tool] = []
        var seen = Set<String>()
        let needsWorkspaceSelector = effectiveFileCount >= 2 || coreTools.contains(where: { $0.name == "manageWorkspaceFiles" })
        func add(_ tool: any Tool) {
            if seen.insert(tool.name).inserted {
                combined.append(tool)
            }
        }
        // 1. Most recently activated domain's tools always take top priority
        if let latestDomain = orderedDomains.last {
            for tool in StudioAgentRunner.buildDomainTools(for: latestDomain, context: context) {
                add(tool)
            }
        }
        // 2. Always preserve live activateMediaToolkit so multi-stage pipelines can swap domains
        add(makeLiveActivateToolkitTool())

        // 3. Dynamically mount transcodeMedia whenever the live workspace contains transcodable media
        // so format/codec/FFmpeg chaining stays available even under a 4-tool on-device budget.
        if liveSupportsTranscode, combined.count < maxTier2Tools {
            let transcodeTool = coreTools.first(where: { $0.name == "transcodeMedia" })
                ?? StudioTranscodeMediaTool(context: context)
            add(transcodeTool)
        }

        // 4. Mount manageWorkspaceFiles in multi-file / previous-output workflows when budget allows
        if needsWorkspaceSelector && combined.count < maxTier2Tools && !seen.contains("manageWorkspaceFiles") {
            let selector = coreTools.first(where: { $0.name == "manageWorkspaceFiles" })
                ?? StudioWorkspaceFilesTool(context: context)
            add(selector)
        }

        // 5. Mount older domain's tools (if 2 domains are active) while within maxTier2Tools
        if orderedDomains.count > 1 {
            for olderDomain in orderedDomains.dropLast().reversed() {
                for tool in StudioAgentRunner.buildDomainTools(for: olderDomain, context: context) {
                    guard combined.count < maxTier2Tools else { break }
                    add(tool)
                }
            }
        }

        // 6. Fill remaining slots up to maxTier2Tools with live-aware secondary core tools
        let secondaryCoreOrder = ["inspectOrCompareMedia", "askUserClarification"]
        for preferredName in secondaryCoreOrder {
            guard combined.count < maxTier2Tools else { break }
            if let coreTool = coreTools.first(where: { $0.name == preferredName }) {
                add(coreTool)
            } else if preferredName == "inspectOrCompareMedia", effectiveFileCount > 0 {
                add(StudioMediaInspectTool(context: context))
            }
        }
        return combined
    }

    /// Uses compact, file-relevant domain names instead of repeating the full Tier-1 menu,
    /// reclaiming ~450-550 tokens inside the 4K on-device context window for Tier-2 tool schemas.
    private func buildExpandedInstructions(for orderedDomains: [StudioMediaDomain], mountedTools: [any Tool]) -> String {
        let activeSet = Set(orderedDomains)
        let activeNames = orderedDomains.map(\.rawValue).joined(separator: ", ")
        let swappable = liveRelevantDomains
            .filter { !activeSet.contains($0) }
            .map(\.rawValue)
            .joined(separator: ", ")
        let swapHint = swappable.isEmpty
            ? ""
            : " (other domains: \(swappable))"
        let liveFilesNote = (fileCount == 0 && effectiveFileCount > 0)
            ? "\nWorkspace now holds \(effectiveFileCount) newly generated file(s) ready for chaining."
            : ""
        let isTranscodeMounted = mountedTools.contains { $0.name == "transcodeMedia" }
        let transcodeHint = isTranscodeMounted
            ? "Chain with `transcodeMedia` for format conversion, or call `activateMediaToolkit(domains: [...], replaceExisting: true)` to switch stages\(swapHint)."
            : "Call `activateMediaToolkit(domains: [...], replaceExisting: true)` if you need to switch stages\(swapHint)."
        let recoveryNote = lastToolCallFailed.wrappedValue
            ? "\nThe previous tool step returned a recoverable diagnostic — adjust parameters or switch to a better-fitting tool and retry now."
            : ""
        return """
        \(coreSystemPrompt)\(liveFilesNote)\(recoveryNote)

        Active toolkits: \(activeNames).
        Call the mounted tool(s) now. \(transcodeHint) Verify `Verified outputs:`, then reply with one crisp sentence in the user's language.
        """
    }

    private func friendlyToolCallWhisper(toolName: String, stepNumber: Int) -> String {
        switch toolName {
        case "activateMediaToolkit":
            return String(localized: "Selecting Apple native toolkit…")
        case "transcodeMedia":
            return String(localized: "Step \(stepNumber) · Transcoding media")
        case "inspectOrCompareMedia":
            return String(localized: "Step \(stepNumber) · Inspecting media")
        case "manageWorkspaceFiles":
            return String(localized: "Step \(stepNumber) · Organizing workspace files")
        case "askUserClarification":
            return String(localized: "Preparing quick options…")
        case "editVideoTimeline", "styleAndMixVideo":
            return String(localized: "Step \(stepNumber) · Editing video")
        case "extractVideoVisuals":
            return String(localized: "Step \(stepNumber) · Analyzing video frames")
        case "transformImages", "styleImages":
            return String(localized: "Step \(stepNumber) · Processing images")
        case "proColorAndRAW":
            return String(localized: "Step \(stepNumber) · Grading color & RAW")
        case "visionMedia":
            return String(localized: "Step \(stepNumber) · Running Apple Vision")
        case "editAudio":
            return String(localized: "Step \(stepNumber) · Editing audio")
        case "proAudioDSP":
            return String(localized: "Step \(stepNumber) · Mastering audio DSP")
        case "composeImages":
            return String(localized: "Step \(stepNumber) · Composing media")
        case "editPDF":
            return String(localized: "Step \(stepNumber) · Editing PDF")
        case "processDocuments":
            return String(localized: "Step \(stepNumber) · Processing document")
        case "speechAndSubtitles":
            return String(localized: "Step \(stepNumber) · Speech & subtitles")
        case "creativeStudio":
            return String(localized: "Step \(stepNumber) · Crafting creative output")
        case "bundleFilesAsZIP", "renameFiles":
            return String(localized: "Step \(stepNumber) · Packaging files")
        case "convertMedia":
            return String(localized: "Step \(stepNumber) · Applying media preset")
        case "mediaAILab":
            return String(localized: "Step \(stepNumber) · Running Media AI Lab")
        case "designAndMotionLab":
            return String(localized: "Step \(stepNumber) · Running Design & Motion Lab")
        case "devAndDataLab":
            return String(localized: "Step \(stepNumber) · Running Dev & Data Lab")
        case "knowledgeAndResearchLab":
            return String(localized: "Step \(stepNumber) · Synthesizing research & notes")
        case "chartsAndCards":
            return String(localized: "Step \(stepNumber) · Generating chart or card")
        case "pdfTemplates":
            return String(localized: "Step \(stepNumber) · Building PDF template")
        default:
            return String(localized: "Step \(stepNumber) · Running Studio tool")
        }
    }

    private func handleReasoning(_ reasoning: Transcript.Reasoning) {
        if let snippet = StudioAgentRunner.extractReasoningSnippet(from: reasoning) {
            onReasoningWhisper(snippet)
            onPlanReady(snippet)
        }
    }

    private func handleToolCall(_ toolCall: Transcript.ToolCall) {
        let stepNum = toolCallCount.wrappedValue + 1
        let whisper = friendlyToolCallWhisper(toolName: toolCall.toolName, stepNumber: stepNum)
        onReasoningWhisper(whisper)
        if toolCall.toolName != "activateMediaToolkit" && toolCall.toolName != "askUserClarification" {
            var labels = plannedStepLabels.wrappedValue
            let cleanLabel = whisper.replacingOccurrences(of: "Step \(stepNum) · ", with: "")
            if labels.last != cleanLabel {
                labels.append(cleanLabel)
                plannedStepLabels.wrappedValue = labels
                onPlannedSteps(labels)
            }
        }
    }

    private func handleToolOutput(_ toolCall: Transcript.ToolCall) async {
        if toolCall.toolName == "activateMediaToolkit" {
            // Count every activateMediaToolkit invocation (including invalid/duplicate ones)
            // so a confused model can never spin indefinitely before hitting maxToolkitSwaps.
            toolkitSwapCount.wrappedValue += 1
            if lastToolkitSwapApplied.wrappedValue {
                awaitingMountedToolExecution.wrappedValue = !activeDomainQueue.wrappedValue.isEmpty
                lastToolCallFailed.wrappedValue = false
            } else {
                awaitingMountedToolExecution.wrappedValue = false
            }
            lastToolkitSwapApplied.wrappedValue = false
        } else if toolCall.toolName == "manageWorkspaceFiles" {
            workspaceSwitchCount.wrappedValue += 1
            lastToolCallFailed.wrappedValue = false
            let state = await context.currentWorkspaceState()
            liveMediaKinds.wrappedValue = state.kinds
            liveFileCount.wrappedValue = state.fileCount
        } else if toolCall.toolName == "askUserClarification" {
            awaitingMountedToolExecution.wrappedValue = false
            lastToolCallFailed.wrappedValue = false
        } else {
            let wasRecoverableFailure = await context.consumeRecoverableFailureFlag()
            if wasRecoverableFailure {
                lastToolCallFailed.wrappedValue = true
            } else {
                lastToolCallFailed.wrappedValue = false
                toolCallCount.wrappedValue += 1
                awaitingMountedToolExecution.wrappedValue = false
            }
            let state = await context.currentWorkspaceState()
            liveMediaKinds.wrappedValue = state.kinds
            liveFileCount.wrappedValue = state.fileCount
        }
    }

    var body: some LanguageModelSession.DynamicProfile {
        if clarificationAsked.wrappedValue
            || toolCallCount.wrappedValue >= maxToolCalls
            || toolkitSwapCount.wrappedValue >= maxToolkitSwaps
            || workspaceSwitchCount.wrappedValue >= maxWorkspaceSwitches {
            Profile {
                Instructions(finalizeInstructionsText)
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveFinalizeReasoningLevel)
            .toolCallingMode(.disallowed)
            .transcriptErrorHandlingPolicy(.preserveTranscript)
            .historyTransform { entries in
                StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: compactHistoryMaxChars)
            }
        } else if !activeDomainQueue.wrappedValue.isEmpty {
            let expandedTools = buildExpandedTools(for: activeDomainQueue.wrappedValue)
            Profile {
                Instructions(buildExpandedInstructions(for: activeDomainQueue.wrappedValue, mountedTools: expandedTools))
                expandedTools
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveReasoningLevel)
            .toolCallingMode((toolCallCount.wrappedValue == 0 || awaitingMountedToolExecution.wrappedValue || lastToolCallFailed.wrappedValue) ? .required : .allowed)
            .transcriptErrorHandlingPolicy(.preserveTranscript)
            .historyTransform { entries in
                StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: compactHistoryMaxChars)
            }
            .onReasoning { reasoning in
                handleReasoning(reasoning)
            }
            .onToolCall { toolCall in
                handleToolCall(toolCall)
            }
            .onToolOutput { toolCall, _ in
                await handleToolOutput(toolCall)
            }
        } else {
            Profile {
                Instructions(tier1InstructionsText)
                tier1ToolsLive
            }
            .model(model)
            .samplingMode(.greedy)
            .reasoningLevel(effectiveReasoningLevel)
            .toolCallingMode(((toolCallCount.wrappedValue == 0 && requireInitialToolCall) || lastToolCallFailed.wrappedValue) ? .required : .allowed)
            .transcriptErrorHandlingPolicy(.preserveTranscript)
            .historyTransform { entries in
                StudioAgentRunner.compactTranscriptEntries(entries, maxOlderToolOutputChars: compactHistoryMaxChars)
            }
            .onReasoning { reasoning in
                handleReasoning(reasoning)
            }
            .onToolCall { toolCall in
                handleToolCall(toolCall)
            }
            .onToolOutput { toolCall, _ in
                await handleToolOutput(toolCall)
            }
        }
    }
}
#endif

// MARK: - Tier-1 Core Tools (Unified FFmpeg, Dynamic Toolkit Loader, Inspect, Workspace, Clarification)

#if canImport(FoundationModels)

/// Dynamic toolkit loader tool: lets the on-device model mount or swap specialized Apple native
/// media, document, PDF, speech, and creative tools on demand without keyword hardcoding.
/// Uses FoundationModels 27 native `@SessionProperty` and `DynamicGenerationSchema` derived
/// directly from `StudioCapabilityRegistry` / `StudioMediaDomain` (zero hardcoded domain arrays).
@available(iOS 27.0, macOS 27.0, *)
private nonisolated struct StudioActivateToolkitTool: Tool {
    let name = "activateMediaToolkit"
    let context: StudioAgentContext
    let allowedDomainNames: [String]
    private let activeDomainQueue = SessionProperty(\.studioActiveDomainQueue)
    private let lastToolkitSwapApplied = SessionProperty(\.studioLastToolkitSwapApplied)

    var description: String {
        let domainsText = allowedDomainNames.joined(separator: ", ")
        return "Dynamically mounts 1 or 2 specialized Studio toolkits for the next step (\(domainsText)). Set replaceExisting=true when switching to a new stage in a multi-domain pipeline."
    }

    struct Arguments: ConvertibleFromGeneratedContent, Sendable {
        let domains: [String]
        let replaceExisting: Bool?

        init(_ content: GeneratedContent) throws {
            self.domains = try content.value([String].self, forProperty: "domains")
            self.replaceExisting = try? content.value(Bool?.self, forProperty: "replaceExisting")
        }
    }

    @Generable
    struct FallbackSchemaArguments {
        @Guide(description: "1 or 2 Studio toolkit domain names to mount.", .minimumCount(1), .maximumCount(2))
        var domains: [String]

        @Guide(description: "Set true to replace previously mounted domain(s) when moving to a new pipeline stage.")
        var replaceExisting: Bool?
    }

    var parameters: GenerationSchema {
        let choices = allowedDomainNames.isEmpty ? StudioMediaDomain.allCases.map(\.rawValue) : allowedDomainNames
        let domainChoiceSchema = DynamicGenerationSchema(
            name: "StudioMediaDomainName",
            description: "Registered Studio toolkit domain name.",
            anyOf: choices
        )
        let domainsArraySchema = DynamicGenerationSchema(
            arrayOf: domainChoiceSchema,
            minimumElements: 1,
            maximumElements: 2
        )
        let replaceSchema = DynamicGenerationSchema(type: Bool.self)
        let root = DynamicGenerationSchema(
            name: "ActivateMediaToolkitArguments",
            description: "Arguments for dynamically mounting Studio toolkits.",
            properties: [
                .init(name: "domains", description: "1 or 2 Studio toolkit domains to mount.", schema: domainsArraySchema),
                .init(name: "replaceExisting", description: "Set true to replace previously mounted domain(s) when moving to a new pipeline stage.", schema: replaceSchema, isOptional: true)
            ]
        )
        if let compiled = try? GenerationSchema(root: root, dependencies: [domainChoiceSchema]) {
            return compiled
        }
        return FallbackSchemaArguments.generationSchema
    }

    func call(arguments: Arguments) async throws -> String {
        let parsed = arguments.domains.compactMap { StudioMediaDomain(rawValue: $0) }
        guard !parsed.isEmpty else {
            lastToolkitSwapApplied.wrappedValue = false
            let validList = allowedDomainNames.isEmpty
                ? StudioMediaDomain.allCases.map(\.rawValue).joined(separator: ", ")
                : allowedDomainNames.joined(separator: ", ")
            return "No valid domain specified. Choose from: \(validList)."
        }
        let capped = Array(parsed.prefix(2))
        let mountedNames = capped.flatMap { domain in
            StudioAgentRunner.buildDomainTools(for: domain, context: context).map(\.name)
        }
        let currentQueue = activeDomainQueue.wrappedValue
        if !(arguments.replaceExisting ?? false),
           let lastRequested = capped.last,
           currentQueue.last == lastRequested,
           capped.allSatisfy({ currentQueue.contains($0) }) {
            lastToolkitSwapApplied.wrappedValue = false
            return "Toolkit domain(s) \(capped.map(\.rawValue).joined(separator: ", ")) are already mounted. Call \(mountedNames.joined(separator: ", ")) directly now."
        }
        var nextQueue = (arguments.replaceExisting ?? false) ? [] : currentQueue
        for domain in capped {
            nextQueue.removeAll { $0 == domain }
            nextQueue.append(domain)
        }
        if nextQueue.count > 2 {
            nextQueue = Array(nextQueue.suffix(2))
        }
        activeDomainQueue.wrappedValue = nextQueue
        lastToolkitSwapApplied.wrappedValue = true
        return "Activated toolkit domain(s): \(capped.map(\.rawValue).joined(separator: ", ")). Newly mounted tool(s) available now: \(mountedNames.joined(separator: ", ")). Active domain slots (\(nextQueue.count)/2): \(nextQueue.map(\.rawValue).joined(separator: ", ")). Call the mounted tool(s) next."
    }
}

/// Unified FFmpeg + VideoToolbox + ImageIO Transcoder & Filter-Graph Tool.
/// Consolidates basic conversion and advanced multi-input/-map/HDR/subtitle/metadata pipelines
/// into one cohesive schema so complex requests complete in a single pass with minimal token cost.
private nonisolated struct StudioTranscodeMediaTool: Tool {
    let name = "transcodeMedia"
    let description = "Unified FFmpeg, VideoToolbox, AudioToolbox & ImageIO converter for any video/audio/image/subtitle format (mp4, mov, m4v, mkv, webm, avi, flv, wmv, mxf, 3gp, ts, gif, apng, mp3, m4a, m4r, aac, wav, flac, opus, ogg, aiff, caf, ac3, png, jpg, webp, heic, heif, avif, tiff, bmp, srt, vtt, ass): codec/profile (h264_videotoolbox, hevc_videotoolbox, prores_videotoolbox, libvpx-vp9, libsvtav1, aac_at, alac_at, copy), 10-bit HDR preservation or HDR-to-SDR tone-mapping, targetSizeMB (video & audio), quality/bitrate/FPS/sample-rate/channels, trim, -vf/-af/-filter_complex, -map stream selection, soft subtitle muxing, audio/subtitle sync delay, metadata tags/strip, and cover art. Leave unmentioned options nil for Auto."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Output extension without dot (mp4, mov, m4v, mkv, webm, avi, flv, wmv, mxf, 3gp, ts, gif, apng, mp3, m4a, m4r, aac, wav, flac, opus, ogg, aiff, caf, ac3, png, jpg, webp, heic, heif, avif, tiff, bmp, srt, vtt, ass).")
        var outputExtension: String

        @Guide(description: "Optional video codec (h264_videotoolbox, hevc_videotoolbox, prores_videotoolbox, libvpx-vp9, libsvtav1, copy).")
        var videoCodec: String?

        @Guide(description: "Optional video profile: ProRes (proxy, lt, 422, hq, 4444) or H.264/HEVC (baseline, main, high, main10).")
        var videoProfile: String?

        @Guide(description: "Optional audio codec (aac, aac_at, libmp3lame, flac, libopus, alac, alac_at, ac3, pcm_s16le, copy).")
        var audioCodec: String?

        @Guide(description: "Optional quality 1-100 (higher = better).")
        var quality: Int?

        @Guide(description: "Optional video bitrate in kbps.")
        var videoBitrateKbps: Int?

        @Guide(description: "Optional audio bitrate in kbps (e.g. 128, 192, 320).")
        var audioBitrateKbps: Int?

        @Guide(description: "Optional output FPS (e.g. 24, 30, 60).")
        var frameRate: Double?

        @Guide(description: "Optional audio sample rate Hz (44100, 48000, 16000) or channels via audioChannels.")
        var sampleRateHz: Int?

        @Guide(description: "Optional audio channels (1 mono, 2 stereo).")
        var audioChannels: Int?

        @Guide(description: "Optional start offset in seconds (-ss).")
        var startSeconds: Double?

        @Guide(description: "Optional clip duration in seconds (-t).")
        var durationSeconds: Double?

        @Guide(description: "Optional FFmpeg -vf video filter (e.g. 'scale=1280:-2', 'bwdif', 'hflip').")
        var videoFilter: String?

        @Guide(description: "Optional FFmpeg -af audio filter (e.g. 'loudnorm', 'volume=1.5').")
        var audioFilter: String?

        @Guide(description: "Optional multi-input -filter_complex graph (e.g. '[0:v][1:v]overlay=20:20[outv]').")
        var filterComplex: String?

        @Guide(description: "Optional -map stream selectors (e.g. ['0:v:0', '0:a:1'] or ['0:s:0']).")
        var mapStreams: [String]?

        @Guide(description: "Optional soft subtitle codec (mov_text, srt, ass, webvtt, copy) and 3-letter ISO language (kor, eng, jpn).")
        var subtitleCodec: String?

        @Guide(description: "Optional 3-letter ISO subtitle language (kor, eng, jpn).")
        var subtitleLanguage: String?

        @Guide(description: "Optional audio sync offset seconds (-itsoffset; + delays, - advances).")
        var audioDelaySeconds: Double?

        @Guide(description: "Optional subtitle sync offset seconds (-itsoffset).")
        var subtitleDelaySeconds: Double?

        @Guide(description: "Optional pixel format (e.g. yuv420p, p010le).")
        var pixelFormat: String?

        @Guide(description: "True to tone-map HDR video to SDR (BT.709 yuv420p).")
        var toneMapHDRToSDR: Bool?

        @Guide(description: "True to preserve 10-bit HDR (HEVC Main10 p010le + BT.2020 PQ).")
        var preserveHDR10Bit: Bool?

        @Guide(description: "True to strip all container metadata (-map_metadata -1).")
        var stripMetadata: Bool?

        @Guide(description: "Optional metadata tags separated by ';' (e.g. 'title=Song; artist=IU; album=Palette').")
        var metadataTags: String?

        @Guide(description: "True to attach accompanying image file as album cover art (attached_pic).")
        var attachCoverArt: Bool?

        @Guide(description: "True to strip audio (-an).")
        var disableAudio: Bool?

        @Guide(description: "True to strip embedded subtitle streams (-sn).")
        var disableSubtitles: Bool?

        @Guide(description: "Optional target output size in MB (auto-calculates video bitrate from duration, e.g. 8, 25).")
        var targetSizeMB: Double?

        @Guide(description: "True to preserve video transparency/alpha channel (ProRes 4444, HEVC with alpha, VP9 yuva420p, or animated WebP).")
        var preserveAlpha: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let request = StudioCustomFFmpegRequest(
            outputExtension: arguments.outputExtension,
            videoFilter: arguments.videoFilter,
            audioFilter: arguments.audioFilter,
            filterComplex: arguments.filterComplex,
            mapStreams: arguments.mapStreams,
            videoCodec: arguments.videoCodec,
            videoProfile: arguments.videoProfile,
            audioCodec: arguments.audioCodec,
            subtitleCodec: arguments.subtitleCodec,
            subtitleLanguage: arguments.subtitleLanguage,
            videoBitrateKbps: arguments.videoBitrateKbps,
            audioBitrateKbps: arguments.audioBitrateKbps,
            quality: arguments.quality,
            sampleRateHz: arguments.sampleRateHz,
            audioChannels: arguments.audioChannels,
            frameRate: arguments.frameRate,
            startSeconds: arguments.startSeconds,
            durationSeconds: arguments.durationSeconds,
            audioDelaySeconds: arguments.audioDelaySeconds,
            subtitleDelaySeconds: arguments.subtitleDelaySeconds,
            pixelFormat: arguments.pixelFormat,
            toneMapHDRToSDR: arguments.toneMapHDRToSDR ?? false,
            preserveHDR10Bit: arguments.preserveHDR10Bit ?? false,
            stripMetadata: arguments.stripMetadata ?? false,
            metadataTags: arguments.metadataTags,
            attachCoverArt: arguments.attachCoverArt ?? false,
            disableAudio: arguments.disableAudio ?? false,
            disableSubtitles: arguments.disableSubtitles ?? false,
            targetSizeMB: arguments.targetSizeMB,
            preserveAlpha: arguments.preserveAlpha ?? false
        )
        return try await context.executeCustomFFmpegWithRecovery(request)
    }
}

/// Media Inspection, Stream Indices, SSIM/PSNR Quality, EXIF & Checksum Tool
private nonisolated struct StudioMediaInspectTool: Tool {
    let name = "inspectOrCompareMedia"
    let description = "Inspect codecs/resolution/HDR/duration (inspectBatch); inspect exact FFmpeg stream indices (0:v:0, 0:a:0, 0:s:0), language tags, metadata, and chapters before -map (inspectStreams); measure objective SSIM/PSNR video quality between 2 videos (compareQualitySSIM); inspect photo EXIF/GPS (inspectPhotoEXIF); extract semantic tags (tagContent); compare 2 files side-by-side (compareFiles); check format compatibility (checkCompatibility); or compute SHA-256 checksums (computeChecksums)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Inspection operation.", .anyOf([
            "inspectBatch", "inspectStreams", "compareQualitySSIM", "inspectPhotoEXIF",
            "tagContent", "compareFiles", "checkCompatibility", "computeChecksums"
        ]))
        var operation: String

        @Guide(description: "For checkCompatibility: target format extension (e.g. mp4, webp, flac).")
        var targetFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "inspectStreams":
            action = .inspectStreams
        case "compareQualitySSIM":
            action = .compareVideoQualitySSIM
        case "inspectPhotoEXIF":
            action = .inspectPhotoEXIF
        case "tagContent":
            action = .tagContentWithAppleIntelligence
        case "compareFiles":
            action = .compareFiles
        case "checkCompatibility":
            action = .checkCompatibility(targetFormat: arguments.targetFormat ?? "mp4")
        case "computeChecksums":
            action = .computeFileChecksums
        default:
            action = .inspectBatch
        }
        return try await context.executeAction(action)
    }
}

/// Multi-File Workspace Selector Tool
private nonisolated struct StudioWorkspaceFilesTool: Tool {
    let name = "manageWorkspaceFiles"
    let description = "Selects a subset of attached workspace files by filename or 1-based index, reorders them, restores all originally attached files, or switches to the previous turn's output files. Use when the user targets only specific files or requests different operations on different attached files."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Workspace file operation.", .anyOf([
            "selectByNames", "selectByIndices", "restoreOriginalFiles", "usePreviousOutputs"
        ]))
        var operation: String

        @Guide(description: "For selectByNames: exact or partial filenames in the desired order.")
        var filenames: [String]?

        @Guide(description: "For selectByIndices: 1-based file positions in the desired order (e.g. [2] for the second file).")
        var indices: [Int]?
    }

    func call(arguments: Arguments) async throws -> String {
        await context.manageWorkspaceFiles(
            operation: arguments.operation,
            filenames: arguments.filenames,
            indices: arguments.indices
        )
    }
}

/// Interactive Clarification Tool
@available(iOS 27.0, macOS 27.0, *)
private nonisolated struct StudioClarificationTool: Tool {
    let name = "askUserClarification"
    let description = "Ask the user 1 brief clarifying question with 2 to 4 concrete clickable options ONLY when a critical detail is genuinely ambiguous (such as which attached file to process, target format, aspect ratio, or language) and cannot be safely inferred. Do NOT call for clear requests."
    let context: StudioAgentContext
    private let clarificationAsked = SessionProperty(\.studioClarificationAsked)

    @Generable
    struct Arguments {
        @Guide(description: "One short, clear clarifying question in the exact same language as the user's prompt.")
        var question: String

        @Guide(description: "2 to 4 concise, ready-to-pick answer options in the user's language.")
        var options: [String]
    }

    func call(arguments: Arguments) async throws -> String {
        clarificationAsked.wrappedValue = true
        return await context.recordClarification(
            question: arguments.question,
            options: arguments.options
        )
    }
}

// MARK: - Tier-2 Dynamically Mounted Apple Native Media Domain Tools

// 1a. Image Transform, Resize, Crop & Cleanup Tool (`imageEdit`)
private nonisolated struct StudioImageTransformTool: Tool {
    let name = "transformImages"
    let description = "ImageIO/CoreImage/Metal image transform & cleanup: resize/convert format (WebP/PNG/JPEG/HEIC/AVIF), smart crop or aspect-fit pad, rotate/flip, filters, pro auto-enhance, 2x/4x Metal upscale, trim margins, straighten horizon, strip EXIF/GPS, remove/blur/replace background color, extract transparent handwritten signature PNG (extractSignature), extract animated GIF/APNG frames, or encode image as Base64 Data URI (toBase64DataURI)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Image transform operation.", .anyOf([
            "resize", "smartCrop", "padToAspectRatio", "rotateOrFlip", "applyFilter",
            "proAutoEnhance", "upscaleEnhance", "trimMargins", "straightenHorizon",
            "stripMetadata", "removeBackground", "blurBackground", "replaceBackgroundColor",
            "extractSignature", "extractAnimatedFrames", "toBase64DataURI"
        ]))
        var operation: String

        @Guide(description: "For resize: output format.", .anyOf(["webp", "png", "jpeg", "heic", "avif"]))
        var outputFormat: String?

        @Guide(description: "For resize: target resolution (480p, 720p, 1080p, 1440p, 4K).")
        var resolution: String?

        @Guide(description: "For smartCrop or padToAspectRatio: aspect ratio.", .anyOf(["1:1", "16:9", "9:16", "4:3", "4:5"]))
        var aspectRatio: String?

        @Guide(description: "For padToAspectRatio: fill style (white, black, blur).")
        var padBackgroundStyle: String?

        @Guide(description: "For replaceBackgroundColor: solid hex color (e.g. #FFFFFF).")
        var backgroundHex: String?

        @Guide(description: "For rotateOrFlip: clockwise degrees (90, 180, 270).")
        var rotationDegrees: Int?

        @Guide(description: "For rotateOrFlip: true to flip horizontally.")
        var flipHorizontal: Bool?

        @Guide(description: "For applyFilter: filter style.", .anyOf(["mono", "vivid", "warm", "sepia", "autoEnhance", "blur", "sharpen"]))
        var filterStyle: String?

        @Guide(description: "For upscaleEnhance: scale factor (2 or 4).")
        var upscaleFactor: Int?

        @Guide(description: "For extractAnimatedFrames: max frames to extract (2-36, default 12).")
        var maxFrames: Int?

        @Guide(description: "For removeBackground: true to tightly crop canvas around the isolated subject.")
        var cropToSubject: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "applyFilter":
            let style = StudioImageFilterStyle(rawValue: arguments.filterStyle ?? "") ?? .autoEnhance
            action = .applyImageFilter(style: style)
        case "smartCrop":
            let ratio: SmartCropAspectRatioChoice = switch arguments.aspectRatio {
            case "16:9": .landscape16x9
            case "9:16": .portrait9x16
            case "4:3": .classic4x3
            case "4:5": .social4x5
            default: .square1x1
            }
            action = .smartCrop(aspectRatio: ratio, format: .jpeg)
        case "padToAspectRatio":
            action = .padImagesToAspectRatio(
                aspectRatio: arguments.aspectRatio ?? "1:1",
                backgroundStyle: arguments.padBackgroundStyle ?? "white"
            )
        case "rotateOrFlip":
            action = .rotateOrFlipImages(
                degrees: arguments.rotationDegrees ?? 90,
                flipHorizontal: arguments.flipHorizontal ?? false
            )
        case "stripMetadata":
            action = .stripMetadata(format: .jpeg)
        case "proAutoEnhance":
            action = .proAutoEnhanceImages
        case "extractAnimatedFrames":
            action = .extractAnimatedImageFrames(maxFrames: max(2, min(arguments.maxFrames ?? 12, 36)))
        case "upscaleEnhance":
            let factor = Double(arguments.upscaleFactor ?? 2)
            action = .upscaleImages(scaleFactor: max(1.5, min(factor, 4.0)), denoise: true)
        case "trimMargins":
            action = .trimImageMargins
        case "straightenHorizon":
            action = .straightenHorizon
        case "removeBackground":
            action = .removeBackground(cropToSubject: arguments.cropToSubject ?? false)
        case "blurBackground":
            action = .blurImageBackground(blurRadius: 18.0)
        case "replaceBackgroundColor":
            action = .replaceImageBackgroundColor(hexColor: arguments.backgroundHex ?? "#FFFFFF")
        case "extractSignature":
            action = .extractSignaturePNG
        case "toBase64DataURI":
            action = .convertImageToBase64DataURI
        default:
            let res = StudioAgentParsing.resolution(from: arguments.resolution) ?? .fhd1080p
            let fmt = ImageOutputFormatChoice(rawValue: arguments.outputFormat?.lowercased() ?? "") ?? .webp
            action = .resizeImages(resolution: res, format: fmt, quality: .high)
        }
        return try await context.executeAction(action)
    }
}

// 1b. Image Styling, Watermark, Frames & Export Packs Tool (`imageEdit`)
private nonisolated struct StudioImageDesignTool: Tool {
    let name = "styleImages"
    let description = "Image styling, framing & packaging: text/tiled/logo watermark, App Icon set ZIP, social crop pack (1:1+4:5+9:16+16:9), circular avatar, rounded corners, grid split, polaroid/border/screenshot mockup frame, printable ID photo sheet, die-cut stickers, or retro 35mm film date stamp."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Image styling operation.", .anyOf([
            "watermark", "tiledWatermark", "overlayLogo", "createIconSet",
            "socialCropPack", "circularAvatar", "roundedCorners", "gridSplit",
            "polaroidFrame", "borderFrame", "screenshotMockup", "idPhotoSheet",
            "dieCutStickers", "dateStamp"
        ]))
        var operation: String

        @Guide(description: "For watermark, tiledWatermark, polaroidFrame, or dateStamp: text or caption.")
        var captionOrText: String?

        @Guide(description: "For borderFrame: border hex color (e.g. #FFFFFF).")
        var borderHex: String?

        @Guide(description: "For screenshotMockup: visual theme (dark, light, sunset, ocean).")
        var mockupTheme: String?

        @Guide(description: "For circularAvatar: output size in px (128-2048, default 512).")
        var avatarSizePx: Int?

        @Guide(description: "For gridSplit: column count (2-6, default 3).")
        var gridColumns: Int?

        @Guide(description: "For gridSplit: row count (2-6, default 3).")
        var gridRows: Int?

        @Guide(description: "For roundedCorners (2-50, default 12) or borderFrame (1-25, default 6): percentage.")
        var cornerOrBorderPercent: Int?

        @Guide(description: "For dieCutStickers: white outline width in px (4-60, default 18).")
        var stickerBorderPx: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "createIconSet":
            action = .createAppIconSet
        case "watermark":
            let text = arguments.captionOrText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .watermarkImages(text: (text?.isEmpty == false) ? text! : "MyConverter Studio")
        case "tiledWatermark":
            let text = arguments.captionOrText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .watermarkImagesTiled(text: (text?.isEmpty == false) ? text! : "PROOF")
        case "overlayLogo":
            action = .overlayLogoOnImages(corner: "bottomRight")
        case "socialCropPack":
            action = .generateSocialCropPack
        case "circularAvatar":
            action = .createCircularAvatar(size: max(128, min(arguments.avatarSizePx ?? 512, 2048)))
        case "roundedCorners":
            action = .applyImageRoundedCorners(cornerRadiusPercent: Double(max(2, min(arguments.cornerOrBorderPercent ?? 12, 50))))
        case "gridSplit":
            action = .splitImageIntoGrid(
                columns: max(2, min(arguments.gridColumns ?? 3, 6)),
                rows: max(2, min(arguments.gridRows ?? 3, 6))
            )
        case "polaroidFrame":
            action = .createPolaroidFrame(caption: arguments.captionOrText)
        case "borderFrame":
            action = .createImageBorderFrame(
                borderPercent: Double(max(1, min(arguments.cornerOrBorderPercent ?? 6, 25))),
                colorHex: arguments.borderHex ?? "#FFFFFF"
            )
        case "screenshotMockup":
            action = .createScreenshotMockup(theme: arguments.mockupTheme ?? "dark")
        case "idPhotoSheet":
            action = .createPassportIDPhotoSheet
        case "dieCutStickers":
            action = .createDieCutStickers(borderWidth: max(4, min(arguments.stickerBorderPx ?? 18, 60)))
        case "dateStamp":
            action = .stampPhotoDateOverlay(customDateText: arguments.captionOrText)
        default:
            action = .generateSocialCropPack
        }
        return try await context.executeAction(action)
    }
}

// 2. Pro Color, Camera RAW, LUT, ICC & Creative Metal Tool (`proColorAndRAW`)
private nonisolated struct StudioProColorAndRAWTool: Tool {
    let name = "proColorAndRAW"
    let description = "Pro Apple CoreImage/Metal/ImageIO imaging: develop Camera RAW (DNG/CR3/NEF/ARW) with Display P3/EV/preset, extract or apply 3D .cube cinematic LUT, inspect or convert ICC color profile (Display P3/sRGB/CMYK), create macOS dynamic Light/Dark HEIC wallpaper, blend Vision-aligned computational long exposure (from video or burst photos), apply cinematic depth bokeh, fine-tune brightness/contrast/saturation, selective color pop, studio portrait backdrop, product studio packshot, extract dominant color palette PNG/HEX, vectorize bitmap to scalable SVG, or apply duotone/vintageFilm/tiltShift/pixelArt/comicArt/lineArt."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Pro color/RAW/Metal operation.", .anyOf([
            "developCameraRAW", "extractCinematicLUT", "applyColorLUT", "inspectOrConvertICC",
            "dynamicWallpaperHEIC", "computationalLongExposure", "cinematicDepthBokeh",
            "adjustColor", "selectiveColorPop", "studioPortraitBackdrop", "productPackshot",
            "extractColorPalette", "vectorizeToSVG", "duotone", "vintageFilm",
            "tiltShift", "pixelArt", "comicArt", "lineArt"
        ]))
        var operation: String

        @Guide(description: "For developCameraRAW: preset (natural/vivid/cinematic/portrait/bw). For inspectOrConvertICC: mode (inspect/convert). For computationalLongExposure: mode (silkWater/lightTrails/crowdRemove). For studioPortraitBackdrop/productPackshot/duotone: style/theme.")
        var styleOrMode: String?

        @Guide(description: "For developCameraRAW: output format (heic/jpeg/png/tiff). For inspectOrConvertICC: target profile (Display P3, sRGB, Adobe RGB, CMYK).")
        var targetFormatOrProfile: String?

        @Guide(description: "For developCameraRAW: exposure EV (-3.0 to +3.0). For applyColorLUT: intensity (0.1 to 1.0). For cinematicDepthBokeh: blur radius (4 to 40). For adjustColor: brightness (-0.5 to 0.5).")
        var primaryValue: Double?

        @Guide(description: "For adjustColor: contrast (0.5 to 2.0, default 1.0).")
        var contrast: Double?

        @Guide(description: "For adjustColor: saturation (0.0 to 2.0, default 1.0).")
        var saturation: Double?

        @Guide(description: "For extractColorPalette: color count (3-8). For vectorizeToSVG: color layers (2-8). For computationalLongExposure: frame count (6-36).")
        var count: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "developCameraRAW":
            action = .developCameraRAW(
                preset: arguments.styleOrMode ?? "natural",
                exposureEV: max(-3.0, min(arguments.primaryValue ?? 0.0, 3.0)),
                outputFormat: arguments.targetFormatOrProfile ?? "heic"
            )
        case "extractCinematicLUT":
            action = .extractCinematicLUT
        case "applyColorLUT":
            action = .applyColorLUT(intensity: max(0.1, min(arguments.primaryValue ?? 1.0, 1.0)))
        case "inspectOrConvertICC":
            action = .inspectOrConvertICCProfile(
                mode: arguments.styleOrMode ?? "convert",
                targetProfileName: arguments.targetFormatOrProfile ?? "Display P3"
            )
        case "dynamicWallpaperHEIC":
            action = .createDynamicAppearanceWallpaperHEIC
        case "computationalLongExposure":
            action = .createComputationalLongExposure(
                mode: arguments.styleOrMode ?? "silkWater",
                frameCount: max(4, min(arguments.count ?? 18, 48)),
                stabilize: true
            )
        case "cinematicDepthBokeh":
            action = .applyCinematicDepthFocus(blurRadius: max(4.0, min(arguments.primaryValue ?? 18.0, 45.0)))
        case "adjustColor":
            action = .adjustImageColor(
                brightness: max(-0.5, min(arguments.primaryValue ?? 0.0, 0.5)),
                contrast: max(0.4, min(arguments.contrast ?? 1.0, 2.2)),
                saturation: max(0.0, min(arguments.saturation ?? 1.0, 2.2))
            )
        case "selectiveColorPop":
            action = .applySelectiveColorPop
        case "studioPortraitBackdrop":
            action = .applyStudioPortraitBackdrop(style: arguments.styleOrMode ?? "softStudio")
        case "productPackshot":
            action = .generateProductStudioPackshot(style: arguments.styleOrMode ?? "minimal")
        case "extractColorPalette":
            action = .extractColorPalette(colorCount: max(3, min(arguments.count ?? 5, 8)))
        case "vectorizeToSVG":
            action = .vectorizeImageToSVG(colorLayers: max(2, min(arguments.count ?? 4, 8)))
        case "duotone":
            action = .applyImageDuotone(theme: arguments.styleOrMode ?? "sunset")
        case "vintageFilm":
            action = .applyImageVintageFilm
        case "tiltShift":
            action = .applyImageTiltShift
        case "pixelArt":
            action = .applyImagePixelArt
        case "comicArt":
            action = .applyImageComicArt
        default:
            action = .createColoringPageLineArt
        }
        return try await context.executeAction(action)
    }
}

// 3. Apple Vision AI Media Tool (`visionMedia`)
private nonisolated struct StudioVisionMediaTool: Tool {
    let name = "visionMedia"
    let description = "Apple Vision AI media workflows: 1-click Privacy Shield (blur/mosaic faces + redact sensitive text + scrub EXIF/GPS), blur or mosaic faces only, redact sensitive text or custom keywords, pick sharpest best shots from multiple photos, find similar/duplicate photo clusters, evaluate photo aesthetics/horizon quality, separate multiple foreground subjects into individual transparent PNGs, scan QR/barcodes, generate QR code PNG (generateQRCode), generate Code128/PDF417/Aztec barcode PNG (generateBarcode), create printable Wi-Fi auto-join QR card (createWiFiQRCard: qrContent='SSID|PASSWORD|WPA'), perspective-deskew document scan, classify visual scenes, or extract text via Vision OCR."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Apple Vision media operation.", .anyOf([
            "privacyShield", "blurFaces", "redactSensitiveText", "pickBestPhotos",
            "findSimilarPhotos", "analyzePhotoQuality", "separateSubjects",
            "scanBarcodes", "generateQRCode", "generateBarcode", "createWiFiQRCard",
            "scanDocument", "cleanDocumentScan", "classifyImages", "extractTextOCR"
        ]))
        var operation: String

        @Guide(description: "For privacyShield or blurFaces: true for pixel mosaic, false for Gaussian blur. For cleanDocumentScan: true for crisp monochrome.")
        var toggleOption: Bool?

        @Guide(description: "For redactSensitiveText: optional custom keywords to redact. For generateBarcode: optional symbology in first item (code128, pdf417, aztec).")
        var keywords: [String]?

        @Guide(description: "For generateQRCode or generateBarcode: URL or text to encode. For createWiFiQRCard: 'SSID|password|WPA' (or just SSID for open Wi-Fi).")
        var qrContent: String?

        @Guide(description: "For pickBestPhotos: number of top photos to pick (default 3).")
        var topCount: Int?

        @Guide(description: "For extractTextOCR on video: optional timestamp in seconds.")
        var timestampSeconds: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "privacyShield":
            action = .createPrivacySafeImages(mosaicFaces: arguments.toggleOption ?? true)
        case "blurFaces":
            action = .blurFacesInImages(mosaic: arguments.toggleOption ?? false)
        case "redactSensitiveText":
            action = .redactSensitiveText(keywords: arguments.keywords ?? [])
        case "pickBestPhotos":
            action = .pickBestPhotos(topCount: max(1, min(arguments.topCount ?? 3, 12)))
        case "findSimilarPhotos":
            action = .findSimilarPhotos(maxDistance: 0.45)
        case "analyzePhotoQuality":
            action = .analyzePhotoQuality
        case "separateSubjects":
            action = .separateImageSubjects
        case "scanBarcodes":
            action = .scanBarcodes
        case "generateQRCode":
            action = .generateQRCode(content: arguments.qrContent ?? "https://apple.com")
        case "generateBarcode":
            let symbology = arguments.keywords?.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "code128"
            action = .generateBarcode(content: arguments.qrContent ?? "1234567890", symbology: symbology.isEmpty ? "code128" : symbology)
        case "createWiFiQRCard":
            let parts = (arguments.qrContent ?? "MyWiFi")
                .split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let ssid = parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "MyWiFi"
            let password = parts.count >= 2 && !parts[1].isEmpty ? parts[1] : nil
            let security = parts.count >= 3 && !parts[2].isEmpty ? parts[2] : (password == nil ? "nopass" : "WPA")
            action = .createWiFiQRCodeCard(ssid: ssid, password: password, security: security)
        case "scanDocument":
            action = .scanDocumentPerspective(enhanceContrast: arguments.toggleOption ?? true)
        case "cleanDocumentScan":
            action = .enhanceCleanDocumentScan(monochrome: arguments.toggleOption ?? false)
        case "classifyImages":
            action = .classifyImages
        default:
            action = .extractTextOCR(timestampSeconds: arguments.timestampSeconds)
        }
        return try await context.executeAction(action)
    }
}

// 4. Image Composition Tool (`mediaCompose`)
private nonisolated struct StudioImageComposeTool: Tool {
    let name = "composeImages"
    let description = "Combine attached images into a multi-page PDF document (1 per page), a multi-up grid contact-sheet PDF (2x2 or 3x3 photos per page), a grid photo collage, a before/after side-by-side comparison image (2 images), a long vertical stitched screenshot strip, a horizontal panorama/filmstrip (stitchHorizontally), an animated GIF sequence (createAnimatedGIF), or a 1080p MP4 slideshow video (automatically muxing attached audio if present)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Composition operation.", .anyOf([
            "combineToPDF", "contactSheetPDF", "createCollage", "sideBySideComparison",
            "stitchVertically", "stitchHorizontally", "createAnimatedGIF", "createSlideshowVideo"
        ]))
        var operation: String

        @Guide(description: "For contactSheetPDF: grid columns per page (2 for 2x2, 3 for 3x3).")
        var gridColumns: Int?

        @Guide(description: "For createCollage, sideBySideComparison, stitchVertically, or stitchHorizontally: output image format.", .anyOf(["jpeg", "png"]))
        var collageFormat: String?

        @Guide(description: "For createSlideshowVideo or createAnimatedGIF: seconds per photo/frame (0.1 to 15.0).")
        var secondsPerPhoto: Double?

        @Guide(description: "For combineToPDF: optional custom PDF document name.")
        var documentName: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "combineToPDF":
            action = .combineImagesToPDF(documentName: arguments.documentName)
        case "contactSheetPDF":
            action = .createImageContactSheetPDF(columns: max(2, min(arguments.gridColumns ?? 2, 3)))
        case "createCollage":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "png" ? .png : .jpeg
            action = .createImageCollage(format: fmt)
        case "sideBySideComparison":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "png" ? .png : .jpeg
            action = .createSideBySideComparison(format: fmt)
        case "stitchVertically":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stitchImagesVertically(format: fmt)
        case "stitchHorizontally":
            let fmt: ThumbnailImageFormatChoice = arguments.collageFormat?.lowercased() == "jpeg" ? .jpeg : .png
            action = .stitchImagesHorizontally(format: fmt)
        case "createAnimatedGIF":
            let delay = max(0.08, min(arguments.secondsPerPhoto ?? 0.45, 3.0))
            action = .createAnimatedGIFFromImages(frameDelaySeconds: delay)
        case "createSlideshowVideo":
            let secs = max(0.5, min(arguments.secondsPerPhoto ?? 2.5, 15.0))
            action = .createSlideshowVideo(secondsPerPhoto: secs)
        default:
            action = .combineImagesToPDF(documentName: nil)
        }
        return try await context.executeAction(action)
    }
}

// 5a. Video Timeline, Speed, Compression & Packaging Tool (`videoEdit`)
private nonisolated struct StudioVideoTimelineTool: Tool {
    let name = "editVideoTimeline"
    let description = "AVFoundation/FFmpeg video timeline & delivery: trim, splitEqualClips, losslessSegmentSplit every N seconds, removeSilence (jump-cut silent pauses), changeSpeed, loopVideo, reverseVideo, createBoomerang, fadeInOut, compressToTargetMB, lossless remux, createGIF, mergeClips, or mute."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video timeline operation.", .anyOf([
            "trim", "splitEqualClips", "losslessSegmentSplit", "removeSilence",
            "changeSpeed", "loopVideo", "reverseVideo", "createBoomerang",
            "fadeInOut", "compressToTargetMB", "remux", "createGIF", "mergeClips", "mute"
        ]))
        var operation: String

        @Guide(description: "For trim: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trim: end time in seconds.")
        var endSeconds: Double?

        @Guide(description: "For splitEqualClips: clip count (2-6).")
        var segmentCount: Int?

        @Guide(description: "For losslessSegmentSplit: segment duration in seconds (e.g. 30, 60).")
        var segmentSeconds: Int?

        @Guide(description: "For changeSpeed: speed multiplier (0.25 to 4.0).")
        var speedMultiplier: Double?

        @Guide(description: "For loopVideo: repeat count (2 to 10, default 3).")
        var loopCount: Int?

        @Guide(description: "For fadeInOut: fade-in duration in seconds (default 1.0).")
        var fadeInSeconds: Double?

        @Guide(description: "For fadeInOut: fade-out duration in seconds (default 1.5).")
        var fadeOutSeconds: Double?

        @Guide(description: "For compressToTargetMB: target size in MB (e.g. 10, 25).")
        var targetSizeMB: Double?

        @Guide(description: "For remux: target container.", .anyOf(["mp4", "mov", "mkv"]))
        var containerFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "losslessSegmentSplit":
            action = .losslessSegmentSplit(segmentSeconds: max(2, min(arguments.segmentSeconds ?? 30, 3600)))
        case "compressToTargetMB":
            action = .compressVideoToTargetSize(targetMB: max(1.0, min(arguments.targetSizeMB ?? 10.0, 4096.0)))
        case "trim":
            let start = max(0, arguments.startSeconds ?? 0)
            let end = max(start + 1.0, arguments.endSeconds ?? (start + 10.0))
            action = .trimVideo(startSeconds: start, endSeconds: end)
        case "splitEqualClips":
            action = .splitVideoIntoEqualClips(segmentCount: max(2, min(arguments.segmentCount ?? 2, 6)))
        case "changeSpeed":
            let speed = StudioAgentParsing.nearestVideoSpeed(arguments.speedMultiplier ?? 2.0)
            action = .changeVideoSpeed(speed: speed)
        case "loopVideo":
            action = .loopVideo(repeatCount: max(2, min(arguments.loopCount ?? 3, 10)))
        case "removeSilence":
            action = .removeVideoSilence
        case "reverseVideo":
            action = .reverseVideo
        case "createBoomerang":
            action = .createBoomerangVideo
        case "fadeInOut":
            action = .addVideoFadeInOut(
                fadeInSeconds: max(0, arguments.fadeInSeconds ?? 1.0),
                fadeOutSeconds: max(0, arguments.fadeOutSeconds ?? 1.5)
            )
        case "mute":
            action = .muteVideo
        case "remux":
            let container: RemuxContainerChoice = switch arguments.containerFormat?.lowercased() {
            case "mov": .mov
            case "mkv": .mkv
            default: .mp4
            }
            action = .remuxVideo(container: container)
        case "createGIF":
            action = .createGIF(resolution: .hd720p, fps: .fps15, speed: .x1_5)
        case "mergeClips":
            action = .mergeVideoClips
        default:
            action = .smartConvert
        }
        return try await context.executeAction(action)
    }
}

// 5b. Video Framing, GPU Overlays & Audio Mixing Tool (`videoEdit`)
private nonisolated struct StudioVideoFrameAndMixTool: Tool {
    let name = "styleAndMixVideo"
    let description = "CoreImage/AVFoundation video framing, overlays & mixing: autoCropBlackBars, applyFilter, addTextOverlay, burnSubtitles, overlayLogo, rotate, flipHorizontal, reframeAspectRatio or cropAspectRatio (9:16/1:1/4:5/16:9), splitScreenCompare, pictureInPicture, muxWithAudio, mixBackgroundMusic, or 2.5D depthParallaxVideo from photo(s)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Video framing, styling, or mixing operation.", .anyOf([
            "autoCropBlackBars", "applyFilter", "addTextOverlay", "burnSubtitles",
            "overlayLogo", "rotate", "flipHorizontal", "reframeAspectRatio",
            "cropAspectRatio", "splitScreenCompare", "pictureInPicture",
            "muxWithAudio", "mixBackgroundMusic", "depthParallaxVideo"
        ]))
        var operation: String

        @Guide(description: "For applyFilter: GPU video filter style (mono, vivid, warm, sepia, autoEnhance, blur, sharpen).")
        var filterStyle: String?

        @Guide(description: "For depthParallaxVideo: camera motion style (dolly, orbit, wipe).")
        var motionStyle: String?

        @Guide(description: "For addTextOverlay: caption, title, or watermark text.")
        var overlayText: String?

        @Guide(description: "For addTextOverlay: vertical placement.", .anyOf(["top", "center", "bottom"]))
        var overlayPosition: String?

        @Guide(description: "For pictureInPicture or overlayLogo: corner placement.", .anyOf([
            "bottomRight", "bottomLeft", "topRight", "topLeft"
        ]))
        var cornerPlacement: String?

        @Guide(description: "For rotate: clockwise degrees (90, 180, or 270).")
        var rotationDegrees: Int?

        @Guide(description: "For reframeAspectRatio or cropAspectRatio: target aspect ratio.", .anyOf(["9:16", "1:1", "4:5", "16:9"]))
        var aspectRatio: String?

        @Guide(description: "For reframeAspectRatio: background fill style.", .anyOf(["blur", "black", "white"]))
        var backgroundStyle: String?

        @Guide(description: "For mixBackgroundMusic: background music volume (0.05 to 1.0, default 0.22).")
        var musicVolume: Double?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "autoCropBlackBars":
            action = .autoCropBlackBars
        case "applyFilter":
            let style = StudioImageFilterStyle(rawValue: arguments.filterStyle ?? "") ?? .autoEnhance
            action = .applyVideoFilter(style: style)
        case "addTextOverlay":
            let text = arguments.overlayText?.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .addVideoTextOverlay(
                text: (text?.isEmpty == false) ? text! : "MyConverter Studio",
                position: arguments.overlayPosition ?? "bottom"
            )
        case "burnSubtitles":
            action = .burnSubtitlesOnVideo
        case "overlayLogo":
            action = .overlayLogoOnVideo(corner: arguments.cornerPlacement ?? "bottomRight")
        case "rotate":
            action = .rotateVideo(degrees: arguments.rotationDegrees ?? 90)
        case "flipHorizontal":
            action = .flipVideoHorizontally
        case "reframeAspectRatio":
            action = .reframeVideo(
                aspectRatio: arguments.aspectRatio ?? "9:16",
                backgroundStyle: arguments.backgroundStyle ?? "blur"
            )
        case "cropAspectRatio":
            action = .cropVideoToAspectRatio(aspectRatio: arguments.aspectRatio ?? "9:16")
        case "splitScreenCompare":
            action = .createSplitScreenVideo
        case "pictureInPicture":
            action = .createPictureInPictureVideo(corner: arguments.cornerPlacement ?? "bottomRight")
        case "muxWithAudio":
            action = .muxVideoAndAudio
        case "mixBackgroundMusic":
            action = .mixBackgroundMusic(musicVolume: Float(arguments.musicVolume ?? 0.22))
        case "depthParallaxVideo":
            action = .createDepthParallaxVideo(motionStyle: arguments.motionStyle ?? "dolly")
        default:
            action = .autoCropBlackBars
        }
        return try await context.executeAction(action)
    }
}

// 6. Video Visuals Tool (`videoVisual`)
private nonisolated struct StudioVideoVisualTool: Tool {
    let name = "extractVideoVisuals"
    let description = "Detect visual scene cuts or lecture slide transitions with Vision FeaturePrint and export timestamped chapter keyframes (detectScenes), build an interactive storyboard HTML (interactiveStoryboard), generate a smart hero thumbnail pack (smartThumbnailPack), extract the sharpest AI-scored best thumbnail, extract an AI highlight video clip (extractHighlightClip), design a cover thumbnail with bold title overlay (createTitleThumbnail), capture a frame at a specific timestamp, extract multiple evenly spaced frames, or build a storyboard contact-sheet grid."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Visual extraction operation.", .anyOf([
            "detectScenes", "interactiveStoryboard", "smartThumbnailPack", "pickBestThumbnail",
            "extractHighlightClip", "createTitleThumbnail", "captureFrameAtTimestamp",
            "extractMultipleFrames", "createStoryboard"
        ]))
        var operation: String

        @Guide(description: "For extractHighlightClip: target highlight clip duration in seconds (3 to 30, default 10).")
        var clipDurationSeconds: Double?

        @Guide(description: "For createTitleThumbnail: bold headline text to overlay on the video cover.")
        var coverTitle: String?

        @Guide(description: "For createTitleThumbnail: optional smaller subtitle below the headline.")
        var coverSubtitle: String?

        @Guide(description: "For captureFrameAtTimestamp: target timestamp in seconds.")
        var timestampSeconds: Double?

        @Guide(description: "For extractMultipleFrames, createStoryboard, or smartThumbnailPack: frame count (2 to 12).")
        var frameCount: Int?

        @Guide(description: "Output image format.", .anyOf(["png", "jpeg"]))
        var format: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let fmt: ThumbnailImageFormatChoice = arguments.format?.lowercased() == "jpeg" ? .jpeg : .png
        let action: StudioResolvedAction
        switch arguments.operation {
        case "detectScenes":
            action = .detectVideoScenes(sensitivity: 0.65, exportKeyframes: true)
        case "interactiveStoryboard":
            action = .generateInteractiveVideoStoryboardHTML
        case "smartThumbnailPack":
            action = .generateSmartVideoThumbnailPack(count: max(1, min(arguments.frameCount ?? 3, 4)))
        case "extractHighlightClip":
            action = .extractVideoHighlightClip(clipDurationSeconds: arguments.clipDurationSeconds ?? 10.0)
        case "createTitleThumbnail":
            action = .createTitleThumbnail(title: arguments.coverTitle ?? "Cover", subtitle: arguments.coverSubtitle)
        case "captureFrameAtTimestamp":
            action = .captureVideoFrameAt(timestampSeconds: max(0, arguments.timestampSeconds ?? 0), format: fmt)
        case "extractMultipleFrames":
            action = .extractMultipleFrames(count: max(2, min(arguments.frameCount ?? 4, 12)), format: fmt)
        case "createStoryboard":
            action = .createVideoStoryboard(frameCount: max(4, min(arguments.frameCount ?? 6, 12)), format: fmt)
        default:
            action = .pickBestThumbnail(format: fmt)
        }
        return try await context.executeAction(action)
    }
}

// 7. Audio Editing Tool (`audioEdit`)
private nonisolated struct StudioAudioEditTool: Tool {
    let name = "editAudio"
    let description = "Core AVFoundation/SoundAnalysis audio editing & analysis: extract or convert audio (MP3/M4A/FLAC/WAV/Opus), create iPhone ringtone (.m4r, max 30s), trim clip, adjust playback speed (0.5x-2.0x), loop 2-10x, split into 2-6 equal parts, normalize loudness, auto-trim silence, merge clips end-to-end or with DJ crossfade, adjust volume/fade-in/fade-out, enhance spoken voice clarity, analyze loudness/LUFS & 3-band FFT spectrum (analyzeAudioSpectrum), classify sound events with Apple SoundAnalysis (classifyAudioSounds) or extract sound highlight (extractSoundHighlight), render waveform PNG or 1080p waveform MP4 video, or apply podcast voice preset."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Core audio operation.", .anyOf([
            "extractAudio", "createRingtoneM4R", "trimAudio", "changeAudioSpeed", "loopAudio",
            "splitEqualClips", "normalizeLoudness", "trimSilence", "mergeAudio", "crossfadeMergeAudio",
            "adjustVolumeOrFade", "enhanceVoice", "analyzeAudioSpectrum", "classifyAudioSounds",
            "extractSoundHighlight", "renderWaveformPNG", "createWaveformVideo", "podcastPreset"
        ]))
        var operation: String

        @Guide(description: "For extractAudio: target audio format.", .anyOf(["mp3", "m4a", "flac", "wav", "opus"]))
        var audioFormat: String?

        @Guide(description: "For trimAudio or createRingtoneM4R: start time in seconds.")
        var startSeconds: Double?

        @Guide(description: "For trimAudio or createRingtoneM4R: end time in seconds (ringtones cap at 30s).")
        var endSeconds: Double?

        @Guide(description: "For changeAudioSpeed: playback speed multiplier (0.5 to 2.0).")
        var speedMultiplier: Double?

        @Guide(description: "For loopAudio (2-10 repeats) or splitEqualClips (2-6 parts).")
        var repeatOrSegmentCount: Int?

        @Guide(description: "For crossfadeMergeAudio: crossfade overlap in seconds (0.5 to 8.0, default 2.5).")
        var crossfadeSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: volume multiplier (0.2 to 2.0, default 1.0).")
        var volumeMultiplier: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-in seconds (default 0).")
        var fadeInSeconds: Double?

        @Guide(description: "For adjustVolumeOrFade: fade-out seconds (default 0).")
        var fadeOutSeconds: Double?

        @Guide(description: "For renderWaveformPNG / createWaveformVideo: title. For extractSoundHighlight: target sound hint.")
        var titleOrSoundHint: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "createRingtoneM4R":
            let start = max(0, arguments.startSeconds ?? 0)
            let dur = arguments.endSeconds.map { max(1.0, min($0 - start, 30.0)) } ?? 30.0
            action = .createRingtoneM4R(startSeconds: start, durationSeconds: dur)
        case "changeAudioSpeed":
            action = .changeAudioSpeed(speedMultiplier: arguments.speedMultiplier ?? 1.5)
        case "analyzeAudioSpectrum":
            action = .analyzeAudioSpectrum
        case "enhanceVoice":
            action = .enhanceVoiceClarity
        case "normalizeLoudness":
            action = .normalizeAudioLoudness
        case "trimSilence":
            action = .trimAudioSilence
        case "mergeAudio":
            action = .mergeAudioClips
        case "loopAudio":
            action = .loopAudio(repeatCount: max(2, min(arguments.repeatOrSegmentCount ?? 3, 10)))
        case "splitEqualClips":
            action = .splitAudioIntoEqualClips(segmentCount: max(2, min(arguments.repeatOrSegmentCount ?? 2, 6)))
        case "crossfadeMergeAudio":
            action = .crossfadeAudioClips(crossfadeSeconds: arguments.crossfadeSeconds ?? 2.5)
        case "trimAudio":
            let start = max(0, arguments.startSeconds ?? 0)
            let end = max(start + 1.0, arguments.endSeconds ?? (start + 15.0))
            action = .trimAudio(startSeconds: start, endSeconds: end)
        case "adjustVolumeOrFade":
            action = .adjustAudioVolume(
                volumeMultiplier: Float(arguments.volumeMultiplier ?? 1.0),
                fadeInSeconds: max(0, arguments.fadeInSeconds ?? 0),
                fadeOutSeconds: max(0, arguments.fadeOutSeconds ?? 0)
            )
        case "renderWaveformPNG":
            action = .renderAudioWaveformPNG(title: arguments.titleOrSoundHint)
        case "createWaveformVideo":
            action = .createWaveformVideo(title: arguments.titleOrSoundHint)
        case "classifyAudioSounds":
            action = .classifyAudioSounds
        case "extractSoundHighlight":
            action = .extractSoundEventHighlightClip(targetSoundHint: arguments.titleOrSoundHint)
        case "podcastPreset":
            action = .applyPreset(preset: .podcastVoice)
        default:
            let fmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .extractAudio(format: fmt)
        }
        return try await context.executeAction(action)
    }
}

// 8. Pro Audio DSP, Spatial Audio, Stems, MIDI & CoreHaptics Tool (`proAudioDSP`)
private nonisolated struct StudioProAudioDSPTool: Tool {
    let name = "proAudioDSP"
    let description = "Pro Apple Accelerate vDSP / AVAudioEngine / CoreHaptics audio processing: LUFS streaming/broadcast mastering (masterAudio), STFT vocal & instrumental stem separation (separateStems: both/vocals/instrumental), HRTF binaural 3D spatial audio (spatial3DAudio), forensic frequency spectrogram PNG (spectrogram), 32-band FFT beat-synced visualizer video (beatVisualizerVideo), audio-to-MIDI transcription (audioToMIDI), MIDI-to-audio synthesis (midiToAudio), CoreHaptics .ahap pattern generation (generateHapticsAHAP), synced lyric video (syncedLyricVideo), or .lrc lyrics export (convertToLRC)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Pro audio DSP operation.", .anyOf([
            "masterAudio", "separateStems", "spatial3DAudio", "spectrogram",
            "beatVisualizerVideo", "audioToMIDI", "midiToAudio",
            "generateHapticsAHAP", "syncedLyricVideo", "convertToLRC"
        ]))
        var operation: String

        @Guide(description: "For masterAudio: preset (streaming/broadcast/podcast/warm/bright). For separateStems: mode (both/vocals/instrumental). For spatial3DAudio: preset (concertHall/studio/orbit/8d). For midiToAudio: timbre (piano/synth/strings). For generateHapticsAHAP: preset (balanced/bass/crisp). For syncedLyricVideo: aspect (9:16/16:9/1:1). For spectrogram: colorMap (magma/viridis/inferno).")
        var presetOrMode: String?

        @Guide(description: "For masterAudio: target loudness in LUFS (e.g. -14.0 for streaming, -16.0 for podcast, -23.0 for broadcast).")
        var targetLUFS: Double?

        @Guide(description: "For spectrogram: frequency scale (log or linear).")
        var scale: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "masterAudio":
            action = .masterOrStyleAudio(
                preset: arguments.presetOrMode ?? "streaming",
                targetLUFS: max(-28.0, min(arguments.targetLUFS ?? -14.0, -6.0))
            )
        case "separateStems":
            action = .separateAudioStems(mode: arguments.presetOrMode ?? "both")
        case "spatial3DAudio":
            action = .renderSpatial3DAudio(preset: arguments.presetOrMode ?? "concertHall")
        case "spectrogram":
            action = .analyzeAudioSpectrogram(
                colorMap: arguments.presetOrMode ?? "magma",
                scale: arguments.scale ?? "log"
            )
        case "beatVisualizerVideo":
            action = .createBeatSyncedVisualizerVideo
        case "audioToMIDI":
            action = .transcribeAudioToMIDI
        case "midiToAudio":
            action = .renderMIDIToAudio(timbre: arguments.presetOrMode ?? "piano")
        case "generateHapticsAHAP":
            action = .generateHapticPatternAHAP(preset: arguments.presetOrMode ?? "balanced")
        case "syncedLyricVideo":
            action = .createSyncedLyricVideo(aspect: arguments.presetOrMode ?? "9:16")
        default:
            action = .convertToLRCLyrics
        }
        return try await context.executeAction(action)
    }
}

// 9. ZIP Archive, Extract & Inspect Tool (`archiveAndRename`)
private nonisolated struct StudioArchiveTool: Tool {
    let name = "bundleFilesAsZIP"
    let description = "Create a downloadable ZIP archive from workspace/generated files (createZIP), extract all files from an attached .zip archive (extractZIP), or list file names and sizes inside a .zip without extracting (inspectZIP)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Archive operation.", .anyOf(["createZIP", "extractZIP", "inspectZIP"]))
        var operation: String?

        @Guide(description: "For createZIP: optional archive filename without extension (e.g. PhotosBundle).")
        var archiveName: String?
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.operation == "extractZIP" {
            return try await context.executeAction(.extractZIPArchive)
        }
        if arguments.operation == "inspectZIP" {
            return try await context.executeAction(.inspectZIPContents)
        }
        return try await context.executeAction(.createZIPArchive(archiveName: arguments.archiveName))
    }
}

// 10. Batch Smart File Renamer Tool (`archiveAndRename`)
private nonisolated struct StudioBatchRenameTool: Tool {
    let name = "renameFiles"
    let description = "Cleanly batch-rename all attached or generated files either with a sequential prefix/suffix/slug, or automatically by EXIF capture date and on-device Vision AI visual content / PDF title (set smartContentRename: true)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "True to auto-name files using EXIF capture date + Vision AI visual subject (for photos), PDF title, or video resolution (e.g. 2026-08-14_sunset_01.jpg).")
        var smartContentRename: Bool?

        @Guide(description: "Optional filename prefix (e.g. Project_2026, Receipt, Photo).")
        var prefix: String?

        @Guide(description: "Optional filename suffix (e.g. final, v2).")
        var suffix: String?

        @Guide(description: "Starting sequence number (default 1).")
        var startNumber: Int?

        @Guide(description: "True to convert filenames to lowercase hyphenated slugs (e.g. my-photo-01.jpg).")
        var lowercaseSlug: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        if arguments.smartContentRename == true {
            return try await context.executeAction(.smartAutoRenameFiles)
        }
        return try await context.executeAction(
            .batchRenameFiles(
                prefix: arguments.prefix,
                suffix: arguments.suffix,
                startNumber: arguments.startNumber ?? 1,
                lowercaseSlug: arguments.lowercaseSlug ?? false
            )
        )
    }
}

// 11. Named Presets & Mixed Batch Conversion Tool (`presetsAndBatch`)
private nonisolated struct StudioMediaConvertTool: Tool {
    let name = "convertMedia"
    let description = "Apply a named use-case preset (Discord, YouTube, Apple HEVC, Smooth GIF, WebP, Transparent PNG, Podcast, Lossless Audio) or convert a mixed batch of videos, images, and audio together."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Preset or mixed-batch operation.", .anyOf([
            "applyPreset", "convertMixedBatch"
        ]))
        var operation: String

        @Guide(description: "For applyPreset: preset identifier.", .anyOf([
            "discordCompact", "youtubeHighQuality", "appleHEVC", "smoothGIF",
            "webImageWebP", "transparentPNG", "podcastVoice", "losslessAudio"
        ]))
        var preset: String?

        @Guide(description: "For convertMixedBatch: target video format (mp4, mov, mkv).")
        var videoFormat: String?

        @Guide(description: "For convertMixedBatch: target image format (webp, png, jpeg, heic, avif).")
        var imageFormat: String?

        @Guide(description: "For convertMixedBatch: target audio format (m4a, mp3, flac, wav, opus).")
        var audioFormat: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "convertMixedBatch":
            let vFmt = VideoOutputFormatChoice(rawValue: arguments.videoFormat?.lowercased() ?? "") ?? .mp4
            let iFmt = ImageOutputFormatChoice(rawValue: arguments.imageFormat?.lowercased() ?? "") ?? .webp
            let aFmt = AudioOutputFormatChoice(rawValue: arguments.audioFormat?.lowercased() ?? "") ?? .m4a
            action = .convertMixedBatch(videoFormat: vFmt, imageFormat: iFmt, audioFormat: aFmt)
        default:
            let preset = ConversionUseCasePreset(rawValue: arguments.preset ?? "") ?? .discordCompact
            action = .applyPreset(preset: preset)
        }
        return try await context.executeAction(action)
    }
}

/// PDFKit All-Purpose PDF Editing, Rendering, Vision OCR & Security Tool
private nonisolated struct StudioPDFToolsTool: Tool {
    let name = "editPDF"
    let description = "PDFKit & Vision OCR suite: merge PDFs (mergePDFs), compress PDF (compressPDF), render pages to PNG/JPEG/HEIC (renderToImages), extract text or Vision OCR from scanned PDFs (extractText / ocrText), embed searchable Vision OCR text layer into a scanned PDF (makeSearchablePDF), inspect PDF structure/metadata/TOC (inspectStructure), highlight comma-separated keywords across pages (highlightKeywords), stamp a signature image onto a PDF page (signWithImage: startPage=optional page, textOrPassword=corner bottomRight/bottomLeft/topRight/topLeft), add header/footer text (addHeaderFooter: textOrPassword='Header|Footer'), prepend a styled cover page (prependCoverPage: textOrPassword='Title|Subtitle|Theme'), extract or split page ranges (extractPages), reverse or remove a page (modifyPages), rotate pages 90/180/270 (rotatePages), stamp page numbers (addPageNumbers), add text watermark (watermark), strip hidden metadata (stripMetadata), convert to Dark Mode PDF (darkModePDF), create 2-up landscape handout (twoUpHandout), or password-encrypt/decrypt PDF (encrypt/decrypt)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "PDF operation.", .anyOf([
            "mergePDFs", "compressPDF", "renderToImages", "extractText", "ocrText", "makeSearchablePDF",
            "inspectStructure", "highlightKeywords", "signWithImage", "addHeaderFooter", "prependCoverPage",
            "extractPages", "modifyPages", "rotatePages", "addPageNumbers", "watermark",
            "stripMetadata", "darkModePDF", "twoUpHandout", "encrypt", "decrypt"
        ]))
        var operation: String

        @Guide(description: "For renderToImages: png, jpeg, or heic.")
        var imageFormat: String?

        @Guide(description: "Start page number (1-based) for extract/render/signWithImage, or page number to remove for modifyPages.")
        var startPage: Int?

        @Guide(description: "End page number (1-based) for extract/render.")
        var endPage: Int?

        @Guide(description: "For extractPages: true to split each page into a separate PDF. For modifyPages: true to reverse page order.")
        var splitOrReverse: Bool?

        @Guide(description: "For rotatePages: 90, 180, or 270.")
        var degrees: Int?

        @Guide(description: "For watermark: watermark text. For encrypt/decrypt: PDF password. For highlightKeywords: comma-separated terms. For signWithImage: corner (bottomRight/bottomLeft/topRight/topLeft). For addHeaderFooter: 'Header|Footer'. For prependCoverPage: 'Title|Subtitle|Theme'.")
        var textOrPassword: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let fmt: ThumbnailImageFormatChoice = {
            switch (arguments.imageFormat ?? "png").lowercased() {
            case "jpg", "jpeg": return .jpeg
            case "heic": return .heic
            default: return .png
            }
        }()
        let action: StudioResolvedAction
        switch arguments.operation {
        case "mergePDFs":
            action = .mergePDFs
        case "compressPDF":
            action = .compressPDF
        case "renderToImages":
            action = .renderPDFToImages(format: fmt, startPage: arguments.startPage, endPage: arguments.endPage)
        case "extractText", "ocrText":
            action = .extractPDFText(startPage: arguments.startPage, endPage: arguments.endPage)
        case "makeSearchablePDF":
            action = .makeSearchablePDF
        case "inspectStructure":
            action = .inspectPDFStructure
        case "highlightKeywords":
            let terms = (arguments.textOrPassword ?? "")
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            action = .highlightPDFKeywords(keywords: terms)
        case "signWithImage":
            let corner = arguments.textOrPassword?.trimmingCharacters(in: .whitespacesAndNewlines)
            let validCorners: Set<String> = ["bottomRight", "bottomLeft", "topRight", "topLeft"]
            action = .signPDFWithImage(
                pageNumber: arguments.startPage,
                corner: (corner.flatMap { validCorners.contains($0) ? $0 : nil }) ?? "bottomRight"
            )
        case "addHeaderFooter":
            let raw = arguments.textOrPassword ?? ""
            let parts = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let header = parts.first.flatMap { $0.isEmpty ? nil : $0 }
            let footer = parts.count > 1 ? (parts[1].isEmpty ? nil : parts[1]) : nil
            action = .addPDFHeaderFooter(headerText: header, footerText: footer)
        case "prependCoverPage":
            let raw = arguments.textOrPassword ?? ""
            let parts = raw.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let title = parts.first.flatMap { $0.isEmpty ? nil : $0 } ?? "Document"
            let subtitle = parts.count > 1 ? (parts[1].isEmpty ? nil : parts[1]) : nil
            let theme = parts.count > 2 ? (parts[2].isEmpty ? "midnight" : parts[2]) : "midnight"
            action = .prependPDFCoverPage(title: title, subtitle: subtitle, theme: theme)
        case "extractPages":
            action = .extractPDFPages(startPage: arguments.startPage, endPage: arguments.endPage, splitIndividually: arguments.splitOrReverse ?? false)
        case "modifyPages":
            action = .modifyPDFPages(reverseOrder: arguments.splitOrReverse ?? false, removePageNumber: arguments.startPage)
        case "rotatePages":
            action = .rotatePDFPages(degrees: arguments.degrees ?? 90)
        case "addPageNumbers":
            action = .addPDFPageNumbers
        case "watermark":
            action = .watermarkPDF(text: arguments.textOrPassword ?? "CONFIDENTIAL")
        case "stripMetadata":
            action = .stripPDFMetadata
        case "darkModePDF":
            action = .createDarkModePDF
        case "twoUpHandout":
            action = .createPDFTwoUpHandout
        case "encrypt":
            action = .encryptPDF(password: arguments.textOrPassword ?? "")
        case "decrypt":
            action = .decryptPDF(password: arguments.textOrPassword ?? "")
        default:
            action = .extractPDFText(startPage: arguments.startPage, endPage: arguments.endPage)
        }
        return try await context.executeAction(action)
    }
}

/// Documents, Office (DOCX/XLSX/PPTX), Structured Configs, SQLite & Scan Tool
private nonisolated struct StudioDocumentAndTextTool: Tool {
    let name = "processDocuments"
    let description = "Process text, code, Office & data files: read/search text (readText), synthesize/summarize long truncated extracted text on-device via Map-Reduce (analyzeLongText: textContent=instruction, targetFormatOrMode=optional md/txt/pdf/html to save), find & replace text (findAndReplace: queryOrTitle=find, textContent=replaceWith), merge text files (mergeTextDocs), generate unified .diff patch between 2 text/code files (unifiedDiff), compute CSV/JSON stats (analyzeData: queryOrTitle=groupColumn, targetFormatOrMode=valueColumn), document word/entity metrics (textMetrics), analyze sentiment & tone (sentimentTone), save synthesized summary/note/report as md/txt/pdf/html (saveTextFile), redact sensitive PII in text docs (redactSensitiveDoc), convert to Markdown (toMarkdown), create/convert DOCX (wordDOCX), XLSX (excelXLSX), PPTX (powerPointPPTX), convert JSON/YAML/TOML/CSV/XML/Plist (convertStructuredConfig), extract tables to CSV (extractTableToCSV), extract structured JSON (extractJSON) or expense CSV (extractExpenseCSV), AI document compare (compareDocuments) or risk/action audit (auditRisksAndActions), publish EPUB (publishEPUB), SQLite report (sqliteReport), encrypt/decrypt vault (vaultEncryptDecrypt), or clean document scan (cleanDocumentScan)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Document operation.", .anyOf([
            "readText", "analyzeLongText", "findAndReplace", "mergeTextDocs", "unifiedDiff", "analyzeData", "textMetrics", "sentimentTone",
            "saveTextFile", "redactSensitiveDoc", "toMarkdown", "wordDOCX", "excelXLSX", "powerPointPPTX",
            "convertStructuredConfig", "extractTableToCSV", "extractJSON", "extractExpenseCSV",
            "compareDocuments", "auditRisksAndActions", "publishEPUB",
            "sqliteReport", "vaultEncryptDecrypt", "cleanDocumentScan"
        ]))
        var operation: String

        @Guide(description: "Target format (e.g. md, txt, pdf, html, docx, xlsx, pptx, json, yaml, toml, csv, xml, plist), vault mode (encrypt/decrypt), or valueColumn for analyzeData.")
        var targetFormatOrMode: String?

        @Guide(description: "Optional search query, find string (findAndReplace), groupColumn (analyzeData), title, table filter, or passphrase.")
        var queryOrTitle: String?

        @Guide(description: "For saveTextFile: full text/Markdown content to save. For findAndReplace: replacement string. For analyzeLongText: optional synthesis instruction.")
        var textContent: String?

        @Guide(description: "Optional slide count (for PPTX) or start line (for readText).")
        var countOrStartLine: Int?

        @Guide(description: "For cleanDocumentScan: true for monochrome B&W scan. For findAndReplace: true for case-sensitive match.")
        var monochrome: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let fmt = arguments.targetFormatOrMode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "md"
        if arguments.operation == "analyzeLongText" {
            let requestedFmt = arguments.targetFormatOrMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let allowedExts: Set<String> = ["md", "txt", "pdf", "html"]
            let saveFile = requestedFmt.map { allowedExts.contains($0) } ?? false
            let ext = saveFile ? (requestedFmt ?? "md") : "md"
            return try await context.synthesizeLongExtractedText(
                instruction: arguments.textContent ?? context.originalPrompt,
                title: arguments.queryOrTitle ?? String(localized: "Apple Intelligence"),
                saveAsFile: saveFile,
                fileExtension: ext
            )
        }
        if arguments.operation == "saveTextFile" {
            let body = arguments.textContent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let resolvedBody: String
            if !body.isEmpty {
                resolvedBody = body
            } else {
                resolvedBody = await context.readFullExtractedText()
            }
            guard !resolvedBody.isEmpty else {
                return "No text content available to save. Extract or read text first, or pass textContent."
            }
            let allowedExts: Set<String> = ["md", "txt", "pdf", "html", "srt", "vtt", "json", "csv"]
            let cleanExt = allowedExts.contains(fmt.lowercased()) ? fmt.lowercased() : "md"
            return try await context.recordTextIntelligence(
                title: arguments.queryOrTitle ?? "Studio Note",
                content: resolvedBody,
                saveAsFile: true,
                fileExtension: cleanExt
            )
        }
        let action: StudioResolvedAction
        switch arguments.operation {
        case "readText":
            action = .readTextDocument(searchQuery: arguments.queryOrTitle, startLine: arguments.countOrStartLine, lineCount: nil)
        case "findAndReplace":
            let findText = arguments.queryOrTitle ?? ""
            guard !findText.isEmpty else {
                return "Specify the text to find in queryOrTitle and replacement text in textContent."
            }
            action = .replaceTextInDocument(find: findText, replaceWith: arguments.textContent ?? "", caseSensitive: arguments.monochrome ?? false)
        case "mergeTextDocs":
            action = .mergeTextDocuments
        case "unifiedDiff":
            action = .generateUnifiedDiffPatch(contextLines: max(1, min(arguments.countOrStartLine ?? 3, 12)))
        case "analyzeData":
            action = .analyzeStructuredData(groupByColumn: arguments.queryOrTitle, valueColumn: arguments.targetFormatOrMode)
        case "textMetrics":
            action = .analyzeDocumentTextMetrics
        case "sentimentTone":
            action = .analyzeDocumentSentiment
        case "toMarkdown":
            action = .convertDocumentToMarkdown
        case "wordDOCX":
            action = .createOrConvertWordDOCX(targetFormat: fmt, titleHint: arguments.queryOrTitle, promptTopic: context.originalPrompt)
        case "excelXLSX":
            action = .createOrConvertExcelXLSX(targetFormat: fmt, titleHint: arguments.queryOrTitle, promptTopic: context.originalPrompt)
        case "powerPointPPTX":
            action = .createOrConvertPresentationPPTX(targetFormat: fmt, theme: "modern", slideCount: max(3, min(20, arguments.countOrStartLine ?? 8)), titleHint: arguments.queryOrTitle, promptTopic: context.originalPrompt)
        case "convertStructuredConfig":
            action = .convertStructuredConfig(targetFormat: fmt)
        case "extractTableToCSV":
            action = .extractTableToCSV
        case "extractJSON":
            action = .extractStructuredDocumentJSON
        case "extractExpenseCSV":
            action = .extractExpenseLedgerCSV
        case "compareDocuments":
            action = .compareDocumentsWithAI
        case "auditRisksAndActions":
            action = .auditDocumentRisksAndActions
        case "publishEPUB":
            action = .publishEBookEPUB
        case "sqliteReport":
            action = .exportSQLiteStudioReport(format: fmt, tableFilter: arguments.queryOrTitle)
        case "vaultEncryptDecrypt":
            action = .encryptOrDecryptVault(mode: fmt, passphrase: arguments.queryOrTitle, hint: nil)
        case "redactSensitiveDoc":
            action = .redactSensitiveDocument
        case "cleanDocumentScan":
            action = .enhanceCleanDocumentScan(monochrome: arguments.monochrome ?? false)
        default:
            action = .readTextDocument(searchQuery: arguments.queryOrTitle, startLine: nil, lineCount: nil)
        }
        return try await context.executeAction(action)
    }
}

/// Apple Speech, Subtitles (SRT/VTT/ASS), On-Device Translation & TTS Tool
private nonisolated struct StudioSpeechAndSubtitlesTool: Tool {
    let name = "speechAndSubtitles"
    let description = "On-device Speech & Translation: transcribe audio/video speech to text (transcribeSpeech), generate SRT subtitles from speech (generateSubtitlesSRT), convert/shift/polish/strip subtitles (editSubtitles), translate text or create bilingual subtitles (translate), synthesize speech audio TTS (synthesizeSpeech), spoken audio briefing (spokenBriefing), two-host conversational AI podcast audio (twoHostPodcast), audiogram quote video (audiogramQuoteVideo), or generate chapters & brief (chaptersAndBrief)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Speech/subtitle operation.", .anyOf([
            "transcribeSpeech", "generateSubtitlesSRT", "editSubtitles", "translate",
            "synthesizeSpeech", "spokenBriefing", "twoHostPodcast", "audiogramQuoteVideo", "chaptersAndBrief"
        ]))
        var operation: String

        @Guide(description: "BCP-47 language code or language name (e.g. ko-KR, en-US, ja-JP, Korean, English).")
        var language: String?

        @Guide(description: "For editSubtitles: mode (convert, shift, strip, polish) and/or target format (srt, vtt, ass).")
        var modeOrFormat: String?

        @Guide(description: "For editSubtitles shift: seconds to shift (+/-). Positive delays subtitles.")
        var shiftSeconds: Double?

        @Guide(description: "For translate: true to produce bilingual subtitles.")
        var bilingualSubtitles: Bool?

        @Guide(description: "For synthesizeSpeech: text to speak.")
        var speechText: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "transcribeSpeech":
            action = .transcribeSpeech(languageCode: arguments.language)
        case "generateSubtitlesSRT":
            action = .generateSubtitlesSRT(languageCode: arguments.language)
        case "editSubtitles":
            let raw = (arguments.modeOrFormat ?? "srt").lowercased()
            let isFmt = ["srt", "vtt", "ass"].contains(raw)
            let mode = isFmt ? "convert" : raw
            let targetFmt = isFmt ? raw : "srt"
            action = .createOrEnhanceSubtitles(
                mode: mode,
                targetFormat: targetFmt,
                targetLanguage: arguments.language,
                shiftSeconds: arguments.shiftSeconds ?? 0,
                promptTopic: context.originalPrompt
            )
        case "translate":
            action = .translateFileWithAppleTranslation(
                targetLanguage: arguments.language ?? "ko",
                bilingualSubtitles: arguments.bilingualSubtitles ?? false
            )
        case "synthesizeSpeech":
            action = .synthesizeSpeechAudio(
                text: arguments.speechText ?? context.originalPrompt,
                languageCode: arguments.language
            )
        case "spokenBriefing":
            action = .generateSpokenAudioBriefing
        case "twoHostPodcast":
            action = .generateTwoHostAIPodcast
        case "audiogramQuoteVideo":
            action = .createAudiogramQuoteVideo
        case "chaptersAndBrief":
            action = .generateMediaChaptersAndBrief
        default:
            action = .transcribeSpeech(languageCode: arguments.language)
        }
        return try await context.executeAction(action)
    }
}

/// Creative, 3D Spatial (USDZ/STL), Vision Pose HUD, Color Swatch & Interactive HTML Tool
private nonisolated struct StudioCreativeAnd3DTool: Tool {
    let name = "creativeStudio"
    let description = "Apple native creative, spatial & publishing engines: 3D USDZ model (spatial3DUSDZ), 3D-printable STL sculpture (sculpt3DSTL), Vision body-pose biomechanics HUD (bodyPoseHUD), depth cover poster (depthCoverPoster), gradient poster (gradientPoster), animated intro title MP4 video with optional BGM (introTitleVideo: titleOrHint=title, subtitleOrMode=subtitle, numericOption=durationSec), GPS route GPX map from geotagged photos (gpsRouteGPX), Adobe .ase color swatch (colorSwatchASE), invisible image seal (invisibleSeal), MusicXML score (musicXMLScore), or interactive HTML (interactiveBriefingHTML, interactiveDashboardHTML, studySheetHTML, travelJournalHTML, brandColorSystemHTML)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Creative operation.", .anyOf([
            "spatial3DUSDZ", "sculpt3DSTL", "bodyPoseHUD", "depthCoverPoster", "gradientPoster", "introTitleVideo",
            "gpsRouteGPX", "colorSwatchASE", "invisibleSeal", "musicXMLScore",
            "interactiveBriefingHTML", "interactiveDashboardHTML",
            "studySheetHTML", "travelJournalHTML", "brandColorSystemHTML"
        ]))
        var operation: String

        @Guide(description: "Optional title, headline, message, or style hint.")
        var titleOrHint: String?

        @Guide(description: "Optional subtitle, mode (embed/inspect for seal; relief/lithophane for STL), or aspect ratio.")
        var subtitleOrMode: String?

        @Guide(description: "Optional count (swatch count, transpose semitones, STL width in mm, or introTitleVideo duration in seconds).")
        var numericOption: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let action: StudioResolvedAction
        switch arguments.operation {
        case "spatial3DUSDZ":
            action = .generateSpatial3DUSDZ
        case "sculpt3DSTL":
            action = .sculptImageTo3DSTL(
                mode: arguments.subtitleOrMode ?? "relief",
                widthMM: Double(max(20, min(300, arguments.numericOption ?? 100))),
                maxDepthMM: 6.0,
                isolateSubject: false
            )
        case "bodyPoseHUD":
            action = .analyzeBodyPoseBiomechanics(style: arguments.titleOrHint ?? "biomechanics")
        case "depthCoverPoster":
            action = .generateDepthCoverPoster(headline: arguments.titleOrHint, subtitle: arguments.subtitleOrMode)
        case "gradientPoster":
            action = .createGradientPoster(
                title: arguments.titleOrHint ?? "Studio Poster",
                subtitle: arguments.subtitleOrMode,
                aspectRatio: "4:5",
                theme: "editorial"
            )
        case "introTitleVideo":
            action = .createIntroTitleVideo(
                title: arguments.titleOrHint ?? "Studio Title",
                subtitle: arguments.subtitleOrMode,
                aspectRatio: "16:9",
                theme: "sunset",
                durationSeconds: Double(max(2, min(arguments.numericOption ?? 5, 20)))
            )
        case "gpsRouteGPX":
            action = .generateGeospatialRouteGPX
        case "colorSwatchASE":
            action = .extractColorSwatchASE(swatchCount: max(3, min(16, arguments.numericOption ?? 8)))
        case "invisibleSeal":
            action = .applyOrInspectInvisibleImageSeal(
                mode: arguments.subtitleOrMode ?? "embed",
                message: arguments.titleOrHint,
                author: nil
            )
        case "musicXMLScore":
            action = .generateMusicXMLScore(titleHint: arguments.titleOrHint, transposeSemitones: arguments.numericOption ?? 0)
        case "interactiveBriefingHTML":
            action = .generateInteractiveBriefingHTML
        case "interactiveDashboardHTML":
            action = .generateInteractiveDataDashboardHTML
        case "studySheetHTML":
            action = .generateInteractiveStudySheetHTML
        case "travelJournalHTML":
            action = .generateTravelPhotoJournalHTML
        case "brandColorSystemHTML":
            action = .generateBrandColorSystemHTML
        default:
            action = .generateInteractiveBriefingHTML
        }
        return try await context.executeAction(action)
    }
}

/// Interactive Apple Native Media AI Labs (`mediaAILab`) — ShazamKit, Speech Diarization, Vision Relight/Coach/FaceCast/Highlights, Spatial Soundstage, Beat Grid & CBZ
private nonisolated struct StudioMediaAILabTool: Tool {
    let name = "mediaAILab"
    let description = "Interactive Apple native media AI labs: ShazamKit audio recognition (audioID), Speech speaker diarization (speechDiarize), Vision+CoreImage portrait relighting (relightStudio), Vision Photo Composition Coach (photoCoach), Face Cast person clustering (faceCast), Best-Shot Curator (bestShotCurator), EXIF camera forensics (exifForensics), Privacy Shield Lab (privacyShieldLab), 3D Parallax Card (parallaxCard / spatialParallaxHTML), Video Highlights (videoHighlights), Pace Director (paceDirector), Smart Chapters (smartChapters), Vocal IQ EQ mastering (vocalIQ), Sound Event Radar (soundRadar), AVAudioEnvironmentNode 3D Soundstage (spatialSoundstage), Accelerate vDSP Beat Grid (beatGrid), Ambient Soundscape (soundscape), Interactive Podcast Show Notes HTML (podcastShowNotesHTML), or Comic CBZ archive (comicCBZ)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Media AI lab operation.", .anyOf([
            "photoCoach", "relightStudio", "bestShotCurator", "faceCast", "exifForensics",
            "privacyShieldLab", "parallaxCard", "spatialParallaxHTML", "videoHighlights",
            "paceDirector", "smartChapters", "audioID", "speechDiarize", "vocalIQ",
            "soundRadar", "spatialSoundstage", "beatGrid", "soundscape",
            "podcastShowNotesHTML", "comicCBZ"
        ]))
        var operation: String

        @Guide(description: "Optional title or focus hint (for comicCBZ title or lab prompt focus).")
        var titleOrHint: String?

        @Guide(description: "For comicCBZ: true for right-to-left manga reading order.")
        var isMangaRTL: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.titleOrHint ?? context.originalPrompt
        let action: StudioResolvedAction
        switch arguments.operation {
        case "photoCoach":
            action = .createOrInspectPhotoCoach(promptTopic: topic)
        case "relightStudio":
            action = .createOrInspectRelightStudio(promptTopic: topic)
        case "bestShotCurator":
            action = .createOrInspectBestShot(promptTopic: topic)
        case "faceCast":
            action = .createOrInspectFaceCast(promptTopic: topic)
        case "exifForensics":
            action = .createOrInspectExifForensics(promptTopic: topic)
        case "privacyShieldLab":
            action = .createOrInspectPrivacyShield(promptTopic: topic)
        case "parallaxCard":
            action = .createOrInspectParallaxCard(promptTopic: topic)
        case "spatialParallaxHTML":
            action = .generateSpatialParallaxCardHTML
        case "videoHighlights":
            action = .createOrInspectVideoHighlights(promptTopic: topic)
        case "paceDirector":
            action = .createOrInspectPaceDirector(promptTopic: topic)
        case "smartChapters":
            action = .createOrInspectSmartChapters(promptTopic: topic)
        case "audioID":
            action = .createOrInspectAudioID(promptTopic: topic)
        case "speechDiarize":
            action = .createOrInspectSpeechDiarize(promptTopic: topic)
        case "vocalIQ":
            action = .createOrInspectVocalIQ(promptTopic: topic)
        case "soundRadar":
            action = .createOrInspectSoundRadar(promptTopic: topic)
        case "spatialSoundstage":
            action = .createOrInspectSpatialSoundstage(promptTopic: topic)
        case "beatGrid":
            action = .createOrInspectBeatGrid(promptTopic: topic)
        case "soundscape":
            action = .createOrInspectSoundscape(promptTopic: topic)
        case "podcastShowNotesHTML":
            action = .generateInteractivePodcastShowNotesHTML
        case "comicCBZ":
            action = .createOrInspectComicCBZ(titleHint: arguments.titleOrHint, isMangaRTL: arguments.isMangaRTL ?? false)
        default:
            action = .createOrInspectPhotoCoach(promptTopic: topic)
        }
        return try await context.executeAction(action)
    }
}

/// Design, Motion, Shader, CAD & Music Lead-Sheet Lab (`designAndMotionLab`)
private nonisolated struct StudioDesignAndMotionLabTool: Tool {
    let name = "designAndMotionLab"
    let description = "Apple native design, motion, shader & CAD labs: Image Playground artwork (imagePlaygroundArt: concept in styleOrHint, style in formatOrStyle), UI Design WCAG Audit HTML (uiDesignAuditHTML), Design Tokens (designTokens: css/json/swift), WCAG Contrast Lab (contrastLab), Color Harmony Lab (colorHarmony), Mesh Gradient Studio (meshGradient), Kinetic Motion Poster (kineticPoster), Liquid Glass App Icon Kit (appIconKit), CoreText Font Specimen (fontSpecimen), Lottie Motion Studio (lottieAnimation), Metal Shader Studio (metalShader), MaterialX PBR (materialXPBR), CAD DXF Blueprint (dxfBlueprint), G-Code Toolpath Lab (gcodeLab), or ChordPro Lead Sheet (chordProSheet)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Design/motion operation.", .anyOf([
            "imagePlaygroundArt", "uiDesignAuditHTML", "designTokens", "contrastLab", "colorHarmony",
            "meshGradient", "kineticPoster", "appIconKit", "fontSpecimen", "lottieAnimation",
            "metalShader", "materialXPBR", "dxfBlueprint", "gcodeLab", "chordProSheet"
        ]))
        var operation: String

        @Guide(description: "Optional concept, mood, finish, shader style, preset, or title hint.")
        var styleOrHint: String?

        @Guide(description: "Optional target format (css, json, swift, svg, pdf, html, cho) or Image Playground style (illustration, animation, sketch) or primary hex color.")
        var formatOrStyle: String?

        @Guide(description: "Optional numeric option (Lottie FPS 15-60, or ChordPro transpose semitones -12...12).")
        var numericOption: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.styleOrHint ?? context.originalPrompt
        let fmt = arguments.formatOrStyle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "json"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "imagePlaygroundArt":
            action = .generateImagePlaygroundArt(
                concept: arguments.styleOrHint ?? context.originalPrompt,
                style: arguments.formatOrStyle ?? "illustration"
            )
        case "uiDesignAuditHTML":
            action = .generateUIDesignAuditHTML
        case "designTokens":
            action = .extractOrGenerateDesignTokens(targetFormat: fmt, promptTopic: topic)
        case "contrastLab":
            action = .createOrInspectContrastLab(promptTopic: topic)
        case "colorHarmony":
            action = .createOrInspectHarmonyLab(promptTopic: topic)
        case "meshGradient":
            action = .createOrInspectMeshGradient(moodHint: arguments.styleOrHint, promptTopic: topic)
        case "kineticPoster":
            action = .createOrInspectKineticPoster(promptTopic: topic)
        case "appIconKit":
            action = .createOrInspectAppIconKit(promptTopic: topic)
        case "fontSpecimen":
            action = .generateFontSpecimenStudio
        case "lottieAnimation":
            let hex = arguments.formatOrStyle.flatMap { $0.hasPrefix("#") ? $0 : nil }
            action = .createOrCustomizeLottieAnimation(
                preset: arguments.styleOrHint,
                fps: max(15, min(arguments.numericOption ?? 30, 60)),
                primaryHex: hex,
                promptTopic: topic
            )
        case "metalShader":
            action = .generateOrInspectMetalShader(styleHint: arguments.styleOrHint, promptTopic: topic)
        case "materialXPBR":
            action = .synthesizeOrInspectMaterialX(finishHint: arguments.styleOrHint, promptTopic: topic)
        case "dxfBlueprint":
            action = .createOrInspectDXFBlueprint(targetFormat: fmt, promptTopic: topic)
        case "gcodeLab":
            action = .analyzeOrGenerateGCode(promptTopic: topic)
        case "chordProSheet":
            action = .generateOrConvertChordPro(
                targetFormat: fmt,
                transposeSemitones: max(-12, min(arguments.numericOption ?? 0, 12)),
                titleHint: arguments.styleOrHint,
                promptTopic: topic
            )
        default:
            action = .createOrInspectContrastLab(promptTopic: topic)
        }
        return try await context.executeAction(action)
    }
}

/// Developer, Diagram, Schema, Security & Data Sandbox Lab (`devAndDataLab`)
private nonisolated struct StudioDevAndDataLabTool: Tool {
    let name = "devAndDataLab"
    let description = "Developer, diagram & data labs: JavaScriptCore Code Forge (codeForge), TabularData DataScope (dataScope), Vision Table Forge (tableForge), File X-Ray (fileXRay), Code Architecture Blueprint HTML (codeArchitectureHTML), Mermaid Diagram (mermaidDiagram), Excalidraw Sketch (excalidrawDiagram), Regex Pattern Lab (regexLab), Cron Schedule Lab (cronSchedule), SQL ER Schema (sqlSchema), HTTP Playground (httpCollection), GraphQL Schema (graphqlSchema), Protobuf Schema (protobufSchema), OpenAPI/Config Spec (configSpec), HAR Network Audit/Sanitize (harAudit), X.509 Certificate Lab (certificateLab), Jupyter Notebook .ipynb (jupyterNotebook), Plist/String Catalog Audit (plistOrCatalog), Email .eml Archive Studio (emailEML), or Math Lab (mathLab)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Dev/data lab operation.", .anyOf([
            "codeForge", "dataScope", "tableForge", "fileXRay", "codeArchitectureHTML",
            "mermaidDiagram", "excalidrawDiagram", "regexLab", "cronSchedule", "sqlSchema",
            "httpCollection", "graphqlSchema", "protobufSchema", "configSpec", "harAudit",
            "certificateLab", "jupyterNotebook", "plistOrCatalog", "emailEML", "mathLab"
        ]))
        var operation: String

        @Guide(description: "Optional target format (json, yaml, xml, html, md, py, svg, pem, der, openapi) or diagram type (flowchart, sequence, class, er, gantt).")
        var formatOrType: String?

        @Guide(description: "Optional mode (audit, sanitize, summary, extractAttachments, openapi) or prompt focus.")
        var modeOrHint: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.modeOrHint ?? context.originalPrompt
        let fmt = arguments.formatOrType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "json"
        let mode = arguments.modeOrHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "audit"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "codeForge":
            action = .createOrInspectCodeForge(promptTopic: topic)
        case "dataScope":
            action = .createOrInspectDataScope(promptTopic: topic)
        case "tableForge":
            action = .createOrInspectTableForge(promptTopic: topic)
        case "fileXRay":
            action = .createOrInspectFileXRay(promptTopic: topic)
        case "codeArchitectureHTML":
            action = .generateCodeArchitectureBlueprintHTML
        case "mermaidDiagram":
            action = .createOrInspectMermaidDiagram(diagramType: arguments.formatOrType ?? "flowchart", promptTopic: topic)
        case "excalidrawDiagram":
            action = .createOrConvertExcalidrawDiagram(targetFormat: fmt, promptTopic: topic)
        case "regexLab":
            action = .createOrInspectRegexLab(promptTopic: topic)
        case "cronSchedule":
            action = .createOrInspectCronSchedule(promptTopic: topic)
        case "sqlSchema":
            action = .createOrInspectSQLSchema(promptTopic: topic)
        case "httpCollection":
            action = .createOrInspectHTTPCollection(promptTopic: topic)
        case "graphqlSchema":
            action = .generateOrInspectGraphQLSchema(promptTopic: topic)
        case "protobufSchema":
            action = .createOrInspectProtobufSchema(promptTopic: topic)
        case "configSpec":
            action = .createOrInspectConfigSpec(mode: mode, targetFormat: fmt, promptTopic: topic)
        case "harAudit":
            action = .auditOrSanitizeHARTrace(mode: mode)
        case "certificateLab":
            action = .inspectOrConvertCertificate(targetFormat: fmt)
        case "jupyterNotebook":
            action = .processOrCreateJupyterNotebook(targetFormat: fmt, promptTopic: topic)
        case "plistOrCatalog":
            action = .convertOrAuditPlistOrCatalog(targetFormat: fmt)
        case "emailEML":
            action = .processEmailEML(mode: mode)
        case "mathLab":
            action = .createOrInspectMathLab(promptTopic: topic)
        default:
            action = .createOrInspectFileXRay(promptTopic: topic)
        }
        return try await context.executeAction(action)
    }
}

/// Knowledge, Multi-Document Research, Study & Workflow Lab (`knowledgeAndResearchLab`)
private nonisolated struct StudioKnowledgeLabTool: Tool {
    let name = "knowledgeAndResearchLab"
    let description = "Research, study & workflow synthesis: Cited Multi-Document Research Matrix (researchMatrix), Interactive Knowledge Graph HTML (knowledgeGraphHTML), Semantic Atlas (semanticAtlas), Weighted Decision Matrix (decisionMatrix), Legal Clause Risk X-Ray (clauseXRay), Meeting Action Hub (actionHub), Interactive Kanban Board HTML (kanbanBoardHTML), Interactive Timeline (timelineLab), Writing Style Lab (writingStyleLab), Smart Receipt Splitter (receiptSplitter), AI Share/Reply Message Draft (draftShareMessage), Anki Flashcard Deck .apkg (ankiDeck), OPML Mind Map (mindMapOPML), Academic Bibliography/Citations (bibliography), LaTeX Paper Studio (latexPaper), RSS Feed Studio (rssFeed), or Extract Calendar Event from content (extractCalendarEvent)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Knowledge/research operation.", .anyOf([
            "researchMatrix", "knowledgeGraphHTML", "semanticAtlas", "decisionMatrix", "clauseXRay",
            "actionHub", "kanbanBoardHTML", "timelineLab", "writingStyleLab", "receiptSplitter",
            "draftShareMessage", "ankiDeck", "mindMapOPML", "bibliography", "latexPaper",
            "rssFeed", "extractCalendarEvent"
        ]))
        var operation: String

        @Guide(description: "Optional title, tone hint (professional/friendly/concise), or focus topic.")
        var titleOrHint: String?

        @Guide(description: "Optional target format (opml, md, bib, ris, tex, pdf, html, xml, rss) or citation style (APA, MLA, IEEE).")
        var formatOrStyle: String?

        @Guide(description: "Optional card count for ankiDeck (5-40, default 12).")
        var count: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let topic = arguments.titleOrHint ?? context.originalPrompt
        let fmt = arguments.formatOrStyle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "html"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "researchMatrix":
            action = .synthesizeMultiDocumentResearchMatrix
        case "knowledgeGraphHTML":
            action = .generateInteractiveKnowledgeGraphHTML
        case "semanticAtlas":
            action = .createOrInspectSemanticAtlas(promptTopic: topic)
        case "decisionMatrix":
            action = .createOrInspectDecisionMatrix(promptTopic: topic)
        case "clauseXRay":
            action = .createOrInspectClauseXRay(promptTopic: topic)
        case "actionHub":
            action = .createOrInspectActionHub(promptTopic: topic)
        case "kanbanBoardHTML":
            action = .generateInteractiveKanbanHTML
        case "timelineLab":
            action = .createOrInspectTimeline(promptTopic: topic)
        case "writingStyleLab":
            action = .createOrInspectStyleLab(promptTopic: topic)
        case "receiptSplitter":
            action = .createOrInspectReceiptLedger(promptTopic: topic)
        case "draftShareMessage":
            action = .draftShareMessage(toneHint: arguments.titleOrHint)
        case "ankiDeck":
            action = .generateAnkiFlashcardDeck(
                deckTitle: arguments.titleOrHint,
                cardCount: max(5, min(arguments.count ?? 12, 40)),
                promptTopic: topic
            )
        case "mindMapOPML":
            action = .createOrConvertMindMapOPML(targetFormat: fmt, titleHint: arguments.titleOrHint, promptTopic: topic)
        case "bibliography":
            action = .extractOrConvertBibliography(targetFormat: fmt, citationStyle: arguments.formatOrStyle ?? "APA", promptTopic: topic)
        case "latexPaper":
            action = .generateOrConvertLaTeX(targetFormat: fmt, titleHint: arguments.titleOrHint, promptTopic: topic)
        case "rssFeed":
            action = .buildOrParseRSSFeed(targetFormat: fmt, titleHint: arguments.titleOrHint, authorHint: nil, promptTopic: topic)
        case "extractCalendarEvent":
            action = .extractCalendarEventFromContent
        default:
            action = .synthesizeMultiDocumentResearchMatrix
        }
        return try await context.executeAction(action)
    }
}

/// Charts, Apple Calendar/Contact/Wallet Passes & Visual Cards Tool (`templatesAndUtilities`)
private nonisolated struct StudioChartsAndCardsTool: Tool {
    let name = "chartsAndCards"
    let description = "Generate charts, Apple passes/events/contacts & visual cards (works with 0 files): Bar Chart PNG (barChart), Pie Chart PNG (pieChart), Line Chart PNG (lineChart), Apple Calendar Event .ics (calendarICS), Apple Contact vCard .vcf (contactVCard), Apple Wallet Pass .pkpass (walletPassPKPass), Quote Card PNG (quoteCardPNG), Visual Business Card PNG (businessCardPNG), Multi-QR Link Card PNG (multiQRLinkCard), Social Carousel PNGs (socialCarouselPNGs), or Mind Map Diagram PNG (mindMapDiagram)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "Chart/card/pass operation.", .anyOf([
            "barChart", "pieChart", "lineChart", "calendarICS", "contactVCard", "walletPassPKPass",
            "quoteCardPNG", "businessCardPNG", "multiQRLinkCard", "socialCarouselPNGs", "mindMapDiagram"
        ]))
        var operation: String

        @Guide(description: "Primary title, full name, quote text, or central topic.")
        var titleOrName: String?

        @Guide(description: "Optional subtitle, author, organization, location, or Wallet pass style (eventTicket/boardingPass/coupon/generic).")
        var subtitleOrOrg: String?

        @Guide(description: "Optional labels, slide headlines, branch names, or calendar/contact fields (for calendarICS: [startISO, endISO, notes]; for contactVCard/businessCardPNG: [jobTitle, phone, email, website]).")
        var labelsOrItems: [String]?

        @Guide(description: "Optional secondary strings (URLs for multiQRLinkCard, or slide bodies for socialCarouselPNGs).")
        var secondaryItems: [String]?

        @Guide(description: "For barChart/pieChart/lineChart: numeric values matching labelsOrItems.")
        var values: [Double]?

        @Guide(description: "Optional visual theme (sunset, ocean, midnight, emerald, light) or aspect ratio (1:1, 4:5, 9:16, 16:9).")
        var themeOrAspect: String?

        @Guide(description: "For barChart: true for horizontal bars.")
        var horizontal: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let title = arguments.titleOrName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? arguments.titleOrName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Studio"
        let theme = arguments.themeOrAspect ?? "midnight"
        let labels = arguments.labelsOrItems ?? []
        let secondaries = arguments.secondaryItems ?? []
        let vals = arguments.values ?? []
        let action: StudioResolvedAction
        switch arguments.operation {
        case "barChart":
            action = .generateDataChart(title: title, labels: labels.isEmpty ? ["A", "B", "C"] : labels, values: vals.isEmpty ? [10, 20, 30] : vals, horizontal: arguments.horizontal ?? false)
        case "pieChart":
            action = .generatePieChart(title: title, labels: labels.isEmpty ? ["A", "B", "C"] : labels, values: vals.isEmpty ? [40, 35, 25] : vals)
        case "lineChart":
            action = .generateLineChart(title: title, labels: labels.isEmpty ? ["1", "2", "3"] : labels, values: vals.isEmpty ? [10, 25, 40] : vals)
        case "calendarICS":
            let startISO = labels.first ?? ISO8601DateFormatter().string(from: .now)
            let endISO = labels.count > 1 ? labels[1] : nil
            let notes = labels.count > 2 ? labels[2] : nil
            action = .createCalendarICS(title: title, startISO: startISO, endISO: endISO, location: arguments.subtitleOrOrg, notes: notes)
        case "contactVCard":
            action = .createContactVCard(
                fullName: title,
                organization: arguments.subtitleOrOrg,
                title: labels.first,
                phone: labels.count > 1 ? labels[1] : nil,
                email: labels.count > 2 ? labels[2] : nil,
                website: labels.count > 3 ? labels[3] : nil,
                notes: labels.count > 4 ? labels[4] : nil
            )
        case "walletPassPKPass":
            action = .createWalletPassPKPass(styleHint: arguments.subtitleOrOrg, titleHint: arguments.titleOrName, promptContext: context.originalPrompt)
        case "quoteCardPNG":
            let aspect = ["1:1", "4:5", "9:16", "16:9"].contains(theme) ? theme : "1:1"
            action = .createQuoteCardPNG(quote: title, author: arguments.subtitleOrOrg, aspectRatio: aspect, theme: aspect == theme ? "midnight" : theme)
        case "businessCardPNG":
            action = .createVisualBusinessCardPNG(
                fullName: title,
                title: labels.first,
                organization: arguments.subtitleOrOrg,
                phone: labels.count > 1 ? labels[1] : nil,
                email: labels.count > 2 ? labels[2] : nil,
                website: labels.count > 3 ? labels[3] : nil,
                theme: theme
            )
        case "multiQRLinkCard":
            action = .createMultiQRLinkCard(title: title, subtitle: arguments.subtitleOrOrg, labels: labels, urls: secondaries.isEmpty ? labels : secondaries, theme: theme)
        case "socialCarouselPNGs":
            action = .createSocialCarouselPNGs(slideHeadlines: labels.isEmpty ? [title] : labels, slideBodies: secondaries, theme: theme)
        case "mindMapDiagram":
            action = .createMindMapDiagram(centralTopic: title, branches: labels.isEmpty ? ["Idea 1", "Idea 2"] : labels, theme: theme)
        default:
            action = .generateDataChart(title: title, labels: labels.isEmpty ? ["A", "B"] : labels, values: vals.isEmpty ? [10, 20] : vals, horizontal: false)
        }
        return try await context.executeAction(action)
    }
}

/// Printable PDF Templates & Infographics Tool (`templatesAndUtilities`)
private nonisolated struct StudioPDFTemplatesTool: Tool {
    let name = "pdfTemplates"
    let description = "Generate polished printable PDF documents & infographics (works with 0 files): 16:9 Presentation Slide Deck PDF (slidesPDF), Invoice PDF (invoicePDF), Checklist PDF (checklistPDF), Study Flashcards PDF (flashcardsPDF), Resume/Profile PDF (resumePDF), Award Certificate PDF (certificatePDF), Timeline Infographic PNG/PDF (timelineInfographic), Comparison Matrix (comparisonMatrix), Lined/Grid/Dot Notes Template PDF (notesTemplatePDF), or Weekly Planner PDF (weeklyPlannerPDF)."
    let context: StudioAgentContext

    @Generable
    struct Arguments {
        @Guide(description: "PDF template operation.", .anyOf([
            "slidesPDF", "invoicePDF", "checklistPDF", "flashcardsPDF", "resumePDF",
            "certificatePDF", "timelineInfographic", "comparisonMatrix", "notesTemplatePDF", "weeklyPlannerPDF"
        ]))
        var operation: String

        @Guide(description: "Primary title, full name, recipient name, or week title.")
        var title: String?

        @Guide(description: "Optional subtitle, headline, award title, issuer, or currency code (KRW/USD).")
        var subtitleOrMeta: String?

        @Guide(description: "Primary string list: slide titles, invoice item names, checklist items, flashcard questions, resume section titles, timeline dates, or comparison option names.")
        var primaryList: [String]?

        @Guide(description: "Secondary string list: slide bullets, flashcard answers, resume section bodies, timeline events, or comparison criteria.")
        var secondaryList: [String]?

        @Guide(description: "Optional tertiary list: comparison matrix rows or extra metadata ([issuer, client, notes] for invoice; [contactLine, summary] for resume; [description, issuer, date] for certificate).")
        var extraList: [String]?

        @Guide(description: "For invoicePDF: numeric amounts matching primaryList.")
        var amounts: [Double]?

        @Guide(description: "Optional theme (midnight, ocean, sunset, emerald, light) or notes style (lined, grid, dot, cornell).")
        var themeOrStyle: String?

        @Guide(description: "For notesTemplatePDF: page count (1-20, default 4).")
        var pageCount: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let cleanTitle = arguments.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? arguments.title!.trimmingCharacters(in: .whitespacesAndNewlines)
            : "Studio Document"
        let primary = arguments.primaryList ?? []
        let secondary = arguments.secondaryList ?? []
        let extra = arguments.extraList ?? []
        let theme = arguments.themeOrStyle ?? "midnight"
        let action: StudioResolvedAction
        switch arguments.operation {
        case "slidesPDF":
            action = .createPresentationSlidesPDF(deckTitle: cleanTitle, subtitle: arguments.subtitleOrMeta, slideTitles: primary.isEmpty ? ["Overview"] : primary, slideBullets: secondary, theme: theme)
        case "invoicePDF":
            action = .createInvoicePDF(
                title: cleanTitle,
                issuer: extra.first,
                client: extra.count > 1 ? extra[1] : nil,
                itemNames: primary.isEmpty ? ["Service"] : primary,
                itemAmounts: arguments.amounts ?? primary.map { _ in 0.0 },
                currency: arguments.subtitleOrMeta ?? "USD",
                notes: extra.count > 2 ? extra[2] : nil
            )
        case "checklistPDF":
            action = .createChecklistPDF(title: cleanTitle, items: primary.isEmpty ? ["Item 1"] : primary, subtitle: arguments.subtitleOrMeta)
        case "flashcardsPDF":
            action = .createFlashcardsPDF(title: cleanTitle, questions: primary.isEmpty ? ["Question 1"] : primary, answers: secondary.isEmpty ? ["Answer 1"] : secondary)
        case "resumePDF":
            action = .createResumeProfilePDF(
                fullName: cleanTitle,
                headline: arguments.subtitleOrMeta,
                contactLine: extra.first,
                summary: extra.count > 1 ? extra[1] : nil,
                sectionTitles: primary.isEmpty ? ["Experience"] : primary,
                sectionBodies: secondary
            )
        case "certificatePDF":
            action = .createCertificateAwardPDF(
                recipientName: cleanTitle,
                awardTitle: arguments.subtitleOrMeta ?? "Certificate of Achievement",
                descriptionText: extra.first,
                issuer: extra.count > 1 ? extra[1] : nil,
                dateText: extra.count > 2 ? extra[2] : nil
            )
        case "timelineInfographic":
            action = .createTimelineInfographic(title: cleanTitle, dates: primary.isEmpty ? ["Phase 1"] : primary, events: secondary.isEmpty ? ["Milestone"] : secondary, theme: theme)
        case "comparisonMatrix":
            action = .createComparisonMatrix(title: cleanTitle, optionNames: primary.isEmpty ? ["Option A", "Option B"] : primary, criteria: secondary.isEmpty ? ["Quality"] : secondary, rows: extra, theme: theme)
        case "notesTemplatePDF":
            action = .createNotesTemplatePDF(title: arguments.title, style: arguments.themeOrStyle ?? "lined", pageCount: max(1, min(arguments.pageCount ?? 4, 20)))
        case "weeklyPlannerPDF":
            action = .createWeeklyPlannerPDF(weekTitle: arguments.title, theme: theme)
        default:
            action = .createChecklistPDF(title: cleanTitle, items: primary.isEmpty ? ["Item 1"] : primary, subtitle: arguments.subtitleOrMeta)
        }
        return try await context.executeAction(action)
    }
}

// MARK: - Retained On-Device Session Prewarmer & Map-Reduce Long-Document Intelligence

private actor StudioSessionPrewarmer {
    static let shared = StudioSessionPrewarmer()
    private var warmSession: LanguageModelSession?
    private var lastPrewarmAt: Date?

    func prewarmIfNeeded() {
        guard case .available = StudioOnDeviceModelProvider.primaryModel.availability else { return }
        let now = Date()
        if let lastPrewarmAt, now.timeIntervalSince(lastPrewarmAt) < 60, warmSession != nil {
            return
        }
        if warmSession == nil {
            let corePrefix = StudioAgentRunner.sharedAgentSystemHeader
            if #available(iOS 27.0, macOS 27.0, *) {
                warmSession = StudioOnDeviceModelProvider.makeSession(
                    model: StudioOnDeviceModelProvider.localLanguageModel,
                    instructions: corePrefix
                )
            } else {
                warmSession = StudioOnDeviceModelProvider.makeSession(
                    model: StudioOnDeviceModelProvider.primaryModel,
                    instructions: corePrefix
                )
            }
        }
        warmSession?.prewarm()
        lastPrewarmAt = now
    }
}

enum StudioMapReduceIntelligence {
    nonisolated static func analyze(
        fullText: String,
        instruction: String,
        currentDateLine: String,
        onProgress: @escaping @Sendable (String) -> Void,
        onSubProgress: @escaping @Sendable (Double) -> Void = { _ in },
        onStreamingText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let targetChunkChars = StudioOnDeviceModelProvider.contextSizeTokens >= 8_192 ? 4_200 : 2_200
        let chunks = semanticChunks(from: fullText, targetChunkSize: targetChunkChars, maxChunks: 10)
        if chunks.count <= 1 {
            onProgress(String(localized: "Synthesizing with Apple Intelligence…"))
            onSubProgress(0.35)
            return try await streamSingleSynthesis(
                text: chunks.first ?? fullText,
                instruction: instruction,
                currentDateLine: currentDateLine,
                onStreamingText: onStreamingText
            )
        }

        let model = StudioOnDeviceModelProvider.permissiveContentModel
        var sectionNotes: [String] = []
        let mapInstructions = """
        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
        Extract only the essential facts, decisions, numbers, or details from this section that help fulfill the user's instruction.
        Keep your notes concise (under 180 words) in the same language as the user's instruction.
        """

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            onProgress(String(localized: "Analyzing section \(index + 1) of \(chunks.count) with Apple Intelligence…"))
            let mapSession = StudioOnDeviceModelProvider.makeSession(model: model, instructions: mapInstructions)
            let query = """
            User instruction: "\(instruction)"
            Section \(index + 1)/\(chunks.count):
            \(chunk)
            """
            let mapOptions: GenerationOptions
            if #available(iOS 27.0, macOS 27.0, *) {
                mapOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
            } else {
                mapOptions = GenerationOptions(samplingMode: .greedy)
            }
            if let resp = try? await mapSession.respond(
                to: query,
                options: mapOptions
            ) {
                let note = resp.content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !note.isEmpty {
                    sectionNotes.append("[Section \(index + 1)]\n\(note)")
                }
            }
            onSubProgress(Double(index + 1) / Double(chunks.count + 1))
        }

        try Task.checkCancellation()
        onProgress(String(localized: "Synthesizing final result across \(chunks.count) sections…"))
        onSubProgress(0.88)
        let mergedNotes = sectionNotes.joined(separator: "\n\n")
        let boundedNotes = mergedNotes.count > 4_800 ? String(mergedNotes.prefix(4_800)) : mergedNotes
        return try await streamSingleSynthesis(
            text: boundedNotes,
            instruction: instruction,
            currentDateLine: currentDateLine,
            onStreamingText: onStreamingText
        )
    }

    private nonisolated static func streamSingleSynthesis(
        text: String,
        instruction: String,
        currentDateLine: String,
        onStreamingText: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        let reduceInstructions = """
        You are Apple Intelligence in MyConverter Studio. Current date: \(currentDateLine).
        Synthesize a clear, well-structured, complete final response that directly fulfills the user's instruction based on the provided notes.
        Respond in the exact same language as the user's instruction.
        """
        let query = """
        User instruction: "\(instruction)"

        Content:
        \(text)
        """
        let reduceSession = StudioOnDeviceModelProvider.makeSession(
            model: StudioOnDeviceModelProvider.permissiveContentModel,
            instructions: reduceInstructions
        )
        let reduceOptions: GenerationOptions
        if #available(iOS 27.0, macOS 27.0, *) {
            reduceOptions = GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
        } else {
            reduceOptions = GenerationOptions(samplingMode: .greedy)
        }
        var latest = ""
        for try await snapshot in reduceSession.streamResponse(
            to: query,
            options: reduceOptions
        ) {
            try Task.checkCancellation()
            latest = snapshot.content
            onStreamingText(latest)
        }
        return latest.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func semanticChunks(
        from text: String,
        targetChunkSize: Int = 2_200,
        maxChunks: Int = 10
    ) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > targetChunkSize else { return [trimmed] }

        let tokenizer = NLTokenizer(unit: .paragraph)
        tokenizer.string = trimmed
        var paragraphs: [String] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let p = String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !p.isEmpty { paragraphs.append(p) }
            return true
        }
        if paragraphs.isEmpty {
            paragraphs = [trimmed]
        }

        var chunks: [String] = []
        var current = ""
        for para in paragraphs {
            if para.count > targetChunkSize {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                var start = para.startIndex
                while start < para.endIndex && chunks.count < maxChunks {
                    let end = para.index(start, offsetBy: targetChunkSize, limitedBy: para.endIndex) ?? para.endIndex
                    chunks.append(String(para[start..<end]))
                    start = end
                }
            } else if current.count + para.count + 2 > targetChunkSize {
                if !current.isEmpty { chunks.append(current) }
                current = para
            } else {
                current = current.isEmpty ? para : (current + "\n\n" + para)
            }
            if chunks.count >= maxChunks { break }
        }
        if !current.isEmpty && chunks.count < maxChunks {
            chunks.append(current)
        }
        return chunks
    }
}

// MARK: - Shared Agent Parsing Helpers

private enum StudioAgentParsing {
    nonisolated static func resolution(from raw: String?) -> MediaResolutionChoice? {
        guard let raw = raw?.lowercased() else { return nil }
        if raw.contains("4k") || raw.contains("2160") { return .uhd4K }
        if raw.contains("1440") { return .qhd1440p }
        if raw.contains("1080") { return .fhd1080p }
        if raw.contains("720") { return .hd720p }
        if raw.contains("480") { return .sd480p }
        return nil
    }

    nonisolated static func nearestVideoSpeed(_ value: Double) -> VideoPlaybackSpeedChoice {
        VideoPlaybackSpeedChoice.allCases.min(by: { abs($0.multiplier - value) < abs($1.multiplier - value) }) ?? .x2_0
    }
}

// MARK: - Registry-Synchronized On-Device Prompt Suggestions & Live Autocomplete

extension StudioAgentRunner {
    @Generable(description: "3 distinct, format-aware follow-up Studio commands spanning 3 different directions.")
    fileprivate struct GenerableCategorizedFollowUps {
        @Guide(description: "Direction 1 — Convert format/codec (FFmpeg/VideoToolbox/ImageIO), compress smaller, extract audio/subtitles, or export to PDF/DOCX/Markdown/HTML.")
        var optimizeOrConvert: String

        @Guide(description: "Direction 2 — Apple native enhancement or analysis (CoreImage/RAW/LUT/ICC, Vision privacy/OCR/best-shot, vDSP mastering/stems, PDF edit, Speech/Translation, or stream/EXIF inspection).")
        var enhanceOrTransform: String

        @Guide(description: "Direction 3 — Strip metadata/GPS, watermark, encrypt, compose/package as ZIP, or smart-rename for sharing.")
        var shareOrPackage: String
    }

    private nonisolated static func activeAppLanguageCode() -> String {
        Bundle.main.preferredLocalizations.first
            ?? Locale.preferredLanguages.first
            ?? "en"
    }

    private nonisolated static let languageNeutralTechnicalTokens: Set<String> = [
        "mp4", "mov", "m4v", "mkv", "webm", "avi", "flv", "wmv", "mxf", "3gp", "ts", "gif", "apng",
        "mp3", "m4a", "m4r", "wav", "flac", "opus", "ogg", "aac", "aiff", "caf", "ac3", "midi",
        "png", "jpg", "jpeg", "webp", "heic", "heif", "avif", "tiff", "bmp", "svg", "raw", "dng", "cr3", "nef", "arw",
        "pdf", "zip", "srt", "vtt", "ass", "lrc", "json", "yaml", "toml", "csv", "xml", "plist", "html", "md", "txt",
        "docx", "xlsx", "pptx", "epub", "usdz", "stl", "lut", "cube", "ahap", "icc", "exif", "gps",
        "h264", "h.264", "hevc", "h265", "h.265", "prores", "vp9", "av1", "alac", "pcm", "hdr", "sdr",
        "4k", "2k", "1080p", "720p", "480p", "1440p", "24fps", "30fps", "60fps", "120fps", "fps",
        "lufs", "fft", "dsp", "ocr", "qr", "tts", "bgm", "pip", "ssim", "psnr", "p3", "srgb", "cmyk",
        "1:1", "16:9", "9:16", "4:5", "4:3", "mb", "kb", "kbps", "hz", "khz", "10bit", "10-bit", "ffmpeg"
    ]

    /// Single source of truth for resolving suggestion/autocomplete output language across
    /// both `StudioAgentRunner` and `StudioWorkspaceModel`, treating format/codec tokens
    /// (e.g. "mp4", "hevc 4k", "gif 60fps") as language-neutral so non-English users
    /// typing technical tokens keep native-language autocomplete.
    nonisolated static func resolvedOutputLanguageCode(forUserText text: String? = nil) -> String {
        let appCode = activeAppLanguageCode()
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 2 else {
            return appCode
        }
        if raw.unicodeScalars.contains(where: { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }) {
            return "ko"
        }
        if raw.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            return "ja"
        }
        if raw.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            return appCode.lowercased().hasPrefix("zh-hant") ? "zh-Hant" : "zh-Hans"
        }
        let words = raw.split(whereSeparator: \.isWhitespace)
        let nonTechnicalWords = words.filter { word in
            let cleaned = word.lowercased().trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard !cleaned.isEmpty else { return false }
            if cleaned.allSatisfy({ $0.isNumber }) { return false }
            return !languageNeutralTechnicalTokens.contains(cleaned)
                && !languageNeutralTechnicalTokens.contains(word.lowercased())
        }
        guard !nonTechnicalWords.isEmpty, (nonTechnicalWords.count >= 2 || nonTechnicalWords.joined().count >= 6) else {
            return appCode
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(raw.prefix(240)))
        let hypotheses = recognizer.languageHypotheses(withMaximum: 1)
        if let (lang, conf) = hypotheses.first, conf >= 0.78 {
            switch lang {
            case .korean: return "ko"
            case .english: return "en"
            case .japanese: return "ja"
            case .simplifiedChinese: return "zh-Hans"
            case .traditionalChinese: return "zh-Hant"
            case .german: return "de"
            case .spanish: return "es"
            case .french: return "fr"
            case .italian: return "it"
            case .portuguese: return "pt-BR"
            default: break
            }
        }
        return appCode
    }

    nonisolated static func resolvedOutputNLLanguage(forUserText text: String? = nil) -> NLLanguage {
        let code = resolvedOutputLanguageCode(forUserText: text).lowercased()
        if code.hasPrefix("ko") { return .korean }
        if code.hasPrefix("ja") { return .japanese }
        if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") { return .traditionalChinese }
        if code.hasPrefix("zh") { return .simplifiedChinese }
        if code.hasPrefix("de") { return .german }
        if code.hasPrefix("es") { return .spanish }
        if code.hasPrefix("fr") { return .french }
        if code.hasPrefix("it") { return .italian }
        if code.hasPrefix("pt") { return .portuguese }
        return .english
    }

    private nonisolated static func activeAppLanguageDescriptor(forCode overrideCode: String? = nil) -> String {
        let code = overrideCode ?? activeAppLanguageCode()
        let displayName = Locale(identifier: "en").localizedString(forIdentifier: code) ?? code
        return "\(displayName) (\(code))"
    }

    private nonisolated static func nativeOutputLanguageDirective(forCode overrideCode: String? = nil) -> String {
        let code = (overrideCode ?? activeAppLanguageCode()).lowercased()
        if code.hasPrefix("ko") { return "출력 언어: 반드시 자연스러운 한국어로만 작성하세요. 영어 문장을 절대 출력하지 마세요." }
        if code.hasPrefix("ja") { return "出力言語: 必ず自然な日本語のみで書いてください。英語の文は絶対に出力しないでください。" }
        if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") {
            return "輸出語言：請務必僅使用自然的繁體中文撰寫，切勿輸出英文句子。"
        }
        if code.hasPrefix("zh") { return "输出语言：请务必仅使用自然的简体中文撰写，切勿输出英文句子。" }
        if code.hasPrefix("de") { return "Ausgabesprache: Schreibe ausschließlich auf natürlichem Deutsch, niemals auf Englisch." }
        if code.hasPrefix("es") { return "Idioma de salida: Escribe exclusivamente en español natural, nunca en inglés." }
        if code.hasPrefix("fr") { return "Langue de sortie : Rédige uniquement en français naturel, jamais en anglais." }
        if code.hasPrefix("it") { return "Lingua di output: Scrivi esclusivamente in italiano naturale, mai in inglese." }
        if code.hasPrefix("pt") { return "Idioma de saída: Escreva exclusivamente em português natural, nunca em inglês." }
        return "Output language: Write strictly in natural English."
    }

    /// Generates 3 diverse, registry-synchronized follow-up prompts after a Studio run.
    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult
    ) async -> [String] {
        let model = StudioOnDeviceModelProvider.primaryModel
        guard case .available = model.availability else { return [] }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: originalPrompt)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let hasText = (result.textOutput?.isEmpty == false)
        let outputExts = Array(Set(result.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let classified = StudioCapabilityRegistry.classifyExtensions(result.outputFiles.map(\.fileExtension))
        let caps = StudioCapabilityRegistry.capabilitiesSummary(
            hasVideos: classified.hasVideos,
            hasImages: classified.hasImages,
            hasAudio: classified.hasAudio,
            hasPDFs: classified.hasPDFs,
            hasZIPs: classified.hasZIPs,
            hasTextDocuments: hasText || classified.hasTextDocuments,
            fileCount: max(1, result.outputFiles.count)
        )
        let instructions = """
        You suggest 3 genuinely diverse, immediately executable natural-language follow-up commands for MyConverter Studio.
        Rules:
        - ALWAYS write every suggestion strictly in \(appLanguage), matching the user's active workflow language seamlessly.
        - Keep each suggestion to one short, natural sentence (under 45 characters for CJK/Korean, under 9 words for European languages), with no icons, bullets, or numbering.
        - NEVER include raw filenames.
        - NEVER suggest converting a single file to the exact same format it already has.
        - Make all 3 suggestions meaningfully DIFFERENT from each other and from the original prompt.
        - Suggest ONLY capabilities listed below (automatically synced with Studio's registered tools):
        \(caps)
        """
        let contextPrompt = """
        \(nativeDirective)
        Original user request: "\(originalPrompt)"
        Completed action: \(result.actionLabel)
        Summary: \(result.summary)
        Output file count: \(result.outputFiles.count)
        Output formats: \(outputExts.isEmpty ? "text only" : outputExts)
        Has text output: \(hasText)
        """
        let followUpOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
            }
            return GenerationOptions(samplingMode: .greedy)
        }()
        guard let response = try? await StudioOnDeviceModelProvider.makeSession(model: model, instructions: instructions).respond(
            to: contextPrompt,
            generating: GenerableCategorizedFollowUps.self,
            options: followUpOptions
        ) else {
            return []
        }
        let raw = [
            response.content.optimizeOrConvert,
            response.content.enhanceOrTransform,
            response.content.shareOrPackage
        ]
        let normalizedOriginal = originalPrompt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seen = Set<String>()
        return raw
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { item in
                let lower = item.lowercased()
                return !item.isEmpty && lower != normalizedOriginal && seen.insert(lower).inserted
            }
    }

    @Generable(description: "4 diverse all-purpose Studio workflow suggestions spanning 4 distinct categories tailored to the attached files.")
    fileprivate struct GenerableCategorizedInitialPrompts {
        @Guide(description: "Category 1 — Format/codec conversion, compression, HDR/VideoToolbox transcode, PDF/Office/data conversion, or audio extraction.")
        var optimizationOrConversion: String

        @Guide(description: "Category 2 — Inspection, stream/EXIF/SSIM analysis, speech-to-text/SRT subtitles, OCR, translation, or document audit.")
        var intelligenceOrLanguage: String

        @Guide(description: "Category 3 — Native Apple framework transform (RAW/LUT/ICC, Vision privacy/pose/best-shot, audio mastering/stems/spatial, 9:16 reframe, PDF edit, 3D USDZ/STL, or interactive HTML).")
        var creativeOrVisual: String

        @Guide(description: "Category 4 — Practical 2-step chained workflow combining processing + conversion, translation, or ZIP packaging.")
        var chainedOrPrivacyWorkflow: String
    }

    @Generable(description: "3 complementary live completions while the user is typing a Studio command.")
    fileprivate struct GenerableLiveCompletions {
        @Guide(description: "Direct, concise, immediately executable completion of the user's partial input.")
        var directCompletion: String

        @Guide(description: "Richer 2-step chained Studio workflow combining FFmpeg or Apple native frameworks.")
        var chainedWorkflowExpansion: String

        @Guide(description: "Practical alternative or format/quality/privacy-optimized angle related to the user's partial input.")
        var creativeAlternative: String
    }

    /// Streams 4 diverse, registry-synchronized initial prompt suggestions tailored to attached files.
    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        let model = StudioOnDeviceModelProvider.primaryModel
        guard case .available = model.availability else { return [] }
        let appLanguage = activeAppLanguageDescriptor()
        let nativeDirective = nativeOutputLanguageDirective()
        let effectiveHasZIPs = hasZIPs || filenames.contains { $0.lowercased().hasSuffix(".zip") }
        let avoidBlock = recentPrompts.isEmpty
            ? ""
            : "\nAvoid repeating these recent prompts: " + recentPrompts.prefix(4).joined(separator: " | ")
        let caps = StudioCapabilityRegistry.capabilitiesSummary(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: effectiveHasZIPs,
            hasTextDocuments: hasTextDocuments,
            fileCount: filenames.count
        )
        let scopeNote = filenames.isEmpty
            ? "tailored for file-free creation (QR code, voice TTS, gradient poster, Markdown/PDF/Office docs) and media format/codec questions"
            : "tailored to the attached file metadata"
        let instructions = """
        You suggest 4 diverse, immediately executable natural-language commands for MyConverter Studio (an all-purpose FFmpeg & Apple native file studio) \(scopeNote).
        Rules:
        - ALWAYS write every suggestion strictly in \(appLanguage). Never copy English phrases from these instructions.
        - Keep each suggestion to one crisp, single-line natural sentence (under 46 characters for CJK/Korean, under 10 words for European languages), with NO icons, bullets, or numbering.
        - NEVER include raw filenames.
        - NEVER suggest converting a single file to the exact same format it already has.
        - Suggest ONLY real capabilities listed below (automatically synced with Studio's registered tools):
        \(caps)\(avoidBlock)
        """
        let attachedExts = Array(Set(filenames.map { URL(filePath: $0).pathExtension.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let formatsLine = attachedExts.isEmpty ? "" : "\nAttached formats: \(attachedExts)"
        let clippedMeta = richFileContext.map { $0.count > 480 ? String($0.prefix(480)) + "…" : $0 }
        let metadataBlock = (clippedMeta?.isEmpty == false) ? "\nMetadata:\n\(clippedMeta!)" : ""
        let prompt = """
        \(nativeDirective)
        Attached file count: \(filenames.count)
        Types: videos=\(hasVideos), images=\(hasImages), audio=\(hasAudio), pdfs=\(hasPDFs), zips=\(effectiveHasZIPs), textDocs=\(hasTextDocuments)\(formatsLine)\(metadataBlock)
        """

        let session = StudioOnDeviceModelProvider.makeSession(model: model, instructions: instructions)
        let initialOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(temperature: 0.6, toolCallingMode: .disallowed)
            }
            return GenerationOptions(temperature: 0.6)
        }()
        var lastEmittedCount = 0
        var finalItems: [String] = []
        do {
            for try await snapshot in session.streamResponse(
                to: prompt,
                generating: GenerableCategorizedInitialPrompts.self,
                options: initialOptions
            ) {
                try Task.checkCancellation()
                let c = snapshot.content
                var completedNow: [String] = []
                if let s1 = c.optimizationOrConversion?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s1.isEmpty,
                   c.intelligenceOrLanguage != nil {
                    completedNow.append(s1)
                }
                if let s2 = c.intelligenceOrLanguage?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s2.isEmpty,
                   c.creativeOrVisual != nil {
                    completedNow.append(s2)
                }
                if let s3 = c.creativeOrVisual?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !s3.isEmpty,
                   c.chainedOrPrivacyWorkflow != nil {
                    completedNow.append(s3)
                }
                if completedNow.count > lastEmittedCount {
                    lastEmittedCount = completedNow.count
                    onPartial?(completedNow)
                }
                var allSeen = Set<String>()
                finalItems = [c.optimizationOrConversion, c.intelligenceOrLanguage, c.creativeOrVisual, c.chainedOrPrivacyWorkflow]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && allSeen.insert($0.lowercased()).inserted }
            }
        } catch {
            if !finalItems.isEmpty { return finalItems }
            return []
        }
        return finalItems
    }

    /// Streams 3 registry-synchronized live typing completions while the user types.
    nonisolated static func suggestLiveCompletions(
        partialQuery: String,
        layoutCorrectedQuery: String? = nil,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        attachedExtensions: [String] = [],
        richFileContext: String? = nil,
        latestResultContext: String? = nil,
        typingFlowHint: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        let model = StudioOnDeviceModelProvider.primaryModel
        let trimmed = partialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, case .available = model.availability else { return [] }
        let effectiveInput = (layoutCorrectedQuery?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? trimmed
        let targetLangCode = resolvedOutputLanguageCode(forUserText: effectiveInput)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let avoidBlock = recentPrompts.isEmpty
            ? ""
            : "\nRecent prompts (avoid exact repeats): " + recentPrompts.prefix(3).joined(separator: " | ")
        let resultBlock = (latestResultContext?.isEmpty == false)
            ? "\nLatest completed output (user may be chaining a follow-up): \(latestResultContext!)"
            : ""
        let flowBlock = (typingFlowHint?.isEmpty == false)
            ? "\nDetected typing flow & destination intent: \(typingFlowHint!)"
            : ""
        let caps = StudioCapabilityRegistry.capabilitiesSummary(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: hasZIPs,
            hasTextDocuments: hasTextDocuments,
            fileCount: fileCount
        )
        let instructions = """
        You generate 3 complementary, immediately executable natural-language Studio commands from the user's partial input:
        1) directCompletion: completes the user's exact conversion/edit/analysis intent crisply.
        2) chainedWorkflowExpansion: elevates the user's intent into a practical 2-step FFmpeg or Apple native workflow.
        3) creativeAlternative: offers a distinct format, quality, or privacy-optimized alternative.
        Rules:
        - ALWAYS write ALL 3 suggestions strictly in \(appLanguage), matching the user's natural typing language.
        - Keep each to one natural sentence (under 50 chars for CJK/Korean, under 11 words for European languages), with NO icons, bullets, numbering, or quotes.
        - NEVER include raw filenames or suggest converting a single file to the exact same format it already has.
        - Suggest ONLY capabilities listed below (automatically synced with Studio's registered tools):
        \(caps)\(avoidBlock)
        """
        let cleanExts = Array(Set(attachedExtensions.map { $0.uppercased() }.filter { !$0.isEmpty })).sorted().joined(separator: ", ")
        let formatsLine = cleanExts.isEmpty ? "" : "\nAttached formats: \(cleanExts)"
        let clippedMeta = richFileContext.map { $0.count > 420 ? String($0.prefix(420)) + "…" : $0 }
        let metadataBlock = (clippedMeta?.isEmpty == false) ? "\nMetadata:\n\(clippedMeta!)" : ""
        let query = """
        \(nativeDirective)
        Partial input: "\(effectiveInput)"
        Attached files: count=\(fileCount), video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), zip=\(hasZIPs), text=\(hasTextDocuments)\(formatsLine)\(resultBlock)\(flowBlock)\(metadataBlock)
        """
        let lowerInput = trimmed.lowercased()
        let session = StudioOnDeviceModelProvider.makeSession(model: model, instructions: instructions)
        let liveOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(temperature: 0.35, toolCallingMode: .disallowed)
            }
            return GenerationOptions(temperature: 0.35)
        }()
        var lastEmittedCount = 0
        var finalItems: [String] = []
        do {
            for try await snapshot in session.streamResponse(
                to: query,
                generating: GenerableLiveCompletions.self,
                options: liveOptions
            ) {
                try Task.checkCancellation()
                let c = snapshot.content
                var completedNow: [String] = []
                if let d = c.directCompletion?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !d.isEmpty, d.lowercased() != lowerInput,
                   c.chainedWorkflowExpansion != nil {
                    completedNow.append(d)
                }
                if let ch = c.chainedWorkflowExpansion?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !ch.isEmpty, ch.lowercased() != lowerInput,
                   c.creativeAlternative != nil {
                    completedNow.append(ch)
                }
                if completedNow.count > lastEmittedCount {
                    lastEmittedCount = completedNow.count
                    onPartial?(completedNow)
                }
                var seen = Set<String>()
                finalItems = [c.directCompletion, c.chainedWorkflowExpansion, c.creativeAlternative]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty && $0.lowercased() != lowerInput && seen.insert($0.lowercased()).inserted }
            }
        } catch {
            if !finalItems.isEmpty { return finalItems }
            return []
        }
        return finalItems
    }

    @Generable(description: "A single enhanced, concrete natural-language Studio workflow prompt.")
    fileprivate struct GenerableEnhancedPrompt {
        @Guide(description: "Clear, actionable, single-sentence natural-language Studio command in the exact same language as the user's draft.")
        var enhancedPrompt: String
    }

    /// Refines a brief draft into a concrete, registry-synchronized Studio prompt.
    nonisolated static func enhancePrompt(
        draft: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        richFileContext: String? = nil
    ) async -> String? {
        let model = StudioOnDeviceModelProvider.primaryModel
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, case .available = model.availability else { return nil }
        let targetLangCode = resolvedOutputLanguageCode(forUserText: trimmed)
        let appLanguage = activeAppLanguageDescriptor(forCode: targetLangCode)
        let nativeDirective = nativeOutputLanguageDirective(forCode: targetLangCode)
        let caps = StudioCapabilityRegistry.capabilitiesSummary(
            hasVideos: hasVideos,
            hasImages: hasImages,
            hasAudio: hasAudio,
            hasPDFs: hasPDFs,
            hasZIPs: hasZIPs,
            hasTextDocuments: hasTextDocuments,
            fileCount: fileCount
        )
        let instructions = """
        You refine a brief or vague user command into one crisp, specific, immediately executable natural-language prompt for MyConverter Studio (an all-purpose FFmpeg & Apple native file studio).
        Rules:
        - ALWAYS reply strictly in \(appLanguage), matching the user's active writing language organically.
        - Keep it to 1 natural sentence (under 75 chars for CJK/Korean, under 18 words for European languages), with no quotes, prefixes, or explanations.
        - Use ONLY real capabilities listed below (automatically synced with Studio's registered tools):
        \(caps)
        """
        let clippedMeta = richFileContext.map { $0.count > 420 ? String($0.prefix(420)) + "…" : $0 }
        let metadataBlock = (clippedMeta?.isEmpty == false) ? "\nMetadata:\n\(clippedMeta!)" : ""
        let query = """
        \(nativeDirective)
        User draft: "\(trimmed)"
        Attached files: count=\(fileCount), video=\(hasVideos), image=\(hasImages), audio=\(hasAudio), pdf=\(hasPDFs), zip=\(hasZIPs), text=\(hasTextDocuments)\(metadataBlock)
        """
        let enhanceOptions: GenerationOptions = {
            if #available(iOS 27.0, macOS 27.0, *) {
                return GenerationOptions(samplingMode: .greedy, toolCallingMode: .disallowed)
            }
            return GenerationOptions(samplingMode: .greedy)
        }()
        guard let response = try? await StudioOnDeviceModelProvider.makeSession(model: model, instructions: instructions).respond(
            to: query,
            generating: GenerableEnhancedPrompt.self,
            options: enhanceOptions
        ) else {
            return nil
        }
        let refined = response.content.enhancedPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        return refined.isEmpty ? nil : refined
    }
}
#else
extension StudioAgentRunner {
    nonisolated static func resolvedOutputNLLanguage(forUserText text: String? = nil) -> NLLanguage {
        let code = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
        if code.hasPrefix("ko") { return .korean }
        if code.hasPrefix("ja") { return .japanese }
        if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") { return .traditionalChinese }
        if code.hasPrefix("zh") { return .simplifiedChinese }
        return .english
    }

    nonisolated static func suggestFollowUpPrompts(
        originalPrompt: String,
        result: StudioExecutionResult
    ) async -> [String] {
        []
    }

    nonisolated static func suggestInitialPrompts(
        filenames: [String],
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        richFileContext: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        []
    }

    nonisolated static func suggestLiveCompletions(
        partialQuery: String,
        layoutCorrectedQuery: String? = nil,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        attachedExtensions: [String] = [],
        richFileContext: String? = nil,
        latestResultContext: String? = nil,
        typingFlowHint: String? = nil,
        recentPrompts: [String] = [],
        onPartial: (@Sendable ([String]) -> Void)? = nil
    ) async -> [String] {
        []
    }

    nonisolated static func enhancePrompt(
        draft: String,
        fileCount: Int,
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool,
        richFileContext: String? = nil
    ) async -> String? {
        nil
    }
}
#endif
