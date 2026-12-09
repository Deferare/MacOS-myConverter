---
name: studio-autonomous-agent
description: Universal on-device Apple Intelligence Studio agent for multi-step or open-ended media, PDF, image, video, audio, QR, ZIP, and text/subtitle workflows.
---

# Studio Autonomous Agent Skill

Use `RunStudioAgentIntent` when the user gives an open-ended, creative, or multi-step request on files (videos, images, audio, PDFs, or `.txt`/`.md`/`.srt`/`.json`/`.csv` files) OR file-free creation tasks (QR codes, gradient typography poster cards, AI Markdown/PDF reports) that combine multiple operations or require on-device language reasoning.

Use `RunStudioOnActiveWorkspaceIntent` when the user already has files loaded in MyConverter's open Studio tab and asks Siri to process or analyze them in place.

Use `AttachFilesToStudioIntent` when the user wants to open files directly in MyConverter Studio on screen (optionally running a natural-language instruction immediately).

Use `GetLatestStudioResultIntent` when the user asks Siri or Shortcuts to fetch, speak, or share the files or AI text summary from the latest completed Studio run without re-running it.

Use `SuggestStudioWorkflowsIntent` when the user asks Siri what they can do with one or more files using Apple Intelligence.

Use `ClearStudioWorkspaceIntent` when the user asks Siri to clear or reset the open Studio workspace.

Use `SpeakStudioSummaryIntent` when the user asks Siri to quickly read and summarize a PDF, screenshot, audio/video recording, or text file aloud.

Use `RunSavedStudioRecipeIntent` when the user asks Siri to run one of their pinned/bookmarked Studio prompt recipes by name (`StudioRecipeEntity`).

Use `AskStudioAssistantIntent` when the user asks Siri a file-free question (codec/bitrate advice, scriptwriting, brainstorming) or runs a file-free creation task (QR/barcodes, poster cards, bar charts, voiceovers, Markdown/PDF docs).

Use `RunStudioOnClipboardIntent` when the user asks Siri or Shortcuts to process whatever file, screenshot/image, URL, or text is currently on their clipboard.

Use `TranslateFileWithStudioIntent` when the user asks Siri to translate any PDF, screenshot/image, audio/video recording, or text file into another language (optionally saving the translation as a PDF).

Use `CreateMeetingNotesWithStudioIntent` when the user asks Siri to turn a voice memo, audio/video recording, or transcript into structured meeting notes (summary, key decisions, action items) saved as PDF or Markdown.

Use `CreateStudyGuideWithStudioIntent` when the user asks Siri to turn a PDF, lecture recording, whiteboard photo, or note into a structured study guide with key concepts and 5 Q&A review flashcards saved as responsive HTML or PDF.

Use `ExtractCalendarEventWithStudioIntent` when the user asks Siri to extract an event from a poster photo, ticket PDF, invitation screenshot, or voice clip and generate an import-ready Apple Calendar `.ics` file.

Use `ScanBusinessCardToContactIntent` when the user asks Siri to scan a business card photo or email signature screenshot via Vision OCR + Apple Intelligence into an import-ready Apple Contacts `.vcf` vCard file.

Use `ScanReceiptToExpenseCSVIntent` when the user asks Siri to scan receipt photos or invoice PDFs via Vision OCR + Apple Intelligence into a structured expense `.csv` spreadsheet.

Use `CreatePresentationDeckWithStudioIntent` when the user asks Siri to turn any topic or attached PDF/recording/note into a styled 16:9 widescreen presentation slide deck PDF.

Use `CreateSignatureFromPhotoIntent` when the user asks Siri to convert a handwritten signature photo on paper into a crisp transparent PNG ready for PDF contracts and forms.

Use `SignPDFWithStudioIntent` when the user asks Siri to sign a PDF contract or form using a handwritten signature photo or transparent signature PNG (auto-removing paper background if needed).

Use `BurnSubtitlesToVideoIntent` when the user asks Siri to burn synchronized SRT/VTT subtitles directly into a video on GPU (auto-generating on-device speech subtitles first if no subtitle file is attached).

Use `CreateChecklistWithStudioIntent` when the user asks Siri to generate a printable A4 vector checklist PDF from any topic or by extracting action items from an attached recording, PDF, or note.

Use `CreateFlashcardsWithStudioIntent` when the user asks Siri to generate printable A4 cut-out Q&A study flashcards PDF from any topic or attached PDF, lecture recording, or note.

Use `ExtractVideoHighlightWithStudioIntent` when the user asks Siri to automatically locate the best visual moment in a video using Vision Image Aesthetics and export a trimmed highlight clip.

Use `CreateSocialCarouselWithStudioIntent` when the user asks Siri to turn any topic or attached PDF/article/recording into a set of 4:5 (1080×1350) Instagram/LinkedIn carousel slide PNGs.

