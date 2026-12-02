import SwiftUI

struct VideoConverterFormSectionView: View, Equatable {
    let state: ContentViewModel.VideoFormPresentationState
    @Bindable private var viewModel: ContentViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(viewModel: ContentViewModel) {
        self.viewModel = viewModel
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

        ConverterFormSections(
            isConverting: state.isConverting
        ) {
            MenuPicker(
                "Output Format",
                selection: $viewModel.videoOptionsState.selectedOutputFormat,
                options: settings.outputFormatOptions,
                disabledWhenEmpty: true,
                showsDivider: settings.shouldShowVideoEncoderOption || showsTransform || showsPlaybackSpeed || showsVideoQuality || showsVideoBitRate,
                label: { "\($0.displayName) (.\($0.fileExtension))" }
            )

            if settings.shouldShowVideoEncoderOption {
                MenuPicker(
                    "Video Encoder",
                    selection: $viewModel.videoOptionsState.selectedVideoEncoder,
                    options: settings.videoEncoderOptions,
                    disabledWhenEmpty: true,
                    showsDivider: showsTransform || showsPlaybackSpeed || showsVideoQuality || showsVideoBitRate,
                    label: { $0.rawValue }
                )
            }

            if showsTransform {
                MenuPicker(
                    "Resolution",
                    selection: $viewModel.videoOptionsState.selectedResolution,
                    options: Array(ResolutionOption.allCases),
                    showsDivider: true,
                    label: { $0.rawValue }
                )

                MenuPicker(
                    "Frame Rate",
                    selection: $viewModel.videoOptionsState.selectedFrameRate,
                    options: Array(FrameRateOption.allCases),
                    showsDivider: showsPlaybackSpeed || showsVideoQuality || showsVideoBitRate || showsCustomVideoBitRate,
                    label: { $0.rawValue }
                )
            }

            if settings.shouldShowGIFPlaybackSpeedOption {
                MenuPicker(
                    "Playback Speed",
                    selection: $viewModel.videoOptionsState.selectedGIFPlaybackSpeed,
                    options: Array(GIFPlaybackSpeedOption.allCases),
                    showsDivider: showsVideoQuality || showsVideoBitRate || showsCustomVideoBitRate,
                    label: { $0.rawValue }
                )
            }

            if showsVideoQuality {
                MenuPicker(
                    "Video Quality",
                    selection: $viewModel.videoOptionsState.selectedVideoQuality,
                    options: Array(VideoQualityPreset.allCases),
                    showsDivider: showsVideoBitRate || showsCustomVideoBitRate,
                    label: { $0.rawValue }
                )
            }

            if settings.shouldShowVideoBitRateOption {
                MenuPicker(
                    "Video Bit Rate",
                    selection: $viewModel.videoOptionsState.selectedVideoBitRate,
                    options: Array(VideoBitRateOption.allCases),
                    showsDivider: showsCustomVideoBitRate,
                    label: { $0.rawValue }
                )
            }

            if settings.shouldShowVideoBitRateOption && settings.selectedVideoBitRate == .custom {
                ConverterTextFieldRow(
                    "Custom Video Bit Rate",
                    prompt: "Custom Kbps (e.g. 5000)",
                    showsDivider: false,
                    text: $viewModel.videoOptionsState.customVideoBitRate
                )
            }

            if showsAudioSettings {
                ConverterSettingsSubheader(
                    title: "Audio",
                    systemImage: "waveform"
                )

                if settings.audioSettings.encoderOptions.count > 1 {
                    MenuPicker(
                        "Audio Encoder",
                        selection: $viewModel.videoOptionsState.selectedAudioEncoder,
                        options: settings.audioSettings.encoderOptions,
                        disabledWhenEmpty: true,
                        showsDivider: true,
                        label: { $0.rawValue }
                    )
                }

                AudioModeAndRatePickers(
                    modeSelection: $viewModel.videoOptionsState.selectedAudioMode,
                    sampleRateSelection: $viewModel.videoOptionsState.selectedSampleRate,
                    bitRateSelection: $viewModel.videoOptionsState.selectedAudioBitRate,
                    sampleRateOptions: settings.audioSettings.sampleRateOptions,
                    showSampleRate: settings.audioSettings.shouldShowSampleRateOption,
                    showBitRate: settings.audioSettings.shouldShowBitRateOption,
                    showsDividerOnLastRow: false
                )
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: state.settings)
    }
}
