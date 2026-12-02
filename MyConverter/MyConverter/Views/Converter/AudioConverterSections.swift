import SwiftUI

struct AudioConverterFormSectionView: View, Equatable {
    let state: ContentViewModel.AudioFormPresentationState
    @Bindable private var viewModel: ContentViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(viewModel: ContentViewModel) {
        self.viewModel = viewModel
        state = .init(viewModel: viewModel)
    }

    static func == (lhs: AudioConverterFormSectionView, rhs: AudioConverterFormSectionView) -> Bool {
        lhs.state == rhs.state
    }

    var body: some View {
        let _ = PerformanceSignpost.event("AudioFormRender")

        ConverterFormSections(
            isConverting: state.isConverting
        ) {
            MenuPicker(
                "Output Format",
                selection: $viewModel.audioOptionsState.selectedOutputFormat,
                options: state.outputFormatOptions,
                disabledWhenEmpty: true,
                showsDivider: true,
                label: { "\($0.displayName) (.\($0.fileExtension))" }
            )

            if state.audioSettings.encoderOptions.count > 1 {
                MenuPicker(
                    "Audio Encoder",
                    selection: $viewModel.audioOptionsState.selectedOutputEncoder,
                    options: state.audioSettings.encoderOptions,
                    disabledWhenEmpty: true,
                    showsDivider: true,
                    label: { $0.rawValue }
                )
            }

            AudioModeAndRatePickers(
                modeSelection: $viewModel.audioOptionsState.selectedOutputMode,
                sampleRateSelection: $viewModel.audioOptionsState.selectedOutputSampleRate,
                bitRateSelection: $viewModel.audioOptionsState.selectedOutputBitRate,
                sampleRateOptions: state.audioSettings.sampleRateOptions,
                showSampleRate: state.audioSettings.shouldShowSampleRateOption,
                showBitRate: state.audioSettings.shouldShowBitRateOption,
                showsDividerOnLastRow: state.hintMessage != nil
            )

            if let hint = state.hintMessage {
                ConverterSettingsHint(text: hint, showsDivider: false)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: state)
    }
}