Use `CreateCertificateWithStudioIntent` when the user asks Siri to generate a printable A4 landscape vector certificate or appreciation award PDF.

Use `CreateTimelineWithStudioIntent` when the user asks Siri to turn any topic or attached project PDF/recording/note into a crisp 1600×1000 visual roadmap/timeline infographic PNG.

Use `CreateComparisonMatrixWithStudioIntent` when the user asks Siri to compare 2–4 products, plans, or attached documents visually as a crisp 1600×1000 side-by-side comparison matrix PNG.

Use `CreateQuoteCardWithStudioIntent` when the user asks Siri to design a styled editorial quote card PNG (1:1, 4:5, or 9:16) from a quote or by extracting the standout sentence from an attached PDF, interview recording, or note.

Use `CreateMindMapWithStudioIntent` when the user asks Siri to visualize any topic or attached PDF/recording/note as a crisp 1600×1000 radial mind map diagram PNG.

Use `AnalyzeDataWithStudioIntent` when the user asks Siri to compute exact deterministic statistics (sum, mean, median, min, max, group-by aggregations) on a CSV, TSV, or JSON dataset and summarize insights (optionally rendering a chart PNG).

Use `RunStudioOnFileEntityIntent` when Siri Onscreen Awareness or Spotlight identifies an open or generated `StudioWorkspaceFileEntity` inside MyConverter Studio and the user asks to act on "this file".

Use `PickBestPhotosWithStudioIntent` when the user asks Siri to rank a batch of photos on-device using Apple Vision Image Aesthetics and Face Capture Quality and return the top N best shots.

Use `HighlightPDFKeywordsWithStudioIntent` when the user asks Siri to search a PDF document for specific keywords and add yellow highlight annotations across every matching page.

Use `FindSimilarPhotosWithStudioIntent` when the user asks Siri to cluster near-duplicate or burst photos using Vision FeaturePrint visual similarity and return the best keeper shot from each group.

Use `ClassifyAudioSoundsWithStudioIntent` when the user asks Siri to detect and timestamp sound events (speech, music, applause, laughter, instruments, nature, etc.) inside an audio or video file using Apple SoundAnalysis.

Use `DetectVideoScenesWithStudioIntent` when the user asks Siri to detect visual scene cuts or lecture slide transitions in a video using Vision FeaturePrint and export timestamped chapter keyframes.

Use `ExtractTableToCSVWithStudioIntent` when the user asks Siri to extract a table from a photo, screenshot, or scanned PDF using Vision spatial OCR directly into a downloadable `.csv` spreadsheet.

Use `TranscribeAudioToMIDIIntent` when the user asks Siri to transcribe a music recording, instrument riff, or vocal melody into an editable Standard MIDI score (`.mid`) via Accelerate vDSP FFT and chromagram key/chord analysis.

Use `RenderMIDIToAudioIntent` when the user asks Siri to synthesize a Standard MIDI (`.mid`) score into warm stereo felt-piano, electric Rhodes, or synth studio audio (`.m4a`).

Use `SeparateAudioStemsIntent` when the user asks Siri to split an audio track into phase-locked Vocals and Karaoke Instrumental stems (`.m4a`) on-device using Accelerate STFT Mid/Side spectral separation.

Use `RenderSpatial3DAudioIntent` when the user asks Siri to transform an audio track into immersive 3D Spatial 8D binaural or Concert Hall audio (`.m4a`) via Apple `AVAudioEnvironmentNode` HRTF offline rendering.

Use `CreateDepthParallaxVideoIntent` when the user asks Siri to animate a still photo into a 2.5D neural depth-parallax motion video (`.mp4`) via Vision subject lifting + Metal GPU, or to render a Vision-aligned Before/After liquid wipe reveal video from two photos.

Use `CreateFontSpecimenIntent` when the user asks Siri to inspect a `.ttf`/`.otf` typeface file with Apple CoreText and generate an interactive Liquid Glass Type Specimen with live playground, metrics, glyph map, and CSS/SwiftUI tokens (`.html`).

Use `SynthesizeResearchMatrixIntent` when the user asks Siri to cross-check multiple PDFs, documents, or scans on-device with Apple `NLEmbedding` and `FoundationModels` into a cited Research Matrix highlighting consensus and contradictions (`.html`).

Use `GenerateHapticPatternIntent` when the user asks Siri to convert an audio track or beat into an Apple CoreHaptics tactile vibration pattern (`.ahap`) via Accelerate vDSP spectral-flux onset detection.

Use `CreateDynamicWallpaperIntent` when the user asks Siri to build a native macOS Light/Dark appearance-switching dynamic wallpaper (`.heic`) from two photos or by synthesizing a twilight Dark variant from one photo.

