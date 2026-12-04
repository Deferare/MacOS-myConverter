import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#elseif os(iOS)
import PhotosUI
import UIKit
#endif

struct StudioWorkspaceView: View {
    @Bindable var model: StudioWorkspaceModel
    var tabActivationToken: Int = 0

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @FocusState private var isPromptFocused: Bool
    @State private var containerSize: CGSize = .zero
    @State private var isDropTargeted = false
    @State private var copiedFeedback = false
    @State private var exportDocument: StudioExportFileDocument?
    @State private var exportDefaultFilename: String = "Output"
    @State private var exportContentType: UTType = .data
    @State private var isExportingFile = false
    #if os(iOS)
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var isLoadingPhotos = false
    @State private var hapticRunCount = 0
    #endif

    static let studioPrimaryTint = Color(red: 0.95, green: 0.42, blue: 0.24)
    static let studioSecondaryTint = Color(red: 0.94, green: 0.28, blue: 0.54)

    static func accessibleTint(for colorScheme: ColorScheme) -> Color {
        switch colorScheme {
        case .light:
            Color(red: 0.84, green: 0.32, blue: 0.14)
        case .dark:
            Color(red: 1.00, green: 0.56, blue: 0.36)
        @unknown default:
            studioPrimaryTint
        }
    }

    private var isCompact: Bool {
        #if os(iOS)
        horizontalSizeClass == .compact
        #else
        false
        #endif
    }

    private var activeTint: Color {
        Self.accessibleTint(for: colorScheme)
    }

    // Exact empty drop stage metrics matching Video, Audio, and Image tabs on every platform.
    private var emptyDropCardMaxWidth: CGFloat {
        #if os(macOS)
        680
        #else
        isCompact ? .infinity : 660
        #endif
    }

    private var emptyDropCardHeight: CGFloat {
        #if os(macOS)
        412
        #else
        isCompact ? 344 : 400
        #endif
    }

    private var emptyStageMinHeight: CGFloat {
        #if os(macOS)
        max(420, containerSize.height - 44)
        #else
        max(isCompact ? 360 : 420, containerSize.height - (isCompact ? 72 : 84))
        #endif
    }

    private var contentHorizontalPadding: CGFloat {
        #if os(macOS)
        24
        #else
        isCompact ? 16 : 22
        #endif
    }

