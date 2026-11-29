import SwiftUI

struct AudioModeAndRatePickers: View {
    @Binding var modeSelection: AudioModeOption
    @Binding var sampleRateSelection: SampleRateOption
    @Binding var bitRateSelection: AudioBitRateOption
    var sampleRateOptions: [SampleRateOption] = Array(SampleRateOption.allCases)
    var showAudioMode = true
    let showSampleRate: Bool
    let showBitRate: Bool
    var showsDividerOnLastRow = true

    var body: some View {
        if showAudioMode {
            MenuPicker(
                "Audio Mode",
                selection: $modeSelection,
                options: Array(AudioModeOption.allCases),
                showsDivider: showSampleRate || showBitRate || showsDividerOnLastRow,
                label: { $0.rawValue }
            )
        }

        if showSampleRate {
            MenuPicker(
                "Sample Rate",
                selection: $sampleRateSelection,
                options: sampleRateOptions,
                showsDivider: showBitRate || showsDividerOnLastRow,
                label: { $0.rawValue }
            )
        }

        if showBitRate {
            MenuPicker(
                "Audio Bit Rate",
                selection: $bitRateSelection,
                options: Array(AudioBitRateOption.allCases),
                showsDivider: showsDividerOnLastRow,
                label: { $0.rawValue }
            )
        }
    }
}