Use `AnalyzeBodyPoseHUDIntent` when the user asks Siri to detect 19-joint human body pose and joint angles with Apple Vision onto a photo (`.png`) or video (`.mp4`).

Use `CreateSyncedLyricVideoIntent` when the user asks Siri to render an Apple Music-style Liquid Glass synced lyric video (`.mp4`) from audio and `.lrc`/`.srt`/`.vtt` lyrics (with automatic on-device speech transcription fallback).

Use `MasterOrStyleAudioIntent` when the user asks Siri to master audio to target LUFS (e.g. -14 LUFS) or transform it into Lo-Fi Vinyl, Slowed+Reverb, Nightcore, or Broadcast Radio (`.m4a`) via offline `AVAudioEngine` DSP.

Use `ExploreSQLiteDatabaseIntent` when the user asks Siri to inspect a `.sqlite`/`.db` database on-device into an interactive HTML Explorer, CSV table, or structured JSON.

Use `ExtractColorSwatchASEIntent` when the user asks Siri to extract an AI-named binary Adobe Swatch Exchange (`.ase`) color palette from an image.

Use `DevelopCameraRAWIntent` when the user asks Siri to develop a Camera RAW sensor photo (`.dng`, `.cr3`, `.nef`, `.arw`, `.raf`) via Apple Core Image `CIRAWFilter` into Display P3 with filmic presets or EV adjustment.

Use `CreateWalletPassIntent` when the user asks Siri to extract ticket, boarding pass, coupon, or calendar event details & barcodes with Vision + `FoundationModels` into an Apple Wallet `.pkpass` bundle (or inspect an existing `.pkpass`).

Use `TranscribeMusicXMLScoreIntent` when the user asks Siri to transcribe an audio melody or Standard MIDI `.mid` score into W3C MusicXML 4.0 digital sheet music (`.musicxml`) with automatic key signature estimation and optional transposition.

Use `BuildAnkiFlashcardDeckIntent` when the user asks Siri to synthesize active-recall Q&A flashcards from documents, PDFs, photos, CSV tables, or a study topic into a ready-to-import Anki `.apkg` SQLite deck.

Use `CreateLongExposurePhotoIntent` when the user asks Siri to align video frames or photo bursts with Vision image registration and blend them via Accelerate `vDSP` into a silky ND long exposure, glowing neon light trails, or a stroboscopic action chrono-sequence (`.png`).

Use `GenerateUnifiedDiffPatchIntent` when the user asks Siri to compare two text, code, or config files into a POSIX/Git unified diff patch (`.diff`).

Use `AuditPlistOrStringCatalogIntent` when the user asks Siri to decode/convert Apple Binary/XML `.plist` files (to JSON/XML/Binary) or audit Xcode `.xcstrings` localization catalogs for coverage, missing keys, and format-specifier mismatches.

Use `BuildOrConvertExcelXLSXIntent` when the user asks Siri to build a styled OpenXML Microsoft Excel (`.xlsx`) workbook from CSV, JSON, SQLite databases, scanned receipt images, or a natural-language topic — or export an existing `.xlsx` to CSV or JSON.

Use `BuildOrConvertWordDOCXIntent` when the user asks Siri to build a styled OpenXML Microsoft Word (`.docx`) document from Markdown, PDF, scanned images, or a topic — or convert an existing `.docx` to PDF or Markdown.

Use `StudioAES256VaultIntent` when the user asks Siri to seal one or more files on-device inside a zero-knowledge `CryptoKit` AES-256-GCM encrypted `.myvault` container (`PBKDF2-HMAC-SHA256`, 200,000 rounds), or unlock an existing `.myvault` with a passphrase.

Use `InvisibleImageProvenanceSealIntent` when the user asks Siri to embed or verify a visually lossless, SHA-256 hashed invisible LSB copyright provenance watermark inside a `.png` image.

Use `AuditX509CertificateIntent` when the user asks Siri to audit an SSL/TLS X.509 certificate (`.pem`, `.cer`, `.crt`, `.der`) via Apple `Security` for expiry countdown, SAN DNS entries, key size, and SHA-256 fingerprint, or convert PEM ↔ DER.

Use `JupyterNotebookLabIntent` when the user asks Siri to extract code cells from a Jupyter Notebook (`.ipynb`) to `.py`/`.md`/`.pdf`, or generate a tailored Python 3 EDA `.ipynb` straight from a `.csv` dataset.

Use `ProcessEmailEMLIntent` when the user asks Siri to decode an RFC 5322 `.eml` email, verify SPF/DKIM/DMARC headers, extract all downloadable attachments, archive as PDF, or draft an AI reply.

Use `ForensicAudioSpectrogramIntent` when the user asks Siri to run an Accelerate `vDSP` FFT spectrogram on audio/video, detect lossy brickwall cutoffs (fake lossless/FLAC check), measure peak/crest/clipping, and render a high-DPI `.png`.