    private var contentTopPadding: CGFloat {
        #if os(macOS)
        12
        #else
        isCompact ? 8 : 12
        #endif
    }



    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            Group {
                if model.attachedURLs.isEmpty {
                    emptyStage
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                } else {
                    activeWorkspace
                        .frame(maxWidth: isCompact ? .infinity : 760)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }
            }
            .padding(.horizontal, contentHorizontalPadding)
            .padding(.top, contentTopPadding)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
            .animation(
                reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84),
                value: model.attachedURLs.isEmpty
            )
        }
        .scrollDismissesKeyboard(.interactively)
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - containerSize.width) > 1 || abs(newSize.height - containerSize.height) > 1 {
                containerSize = newSize
            }
        }
        .navigationTitle("Studio")
        .toolbar {
            if !model.attachedURLs.isEmpty && !model.isRunning {
                #if os(macOS)
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) {
                            model.clearFiles()
                        }
                    } label: {
                        Label("Clear Files", systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .help("Clear Files")
                    .accessibilityHint(Text("Removes all attached files from Studio."))

                    Button {
                        model.isImportingFiles = true
                    } label: {
                        Label("Add Files", systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                    .help("Add Files")
                    .accessibilityHint(Text("Opens a file picker to add media files."))
                }
                #else
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) {
                            model.clearFiles()
                        }
                    } label: {
                        Label("Clear Files", systemImage: "trash")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityLabel(Text("Clear Files"))
                    .accessibilityHint(Text("Removes all attached files from Studio."))

                    Menu {
                        Button {
                            model.isImportingPhotos = true
                        } label: {
                            Label("Photo Library", systemImage: "photo.on.rectangle")
                        }
                        Button {
                            model.isImportingFiles = true
                        } label: {
                            Label("Files", systemImage: "folder")
                        }
                    } label: {
                        Label("Add Files", systemImage: "plus")
                            .labelStyle(.iconOnly)
                    }
                    .disabled(isLoadingPhotos)
                    .accessibilityLabel(Text("Add Files"))
                    .accessibilityHint(Text("Choose media files to import."))
                }
                #endif
            }
        }
        .tint(Self.studioPrimaryTint)
        #if os(iOS)
        .background {
            LiquidGlassCanvasBackdrop(
                primaryTint: Self.studioPrimaryTint,
                secondaryTint: Self.studioSecondaryTint
            )
            .equatable()
        }
        .backgroundExtensionEffect()
        .navigationBarTitleDisplayMode(model.attachedURLs.isEmpty ? .large : .inline)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: hapticRunCount)
        .sensoryFeedback(.success, trigger: model.latestResult?.id)
        #endif
        .fileImporter(
            isPresented: $model.isImportingFiles,
            allowedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .item],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                model.addFiles(urls)
            }
        }
        #if os(iOS)
        .photosPicker(
            isPresented: $model.isImportingPhotos,
            selection: $selectedPhotoItems,
            matching: nil,
            preferredItemEncoding: .current
        )
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let items = newItems
            selectedPhotoItems = []
            isLoadingPhotos = true
            Task {
                defer { isLoadingPhotos = false }
                let urls = await IPadPhotoLibraryImporter.resolveTemporaryURLs(
                    from: items,
                    fallbackExtension: "mov"
                )
                if !urls.isEmpty {
                    model.addFiles(urls)
                }
            }
        }
        #endif
        .fileExporter(
            isPresented: $isExportingFile,
            document: exportDocument,
            contentType: exportContentType,
            defaultFilename: exportDefaultFilename
        ) { _ in
            exportDocument = nil
        }
    }

    // MARK: - State 1: Pure Morphing Lens Empty Drop Stage

    private var emptyStage: some View {
        VStack {
            StudioEmptyDropStageCard(
                tabActivationToken: tabActivationToken,
                isCompact: isCompact,
                dropCardHeight: emptyDropCardHeight,
                isDropTargeted: isDropTargeted,
                isLoadingPhotos: isLoadingPhotosFlag,
                onChooseFiles: { model.isImportingFiles = true },
                onChoosePhotos: {
                    #if os(iOS)
                    model.isImportingPhotos = true
                    #else
                    model.isImportingFiles = true
                    #endif
                }
            )
            .frame(maxWidth: emptyDropCardMaxWidth)
            .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                handleFileDrop(providers: providers)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: emptyStageMinHeight, alignment: .center)
    }

    // MARK: - State 2: Focused Interactive Studio Canvas

    private var activeWorkspace: some View {
        VStack(alignment: .leading, spacing: isCompact ? 14 : 18) {
            unifiedComposerCard

            if model.shouldDisplaySuggestions {
                suggestionPromptsList
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .top)),
                            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
                        )
                    )
            }

            if let errorMessage = model.errorMessage {
                errorGlassCard(errorMessage)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let result = model.latestResult {
                resultGlassCard(result)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82), value: model.shouldDisplaySuggestions)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.isRunning)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: model.errorMessage)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.latestResult?.id)
        .onChange(of: model.promptText) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !model.isRunning,
               model.latestResult == nil,
               model.errorMessage == nil {
                model.showsSuggestions = true
            }
        }
    }

    /// Single unified Liquid Glass surface combining visual Media Stage + Morphing Command Dock.
    private var unifiedComposerCard: some View {
        LiquidGlassSurfaceCard(
            tint: Self.studioPrimaryTint,
            secondaryTint: Self.studioSecondaryTint,
            cornerRadius: isCompact ? 24 : 28,
            contentPadding: 0,
            isDropTargeted: isDropTargeted
        ) {
            VStack(alignment: .leading, spacing: 0) {
                mediaStageSection
                    .padding(.horizontal, isCompact ? 16 : 20)
                    .padding(.vertical, isCompact ? 14 : 18)

                LiquidGlassHairlineDivider()

                commandComposerSection
                    .padding(.horizontal, isCompact ? 16 : 20)
                    .padding(.vertical, isCompact ? 14 : 18)
            }
        }
        .scaleEffect(reduceMotion ? 1.0 : (isDropTargeted ? 1.008 : 1.0))
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isDropTargeted)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
    }

    private var mediaStageSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(batchHeaderSummary)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.attachedURLs, id: \.self) { url in
                        StudioAttachedMediaCard(
                            url: url,
                            isCompact: isCompact,
                            canRemove: !model.isRunning,
                            activeTint: activeTint,
                            onRemove: {
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                                    model.removeFile(url)
                                }
                            }
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .padding(.vertical, 2)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.attachedURLs)
            }
        }
    }

    private var batchHeaderSummary: String {
        let count = model.attachedURLs.count
        let countLabel = count == 1
            ? String(localized: "1 File")
            : String(localized: "\(count) Files")
        var kinds: [String] = []
        if model.videoCount > 0 { kinds.append(String(localized: "Video")) }
        if model.imageCount > 0 { kinds.append(String(localized: "Image")) }
        if model.audioCount > 0 { kinds.append(String(localized: "Audio")) }
        if kinds.isEmpty {
            return countLabel
        }
        return "\(countLabel) · \(kinds.joined(separator: " & "))"
    }

    private var commandComposerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(isCompact ? .subheadline.weight(.semibold) : .body.weight(.semibold))
                    .foregroundStyle(
                        (isPromptFocused || !model.promptText.isEmpty || model.isRunning)
                            ? activeTint
                            : Color.secondary
                    )
                    .frame(width: 24, height: 24)
                    .animation(.easeInOut(duration: 0.22), value: isPromptFocused)

                TextField(
                    model.attachedURLs.count == 1
                        ? "What should I do with this?"
                        : "What should I do with these?",
                    text: $model.promptText,
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(isCompact ? .body : .title3.weight(.regular))
                .lineLimit(1...4)
                .focused($isPromptFocused)
                .onSubmit {
                    triggerRunIfPossible()
                }
                .disabled(model.isRunning)
                .padding(.vertical, 4)

                runActionButton
            }

            if let status = model.statusMessage {
                HStack(spacing: 10) {
                    MorphingLensMiniBridge(
                        primaryTint: Self.studioPrimaryTint,
                        secondaryTint: Self.studioSecondaryTint,
                        isConverting: true
                    )

                    Text(status)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
    }

    private var runActionButton: some View {
        Button {
            if model.isRunning {
                model.cancelExecution()
            } else {
                triggerRunIfPossible()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: model.isRunning
                                ? [Color.orange, Self.studioPrimaryTint]
                                : (model.canRun
                                    ? [Self.studioPrimaryTint, Self.studioSecondaryTint]
                                    : [Color.secondary.opacity(0.24), Color.secondary.opacity(0.18)]),
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: isCompact ? 38 : 40, height: isCompact ? 38 : 40)
                    .shadow(
                        color: (model.canRun || model.isRunning)
                            ? Self.studioPrimaryTint.opacity(colorScheme == .dark ? 0.42 : 0.28)
                            : .clear,
                        radius: 10,
                        y: 4
                    )

                Image(systemName: model.isRunning ? "stop.fill" : "arrow.up")
                    .font(.system(size: model.isRunning ? 13 : 16, weight: .bold))
                    .foregroundStyle(model.canRun || model.isRunning ? Color.white : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.92))
        .disabled(!model.canRun && !model.isRunning)
        .accessibilityLabel(Text(model.isRunning ? "Cancel" : "Run"))
    }

    // MARK: - Contextual Natural-Language Prompt Suggestions (Pure Text, Single Column)

    private var suggestionPromptsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(model.dynamicSuggestions.enumerated()), id: \.element.id) { index, item in
                StudioPromptSuggestionRow(
                    prompt: item.prompt,
                    siriHint: item.siriHint,
                    accentTint: activeTint
                ) {
                    #if os(iOS)
                    hapticRunCount += 1
                    #endif
                    isPromptFocused = false
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                        model.runSuggestion(item)
                    }
                }

                if index < model.dynamicSuggestions.count - 1 {
                    LiquidGlassHairlineDivider(leadingInset: 12)
                        .opacity(0.65)
                }
            }
        }
        .padding(.horizontal, isCompact ? 4 : 8)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: model.dynamicSuggestions)
    }

    // MARK: - Error Glass Card

    private func errorGlassCard(_ message: String) -> some View {
        LiquidGlassSurfaceCard(
            tint: .red,
            secondaryTint: Self.studioPrimaryTint,
            cornerRadius: 20,
            contentPadding: 15,
            tracksPointerCatchlight: false
        ) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.body)
                    .foregroundStyle(.red)

                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 6)

                Button {
                    withAnimation(.easeOut(duration: 0.20)) {
                        model.errorMessage = nil
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Result Glass Card (With Real Output Thumbnails & Chained Workflow)

    private func resultGlassCard(_ result: StudioExecutionResult) -> some View {
        LiquidGlassSurfaceCard(
            tint: .green,
            secondaryTint: Self.studioSecondaryTint,
            cornerRadius: isCompact ? 22 : 24,
            contentPadding: isCompact ? 16 : 20
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Image(systemName: result.systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)

                    Text(result.actionLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                            model.dismissResult()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Dismiss result"))
                }

                Text(result.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let textOutput = result.textOutput, !textOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView {
                            Text(textOutput)
                                .font(.system(.callout, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 190)
                        .padding(12)
                        .background {
                            LiquidGlassControlSurface(cornerRadius: 14)
                        }

                        HStack {
                            Spacer()
                            Button {
                                copyToClipboard(textOutput)
                            } label: {
                                Label(
                                    copiedFeedback ? "Copied" : "Copy Text",
                                    systemImage: copiedFeedback ? "checkmark" : "doc.on.doc"
                                )
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }

                if !result.outputFiles.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(result.outputFiles) { file in
                            HStack(spacing: 12) {
                                StudioMediaThumbnailView(
                                    url: file.url,
                                    size: CGSize(width: 54, height: 54),
                                    cornerRadius: 12,
                                    accentTint: activeTint
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(file.filename)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        Text(file.fileExtension)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(activeTint)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(activeTint.opacity(0.14), in: Capsule())

                                        if let bytes = file.sizeBytes {
                                            Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }

                                Spacer(minLength: 8)

                                GlassEffectContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button {
                                            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                                                model.useOutputAsInput([file.url])
                                            }
                                        } label: {
                                            Image(systemName: "arrow.uturn.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(activeTint)
                                                .frame(width: 30, height: 30)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Use this output as next input")

                                        ShareLink(item: file.url) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 30, height: 30)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())

                                        Button {
                                            prepareExport(for: file)
                                        } label: {
                                            Image(systemName: "square.and.arrow.down")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 30, height: 30)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Save copy")

                                        #if os(macOS)
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([file.url])
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 30, height: 30)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Reveal in Finder")
                                        #endif
                                    }
                                }
                            }
                            .padding(10)
                            .background {
                                LiquidGlassControlSurface(cornerRadius: 16)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var isLoadingPhotosFlag: Bool {
        #if os(iOS)
        isLoadingPhotos
        #else
        false
        #endif
    }

    private func triggerRunIfPossible() {
        guard model.canRun else { return }
        #if os(iOS)
        hapticRunCount += 1
        #endif
        isPromptFocused = false
        model.runPrompt()
    }


    private func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private func prepareExport(for file: StudioOutputFile) {
        guard let data = try? Data(contentsOf: file.url) else { return }
        let ext = file.url.pathExtension.lowercased()
        exportContentType = StudioExportFileDocument.preferredExportType(forExtension: ext)
        exportDefaultFilename = file.filename
        exportDocument = StudioExportFileDocument(data: data)
        isExportingFile = true
    }

    private func handleFileDrop(providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let resolvedURL: URL?
                if let url = item as? URL {
                    resolvedURL = url
                } else if let data = item as? Data {
                    resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    resolvedURL = nil
                }
                guard let resolvedURL else { return }
                Task { @MainActor in
                    model.addFiles([resolvedURL])
                }
            }
        }
        return accepted
    }
}

// MARK: - Isolated Interactive Morphing Lens Empty Drop Stage

/// Isolates 120Hz pointer/Pencil hover catchlight and optical parallax so empty-state interactivity
/// matches Video, Audio, and Image tabs without invalidating the parent ScrollView.
private struct StudioEmptyDropStageCard: View {
    let tabActivationToken: Int
    let isCompact: Bool
    let dropCardHeight: CGFloat
    let isDropTargeted: Bool
    let isLoadingPhotos: Bool
    let onChooseFiles: () -> Void
    let onChoosePhotos: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverLocation: CGPoint?
    @State private var cardSize: CGSize = .zero
    #if os(macOS)
    @State private var isPointingHandActive = false
    #endif

    private var isHovered: Bool {
        hoverLocation != nil
    }

    private var hoverUnitPoint: UnitPoint? {
        guard !reduceMotion, let loc = hoverLocation, cardSize.width > 0, cardSize.height > 0 else {
            return nil
        }
        return UnitPoint(
            x: min(max(loc.x / cardSize.width, 0), 1),
            y: min(max(loc.y / cardSize.height, 0), 1)
        )
    }

    private var pointerParallax: CGSize {
        guard !reduceMotion, let unit = hoverUnitPoint else {
            return .zero
        }
        return CGSize(
            width: (unit.x - 0.5) * 18,
            height: (unit.y - 0.5) * 12
        )
    }

    var body: some View {
        let titleKey: LocalizedStringKey = isDropTargeted ? "Drop to Import" : "Drop Media for Studio"
        #if os(macOS)
        let subtitleKey: LocalizedStringKey = isDropTargeted
            ? "Release to attach files and run any task."
            : "Drop files here or click to browse for any task."
        #else
        let subtitleKey: LocalizedStringKey = isDropTargeted
            ? "Release to attach files and run any task."
            : "Drop files here or tap the button above to start."
        #endif

        #if os(macOS)
        Button(action: onChooseFiles) {
            cardSurface(titleKey: titleKey, subtitleKey: subtitleKey)
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.0, pressedScale: 0.986))
        #else
        cardSurface(titleKey: titleKey, subtitleKey: subtitleKey)
        #endif
    }

    private func cardSurface(
        titleKey: LocalizedStringKey,
        subtitleKey: LocalizedStringKey
    ) -> some View {
        LiquidGlassSurfaceCard(
            tint: StudioWorkspaceView.studioPrimaryTint,
            secondaryTint: StudioWorkspaceView.studioSecondaryTint,
            cornerRadius: isCompact ? 26 : 28,
            contentPadding: 0,
            isDropTargeted: isDropTargeted,
            isHovered: isHovered,
            hoverUnitPoint: hoverUnitPoint,
            tracksPointerCatchlight: false
        ) {
            VStack(spacing: isCompact ? 20 : 22) {
                emblemControl

                VStack(spacing: 6) {
                    Text(titleKey)
                        .font((isCompact ? Font.headline : Font.title3).weight(.semibold))
                        .foregroundStyle(.primary)

                    Text(subtitleKey)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(isCompact ? 2 : 1)
                        .minimumScaleFactor(0.88)
                }
                #if os(iOS)
                .padding(.horizontal, 12)
                #endif

                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StudioWorkspaceView.accessibleTint(for: colorScheme))

                    Text(SmartPresetAssistant.availability == .available ? "Apple Intelligence & Siri Ready" : "On-Device & Siri Ready")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tertiary)
                        .tracking(0.2)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, isCompact ? 24 : 36)
            .padding(.vertical, isCompact ? 36 : 40)
            .frame(maxWidth: .infinity)
            .frame(height: dropCardHeight)
            .overlay {
                if let unit = hoverUnitPoint {
                    RadialGradient(
                        colors: [
                            StudioWorkspaceView.studioPrimaryTint.opacity(colorScheme == .dark ? 0.16 : 0.09),
                            StudioWorkspaceView.studioSecondaryTint.opacity(colorScheme == .dark ? 0.065 : 0.035),
                            .clear
                        ],
                        center: unit,
                        startRadius: 10,
                        endRadius: 270
                    )
                    .allowsHitTesting(false)
                }
            }
        }
        .scaleEffect(reduceMotion ? 1.0 : (isDropTargeted ? 1.016 : (isHovered ? 1.01 : 1.0)))
        .contentShape(RoundedRectangle(cornerRadius: isCompact ? 26 : 28, style: .continuous))
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { newSize in
            if abs(newSize.width - cardSize.width) > 1 || abs(newSize.height - cardSize.height) > 1 {
                cardSize = newSize
            }
        }
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case let .active(location):
                hoverLocation = location
                #if os(macOS)
                if !isPointingHandActive {
                    NSCursor.pointingHand.push()
                    isPointingHandActive = true
                }
                #endif
            case .ended:
                withAnimation(.spring(response: 0.36, dampingFraction: 0.78)) {
                    hoverLocation = nil
                }
                #if os(macOS)
                if isPointingHandActive {
                    NSCursor.pop()
                    isPointingHandActive = false
                }
                #endif
            }
        }
        #if os(macOS)
        .onDisappear {
            if isPointingHandActive {
                NSCursor.pop()
                isPointingHandActive = false
            }
        }
        #endif
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.76), value: isDropTargeted)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isHovered)
    }

    @ViewBuilder
    private var emblemControl: some View {
        let emblem = MorphingLensHeroEmblem(
            primaryTint: StudioWorkspaceView.studioPrimaryTint,
            secondaryTint: StudioWorkspaceView.studioSecondaryTint,
            customReactionSymbol: "sparkles",
            customReactionTint: StudioWorkspaceView.accessibleTint(for: colorScheme),
            activationTrigger: tabActivationToken,
            isDropTargeted: isDropTargeted,
            isHovered: isHovered,
            pointerParallax: pointerParallax,
            scale: isCompact ? 0.98 : 1.08
        )

        #if os(iOS)
        Menu {
            Button {
                onChoosePhotos()
            } label: {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }

            Button {
                onChooseFiles()
            } label: {
                Label("Files", systemImage: "folder")
            }
        } label: {
            emblem
                .contentShape(.interaction, Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .hoverEffectDisabled()
        .disabled(isLoadingPhotos)
        .accessibilityLabel(Text("Add Media"))
        .accessibilityHint(Text("Choose files or photos to open in Studio."))
        #else
        emblem
        #endif
    }
}

// MARK: - Visual Media Stage Components (Thumbnails & Metadata)

/// High-resolution QuickLook thumbnail tile with luminous Liquid Glass fallback for audio/text/documents.
private struct StudioMediaThumbnailView: View {
    let url: URL
    let size: CGSize
    let cornerRadius: CGFloat
    let accentTint: Color
    var durationBadge: String? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnail: CGImage?

    private var fallbackSymbol: String {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return "doc.richtext.fill" }
        if ext == "srt" || ext == "txt" { return "captions.bubble.fill" }
        if ContentViewModelSupport.isImageInputURL(url) { return "photo.fill" }
        if ContentViewModelSupport.isAudioInputURL(url) { return "waveform" }
        return "film.fill"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        ZStack {
            if let thumbnail {
                Image(decorative: thumbnail, scale: displayScale)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [accentTint.opacity(0.26), StudioWorkspaceView.studioSecondaryTint.opacity(0.18)]
                        : [accentTint.opacity(0.16), StudioWorkspaceView.studioSecondaryTint.opacity(0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Image(systemName: fallbackSymbol)
                    .font(.system(size: min(size.width, size.height) * 0.34, weight: .semibold))
                    .foregroundStyle(accentTint)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(alignment: .bottomTrailing) {
            if let durationBadge, !durationBadge.isEmpty {
                Text(durationBadge)
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.62), in: Capsule())
                    .padding(5)
            }
        }
        .overlay {
            shape.strokeBorder(
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [.white.opacity(0.28), .white.opacity(0.06)]
                        : [.white.opacity(0.90), .black.opacity(0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 6, y: 3)
        .task(id: url) {
            let scale = max(displayScale, 2)
            if let cached = QuickLookThumbnailProviderService.shared.cachedThumbnail(
                for: url,
                size: size,
                scale: scale
            ) {
                thumbnail = cached
                return
            }
            thumbnail = await QuickLookThumbnailProviderService.shared.makeThumbnail(
                for: url,
                size: size,
                scale: scale
            )
        }
    }
}

/// Minimal, icon-free interactive natural-language suggestion line with tactile hover & press motion.
private struct StudioPromptSuggestionRow: View {
    let prompt: String
    let siriHint: String
    let accentTint: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(prompt)
                .font(.subheadline)
                .foregroundStyle(isHovered ? .primary : .secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .offset(x: (!reduceMotion && isHovered) ? 5 : 0)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isHovered
                                ? accentTint.opacity(colorScheme == .dark ? 0.14 : 0.08)
                                : Color.clear
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.0, pressedScale: 0.985))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                isHovered = hovering
            }
        }
        .help("Siri: \(siriHint)")
        #endif
    }
}

/// Compact visual thumbnail card used in the horizontal media strip for attached files.
private struct StudioAttachedMediaCard: View {
    let url: URL
    let isCompact: Bool
    let canRemove: Bool
    let activeTint: Color
    let onRemove: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var metadata: FileRowMetadataLoader.SourceMetadata?
    @State private var isHovered = false

    private var formatLabel: String {
        let ext = url.pathExtension.uppercased()
        return ext.isEmpty ? "FILE" : ext
    }

    private var compactSpec: String? {
        if let bytes = metadata?.sizeBytes {
            return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
        return metadata?.dimensionsText
    }

    var body: some View {
        let cardWidth: CGFloat = isCompact ? 116 : 132
        let thumbHeight: CGFloat = isCompact ? 68 : 76

        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                StudioMediaThumbnailView(
                    url: url,
                    size: CGSize(width: cardWidth, height: thumbHeight),
                    cornerRadius: 14,
                    accentTint: activeTint,
                    durationBadge: metadata?.durationText
                )

                HStack(alignment: .top) {
                    Text(formatLabel)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())

                    Spacer(minLength: 4)

                    if canRemove {
                        Button(action: onRemove) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(.black.opacity(0.55), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Remove \(url.lastPathComponent)"))
                    }
                }
                .padding(6)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let compactSpec {
                    Text(compactSpec)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: cardWidth)
        .scaleEffect(reduceMotion ? 1.0 : (isHovered ? 1.025 : 1.0))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.76)) {
                isHovered = hovering
            }
        }
        #endif
        .task(id: url) {
            metadata = await FileRowMetadataLoader.loadSourceMetadata(for: url)
        }
    }
}

