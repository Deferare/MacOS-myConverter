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
    let toolNames: [String]
    let domain: StudioMediaDomain? // nil = core tool always mounted in Tier 1
    let supportedKinds: Set<StudioMediaKind>
    let minFileCount: Int
    let stepDisplayName: String
    let stepDisplayNamesByTool: [String: String]
    let agentCatalogSummary: String
    let suggestionCapabilityLine: String

    var toolName: String {
        toolNames.joined(separator: " / ")
    }

    init(
        id: String,
        toolNames: [String],
        domain: StudioMediaDomain?,
        supportedKinds: Set<StudioMediaKind>,
        minFileCount: Int,
        stepDisplayName: String,
        stepDisplayNamesByTool: [String: String] = [:],
        agentCatalogSummary: String,
        suggestionCapabilityLine: String
    ) {
        self.id = id
        self.toolNames = toolNames
        self.domain = domain
        self.supportedKinds = supportedKinds
        self.minFileCount = minFileCount
        self.stepDisplayName = stepDisplayName
        self.stepDisplayNamesByTool = stepDisplayNamesByTool
        self.agentCatalogSummary = agentCatalogSummary
        self.suggestionCapabilityLine = suggestionCapabilityLine
    }
}

/// Single Source of Truth synchronizing:
/// 1) `activateMediaToolkit` domain catalog & `DynamicInstructions`
/// 2) `suggestInitialPrompts`
/// 3) `suggestLiveCompletions`
/// 4) `suggestFollowUpPrompts`
/// 5) `enhancePrompt`
/// 6) `stepDisplayName(forToolName:)` live step badges & `capabilityFingerprint` cache invalidation
/// Any tool or domain added/changed here automatically stays in sync across agent, UI & suggestions.
enum StudioCapabilityRegistry {
    nonisolated static let descriptors: [StudioToolDescriptor] = [
        // --- Tier 1 Core Tools (always mounted) ---
        StudioToolDescriptor(
            id: "core-transcode",
            toolNames: ["transcodeMedia"],
            domain: nil,
            supportedKinds: [.video, .audio, .image, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Transcoding media"),
            agentCatalogSummary: "Unified FFmpeg, VideoToolbox, AudioToolbox & ImageIO converter: any video/audio/image container (MP4, MOV, M4V, MKV, WebM, AVI, FLV, WMV, MXF, 3GP, TS, high-quality/transparent palette GIF, animated WebP, APNG, MP3, M4A, M4R, AAC, WAV, FLAC, Opus, OGG, AIFF, CAF, AC3, PNG, JPG, WebP, HEIC, HEIF, AVIF, TIFF, BMP), hardware codecs/profiles (H.264/HEVC VideoToolbox, 10-bit HDR preserve, alpha-channel ProRes 4444/HEVC/VP9/GIF/APNG, VP9, AV1, AudioToolbox AAC/ALAC, lossless video+audio stream copy), targetSizeMB auto-bitrate (video & audio), quality/bitrate/FPS/sample-rate/channels/trim, -vf/-af/-filter_complex, -map tracks, subtitle extract/soft-mux, sync delay (-itsoffset), HDR-to-SDR tone-mapping, metadata tags/strip, and cover art.",
            suggestionCapabilityLine: "Format & FFmpeg/VideoToolbox/AudioToolbox/ImageIO: convert or losslessly remux any video/audio/image container (MP4, MOV, M4V, MKV, WebM, AVI, TS, high-quality/transparent GIF, animated WebP, APNG, MP3, M4A, M4R, AAC, WAV, FLAC, Opus, OGG, AIFF, CAF, PNG, JPEG, WebP, HEIC, AVIF, TIFF, BMP), select codecs/profiles (H.264, HEVC, 10-bit HDR preserve, alpha-channel ProRes 4444/HEVC/VP9, VP9, AV1, AudioToolbox AAC/ALAC), compress video or audio under target MB, adjust quality/bitrate/FPS/sample-rate/channels, HDR-to-SDR tone-mapping, extract or soft-mux subtitles (.srt/.vtt/.ass), adjust sync delay, edit/strip metadata, and embed cover art."
        ),
        StudioToolDescriptor(
            id: "core-inspect",
            toolNames: ["inspectOrCompareMedia"],
            domain: nil,
            supportedKinds: [.video, .audio, .image, .pdf, .zip, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Inspecting media"),
            agentCatalogSummary: "Inspect codecs/resolution/HDR/duration, exact FFmpeg stream indices (0:v:0, 0:a:0, 0:s:0) & chapters, objective SSIM/PSNR video quality comparison (2 videos), photo EXIF/GPS telemetry, semantic content tags, file comparison, format compatibility, and SHA-256 checksums.",
            suggestionCapabilityLine: "Inspection & Quality: inspect codecs/resolution/HDR/streams/tracks/chapters, measure SSIM/PSNR quality between 2 videos, inspect photo EXIF/GPS details, check format compatibility, compare files, or compute SHA-256 checksums."
        ),
        // --- Tier 2 Dynamic Domains (loaded autonomously by the model via activateMediaToolkit) ---
        StudioToolDescriptor(
            id: "domain-video-edit",
            toolNames: ["editVideoTimeline", "styleAndMixVideo"],
            domain: .videoEdit,
            supportedKinds: [.video, .audio, .image, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Editing video"),
            agentCatalogSummary: "videoEdit (`editVideoTimeline`, `styleAndMixVideo`): AVFoundation/CoreImage/FFmpeg editing — trim, lossless keyframe split, equal clips, jump-cut silence removal, compress under target MB, speed/loop/reverse/boomerang, fade in/out, remux, GIF, merge, mute, auto-crop black bars, GPU filters, text/logo/subtitle burn-in, rotate/flip, 9:16/1:1/4:5/16:9 reframe or crop, split-screen, PiP, mux audio, mix BGM, or 2.5D depth-parallax video.",
            suggestionCapabilityLine: "Video Editing (AVFoundation/CoreImage): auto-crop black bars, lossless keyframe split, jump-cut silent pauses, compress under target MB, trim, split, speed/loop/reverse/boomerang, GPU filters, fade in/out, text/logo/subtitle burn-in, mute, rotate/flip, reframe/crop 9:16 or 1:1, merge, split-screen, PiP, replace audio or mix BGM, and 2.5D depth-parallax video."
        ),
        StudioToolDescriptor(
            id: "domain-video-visual",
            toolNames: ["extractVideoVisuals"],
            domain: .videoVisual,
            supportedKinds: [.video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Analyzing video frames"),
            agentCatalogSummary: "videoVisual (`extractVideoVisuals`): Vision FeaturePrint scene/slide cut detection, interactive HTML storyboard, AI best thumbnail & smart thumbnail pack, highlight clip extraction, cover title thumbnail, frame capture at timestamp, multi-frame extraction, and storyboard grid.",
            suggestionCapabilityLine: "Video Visuals (Vision): detect scene/slide cuts, pick AI sharpest thumbnail or thumbnail pack, extract highlight clip, design cover title thumbnail, capture frame at timestamp, or build video storyboard."
        ),
        StudioToolDescriptor(
            id: "domain-image-edit",
            toolNames: ["transformImages", "styleImages"],
            domain: .imageEdit,
            supportedKinds: [.image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Processing images"),
            agentCatalogSummary: "imageEdit (`transformImages`, `styleImages`): ImageIO/CoreImage/Metal editing — resize/convert (WebP/PNG/JPEG/HEIC/AVIF), smart crop or aspect-fit pad, rotate/flip, filters, pro auto-enhance, 2x/4x Metal upscale, trim margins, straighten horizon, strip EXIF/GPS, remove/blur/replace background color, extract transparent handwritten signature PNG, extract animated GIF/APNG frames, encode image as Base64 Data URI (toBase64DataURI), text/tiled/logo watermark, App Icon set ZIP, social crop pack, circular avatar, rounded corners, grid split, polaroid/border/mockup frame, ID photo sheet, die-cut stickers, or retro film date stamp.",
            suggestionCapabilityLine: "Image Editing (ImageIO/CoreImage/Metal): resize/convert (WebP, PNG, JPEG, HEIC, AVIF), smart crop or pad (1:1, 16:9, 9:16, 4:5), rotate/flip, auto-enhance/filters, 2x/4x Metal upscale, trim margins, straighten horizon, strip EXIF/GPS, remove/blur/replace background, extract transparent signature, encode Base64 Data URI, watermark/logo, App Icon set, extract animated frames, social crop pack, avatar/rounded corners/grid split, polaroid/border/mockup frame, ID photo sheet, die-cut stickers, or film date stamp."
        ),
        StudioToolDescriptor(
            id: "domain-pro-color-raw",
            toolNames: ["proColorAndRAW"],
            domain: .proColorAndRAW,
            supportedKinds: [.image, .video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Grading color & RAW"),
            agentCatalogSummary: "proColorAndRAW (`proColorAndRAW`): Pro imaging & color — Camera RAW development (Display P3/EV/presets), 3D .cube cinematic LUT extraction & GPU color grading, ICC color profile inspect/convert (Display P3/sRGB/CMYK), macOS dynamic Light/Dark HEIC wallpaper, Vision-aligned computational long exposure, cinematic depth bokeh, brightness/contrast/saturation grading, selective color pop, studio portrait backdrop, product studio packshot, dominant color palette PNG/HEX, SVG vectorization, and creative CoreImage styles (duotone/vintage film/tilt-shift/pixel art/comic/line-art).",
            suggestionCapabilityLine: "Pro Color, RAW & CoreImage Metal: develop Camera RAW (DNG/CR3/NEF/ARW), extract or apply 3D .cube cinematic LUT, inspect/convert ICC color space (Display P3, sRGB, CMYK), create macOS dynamic Light/Dark HEIC wallpaper, blend computational long exposure, apply cinematic depth bokeh, fine-tune brightness/contrast/saturation, selective color pop, studio backdrop, product packshot, extract color palette, vectorize to SVG, or apply duotone/vintage film/tilt-shift styles."
        ),
        StudioToolDescriptor(
            id: "domain-vision-media",
            toolNames: ["visionMedia"],
            domain: .visionMedia,
            supportedKinds: [.image, .video, .pdf, .text],
            minFileCount: 0,
            stepDisplayName: String(localized: "Running Apple Vision"),
            agentCatalogSummary: "visionMedia (`visionMedia`): Apple Vision AI — 1-click Privacy Shield (anonymize faces + redact sensitive text + scrub EXIF/GPS), face blur/mosaic, sensitive text redaction, best-shot curation & similar/duplicate photo clustering, Vision aesthetics & quality report, separate individual foreground subjects to transparent PNGs, QR/barcode scan, QR/barcode/Wi-Fi QR card generation (works even with 0 files), document perspective scan/deskew, image scene classification, and Vision OCR text extraction (images/videos/PDFs).",
            suggestionCapabilityLine: "Apple Vision AI: 1-click Privacy Shield (blur faces + redact sensitive text + scrub EXIF/GPS), face blur/mosaic, pick best shots or find similar/duplicate photos, evaluate photo aesthetics/quality, separate individual foreground subjects, scan or generate QR/barcodes/Wi-Fi QR cards, deskew/scan documents, or run Vision OCR."
        ),
        StudioToolDescriptor(
            id: "domain-audio-edit",
            toolNames: ["editAudio"],
            domain: .audioEdit,
            supportedKinds: [.audio, .video],
            minFileCount: 1,
            stepDisplayName: String(localized: "Editing audio"),
            agentCatalogSummary: "audioEdit (`editAudio`): AVFoundation/SoundAnalysis audio editing — extract/convert (MP3/M4A/FLAC/WAV/Opus), iPhone .m4r ringtone, trim, speed, loop, split, normalize loudness, trim silence, merge or DJ crossfade, volume/fade, enhance spoken voice clarity, LUFS/FFT spectrum analysis, SoundAnalysis event classification & highlight clip, waveform PNG/1080p video, and podcast preset.",
            suggestionCapabilityLine: "Audio Editing (AVFoundation/SoundAnalysis): extract/convert audio (MP3, M4A, FLAC, WAV, Opus), create iPhone ringtone (.m4r), trim, split, speed/loop, normalize loudness, trim silence, merge/crossfade, volume/fade, enhance voice clarity, analyze LUFS/FFT spectrum, classify sound events or extract sound highlight, and render waveform PNG/video."
        ),
        StudioToolDescriptor(
            id: "domain-pro-audio-dsp",
            toolNames: ["proAudioDSP"],
            domain: .proAudioDSP,
            supportedKinds: [.audio, .video, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Mastering audio DSP"),
            agentCatalogSummary: "proAudioDSP (`proAudioDSP`): Accelerate vDSP / AVAudioEngine / CoreHaptics — broadcast/streaming LUFS audio mastering, STFT vocal & instrumental stem separation, HRTF binaural 3D spatial audio, forensic frequency spectrogram PNG, 32-band FFT beat-synced visualizer video, audio-to-MIDI transcription & MIDI-to-audio synthesis, CoreHaptics .ahap pattern, synced lyric video, and .lrc lyrics export.",
            suggestionCapabilityLine: "Pro Audio DSP (Accelerate vDSP / Spatial / CoreHaptics): LUFS streaming/broadcast mastering, separate vocal & instrumental stems, render 3D spatial binaural audio, generate forensic spectrogram PNG, create beat-synced visualizer video, convert audio↔MIDI, generate CoreHaptics .ahap pattern, or create synced lyric video/.lrc."
        ),
        StudioToolDescriptor(
            id: "domain-media-compose",
            toolNames: ["composeImages"],
            domain: .mediaCompose,
            supportedKinds: [.image, .pdf, .audio],
            minFileCount: 2,
            stepDisplayName: String(localized: "Composing media"),
            agentCatalogSummary: "mediaCompose (`composeImages`): Combine 2+ images into multi-page PDF, 2x2/3x3 contact-sheet PDF, grid collage, before/after side-by-side comparison, vertical or horizontal stitch, animated GIF sequence, or 1080p slideshow MP4 (auto-muxing attached audio).",
            suggestionCapabilityLine: "Media Composition (2+ files): combine images into PDF, contact-sheet PDF, collage, side-by-side before/after comparison, vertical/horizontal stitch, animated GIF, or 1080p slideshow video."
        ),
        StudioToolDescriptor(
            id: "domain-pdf-tools",
            toolNames: ["editPDF"],
            domain: .pdfTools,
            supportedKinds: [.pdf, .image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Editing PDF"),
            agentCatalogSummary: "pdfTools (`editPDF`): PDFKit & Vision OCR suite — merge PDFs, compress PDF, render PDF pages to PNG/JPEG/HEIC, extract text or Vision OCR from scanned PDFs, embed searchable Vision OCR text layer into scanned PDFs (makeSearchablePDF), inspect PDF structure/metadata/TOC (inspectStructure), highlight keywords across PDF pages (highlightKeywords), stamp a signature image onto a PDF page (signWithImage), add header/footer text (addHeaderFooter), prepend a styled cover page (prependCoverPage), extract/split page ranges, reverse or remove pages, rotate pages, add page numbers, add text watermark, strip PDF metadata, convert to Dark Mode PDF, create 2-up landscape handout, and password-encrypt or decrypt PDF.",
            suggestionCapabilityLine: "PDF Tools (PDFKit & Vision OCR): merge or compress PDFs, render pages to PNG/JPEG/HEIC, extract text or OCR scanned pages, make scanned PDFs text-searchable, inspect PDF structure, highlight keywords, stamp a signature image, header/footer, or cover page, split/extract/rotate/remove pages, add page numbers or watermark, strip metadata, Dark Mode or 2-up handout PDF, or encrypt/decrypt with password."
        ),
        StudioToolDescriptor(
            id: "domain-document-text",
            toolNames: ["processDocuments"],
            domain: .documentAndText,
            supportedKinds: [.text, .pdf, .image, .video, .audio],
            minFileCount: 0,
            stepDisplayName: String(localized: "Processing document"),
            agentCatalogSummary: "documentAndText (`processDocuments`): Read/search text or code, synthesize/summarize long extracted text via on-device Map-Reduce (analyzeLongText), find & replace text (findAndReplace), merge text documents (mergeTextDocs), generate unified .diff patch between 2 text/code files (unifiedDiff), analyze CSV/JSON statistics (analyzeData), document word/entity metrics (textMetrics), or sentiment & tone (sentimentTone), save AI-synthesized summary/note/report as .md/.txt/.pdf/.html (saveTextFile, works even with 0 files), redact sensitive PII in text docs (redactSensitiveDoc), convert documents to Markdown, create/convert Word (.docx), Excel (.xlsx), PowerPoint (.pptx), convert structured configs (JSON/YAML/TOML/CSV/XML/Plist), extract tables to CSV (extractTableToCSV), extract structured JSON or expense CSV ledger, AI document comparison & risk/action audit, publish eBook (.epub), SQLite report, encrypted vault, or clean scanned document image.",
            suggestionCapabilityLine: "Documents, Office & Data: read/search/find-replace/merge text, summarize long documents on-device, generate unified .diff patch, analyze CSV/JSON stats, document metrics, or sentiment/tone, redact sensitive PII, save summaries or reports as Markdown/TXT/PDF/HTML, convert to Markdown/DOCX/XLSX/PPTX/EPUB, transform JSON/YAML/TOML/CSV/XML/Plist, extract tables or expenses to CSV/JSON, compare or audit documents, export SQLite reports, clean document scans, or encrypt/decrypt files."
        ),
        StudioToolDescriptor(
            id: "domain-speech-subtitles",
            toolNames: ["speechAndSubtitles"],
            domain: .speechAndSubtitles,
            supportedKinds: [.video, .audio, .text, .pdf, .image],
            minFileCount: 0,
            stepDisplayName: String(localized: "Speech & subtitles"),
            agentCatalogSummary: "speechAndSubtitles (`speechAndSubtitles`): Apple Speech & Translation — on-device speech-to-text transcript, generate SRT subtitles from speech, convert/shift/polish/strip subtitles (SRT/VTT/ASS), translate documents/PDFs/images or create bilingual subtitles, synthesize speech audio (TTS, works even with 0 files), spoken audio briefing, two-host AI podcast audio (twoHostPodcast), audiogram quote video, and media chapters/brief.",
            suggestionCapabilityLine: "Speech, Subtitles & Translation: transcribe audio/video to text or SRT subtitles, edit/shift/convert subtitles (SRT/VTT/ASS), translate documents/PDFs/images or create bilingual subtitles, synthesize voice audio (TTS), create spoken briefing, two-host AI podcast, or audiogram video, or generate media chapters."
        ),
        StudioToolDescriptor(
            id: "domain-creative-3d",
            toolNames: ["creativeStudio"],
            domain: .creativeAnd3D,
            supportedKinds: [.image, .video, .audio, .text, .pdf],
            minFileCount: 0,
            stepDisplayName: String(localized: "Crafting creative output"),
            agentCatalogSummary: "creativeAnd3D (`creativeStudio`): Apple native creative & spatial engines — Vision body-pose biomechanics HUD, depth cover poster, 3D USDZ / 3D-printable STL sculpture, Adobe .ase color swatch, invisible image watermark seal, MusicXML score, GPS route GPX map from geotagged photos (gpsRouteGPX), gradient poster or animated intro title video (gradientPoster / introTitleVideo, works even with 0 files or BGM), and interactive HTML outputs (briefing, data dashboard, study sheet, travel photo journal, brand color system).",
            suggestionCapabilityLine: "Creative, 3D & Interactive HTML: generate 3D USDZ or STL relief, Vision body-pose HUD, depth cover/gradient poster or animated intro title video, GPS route GPX map, .ase color swatch, invisible image seal, MusicXML score, or interactive HTML briefing/dashboard/study sheet/photo journal."
        ),
        StudioToolDescriptor(
            id: "domain-archive-rename",
            toolNames: ["bundleFilesAsZIP", "renameFiles"],
            domain: .archiveAndRename,
            supportedKinds: [.video, .audio, .image, .pdf, .zip, .text],
            minFileCount: 1,
            stepDisplayName: String(localized: "Packaging files"),
            agentCatalogSummary: "archiveAndRename (`bundleFilesAsZIP`, `renameFiles`): Create/extract/inspect ZIP archives, and batch-rename files sequentially or automatically by EXIF capture date + Vision AI content.",
            suggestionCapabilityLine: "Packaging & Batch Rename: create, extract, or inspect ZIP archives, and smart-rename files by EXIF date + Vision AI content or sequential prefix/slug."
        ),
        StudioToolDescriptor(
            id: "domain-presets-batch",
            toolNames: ["convertMedia"],
            domain: .presetsAndBatch,
            supportedKinds: [.video, .audio, .image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Applying media preset"),
            agentCatalogSummary: "presetsAndBatch (`convertMedia`): Apply one-shot use-case presets (Discord, YouTube, Apple HEVC, Smooth GIF, WebP, Transparent PNG, Podcast Voice, Lossless Audio) or convert a mixed batch of video/image/audio together.",
            suggestionCapabilityLine: "Presets & Mixed Batch: apply one-click presets (Discord, YouTube, Apple HEVC, WebP, Podcast, Lossless Audio) or batch-convert mixed videos, images, and audio together."
        ),
        StudioToolDescriptor(
            id: "domain-media-ai-lab",
            toolNames: ["mediaAILab"],
            domain: .mediaAILab,
            supportedKinds: [.video, .audio, .image],
            minFileCount: 1,
            stepDisplayName: String(localized: "Running Media AI Lab"),
            agentCatalogSummary: "mediaAILab (`mediaAILab`): Interactive Apple native media AI labs — ShazamKit audio ID (audioID), Speech speaker diarization (speechDiarize), Vision+CoreImage Relight Studio (relightStudio), Photo Composition Coach (photoCoach), Face Cast clustering (faceCast), Best-Shot Curator (bestShotCurator), EXIF Forensics (exifForensics), Privacy Shield Lab (privacyShieldLab), 3D Parallax Card (parallaxCard / spatialParallaxHTML), Video Highlights (videoHighlights), Pace Director (paceDirector), Smart Chapters (smartChapters), Vocal IQ EQ mastering (vocalIQ), Sound Event Radar (soundRadar), 3D Spatial Soundstage (spatialSoundstage), Beat Grid (beatGrid), Ambient Soundscape (soundscape), Podcast Show Notes HTML (podcastShowNotesHTML), or Comic CBZ archive (comicCBZ).",
            suggestionCapabilityLine: "Media AI Labs (ShazamKit/Vision/Speech/vDSP): identify music with ShazamKit, diarize speakers, relight portraits, coach photo composition, cluster faces, forensics EXIF, curate best shots, analyze video highlights/pacing/chapters, inspect Vocal IQ/Beat Grid/Sound Radar/3D Soundstage, create podcast show notes, or build/inspect Comic CBZ."
        ),
        StudioToolDescriptor(
            id: "domain-design-motion-lab",
            toolNames: ["designAndMotionLab"],
            domain: .designAndMotionLab,
            supportedKinds: [.image, .text, .pdf],
            minFileCount: 0,
            stepDisplayName: String(localized: "Running Design & Motion Lab"),
            agentCatalogSummary: "designAndMotionLab (`designAndMotionLab`): Visual design, motion & 3D/CAD labs — Image Playground artwork (imagePlaygroundArt), UI Design WCAG Audit HTML (uiDesignAuditHTML), Design Tokens (designTokens), WCAG Contrast Lab (contrastLab), Color Harmony Lab (colorHarmony), Mesh Gradient (meshGradient), Kinetic Poster (kineticPoster), Liquid Glass App Icon Kit (appIconKit), CoreText Font Specimen (fontSpecimen), Lottie Motion Studio (lottieAnimation), Metal Shader Studio (metalShader), MaterialX PBR (materialXPBR), CAD DXF Blueprint (dxfBlueprint), G-Code Toolpath Lab (gcodeLab), or ChordPro Lead Sheet (chordProSheet).",
            suggestionCapabilityLine: "Design, Motion & Shader Labs: generate Image Playground art, audit UI contrast/WCAG, extract Design Tokens or Color Harmony, build Mesh Gradients, Kinetic Posters, Liquid Glass Icon Kits, Font Specimens, Lottie animations, Metal shaders, MaterialX PBR, DXF CAD blueprints, G-Code, or ChordPro sheets."
        ),
        StudioToolDescriptor(
            id: "domain-dev-data-lab",
            toolNames: ["devAndDataLab"],
            domain: .devAndDataLab,
            supportedKinds: [.text, .pdf, .image, .zip],
            minFileCount: 0,
            stepDisplayName: String(localized: "Running Dev & Data Lab"),
            agentCatalogSummary: "devAndDataLab (`devAndDataLab`): Developer, diagram & technical file labs — JavaScriptCore Code Forge (codeForge), TabularData DataScope (dataScope), Vision Table Forge (tableForge), File X-Ray (fileXRay), Code Architecture Blueprint HTML (codeArchitectureHTML), Mermaid Diagram (mermaidDiagram), Excalidraw Sketch (excalidrawDiagram), Regex Pattern Lab (regexLab), Cron Schedule Lab (cronSchedule), SQL ER Schema (sqlSchema), HTTP Playground (httpCollection), GraphQL Schema (graphqlSchema), Protobuf Schema (protobufSchema), OpenAPI/Config Spec (configSpec), HAR Network Audit/Sanitize (harAudit), X.509 Certificate Lab (certificateLab), Jupyter Notebook (.ipynb) (jupyterNotebook), Plist/String Catalog Audit (plistOrCatalog), Email .eml Studio (emailEML), or Math Lab (mathLab).",
            suggestionCapabilityLine: "Developer & Data Labs: run sandboxed JS Code Forge, profile tables with TabularData/Table Forge, inspect File X-Ray, generate Mermaid/Excalidraw/SQL ER/Code Blueprints, test Regex/Cron/HTTP/GraphQL/Protobuf/OpenAPI, audit HAR/X.509/Plist/xcstrings, process Jupyter/.eml, or open Math Lab."
        ),
        StudioToolDescriptor(
            id: "domain-knowledge-research-lab",
            toolNames: ["knowledgeAndResearchLab"],
            domain: .knowledgeAndResearchLab,
            supportedKinds: [.text, .pdf, .image, .audio, .video],
            minFileCount: 0,
            stepDisplayName: String(localized: "Synthesizing research & notes"),
            agentCatalogSummary: "knowledgeAndResearchLab (`knowledgeAndResearchLab`): Research, study & workflow synthesis — Multi-Document Cited Research Matrix (researchMatrix), Interactive Knowledge Graph HTML (knowledgeGraphHTML), Semantic Atlas (semanticAtlas), Weighted Decision Matrix (decisionMatrix), Legal Clause Risk X-Ray (clauseXRay), Meeting Action Hub (actionHub), Interactive Kanban Board HTML (kanbanBoardHTML), Interactive Timeline (timelineLab), Writing Style Lab (writingStyleLab), Smart Receipt Splitter (receiptSplitter), Draft Share/Reply Message (draftShareMessage), Anki Flashcard Deck .apkg (ankiDeck), OPML Mind Map (mindMapOPML), Citation/Bibliography (bibliography), LaTeX Paper Studio (latexPaper), RSS Feed Studio (rssFeed), or Extract Calendar Event from content (extractCalendarEvent).",
            suggestionCapabilityLine: "Research, Study & Workflow Labs: synthesize multi-document Research Matrix, Knowledge Graph, Semantic Atlas, Decision Matrix, Clause Risk X-Ray, Meeting Action Hub, Kanban Board, Timeline, Writing Style Lab, Receipt Splitter, Share Message Draft, Anki .apkg deck, OPML Mind Map, Citations, LaTeX, RSS Feed, or Calendar Event extraction."
        ),
        StudioToolDescriptor(
            id: "domain-templates-utilities",
            toolNames: ["chartsAndCards", "pdfTemplates"],
            domain: .templatesAndUtilities,
            supportedKinds: [.text, .pdf, .image],
            minFileCount: 0,
            stepDisplayName: String(localized: "Generating chart or template"),
            stepDisplayNamesByTool: [
                "chartsAndCards": String(localized: "Generating chart or card"),
                "pdfTemplates": String(localized: "Building PDF template")
            ],
            agentCatalogSummary: "templatesAndUtilities (`chartsAndCards`, `pdfTemplates`): High-res Charts (bar/pie/line PNG), Apple Calendar (.ics), Contact vCard (.vcf), Apple Wallet Pass (.pkpass), Quote Card, Visual Business Card, Multi-QR Link Card, Social Carousel PNGs, Mind Map diagram, plus printable PDF templates (Presentation Slides, Invoice, Checklist, Flashcards, Resume, Award Certificate, Timeline Infographic, Comparison Matrix, Notes Template, Weekly Planner — all work even with 0 files).",
            suggestionCapabilityLine: "Charts, Cards & PDF Templates: create Bar/Pie/Line charts, Calendar .ics, Contact .vcf, Apple Wallet .pkpass, Quote/Business/Multi-QR cards, Social Carousels, Mind Maps, or printable PDFs (Slides, Invoice, Checklist, Flashcards, Resume, Certificate, Timeline, Comparison Matrix, Notes, Weekly Planner)."
        )
    ]

    /// Cached live snapshot of all compiled `FoundationModels.Tool`s so `domainCatalogForAgent`,
    /// `relevantDomains`, `capabilitiesSummary`, and `capabilityFingerprint` stay 100% synchronized
    /// with live compiled tools without re-instantiating tool schemas on every keystroke.
    #if canImport(FoundationModels)
    nonisolated static let liveToolCatalogSnapshot: [(domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)] = {
        StudioAgentRunner.registeredToolCatalogSnapshot()
    }()
    #endif

    /// Returns the ordered list of Tier-2 domains relevant to the currently attached files
    /// (supports `fileCount == 0` for file-free creation workflows like QR, TTS, posters, or docs).
    /// Strictly filters to domains that currently have at least one live compiled `FoundationModels.Tool`,
    /// and automatically discovers any newly added live domain even without a static descriptor entry.
    nonisolated static func relevantDomains(
        attachedKinds: Set<StudioMediaKind>,
        fileCount: Int = 1
    ) -> [StudioMediaDomain] {
        let effectiveCount = max(0, fileCount)
        #if canImport(FoundationModels)
        let activeLiveDomains = Set(liveToolCatalogSnapshot.compactMap(\.domain))
        #endif
        var result = descriptors.compactMap { desc -> StudioMediaDomain? in
            guard let domain = desc.domain else { return nil }
            #if canImport(FoundationModels)
            guard activeLiveDomains.contains(domain) else { return nil }
            #endif
            guard effectiveCount >= desc.minFileCount else { return nil }
            guard attachedKinds.isEmpty || !desc.supportedKinds.isDisjoint(with: attachedKinds) else { return nil }
            return domain
        }
        #if canImport(FoundationModels)
        let describedDomains = Set(descriptors.compactMap(\.domain))
        for domain in StudioMediaDomain.allCases where activeLiveDomains.contains(domain) && !describedDomains.contains(domain) {
            result.append(domain)
        }
        #endif
        return result
    }

    /// Compact domain menu injected into the agent's Tier-1 instructions so the on-device
    /// model knows every capability it can activate on demand for the currently attached files.
    /// Derived directly from live compiled `FoundationModels.Tool`s with per-tool fair budgeting
    /// so multi-tool domains (`videoEdit`, `imageEdit`, `archiveAndRename`, `templatesAndUtilities`)
    /// never truncate away their secondary tools on 4K devices.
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
        #if canImport(FoundationModels)
        let liveByDomain = Dictionary(grouping: liveToolCatalogSnapshot) { $0.domain }
        let describedDomains = Set(descriptors.compactMap(\.domain))
        let unlistedLiveDomains = StudioMediaDomain.allCases.filter {
            !describedDomains.contains($0) && !(liveByDomain[$0]?.isEmpty ?? true)
        }
        let totalDomainCount = relevant.count + unlistedLiveDomains.count
        #else
        let totalDomainCount = relevant.count
        #endif
        let perToolDescCap: Int? = {
            #if canImport(FoundationModels)
            if StudioOnDeviceModelProvider.contextSizeTokens >= 8_192 { return nil }
            #endif
            if totalDomainCount >= 12 { return 110 }
            if totalDomainCount >= 8 { return 150 }
            return nil
        }()
        #if canImport(FoundationModels)
        func formatDomainLine(_ domain: StudioMediaDomain) -> String? {
            guard let liveTools = liveByDomain[domain], !liveTools.isEmpty else {
                return nil
            }
            let liveToolNames = liveTools.map { "`\($0.name)`" }.joined(separator: ", ")
            let liveDescriptions = liveTools.map { tool -> String in
                formatLiveToolLine(
                    name: tool.name,
                    description: tool.description,
                    parameterSchemaSignature: tool.parameterSchemaSignature,
                    maxDescChars: perToolDescCap,
                    maxExtraOps: perToolDescCap == nil ? 6 : 3
                )
            }.joined(separator: " | ")
            return "- \(domain.rawValue) (\(liveToolNames)): \(liveDescriptions)"
        }
        var lines = relevant.compactMap { desc in
            desc.domain.flatMap(formatDomainLine)
        }
        for unlisted in unlistedLiveDomains {
            if let line = formatDomainLine(unlisted) {
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
        #else
        return relevant.map { desc in
            let summary = desc.agentCatalogSummary
            if let cap = perToolDescCap, summary.count > cap * 2 {
                return "- \(String(summary.prefix(cap * 2)))…"
            }
            return "- \(summary)"
        }.joined(separator: "\n")
        #endif
    }

    /// Deterministic fingerprint derived from all registered `descriptors` AND live compiled
    /// `FoundationModels.Tool` metadata (name, description, and compiled `GenerationSchema`)
    /// so suggestion and live-autocomplete caches automatically invalidate whenever any tool,
    /// domain, description, or `@Guide`/parameter schema changes.
    nonisolated static let capabilityFingerprint: String = {
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash &*= prime
            }
            hash ^= 0x1f
            hash &*= prime
        }
        for desc in descriptors {
            mix(desc.id)
            mix(desc.toolNames.joined(separator: ","))
            mix(desc.domain?.rawValue ?? "core")
            mix(String(desc.minFileCount))
            mix(desc.stepDisplayName)
            for key in desc.stepDisplayNamesByTool.keys.sorted() {
                mix(key)
                mix(desc.stepDisplayNamesByTool[key] ?? "")
            }
            mix(desc.supportedKinds.map(\.rawValue).sorted().joined(separator: ","))
            mix(desc.agentCatalogSummary)
            mix(desc.suggestionCapabilityLine)
        }
        for domain in StudioMediaDomain.allCases {
            mix(domain.rawValue)
        }
        #if canImport(FoundationModels)
        mix(String(liveToolCatalogSnapshot.count))
        for liveTool in liveToolCatalogSnapshot {
            mix(liveTool.domain?.rawValue ?? "core")
            mix(liveTool.name)
            mix(liveTool.description)
            mix(liveTool.parameterSchemaSignature)
        }
        #endif
        return String(hash, radix: 16)
    }()

    /// Returns true when a Tier-2 domain frequently chains with `transcodeMedia`
    /// so 4K on-device context budgets reserve a slot for `transcodeMedia` only when relevant.
    nonisolated static func isTranscodeAdjacentDomain(_ domain: StudioMediaDomain) -> Bool {
        switch domain {
        case .pdfTools, .documentAndText, .devAndDataLab, .knowledgeAndResearchLab, .templatesAndUtilities:
            return false
        default:
            return true
        }
    }

    /// Lookup table built directly from `descriptors` AND live compiled `FoundationModels.Tool`s
    /// (plus meta-orchestration tools) so adding, renaming, or moving any live tool automatically
    /// syncs step badges without stale static entries.
    private nonisolated static let stepDisplayNamesByToolName: [String: String] = {
        var map: [String: String] = [
            "activateMediaToolkit": String(localized: "Selecting Apple native toolkit…"),
            "manageWorkspaceFiles": String(localized: "Organizing workspace files"),
            "askUserClarification": String(localized: "Preparing quick options…")
        ]
        var domainStepNames: [StudioMediaDomain: String] = [:]
        for desc in descriptors {
            if let domain = desc.domain {
                domainStepNames[domain] = desc.stepDisplayName
            }
            for name in desc.toolNames {
                map[name] = desc.stepDisplayNamesByTool[name] ?? desc.stepDisplayName
            }
        }
        #if canImport(FoundationModels)
        for liveTool in liveToolCatalogSnapshot {
            if map[liveTool.name] == nil, let domain = liveTool.domain, let label = domainStepNames[domain] {
                map[liveTool.name] = label
            }
        }
        #endif
        return map
    }()

    /// Converts an unregistered camelCase tool name (e.g. `spatialAudioLab`) into a readable label
    /// so newly added `FoundationModels.Tool`s get clean step badges automatically.
    private nonisolated static func humanizedToolName(_ toolName: String) -> String {
        let trimmed = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return String(localized: "Running Studio tool") }
        var words: [String] = []
        var current = ""
        for ch in trimmed {
            if ch == "_" || ch == "-" {
                if !current.isEmpty { words.append(current); current = "" }
                continue
            }
            if ch.isUppercase, let last = current.last, last.isLowercase {
                words.append(current)
                current = String(ch)
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { words.append(current) }
        guard !words.isEmpty else { return String(localized: "Running Studio tool") }
        return words.map { word in
            if word.count <= 4 && word.allSatisfy(\.isUppercase) { return word }
            return word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    /// Single-source-of-truth localized step label for every registered Studio tool name.
    nonisolated static func stepDisplayName(forToolName toolName: String) -> String {
        stepDisplayNamesByToolName[toolName] ?? humanizedToolName(toolName)
    }

    /// Cached per-tool schema token weights derived from live compiled `FoundationModels.Tool`
    /// metadata (description + JSON Schema signature) so `StudioCodexDynamicProfile` can
    /// synchronously enforce Tier-2 token budgets on 4K/8K devices without exceeding context size.
    private nonisolated static let estimatedSchemaTokensByToolName: [String: Int] = {
        var map: [String: Int] = [
            "activateMediaToolkit": 260,
            "askUserClarification": 140
        ]
        #if canImport(FoundationModels)
        for tool in liveToolCatalogSnapshot {
            let rawChars = tool.name.count + tool.description.count + tool.parameterSchemaSignature.count
            map[tool.name] = max(120, Int((Double(rawChars) / 3.6).rounded()))
        }
        if #available(iOS 27.0, macOS 27.0, *) {
            let probeContext = StudioAgentContext(initialFiles: [], originalPrompt: "", onProgress: { _ in })
            let encoder = JSONEncoder()
            let metaTools: [any Tool] = [
                StudioActivateToolkitTool(context: probeContext, allowedDomainNames: StudioMediaDomain.allCases.map(\.rawValue)),
                StudioClarificationTool(context: probeContext)
            ]
            for meta in metaTools {
                let schemaLen = (try? encoder.encode(meta.parameters).count) ?? String(describing: meta.parameters).count
                let rawChars = meta.name.count + meta.description.count + schemaLen
                map[meta.name] = max(120, Int((Double(rawChars) / 3.6).rounded()))
            }
        }
        #endif
        return map
    }()

    nonisolated static func estimatedSchemaTokens(forToolName toolName: String) -> Int {
        estimatedSchemaTokensByToolName[toolName] ?? 240
    }

    /// Dynamically builds the exact supported-capabilities summary for recommendation,
    /// autocomplete, follow-up, and prompt-enhancement sessions strictly from live compiled
    /// `FoundationModels.Tool` metadata with per-tool fair budgeting, ensuring any tool
    /// addition, removal, rename, or description update stays synchronized automatically
    /// without truncating secondary tools in multi-tool domains.
    nonisolated static func capabilitiesSummary(
        hasVideos: Bool,
        hasImages: Bool,
        hasAudio: Bool,
        hasPDFs: Bool = false,
        hasZIPs: Bool = false,
        hasTextDocuments: Bool = false,
        hasTranscodableMedia: Bool? = nil,
        fileCount: Int = 1,
        maxCharsPerToolOverride: Int? = nil
    ) -> String {
        var kinds = Set<StudioMediaKind>()
        if hasVideos { kinds.insert(.video) }
        if hasImages { kinds.insert(.image) }
        if hasAudio { kinds.insert(.audio) }
        if hasPDFs { kinds.insert(.pdf) }
        if hasZIPs { kinds.insert(.zip) }
        if hasTextDocuments { kinds.insert(.text) }

        let effectiveCount = max(0, fileCount)
        let effectiveTranscodable = hasTranscodableMedia ?? (hasVideos || hasImages || hasAudio)
        let matching = descriptors.filter { desc in
            guard effectiveCount >= desc.minFileCount else { return false }
            if desc.id == "core-transcode" && !effectiveTranscodable {
                return false
            }
            return kinds.isEmpty || !desc.supportedKinds.isDisjoint(with: kinds)
        }
        let perToolCap: Int = {
            if let override = maxCharsPerToolOverride { return max(36, override) }
            #if canImport(FoundationModels)
            let ctxTokens = StudioOnDeviceModelProvider.contextSizeTokens
            if ctxTokens >= 8_192 { return 300 }
            #endif
            return matching.count >= 8 ? 140 : 220
        }()
        #if canImport(FoundationModels)
        let liveSnapshot = liveToolCatalogSnapshot
        let liveToolsByDomain = Dictionary(grouping: liveSnapshot) { $0.domain }
        let liveToolsByName = Dictionary(uniqueKeysWithValues: liveSnapshot.map { ($0.name, $0) })
        var lines: [String] = []
        var coveredToolNames = Set<String>()
        let extraOpsCap = perToolCap >= 220 ? 8 : (perToolCap >= 120 ? 4 : 2)
        func formatLiveTool(_ tool: (domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)) -> String {
            formatLiveToolLine(
                name: tool.name,
                description: tool.description,
                parameterSchemaSignature: tool.parameterSchemaSignature,
                maxDescChars: perToolCap,
                maxExtraOps: extraOpsCap
            )
        }
        for desc in matching {
            let liveForDescriptor: [(domain: StudioMediaDomain?, name: String, description: String, parameterSchemaSignature: String)]
            if let domain = desc.domain {
                liveForDescriptor = liveToolsByDomain[domain] ?? []
            } else {
                liveForDescriptor = desc.toolNames.compactMap { liveToolsByName[$0] }
            }
            // Never fall back to static descriptor text when a tool/domain has been removed from live buildDomainTools.
            guard !liveForDescriptor.isEmpty else { continue }
            for tool in liveForDescriptor {
                coveredToolNames.insert(tool.name)
                lines.append(formatLiveTool(tool))
            }
        }
        let describedDomains = Set(descriptors.compactMap(\.domain))
        let describedCoreToolNames = Set(descriptors.filter { $0.domain == nil }.flatMap(\.toolNames))
        let relevantDomainSet = Set(matching.compactMap(\.domain))
        for liveTool in liveSnapshot {
            guard !coveredToolNames.contains(liveTool.name) else { continue }
            guard liveTool.name != "manageWorkspaceFiles" else { continue }
            if liveTool.name == "transcodeMedia" && (!effectiveTranscodable || effectiveCount == 0) { continue }
            if liveTool.domain == nil && describedCoreToolNames.contains(liveTool.name) { continue }
            if liveTool.domain == nil && effectiveCount == 0 { continue }
            if let domain = liveTool.domain, describedDomains.contains(domain), !relevantDomainSet.contains(domain) { continue }
            lines.append(formatLiveTool(liveTool))
        }
        #else
        var lines = matching.map { desc -> String in
            let line = desc.suggestionCapabilityLine
            return line.count > perToolCap * 2 ? String(line.prefix(perToolCap * 2)) + "…" : line
        }
        #endif
        if effectiveCount == 0 {
            lines.append("Note: No files are attached — suggest only file-free creation workflows from the live tools listed above, or general media format/codec questions.")
        } else if effectiveCount < 2 {
            lines.append("Note: Only 1 file is attached — avoid suggesting multi-file merge, collage, side-by-side comparison, or 2-video SSIM comparison.")
        }
        return lines.joined(separator: "\n")
    }

    /// Extracts live `@Guide(.anyOf([...]))` operation/preset/format/style identifiers from a compiled
    /// `GenerationSchema` JSON signature across all anchor properties so even schema-only tool edits
    /// automatically surface in agent menus, initial suggestions, live autocomplete, follow-ups,
    /// and prompt enhancement without scraping unrelated property names.
    nonisolated static func extractLiveSchemaOperations(from parameterSchemaSignature: String) -> [String] {
        let anchorCandidates = [
            "operation", "preset", "outputExtension",
            "outputFormat", "audioFormat", "containerFormat", "filterStyle", "aspectRatio"
        ]

        // Primary path: exact JSON Schema decoding from `JSONEncoder().encode(tool.parameters)`
        if let data = parameterSchemaSignature.data(using: .utf8),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let properties = root["properties"] as? [String: Any] {
            let defs = (root["$defs"] as? [String: Any]) ?? (root["definitions"] as? [String: Any]) ?? [:]
            var seen = Set<String>()
            var ops: [String] = []
            func appendEnums(from node: [String: Any]) {
                if let constVal = node["const"] as? String, seen.insert(constVal).inserted {
                    ops.append(constVal)
                    if ops.count >= 40 { return }
                }
                if let enumValues = node["enum"] as? [String] {
                    for val in enumValues where seen.insert(val).inserted {
                        ops.append(val)
                        if ops.count >= 40 { return }
                    }
                }
                if let items = node["items"] as? [String: Any] {
                    appendEnums(from: items)
                    if ops.count >= 40 { return }
                }
                if let anyOf = node["anyOf"] as? [[String: Any]] {
                    for branch in anyOf {
                        appendEnums(from: branch)
                        if ops.count >= 40 { return }
                    }
                }
                if let oneOf = node["oneOf"] as? [[String: Any]] {
                    for branch in oneOf {
                        appendEnums(from: branch)
                        if ops.count >= 40 { return }
                    }
                }
                if let ref = node["$ref"] as? String {
                    let refName = ref.components(separatedBy: "/").last ?? ref
                    if let target = defs[refName] as? [String: Any] {
                        appendEnums(from: target)
                    }
                }
            }
            let anchorSet = Set(anchorCandidates)
            for anchor in anchorCandidates {
                if let prop = properties[anchor] as? [String: Any] {
                    appendEnums(from: prop)
                    if ops.count >= 40 { return ops }
                }
            }
            for key in properties.keys.sorted() where !anchorSet.contains(key) {
                if let prop = properties[key] as? [String: Any] {
                    appendEnums(from: prop)
                    if ops.count >= 40 { return ops }
                }
            }
            return ops
        }

        // Fallback path for non-JSON debug descriptions
        let anchorRanges = anchorCandidates.compactMap { parameterSchemaSignature.range(of: $0) }
        guard !anchorRanges.isEmpty else {
            return []
        }
        guard let regex = try? NSRegularExpression(pattern: #"\"([a-z][A-Za-z0-9_]{1,36})\""#) else {
            return []
        }
        let ignoredKeys: Set<String> = [
            "operation", "preset", "outputExtension", "outputFormat", "audioFormat", "containerFormat", "filterStyle", "aspectRatio",
            "string", "object", "array", "enum", "anyOf", "type",
            "description", "properties", "required", "additionalProperties", "items",
            "title", "format", "nullable", "integer", "number", "boolean"
        ]
        var seen = Set<String>()
        var ops: [String] = []
        for anchorRange in anchorRanges {
            let tail = String(parameterSchemaSignature[anchorRange.lowerBound...].prefix(1_800))
            let nsTail = tail as NSString
            let matches = regex.matches(in: tail, range: NSRange(location: 0, length: nsTail.length))
            for match in matches where match.numberOfRanges >= 2 {
                let token = nsTail.substring(with: match.range(at: 1))
                guard !ignoredKeys.contains(token), seen.insert(token).inserted else { continue }
                ops.append(token)
                if ops.count >= 40 { return ops }
            }
        }
        return ops
    }

    /// Formats a live tool entry combining its description (clipped cleanly at word/punctuation
    /// boundaries when budgeted) plus any live schema operations omitted by clipping.
    private nonisolated static func formatLiveToolLine(
        name: String,
        description: String,
        parameterSchemaSignature: String,
        maxDescChars: Int?,
        maxExtraOps: Int
    ) -> String {
        let clippedDesc: String
        if let cap = maxDescChars, description.count > cap {
            let prefixStr = String(description.prefix(cap))
            if let lastBreak = prefixStr.lastIndex(where: { $0 == "," || $0 == ";" || $0 == " " }),
               prefixStr.distance(from: prefixStr.startIndex, to: lastBreak) >= cap / 2 {
                clippedDesc = String(prefixStr[..<lastBreak]).trimmingCharacters(in: CharacterSet(charactersIn: ",; ")) + "…"
            } else {
                clippedDesc = prefixStr + "…"
            }
        } else {
            clippedDesc = description
        }
        guard maxExtraOps > 0 else {
            return "\(name): \(clippedDesc)"
        }
        let lowerDesc = clippedDesc.lowercased()
        let missingOps = extractLiveSchemaOperations(from: parameterSchemaSignature)
            .filter { !lowerDesc.contains($0.lowercased()) }
        let extraOps: [String]
        if missingOps.count <= maxExtraOps {
            extraOps = missingOps
        } else if maxExtraOps >= 4 {
            let headCount = maxExtraOps / 2
            let tailCount = maxExtraOps - headCount
            extraOps = Array(missingOps.prefix(headCount)) + Array(missingOps.suffix(tailCount))
        } else {
            extraOps = Array(missingOps.prefix(maxExtraOps))
        }
        if extraOps.isEmpty {
            return "\(name): \(clippedDesc)"
        }
        return "\(name): \(clippedDesc) [ops: \(extraOps.joined(separator: ", "))]"
    }

    /// Returns true when a filename is an FFmpeg/VideoToolbox/AudioToolbox/ImageIO transcodable
    /// media or subtitle format (video, audio, image, or `.srt`/`.vtt`/`.ass`/`.ssa`/`.sub`/`.lrc`).
    /// Prevents mounting the heavy 29-parameter `transcodeMedia` schema for non-media `.text` files
    /// like `.md`, `.json`, `.csv`, `.docx`, `.xlsx`, `.pptx`, or source code.
    nonisolated static func isTranscodableMediaFilename(_ filename: String) -> Bool {
        let ext = URL(filePath: filename).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !ext.isEmpty else { return false }
        let subtitleExts: Set<String> = ["srt", "vtt", "ass", "ssa", "sub", "lrc"]
        if subtitleExts.contains(ext) { return true }
        let classified = classifyExtensions([ext])
        return classified.hasVideos || classified.hasAudio || classified.hasImages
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

    func currentWorkspaceState() -> (kinds: Set<StudioMediaKind>, fileCount: Int, hasTranscodableMedia: Bool) {
        var kinds = Set<StudioMediaKind>()
        var hasTranscodable = false
        for file in currentFiles {
            if StudioWorkspaceModel.isVideoFile(file) { kinds.insert(.video); hasTranscodable = true }
            if StudioWorkspaceModel.isImageFile(file) { kinds.insert(.image); hasTranscodable = true }
            if StudioWorkspaceModel.isAudioFile(file) { kinds.insert(.audio); hasTranscodable = true }
            if StudioWorkspaceModel.isPDFFile(file) { kinds.insert(.pdf) }
            if StudioWorkspaceModel.isZIPFile(file) { kinds.insert(.zip) }
            if StudioWorkspaceModel.isTextDocumentFile(file) { kinds.insert(.text) }
            if !hasTranscodable && StudioCapabilityRegistry.isTranscodableMediaFilename(file.filename) {
                hasTranscodable = true
            }
        }
        return (kinds, currentFiles.count, hasTranscodable)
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
                lastToolStepWasRecoverableFailure = true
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
                lastToolStepWasRecoverableFailure = true
                return "Invalid 1-based file indices. Valid range is 1...\(pool.count)."
            }
            resolvedSelection = picks
        case "usePreviousOutputs":
            guard !previousOutputFiles.isEmpty else {
                lastToolStepWasRecoverableFailure = true
                return "No previous turn output files are available; keeping current files."
            }
            resolvedSelection = previousOutputFiles
        case "restoreOriginalFiles":
            resolvedSelection = initialFiles.isEmpty ? currentFiles : initialFiles
        default:
            resolvedSelection = initialFiles.isEmpty ? currentFiles : initialFiles
        }
        lastToolStepWasRecoverableFailure = false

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

    func resetTransientFailureState() {
        lastToolStepWasRecoverableFailure = false
        recoverableToolFailureCount = 0
        customFFmpegFailureCount = 0
    }

    func markRecoverableToolFailure(_ diagnostic: String) -> String {
        recoverableToolFailureCount += 1
        lastToolStepWasRecoverableFailure = true
        return diagnostic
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

        let probeLimit = 6
        let probed = await StudioFileContextProber.buildRichContext(for: Array(intentOutputs.prefix(probeLimit)))
        var lines: [String] = [probed]
        if intentOutputs.count > probeLimit {
            lines.append("… and \(intentOutputs.count - probeLimit) more output file(s).")
        }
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