Use `PublishComicCBZIntent` when the user asks Siri to compile images or PDF pages into a numerically sorted `.cbz` comic or RTL manga archive with `ComicInfo.xml` metadata.

Use `GenerateMermaidDiagramIntent` when the user asks Siri to synthesize an offline-renderable Mermaid flowchart, sequence, or state diagram (`.mmd`) from source code, documents, or a topic.

Use `TranscodeStructuredConfigIntent` when the user asks Siri to convert configuration files offline between YAML (`.yaml`), TOML (`.toml`), and JSON (`.json`).

Use `BuildOrConvertPowerPointPPTXIntent` when the user asks Siri to build a styled 16:9 OpenXML PowerPoint presentation (`.pptx`) with adaptive themes, embedded images, and AI speaker notes — or export an existing `.pptx` to PDF or Markdown.

Use `GenerateOrConvertChordProIntent` when the user asks Siri to detect chords from audio via Accelerate `vDSP` or harmonize lyrics into a playable ChordPro (`.cho`) guitar lead sheet, transpose keys, or render a printable PDF songbook with vector fretboard diagrams.

Use `BuildOrConvertMindMapOPMLIntent` when the user asks Siri to synthesize an OPML 2.0 hierarchical mind map (`.opml`, compatible with MindNode & XMind) from documents or a topic, or export `.opml` to Markdown or Mermaid.

Use `ExtractOrFormatBibliographyIntent` when the user asks Siri to extract academic references from research paper PDFs, screenshots, or text into deduplicated BibTeX (`.bib`) or RIS (`.ris`), and format APA, MLA, IEEE, or Chicago citations.

Use `AuditOrSanitizeHARTraceIntent` when the user asks Siri to audit an HTTP Archive (`.har`) waterfall trace, redact sensitive cookies/auth headers/API tokens offline into a safe-to-share `.har`, or export safe cURL replay scripts.

Use `InspectOrConvertICCProfileIntent` when the user asks Siri to extract embedded ICC color profiles (`.icc`), plot CIE 1931 gamut coverage vs sRGB & Display P3, generate Apple ColorSync reference profiles, or convert image color spaces.

Use `GenerateOrConvertLaTeXIntent` when the user asks Siri to compile clean LaTeX (`.tex`) scientific and math documents from OCR photos, PDFs, Markdown, or a topic, or typeset `.tex` offline to PDF or Markdown.

Use `BuildOrParseRSSFeedIntent` when the user asks Siri to build an Apple Podcasts–ready RSS 2.0 feed (`.rss`) from media episodes with exact `AVFoundation` durations, or convert `.rss`/`.atom` feeds to Markdown digests, OPML, or JSON Feed 1.1.

Use `SculptImageTo3DSTLIntent` when the user asks Siri to sculpt a photo into a watertight binary `.stl` 3D-printable relief or inverted lithophane mesh with solid baseplate and optional Vision foreground subject isolation.

