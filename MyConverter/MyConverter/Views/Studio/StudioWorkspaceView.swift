import AppIntents
import AVFoundation
import CoreGraphics
import Foundation
#if canImport(ImagePlayground)
import ImagePlayground
#endif
import QuickLook
import Speech
import SwiftUI
#if canImport(Translation)
import Translation
#endif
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
    #if canImport(ImagePlayground)
    @Environment(\.supportsImagePlayground) private var supportsImagePlayground
    #endif

    @AppStorage("StudioSiriTipVisibleV1") private var isSiriTipVisible = true
    @FocusState private var isPromptFocused: Bool
    @State private var containerSize: CGSize = .zero
    @State private var isDropTargeted = false
    @State private var copiedFeedback = false
    @State private var exportDocument: StudioExportFileDocument?
    @State private var exportDefaultFilename: String = "Output"
    @State private var exportContentType: UTType = .data
    @State private var isExportingFile = false
    @State private var previewURL: URL?
    @State private var isBundlingZIP = false
    @State private var isStepTraceExpanded = true
    @State private var speechSynthesizer = AVSpeechSynthesizer()
    @State private var isSpeakingText = false
    @State private var isImagePlaygroundPresented = false
    @State private var isShowingTranslation = false
    @State private var translationSourceText = ""
    @State private var voiceController = StudioVoiceCommandController()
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



    private var showsActiveWorkspace: Bool {
        !model.attachedURLs.isEmpty
            || model.isRunning
            || model.latestResult != nil
            || model.errorMessage != nil
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            Group {
                if !showsActiveWorkspace {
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
                value: showsActiveWorkspace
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

                    #if canImport(ImagePlayground)
                    if supportsImagePlayground {
                        Button {
                            isImagePlaygroundPresented = true
                        } label: {
                            Label("Image Playground", systemImage: "apple.image.playground")
                                .labelStyle(.iconOnly)
                        }
                        .help("Create or restyle artwork with Apple Intelligence Image Playground")
                    }
                    #endif

                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
                            .labelStyle(.iconOnly)
                    }
                    .help("Paste image, file, or text from clipboard")
                    .accessibilityHint(Text("Imports copied files, screenshots, or text into Studio."))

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
                        #if canImport(ImagePlayground)
                        if supportsImagePlayground {
                            Button {
                                isImagePlaygroundPresented = true
                            } label: {
                                Label("Image Playground", systemImage: "apple.image.playground")
                            }
                        }
                        #endif
                        Button {
                            pasteFromClipboard()
                        } label: {
                            Label("Paste from Clipboard", systemImage: "doc.on.clipboard")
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
            allowedContentTypes: [.movie, .video, .audiovisualContent, .image, .audio, .pdf, .zip, .plainText, .json, .commaSeparatedText, .item],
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
        .quickLookPreview($previewURL)
        #if canImport(ImagePlayground)
        .modifier(
            StudioImagePlaygroundSheetModifier(
                isPresented: $isImagePlaygroundPresented,
                concepts: model.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? []
                    : [.text(model.promptText.trimmingCharacters(in: .whitespacesAndNewlines))],
                sourceImageURL: model.attachedURLs.first(where: { ContentViewModelSupport.isImageInputURL($0) })
            ) { generatedURL in
                let dir = URL.temporaryDirectory.appending(path: "StudioPlayground", directoryHint: .isDirectory)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
                let ext = generatedURL.pathExtension.isEmpty ? "png" : generatedURL.pathExtension
                let dest = dir.appending(path: "ImagePlayground_\(UUID().uuidString.prefix(6)).\(ext)", directoryHint: .notDirectory)
                if (try? FileManager.default.copyItem(at: generatedURL, to: dest)) != nil {
                    model.addFiles([dest])
                } else {
                    model.addFiles([generatedURL])
                }
            }
        )
        #endif
        #if canImport(Translation)
        .translationPresentation(
            isPresented: $isShowingTranslation,
            text: translationSourceText
        )
        #endif
        .task(id: tabActivationToken) {
            StudioAgentRunner.prewarmSession()
        }
        .userActivity(
            StudioSpotlightFileIndexer.onscreenActivityType,
            element: model.primaryOnscreenFileEntity
        ) { entity, activity in
            activity.title = entity.fileName
            activity.appEntityIdentifier = EntityIdentifier(for: entity)
        }
        .onChange(of: model.latestResult?.id) { _, _ in
            stopSpeakingText()
            isStepTraceExpanded = true
        }
        .onDisappear {
            stopSpeakingText()
            voiceController.stopListening()
        }
        #if os(macOS)
        .onPasteCommand(of: [.fileURL, .image, .plainText]) { _ in
            if !model.isRunning {
                pasteFromClipboard()
            }
        }
        #endif
    }

    // MARK: - State 1: Pure Morphing Lens Empty Drop Stage

    private var emptyStage: some View {
        VStack(spacing: 16) {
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

            SiriTipView(intent: RunStudioAgentIntent(), isVisible: $isSiriTipVisible)
                .siriTipViewStyle(.automatic)
                .frame(maxWidth: emptyDropCardMaxWidth)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: emptyStageMinHeight, alignment: .center)
    }

    // MARK: - State 2: Focused Interactive Studio Canvas

    private var activeWorkspace: some View {
        VStack(alignment: .leading, spacing: isCompact ? 14 : 18) {
            unifiedComposerCard

            if model.isRunning || model.latestResult != nil {
                executionActivityGlassCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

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
               !model.hasExecutedInSession,
               !model.isRunning,
               model.latestResult == nil,
               model.errorMessage == nil {
                model.showsSuggestions = true
            }
        }
        .onChange(of: model.isRunning) { _, running in
            if running {
                isPromptFocused = false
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
                if !model.attachedURLs.isEmpty {
                    mediaStageSection
                        .padding(.horizontal, isCompact ? 16 : 20)
                        .padding(.vertical, isCompact ? 14 : 18)

                    LiquidGlassHairlineDivider()
                }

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
                            onPreview: {
                                previewURL = url
                            },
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
        if model.pdfCount > 0 { kinds.append(String(localized: "PDF")) }
        if model.textDocumentCount > 0 { kinds.append(String(localized: "Text")) }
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
                    .symbolEffect(.pulse, options: .repeating, isActive: model.isRunning && !reduceMotion)
                    .frame(width: 24, height: 24)
                    .animation(.easeInOut(duration: 0.22), value: isPromptFocused)

                TextField(
                    model.attachedURLs.isEmpty
                        ? "Ask Studio anything, or drop files above…"
                        : (model.attachedURLs.count == 1
                            ? "What should I do with this?"
                            : "What should I do with these?"),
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
                #if os(iOS)
                .foregroundStyle(model.isRunning ? Color.secondary : Color.primary)
                .opacity(model.isRunning ? 0.55 : 1.0)
                .animation(.easeInOut(duration: 0.2), value: model.isRunning)
                #endif
                .padding(.vertical, 4)

                if !model.isRunning
                    && !model.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && SmartPresetAssistant.availability == .available {
                    Button {
                        model.enhanceCurrentPrompt()
                    } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(activeTint)
                            .symbolEffect(.pulse, options: .repeating, isActive: model.isEnhancingPrompt && !reduceMotion)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .disabled(model.isEnhancingPrompt)
                    .help("Enhance prompt with Apple Intelligence")
                    .accessibilityLabel(Text("Enhance prompt with Apple Intelligence"))
                }

                if !model.isRunning && (!model.pinnedPrompts.isEmpty || !model.resultHistory.isEmpty) {
                    Menu {
                        if !model.pinnedPrompts.isEmpty {
                            Section("Pinned Siri Recipes") {
                                ForEach(model.pinnedPrompts.prefix(6), id: \.self) { recipe in
                                    Button {
                                        model.promptText = recipe
                                        isPromptFocused = true
                                    } label: {
                                        Label(recipe, systemImage: "pin.fill")
                                    }
                                }
                            }
                        }
                        let recentPrompts = model.resultHistory.compactMap(\.sourcePrompt).filter { !$0.isEmpty }
                        if !recentPrompts.isEmpty {
                            Section("Recent Prompts") {
                                ForEach(Array(recentPrompts.prefix(6).enumerated()), id: \.offset) { _, past in
                                    Button {
                                        model.promptText = past
                                        isPromptFocused = true
                                    } label: {
                                        Label(past, systemImage: "clock")
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .help("Pinned recipes & recent prompts")
                    .accessibilityLabel(Text("Pinned recipes and recent prompts"))
                }

                if !model.isRunning {
                    Button {
                        if voiceController.isListening {
                            voiceController.stopListening()
                        } else {
                            voiceController.startListening { transcript in
                                model.promptText = transcript
                            }
                        }
                    } label: {
                        Image(systemName: voiceController.isListening ? "waveform" : "mic.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(voiceController.isListening ? Color.white : Color.secondary)
                            .symbolEffect(.variableColor.iterative, isActive: voiceController.isListening && !reduceMotion)
                            .frame(width: 32, height: 32)
                            .background(
                                voiceController.isListening
                                    ? AnyShapeStyle(activeTint)
                                    : AnyShapeStyle(Color.clear),
                                in: Circle()
                            )
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(voiceController.isListening ? "Stop voice command" : "Speak a natural-language command on-device")
                    .accessibilityLabel(Text(voiceController.isListening ? "Stop voice command" : "Voice command"))
                }

                runActionButton
            }

            if let voiceError = voiceController.errorMessage, !voiceError.isEmpty {
                Text(voiceError)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Persistent Execution Activity Glass Card (Live Timeline -> Completed Summary)

    private var executionActivityGlassCard: some View {
        let isRunning = model.isRunning
        let displayedSteps: [StudioLiveStep] = {
            if isRunning {
                return model.liveStepTrace
            }
            guard let result = model.latestResult else { return [] }
            if !result.stepTrace.isEmpty {
                return result.stepTrace
            }
            return [
                StudioLiveStep(
                    label: result.actionLabel,
                    detail: result.summary,
                    systemImage: result.systemImage,
                    durationSeconds: result.totalDurationSeconds,
                    outputCount: result.outputFiles.count
                )
            ]
        }()

        return LiquidGlassSurfaceCard(
            tint: isRunning ? Self.studioPrimaryTint : .green,
            secondaryTint: Self.studioSecondaryTint,
            cornerRadius: isCompact ? 22 : 24,
            contentPadding: isCompact ? 16 : 20,
            tracksPointerCatchlight: false
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    if isRunning {
                        MorphingLensMiniBridge(
                            primaryTint: Self.studioPrimaryTint,
                            secondaryTint: Self.studioSecondaryTint,
                            isConverting: true
                        )
                    } else {
                        ZStack {
                            Circle()
                                .fill(Color.green.opacity(0.16))
                                .frame(width: 28, height: 28)
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        if isRunning {
                            Text(model.liveStepTrace.isEmpty ? "Working in Studio" : "Step \(model.liveStepTrace.count + 1) in progress")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)

                            if let started = model.executionStartedAt {
                                TimelineView(.periodic(from: started, by: 0.2)) { timeline in
                                    let elapsed = max(0, timeline.date.timeIntervalSince(started))
                                    Text(String(format: "%.1fs elapsed", elapsed))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Text(displayedSteps.count == 1 ? "Completed 1 step" : "Completed \(displayedSteps.count) steps")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)

                            if let totalDuration = model.latestResult?.totalDurationSeconds {
                                Text(String(format: "%.1fs elapsed", totalDuration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if !isRunning {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                isStepTraceExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isStepTraceExpanded ? 0 : -90))
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .accessibilityLabel(Text(isStepTraceExpanded ? "Collapse steps" : "Expand steps"))
                    }
                }

                if isRunning || isStepTraceExpanded {
                    LiquidGlassHairlineDivider()

                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(displayedSteps) { step in
                            liveStepRow(step)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if isRunning {
                            if let plan = model.livePlanSummary, !plan.isEmpty {
                                HStack(alignment: .center, spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(activeTint)
                                    Text(plan)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(activeTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            if !model.livePlannedSteps.isEmpty {
                                let completedCount = model.liveStepTrace.count
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(Array(model.livePlannedSteps.enumerated()), id: \.offset) { idx, label in
                                        let isDone = idx < completedCount
                                        let isActive = idx == completedCount
                                        HStack(spacing: 7) {
                                            Image(systemName: isDone ? "checkmark.circle.fill" : (isActive ? "circle.inset.filled" : "circle"))
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(isDone ? Color.green : (isActive ? activeTint : Color.secondary.opacity(0.55)))
                                            Text(label)
                                                .font(.caption.weight(isActive ? .semibold : .regular))
                                                .foregroundStyle(isDone ? .secondary : (isActive ? .primary : .tertiary))
                                                .strikethrough(isDone, color: .secondary.opacity(0.6))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            HStack(alignment: .center, spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(activeTint.opacity(0.18))
                                        .frame(width: 22, height: 22)
                                    Circle()
                                        .fill(activeTint)
                                        .frame(width: 8, height: 8)
                                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                                }

                                Text(model.statusMessage ?? String(localized: "Thinking with Apple Intelligence…"))
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .contentTransition(.numericText())

                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 2)

                            if !model.streamingTextOutput.isEmpty {
                                ScrollView {
                                    Text(model.streamingTextOutput)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxHeight: 160)
                                .padding(10)
                                .background {
                                    LiquidGlassControlSurface(cornerRadius: 12)
                                }
                                .transition(.opacity)
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: displayedSteps.count)
                }
            }
        }
    }

    private func liveStepRow(_ step: StudioLiveStep) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.green)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: step.systemImage)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(activeTint)

                    Text(step.label)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if step.outputCount > 0 {
                        Text(step.outputCount == 1 ? "1 file" : "\(step.outputCount) files")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(activeTint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(activeTint.opacity(0.12), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    if let dur = step.durationSeconds {
                        Text(String(format: "%.1fs", dur))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }

                Text(step.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel(Text(model.isRunning ? "Cancel" : "Run"))
    }

    // MARK: - Contextual Natural-Language Prompt Suggestions (Pure Text, Single Column)

    private var suggestionPromptsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !model.pinnedPrompts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.pinnedPrompts, id: \.self) { savedPrompt in
                            Button {
                                #if os(iOS)
                                hapticRunCount += 1
                                #endif
                                isPromptFocused = false
                                model.runFollowUpPrompt(savedPrompt)
                            } label: {
                                Text(savedPrompt)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(activeTint)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(activeTint.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    model.runFollowUpPrompt(savedPrompt)
                                } label: {
                                    Label("Run Recipe", systemImage: "play.fill")
                                }
                                Button(role: .destructive) {
                                    model.togglePinPrompt(savedPrompt)
                                } label: {
                                    Label("Remove Recipe", systemImage: "bookmark.slash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }

            ForEach(Array(model.displayedSuggestions.enumerated()), id: \.element.id) { index, item in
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

                if index < model.displayedSuggestions.count - 1 {
                    LiquidGlassHairlineDivider(leadingInset: 12)
                        .opacity(0.65)
                }
            }
        }
        .padding(.horizontal, isCompact ? 4 : 8)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84), value: model.displayedSuggestions)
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

                    if let activePrompt = model.lastExecutedPrompt, !activePrompt.isEmpty {
                        let pinned = model.isPromptPinned(activePrompt)
                        Button {
                            model.togglePinPrompt(activePrompt)
                        } label: {
                            Image(systemName: pinned ? "bookmark.fill" : "bookmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(pinned ? activeTint : .secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help(pinned ? "Remove saved recipe" : "Save prompt as reusable Studio & Siri recipe")
                        .accessibilityLabel(Text(pinned ? "Remove saved recipe" : "Save recipe"))
                    }

                    if let totalDur = result.totalDurationSeconds {
                        Text(String(format: "%.1fs", totalDur))
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.10), in: Capsule())
                    }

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
                    let isCodeLike = result.actionLabel.localizedCaseInsensitiveContains("SRT")
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView {
                            Text(textOutput)
                                .font(isCodeLike ? .system(.callout, design: .monospaced) : .callout)
                                .textSelection(.enabled)
                                .writingToolsBehavior(.complete)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 220)
                        .padding(12)
                        .background {
                            LiquidGlassControlSurface(cornerRadius: 14)
                        }

                        HStack(spacing: 8) {
                            Button {
                                toggleSpeakText(textOutput)
                            } label: {
                                Label(
                                    isSpeakingText ? "Stop" : "Speak",
                                    systemImage: isSpeakingText ? "stop.fill" : "speaker.wave.2"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSpeakingText ? activeTint : .primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            #if canImport(Translation)
                            Button {
                                translationSourceText = textOutput
                                isShowingTranslation = true
                            } label: {
                                Label("Translate", systemImage: "translate")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            #endif

                            Spacer()

                            Button {
                                exportTextAsPDF(title: result.actionLabel, content: textOutput)
                            } label: {
                                Label("Save PDF", systemImage: "doc.richtext")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                exportTextAsMarkdown(title: result.actionLabel, content: textOutput)
                            } label: {
                                Label("Save .md", systemImage: "square.and.arrow.down")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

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
                                Button {
                                    previewURL = file.url
                                } label: {
                                    StudioMediaThumbnailView(
                                        url: file.url,
                                        size: CGSize(width: 54, height: 54),
                                        cornerRadius: 12,
                                        accentTint: activeTint
                                    )
                                }
                                .buttonStyle(.plain)
                                .help("Quick Look preview")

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
                            .draggable(file.url)
                        }

                        if result.outputFiles.count >= 2 {
                            HStack(spacing: 8) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                        model.useOutputAsInput(result.outputFiles.map(\.url))
                                    }
                                } label: {
                                    Label(
                                        "Continue with All \(result.outputFiles.count)",
                                        systemImage: "arrow.uturn.up"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(activeTint)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                Spacer(minLength: 8)

                                Button {
                                    saveAllOutputsAsZIP(result.outputFiles)
                                } label: {
                                    Label(
                                        isBundlingZIP ? "Zipping…" : "Save All as ZIP",
                                        systemImage: "doc.zipper"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .disabled(isBundlingZIP)
                            }
                            .padding(.top, 2)
                        }
                    }
                }

                let followUps = model.contextualFollowUpPrompts(for: result)
                if !followUps.isEmpty && !model.isRunning {
                    LiquidGlassHairlineDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(activeTint)
                            Text("Suggested Next")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(followUps, id: \.self) { nextPrompt in
                                    Button {
                                        #if os(iOS)
                                        hapticRunCount += 1
                                        #endif
                                        isPromptFocused = false
                                        model.runFollowUpPrompt(nextPrompt)
                                    } label: {
                                        Text(nextPrompt)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .glassEffect(.regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                if model.resultHistory.count >= 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(model.resultHistory.enumerated()), id: \.element.id) { idx, item in
                                let isCurrent = (item.id == result.id)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                        model.selectResultFromHistory(item)
                                    }
                                } label: {
                                    Text("\(idx + 1). \(item.actionLabel)")
                                        .font(.caption2.weight(isCurrent ? .semibold : .medium))
                                        .foregroundStyle(isCurrent ? activeTint : .secondary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(
                                            isCurrent ? activeTint.opacity(0.14) : Color.secondary.opacity(0.08),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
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
        voiceController.stopListening()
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

    private func exportTextAsMarkdown(title: String, content: String) {
        guard let data = content.data(using: .utf8) else { return }
        let cleanTitle = title
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        let filename = (cleanTitle.isEmpty ? "StudioNote" : cleanTitle) + ".md"
        exportContentType = StudioExportFileDocument.preferredExportType(forExtension: "md")
        exportDefaultFilename = filename
        exportDocument = StudioExportFileDocument(data: data)
        isExportingFile = true
    }

    private func exportTextAsPDF(title: String, content: String) {
        if let pdfOutput = try? StudioAdvancedEngines.createTextPDF(title: title, content: content) {
            prepareExport(for: pdfOutput)
        }
    }

    private func toggleSpeakText(_ text: String) {
        if isSpeakingText || speechSynthesizer.isSpeaking {
            stopSpeakingText()
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let lang = StudioLanguageDetector.bcp47LanguageCode(for: trimmed)
        let utterance = AVSpeechUtterance(string: trimmed)
        utterance.voice = AVSpeechSynthesisVoice(language: lang)
        speechSynthesizer.speak(utterance)
        isSpeakingText = true
    }

    private func stopSpeakingText() {
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        isSpeakingText = false
    }

    private func saveAllOutputsAsZIP(_ files: [StudioOutputFile]) {
        guard !isBundlingZIP, !files.isEmpty else { return }
        isBundlingZIP = true
        Task {
            defer { isBundlingZIP = false }
            let intentFiles = files.map { file in
                let ext = file.url.pathExtension
                let type = UTType(filenameExtension: ext) ?? .item
                return IntentFile(fileURL: file.url, filename: file.filename, type: type)
            }
            if let zipOutput = try? await StudioAdvancedEngines.createZIPArchive(intentFiles, archiveName: "StudioOutputs") {
                prepareExport(for: zipOutput)
            }
        }
    }

    private func pasteFromClipboard() {
        let clipDir = URL.temporaryDirectory.appending(path: "StudioClipboard", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: clipDir, withIntermediateDirectories: true, attributes: nil)

        #if os(macOS)
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            model.addFiles(urls)
            return
        }
        if let image = NSImage(pasteboard: pb),
           let tiff = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let pngData = rep.representation(using: .png, properties: [:]) {
            let dest = clipDir.appending(path: "Clipboard_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            if (try? pngData.write(to: dest, options: .atomic)) != nil {
                model.addFiles([dest])
                return
            }
        }
        if let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let dest = clipDir.appending(path: "ClipboardText_\(UUID().uuidString.prefix(6)).txt", directoryHint: .notDirectory)
            if (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil {
                model.addFiles([dest])
            }
        }
        #else
        let pb = UIPasteboard.general
        if let image = pb.image, let pngData = image.pngData() {
            let dest = clipDir.appending(path: "Clipboard_\(UUID().uuidString.prefix(6)).png", directoryHint: .notDirectory)
            if (try? pngData.write(to: dest, options: .atomic)) != nil {
                model.addFiles([dest])
                return
            }
        }
        if let text = pb.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            let dest = clipDir.appending(path: "ClipboardText_\(UUID().uuidString.prefix(6)).txt", directoryHint: .notDirectory)
            if (try? text.write(to: dest, atomically: true, encoding: .utf8)) != nil {
                model.addFiles([dest])
            }
        }
        #endif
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

    private var studioIntelligenceStatusLabel: LocalizedStringKey {
        switch SmartPresetAssistant.availability {
        case .available:
            "Apple Intelligence & Siri Ready"
        case .unavailableAppleIntelligenceDisabled:
            "Enable Apple Intelligence in Settings · Siri Ready"
        case .unavailableModelNotReady:
            "Downloading Apple Intelligence Model · Siri Ready"
        case .unavailableDeviceNotEligible, .unavailableOther:
            "On-Device & Siri Ready"
        }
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
                    Image(systemName: SmartPresetAssistant.availability == .unavailableModelNotReady ? "arrow.down.circle" : "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StudioWorkspaceView.accessibleTint(for: colorScheme))

                    Text(studioIntelligenceStatusLabel)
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
    let onPreview: () -> Void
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
                Button(action: onPreview) {
                    StudioMediaThumbnailView(
                        url: url,
                        size: CGSize(width: cardWidth, height: thumbHeight),
                        cornerRadius: 14,
                        accentTint: activeTint,
                        durationBadge: metadata?.durationText
                    )
                }
                .buttonStyle(.plain)
                .help("Quick Look preview")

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

// MARK: - On-Device Live Voice Command Controller (Apple Speech + AVAudioEngine)

@MainActor
@Observable
final class StudioVoiceCommandController {
    var isListening: Bool = false
    var errorMessage: String?

    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognitionTask: SFSpeechRecognitionTask?

    func startListening(onTranscript: @escaping @MainActor (String) -> Void) {
        guard !isListening else { return }
        errorMessage = nil

        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard status == .authorized else {
                    self.errorMessage = String(localized: "Speech recognition permission is required for voice commands.")
                    return
                }
                self.beginAudioCapture(onTranscript: onTranscript)
            }
        }
    }

    private func beginAudioCapture(onTranscript: @escaping @MainActor (String) -> Void) {
        stopListening()
        let preferredLocale = Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
        guard let recognizer = SFSpeechRecognizer(locale: preferredLocale) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            errorMessage = String(localized: "On-device speech recognition is currently unavailable.")
            return
        }

        #if os(iOS)
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        #endif

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { buffer, _ in
            request.append(buffer)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            errorMessage = error.localizedDescription
            return
        }

        self.audioEngine = engine
        self.recognitionRequest = request
        self.isListening = true

        self.recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let result {
                    let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty {
                        onTranscript(text)
                    }
                    if result.isFinal {
                        self.stopListening()
                    }
                } else if error != nil {
                    self.stopListening()
                }
            }
        }
    }

    func stopListening() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        if let engine = audioEngine {
            if engine.isRunning {
                engine.stop()
            }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        isListening = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

// MARK: - FileDocument Wrapper for Native Save/Export

struct StudioExportFileDocument: FileDocument {
    static let supportedExportTypes: [UTType] = {
        var types: [UTType] = [
            .pdf,
            .zip,
            .mpeg4Movie, .quickTimeMovie, .movie, .video, .gif,
            .png, .jpeg, .webP, .heic, .tiff, .image,
            .mp3, .mpeg4Audio, .wav, .aiff, .audio,
            .plainText, .utf8PlainText,
            .data, .item
        ]
        for ext in ["mkv", "webm", "avif", "flac", "opus", "srt", "md", "m4r", "json", "csv", "html", "ics", "vcf"] {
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
        case "zip": return .zip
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

#if canImport(ImagePlayground)
private struct StudioImagePlaygroundSheetModifier: ViewModifier {
    @Binding var isPresented: Bool
    let concepts: [ImagePlaygroundConcept]
    let sourceImageURL: URL?
    let onCompletion: (URL) -> Void

    func body(content: Content) -> some View {
        if let sourceImageURL {
            content.imagePlaygroundSheet(
                isPresented: $isPresented,
                concepts: concepts,
                sourceImageURL: sourceImageURL,
                onCompletion: onCompletion
            )
        } else {
            content.imagePlaygroundSheet(
                isPresented: $isPresented,
                concepts: concepts,
                onCompletion: onCompletion
            )
        }
    }
}
#endif
