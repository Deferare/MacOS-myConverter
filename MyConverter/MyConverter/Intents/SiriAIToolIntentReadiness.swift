import AppIntents

// MARK: - Xcode 27.3+ Siri AI ToolIntent Readiness Switch
//
// When upgrading to Xcode 27.3+ (iOS 27.3 / macOS 27.3 SDK):
// Add `MYCONVERTER_SIRI_AI_TOOLS` to `SWIFT_ACTIVE_COMPILATION_CONDITIONS`
// in the `MyConverter` (macOS) and `MyConverteriPad` (iOS/iPadOS) targets.
//
// All 15 intents below are equipped with Siri AI-ready titles,
// `IntentDescription` metadata, parameter descriptions, broad content types,
// `AppEntity` + `IndexedEntity` + `Transferable` models, onscreen context,
// and chaining-friendly return types.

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
#endif