## Capabilities Routed Automatically by Studio
- **100% On-Device OS 27 `DynamicProfile` Architecture (22 Domains, 29 Tools, Zero Cloud / Zero PCC)**: Studio runs exclusively on Apple Silicon via `SystemLanguageModel.default` with zero `PrivateCloudComputeModel`, zero keyword-hardcoded routing, and zero 1st-stage rule-based domain filtering. A 3-state `FoundationModels.LanguageModelSession.DynamicProfile` starts ultra-lean with 3 Tier-1 meta/control tools (`activateMediaToolkit`, `manageWorkspaceFiles`, `askUserClarification`) and exposes all 22 live Tier-2 domains (26 domain tools including `mediaTranscode` and `mediaInspect`, covering all 393 `StudioResolvedAction` capabilities) unconditionally. Context menus adapt automatically to both 8,192-token (full untruncated descriptions + `[ops/params]`) and 4,096-token (automatic 3-step live description compression with zero dropped tools) on-device windows, with `.historyTransform` preserving `Verified outputs:` across multi-step chaining. For long PDFs, lecture recordings, or large documents exceeding a single window, `processDocuments(operation: "analyzeLongText")` runs on-device `NaturalLanguage` + `FoundationModels` Map-Reduce chunking (`StudioMapReduceIntelligence`) and streams the synthesized answer token-by-token.
- **Apple Silicon Video Restoration, Matting, Privacy, LUT Grading, Spatial Video & Pro Delivery (`videoEnhance`, `videoEdit`, `inspectOrCompareMedia`)**: Hardware-accelerated macOS/iOS 26–27 `VideoToolbox` `VTFrameProcessor` (`VTLowLatencySuperResolutionScalerConfiguration` 2×/4× super-resolution, `VTLowLatencyFrameInterpolationConfiguration` 60/120fps & smooth optical-flow slow-motion, `VTTemporalNoiseFilterConfiguration` temporal denoising, `VTMotionBlurConfiguration` optical-flow motion blur), Metal `CIExposureAdjust` + `CITemperatureAndTint` + `CIColorControls` video color correction (`colorCorrect`), FFmpeg `lenscorrection` fisheye/action-cam barrel distortion correction (`correctLensDistortion`), Metal `CIToneMapHeadroom` HDR-to-Rec.709 SDR tone mapping (`toneMapHDRToSDR`), hardware NLE editing proxy generation (`generateEditProxy`: VideoToolbox ProRes 422 Proxy / LT `.mov` or fast-seek 720p H.264 `.mp4`), LED/timelapse anti-flicker & debanding (`deflicker`), broadcast-grade `bwdif` progressive deinterlacing (`deinterlace`), two-pass Apple `Vision` (`VNTranslationalImageRegistrationRequest`) + Metal CoreImage video stabilization, global flicker-free CoreImage Metal video auto-enhancement, Metal analog film grain & vignette (`applyFilmGrainVignette`: 35mm/16mm/noir/warm), Metal animated top/bottom progress bars (`addProgressBar`), Metal cinematic anamorphic letterbox bars (`addLetterboxBars`: 2.39:1/2.35:1/2.00:1/1.85:1), Metal social & broadcast safe-zone QC overlays (`addSafeZoneGuide`: Reels/TikTok/YouTube Shorts/Broadcast), Accelerate `vDSP` FFT 24-band real-time audio spectrum visualizer burned onto video (`addAudioSpectrumOverlay`), Vision scene-cut auto-splitting into individual MP4 clips (`splitByScenes`), `AVMutableComposition` time-window speed ramping (`speedRamp`), lossless FFmpeg `-itsoffset` A/V lip-sync offset correction (`fixAVSyncOffset`), per-frame Apple `Vision` (`VNDetectFaceRectanglesRequest`) video face mosaic/blur privacy anonymization, per-frame `VNRecognizeTextRequest` video PII/license-plate/keyword redaction (`redactText`), `VNGeneratePersonSegmentationRequest` portrait video bokeh background blur, solid-color/image video background replacement, true alpha-channel transparent-background `.mov` export (`AVVideoCodecType.hevcWithAlpha` / `.proRes4444`), Metal `CIColorCubeWithColorSpace` green/blue/custom-hex chroma-key with spill suppression (`chromaKey`), two-pass `Vision` face/saliency subject-tracking smart video reframing (`9:16`, `1:1`, `4:5`, `16:9`), Metal `CIColorCubeWithColorSpace` 3D `.cube` LUT / film preset video color grading (`colorGradeLUT`), Apple Spatial Video MV-HEVC stereoscopic conversion (`convertSpatialVideo`: SBS, Top-Bottom, 2D Left/Right Eye, Red-Cyan Anaglyph), native `CoreText` broadcast lower-third chyron overlays (`burnLowerThird`) & SMPTE timecode/reel-label burn-in (`burnTimecode`), Metal 1080p30 Ken Burns pan & zoom photo-to-video (`kenBurnsVideo`), `AVFoundation` highlight preview loop generation (`createPreviewLoop`), Metal freeze-frame timestamp highlight (`freezeFrame`), high-speed 4×–60× timelapse/hyperlapse creation (`createTimelapse`), smooth `xfade` + `acrossfade` video montage merging (`crossfadeMerge`), synchronized 2–4 video multi-cam Grid Wall (`videoGridWall`), hardware adaptive-bitrate HLS streaming packaging (`packageHLSStream`: `master.m3u8` + multi-rendition `.ts` ZIP), lossless MP4/MOV chapter marker authoring (`embedVideoChapters`: custom timestamps or Vision auto-scene chapters), `AVAssetReader` compressed packet Bitrate & Keyframe (GOP) QC profile chart (`analyzeBitrateProfile`), Broadcast QC Color Scopes (`generateColorScopes`: Reference + Luma Waveform + RGB Parade + CbCr Vectorscope), Broadcast QC Blackout & Freeze-Frame Detection (`detectBlackAndFreezeFrames`), and EBU R128 Loudness & True-Peak QC reports (`measureLoudnessLUFS` with YouTube/Spotify/Apple Podcasts/Broadcast targets).
- **Apple ImageIO Computational Photography, HDR/Focus Fusion, Color Transfer, Accessibility QA, Panorama, Sprite Sheets & Lossless Metadata (`proColorAndRAW`, `mediaCompose`, `imageEdit`, `visionMedia`, `inspectOrCompareMedia`)**: Native `ImageIO` (`CGImageSourceCopyAuxiliaryDataInfoAtIndex`) inspection & PNG extraction of embedded iPhone Depth Maps, Disparity Maps, Portrait Effects Mattes, Semantic Hair/Skin/Sky/Teeth/Glasses Mattes, and Apple/ISO 21496-1 HDR Gain Maps (`extractAuxiliaryMaps`), OS 26/27 HDR Gain Map ↔ SDR Display P3/sRGB still conversion (`convertHDRGainMap`), Vision-aligned Mertens bracketed HDR Exposure Fusion (`mergeExposureHDR`), Vision-aligned Macro/Product Focus Stacking (`mergeFocusStack`), Accelerate `vDSP` Reinhard reference photo color style transfer (`matchColorStyle`), Accelerate `vDSP` Gray-World illuminant auto white balance & color-cast neutralization (`autoWhiteBalance`), Metal `CIHighlightShadowAdjust` + `CIToneCurve` dynamic-range shadow/highlight recovery (`recoverShadowsHighlights`), Metal 3D `CIColorCubeWithColorSpace` selective HSV color hue replacement (`replaceColorHue`), Accelerate `vImage` RGB/Luminance histogram PNG & clipping QC report (`analyzeImageHistogramQC`), Metal atmospheric dehaze & local micro-contrast clarity (`dehazeAndClarity`), Viénot/Brettel color-vision deficiency accessibility simulation (`simulateColorBlindness`: protanopia/deuteranopia/tritanopia/achromatopsia/2×2 quad comparison), Apple `Vision` attention-based saliency heatmap & Rule-of-Thirds focal overlay (`analyzeSaliencyHeatmap`), Accelerate `vDSP` 2-image pixel diff heatmap & PSNR/MAE QA report (`compareImageDiffHeatmap`), Metal half-tile seamless tileable texture synthesis (`makeSeamlessTexture`), Apple `Vision` multi-face square portrait/headshot avatar extraction (`extractFacePortraits`), Vision-aligned & Metal-feathered Panorama Stitching (`stitchPanorama`), transparent RGBA Sprite Sheet PNG + JSON frame atlas packing (`createSpriteSheet`), 100% lossless EXIF/IPTC/GPS metadata stamping via `CGImageDestinationCopyImageSource` (`editPhotoMetadata`), native 24-bit full-color + alpha Animated WebP, APNG & HEICS still-sequence creation (`createAnimatedWebP`, `createAnimatedAPNG`, `createAnimatedHEICS`), lossless multi-page LZW TIFF archiving (`createMultiPageTIFF`), and multi-resolution Windows/Web `favicon.ico` binary export (`createFaviconICO`).
- **Pro Audio Restoration, Dynamics, Noise Gate, De-Esser, Mains Hum Notch, Vocal FX, BPM/Key Analysis, Seamless Loops, Stereo Phase QC, Stereo Imaging, 5-Band EQ, Delay/Echo, Silence Splitting, Pitch Transposition, Studio Reverb, Reverse & Dynamic Sidechain Ducking (`videoEdit`, `audioEdit`, `proAudioDSP`, `inspectOrCompareMedia`)**: FFmpeg `sidechaincompress` audio mixing (`autoDuckBGM`), broadcast/podcast dynamics compressor & brickwall peak limiter (`compressAndLimit`), Accelerate `vDSP` RMS envelope-follower audio noise gate (`applyNoiseGate`), Accelerate `vDSP` split-band vocal sibilance de-esser (`deEssAudio`), offline `AVAudioUnitEQ` 50Hz/60Hz AC mains hum + 2nd–5th harmonic narrow notch filter (`removeMainsHum`), offline `AVAudioEngine` creative vocal FX chain (`applyVocalEffect`: telephone/megaphone/radio/deepVoice/chipmunk/robot), Accelerate `vDSP` onset-envelope autocorrelation BPM tempo & FFT chromagram Krumhansl-Schmuckler musical key analysis (`analyzeAudioBPMAndKey`), Accelerate `vDSP` equal-power cosine crossfade seamless audio loop generator (`createSeamlessLoop`), Accelerate `vDSP` stereo phase correlation, L/R balance, DC offset & clipping QC meter PNG (`analyzeAudioPhaseQC`), Accelerate `vDSP` Mid/Side stereo imaging & channel processor (`stereoProcessor`: widen/mono/swapLR/leftOnly/rightOnly/karaokeCenterCancel), FFT spectral audio noise/hum/click cleanup (`denoiseAudio`), FFmpeg `silencedetect` automatic multi-track splitting (`splitBySilence`), audio reverse playback (`reverseAudio`), pure Apple native offline `AVAudioEngine` + 5-band `AVAudioUnitEQ` parametric equalizer (`applyAudioEQ`: vocalPresence/bassBoost/radioWarmth/brightAir/deEss/lowCut), offline `AVAudioUnitDelay` echo/slapback/dub/space delay (`applyDelayEcho`), `AVAudioUnitTimePitch` time-preserving pitch shift / key transpose (`pitchShiftAudio`, `-12` to `+12` semitones), and offline `AVAudioUnitReverb` room/hall/cathedral/plate acoustics (`applyReverb`).
- **Expanded Tier-2 Labs & File Extensions (`mediaAILab`, `designAndMotionLab`, `devAndDataLab`, `knowledgeAndResearchLab`, `templatesAndUtilities`)**:
  - `mediaAILab` (`mediaAILab`): ShazamKit audio recognition, speaker diarization, live speech/lyric telemetry, Vision multi-object/hand-pose/barcode/document-layout inspection, camera EXIF/HDR/depth forensics, and AI photo/video curation.
  - `designAndMotionLab` (`designAndMotionLab`): Lottie JSON motion inspection & preview, Excalidraw/SVG vector canvas & icon engineering, DXF/G-code CAD & CNC path labs, MaterialX (`.mtlx`) / Metal shader inspection, generative palette/typography/CSS/SwiftUI design-token studios, and interactive HTML micro-app generation.
  - `devAndDataLab` (`devAndDataLab`): TabularData / SQLite / JSON / CSV / YAML / TOML / `.http`/`.rest` / `.proto` / `.graphql` / `.ipynb` / `.plist` / `.xcstrings` / `.pem`/`.cer`/`.crt`/`.der` X.509 certificate audits, JavaScriptCore expression/script sandboxes, regex & unified diff patch studios, and HAR network trace sanitization.
  - `knowledgeAndResearchLab` (`knowledgeAndResearchLab`): Multi-document `NLEmbedding` Research Matrix synthesis, interactive knowledge graphs, BibTeX/RIS bibliography & LaTeX compilation, OPML mind maps, Anki `.apkg` decks, ChordPro `.cho` lead sheets, RSS/Atom podcast feeds, and Apple Wallet `.pkpass` inspection/creation.
  - `templatesAndUtilities` (`chartsAndCards`, `pdfTemplates`): High-resolution bar/donut/line data charts, editorial quote/poster/social carousel cards, radial mind maps, timeline roadmaps, comparison matrices, Wi-Fi/multi-QR cards, and vector A4 PDF templates (invoices, resumes, certificates, checklists, weekly planners, note sheets, cut-out flashcards, 16:9 slide decks).