// MARK: - FileDocument Wrapper for Native Save/Export

struct StudioExportFileDocument: FileDocument {
    static let supportedExportTypes: [UTType] = {
        var types: [UTType] = [
            .pdf,
            .mpeg4Movie, .quickTimeMovie, .movie, .video, .gif,
            .png, .jpeg, .webP, .heic, .tiff, .image,
            .mp3, .mpeg4Audio, .wav, .aiff, .audio,
            .plainText, .utf8PlainText,
            .data, .item
        ]
        for ext in ["mkv", "webm", "avif", "flac", "opus", "srt"] {
            if let ut = UTType(filenameExtension: ext), !types.contains(ut) {
                types.append(ut)
            }
        }
        return types
    }()

    static var readableContentTypes: [UTType] { supportedExportTypes }
    static var writableContentTypes: [UTType] { supportedExportTypes }

    static func preferredExportType(forExtension ext: String) -> UTType {
        switch ext.lowercased() {
        case "pdf": return .pdf
        case "mp4", "m4v": return .mpeg4Movie
        case "mov": return .quickTimeMovie
        case "gif": return .gif
        case "png": return .png
        case "jpg", "jpeg": return .jpeg
        case "webp": return .webP
        case "heic", "heif": return .heic
        case "tif", "tiff": return .tiff
        case "mp3": return .mp3
        case "m4a", "aac": return .mpeg4Audio
        case "wav": return .wav
        case "aif", "aiff": return .aiff
        case "txt": return .plainText
        default:
            if let resolved = UTType(filenameExtension: ext),
               supportedExportTypes.contains(resolved) {
                return resolved
            }
            return .data
        }
    }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
