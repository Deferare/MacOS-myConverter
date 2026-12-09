import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreSpotlight
import Foundation
import ImageIO
import NaturalLanguage
import Observation
import UniformTypeIdentifiers


// MARK: - Studio Action Catalog & Deterministic Fallback Router

nonisolated enum StudioResolvedAction: Sendable {
    case removeBackground(cropToSubject: Bool)
    case extractTextOCR(timestampSeconds: Double?)
    case pickBestThumbnail(format: ThumbnailImageFormatChoice)
    case extractMultipleFrames(count: Int, format: ThumbnailImageFormatChoice)
    case smartCrop(aspectRatio: SmartCropAspectRatioChoice, format: ThumbnailImageFormatChoice)
    case trimVideo(startSeconds: Double, endSeconds: Double)
    case changeVideoSpeed(speed: VideoPlaybackSpeedChoice)
    case mergeVideoClips
    case muteVideo
    case muxVideoAndAudio
    case applyImageFilter(style: StudioImageFilterStyle)
    case rotateOrFlipImages(degrees: Int, flipHorizontal: Bool)
    case resizeImages(resolution: MediaResolutionChoice, format: ImageOutputFormatChoice, quality: ImageQualityChoice)
    case applyPreset(preset: ConversionUseCasePreset)
    case transcribeSpeech(languageCode: String?)
    case generateSubtitlesSRT(languageCode: String?)
    case combineImagesToPDF(documentName: String?)
    case renderPDFToImages(format: ThumbnailImageFormatChoice, startPage: Int? = nil, endPage: Int? = nil)
    case mergePDFs
    case extractPDFText(startPage: Int? = nil, endPage: Int? = nil)
    case compressPDF
    case createImageCollage(format: ThumbnailImageFormatChoice)
    case watermarkImages(text: String)
    case createSlideshowVideo(secondsPerPhoto: Double)
    case mergeAudioClips
    case trimAudio(startSeconds: Double, endSeconds: Double)
    case rotateVideo(degrees: Int)
    case extractPDFPages(startPage: Int?, endPage: Int?, splitIndividually: Bool)
    case createZIPArchive(archiveName: String?)
    case padImagesToAspectRatio(aspectRatio: String, backgroundStyle: String)
    case adjustAudioVolume(volumeMultiplier: Float, fadeInSeconds: Double, fadeOutSeconds: Double)
    case blurFacesInImages(mosaic: Bool)
    case scanBarcodes
    case generateQRCode(content: String)
    case createVideoStoryboard(frameCount: Int, format: ThumbnailImageFormatChoice)
    case captureVideoFrameAt(timestampSeconds: Double, format: ThumbnailImageFormatChoice)
    case modifyPDFPages(reverseOrder: Bool, removePageNumber: Int?)
    case readTextDocument(searchQuery: String? = nil, startLine: Int? = nil, lineCount: Int? = nil)
    case extractColorPalette(colorCount: Int)
    case reframeVideo(aspectRatio: String, backgroundStyle: String)
    case watermarkPDF(text: String)
    case createWaveformVideo(title: String?)
    case mixBackgroundMusic(musicVolume: Float)
    case replaceImageBackgroundColor(hexColor: String)
    case rotatePDFPages(degrees: Int)
    case createSideBySideComparison(format: ThumbnailImageFormatChoice)
    case createGradientPoster(title: String, subtitle: String?, aspectRatio: String, theme: String)
    case loopVideo(repeatCount: Int)
    case classifyImages
    case createAppIconSet
    case addVideoTextOverlay(text: String, position: String)
    case stitchImagesVertically(format: ThumbnailImageFormatChoice)
    case encryptPDF(password: String)
    case createRingtoneM4R(startSeconds: Double, durationSeconds: Double)
    case createScreenshotMockup(theme: String)
    case batchRenameFiles(prefix: String?, suffix: String?, startNumber: Int, lowercaseSlug: Bool)
    case decryptPDF(password: String)
    case splitVideoIntoEqualClips(segmentCount: Int)
    case createImageContactSheetPDF(columns: Int)
    case synthesizeSpeechAudio(text: String, languageCode: String?)
    case computeFileChecksums
    case inspectPhotoEXIF
    case inspectStreams
    case compareVideoQualitySSIM
    case autoCropBlackBars
    case losslessSegmentSplit(segmentSeconds: Int)
    case createPrivacySafeImages(mosaicFaces: Bool)
    case proAutoEnhanceImages
    case enhanceVoiceClarity
    case trimImageMargins
    case analyzePhotoQuality
    case separateImageSubjects
    case analyzeAudioSpectrum
    case convertDocumentToMarkdown
    case translateFileWithAppleTranslation(targetLanguage: String, bilingualSubtitles: Bool)
    case generateImagePlaygroundArt(concept: String, style: String)
    case tagContentWithAppleIntelligence
    case extractStructuredDocumentJSON
    case generateMediaChaptersAndBrief
    case applyStudioPortraitBackdrop(style: String)
    case compareDocumentsWithAI
    case applySelectiveColorPop
    case auditDocumentRisksAndActions
    case generateSocialCropPack
    case draftShareMessage(toneHint: String?)
    case enhanceCleanDocumentScan(monochrome: Bool)
    case extractCalendarEventFromContent
    case generateSmartVideoThumbnailPack(count: Int)
    case generateInteractiveStudySheetHTML
    case applyCinematicDepthFocus(blurRadius: Double)
    case generateDepthCoverPoster(headline: String?, subtitle: String?)
    case generateInteractiveBriefingHTML
    case generateProductStudioPackshot(style: String)
    case extractExpenseLedgerCSV
    case createAudiogramQuoteVideo
    case generateInteractiveDataDashboardHTML
    case generateTravelPhotoJournalHTML
    case generateBrandColorSystemHTML
    case generateInteractivePodcastShowNotesHTML
    case generateInteractiveVideoStoryboardHTML
    case generateUIDesignAuditHTML
    case extractSoundEventHighlightClip(targetSoundHint: String?)
    case generateSpatialParallaxCardHTML
    case generateInteractiveKnowledgeGraphHTML
    case generateSpokenAudioBriefing
    case generateSpatial3DUSDZ
    case generateTwoHostAIPodcast
    case generateGeospatialRouteGPX
    case generateCodeArchitectureBlueprintHTML
    case vectorizeImageToSVG(colorLayers: Int)
    case publishEBookEPUB
    case extractCinematicLUT
    case applyColorLUT(intensity: Double)
    case createBeatSyncedVisualizerVideo
    case generateInteractiveKanbanHTML
    case transcribeAudioToMIDI
    case renderMIDIToAudio(timbre: String)
    case separateAudioStems(mode: String)
    case renderSpatial3DAudio(preset: String)
    case createDepthParallaxVideo(motionStyle: String)
    case generateFontSpecimenStudio
    case synthesizeMultiDocumentResearchMatrix
    case generateHapticPatternAHAP(preset: String)
    case createDynamicAppearanceWallpaperHEIC
    case analyzeBodyPoseBiomechanics(style: String)
    case createSyncedLyricVideo(aspect: String)
    case convertToLRCLyrics
    case masterOrStyleAudio(preset: String, targetLUFS: Double)
    case exportSQLiteStudioReport(format: String, tableFilter: String?)
    case extractColorSwatchASE(swatchCount: Int)
    case developCameraRAW(preset: String, exposureEV: Double, outputFormat: String)
    case createWalletPassPKPass(styleHint: String?, titleHint: String?, promptContext: String?)
    case generateMusicXMLScore(titleHint: String?, transposeSemitones: Int)
    case generateAnkiFlashcardDeck(deckTitle: String?, cardCount: Int, promptTopic: String?)
    case createComputationalLongExposure(mode: String, frameCount: Int, stabilize: Bool)
    case generateUnifiedDiffPatch(contextLines: Int)
    case convertOrAuditPlistOrCatalog(targetFormat: String)
    case createOrConvertExcelXLSX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case createOrConvertWordDOCX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case encryptOrDecryptVault(mode: String, passphrase: String?, hint: String?)
    case applyOrInspectInvisibleImageSeal(mode: String, message: String?, author: String?)
    case inspectOrConvertCertificate(targetFormat: String)
    case processOrCreateJupyterNotebook(targetFormat: String, promptTopic: String?)
    case processEmailEML(mode: String)
    case analyzeAudioSpectrogram(colorMap: String, scale: String)
    case createOrInspectComicCBZ(titleHint: String?, isMangaRTL: Bool)
    case createOrInspectMermaidDiagram(diagramType: String, promptTopic: String?)
    case convertStructuredConfig(targetFormat: String)
    case createOrConvertPresentationPPTX(targetFormat: String, theme: String, slideCount: Int, titleHint: String?, promptTopic: String?)
    case generateOrConvertChordPro(targetFormat: String, transposeSemitones: Int, titleHint: String?, promptTopic: String?)
    case createOrConvertMindMapOPML(targetFormat: String, titleHint: String?, promptTopic: String?)
    case extractOrConvertBibliography(targetFormat: String, citationStyle: String, promptTopic: String?)
    case auditOrSanitizeHARTrace(mode: String)
    case inspectOrConvertICCProfile(mode: String, targetProfileName: String)
    case generateOrConvertLaTeX(targetFormat: String, titleHint: String?, promptTopic: String?)
    case buildOrParseRSSFeed(targetFormat: String, titleHint: String?, authorHint: String?, promptTopic: String?)
    case sculptImageTo3DSTL(mode: String, widthMM: Double, maxDepthMM: Double, isolateSubject: Bool)
    case createOrEnhanceSubtitles(mode: String, targetFormat: String, targetLanguage: String?, shiftSeconds: Double, promptTopic: String?)
    case createOrConvertExcalidrawDiagram(targetFormat: String, promptTopic: String?)
    case createOrInspectConfigSpec(mode: String, targetFormat: String, promptTopic: String?)
    case analyzeOrGenerateGCode(promptTopic: String?)
    case extractOrGenerateDesignTokens(targetFormat: String, promptTopic: String?)
    case createOrCustomizeLottieAnimation(preset: String?, fps: Int, primaryHex: String?, promptTopic: String?)
    case synthesizeOrInspectMaterialX(finishHint: String?, promptTopic: String?)
    case createOrInspectDXFBlueprint(targetFormat: String, promptTopic: String?)
    case generateOrInspectGraphQLSchema(promptTopic: String?)
    case generateOrInspectMetalShader(styleHint: String?, promptTopic: String?)
    case createOrInspectMeshGradient(moodHint: String?, promptTopic: String?)
    case createOrInspectHTTPCollection(promptTopic: String?)
    case createOrInspectRegexLab(promptTopic: String?)
    case createOrInspectCronSchedule(promptTopic: String?)
    case createOrInspectProtobufSchema(promptTopic: String?)
    case createOrInspectParallaxCard(promptTopic: String?)
    case createOrInspectReceiptLedger(promptTopic: String?)
    case createOrInspectBeatGrid(promptTopic: String?)
    case createOrInspectSQLSchema(promptTopic: String?)
    case createOrInspectContrastLab(promptTopic: String?)
    case createOrInspectSoundscape(promptTopic: String?)
    case createOrInspectAppIconKit(promptTopic: String?)
    case createOrInspectTimeline(promptTopic: String?)
    case createOrInspectClauseXRay(promptTopic: String?)
    case createOrInspectKineticPoster(promptTopic: String?)
    case createOrInspectPhotoCoach(promptTopic: String?)
    case createOrInspectVocalIQ(promptTopic: String?)
    case createOrInspectStyleLab(promptTopic: String?)
    case createOrInspectDecisionMatrix(promptTopic: String?)
    case createOrInspectActionHub(promptTopic: String?)
    case createOrInspectBestShot(promptTopic: String?)
    case createOrInspectSoundRadar(promptTopic: String?)
    case createOrInspectPrivacyShield(promptTopic: String?)
    case createOrInspectPaceDirector(promptTopic: String?)
    case createOrInspectSemanticAtlas(promptTopic: String?)
    case createOrInspectCodeForge(promptTopic: String?)
    case createOrInspectDataScope(promptTopic: String?)
    case createOrInspectFaceCast(promptTopic: String?)
    case createOrInspectVideoHighlights(promptTopic: String?)
    case createOrInspectAudioID(promptTopic: String?)
    case createOrInspectTableForge(promptTopic: String?)
    case createOrInspectSpeechDiarize(promptTopic: String?)
    case createOrInspectRelightStudio(promptTopic: String?)
    case createOrInspectExifForensics(promptTopic: String?)
    case createOrInspectSpatialSoundstage(promptTopic: String?)
    case createOrInspectMathLab(promptTopic: String?)
    case createOrInspectSmartChapters(promptTopic: String?)
    case createOrInspectHarmonyLab(promptTopic: String?)
    case createOrInspectFileXRay(promptTopic: String?)
    case smartAutoRenameFiles
    case addPDFPageNumbers
    case generateDataChart(title: String, labels: [String], values: [Double], horizontal: Bool)
    case createCircularAvatar(size: Int)
    case analyzeStructuredData(groupByColumn: String?, valueColumn: String?)
    case replaceTextInDocument(find: String, replaceWith: String, caseSensitive: Bool)
    case createPolaroidFrame(caption: String?)
    case convertImageToBase64DataURI
    case changeAudioSpeed(speedMultiplier: Double)
    case applyImageRoundedCorners(cornerRadiusPercent: Double)
    case applyVideoFilter(style: StudioImageFilterStyle)
    case createAnimatedGIFFromImages(frameDelaySeconds: Double)
    case createSplitScreenVideo
    case createPictureInPictureVideo(corner: String)
    case renderAudioWaveformPNG(title: String?)
    case extractZIPArchive
    case addVideoFadeInOut(fadeInSeconds: Double, fadeOutSeconds: Double)
    case createIntroTitleVideo(title: String, subtitle: String?, aspectRatio: String, theme: String, durationSeconds: Double)
    case mergeTextDocuments
    case splitImageIntoGrid(columns: Int, rows: Int)
    case scanDocumentPerspective(enhanceContrast: Bool)
    case stitchImagesHorizontally(format: ThumbnailImageFormatChoice)
    case generateBarcode(content: String, symbology: String)
    case cropVideoToAspectRatio(aspectRatio: String)
    case normalizeAudioLoudness
    case redactSensitiveText(keywords: [String])
    case flipVideoHorizontally
    case trimAudioSilence
    case adjustImageColor(brightness: Double, contrast: Double, saturation: Double)
    case createBoomerangVideo
    case createDieCutStickers(borderWidth: Int)
    case crossfadeAudioClips(crossfadeSeconds: Double)
    case createDarkModePDF
    case watermarkImagesTiled(text: String)
    case createCalendarICS(title: String, startISO: String, endISO: String?, location: String?, notes: String?)
    case createContactVCard(fullName: String, organization: String?, title: String?, phone: String?, email: String?, website: String?, notes: String?)
    case createPDFTwoUpHandout
    case createTitleThumbnail(title: String, subtitle: String?)
    case createWiFiQRCodeCard(ssid: String, password: String?, security: String)
    case createImageBorderFrame(borderPercent: Double, colorHex: String)
    case overlayLogoOnVideo(corner: String)
    case createPassportIDPhotoSheet
    case stripPDFMetadata
    case createPresentationSlidesPDF(deckTitle: String, subtitle: String?, slideTitles: [String], slideBullets: [String], theme: String)
    case extractSignaturePNG
    case generatePieChart(title: String, labels: [String], values: [Double])
    case inspectZIPContents
    case signPDFWithImage(pageNumber: Int?, corner: String)
    case generateLineChart(title: String, labels: [String], values: [Double])
    case addPDFHeaderFooter(headerText: String?, footerText: String?)
    case burnSubtitlesOnVideo
    case createInvoicePDF(title: String, issuer: String?, client: String?, itemNames: [String], itemAmounts: [Double], currency: String, notes: String?)
    case reverseVideo
    case createColoringPageLineArt
    case createChecklistPDF(title: String, items: [String], subtitle: String?)
    case loopAudio(repeatCount: Int)
    case blurImageBackground(blurRadius: Double)
    case createFlashcardsPDF(title: String, questions: [String], answers: [String])
    case extractVideoHighlightClip(clipDurationSeconds: Double)
    case createResumeProfilePDF(fullName: String, headline: String?, contactLine: String?, summary: String?, sectionTitles: [String], sectionBodies: [String])
    case overlayLogoOnImages(corner: String)
    case createSocialCarouselPNGs(slideHeadlines: [String], slideBodies: [String], theme: String)
    case splitAudioIntoEqualClips(segmentCount: Int)
    case createVisualBusinessCardPNG(fullName: String, title: String?, organization: String?, phone: String?, email: String?, website: String?, theme: String)
    case createCertificateAwardPDF(recipientName: String, awardTitle: String, descriptionText: String?, issuer: String?, dateText: String?)
    case applyImageDuotone(theme: String)
    case createMultiQRLinkCard(title: String, subtitle: String?, labels: [String], urls: [String], theme: String)
    case createTimelineInfographic(title: String, dates: [String], events: [String], theme: String)
    case applyImagePixelArt
    case prependPDFCoverPage(title: String, subtitle: String?, theme: String)
    case createComparisonMatrix(title: String, optionNames: [String], criteria: [String], rows: [String], theme: String)
    case createNotesTemplatePDF(title: String?, style: String, pageCount: Int)
    case applyImageVintageFilm
    case createWeeklyPlannerPDF(weekTitle: String?, theme: String)
    case createQuoteCardPNG(quote: String, author: String?, aspectRatio: String, theme: String)
    case applyImageComicArt
    case createMindMapDiagram(centralTopic: String, branches: [String], theme: String)
    case inspectPDFStructure
    case applyImageTiltShift
    case pickBestPhotos(topCount: Int)
    case straightenHorizon
    case highlightPDFKeywords(keywords: [String])
    case classifyAudioSounds
    case findSimilarPhotos(maxDistance: Float)
    case detectVideoScenes(sensitivity: Float, exportKeyframes: Bool)
    case extractTableToCSV
    case makeSearchablePDF
    case upscaleImages(scaleFactor: Double, denoise: Bool)
    case removeVideoSilence
    case stripMetadata(format: ThumbnailImageFormatChoice)
    case compressVideoToTargetSize(targetMB: Double)
    case createGIF(resolution: MediaResolutionChoice, fps: VideoFrameRateChoice, speed: GIFSpeedChoice)
    case remuxVideo(container: RemuxContainerChoice)
    case extractAudio(format: AudioOutputFormatChoice)
    case compareFiles
    case checkCompatibility(targetFormat: String)
    case extractAnimatedImageFrames(maxFrames: Int)
    case redactSensitiveDocument
    case analyzeDocumentTextMetrics
    case stampPhotoDateOverlay(customDateText: String?)
    case analyzeDocumentSentiment
    case inspectBatch
    case convertMixedBatch(videoFormat: VideoOutputFormatChoice, imageFormat: ImageOutputFormatChoice, audioFormat: AudioOutputFormatChoice)
    case upscaleVideoSuperResolution(scaleFactor: Double)
    case interpolateVideoFrameRate(multiplier: Int, slowMotion: Bool)
    case denoiseVideoTemporally(strength: Double)
    case applyVideoMotionBlur(strength: Int)
    case stabilizeVideoWithVision(smoothness: Double)
    case autoEnhanceVideo(sharpen: Bool)
    case blurFacesInVideo(mosaic: Bool)
    case blurVideoBackground(blurRadius: Double)
    case replaceVideoBackground(hexColor: String)
    case removeVideoBackgroundWithAlpha(codec: String)
    case smartSubjectReframeVideo(aspectRatio: String)
    case extractPhotoAuxiliaryMaps
    case convertHDRGainMapPhoto(mode: String, outputFormat: String)
    case redactTextInVideo(keywords: [String], mosaic: Bool)
    case applyColorLUTToVideo(preset: String, intensity: Double)
    case convertSpatialVideo(mode: String)
    case editPhotoMetadataLossless(metadataSpec: String)
    case createAnimatedWebPOrAPNG(format: String, frameDelaySeconds: Double)
    case autoDuckBackgroundMusic(duckDepthDB: Double)
    case packageHLSStream(maxRenditions: Int)
    case embedVideoChapters(chaptersSpec: String?)
    case generateColorScopes
    case denoiseAudio(strength: Double)
    case pitchShiftAudio(semitones: Double)
    case mergeExposureHDR
    case createMultiPageTIFF
    case createFaviconICO
    case measureLoudnessLUFS
    case createTimelapseVideo(speedMultiplier: Double, blendFrames: Bool)
    case crossfadeMergeVideos(transition: String, durationSeconds: Double)
    case createVideoGridWall
    case deflickerVideo(windowSize: Int, deband: Bool)
    case deinterlaceVideo
    case reverseAudio
    case applyAudioReverb(preset: String, wetDryMix: Double)
    case stitchPanorama
    case mergeFocusStack
    case createSpriteSheetPNG(columns: Int)
    case chromaKeyVideo(keyColor: String, tolerance: Double, transparentAlpha: Bool)
    case burnTimecodeOnVideo(label: String?, corner: String)
    case createKenBurnsVideo(motionStyle: String, secondsPerPhoto: Double)
    case createVideoPreviewLoop(clipCount: Int, clipDurationSeconds: Double)
    case freezeFrameHighlight(atSeconds: Double, holdSeconds: Double, emphasize: Bool)
    case applyAudioEQ(preset: String)
    case splitAudioBySilence(minSilenceSeconds: Double, noiseThresholdDB: Double)
    case matchPhotoColorStyle(strength: Double)
    case makeSeamlessTexture
    case extractFacePortraits(outputSizePx: Int)
    case generateEditProxyVideo(profile: String)
    case detectVideoBlackAndFreezeFrames(blackDuration: Double, freezeDuration: Double)
    case applyVideoVignetteAndGrain(style: String, intensity: Double)
    case burnLowerThirdTitle(name: String, subtitle: String?, startSeconds: Double, durationSeconds: Double)
    case compressAndLimitAudio(preset: String)
    case applyAudioStereoProcessor(mode: String, width: Double)
    case applyAudioDelayEcho(preset: String, wetDryMix: Double)
    case simulateColorBlindness(mode: String)
    case generateImageDiffHeatmap
    case dehazeAndLocalClarity(strength: Double)
    case toneMapHDRVideo(targetPeakNits: Double, saturationBoost: Double)
    case speedRampVideo(startSeconds: Double, endSeconds: Double, speedMultiplier: Double)
    case fixAVSyncOffset(offsetMilliseconds: Double)
    case addVideoProgressBar(position: String, colorHex: String, heightPixels: Int)
    case addLetterboxBars(aspectRatio: String, colorHex: String)
    case analyzeVideoBitrateProfile
    case applyAudioNoiseGate(thresholdDB: Double, attackMs: Double, releaseMs: Double)
    case createSeamlessAudioLoop(crossfadeSeconds: Double, loopCount: Int)
    case analyzeAudioPhaseAndClipping
    case autoWhiteBalancePhoto(strength: Double)
    case analyzeSaliencyHeatmap
    case createAnimatedHEICS(fps: Double, loopCount: Int)
    case colorCorrectVideo(exposureEV: Double, temperatureShift: Double, contrast: Double, saturation: Double)
    case correctVideoLensDistortion(strength: Double)
    case splitVideoByScenes(sensitivity: Float)
    case addSafeZoneGuide(platform: String)
    case addVideoAudioSpectrumOverlay(position: String, colorHex: String)
    case applyAudioDeEsser(thresholdDB: Double, frequencyHz: Double)
    case removeAudioMainsHum(frequencyHz: Int)
    case applyVocalEffect(preset: String)
    case analyzeAudioBPMAndKey
    case recoverPhotoShadowsHighlights(shadowBoost: Double, highlightRecovery: Double)
    case replacePhotoColorHue(targetHueDegrees: Double, hueShiftDegrees: Double, saturationScale: Double)
    case analyzeImageHistogramQC
    case autoWhiteBalanceVideo(strength: Double)
    case recoverVideoShadowsHighlights(shadowBoost: Double, highlightRecovery: Double)
    case dehazeVideo(strength: Double)
    case cropVideoMargins(topPercent: Double, bottomPercent: Double, leftPercent: Double, rightPercent: Double)
    case applyAudioModulation(effect: String, rateHz: Double, depth: Double)
    case repairAudioDCOffsetAndClicks(sensitivity: Double)
    case enhanceAudioSubBass(boostDB: Double, cutoffHz: Double)
    case analyzeAudioDynamicRangeQC
    case correctPhotoLensAberration(chromaticShiftPx: Double, vignetteCorrection: Double)
    case sharpenPhotoClarity(amount: Double, radius: Double)
    case applyPhotoSplitToning(highlightHex: String, shadowHex: String, balance: Double)
    case analyzePhotoSharpnessAndGamutQC
    case convertVideoLogToRec709(profile: String, exposureEV: Double, saturation: Double)
    case applyVideoHalationGlow(style: String, intensity: Double)
    case normalizeVideoFrameRate(targetFPS: Double)
    case analyzeVideoMotionAndExposureQC
    case applyAudioTransientShaper(attack: Double, sustain: Double)
    case applyAudioTapeSaturation(style: String, drive: Double, mix: Double)
    case applyAudioShapedFade(fadeInSeconds: Double, fadeOutSeconds: Double, curve: String)
    case analyzeAudioSpeechClarityQC
    case applyPhotoOrtonGlow(radius: Double, strength: Double)
    case correctPhotoPerspective(verticalTilt: Double, horizontalTilt: Double)
    case applyPhotoChannelMixer(preset: String)
    case analyzePhotoNoiseAndExposureQC
    case applyVideoSplitToning(highlightHex: String, shadowHex: String, balance: Double)
    case sharpenVideoClarity(amount: Double, radius: Double)
    case applyVideoTiltShift(focusY: Double, bandHeight: Double, blurRadius: Double)
    case analyzeVideoColorHistogramQC
    case applyAudioHarmonicExciter(drive: Double, cutoffHz: Double, mix: Double)
    case applyAudioBitcrusher(bitDepth: Int, downsampleFactor: Int, mix: Double)
    case applyAudioResonantFilter(mode: String, cutoffHz: Double, resonanceQ: Double)
    case analyzeAudioSpectralBalanceQC
    case applyPhotoFilmHalation(style: String, intensity: Double)
    case applyPhotoToneCurve(preset: String, contrast: Double)
    case applyPhotoFilmGrainAndVignette(style: String, intensity: Double)
    case analyzePhotoCompositionQC
    case applyVideoChromaticAberration(shiftPx: Double, radialFalloff: Double)
    case applyVideoToneCurve(preset: String, strength: Double)
    case applyVideoSelectiveColorPop(targetHueDegrees: Double, toleranceDegrees: Double)
    case analyzeVideoExposureQC
    case applyAudioMultiBandCompressor(preset: String, strength: Double)
    case applyAudioMonoBassAnchor(cutoffHz: Double, sideGain: Double)
    case applyAudioRingModulator(carrierHz: Double, wetDryMix: Double)
    case analyzeAudioClippingQC
    case applyPhotoCrossProcess(style: String, intensity: Double)
    case applyPhotoChromaticAberration(shiftPx: Double, intensity: Double)
    case applyPhotoRadialDodgeBurn(centerEV: Double, edgeEV: Double, radius: Double)
    case analyzePhotoColorHarmonyQC
    case applyVideoAnamorphicFlare(intensity: Double, tintHex: String)
    case applyVideoThermalFalseColor(mode: String, intensity: Double)
    case applyVideoGlitchScanlines(style: String, intensity: Double)
    case analyzeVideoSharpnessAndNoiseQC
    case applyAudioAutoWahFilter(sensitivity: Double, resonanceQ: Double)
    case applyAudioStereoHaasWidener(delayMs: Double, mix: Double)
    case applyAudioSubHarmonicSynth(subMix: Double, cutoffHz: Double)
    case analyzeAudioStereoFieldQC
    case applyPhotoAnamorphicFlare(intensity: Double, tintHex: String)
    case applyPhotoInfraredFalseColor(style: String, intensity: Double)
    case applyPhotoSoftFocusDiffusion(strength: Double, warmth: Double)
    case analyzePhotoDynamicRangeQC
    case applyVideoCrossProcess(style: String, intensity: Double)
    case applyVideoDiffusionGlow(strength: Double, warmth: Double)
    case applyVideoRadialDodgeBurn(centerEV: Double, edgeEV: Double, radius: Double)
    case analyzeVideoTemporalFlickerQC
    case applyAudioPhaserEffect(rateHz: Double, depth: Double, feedback: Double)
    case applyAudioMidSideEQ(lowCutSideHz: Double, midGainDB: Double, sideGainDB: Double, highShelfSideDB: Double)
    case applyAudioSoftClipper(driveDB: Double, ceilingDB: Double)
    case analyzeAudioPitchAndTuningQC
    case applyPhotoBleachBypass(intensity: Double, contrast: Double)
    case applyPhotoSunburstFlare(intensity: Double, angleDegrees: Double)
    case applyPhotoGlitchScanlines(style: String, intensity: Double)
    case analyzePhotoClippingAndColorCastQC
    case runCustomFFmpeg(request: StudioCustomFFmpegRequest)

    /// Returns `false` for standalone creation actions that work with zero attached files.
    nonisolated var requiresInputFiles: Bool {
        switch self {
        case .generateQRCode,
             .createGradientPoster,
             .synthesizeSpeechAudio,
             .generateDataChart,
             .createIntroTitleVideo,
             .generateBarcode,
             .createCalendarICS,
             .createContactVCard,
             .createWiFiQRCodeCard,
             .createPresentationSlidesPDF,
             .generatePieChart,
             .generateLineChart,
             .createInvoicePDF,
             .createChecklistPDF,
             .createFlashcardsPDF,
             .createResumeProfilePDF,
             .createSocialCarouselPNGs,
             .createVisualBusinessCardPNG,
             .createCertificateAwardPDF,
             .createMultiQRLinkCard,
             .createTimelineInfographic,
             .createComparisonMatrix,
             .createNotesTemplatePDF,
             .createWeeklyPlannerPDF,
             .createQuoteCardPNG,
             .createMindMapDiagram,
             .generateImagePlaygroundArt,
             .generateAnkiFlashcardDeck,
             .createWalletPassPKPass,
             .createOrConvertExcelXLSX,
             .createOrConvertWordDOCX,
             .createOrInspectMermaidDiagram,
             .createOrConvertPresentationPPTX,
             .generateOrConvertChordPro,
             .createOrConvertMindMapOPML,
             .extractOrConvertBibliography,
             .inspectOrConvertICCProfile,
             .generateOrConvertLaTeX,
             .buildOrParseRSSFeed,
             .createOrEnhanceSubtitles,
             .createOrConvertExcalidrawDiagram,
             .createOrInspectConfigSpec,
             .analyzeOrGenerateGCode,
             .extractOrGenerateDesignTokens,
             .createOrCustomizeLottieAnimation,
             .synthesizeOrInspectMaterialX,
             .createOrInspectDXFBlueprint,
             .generateOrInspectGraphQLSchema,
             .generateOrInspectMetalShader,
             .createOrInspectMeshGradient,
             .createOrInspectHTTPCollection,
             .createOrInspectRegexLab,
             .createOrInspectCronSchedule,
             .createOrInspectProtobufSchema,
             .createOrInspectParallaxCard,
             .createOrInspectReceiptLedger,
             .createOrInspectBeatGrid,
             .createOrInspectSQLSchema,
             .createOrInspectContrastLab,
             .createOrInspectSoundscape,
             .createOrInspectAppIconKit,
             .createOrInspectTimeline,
             .createOrInspectClauseXRay,
             .createOrInspectKineticPoster,
             .createOrInspectPhotoCoach,
             .createOrInspectVocalIQ,
             .createOrInspectStyleLab,
             .createOrInspectDecisionMatrix,
             .createOrInspectActionHub,
             .createOrInspectBestShot,
             .createOrInspectSoundRadar,
             .createOrInspectPrivacyShield,
             .createOrInspectPaceDirector,
             .createOrInspectSemanticAtlas,
             .createOrInspectCodeForge,
             .createOrInspectDataScope,
             .createOrInspectFaceCast,
             .createOrInspectVideoHighlights,
             .createOrInspectAudioID,
             .createOrInspectTableForge,
             .createOrInspectSpeechDiarize,
             .createOrInspectRelightStudio,
             .createOrInspectExifForensics,
             .createOrInspectSpatialSoundstage,
             .createOrInspectMathLab,
             .createOrInspectSmartChapters,
             .createOrInspectHarmonyLab,
             .createOrInspectFileXRay:
            return false
        default:
            return true
        }
    }

    nonisolated var progressLabel: String {
        switch self {
        case .removeBackground: String(localized: "Removing background with Vision…")
        case .extractTextOCR: String(localized: "Extracting text with Vision OCR…")
        case .pickBestThumbnail: String(localized: "Scoring frames with Vision Aesthetics…")
        case .extractMultipleFrames: String(localized: "Extracting video frames…")
        case .smartCrop: String(localized: "Smart-cropping around subject…")
        case .trimVideo: String(localized: "Trimming video clip…")
        case .changeVideoSpeed: String(localized: "Adjusting video playback speed…")
        case .mergeVideoClips: String(localized: "Merging video clips…")
        case .muteVideo: String(localized: "Removing audio track…")
        case .muxVideoAndAudio: String(localized: "Combining video and audio tracks…")
        case let .applyImageFilter(style): String(localized: "Applying \(style.displayLabel) filter…")
        case let .rotateOrFlipImages(_, flip): flip ? String(localized: "Flipping image…") : String(localized: "Rotating image…")
        case .resizeImages: String(localized: "Resizing and optimizing images…")
        case .applyPreset: String(localized: "Applying conversion preset…")
        case .transcribeSpeech: String(localized: "Transcribing speech on-device…")
        case .generateSubtitlesSRT: String(localized: "Generating SRT subtitles…")
        case .combineImagesToPDF: String(localized: "Building PDF document…")
        case .renderPDFToImages: String(localized: "Rendering PDF pages as images…")
        case .mergePDFs: String(localized: "Merging PDF documents…")
        case .extractPDFText: String(localized: "Extracting text from PDF…")
        case .compressPDF: String(localized: "Compressing PDF document…")
        case .createImageCollage: String(localized: "Composing photo collage…")
        case .watermarkImages: String(localized: "Applying watermark to images…")
        case .createSlideshowVideo: String(localized: "Rendering 1080p photo slideshow video…")
        case .mergeAudioClips: String(localized: "Merging audio clips…")
        case .trimAudio: String(localized: "Trimming audio clip…")
        case .rotateVideo: String(localized: "Rotating video…")
        case let .extractPDFPages(_, _, split): split ? String(localized: "Splitting PDF pages…") : String(localized: "Extracting PDF pages…")
        case .createZIPArchive: String(localized: "Creating ZIP archive…")
        case .padImagesToAspectRatio: String(localized: "Fitting images to canvas…")
        case .adjustAudioVolume: String(localized: "Adjusting audio volume & fades…")
        case .blurFacesInImages: String(localized: "Detecting and blurring faces with Vision…")
        case .scanBarcodes: String(localized: "Scanning QR & barcodes with Vision…")
        case .generateQRCode: String(localized: "Generating high-res QR code…")
        case .createVideoStoryboard: String(localized: "Building video storyboard grid…")
        case .captureVideoFrameAt: String(localized: "Capturing video frame…")
        case .modifyPDFPages: String(localized: "Updating PDF pages…")
        case .readTextDocument: String(localized: "Reading attached text document…")
        case .extractColorPalette: String(localized: "Extracting dominant color palette…")
        case .reframeVideo: String(localized: "Reframing video aspect ratio on GPU…")
        case .watermarkPDF: String(localized: "Stamping watermark across PDF pages…")
        case .createWaveformVideo: String(localized: "Rendering audio waveform video…")
        case .mixBackgroundMusic: String(localized: "Mixing background music with video audio…")
        case .replaceImageBackgroundColor: String(localized: "Replacing background with solid color…")
        case .rotatePDFPages: String(localized: "Rotating PDF pages…")
        case .createSideBySideComparison: String(localized: "Creating side-by-side comparison…")
        case .createGradientPoster: String(localized: "Rendering gradient poster card…")
        case .loopVideo: String(localized: "Looping video clip…")
        case .classifyImages: String(localized: "Analyzing image scene with Vision…")
        case .createAppIconSet: String(localized: "Generating App Icon & Favicon set…")
        case .addVideoTextOverlay: String(localized: "Rendering video text overlay on GPU…")
        case .stitchImagesVertically: String(localized: "Stitching images vertically…")
        case .encryptPDF: String(localized: "Encrypting PDF with password…")
        case .createRingtoneM4R: String(localized: "Creating iPhone ringtone (.m4r)…")
        case .createScreenshotMockup: String(localized: "Framing screenshot mockup…")
        case .batchRenameFiles: String(localized: "Renaming files cleanly…")
        case .decryptPDF: String(localized: "Unlocking password-protected PDF…")
        case .splitVideoIntoEqualClips: String(localized: "Splitting video into equal clips…")
        case .createImageContactSheetPDF: String(localized: "Building photo contact-sheet PDF…")
        case .synthesizeSpeechAudio: String(localized: "Synthesizing spoken voiceover audio…")
        case .computeFileChecksums: String(localized: "Computing SHA-256 checksums…")
        case .inspectPhotoEXIF: String(localized: "Inspecting photo EXIF & GPS metadata…")
        case .inspectStreams: String(localized: "Inspecting FFmpeg streams, tracks, and chapters…")
        case .compareVideoQualitySSIM: String(localized: "Measuring SSIM & PSNR video quality…")
        case .autoCropBlackBars: String(localized: "Detecting and cropping black bars…")
        case let .losslessSegmentSplit(sec): String(localized: "Losslessly splitting every \(sec)s…")
        case .createPrivacySafeImages: String(localized: "Applying Privacy Shield (faces, text, GPS/EXIF)…")
        case .proAutoEnhanceImages: String(localized: "Auto-leveling horizon and enhancing color & clarity…")
        case .enhanceVoiceClarity: String(localized: "Enhancing spoken voice clarity on-device…")
        case .trimImageMargins: String(localized: "Auto-trimming outer image margins…")
        case .analyzePhotoQuality: String(localized: "Scoring photo aesthetics and composition with Vision…")
        case .separateImageSubjects: String(localized: "Separating foreground subjects with Vision…")
        case .analyzeAudioSpectrum: String(localized: "Analyzing audio loudness & spectrum with Accelerate…")
        case .convertDocumentToMarkdown: String(localized: "Parsing document layout & tables with Vision…")
        case let .translateFileWithAppleTranslation(_, bilingual):
            bilingual
                ? String(localized: "Creating bilingual subtitles with Apple Translation…")
                : String(localized: "Translating on-device with Apple Translation…")
        case .generateImagePlaygroundArt: String(localized: "Creating artwork with Image Playground…")
        case .tagContentWithAppleIntelligence: String(localized: "Extracting semantic topics & tags with Apple Intelligence…")
        case .extractStructuredDocumentJSON: String(localized: "Extracting structured JSON with Vision & Apple Intelligence…")
        case .generateMediaChaptersAndBrief: String(localized: "Generating timestamped chapters with Apple Intelligence…")
        case .applyStudioPortraitBackdrop: String(localized: "Compositing studio lighting backdrop with Vision…")
        case .compareDocumentsWithAI: String(localized: "Comparing documents with Vision & Apple Intelligence…")
        case .applySelectiveColorPop: String(localized: "Applying selective color pop with Vision…")
        case .auditDocumentRisksAndActions: String(localized: "Auditing document risks and obligations with Apple Intelligence…")
        case .generateSocialCropPack: String(localized: "Framing social crop pack with Vision Saliency…")
        case .draftShareMessage: String(localized: "Drafting ready-to-send message with Apple Intelligence…")
        case .enhanceCleanDocumentScan: String(localized: "Rectifying and enhancing document scan with Vision…")
        case .extractCalendarEventFromContent: String(localized: "Extracting calendar event with Apple Intelligence…")
        case .generateSmartVideoThumbnailPack: String(localized: "Scoring sharpest video hero frames with Vision AI…")
        case .generateInteractiveStudySheetHTML: String(localized: "Building interactive flashcards & quiz with Apple Intelligence…")
        case .applyCinematicDepthFocus: String(localized: "Rendering optical depth bokeh with Vision AI…")
        case .generateDepthCoverPoster: String(localized: "Composing depth-layered magazine cover with Vision AI…")
        case .generateInteractiveBriefingHTML: String(localized: "Building interactive executive briefing webpage with Apple Intelligence…")
        case .generateProductStudioPackshot: String(localized: "Rendering product studio packshot with Vision AI…")
        case .extractExpenseLedgerCSV: String(localized: "Extracting receipts & invoices into expense ledger CSV…")
        case .createAudiogramQuoteVideo: String(localized: "Rendering animated audiogram quote video with Apple Intelligence…")
        case .generateInteractiveDataDashboardHTML: String(localized: "Building interactive Liquid Glass data dashboard…")
        case .generateTravelPhotoJournalHTML: String(localized: "Mapping GPS & EXIF moments into an interactive travel photo journal…")
        case .generateBrandColorSystemHTML: String(localized: "Extracting WCAG brand color system & design tokens…")
        case .generateInteractivePodcastShowNotesHTML: String(localized: "Building interactive podcast show notes & searchable transcript…")
        case .generateInteractiveVideoStoryboardHTML: String(localized: "Detecting video scenes with Vision & building interactive storyboard…")
        case .generateUIDesignAuditHTML: String(localized: "Auditing UI hierarchy & WCAG contrast tokens with Vision…")
        case .extractSoundEventHighlightClip: String(localized: "Analyzing sound events with SoundAnalysis & extracting highlight clip…")
        case .generateSpatialParallaxCardHTML: String(localized: "Separating foreground subject & crafting 3D spatial parallax card…")
        case .generateInteractiveKnowledgeGraphHTML: String(localized: "Mapping entities & relationships into an interactive knowledge graph…")
        case .generateSpokenAudioBriefing: String(localized: "Writing briefing script & synthesizing spoken audio (.m4a)…")
        case .generateSpatial3DUSDZ: String(localized: "Sculpting 3D AR spatial diorama (.usdz) with Vision & SceneKit…")
        case .generateTwoHostAIPodcast: String(localized: "Scripting & recording two-host AI podcast dialogue (.m4a)…")
        case .generateGeospatialRouteGPX: String(localized: "Extracting GPS coordinates & plotting Apple Maps route (.gpx)…")
        case .generateCodeArchitectureBlueprintHTML: String(localized: "Mapping code symbols & building interactive architecture blueprint…")
        case .vectorizeImageToSVG: String(localized: "Tracing Vision contours & fitting smooth SVG Bézier curves…")
        case .publishEBookEPUB: String(localized: "Designing editorial cover & packaging Apple Books eBook (.epub)…")
        case .extractCinematicLUT: String(localized: "Analyzing color zones & synthesizing 17×17×17 3D LUT (.cube)…")
        case .applyColorLUT: String(localized: "Applying 3D color LUT via Metal CoreImage…")
        case .createBeatSyncedVisualizerVideo: String(localized: "Computing 32-band Accelerate FFT spectrum & rendering beat visualizer…")
        case .generateInteractiveKanbanHTML: String(localized: "Structuring action items & decisions into an interactive Kanban board…")
        case .transcribeAudioToMIDI: String(localized: "Analyzing harmonic pitch & chords via Accelerate FFT into MIDI (.mid)…")
        case .renderMIDIToAudio: String(localized: "Synthesizing stereo studio piano audio (.m4a) from MIDI score…")
        case .separateAudioStems: String(localized: "Separating vocal & instrumental stems via Accelerate STFT…")
        case .renderSpatial3DAudio: String(localized: "Rendering 3D HRTF binaural spatial audio via AVAudioEnvironmentNode…")
        case .createDepthParallaxVideo: String(localized: "Lifting Vision depth layers & rendering 2.5D motion video (.mp4)…")
        case .generateFontSpecimenStudio: String(localized: "Inspecting CoreText metrics & building interactive Type Specimen…")
        case .synthesizeMultiDocumentResearchMatrix: String(localized: "Cross-referencing documents with NLEmbedding & FoundationModels…")
        case .generateHapticPatternAHAP: String(localized: "Analyzing spectral flux & bass transients into CoreHaptics (.ahap)…")
        case .createDynamicAppearanceWallpaperHEIC: String(localized: "Synthesizing & packaging dynamic Light/Dark HEIC wallpaper…")
        case .analyzeBodyPoseBiomechanics: String(localized: "Detecting 19-joint Vision body pose & rendering angle HUD…")
        case .createSyncedLyricVideo: String(localized: "Rendering Liquid Glass synced lyric video (.mp4)…")
        case .convertToLRCLyrics: String(localized: "Formatting timestamped synced lyrics (.lrc)…")
        case .masterOrStyleAudio: String(localized: "Running offline AVAudioEngine EQ, reverb & true-peak limiter…")
        case .exportSQLiteStudioReport: String(localized: "Inspecting SQLite3 schema & exporting structured rows…")
        case .extractColorSwatchASE: String(localized: "Clustering colors & encoding binary Adobe Swatch (.ase)…")
        case .developCameraRAW: String(localized: "Developing Camera RAW sensor data through CIRAWFilter Metal pipeline…")
        case .createWalletPassPKPass: String(localized: "Assembling Apple Wallet pass (.pkpass) & SHA-1 manifest…")
        case .generateMusicXMLScore: String(localized: "Engraving quantized MusicXML 4.0 digital sheet score…")
        case .generateAnkiFlashcardDeck: String(localized: "Synthesizing spaced-repetition cards & compiling Anki (.apkg)…")
        case .createComputationalLongExposure: String(localized: "Aligning frames via Vision & stacking through Accelerate vDSP…")
        case .generateUnifiedDiffPatch: String(localized: "Computing POSIX unified diff hunks (.diff)…")
        case .convertOrAuditPlistOrCatalog: String(localized: "Inspecting Apple Property List / String Catalog structure…")
        case .createOrConvertExcelXLSX: String(localized: "Compiling styled OpenXML Excel workbook (.xlsx)…")
        case .createOrConvertWordDOCX: String(localized: "Building styled OpenXML Word document (.docx)…")
        case .encryptOrDecryptVault: String(localized: "Deriving PBKDF2-SHA256 key & running AES-256-GCM vault cipher…")
        case .applyOrInspectInvisibleImageSeal: String(localized: "Embedding / verifying SHA-256 invisible image provenance seal…")
        case .inspectOrConvertCertificate: String(localized: "Auditing X.509 SSL/TLS certificate via Apple Security…")
        case .processOrCreateJupyterNotebook: String(localized: "Processing Jupyter Notebook (.ipynb) cells & outputs…")
        case .processEmailEML: String(localized: "Decoding RFC 5322 MIME email & auth headers…")
        case .analyzeAudioSpectrogram: String(localized: "Running Accelerate vDSP FFT forensic spectrogram…")
        case .createOrInspectComicCBZ: String(localized: "Assembling .cbz comic / manga archive & ComicInfo.xml…")
        case .createOrInspectMermaidDiagram: String(localized: "Synthesizing offline interactive Mermaid diagram (.mmd)…")
        case .convertStructuredConfig: String(localized: "Transcoding YAML / TOML / JSON structured configuration…")
        case .createOrConvertPresentationPPTX: String(localized: "Compiling 16:9 OpenXML PowerPoint deck (.pptx)…")
        case .generateOrConvertChordPro: String(localized: "Analyzing chords & building playable ChordPro sheet (.cho)…")
        case .createOrConvertMindMapOPML: String(localized: "Synthesizing hierarchical OPML 2.0 mind map (.opml)…")
        case .extractOrConvertBibliography: String(localized: "Extracting & formatting academic references (.bib / .ris)…")
        case .auditOrSanitizeHARTrace: String(localized: "Auditing & sanitizing HTTP Archive network trace (.har)…")
        case .inspectOrConvertICCProfile: String(localized: "Inspecting ICC color profile & CIE 1931 gamut…")
        case .generateOrConvertLaTeX: String(localized: "Compiling scientific LaTeX document (.tex)…")
        case .buildOrParseRSSFeed: String(localized: "Building / parsing RSS 2.0 & Atom feed…")
        case .sculptImageTo3DSTL: String(localized: "Sculpting watertight 3D-printable STL relief mesh…")
        case .createOrEnhanceSubtitles: String(localized: "Crafting bilingual & SoundAnalysis SDH captions…")
        case .createOrConvertExcalidrawDiagram: String(localized: "Sketching interactive Excalidraw architecture board…")
        case .createOrInspectConfigSpec: String(localized: "Analyzing OpenAPI 3.1 & zero-trust config spec…")
        case .analyzeOrGenerateGCode: String(localized: "Simulating 3D printer G-Code layer toolpaths…")
        case .extractOrGenerateDesignTokens: String(localized: "Extracting W3C Design Tokens & WCAG contrast…")
        case .createOrCustomizeLottieAnimation: String(localized: "Synthesizing 60fps Lottie vector motion…")
        case .synthesizeOrInspectMaterialX: String(localized: "Synthesizing RealityKit MaterialX 3D PBR shader…")
        case .createOrInspectDXFBlueprint: String(localized: "Drafting precision 2D CAD DXF blueprint…")
        case .generateOrInspectGraphQLSchema: String(localized: "Compiling GraphQL SDL schema & queries…")
        case .generateOrInspectMetalShader: String(localized: "Compiling SwiftUI stitchable Apple Metal shader…")
        case .createOrInspectMeshGradient: String(localized: "Synthesizing 3×3 SwiftUI MeshGradient palette…")
        case .createOrInspectHTTPCollection: String(localized: "Building interactive HTTP & cURL playground…")
        case .createOrInspectRegexLab: String(localized: "Compiling & verifying on-device Regex pattern…")
        case .createOrInspectCronSchedule: String(localized: "Calculating Cron schedule & next run timeline…")
        case .createOrInspectProtobufSchema: String(localized: "Synthesizing proto3 Protocol Buffers schema…")
        case .createOrInspectParallaxCard: String(localized: "Separating Vision subject & 3D parallax depth…")
        case .createOrInspectReceiptLedger: String(localized: "Extracting line items with Apple Vision OCR…")
        case .createOrInspectBeatGrid: String(localized: "Analyzing audio tempo & synthesizing beat grid…")
        case .createOrInspectSQLSchema: String(localized: "Designing relational SQL tables & SwiftData models…")
        case .createOrInspectContrastLab: String(localized: "Computing WCAG 2.1 contrast & color vision audit…")
        case .createOrInspectSoundscape: String(localized: "Synthesizing 4-layer procedural ambient soundscape…")
        case .createOrInspectAppIconKit: String(localized: "Crafting adaptive Liquid Glass app icon & brand kit…")
        case .createOrInspectTimeline: String(localized: "Extracting chronological milestones with NaturalLanguage…")
        case .createOrInspectClauseXRay: String(localized: "Running on-device contract clause risk X-Ray…")
        case .createOrInspectKineticPoster: String(localized: "Choreographing live kinetic typography motion poster…")
        case .createOrInspectPhotoCoach: String(localized: "Scoring photo aesthetics, Vision saliency & horizon…")
        case .createOrInspectVocalIQ: String(localized: "Measuring audio LUFS & 5-band vDSP EQ spectrum…")
        case .createOrInspectStyleLab: String(localized: "Analyzing NaturalLanguage cadence & morphing tones…")
        case .createOrInspectDecisionMatrix: String(localized: "Synthesizing weighted trade-off decision matrix…")
        case .createOrInspectActionHub: String(localized: "Extracting meeting decisions, owners & follow-ups…")
        case .createOrInspectBestShot: String(localized: "Scoring burst sharpness, faces & Vision 26 lens smudge…")
        case .createOrInspectSoundRadar: String(localized: "Classifying 300+ sound events with SoundAnalysis…")
        case .createOrInspectPrivacyShield: String(localized: "Auditing EXIF GPS, PII & metadata forensics…")
        case .createOrInspectPaceDirector: String(localized: "Analyzing video 3s hook, cuts & pacing rhythm…")
        case .createOrInspectSemanticAtlas: String(localized: "Computing NLEmbedding semantic document similarity…")
        case .createOrInspectCodeForge: String(localized: "Executing sandboxed JavaScriptCore transform…")
        case .createOrInspectDataScope: String(localized: "Profiling DataFrame correlations & outliers with TabularData…")
        case .createOrInspectFaceCast: String(localized: "Grouping faces with MediaIntelligence & Vision…")
        case .createOrInspectVideoHighlights: String(localized: "Analyzing video highlights & KeyFrame with MediaIntelligence…")
        case .createOrInspectAudioID: String(localized: "Fingerprinting audio tracks with ShazamKit & vDSP…")
        case .createOrInspectTableForge: String(localized: "Extracting live editable table with Vision OCR…")
        case .createOrInspectSpeechDiarize: String(localized: "Diarizing speakers with Speech & vDSP…")
        case .createOrInspectRelightStudio: String(localized: "Sculpting 3D light stage with Vision & CoreImage…")
        case .createOrInspectExifForensics: String(localized: "Inspecting camera EXIF telemetry & privacy…")
        case .createOrInspectSpatialSoundstage: String(localized: "Building 3D HRTF spatial soundstage…")
        case .createOrInspectMathLab: String(localized: "Solving equation & verifying live with JavaScriptCore…")
        case .createOrInspectSmartChapters: String(localized: "Detecting acoustic chapter boundaries with vDSP…")
        case .createOrInspectHarmonyLab: String(localized: "Extracting perceptual color harmonies & tokens…")
        case .createOrInspectFileXRay: String(localized: "Running forensic file X-Ray & SHA-256 audit…")
        case .smartAutoRenameFiles: String(localized: "Analyzing content & dates for smart file rename…")
        case .addPDFPageNumbers: String(localized: "Adding page numbers to PDF…")
        case .generateDataChart: String(localized: "Rendering data chart PNG…")
        case .createCircularAvatar: String(localized: "Creating circular avatar PNG…")
        case .analyzeStructuredData: String(localized: "Analyzing dataset statistics…")
        case .replaceTextInDocument: String(localized: "Replacing text across document…")
        case .createPolaroidFrame: String(localized: "Framing Polaroid print card…")
        case .convertImageToBase64DataURI: String(localized: "Encoding image as Base64 Data URI…")
        case .changeAudioSpeed: String(localized: "Adjusting audio playback speed…")
        case .applyImageRoundedCorners: String(localized: "Rounding image corners…")
        case let .applyVideoFilter(style): String(localized: "Applying \(style.displayLabel) filter to video on GPU…")
        case .createAnimatedGIFFromImages: String(localized: "Building animated GIF from images…")
        case .createSplitScreenVideo: String(localized: "Composing split-screen comparison video…")
        case .createPictureInPictureVideo: String(localized: "Composing Picture-in-Picture video…")
        case .renderAudioWaveformPNG: String(localized: "Rendering audio waveform PNG…")
        case .extractZIPArchive: String(localized: "Extracting ZIP archive…")
        case .addVideoFadeInOut: String(localized: "Applying cinematic video & audio fades…")
        case .createIntroTitleVideo: String(localized: "Rendering typography intro title video…")
        case .mergeTextDocuments: String(localized: "Merging text documents…")
        case .splitImageIntoGrid: String(localized: "Splitting image into grid tiles…")
        case .scanDocumentPerspective: String(localized: "Scanning and straightening document with Vision…")
        case .stitchImagesHorizontally: String(localized: "Stitching images horizontally…")
        case .generateBarcode: String(localized: "Generating high-res barcode…")
        case .cropVideoToAspectRatio: String(localized: "Cropping video to aspect ratio on GPU…")
        case .normalizeAudioLoudness: String(localized: "Normalizing audio loudness…")
        case .redactSensitiveText: String(localized: "Redacting sensitive text with Vision…")
        case .flipVideoHorizontally: String(localized: "Flipping video horizontally on GPU…")
        case .trimAudioSilence: String(localized: "Detecting and trimming audio silence…")
        case .adjustImageColor: String(localized: "Adjusting image color and exposure…")
        case .createBoomerangVideo: String(localized: "Rendering Boomerang loop video…")
        case .createDieCutStickers: String(localized: "Creating die-cut white-bordered stickers…")
        case .crossfadeAudioClips: String(localized: "Crossfading and merging audio clips…")
        case .createDarkModePDF: String(localized: "Converting PDF to Dark Mode…")
        case .watermarkImagesTiled: String(localized: "Applying full-canvas proof watermark…")
        case .createCalendarICS: String(localized: "Generating Apple Calendar (.ics) invite…")
        case .createContactVCard: String(localized: "Creating Apple Contacts (.vcf) card…")
        case .createPDFTwoUpHandout: String(localized: "Building 2-up handout PDF…")
        case .createTitleThumbnail: String(localized: "Designing cover thumbnail…")
        case .createWiFiQRCodeCard: String(localized: "Generating Wi-Fi QR card…")
        case .createImageBorderFrame: String(localized: "Adding gallery border frame…")
        case .overlayLogoOnVideo: String(localized: "Compositing logo watermark on video…")
        case .createPassportIDPhotoSheet: String(localized: "Building 4×6 6-up ID photo sheet…")
        case .stripPDFMetadata: String(localized: "Scrubbing hidden PDF metadata…")
        case .createPresentationSlidesPDF: String(localized: "Rendering 16:9 presentation slide deck PDF…")
        case .extractSignaturePNG: String(localized: "Extracting transparent signature PNG…")
        case .generatePieChart: String(localized: "Rendering donut/pie chart PNG…")
        case .inspectZIPContents: String(localized: "Inspecting ZIP archive contents…")
        case .signPDFWithImage: String(localized: "Stamping signature onto PDF…")
        case .generateLineChart: String(localized: "Rendering trend line chart PNG…")
        case .addPDFHeaderFooter: String(localized: "Adding header & footer to PDF…")
        case .burnSubtitlesOnVideo: String(localized: "Burning synchronized subtitles onto video on GPU…")
        case .createInvoicePDF: String(localized: "Generating vector invoice/quote PDF…")
        case .reverseVideo: String(localized: "Reversing video playback…")
        case .createColoringPageLineArt: String(localized: "Converting photo to sketch line art…")
        case .createChecklistPDF: String(localized: "Generating printable checklist PDF…")
        case .loopAudio: String(localized: "Looping audio track seamlessly…")
        case .blurImageBackground: String(localized: "Blurring photo background with Vision depth cutout…")
        case .createFlashcardsPDF: String(localized: "Generating printable study flashcards PDF…")
        case .extractVideoHighlightClip: String(localized: "Scoring video frames for AI highlight clip…")
        case .createResumeProfilePDF: String(localized: "Generating vector profile/resume PDF…")
        case .overlayLogoOnImages: String(localized: "Stamping PNG logo watermark onto photo(s)…")
        case .createSocialCarouselPNGs: String(localized: "Designing 4:5 social carousel slides…")
        case .splitAudioIntoEqualClips: String(localized: "Splitting audio into equal clips…")
        case .createVisualBusinessCardPNG: String(localized: "Designing visual QR business card PNG…")
        case .createCertificateAwardPDF: String(localized: "Generating printable vector certificate PDF…")
        case .applyImageDuotone: String(localized: "Applying editorial duotone color grade…")
        case .createMultiQRLinkCard: String(localized: "Designing multi-QR link card PNG…")
        case .createTimelineInfographic: String(localized: "Rendering visual timeline roadmap PNG…")
        case .applyImagePixelArt: String(localized: "Converting photo into retro pixel art…")
        case .prependPDFCoverPage: String(localized: "Prepending styled cover page to PDF…")
        case .createComparisonMatrix: String(localized: "Rendering visual comparison matrix PNG…")
        case .createNotesTemplatePDF: String(localized: "Generating printable vector notes template PDF…")
        case .applyImageVintageFilm: String(localized: "Applying 35mm vintage film color grade & grain…")
        case .createWeeklyPlannerPDF: String(localized: "Generating printable weekly planner PDF…")
        case .createQuoteCardPNG: String(localized: "Designing editorial social quote card PNG…")
        case .applyImageComicArt: String(localized: "Converting photo into pop-art comic illustration…")
        case .createMindMapDiagram: String(localized: "Rendering radial mind map diagram PNG…")
        case .inspectPDFStructure: String(localized: "Inspecting PDF table of contents & structure…")
        case .applyImageTiltShift: String(localized: "Applying tilt-shift miniature depth-of-field…")
        case .pickBestPhotos: String(localized: "Ranking best photos with Vision Aesthetics…")
        case .straightenHorizon: String(localized: "Detecting & straightening horizon with Vision…")
        case .highlightPDFKeywords: String(localized: "Highlighting keywords across PDF pages…")
        case .classifyAudioSounds: String(localized: "Classifying sound events with SoundAnalysis…")
        case .findSimilarPhotos: String(localized: "Clustering similar photos with Vision FeaturePrint…")
        case .detectVideoScenes: String(localized: "Detecting video scene transitions with Vision…")
        case .extractTableToCSV: String(localized: "Extracting structured table into CSV with Vision OCR…")
        case .makeSearchablePDF: String(localized: "Embedding searchable Vision OCR text layer…")
        case .upscaleImages: String(localized: "Upscaling & denoising images on GPU…")
        case .removeVideoSilence: String(localized: "Detecting & cutting silent video pauses…")
        case .stripMetadata: String(localized: "Removing GPS & EXIF metadata…")
        case .compressVideoToTargetSize: String(localized: "Compressing video to target size…")
        case .createGIF: String(localized: "Creating animated GIF…")
        case .remuxVideo: String(localized: "Remuxing video container…")
        case .extractAudio: String(localized: "Extracting audio track…")
        case .compareFiles: String(localized: "Comparing media files…")
        case .checkCompatibility: String(localized: "Checking format compatibility…")
        case .extractAnimatedImageFrames: String(localized: "Extracting animated image frames…")
        case .redactSensitiveDocument: String(localized: "Redacting sensitive personal info…")
        case .analyzeDocumentTextMetrics: String(localized: "Analyzing document text metrics with NaturalLanguage…")
        case .stampPhotoDateOverlay: String(localized: "Stamping retro film capture date…")
        case .analyzeDocumentSentiment: String(localized: "Analyzing document sentiment & tone…")
        case .inspectBatch: String(localized: "Inspecting media files…")
        case .convertMixedBatch: String(localized: "Converting mixed media batch…")
        case .upscaleVideoSuperResolution: String(localized: "Upscaling video with VideoToolbox Super-Resolution…")
        case let .interpolateVideoFrameRate(_, slowMotion):
            slowMotion
                ? String(localized: "Rendering smooth optical-flow slow-motion with VideoToolbox…")
                : String(localized: "Interpolating video frame rate with VideoToolbox…")
        case .denoiseVideoTemporally: String(localized: "Denoising video temporally with VideoToolbox…")
        case .applyVideoMotionBlur: String(localized: "Applying optical-flow motion blur with VideoToolbox…")
        case .stabilizeVideoWithVision: String(localized: "Stabilizing video motion with Vision & Metal…")
        case .autoEnhanceVideo: String(localized: "Auto-enhancing video color & clarity on GPU…")
        case let .blurFacesInVideo(mosaic):
            mosaic
                ? String(localized: "Applying Vision face mosaic across video frames…")
                : String(localized: "Applying Vision face blur across video frames…")
        case .blurVideoBackground: String(localized: "Blurring video background with Vision Person Segmentation…")
        case .replaceVideoBackground: String(localized: "Replacing video background with Vision & Metal…")
        case .removeVideoBackgroundWithAlpha: String(localized: "Exporting transparent-background alpha video (.mov)…")
        case let .smartSubjectReframeVideo(ratio): String(localized: "Tracking subject & reframing video to \(ratio) with Vision…")
        case .extractPhotoAuxiliaryMaps: String(localized: "Extracting ImageIO depth, portrait matte & HDR Gain Map…")
        case .convertHDRGainMapPhoto: String(localized: "Converting HDR Gain Map photo with ImageIO…")
        case .redactTextInVideo: String(localized: "Redacting sensitive text & plates in video with Vision…")
        case .applyColorLUTToVideo: String(localized: "Applying 3D color LUT to video on Metal GPU…")
        case .convertSpatialVideo: String(localized: "Converting Spatial Video (MV-HEVC) on Apple Silicon…")
        case .editPhotoMetadataLossless: String(localized: "Updating EXIF/IPTC/GPS metadata losslessly with ImageIO…")
        case .createAnimatedWebPOrAPNG: String(localized: "Building 24-bit animated WebP / APNG with ImageIO…")
        case .autoDuckBackgroundMusic: String(localized: "Auto-ducking background music under voice…")
        case .packageHLSStream: String(localized: "Packaging adaptive bitrate HLS stream (.m3u8)…")
        case .embedVideoChapters: String(localized: "Embedding native video chapter markers…")
        case .generateColorScopes: String(localized: "Rendering broadcast Waveform, RGB Parade & Vectorscope…")
        case .denoiseAudio: String(localized: "Removing background noise & hum from audio…")
        case .pitchShiftAudio: String(localized: "Transposing audio pitch with AVAudioUnitTimePitch…")
        case .mergeExposureHDR: String(localized: "Aligning & fusing bracketed HDR exposures with Vision & Metal…")
        case .createMultiPageTIFF: String(localized: "Building lossless multi-page TIFF with ImageIO…")
        case .createFaviconICO: String(localized: "Generating multi-resolution favicon.ico…")
        case .measureLoudnessLUFS: String(localized: "Measuring EBU R128 LUFS loudness & True Peak…")
        case .createTimelapseVideo: String(localized: "Rendering high-speed timelapse video…")
        case .crossfadeMergeVideos: String(localized: "Merging videos with smooth crossfade transitions…")
        case .createVideoGridWall: String(localized: "Composing synchronized multi-cam video grid wall…")
        case .deflickerVideo: String(localized: "Removing flicker & banding from video…")
        case .deinterlaceVideo: String(localized: "Deinterlacing video to smooth progressive frames…")
        case .reverseAudio: String(localized: "Reversing audio track…")
        case .applyAudioReverb: String(localized: "Applying offline AVAudioUnitReverb acoustics…")
        case .stitchPanorama: String(localized: "Aligning & stitching seamless panorama with Vision…")
        case .mergeFocusStack: String(localized: "Fusing all-in-focus macro stack with Vision…")
        case .createSpriteSheetPNG: String(localized: "Packing transparent sprite sheet PNG & JSON atlas…")
        case .chromaKeyVideo: String(localized: "Keying green/blue screen on Metal GPU…")
        case .burnTimecodeOnVideo: String(localized: "Burning SMPTE timecode overlay with CoreText…")
        case .createKenBurnsVideo: String(localized: "Rendering Ken Burns pan & zoom video on Metal…")
        case .createVideoPreviewLoop: String(localized: "Assembling highlight preview loop with AVFoundation…")
        case .freezeFrameHighlight: String(localized: "Rendering freeze-frame highlight on Metal…")
        case .applyAudioEQ: String(localized: "Applying 5-band AVAudioUnitEQ equalizer…")
        case .splitAudioBySilence: String(localized: "Detecting silence and splitting audio tracks…")
        case .matchPhotoColorStyle: String(localized: "Transferring reference color grading with vDSP…")
        case .makeSeamlessTexture: String(localized: "Generating seamless tileable texture on Metal…")
        case .extractFacePortraits: String(localized: "Detecting & cropping face portraits with Vision…")
        case .generateEditProxyVideo: String(localized: "Generating hardware NLE editing proxy with VideoToolbox…")
        case .detectVideoBlackAndFreezeFrames: String(localized: "Scanning video for blackouts & frozen frames…")
        case .applyVideoVignetteAndGrain: String(localized: "Rendering analog film grain & vignette on Metal…")
        case .burnLowerThirdTitle: String(localized: "Burning CoreText broadcast lower-third chyron…")
        case .compressAndLimitAudio: String(localized: "Applying broadcast dynamics compressor & limiter…")
        case .applyAudioStereoProcessor: String(localized: "Processing stereo imaging with Accelerate vDSP…")
        case .applyAudioDelayEcho: String(localized: "Rendering offline AVAudioUnitDelay echo…")
        case .simulateColorBlindness: String(localized: "Simulating color-vision deficiency with CoreImage…")
        case .generateImageDiffHeatmap: String(localized: "Computing pixel-level diff heatmap & PSNR with vDSP…")
        case .dehazeAndLocalClarity: String(localized: "Dehazing & enhancing local clarity on Metal GPU…")
        case .toneMapHDRVideo: String(localized: "Tone-mapping HDR video to Rec.709 SDR on Metal GPU…")
        case .speedRampVideo: String(localized: "Applying time-window speed ramp with AVFoundation…")
        case .fixAVSyncOffset: String(localized: "Adjusting A/V lip-sync offset losslessly…")
        case .addVideoProgressBar: String(localized: "Rendering animated video progress bar on Metal GPU…")
        case .addLetterboxBars: String(localized: "Applying cinematic letterbox bars on Metal GPU…")
        case .analyzeVideoBitrateProfile: String(localized: "Analyzing video bitrate & keyframe (GOP) profile…")
        case .applyAudioNoiseGate: String(localized: "Applying Accelerate vDSP audio noise gate…")
        case .createSeamlessAudioLoop: String(localized: "Building equal-power seamless audio loop with vDSP…")
        case .analyzeAudioPhaseAndClipping: String(localized: "Analyzing stereo phase correlation & clipping with vDSP…")
        case .autoWhiteBalancePhoto: String(localized: "Balancing photo white point with vDSP & Metal GPU…")
        case .analyzeSaliencyHeatmap: String(localized: "Generating Vision attention saliency heatmap…")
        case .createAnimatedHEICS: String(localized: "Building animated HEICS sequence with ImageIO…")
        case .colorCorrectVideo: String(localized: "Color-correcting video exposure, white balance & tone on Metal GPU…")
        case .correctVideoLensDistortion: String(localized: "Correcting wide-angle lens barrel distortion with FFmpeg…")
        case .splitVideoByScenes: String(localized: "Detecting Vision scene cuts and splitting into clips…")
        case .addSafeZoneGuide: String(localized: "Overlaying social & broadcast safe-zone QC guide…")
        case .addVideoAudioSpectrumOverlay: String(localized: "Rendering vDSP FFT audio spectrum visualizer onto video…")
        case .applyAudioDeEsser: String(localized: "Reducing vocal sibilance with Accelerate vDSP de-esser…")
        case .removeAudioMainsHum: String(localized: "Filtering AC mains hum & harmonics with AVAudioUnitEQ…")
        case .applyVocalEffect: String(localized: "Processing vocal FX chain with AVAudioEngine…")
        case .analyzeAudioBPMAndKey: String(localized: "Detecting BPM tempo & musical key with Accelerate vDSP…")
        case .recoverPhotoShadowsHighlights: String(localized: "Recovering shadows & highlights with Metal CoreImage…")
        case .replacePhotoColorHue: String(localized: "Replacing selective color hue with 3D Metal ColorCube…")
        case .analyzeImageHistogramQC: String(localized: "Computing vImage RGB/Luminance histogram & clipping QC…")
        case .autoWhiteBalanceVideo: String(localized: "Balancing video white point with vDSP & Metal GPU…")
        case .recoverVideoShadowsHighlights: String(localized: "Recovering video shadows & highlights on Metal GPU…")
        case .dehazeVideo: String(localized: "Dehazing & clarifying video on Metal GPU…")
        case .cropVideoMargins: String(localized: "Cropping custom video margins on Metal GPU…")
        case .applyAudioModulation: String(localized: "Applying stereo LFO audio modulation with Accelerate…")
        case .repairAudioDCOffsetAndClicks: String(localized: "Removing DC offset & repairing audio clicks with vDSP…")
        case .enhanceAudioSubBass: String(localized: "Enhancing sub-bass & harmonic warmth with Accelerate…")
        case .analyzeAudioDynamicRangeQC: String(localized: "Measuring audio dynamic range & spectral balance with vDSP…")
        case .correctPhotoLensAberration: String(localized: "Correcting lens chromatic aberration & vignette on Metal GPU…")
        case .sharpenPhotoClarity: String(localized: "Sharpening photo luminance & clarity on Metal GPU…")
        case .applyPhotoSplitToning: String(localized: "Applying dual-color split toning on Metal GPU…")
        case .analyzePhotoSharpnessAndGamutQC: String(localized: "Analyzing photo focus sharpness & P3 wide-gamut QC with vDSP…")
        case .convertVideoLogToRec709: String(localized: "Converting Log footage to Rec.709 color space on Metal GPU…")
        case .applyVideoHalationGlow: String(localized: "Rendering 35mm cinema halation & highlight bloom on Metal GPU…")
        case .normalizeVideoFrameRate: String(localized: "Normalizing VFR video to constant frame rate (CFR)…")
        case .analyzeVideoMotionAndExposureQC: String(localized: "Analyzing video camera motion & exposure flicker QC with Vision…")
        case .applyAudioTransientShaper: String(localized: "Shaping audio transient attack & sustain with Accelerate vDSP…")
        case .applyAudioTapeSaturation: String(localized: "Applying analog tape & tube saturation with Accelerate vDSP…")
        case .applyAudioShapedFade: String(localized: "Applying shaped audio fade curves with Accelerate vDSP…")
        case .analyzeAudioSpeechClarityQC: String(localized: "Measuring speech clarity, SNR & sibilance QC with Accelerate vDSP…")
        case .applyPhotoOrtonGlow: String(localized: "Applying dreamy Orton highlight glow on Metal GPU…")
        case .correctPhotoPerspective: String(localized: "Correcting architectural perspective keystone on Metal GPU…")
        case .applyPhotoChannelMixer: String(localized: "Applying RGB channel mixer & film filter preset on Metal GPU…")
        case .analyzePhotoNoiseAndExposureQC: String(localized: "Analyzing photo ISO noise & 11-zone exposure QC with vDSP…")
        case .applyVideoSplitToning: String(localized: "Applying cinematic dual-color split toning to video on Metal GPU…")
        case .sharpenVideoClarity: String(localized: "Sharpening video luminance & micro-contrast clarity on Metal GPU…")
        case .applyVideoTiltShift: String(localized: "Rendering miniature tilt-shift selective focus on video with Metal…")
        case .analyzeVideoColorHistogramQC: String(localized: "Analyzing video Rec.709 color compliance & RGB parade QC with vDSP…")
        case .applyAudioHarmonicExciter: String(localized: "Synthesizing harmonic exciter air & brilliance with Accelerate vDSP…")
        case .applyAudioBitcrusher: String(localized: "Applying lo-fi bitcrusher & sample-rate decimation with Accelerate vDSP…")
        case .applyAudioResonantFilter: String(localized: "Applying resonant frequency filter with AVAudioUnitEQ…")
        case .analyzeAudioSpectralBalanceQC: String(localized: "Measuring 6-band FFT tonal balance & spectral centroid QC with vDSP…")
        case .applyPhotoFilmHalation: String(localized: "Rendering 35mm film halation & highlight bloom on Metal GPU…")
        case .applyPhotoToneCurve: String(localized: "Grading photo with 5-point filmic tone curve on Metal GPU…")
        case .applyPhotoFilmGrainAndVignette: String(localized: "Applying organic film grain & optical lens vignette on Metal GPU…")
        case .analyzePhotoCompositionQC: String(localized: "Analyzing photo composition, horizon tilt & Rule-of-Thirds with Vision…")
        case .applyVideoChromaticAberration: String(localized: "Rendering anamorphic chromatic aberration on Metal GPU…")
        case .applyVideoToneCurve: String(localized: "Grading video with 5-point filmic tone curve on Metal GPU…")
        case .applyVideoSelectiveColorPop: String(localized: "Isolating selective color hue across video on Metal GPU…")
        case .analyzeVideoExposureQC: String(localized: "Auditing video exposure stability & frame-timing cadence…")
        case .applyAudioMultiBandCompressor: String(localized: "Processing 3-band Linkwitz-Riley multiband compression with Accelerate…")
        case .applyAudioMonoBassAnchor: String(localized: "Anchoring sub-bass to phase-coherent mono with Accelerate…")
        case .applyAudioRingModulator: String(localized: "Synthesizing ring modulation carrier with Accelerate vDSP…")
        case .analyzeAudioClippingQC: String(localized: "Scanning digital clipping, DC offset & silence segments with Accelerate…")
        case .applyPhotoCrossProcess: String(localized: "Developing darkroom cross-process emulsion on Metal GPU…")
        case .applyPhotoChromaticAberration: String(localized: "Rendering optical RGB chromatic aberration on Metal GPU…")
        case .applyPhotoRadialDodgeBurn: String(localized: "Sculpting radial dodge & burn studio lighting on Metal GPU…")
        case .analyzePhotoColorHarmonyQC: String(localized: "Analyzing photo color wheel harmony & swatch balance…")
        case .applyVideoAnamorphicFlare: String(localized: "Rendering cinema anamorphic lens flare streaks on Metal GPU…")
        case .applyVideoThermalFalseColor: String(localized: "Rendering IRE false-color & FLIR thermal map on Metal GPU…")
        case .applyVideoGlitchScanlines: String(localized: "Rendering retro CRT phosphor scanlines & RGB bloom on Metal GPU…")
        case .analyzeVideoSharpnessAndNoiseQC: String(localized: "Auditing video focus sharpness & sensor noise floor with vDSP…")
        case .applyAudioAutoWahFilter: String(localized: "Processing envelope-following resonant auto-wah with Accelerate…")
        case .applyAudioStereoHaasWidener: String(localized: "Widening stereo image via Haas micro-delay with Accelerate…")
        case .applyAudioSubHarmonicSynth: String(localized: "Synthesizing octave-down sub-harmonic bass with Accelerate…")
        case .analyzeAudioStereoFieldQC: String(localized: "Rendering stereo goniometer & multi-band phase QC with Accelerate…")
        case .applyPhotoAnamorphicFlare: String(localized: "Rendering optical horizontal anamorphic lens flare on Metal GPU…")
        case .applyPhotoInfraredFalseColor: String(localized: "Developing Aerochrome false-color infrared emulsion on Metal GPU…")
        case .applyPhotoSoftFocusDiffusion: String(localized: "Applying optical Black Pro-Mist highlight diffusion on Metal GPU…")
        case .analyzePhotoDynamicRangeQC: String(localized: "Measuring photo EV dynamic range & tonal entropy with Accelerate…")
        case .applyVideoCrossProcess: String(localized: "Applying darkroom 3D-cube cross-process film grade on Metal GPU…")
        case .applyVideoDiffusionGlow: String(localized: "Applying optical Black Pro-Mist highlight diffusion to video on Metal GPU…")
        case .applyVideoRadialDodgeBurn: String(localized: "Shaping studio radial dodge & burn lighting on Metal GPU…")
        case .analyzeVideoTemporalFlickerQC: String(localized: "Analyzing video luminance flicker & photosensitive flash rate (WCAG 2.3.1)…")
        case .applyAudioPhaserEffect: String(localized: "Applying 4-stage stereo all-pass phaser sweep with Accelerate…")
        case .applyAudioMidSideEQ: String(localized: "Mastering Mid/Side matrix EQ & mono-bass crossover with Accelerate…")
        case .applyAudioSoftClipper: String(localized: "Running analog-style mastering soft clipper with Accelerate vDSP…")
        case .analyzeAudioPitchAndTuningQC: String(localized: "Tracking fundamental pitch & A4=440 Hz tuning offset with Accelerate…")
        case .applyPhotoBleachBypass: String(localized: "Developing darkroom silver-retention bleach bypass on Metal GPU…")
        case .applyPhotoSunburstFlare: String(localized: "Rendering golden-hour optical sunburst flare on Metal GPU…")
        case .applyPhotoGlitchScanlines: String(localized: "Applying retro CRT phosphor scanlines & RGB glitch on Metal GPU…")
        case .analyzePhotoClippingAndColorCastQC: String(localized: "Auditing per-channel RGB clipping & white-balance color cast with Accelerate…")
        case let .runCustomFFmpeg(request): Self.customFFmpegProgressLabel(for: request)
        }
    }

    private nonisolated static func customFFmpegProgressLabel(for request: StudioCustomFFmpegRequest) -> String {
        let ext = request.outputExtension.uppercased()
        if request.attachCoverArt {
            return String(localized: "Attaching cover art to \(ext)…")
        }
        if ["SRT", "VTT", "ASS"].contains(ext) {
            return String(localized: "Extracting \(ext) subtitles…")
        }
        if ["MP3", "M4A", "M4R", "WAV", "FLAC", "OPUS", "OGG", "AAC", "AIFF", "CAF", "AC3"].contains(ext) {
            return String(localized: "Extracting \(ext) audio…")
        }
        if request.subtitleCodec != nil || request.subtitleLanguage != nil {
            return String(localized: "Muxing subtitles into \(ext)…")
        }
        return String(localized: "Converting to \(ext)…")
    }

    nonisolated var shortLabel: String {
        let trimmed = progressLabel.trimmingCharacters(in: CharacterSet(charactersIn: "…. "))
        return trimmed.isEmpty ? progressLabel : trimmed
    }

    nonisolated var stepSymbol: String {
        switch self {
        case .removeBackground, .replaceImageBackgroundColor:
            "person.and.background.dotted"
        case .extractTextOCR, .extractTableToCSV:
            "text.viewfinder"
        case .pickBestThumbnail, .extractMultipleFrames, .captureVideoFrameAt, .createVideoStoryboard:
            "photo.badge.checkmark"
        case .smartCrop, .cropVideoToAspectRatio:
            "crop"
        case .trimVideo, .trimAudio, .trimAudioSilence, .removeVideoSilence, .splitVideoIntoEqualClips, .splitAudioIntoEqualClips:
            "scissors"
        case .changeVideoSpeed, .changeAudioSpeed:
            "forward.fill"
        case .mergeVideoClips, .muxVideoAndAudio, .detectVideoScenes:
            "film.stack"
        case .muteVideo:
            "speaker.slash.fill"
        case .applyImageFilter, .applyVideoFilter, .applyImageVintageFilm:
            "camera.filters"
        case .rotateOrFlipImages, .rotateVideo, .rotatePDFPages, .flipVideoHorizontally:
            "rotate.right"
        case .resizeImages, .padImagesToAspectRatio, .reframeVideo, .upscaleImages:
            "aspectratio"
        case .transcribeSpeech, .classifyAudioSounds:
            "waveform.badge.mic"
        case .generateSubtitlesSRT, .burnSubtitlesOnVideo:
            "captions.bubble"
        case .combineImagesToPDF, .mergePDFs, .extractPDFText, .compressPDF, .extractPDFPages,
             .modifyPDFPages, .watermarkPDF, .encryptPDF, .decryptPDF, .addPDFPageNumbers,
             .createDarkModePDF, .createPDFTwoUpHandout, .stripPDFMetadata, .addPDFHeaderFooter,
             .prependPDFCoverPage, .inspectPDFStructure, .highlightPDFKeywords, .makeSearchablePDF:
            "doc.richtext"
        case .renderPDFToImages, .createImageCollage, .createImageContactSheetPDF, .splitImageIntoGrid:
            "rectangle.grid.2x2"
        case .createSlideshowVideo, .createGIF, .createAnimatedGIFFromImages, .createIntroTitleVideo,
             .extractVideoHighlightClip:
            "sparkles.tv"
        case .mergeAudioClips, .extractAudio, .adjustAudioVolume, .createWaveformVideo,
             .renderAudioWaveformPNG, .normalizeAudioLoudness, .crossfadeAudioClips, .synthesizeSpeechAudio:
            "waveform"
        case .createZIPArchive, .extractZIPArchive, .inspectZIPContents:
            "doc.zipper"
        case .blurFacesInImages, .redactSensitiveText, .stripMetadata:
            "hand.raised.shield"
        case .createPrivacySafeImages, .redactSensitiveDocument:
            "hand.raised.shield.fill"
        case .proAutoEnhanceImages:
            "wand.and.stars"
        case .enhanceVoiceClarity:
            "waveform.badge.mic"
        case .trimImageMargins:
            "crop"
        case .analyzePhotoQuality:
            "sparkles.rectangle.stack"
        case .separateImageSubjects:
            "square.on.square.dashed"
        case .analyzeAudioSpectrum:
            "waveform.path.ecg"
        case .convertDocumentToMarkdown:
            "doc.richtext"
        case .translateFileWithAppleTranslation:
            "translate"
        case .generateImagePlaygroundArt:
            "wand.and.stars"
        case .tagContentWithAppleIntelligence:
            "tag.fill"
        case .extractStructuredDocumentJSON:
            "curlybraces.square.fill"
        case .generateMediaChaptersAndBrief:
            "list.bullet.rectangle.portrait.fill"
        case .applyStudioPortraitBackdrop:
            "light.max"
        case .compareDocumentsWithAI:
            "doc.on.doc.fill"
        case .applySelectiveColorPop:
            "camera.filters"
        case .auditDocumentRisksAndActions:
            "checklist.checked"
        case .generateSocialCropPack:
            "aspectratio"
        case .draftShareMessage:
            "envelope.badge.fill"
        case .enhanceCleanDocumentScan:
            "doc.viewfinder.fill"
        case .extractCalendarEventFromContent:
            "calendar.badge.plus"
        case .generateSmartVideoThumbnailPack:
            "photo.stack.fill"
        case .generateInteractiveStudySheetHTML:
            "graduationcap.fill"
        case .applyCinematicDepthFocus:
            "camera.aperture"
        case .generateDepthCoverPoster:
            "magazine.fill"
        case .generateInteractiveBriefingHTML:
            "safari.fill"
        case .generateProductStudioPackshot:
            "shippingbox.fill"
        case .extractExpenseLedgerCSV:
            "tablecells.fill"
        case .createAudiogramQuoteVideo:
            "waveform.and.magnifyingglass"
        case .generateInteractiveDataDashboardHTML:
            "chart.bar.xaxis"
        case .generateTravelPhotoJournalHTML:
            "map.fill"
        case .generateBrandColorSystemHTML:
            "paintpalette.fill"
        case .generateInteractivePodcastShowNotesHTML:
            "mic.badge.waveform.fill"
        case .generateInteractiveVideoStoryboardHTML:
            "film.stack.fill"
        case .generateUIDesignAuditHTML:
            "paintbrush.pointed.fill"
        case .extractSoundEventHighlightClip:
            "waveform.badge.magnifyingglass"
        case .generateSpatialParallaxCardHTML:
            "cube.transparent.fill"
        case .generateInteractiveKnowledgeGraphHTML:
            "point.3.connected.trianglepath.dotted"
        case .generateSpokenAudioBriefing:
            "headphones.circle.fill"
        case .generateSpatial3DUSDZ:
            "arkit"
        case .generateTwoHostAIPodcast:
            "person.2.wave.2.fill"
        case .generateGeospatialRouteGPX:
            "map.fill"
        case .generateCodeArchitectureBlueprintHTML:
            "cpu.fill"
        case .vectorizeImageToSVG:
            "scribble.variable"
        case .publishEBookEPUB:
            "book.closed.fill"
        case .extractCinematicLUT:
            "cube.fill"
        case .applyColorLUT:
            "camera.filters"
        case .createBeatSyncedVisualizerVideo:
            "waveform.circle.fill"
        case .generateInteractiveKanbanHTML:
            "rectangle.split.3x1.fill"
        case .transcribeAudioToMIDI:
            "pianokeys.inverse"
        case .renderMIDIToAudio:
            "music.note"
        case .separateAudioStems:
            "slider.vertical.3"
        case .renderSpatial3DAudio:
            "airpodsmax"
        case .createDepthParallaxVideo:
            "cube.transparent.fill"
        case .generateFontSpecimenStudio:
            "textformat"
        case .synthesizeMultiDocumentResearchMatrix:
            "doc.text.magnifyingglass"
        case .generateHapticPatternAHAP:
            "iphone.radiowaves.left.and.right"
        case .createDynamicAppearanceWallpaperHEIC:
            "sun.horizon.fill"
        case .analyzeBodyPoseBiomechanics:
            "figure.walk.motion"
        case .createSyncedLyricVideo:
            "quote.bubble.fill"
        case .convertToLRCLyrics:
            "music.note.list"
        case .masterOrStyleAudio:
            "dial.high.fill"
        case .exportSQLiteStudioReport:
            "cylinder.split.1x2.fill"
        case .extractColorSwatchASE:
            "swatchpalette.fill"
        case .developCameraRAW:
            "camera.filters"
        case .createWalletPassPKPass:
            "wallet.pass.fill"
        case .generateMusicXMLScore:
            "music.quarternote.3"
        case .generateAnkiFlashcardDeck:
            "rectangle.stack.fill.badge.plus"
        case .createComputationalLongExposure:
            "camera.shutter.button.fill"
        case .generateUnifiedDiffPatch:
            "arrow.left.arrow.right.square.fill"
        case .convertOrAuditPlistOrCatalog:
            "list.bullet.rectangle.fill"
        case .createOrConvertExcelXLSX:
            "tablecells.fill"
        case .createOrConvertWordDOCX:
            "doc.text.fill"
        case .encryptOrDecryptVault:
            "lock.shield.fill"
        case .applyOrInspectInvisibleImageSeal:
            "checkmark.seal.fill"
        case .inspectOrConvertCertificate:
            "checkerboard.shield"
        case .processOrCreateJupyterNotebook:
            "book.pages.fill"
        case .processEmailEML:
            "envelope.open.fill"
        case .analyzeAudioSpectrogram:
            "waveform.path.ecg.rectangle.fill"
        case .createOrInspectComicCBZ:
            "books.vertical.fill"
        case .createOrInspectMermaidDiagram:
            "point.3.connected.trianglepath.dotted"
        case .convertStructuredConfig:
            "curlybraces.square.fill"
        case .createOrConvertPresentationPPTX:
            "rectangle.on.rectangle.angled"
        case .generateOrConvertChordPro:
            "guitars.fill"
        case .createOrConvertMindMapOPML:
            "circle.hexagongrid.fill"
        case .extractOrConvertBibliography:
            "text.book.closed.fill"
        case .auditOrSanitizeHARTrace:
            "network"
        case .inspectOrConvertICCProfile:
            "scope"
        case .generateOrConvertLaTeX:
            "function"
        case .buildOrParseRSSFeed:
            "dot.radiowaves.up.forward"
        case .sculptImageTo3DSTL:
            "cube.transparent.fill"
        case .createOrEnhanceSubtitles:
            "captions.bubble.fill"
        case .createOrConvertExcalidrawDiagram:
            "scribble.variable"
        case .createOrInspectConfigSpec:
            "slider.horizontal.below.square.filled.and.square"
        case .analyzeOrGenerateGCode:
            "cube.transparent.fill"
        case .extractOrGenerateDesignTokens:
            "paintpalette.fill"
        case .createOrCustomizeLottieAnimation:
            "sparkles.rectangle.stack.fill"
        case .synthesizeOrInspectMaterialX:
            "circle.hexagongrid.circle.fill"
        case .createOrInspectDXFBlueprint:
            "ruler.fill"
        case .generateOrInspectGraphQLSchema:
            "point.3.filled.connected.trianglepath.dotted"
        case .generateOrInspectMetalShader:
            "wand.and.rays"
        case .createOrInspectMeshGradient:
            "circle.grid.3x3.fill"
        case .createOrInspectHTTPCollection:
            "arrow.left.arrow.right.circle.fill"
        case .createOrInspectRegexLab:
            "text.magnifyingglass"
        case .createOrInspectCronSchedule:
            "clock.arrow.2.circlepath"
        case .createOrInspectProtobufSchema:
            "shippingbox.fill"
        case .createOrInspectParallaxCard:
            "square.stack.3d.forward.dottedline.fill"
        case .createOrInspectReceiptLedger:
            "receipt.fill"
        case .createOrInspectBeatGrid:
            "square.grid.4x3.fill"
        case .createOrInspectSQLSchema:
            "cylinder.split.1x2.fill"
        case .createOrInspectContrastLab:
            "circle.lefthalf.filled"
        case .createOrInspectSoundscape:
            "waveform.badge.magnifyingglass"
        case .createOrInspectAppIconKit:
            "app.badge.checkmark.fill"
        case .createOrInspectTimeline:
            "calendar.day.timeline.leading"
        case .createOrInspectClauseXRay:
            "doc.text.magnifyingglass"
        case .createOrInspectKineticPoster:
            "text.word.spacing"
        case .createOrInspectPhotoCoach:
            "camera.viewfinder"
        case .createOrInspectVocalIQ:
            "slider.vertical.3"
        case .createOrInspectStyleLab:
            "text.quote"
        case .createOrInspectDecisionMatrix:
            "scale.3d"
        case .createOrInspectActionHub:
            "checklist"
        case .createOrInspectBestShot:
            "crown.fill"
        case .createOrInspectSoundRadar:
            "waveform.badge.magnifyingglass"
        case .createOrInspectPrivacyShield:
            "lock.shield.fill"
        case .createOrInspectPaceDirector:
            "film.stack.fill"
        case .createOrInspectSemanticAtlas:
            "point.3.connected.trianglepath.dotted"
        case .createOrInspectCodeForge:
            "chevron.left.forwardslash.chevron.right"
        case .createOrInspectDataScope:
            "tablecells.badge.ellipsis"
        case .createOrInspectFaceCast:
            "person.2.crop.square.stack.fill"
        case .createOrInspectVideoHighlights:
            "sparkles.tv.fill"
        case .createOrInspectAudioID:
            "shazam.logo.fill"
        case .createOrInspectTableForge:
            "tablecells.fill"
        case .createOrInspectSpeechDiarize:
            "person.wave.2.fill"
        case .createOrInspectRelightStudio:
            "sun.max.fill"
        case .createOrInspectExifForensics:
            "camera.metering.matrix"
        case .createOrInspectSpatialSoundstage:
            "dot.radiowaves.left.and.right"
        case .createOrInspectMathLab:
            "function"
        case .createOrInspectSmartChapters:
            "list.bullet.rectangle.portrait.fill"
        case .createOrInspectHarmonyLab:
            "paintpalette.fill"
        case .createOrInspectFileXRay:
            "waveform.path.ecg.rectangle.fill"
        case .smartAutoRenameFiles:
            "text.badge.star"
        case .extractAnimatedImageFrames:
            "photo.stack.fill"
        case .analyzeDocumentTextMetrics:
            "text.magnifyingglass"
        case .stampPhotoDateOverlay:
            "calendar.badge.clock"
        case .analyzeDocumentSentiment:
            "face.smiling"
        case .scanBarcodes, .generateQRCode, .createMultiQRLinkCard:
            "qrcode"
        case .generateBarcode:
            "barcode"
        case .readTextDocument, .mergeTextDocuments, .replaceTextInDocument:
            "doc.plaintext"
        case .extractColorPalette, .applyImageDuotone:
            "paintpalette.fill"
        case .mixBackgroundMusic:
            "music.note.tv"
        case .loopVideo, .loopAudio, .createBoomerangVideo, .reverseVideo:
            "repeat"
        case .classifyImages, .pickBestPhotos, .findSimilarPhotos:
            "eye.fill"
        case .scanDocumentPerspective:
            "doc.viewfinder.fill"
        case .blurImageBackground, .applyImageTiltShift, .inspectPhotoEXIF:
            "camera.aperture"
        case .inspectStreams:
            "list.bullet.indent"
        case .compareVideoQualitySSIM:
            "checkmark.seal.fill"
        case .autoCropBlackBars:
            "crop"
        case .losslessSegmentSplit:
            "scissors"
        case .extractSignaturePNG, .signPDFWithImage:
            "signature"
        case .generateDataChart, .generatePieChart, .generateLineChart, .analyzeStructuredData:
            "chart.bar.fill"
        case .createCalendarICS, .createWeeklyPlannerPDF:
            "calendar"
        case .createContactVCard, .createVisualBusinessCardPNG:
            "person.crop.rectangle.fill"
        case .createPresentationSlidesPDF, .createFlashcardsPDF:
            "rectangle.on.rectangle.angled"
        case .createChecklistPDF:
            "checklist"
        case .createCertificateAwardPDF:
            "rosette"
        case .createMindMapDiagram:
            "point.3.connected.trianglepath.dotted"
        case .upscaleVideoSuperResolution:
            "sparkles.tv.fill"
        case .interpolateVideoFrameRate:
            "timelapse"
        case .denoiseVideoTemporally, .autoEnhanceVideo:
            "wand.and.stars"
        case .applyVideoMotionBlur:
            "wind"
        case .stabilizeVideoWithVision:
            "gyroscope"
        case .blurFacesInVideo:
            "eye.slash.fill"
        case .blurVideoBackground:
            "camera.aperture"
        case .replaceVideoBackground, .removeVideoBackgroundWithAlpha:
            "person.and.background.dotted"
        case .smartSubjectReframeVideo:
            "viewfinder"
        case .extractPhotoAuxiliaryMaps, .convertHDRGainMapPhoto:
            "sun.max.trianglebadge.exclamationmark"
        case .redactTextInVideo:
            "text.viewfinder"
        case .applyColorLUTToVideo:
            "camera.filters"
        case .convertSpatialVideo:
            "visionpro"
        case .editPhotoMetadataLossless:
            "tag.circle.fill"
        case .createAnimatedWebPOrAPNG:
            "sparkles.tv"
        case .autoDuckBackgroundMusic:
            "waveform.and.mic"
        case .packageHLSStream:
            "dot.radiowaves.left.and.right"
        case .embedVideoChapters:
            "list.bullet.rectangle.portrait.fill"
        case .generateColorScopes:
            "waveform.path.ecg.rectangle.fill"
        case .denoiseAudio:
            "waveform.badge.minus"
        case .pitchShiftAudio:
            "tuningfork"
        case .mergeExposureHDR:
            "sun.max.trianglebadge.exclamationmark"
        case .createMultiPageTIFF:
            "square.stack.3d.down.right.fill"
        case .createFaviconICO:
            "app.badge.checkmark"
        case .measureLoudnessLUFS:
            "waveform.path.ecg"
        case .createTimelapseVideo:
            "timelapse"
        case .crossfadeMergeVideos:
            "film.stack.fill"
        case .createVideoGridWall:
            "rectangle.grid.2x2.fill"
        case .deflickerVideo, .deinterlaceVideo:
            "wand.and.stars"
        case .reverseAudio:
            "backward.frame.fill"
        case .applyAudioReverb:
            "hifispeaker.2.fill"
        case .stitchPanorama:
            "pano.fill"
        case .mergeFocusStack:
            "camera.aperture"
        case .createSpriteSheetPNG:
            "square.grid.3x3.fill"
        case .chromaKeyVideo:
            "person.and.background.dotted"
        case .burnTimecodeOnVideo:
            "timer"
        case .createKenBurnsVideo:
            "photo.tv"
        case .createVideoPreviewLoop:
            "repeat.circle.fill"
        case .freezeFrameHighlight:
            "pause.circle.fill"
        case .applyAudioEQ:
            "slider.vertical.3"
        case .splitAudioBySilence:
            "scissors"
        case .matchPhotoColorStyle:
            "paintpalette.fill"
        case .makeSeamlessTexture:
            "square.grid.2x2.fill"
        case .extractFacePortraits:
            "person.crop.square.fill"
        case .generateEditProxyVideo:
            "film.stack"
        case .detectVideoBlackAndFreezeFrames:
            "exclamationmark.triangle.fill"
        case .applyVideoVignetteAndGrain:
            "camera.filters"
        case .burnLowerThirdTitle:
            "rectangle.bottomthird.inset.filled"
        case .compressAndLimitAudio:
            "waveform.badge.plus"
        case .applyAudioStereoProcessor:
            "hifispeaker.2.fill"
        case .applyAudioDelayEcho:
            "waveform.path"
        case .simulateColorBlindness:
            "eye.fill"
        case .generateImageDiffHeatmap:
            "square.on.square.intersection.dashed"
        case .dehazeAndLocalClarity:
            "sun.haze.fill"
        case .toneMapHDRVideo:
            "sun.max.trianglebadge.exclamationmark.fill"
        case .speedRampVideo:
            "gauge.with.needle.fill"
        case .fixAVSyncOffset:
            "waveform.and.magnifyingglass"
        case .addVideoProgressBar:
            "slider.horizontal.below.rectangle"
        case .addLetterboxBars:
            "rectangle.compress.vertical"
        case .analyzeVideoBitrateProfile:
            "chart.xyaxis.line"
        case .applyAudioNoiseGate:
            "waveform.slash"
        case .createSeamlessAudioLoop:
            "repeat.circle.fill"
        case .analyzeAudioPhaseAndClipping:
            "waveform.badge.magnifyingglass"
        case .autoWhiteBalancePhoto:
            "camera.filters"
        case .analyzeSaliencyHeatmap:
            "eye.trianglebadge.exclamationmark.fill"
        case .createAnimatedHEICS:
            "photo.stack.fill"
        case .colorCorrectVideo:
            "slider.horizontal.3"
        case .correctVideoLensDistortion:
            "camera.aperture"
        case .splitVideoByScenes:
            "scissors"
        case .addSafeZoneGuide:
            "viewfinder"
        case .addVideoAudioSpectrumOverlay:
            "waveform.path.ecg.rectangle"
        case .applyAudioDeEsser:
            "waveform.badge.minus"
        case .removeAudioMainsHum:
            "bolt.slash.fill"
        case .applyVocalEffect:
            "mic.badge.plus"
        case .analyzeAudioBPMAndKey:
            "metronome.fill"
        case .recoverPhotoShadowsHighlights:
            "sun.and.horizon.fill"
        case .replacePhotoColorHue:
            "paintpalette.fill"
        case .analyzeImageHistogramQC:
            "chart.bar.xaxis"
        case .autoWhiteBalanceVideo:
            "camera.filters"
        case .recoverVideoShadowsHighlights:
            "sun.and.horizon.fill"
        case .dehazeVideo:
            "sun.haze.fill"
        case .cropVideoMargins:
            "crop"
        case .applyAudioModulation:
            "waveform.path"
        case .repairAudioDCOffsetAndClicks:
            "waveform.badge.minus"
        case .enhanceAudioSubBass:
            "speaker.wave.3.fill"
        case .analyzeAudioDynamicRangeQC:
            "chart.bar.xaxis"
        case .correctPhotoLensAberration:
            "camera.aperture"
        case .sharpenPhotoClarity:
            "wand.and.stars"
        case .applyPhotoSplitToning:
            "paintpalette.fill"
        case .analyzePhotoSharpnessAndGamutQC:
            "viewfinder"
        case .convertVideoLogToRec709:
            "camera.filters"
        case .applyVideoHalationGlow:
            "sun.max.fill"
        case .normalizeVideoFrameRate:
            "timelapse"
        case .analyzeVideoMotionAndExposureQC:
            "gyroscope"
        case .applyAudioTransientShaper:
            "waveform.path.ecg"
        case .applyAudioTapeSaturation:
            "recordingtape"
        case .applyAudioShapedFade:
            "waveform.badge.plus"
        case .analyzeAudioSpeechClarityQC:
            "waveform.badge.mic"
        case .applyPhotoOrtonGlow:
            "sparkles"
        case .correctPhotoPerspective:
            "perspective"
        case .applyPhotoChannelMixer:
            "slider.horizontal.3"
        case .analyzePhotoNoiseAndExposureQC:
            "chart.bar.xaxis"
        case .applyVideoSplitToning:
            "paintpalette.fill"
        case .sharpenVideoClarity:
            "wand.and.stars"
        case .applyVideoTiltShift:
            "camera.aperture"
        case .analyzeVideoColorHistogramQC:
            "chart.bar.xaxis"
        case .applyAudioHarmonicExciter:
            "sparkles"
        case .applyAudioBitcrusher:
            "waveform.path"
        case .applyAudioResonantFilter:
            "slider.vertical.3"
        case .analyzeAudioSpectralBalanceQC:
            "waveform.path.ecg"
        case .applyPhotoFilmHalation:
            "sun.max.fill"
        case .applyPhotoToneCurve:
            "chart.xyaxis.line"
        case .applyPhotoFilmGrainAndVignette:
            "camera.filters"
        case .analyzePhotoCompositionQC:
            "viewfinder"
        case .applyVideoChromaticAberration:
            "camera.aperture"
        case .applyVideoToneCurve:
            "chart.xyaxis.line"
        case .applyVideoSelectiveColorPop:
            "eyedropper.halffull"
        case .analyzeVideoExposureQC:
            "sun.max.trianglebadge.exclamationmark"
        case .applyAudioMultiBandCompressor:
            "slider.vertical.3"
        case .applyAudioMonoBassAnchor:
            "speaker.wave.2.circle"
        case .applyAudioRingModulator:
            "waveform.path.ecg"
        case .analyzeAudioClippingQC:
            "waveform.badge.exclamationmark"
        case .applyPhotoCrossProcess:
            "camera.filters"
        case .applyPhotoChromaticAberration:
            "camera.aperture"
        case .applyPhotoRadialDodgeBurn:
            "light.max"
        case .analyzePhotoColorHarmonyQC:
            "paintpalette"
        case .applyVideoAnamorphicFlare:
            "sparkle"
        case .applyVideoThermalFalseColor:
            "thermometer.sun.fill"
        case .applyVideoGlitchScanlines:
            "tv"
        case .analyzeVideoSharpnessAndNoiseQC:
            "scope"
        case .applyAudioAutoWahFilter:
            "waveform.path"
        case .applyAudioStereoHaasWidener:
            "hifispeaker.2.fill"
        case .applyAudioSubHarmonicSynth:
            "speaker.wave.3.fill"
        case .analyzeAudioStereoFieldQC:
            "circle.circle"
        case .applyPhotoAnamorphicFlare:
            "sparkle"
        case .applyPhotoInfraredFalseColor:
            "camera.filters"
        case .applyPhotoSoftFocusDiffusion:
            "sun.haze.fill"
        case .analyzePhotoDynamicRangeQC:
            "chart.bar.xaxis"
        case .applyVideoCrossProcess:
            "camera.filters"
        case .applyVideoDiffusionGlow:
            "sun.haze.fill"
        case .applyVideoRadialDodgeBurn:
            "light.max"
        case .analyzeVideoTemporalFlickerQC:
            "bolt.badge.checkmark.fill"
        case .applyAudioPhaserEffect:
            "waveform.path"
        case .applyAudioMidSideEQ:
            "slider.vertical.3"
        case .applyAudioSoftClipper:
            "waveform.badge.plus"
        case .analyzeAudioPitchAndTuningQC:
            "tuningfork"
        case .applyPhotoBleachBypass:
            "film.fill"
        case .applyPhotoSunburstFlare:
            "sun.max.fill"
        case .applyPhotoGlitchScanlines:
            "tv.fill"
        case .analyzePhotoClippingAndColorCastQC:
            "scope"
        case .runCustomFFmpeg:
            "terminal.fill"
        default:
            "sparkles"
        }
    }
}
