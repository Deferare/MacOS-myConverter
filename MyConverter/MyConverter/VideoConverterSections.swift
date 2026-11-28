import SwiftUI

struct VideoConverterFormSectionView: View, Equatable {
    let state: ContentViewModel.VideoFormPresentationState
    @ObservedObject private var viewModel: ContentViewModel

    init(viewModel: ContentViewModel) {
        _viewModel = ObservedObject(wrappedValue: viewModel)
        state = .init(viewModel: viewModel)
    }

    static func == (lhs: VideoConverterFormSectionView, rhs: VideoConverterFormSectionView) -> Bool {
        lhs.state == rhs.state
    }

    var body: some View {
        let _ = PerformanceSignpost.event("VideoFormRender")
        let settings = state.settings
        let showsTransform = settings.shouldShowVideoTransformOptions
        let showsPlaybackSpeed = settings.shouldShowGIFPlaybackSpeedOption
        let showsVideoQuality = settings.shouldShowVideoQualityOption
        let showsVideoBitRate = settings.shouldShowVideoBitRateOption
        let showsCustomVideoBitRate = showsVideoBitRate && settings.selectedVideoBitRate == .custom
        let showsAudioSettings = settings.shouldShowAudioSettings
        let showsRemuxHint = settings.selectedVideoEncoder.isStreamCopy

        ConverterFormSections(
            isConverting: state.isConverting
        ) {
            MenuPicker(
                "Output Format",
                selection: viewModel.binding(to: \.videoOptionsState.selectedOutputFormat),
                options: settings.outputFormatOptions,
                disabledWhenEmpty: true,
                showsDivider: true,
                label: { "\($0.displayName) (.\($0.fileExtension))" }
            )

            if settings.shouldShowVideoEncoderOption {
                MenuPicker(
                    "Video Encoder",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedVideoEncoder),
                    options: settings.videoEncoderOptions,
                    disabledWhenEmpty: true,
                    showsDivider: showsTransform || showsPlaybackSpeed || showsVideoQuality || showsVideoBitRate || showsAudioSettings || showsRemuxHint,
                    label: { $0.rawValue }
                )
            }

            if showsTransform {
                MenuPicker(
                    "Resolution",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedResolution),
                    options: Array(ResolutionOption.allCases),
                    showsDivider: true,
                    label: { $0.rawValue }
                )

                MenuPicker(
                    "Frame Rate",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedFrameRate),
                    options: Array(FrameRateOption.allCases),
                    showsDivider: showsPlaybackSpeed || showsVideoQuality || showsVideoBitRate || showsCustomVideoBitRate || showsAudioSettings,
                    label: { $0.rawValue }
                )
            }

            if settings.shouldShowGIFPlaybackSpeedOption {
                MenuPicker(
                    "Playback Speed",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedGIFPlaybackSpeed),
                    options: Array(GIFPlaybackSpeedOption.allCases),
                    showsDivider: showsVideoQuality || showsVideoBitRate || showsCustomVideoBitRate || showsAudioSettings,
                    label: { $0.rawValue }
                )
            }

            if showsVideoQuality {
                MenuPicker(
                    "Video Quality",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedVideoQuality),
                    options: Array(VideoQualityPreset.allCases),
                    showsDivider: showsVideoBitRate || showsCustomVideoBitRate || showsAudioSettings,
                    label: { $0.rawValue }
                )
            }

            if settings.shouldShowVideoBitRateOption {
                MenuPicker(
                    "Video Bit Rate",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedVideoBitRate),
                    options: Array(VideoBitRateOption.allCases),
                    showsDivider: showsCustomVideoBitRate || showsAudioSettings,
                    label: { $0.rawValue }
                )
            }

            if settings.shouldShowVideoBitRateOption && settings.selectedVideoBitRate == .custom {
                ConverterTextFieldRow(
                    "Custom Video Bit Rate",
                    prompt: "Custom Kbps (e.g. 5000)",
                    showsDivider: showsAudioSettings,
                    text: viewModel.binding(to: \.videoOptionsState.customVideoBitRate)
                )
            }

            if settings.shouldShowAudioSettings {
                MenuPicker(
                    "Audio Encoder",
                    selection: viewModel.binding(to: \.videoOptionsState.selectedAudioEncoder),
                    options: settings.audioSettings.encoderOptions,
                    disabledWhenEmpty: true,
                    showsDivider: true,
                    label: { $0.rawValue }
                )

                AudioModeAndRatePickers(
                    modeSelection: viewModel.binding(to: \.videoOptionsState.selectedAudioMode),
                    sampleRateSelection: viewModel.binding(to: \.videoOptionsState.selectedSampleRate),
                    bitRateSelection: viewModel.binding(to: \.videoOptionsState.selectedAudioBitRate),
                    sampleRateOptions: settings.audioSettings.sampleRateOptions,
                    showSampleRate: settings.audioSettings.shouldShowSampleRateOption,
                    showBitRate: settings.audioSettings.shouldShowBitRateOption,
                    showsDividerOnLastRow: showsRemuxHint
                )
            }

            if showsRemuxHint {
                ConverterSettingsHint(
                    text: "Copies compatible video streams losslessly without re-encoding; automatically transcodes incompatible streams.",
                    showsDivider: false
                )
            }
        }
    }
}
