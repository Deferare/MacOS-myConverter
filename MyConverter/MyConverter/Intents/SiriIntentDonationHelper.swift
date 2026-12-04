import AppIntents
import Foundation

@MainActor
enum SiriIntentDonationHelper {
    /// Donates a completed user-initiated conversion to Siri & Spotlight so the system learns
    /// frequent workflows and surfaces proactive suggestions.
    static func donateCompletedConversion(
        for kind: ContentViewModel.MediaKind,
        in viewModel: ContentViewModel
    ) {
        let startIntent = StartCurrentConversionIntent()
        let openTabIntent = OpenMediaTabIntent(mediaKind: MediaKindChoice(kind: kind))
        Task.detached(priority: .utility) {
            _ = try? await IntentDonationManager.shared.donate(intent: startIntent)
            _ = try? await IntentDonationManager.shared.donate(intent: openTabIntent)
        }

        switch kind {
        case .video:
            let ext = viewModel.videoOptionsState.selectedOutputFormat.fileExtension.lowercased()
            if let formatChoice = VideoOutputFormatChoice(rawValue: ext) {
                let intent = ConvertVideoIntent()
                intent.outputFormat = formatChoice
                Task.detached(priority: .utility) {
                    _ = try? await IntentDonationManager.shared.donate(intent: intent)
                }
            }

        case .image:
            let rawExt = viewModel.imageOptionsState.selectedOutputFormat.fileExtension.lowercased()
            let normalized = rawExt == "jpg" ? "jpeg" : (rawExt == "heif" ? "heic" : rawExt)
            if let formatChoice = ImageOutputFormatChoice(rawValue: normalized) {
                let intent = ConvertImageIntent()
                intent.outputFormat = formatChoice
                Task.detached(priority: .utility) {
                    _ = try? await IntentDonationManager.shared.donate(intent: intent)
                }
            }

        case .audio:
            let ext = viewModel.audioOptionsState.selectedOutputFormat.fileExtension.lowercased()
            if let formatChoice = AudioOutputFormatChoice(rawValue: ext) {
                let intent = ExtractAudioIntent()
                intent.outputFormat = formatChoice
                Task.detached(priority: .utility) {
                    _ = try? await IntentDonationManager.shared.donate(intent: intent)
                }
            }
        }
    }
}
