import AppIntents

// MARK: - Xcode 27.3+ Siri AI ToolIntent Readiness Switch
//
// When upgrading to Xcode 27.3+ (iOS 27.3 / macOS 27.3 SDK):
// 1. Add `MYCONVERTER_SIRI_AI_TOOLS` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS`
//    in the `MyConverter` (macOS) and `MyConverteriPad` (iOS/iPadOS) targets.
// 2. Add `MyConverter/SiriAISkills/Skills.skillsbundle` to the `Copy Bundle Resources`
//    build phase of both `MyConverter` and `MyConverteriPad` targets so Siri AI
//    indexes MyConverter's multi-step orchestration App Skills.
//
// All 86 intents below are equipped with Siri AI-ready titles,
// `IntentDescription` metadata, parameter descriptions, broad content types,
// `AppEntity` + `IndexedEntity` + `@DeferredProperty` + `Transferable` models,
// onscreen context, interactive `SnippetIntent` cards, and chaining-friendly return types.
//
// Note: Internal snippet action intents (`SnippetStartConversionActionIntent`,
// `SnippetCancelConversionActionIntent`) and `ConversionControlSnippetIntent` are
// intentionally excluded from `ToolIntent` per Apple's Siri AI guidelines.

#if MYCONVERTER_SIRI_AI_TOOLS
@available(iOS 27.3, macOS 27.3, *)
extension ConvertVideoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConvertImageIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractAudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SmartConvertMediaIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ControlCurrentConversionIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension StartCurrentConversionIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ControlActiveConversionLifecycleIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GetQueuedMediaFilesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GetConvertedFilesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ClearCurrentQueueIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension OpenMediaTabIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension InspectMediaFileIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ImportFilesToQueueIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GetCurrentSettingsSummaryIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ResetCurrentSettingsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension EstimateCurrentOutputSizeIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RemoveQueuedFilesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ListSupportedFormatsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension DiagnoseCurrentIssuesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RevealOutputFolderIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CompressVideoToTargetSizeIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractVideoFrameIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SetOutputFolderIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension OpenQueuedMediaFileIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConvertQueuedMediaFilesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AskMediaAssistantIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConfigureVideoSettingsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConfigureImageSettingsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConfigureAudioSettingsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ApplyConversionPresetToQueueIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateGIFFromVideoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ResizeAndOptimizeImagesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GetConversionQueueSummaryIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConvertCurrentQueueAndExportIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RemuxVideoContainerIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CompareMediaFilesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CheckFormatCompatibilityIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension MoveQueuedVideosToAudioTabIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension PrioritizeQueuedFileIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ResetOutputFolderIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConvertFilesWithPresetIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ConvertMixedMediaBatchIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractMultipleVideoFramesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension InspectMediaBatchSummaryIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ClearAllQueuesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RemoveImageBackgroundIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractTextFromMediaIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractBestVideoThumbnailIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SmartCropImageIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension TrimVideoClipIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension TranscribeMediaIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GenerateVideoSubtitlesIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CombineImagesToPDFIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension StripImageMetadataIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension MergeVideoClipsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ChangeVideoSpeedIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension OpenStudioTabIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RunStudioAgentIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RunStudioOnActiveWorkspaceIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GetLatestStudioResultIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AttachFilesToStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SuggestStudioWorkflowsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ClearStudioWorkspaceIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SpeakStudioSummaryIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RunSavedStudioRecipeIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AskStudioAssistantIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RunStudioOnClipboardIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension TranslateFileWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateMeetingNotesWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateStudyGuideWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractCalendarEventWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ScanBusinessCardToContactIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ScanReceiptToExpenseCSVIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreatePresentationDeckWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateSignatureFromPhotoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SignPDFWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BurnSubtitlesToVideoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateChecklistWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateFlashcardsWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractVideoHighlightWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateSocialCarouselWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateCertificateWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateTimelineWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateComparisonMatrixWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateQuoteCardWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateMindMapWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AnalyzeDataWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RunStudioOnFileEntityIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension PickBestPhotosWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension HighlightPDFKeywordsWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension FindSimilarPhotosWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ClassifyAudioSoundsWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension DetectVideoScenesWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractTableToCSVWithStudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension Create3DSpatialUSDZIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateTwoHostPodcastIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateGeoRouteGPXIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateCodeArchitectureMapIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension VectorizeImageToSVGIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension PublishEBookEPUBIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractCinematicLUTIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ApplyColorLUTIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateBeatVisualizerVideoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateKanbanActionBoardIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension TranscribeAudioToMIDIIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RenderMIDIToAudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SeparateAudioStemsIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension RenderSpatial3DAudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateDepthParallaxVideoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateFontSpecimenIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SynthesizeResearchMatrixIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GenerateHapticPatternIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateDynamicWallpaperIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AnalyzeBodyPoseHUDIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateSyncedLyricVideoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension MasterOrStyleAudioIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExploreSQLiteDatabaseIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractColorSwatchASEIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension DevelopCameraRAWIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateWalletPassIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension TranscribeMusicXMLScoreIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BuildAnkiFlashcardDeckIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension CreateLongExposurePhotoIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GenerateUnifiedDiffPatchIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AuditPlistOrStringCatalogIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BuildOrConvertExcelXLSXIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BuildOrConvertWordDOCXIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension StudioAES256VaultIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension InvisibleImageProvenanceSealIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AuditX509CertificateIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension JupyterNotebookLabIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ProcessEmailEMLIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ForensicAudioSpectrogramIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension PublishComicCBZIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GenerateMermaidDiagramIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension TranscodeStructuredConfigIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BuildOrConvertPowerPointPPTXIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GenerateOrConvertChordProIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BuildOrConvertMindMapOPMLIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension ExtractOrFormatBibliographyIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension AuditOrSanitizeHARTraceIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension InspectOrConvertICCProfileIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension GenerateOrConvertLaTeXIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension BuildOrParseRSSFeedIntent: ToolIntent {}

@available(iOS 27.3, macOS 27.3, *)
extension SculptImageTo3DSTLIntent: ToolIntent {}
#endif