- **Siri Onscreen Awareness, Interactive Snippets, Spotlight Indexing, Voice Commands & Image Playground**: Studio exposes open and generated files as `StudioWorkspaceFileEntity` (`IndexedEntity`, `Transferable`, `NSUserActivity.appEntityIdentifier`), returns interactive `StudioResultSnippetIntent` cards with one-tap Open Studio and Reveal in Finder actions, indexes pinned `StudioRecipeEntity` workflows in CoreSpotlight, and integrates live on-device Speech voice commands, Apple Intelligence prompt enhancement, Image Playground, and Writing Tools directly in the Studio workspace.
- **Universal Sandboxed FFmpeg Pipeline (`runCustomFFmpeg`)**: For advanced or custom media tasks outside dedicated native presets (exact FPS, target bitrate, custom resolution/scaling, sample rate, mono/stereo channels, custom `-vf`/`-af` filtergraphs, VP9/ProRes/Opus/FLAC transcoding), Studio executes an LGPL-compliant sandboxed FFmpeg pipeline with up to 2 automatic Codex-style self-healing error-recovery retries.
- **Multi-Step Chaining**: Automatically chains 2–3+ operations (e.g., extract AI highlight clip → reframe 9:16 vertical → burn synchronized subtitles; transcribe video → generate or translate SRT → burn synchronized subtitles onto video on GPU; distill PDF/recording → 4:5 social carousel PNG slides, editorial quote card PNG, 1600×1000 radial mind map PNG, visual timeline roadmap PNG, or side-by-side comparison matrix PNG; transcribe meeting recording → extract action items → printable checklist PDF; lecture PDF/audio → printable cut-out study flashcards PDF; career notes/voice memo → styled vector resume/profile PDF; remove background → solid ID-blue → 4×6 6-up ID photo sheet; extract handwritten signature PNG → stamp signature onto PDF contract; auto-scan & perspective-deskew receipt → Vision OCR → export expense CSV or invoice PDF; OCR poster/ticket → create Apple Calendar `.ics` invite; OCR business card → create Apple Contacts `.vcf` or printable QR business card PNG; redact sensitive PII text → combine into PDF; transcribe speech → meeting notes / study guide / 16:9 slide deck / translate → export paginated PDF or HTML report; read CSV → visualize as bar, donut/pie, or trend line chart PNG; summarize PDF → synthesize spoken M4A voiceover; batch rename files → bundle as ZIP).
- **Document, Speech & Template Intelligence (`pdfTools`, `documentAndText`, `speechAndSubtitles`, `templatesAndUtilities`)**: Inspect PDF structure & table of contents (`editPDF`), extract PDF text (with Vision OCR fallback), OCR screenshots, classify image scenes with Vision, transcribe speech, synthesize offline M4A voiceover narration (`speechAndSubtitles`), design 16:9 widescreen presentation slide deck PDFs, printable checklists, weekly planners, Q&A study flashcards, invoices, resumes, certificates, timeline infographics, and comparison matrices (`pdfTemplates`), generate 4:5 social carousel PNG sets, editorial quote cards, radial mind maps, bar/pie/line charts, Apple Calendar `.ics` invites, Apple Contacts `.vcf` vCards, and Apple Wallet `.pkpass` passes (`chartsAndCards`), read, diff, analyze CSV/JSON stats, convert JSON/YAML/TOML/CSV/XML/Plist/DOCX/XLSX/PPTX/EPUB, summarize long documents on-device, and save downloadable `.md`/`.txt`/`.pdf`/`.html`/`.srt`/`.json`/`.csv` files (`processDocuments`).
- **Creative & Privacy Media Tools**: Vision document perspective scanner & auto-deskew (`scanDocument`), Vision sensitive text/PII redaction (`redactText`: emails, phone numbers, IDs, or custom keywords), Vision portrait bokeh background blur (`blurBackground`), Vision AI video highlight clip extraction (`extractHighlightClip`), handwritten paper signature/sketch transparent PNG extraction (`extractSignature`), photo-to-sketch / coloring-book line-art PNG conversion (`coloringPage`), editorial duotone artwork grading (`duotone`: sunset/ocean/emerald/midnight/rose), retro 8-bit pixel art conversion (`pixelArt`), 35mm vintage analog film look (`vintageFilm`: warm transfer + vignette + film grain), pop-art comic-book illustration filter (`comicArt`), tilt-shift miniature depth-of-field blur (`tiltShift`), die-cut white-bordered messaging stickers (`createSticker`), printable 4×6 6-up ID/passport photo sheets (`idPhotoSheet`), YouTube/Reels bold-titled cover thumbnails (`createTitleThumbnail`), uniform gallery mat border frames (`addBorderFrame`), photo & video PNG brand logo corner watermarking (`overlayLogo`), full-canvas diagonal tiled proof watermarks (`tiledWatermark`), fine-grained image color grading (`adjustColor`: brightness/contrast/saturation), face mosaic/blur, solid-color background replacement (white/ID-blue/custom HEX), circular transparent profile avatars, rounded-corner transparent PNGs, Polaroid gallery print frames with captions, app icon / favicon multi-size ZIP generator, Instagram carousel & 3×3 grid image slicing (`splitGrid`), presentation screenshot mockup framing, before/after side-by-side image & 2-video split-screen/PiP comparison, vertical & horizontal panorama image stitching, image-sequence animated GIFs, multi-up 2×2/3×3 photo contact-sheet PDFs, gradient typography poster/cover cards & faded 1080p MP4 intro title videos, dominant HEX color palette extraction, GPU video color filters (mono/vivid/warm/sepia/autoEnhance/blur/sharpen), GPU video horizontal flip/mirror (`flipHorizontal`), GPU synchronized SRT/VTT hardcoded subtitle burning (`burnSubtitles`), reverse video playback (`reverseVideo`) & forward-and-reverse Boomerang loop videos (`createBoomerang`), cinematic GPU video+audio fade-in/fade-out, 9:16/1:1/4:5 GPU video reframing & borderless aspect-fill center cropping (`cropAspectRatio`), GPU video text overlay/watermark, lossless equal-part video & audio splitting (2–6 clips), seamless video & audio looping (2x–10x), background music mixing (keeping original video audio), true peak audio loudness normalization (`normalizeLoudness`), smart audio leading/trailing silence trimming (`trimSilence`), DJ-style crossfade audio merging (`crossfadeMergeAudio`), audio playback speed adjustment (0.5x–2.0x), iPhone `.m4r` ringtone creation, video storyboards, photo collages, 1080p slideshows, audio waveform PNGs & videos, audio volume/fade mixing, PDF cover page prepending (`prependCoverPage`), PDF signature stamping (`signPDF`), PDF custom header & footer stamping (`addHeaderFooter`), PDF 2-up landscape handout printing (`twoUpHandout`), PDF Dark Mode conversion (`darkModePDF`), PDF privacy metadata scrubbing (`stripPDFMetadata`), PDF AES-256 password encryption & decryption, PDF page-range image rendering/numbering/extraction/splitting/reversing/rotating/watermarking, SHA-256 checksum verification, batch smart file renaming, QR, printable Wi-Fi guest QR cards (`wifiCard`), printable multi-QR link-in-bio cards (`multiQRCard`) & barcode (Code 128 / PDF417 / Aztec) scanning & generation, and ZIP archiving, zero-extraction inspection (`inspectZIP`) & extraction.
