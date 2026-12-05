import SwiftUI

@MainActor
struct ConverterCommandActions {
    let selectedTab: Binding<ConverterTab>
    let canAddFiles: Bool
    let canImportFromPhotoLibrary: Bool
    let canClearFiles: Bool
    let canStartConversion: Bool
    let isConverting: Bool
    let addFiles: () -> Void
    let importFromPhotoLibrary: (() -> Void)?
    let clearFiles: () -> Void
    let startConversion: () -> Void
    let cancelConversion: () -> Void
}

extension FocusedValues {
    @Entry var converterCommandActions: ConverterCommandActions?
}

struct ConverterCommands: Commands {
    @FocusedValue(\.converterCommandActions) private var actions

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Add Files") {
                actions?.addFiles()
            }
            .keyboardShortcut("o", modifiers: [.command])
            .disabled(!(actions?.canAddFiles ?? false))

            #if os(iOS)
            Button("Add from Photo Library") {
                actions?.importFromPhotoLibrary?()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(!(actions?.canImportFromPhotoLibrary ?? false))
            #endif

            Divider()

            Button("Clear Files") {
                actions?.clearFiles()
            }
            .keyboardShortcut(.delete, modifiers: [.command, .shift])
            .disabled(!(actions?.canClearFiles ?? false))
        }

        CommandMenu("Convert") {
            Button("Start Conversion") {
                actions?.startConversion()
            }
            .keyboardShortcut(.return, modifiers: [.command])
            .disabled(!(actions?.canStartConversion ?? false))

            Button("Cancel Conversion") {
                actions?.cancelConversion()
            }
            .keyboardShortcut(".", modifiers: [.command])
            .disabled(!(actions?.isConverting ?? false))
        }

        CommandGroup(after: .sidebar) {
            Divider()

            Button(ConverterTab.video.title) {
                actions?.selectedTab.wrappedValue = .video
            }
            .keyboardShortcut("1", modifiers: [.command])
            .disabled(actions == nil)

            Button(ConverterTab.audio.title) {
                actions?.selectedTab.wrappedValue = .audio
            }
            .keyboardShortcut("2", modifiers: [.command])
            .disabled(actions == nil)

            Button(ConverterTab.image.title) {
                actions?.selectedTab.wrappedValue = .image
            }
            .keyboardShortcut("3", modifiers: [.command])
            .disabled(actions == nil)

            Button(ConverterTab.studio.title) {
                actions?.selectedTab.wrappedValue = .studio
            }
            .keyboardShortcut("4", modifiers: [.command])
            .disabled(actions == nil)

            Button(ConverterTab.about.title) {
                actions?.selectedTab.wrappedValue = .about
            }
            .keyboardShortcut("5", modifiers: [.command])
            .disabled(actions == nil)
        }
    }
}
