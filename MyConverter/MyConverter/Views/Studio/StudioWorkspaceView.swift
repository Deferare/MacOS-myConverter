import AppIntents
import AVFoundation
import AVKit
import CoreGraphics
import Foundation
import ImageIO
import Observation
import PDFKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
#if canImport(Translation)
import Translation
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import Photos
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
    @State private var savedToPhotosFeedback = false
    @State private var exportDocument: StudioExportFileDocument?
    @State private var exportDefaultFilename: String = "Output"
    @State private var exportContentType: UTType = .data
    @State private var isExportingFile = false
    @State private var previewURL: URL?
    @State private var isBundlingZIP = false
    @Namespace private var executionStageNamespace
    @State private var isStepTraceExpanded = false
    @State private var selectedStepIndex: Int? = nil
    @State private var isLiveStreamExpanded = false
    @State private var isTextOutputExpanded = false
    @State private var highlightedSuggestionIndex: Int? = nil
    @State private var outputDisplayMode: Int? = nil // 0: showcase carousel, 1: grid, 2: list
    @State private var chameleonResultAccent: Color? = nil
    @State private var chameleonResultSecondary: Color? = nil
    @State private var resultCardPointerLocation: UnitPoint? = nil
    @State private var executionCardPointerLocation: UnitPoint? = nil
    @Namespace private var multiOutputModeNamespace
    @State private var speechController = StudioSpeechReadAloudController()
    @State private var multiRowAudioController = StudioInlineAudioPlayerController()
    #if canImport(Translation)
    @State private var isShowingTranslationSheet = false
    @State private var translationTargetText = ""
    #endif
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
        ScrollViewReader { scrollProxy in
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
            .onChange(of: model.isRunning) { _, running in
                guard running else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                    scrollProxy.scrollTo("studioExecutionCard", anchor: .center)
                }
            }
            .onChange(of: model.latestResult?.id) { _, newID in
                guard newID != nil else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.30)) {
                    scrollProxy.scrollTo("studioResultCard", anchor: .top)
                }
            }
        }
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
        .sensoryFeedback(.selection, trigger: model.liveStepTrace.count)
        .sensoryFeedback(.impact(weight: .light), trigger: selectedStepIndex)
        .sensoryFeedback(.impact(weight: .light), trigger: isStepTraceExpanded)
        .sensoryFeedback(.impact(weight: .light), trigger: isTextOutputExpanded)
        .sensoryFeedback(.selection, trigger: outputDisplayMode)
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
        #if canImport(Translation)
        .translationPresentation(isPresented: $isShowingTranslationSheet, text: translationTargetText)
        #endif
        .task(id: tabActivationToken) {
            StudioAgentRunner.prewarmSession()
            model.ensureInitialSuggestionsIfNeeded()
        }
        .userActivity(
            StudioSpotlightFileIndexer.onscreenActivityType,
            element: model.primaryOnscreenFileEntity
        ) { entity, activity in
            activity.title = entity.fileName
            activity.appEntityIdentifier = EntityIdentifier(for: entity)
        }
        .onChange(of: model.latestResult?.id) { _, _ in
            speechController.stop()
            multiRowAudioController.stop()
            isStepTraceExpanded = false
            selectedStepIndex = nil
            isLiveStreamExpanded = false
            isTextOutputExpanded = false
            outputDisplayMode = nil
            chameleonResultAccent = nil
            chameleonResultSecondary = nil
        }
        .onDisappear {
            speechController.stop()
            multiRowAudioController.stop()
        }
        .onChange(of: model.promptText) { _, _ in
            highlightedSuggestionIndex = nil
            model.scheduleLiveTypingSuggestions()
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
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: emptyStageMinHeight, alignment: .center)
    }

    // MARK: - State 2: Focused Interactive Studio Canvas

    private var activeWorkspace: some View {
        VStack(alignment: .leading, spacing: isCompact ? 14 : 18) {
            unifiedComposerCard

            if model.isRunning {
                executionActivityGlassCard
                    .id("studioExecutionCard")
                    .glassEffectTransition(.materialize)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.985, anchor: .top)),
                        removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .center))
                    ))
            }

            let currentSuggestions = (!model.isRunning && model.errorMessage == nil) ? model.displayedSuggestions : []
            if !currentSuggestions.isEmpty {
                suggestionPromptsList(currentSuggestions)
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .top)),
                            removal: .opacity.combined(with: .scale(scale: 0.98, anchor: .top))
                        )
                    )
            } else if model.shouldShowLiveTypingIndicator {
                HStack(spacing: 6) {
                    Image(systemName: "apple.intelligence")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(activeTint)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                    Text("Suggesting…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(activeTint.opacity(colorScheme == .dark ? 0.14 : 0.08)), in: Capsule())
                .padding(.horizontal, isCompact ? 8 : 12)
                .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .topLeading)))
            }

            if let errorMessage = model.errorMessage {
                errorGlassCard(errorMessage)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let result = model.latestResult {
                resultGlassCard(result)
                    .id("studioResultCard")
                    .glassEffectTransition(.materialize)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.975, anchor: .top)),
                        removal: .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
                    ))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82), value: model.shouldDisplaySuggestions)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.isRunning)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: model.errorMessage)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.latestResult?.id)
        .onChange(of: model.isRunning) { _, running in
            dismissKeyboard()
            highlightedSuggestionIndex = nil
            if running {
                selectedStepIndex = nil
                isStepTraceExpanded = false
                isLiveStreamExpanded = false
            } else {
                #if os(iOS)
                DispatchQueue.main.async {
                    dismissKeyboard()
                }
                #endif
            }
        }
        .onChange(of: model.latestResult?.id) { _, newResultID in
            guard newResultID != nil else { return }
            dismissKeyboard()
            #if os(iOS)
            DispatchQueue.main.async {
                dismissKeyboard()
            }
            #endif
        }
    }

    /// Single unified Liquid Glass surface combining visual Media Stage + Morphing Command Dock.
    private var unifiedComposerCard: some View {
        LiquidGlassSurfaceCard(
            tint: Self.studioPrimaryTint,
            secondaryTint: Self.studioSecondaryTint,
            cornerRadius: isCompact ? 24 : 28,
            contentPadding: 0,
            isDropTargeted: isDropTargeted,
            tracksPointerCatchlight: true
        ) {
            VStack(alignment: .leading, spacing: 0) {
                if !model.attachedURLs.isEmpty {
                    mediaStageSection
                        .padding(.horizontal, isCompact ? 14 : 18)
                        .padding(.vertical, isCompact ? 10 : 12)

                    LiquidGlassHairlineDivider()
                }

                commandComposerSection
                    .padding(.horizontal, isCompact ? 14 : 18)
                    .padding(.vertical, isCompact ? 9 : 11)
            }
        }
        .overlay {
            if (isPromptFocused || model.isEnhancingPrompt) && !model.isRunning {
                RoundedRectangle(cornerRadius: isCompact ? 24 : 28, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: model.isEnhancingPrompt
                                ? [
                                    Self.studioSecondaryTint.opacity(colorScheme == .dark ? 0.72 : 0.56),
                                    Color.white.opacity(colorScheme == .dark ? 0.36 : 0.78),
                                    Self.studioPrimaryTint.opacity(colorScheme == .dark ? 0.72 : 0.56)
                                ]
                                : [
                                    Self.studioPrimaryTint.opacity(colorScheme == .dark ? 0.55 : 0.42),
                                    Color.white.opacity(colorScheme == .dark ? 0.22 : 0.65),
                                    Self.studioSecondaryTint.opacity(colorScheme == .dark ? 0.48 : 0.34)
                                ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: model.isEnhancingPrompt ? 1.5 : 1.2
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .shadow(
            color: ((isPromptFocused || model.isEnhancingPrompt) && !model.isRunning)
                ? (model.isEnhancingPrompt ? Self.studioSecondaryTint : Self.studioPrimaryTint)
                    .opacity(colorScheme == .dark ? 0.24 : 0.13)
                : .clear,
            radius: model.isEnhancingPrompt ? 22 : 18,
            y: 6
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.isEnhancingPrompt)
        .scaleEffect(reduceMotion ? 1.0 : (isDropTargeted ? 1.01 : (isPromptFocused && !model.isRunning ? 1.004 : 1.0)))
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isDropTargeted)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80), value: isPromptFocused)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers: providers)
        }
    }

    private var mediaStageSection: some View {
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
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                model.removeFile(url)
                            }
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .padding(.vertical, 2)
            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: model.attachedURLs)
        }
    }

    private var commandComposerSection: some View {
        let trimmedDraftCount = model.promptText.trimmingCharacters(in: .whitespacesAndNewlines).count
        return HStack(alignment: .center, spacing: 10) {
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
                let suggestions = (!model.isRunning && model.errorMessage == nil) ? model.displayedSuggestions : []
                if let idx = highlightedSuggestionIndex, suggestions.indices.contains(idx) {
                    highlightedSuggestionIndex = nil
                    isPromptFocused = false
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                        model.runSuggestion(suggestions[idx])
                    }
                } else {
                    triggerRunIfPossible()
                }
            }
            #if os(macOS)
            .onKeyPress(.downArrow) {
                let suggestions = (!model.isRunning && model.errorMessage == nil) ? model.displayedSuggestions : []
                guard !suggestions.isEmpty else { return .ignored }
                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82)) {
                    if let current = highlightedSuggestionIndex {
                        highlightedSuggestionIndex = (current + 1) % suggestions.count
                    } else {
                        highlightedSuggestionIndex = 0
                    }
                }
                return .handled
            }
            .onKeyPress(.upArrow) {
                let suggestions = (!model.isRunning && model.errorMessage == nil) ? model.displayedSuggestions : []
                guard !suggestions.isEmpty else { return .ignored }
                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82)) {
                    if let current = highlightedSuggestionIndex {
                        highlightedSuggestionIndex = (current - 1 + suggestions.count) % suggestions.count
                    } else {
                        highlightedSuggestionIndex = suggestions.count - 1
                    }
                }
                return .handled
            }
            .onKeyPress(.tab) {
                let suggestions = (!model.isRunning && model.errorMessage == nil) ? model.displayedSuggestions : []
                guard !suggestions.isEmpty else { return .ignored }
                let targetIndex = highlightedSuggestionIndex ?? (model.isFilteringSuggestionsWhileTyping ? 0 : nil)
                guard let idx = targetIndex, suggestions.indices.contains(idx) else {
                    return .ignored
                }
                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                    model.promptText = suggestions[idx].prompt
                    highlightedSuggestionIndex = nil
                }
                return .handled
            }
            .onKeyPress(.escape) {
                if highlightedSuggestionIndex != nil {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        highlightedSuggestionIndex = nil
                    }
                    return .handled
                }
                if !model.promptText.isEmpty && !model.isRunning {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                        model.promptText = ""
                        model.scheduleLiveTypingSuggestions()
                    }
                    return .handled
                }
                return .ignored
            }
            #endif
            .disabled(model.isRunning)
            .opacity(model.isEnhancingPrompt ? 0.62 : (model.isRunning ? 0.58 : 1.0))
            .animation(.easeInOut(duration: 0.20), value: model.isEnhancingPrompt)
            .animation(.easeInOut(duration: 0.20), value: model.isRunning)
            .padding(.leading, 2)
            .padding(.vertical, 3)

            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if !model.isRunning && trimmedDraftCount > 0 {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                model.promptText = ""
                                model.scheduleLiveTypingSuggestions()
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.05, pressedScale: 0.90))
                        .help("Clear prompt")
                        .accessibilityLabel(Text("Clear prompt"))
                        .transition(.opacity.combined(with: .scale(scale: 0.82)))
                    }

                    if !model.isRunning
                        && trimmedDraftCount >= 3
                        && SmartPresetAssistant.availability == .available {
                        Button {
                            model.enhanceCurrentPrompt()
                        } label: {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(model.isEnhancingPrompt ? Self.studioSecondaryTint : activeTint)
                                .symbolEffect(.pulse, options: .repeating, isActive: model.isEnhancingPrompt && !reduceMotion)
                                .frame(width: 32, height: 32)
                                .glassEffect(
                                    model.isEnhancingPrompt
                                        ? .regular.tint(Self.studioSecondaryTint.opacity(colorScheme == .dark ? 0.28 : 0.16)).interactive()
                                        : .regular.interactive(),
                                    in: Circle()
                                )
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.05, pressedScale: 0.92))
                        .disabled(model.isEnhancingPrompt)
                        .help("Enhance prompt with Apple Intelligence")
                        .accessibilityLabel(Text("Enhance prompt with Apple Intelligence"))
                        .transition(.opacity.combined(with: .scale(scale: 0.85)))
                    }

                    runActionButton
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80), value: trimmedDraftCount > 0)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80), value: trimmedDraftCount >= 3)
        }
    }

    // MARK: - Persistent Execution Activity Glass Card (Live Progress -> Completed Summary)

    private enum StudioExecutionStepState: Equatable {
        case completed
        case active
        case upcoming
    }

    private struct StudioExecutionStepNode: Identifiable {
        let id: Int
        let state: StudioExecutionStepState
        let title: String
        let symbolName: String
        let detail: String?
        let outputCount: Int
        let outputURLs: [URL]
        let durationSeconds: Double?
    }

    private var currentExecutionStepNodes: [StudioExecutionStepNode] {
        if model.isRunning {
            var nodes: [StudioExecutionStepNode] = []
            let completedSteps = model.liveStepTrace
            for (index, step) in completedSteps.enumerated() {
                nodes.append(
                    StudioExecutionStepNode(
                        id: index,
                        state: .completed,
                        title: step.label,
                        symbolName: step.systemImage,
                        detail: step.detail,
                        outputCount: step.outputCount,
                        outputURLs: step.outputURLs,
                        durationSeconds: step.durationSeconds
                    )
                )
            }
            let activeIndex = completedSteps.count
            let activeTitle = activeIndex < model.livePlannedSteps.count
                ? model.livePlannedSteps[activeIndex]
                : (model.statusMessage ?? model.executionPhase.displayTitle)
            nodes.append(
                StudioExecutionStepNode(
                    id: activeIndex,
                    state: .active,
                    title: activeTitle,
                    symbolName: model.activeStepSymbol,
                    detail: model.statusMessage ?? model.executionPhase.displayTitle,
                    outputCount: 0,
                    outputURLs: [],
                    durationSeconds: nil
                )
            )
            if activeIndex + 1 < model.livePlannedSteps.count {
                for idx in (activeIndex + 1)..<model.livePlannedSteps.count {
                    nodes.append(
                        StudioExecutionStepNode(
                            id: idx,
                            state: .upcoming,
                            title: model.livePlannedSteps[idx],
                            symbolName: "circle",
                            detail: nil,
                            outputCount: 0,
                            outputURLs: [],
                            durationSeconds: nil
                        )
                    )
                }
            }
            return nodes
        }

        guard let result = model.latestResult else { return [] }
        let steps: [StudioLiveStep] = result.stepTrace.isEmpty
            ? [
                StudioLiveStep(
                    label: result.actionLabel,
                    detail: result.summary,
                    systemImage: result.systemImage,
                    durationSeconds: result.totalDurationSeconds,
                    outputCount: result.outputFiles.count,
                    outputURLs: result.outputFiles.map(\.url)
                )
            ]
            : result.stepTrace
        return steps.enumerated().map { index, step in
            StudioExecutionStepNode(
                id: index,
                state: .completed,
                title: step.label,
                symbolName: step.systemImage,
                detail: step.detail,
                outputCount: step.outputCount,
                outputURLs: step.outputURLs,
                durationSeconds: step.durationSeconds
            )
        }
    }

    private var executionPhasePrimaryTint: Color {
        switch model.executionPhase {
        case .completed: .green
        default: Self.studioPrimaryTint
        }
    }

    private var executionPhaseSecondaryTint: Color {
        switch model.executionPhase {
        case .completed: .mint
        default: Self.studioSecondaryTint
        }
    }

    private var executionActivityGlassCard: AnyView {
        let nodes = currentExecutionStepNodes
        let percentage = model.executionProgressPercentage
        let isCompletedBeat = model.executionPhase == .completed
        let phasePrimary = executionPhasePrimaryTint
        let phaseSecondary = executionPhaseSecondaryTint
        let readablePhaseTint = isCompletedBeat ? Color.green : activeTint
        let headlineText = model.statusMessage ?? model.executionPhase.displayTitle
        let currentStepNumber = min(model.liveStepTrace.count + 1, max(model.estimatedTotalSteps, 1))
        let intermediateURLs = model.liveIntermediateOutputURLs
        let cardCornerRadius: CGFloat = isCompact ? 22 : 24
        let attachedCount = model.attachedURLs.count

        return AnyView(LiquidGlassSurfaceCard(
            tint: phasePrimary,
            secondaryTint: phaseSecondary,
            cornerRadius: cardCornerRadius,
            contentPadding: isCompact ? 16 : 20,
            tracksPointerCatchlight: true
        ) {
            VStack(alignment: .leading, spacing: 14) {
                let hasExpandableDetail = nodes.count >= 2 || (model.livePlanSummary?.isEmpty == false)
                HStack(spacing: 12) {
                    Button {
                        guard hasExpandableDetail else { return }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                            if isStepTraceExpanded {
                                selectedStepIndex = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            studioLiveStatusIcon

                            VStack(alignment: .leading, spacing: 3) {
                                Text(headlineText)
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .contentTransition(.opacity)

                                HStack(spacing: 7) {
                                    if attachedCount > 0 {
                                        Text(attachedCount == 1 ? String(localized: "1 file") : String(localized: "\(attachedCount) files"))
                                            .font(.caption.weight(.medium).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)

                                        MorphingLensMiniBridge(
                                            primaryTint: phasePrimary,
                                            secondaryTint: phaseSecondary,
                                            isConverting: !isCompletedBeat
                                        )
                                    }

                                    if let started = model.executionStartedAt {
                                        TimelineView(.periodic(from: started, by: 0.2)) { timeline in
                                            let elapsed = max(0, timeline.date.timeIntervalSince(started))
                                            let stepMeta = model.estimatedTotalSteps > 1
                                                ? String(localized: "Step \(currentStepNumber) of \(model.estimatedTotalSteps) · \(String(format: "%.1fs", elapsed))")
                                                : String(format: "%.1fs", elapsed)
                                            Text(stepMeta)
                                                .font(.caption.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                            }

                            Spacer(minLength: 6)

                            HStack(spacing: 5) {
                                Text("\(percentage)%")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(readablePhaseTint)
                                    .contentTransition(.numericText(countsDown: false))
                                if hasExpandableDetail {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(readablePhaseTint.opacity(0.75))
                                        .rotationEffect(.degrees(isStepTraceExpanded ? 0 : -90))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .glassEffect(
                                .regular
                                    .tint(phasePrimary.opacity(colorScheme == .dark ? 0.22 : 0.12))
                                    .interactive(hasExpandableDetail),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule()
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [.white.opacity(colorScheme == .dark ? 0.28 : 0.62), phasePrimary.opacity(0.18)],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 0.7
                                    )
                            }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: percentage)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileGlassButtonStyle(hoverScale: hasExpandableDetail ? 1.008 : 1.0, pressedScale: hasExpandableDetail ? 0.99 : 1.0))
                    .help(hasExpandableDetail ? (isStepTraceExpanded ? "Hide details" : "Show details") : "")
                    .accessibilityLabel(Text(isStepTraceExpanded ? "Collapse execution details" : "Expand execution details"))
                }

                StudioAltairLiquidProgressRail(
                    progress: model.executionProgress,
                    phase: model.executionPhase,
                    statusMessage: model.statusMessage,
                    milestones: nodes.map(\.title),
                    reasoningWhisper: model.liveReasoningWhisper,
                    primaryTint: phasePrimary,
                    secondaryTint: phaseSecondary,
                    isCompleted: isCompletedBeat,
                    onTapRail: hasExpandableDetail ? {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                            if isStepTraceExpanded {
                                selectedStepIndex = nil
                            }
                        }
                    } : nil
                )

                if !nodes.isEmpty {
                    let visibleNodes: [StudioExecutionStepNode] = {
                        guard !isStepTraceExpanded, nodes.count > 4 else { return nodes }
                        let activeIdx = nodes.firstIndex(where: { $0.state == .active }) ?? (nodes.count - 1)
                        let start = max(0, min(activeIdx - 1, nodes.count - 4))
                        let end = min(nodes.count, start + 4)
                        return Array(nodes[start..<end])
                    }()
                    let hiddenCount = max(0, nodes.count - visibleNodes.count)
                    let targetFilesSubtitle: String? = {
                        guard !model.attachedURLs.isEmpty else { return nil }
                        if model.attachedURLs.count == 1 {
                            return model.attachedURLs[0].lastPathComponent
                        }
                        return "\(model.attachedURLs[0].lastPathComponent) +\(model.attachedURLs.count - 1)"
                    }()

                    VStack(spacing: 0) {
                        if hiddenCount > 0 {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                    isStepTraceExpanded = true
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.green)
                                    Text(hiddenCount == 1 ? String(localized: "1 earlier step completed") : String(localized: "\(hiddenCount) earlier steps completed"))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            LiquidGlassHairlineDivider(leadingInset: 12)
                        }

                        ForEach(Array(visibleNodes.enumerated()), id: \.element.id) { index, node in
                            liveActivityStepRow(
                                node,
                                isSelected: selectedStepIndex == node.id,
                                phasePrimary: phasePrimary,
                                phaseSecondary: phaseSecondary,
                                readableTint: readablePhaseTint,
                                fallbackDetail: node.state == .active ? (model.liveReasoningWhisper ?? targetFilesSubtitle) : nil
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))

                            if index < visibleNodes.count - 1 {
                                LiquidGlassHairlineDivider(leadingInset: 46)
                            }
                        }
                    }
                    .background {
                        LiquidGlassControlSurface(cornerRadius: 16)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: nodes.map(\.id))
                    .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: model.liveStepTrace.count)
                }

                if !intermediateURLs.isEmpty {
                    HStack(spacing: 8) {
                        Label("Ready", systemImage: "checkmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .glassEffect(
                                .regular.tint(Color.green.opacity(colorScheme == .dark ? 0.18 : 0.10)),
                                in: Capsule()
                            )

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(intermediateURLs, id: \.self) { url in
                                    Button {
                                        previewURL = url
                                    } label: {
                                        StudioMediaThumbnailView(
                                            url: url,
                                            size: CGSize(width: 34, height: 34),
                                            cornerRadius: 8,
                                            accentTint: activeTint
                                        )
                                    }
                                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.94))
                                    .draggable(url)
                                    .contextMenu {
                                        Button {
                                            previewURL = url
                                        } label: {
                                            Label("Quick Look", systemImage: "eye")
                                        }
                                        #if os(macOS)
                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([url])
                                        } label: {
                                            Label("Reveal in Finder", systemImage: "folder")
                                        }
                                        #endif
                                    }
                                    .help("Quick Look: \(url.lastPathComponent)")
                                }
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !model.streamingTextOutput.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: "circle.fill")
                                .font(.system(size: 6))
                                .foregroundStyle(activeTint)
                                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                            Text("Live")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(activeTint)

                            Spacer(minLength: 6)

                            Button {
                                copyToClipboard(model.streamingTextOutput)
                            } label: {
                                Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedFeedback ? Color.green : Color.secondary)
                                    .frame(width: 24, height: 24)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .accessibilityLabel(Text("Copy live output"))

                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                    isLiveStreamExpanded.toggle()
                                }
                            } label: {
                                Image(systemName: isLiveStreamExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .accessibilityLabel(Text(isLiveStreamExpanded ? "Shrink live preview" : "Expand live preview"))
                        }

                        ScrollViewReader { streamProxy in
                            ScrollView {
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(model.streamingTextOutput)
                                        .font(.callout)
                                        .foregroundStyle(.primary)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Color.clear
                                        .frame(height: 1)
                                        .id("studioLiveStreamBottom")
                                }
                            }
                            .frame(maxHeight: isLiveStreamExpanded ? 240 : 120)
                            .onChange(of: model.streamingTextOutput.count) { _, _ in
                                streamProxy.scrollTo("studioLiveStreamBottom", anchor: .bottom)
                            }
                        }
                    }
                    .padding(10)
                    .background {
                        LiquidGlassControlSurface(cornerRadius: 12)
                    }
                    .transition(.opacity)
                }

                if isStepTraceExpanded, let plan = model.livePlanSummary, !plan.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: "apple.intelligence")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(readablePhaseTint)
                        Text(plan)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        LiquidGlassControlSurface(cornerRadius: 12)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .overlay {
            StudioChameleonAuraOverlay(
                primaryTint: phasePrimary,
                secondaryTint: phaseSecondary,
                cornerRadius: cardCornerRadius,
                pointerLocation: executionCardPointerLocation
            )
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        switch phase {
                        case .active(let pt):
                            let w = max(1, geo.size.width)
                            let h = max(1, geo.size.height)
                            executionCardPointerLocation = UnitPoint(x: pt.x / w, y: pt.y / h)
                        case .ended:
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) {
                                executionCardPointerLocation = nil
                            }
                        }
                    }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: model.executionPhase)
        #if os(iOS)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.55), trigger: model.liveStepTrace.count)
        #endif
        )
    }

    private var studioLiveStatusIcon: some View {
        StudioInteractiveProgressOrb(
            progress: model.executionProgress,
            symbolName: model.activeStepSymbol,
            primaryTint: executionPhasePrimaryTint,
            secondaryTint: executionPhaseSecondaryTint,
            isCompleted: model.executionPhase == .completed
        )
    }

    private func liveActivityStepRow(
        _ node: StudioExecutionStepNode,
        isSelected: Bool,
        phasePrimary: Color,
        phaseSecondary: Color,
        readableTint: Color,
        fallbackDetail: String?
    ) -> some View {
        let resolvedDetail: String? = {
            if let d = node.detail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !d.isEmpty,
               d.caseInsensitiveCompare(node.title) != .orderedSame {
                return d
            }
            if let f = fallbackDetail?.trimmingCharacters(in: .whitespacesAndNewlines),
               !f.isEmpty,
               f.caseInsensitiveCompare(node.title) != .orderedSame {
                return f
            }
            return nil
        }()
        let isInteractive = node.outputURLs.first != nil || resolvedDetail != nil

        return Button {
            if let firstURL = node.outputURLs.first {
                previewURL = firstURL
            } else if resolvedDetail != nil {
                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                    selectedStepIndex = (selectedStepIndex == node.id) ? nil : node.id
                }
            }
        } label: {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(
                            node.state == .completed
                                ? Color.green.opacity(colorScheme == .dark ? 0.20 : 0.12)
                                : (node.state == .active
                                    ? phasePrimary.opacity(colorScheme == .dark ? 0.22 : 0.12)
                                    : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04))
                        )
                        .frame(width: 26, height: 26)
                        .overlay {
                            Circle()
                                .strokeBorder(
                                    node.state == .active
                                        ? phasePrimary.opacity(colorScheme == .dark ? 0.42 : 0.24)
                                        : (node.state == .completed ? Color.green.opacity(0.26) : Color.clear),
                                    lineWidth: 0.7
                                )
                        }

                    switch node.state {
                    case .completed:
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.green)
                    case .active:
                        Image(systemName: node.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(readableTint)
                            .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                    case .upcoming:
                        Image(systemName: "circle.dashed")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(.subheadline.weight(node.state == .active ? .semibold : .medium))
                        .foregroundStyle(node.state == .upcoming ? .tertiary : .primary)
                        .lineLimit(1)
                        .contentTransition(.opacity)

                    if let resolvedDetail {
                        Text(resolvedDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(isSelected ? 3 : 1)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 6)

                if let firstURL = node.outputURLs.first {
                    HStack(spacing: 4) {
                        Image(systemName: "eye")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(node.outputCount == 1 ? String(localized: "Preview") : String(localized: "\(node.outputCount) files"))
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(readableTint)
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.tint(phasePrimary.opacity(colorScheme == .dark ? 0.18 : 0.10)).interactive(), in: Capsule())
                    .draggable(firstURL)
                } else if let dur = node.durationSeconds {
                    Text(String(format: "%.1fs", dur))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                } else if node.state == .active, let stepStarted = model.activeStepStartedAt {
                    TimelineView(.periodic(from: stepStarted, by: 0.2)) { timeline in
                        let elapsed = max(0, timeline.date.timeIntervalSince(stepStarted))
                        Text(String(format: "%.1fs", elapsed))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(readableTint)
                            .padding(.horizontal, 7.5)
                            .padding(.vertical, 3)
                            .background(phasePrimary.opacity(colorScheme == .dark ? 0.16 : 0.10), in: Capsule())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                if node.state == .active {
                    LinearGradient(
                        colors: [
                            phasePrimary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                            phaseSecondary.opacity(colorScheme == .dark ? 0.05 : 0.03),
                            .clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                } else if isSelected {
                    phasePrimary.opacity(colorScheme == .dark ? 0.08 : 0.045)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: isInteractive ? 1.006 : 1.0, pressedScale: isInteractive ? 0.99 : 1.0))
        .help(node.outputURLs.first.map { "Quick Look: \($0.lastPathComponent)" } ?? "")
    }

    private func executionStepPill(_ node: StudioExecutionStepNode, isSelected: Bool) -> some View {
        let phaseTint = executionPhasePrimaryTint
        let iconName: String = switch node.state {
        case .completed: "checkmark.circle.fill"
        case .active: node.symbolName
        case .upcoming: "circle"
        }
        let iconColor: Color = switch node.state {
        case .completed: .green
        case .active: phaseTint
        case .upcoming: .secondary.opacity(0.55)
        }

        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                selectedStepIndex = (selectedStepIndex == node.id) ? nil : node.id
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: iconName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(iconColor)
                    .symbolEffect(.pulse, options: .repeating, isActive: node.state == .active && !reduceMotion)

                Text(node.title)
                    .font(.caption.weight(node.state == .active ? .semibold : .medium))
                    .foregroundStyle(node.state == .upcoming ? .secondary : .primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(
                .regular
                    .tint(
                        node.state == .active || isSelected
                            ? phaseTint.opacity(colorScheme == .dark ? (isSelected ? 0.28 : 0.20) : (isSelected ? 0.16 : 0.11))
                            : (node.state == .completed
                                ? Color.green.opacity(colorScheme == .dark ? 0.16 : 0.09)
                                : Color.clear)
                    )
                    .interactive(),
                in: Capsule()
            )
            .background {
                if node.state == .active {
                    Capsule(style: .continuous)
                        .fill(phaseTint.opacity(colorScheme == .dark ? 0.12 : 0.08))
                        .matchedGeometryEffect(id: "studioMultiStepHighlight", in: executionStageNamespace)
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? phaseTint.opacity(0.62)
                            : (node.state == .active ? phaseTint.opacity(0.36) : Color.clear),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.96))
    }

    private func executionStepCallout(_ node: StudioExecutionStepNode) -> some View {
        HStack(spacing: 8) {
            Image(systemName: node.state == .completed ? "checkmark.circle.fill" : (node.state == .active ? node.symbolName : "clock"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(node.state == .completed ? Color.green : (node.state == .active ? activeTint : Color.secondary))

            Text(node.detail ?? (node.state == .upcoming ? String(localized: "Up next") : node.title))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 4)

            if let firstURL = node.outputURLs.first {
                Button {
                    previewURL = firstURL
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye")
                            .font(.caption2.weight(.semibold))
                        Text(node.outputCount == 1 ? "Preview" : "\(node.outputCount) files")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(activeTint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())
                .help("Quick Look preview")
            } else if node.outputCount > 0 {
                Text(node.outputCount == 1 ? "1 file" : "\(node.outputCount) files")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(activeTint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(activeTint.opacity(0.12), in: Capsule())
            }

            if let dur = node.durationSeconds {
                Text(String(format: "%.1fs", dur))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            LiquidGlassControlSurface(cornerRadius: 11)
        }
    }

    @ViewBuilder
    private func executionStepDetailRow(_ node: StudioExecutionStepNode) -> some View {
        let rowContent = HStack(alignment: .top, spacing: 10) {
            Group {
                switch node.state {
                case .completed:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.green)
                case .active:
                    Image(systemName: node.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(activeTint)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                case .upcoming:
                    Image(systemName: "circle")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.title)
                        .font(.caption.weight(node.state == .active ? .semibold : .medium))
                        .foregroundStyle(node.state == .upcoming ? .tertiary : .primary)
                        .lineLimit(1)

                    if node.outputURLs.first != nil {
                        HStack(spacing: 3) {
                            Image(systemName: "eye")
                                .font(.system(size: 9, weight: .semibold))
                            Text(node.outputCount == 1 ? "1 file" : "\(node.outputCount) files")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(activeTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(activeTint.opacity(0.12), in: Capsule())
                    } else if node.outputCount > 0 {
                        Text(node.outputCount == 1 ? "1 file" : "\(node.outputCount) files")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(activeTint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(activeTint.opacity(0.12), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    if let dur = node.durationSeconds {
                        Text(String(format: "%.1fs", dur))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    } else if node.state == .active, let stepStarted = model.activeStepStartedAt {
                        TimelineView(.periodic(from: stepStarted, by: 0.2)) { timeline in
                            let elapsed = max(0, timeline.date.timeIntervalSince(stepStarted))
                            Text(String(format: "%.1fs", elapsed))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(activeTint)
                        }
                    }
                }

                if let detail = node.detail, !detail.isEmpty, detail != node.title {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())

        if let firstURL = node.outputURLs.first {
            Button {
                previewURL = firstURL
            } label: {
                rowContent
            }
            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.01, pressedScale: 0.985))
            .help("Quick Look: \(firstURL.lastPathComponent)")
        } else {
            rowContent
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
                    .overlay {
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity((model.canRun || model.isRunning) ? 0.46 : 0.20),
                                        Color.white.opacity(0.05)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    }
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
        .keyboardShortcut(model.isRunning ? KeyEquivalent(".") : .return, modifiers: .command)
        .accessibilityLabel(Text(model.isRunning ? "Cancel" : "Run"))
    }

    // MARK: - Contextual Natural-Language Prompt Suggestions (Pure Text, Single Column)

    private func suggestionPromptsList(_ suggestions: [StudioSuggestionItem]) -> some View {
        let highlightTokens = model.resolvedHighlightTokens(for: model.activePromptQuery)
        return VStack(alignment: .leading, spacing: 2) {
            if !model.pinnedPrompts.isEmpty && !model.isFilteringSuggestionsWhileTyping && model.latestResult == nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(model.pinnedPrompts, id: \.self) { savedPrompt in
                                Button {
                                    #if os(iOS)
                                    hapticRunCount += 1
                                    #endif
                                    isPromptFocused = false
                                    model.runFollowUpPrompt(savedPrompt)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "bookmark.fill")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(activeTint.opacity(0.85))
                                        Text(savedPrompt)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(activeTint)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .glassEffect(
                                        .regular
                                            .tint(activeTint.opacity(colorScheme == .dark ? 0.18 : 0.11))
                                            .interactive(),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.96))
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
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }
            }

            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, item in
                StudioPromptSuggestionRow(
                    prompt: item.prompt,
                    siriHint: item.siriHint,
                    highlightTokens: highlightTokens,
                    isPinned: model.isPromptPinned(item.prompt),
                    isTabAcceptable: (highlightedSuggestionIndex == index) || (highlightedSuggestionIndex == nil && index == 0 && model.isFilteringSuggestionsWhileTyping),
                    isKeyboardSelected: highlightedSuggestionIndex == index,
                    accentTint: activeTint,
                    action: {
                        #if os(iOS)
                        hapticRunCount += 1
                        #endif
                        isPromptFocused = false
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                            model.runSuggestion(item)
                        }
                    },
                    onInsert: {
                        model.promptText = item.prompt
                        isPromptFocused = true
                    },
                    onTogglePin: {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                            model.togglePinPrompt(item.prompt)
                        }
                    }
                )

                if index < suggestions.count - 1 {
                    LiquidGlassHairlineDivider(leadingInset: 12)
                        .opacity(0.65)
                }
            }

            if !model.isFilteringSuggestionsWhileTyping && model.latestResult == nil && suggestions.count >= 3 {
                HStack {
                    Spacer(minLength: 4)
                    Button {
                        #if os(iOS)
                        hapticRunCount += 1
                        #endif
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                            model.cycleSuggestions()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.trianglehead.2.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .symbolEffect(.rotate, options: .repeating, isActive: model.isRefreshingSuggestions && !reduceMotion)
                            Text(model.isRefreshingSuggestions ? "Refreshing…" : "More ideas")
                                .font(.caption2.weight(.medium))
                        }
                        .foregroundStyle(model.isRefreshingSuggestions ? activeTint : .secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .disabled(model.isRefreshingSuggestions)
                    .help("Show different suggestions")
                    .accessibilityLabel(Text("Show different suggestions"))
                }
                .padding(.top, 4)
                .padding(.horizontal, 8)
            }
        }
        .padding(model.isFilteringSuggestionsWhileTyping ? 6 : 0)
        .background {
            if model.isFilteringSuggestionsWhileTyping {
                LiquidGlassControlSurface(cornerRadius: 18)
            }
        }
        .padding(.horizontal, isCompact ? 4 : 8)
        .glassEffectTransition(.materialize)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: suggestions.map(\.id))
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

                if model.canRun {
                    Button {
                        triggerRunIfPossible()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(activeTint)
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Retry")
                    .accessibilityLabel(Text("Retry"))
                }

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
                .accessibilityLabel(Text("Dismiss error"))
            }
        }
    }

    // MARK: - Result Glass Card (Format-Adaptive Interactive Output Surface)

    private func resultGlassCard(_ result: StudioExecutionResult) -> AnyView {
        let completedNodes = currentExecutionStepNodes
        let hasMultiStep = completedNodes.count >= 2
        let allOutputsAreImages = !result.outputFiles.isEmpty && result.outputFiles.allSatisfy {
            if case .image = StudioOutputFileCategory.classify(url: $0.url) { return true }
            return false
        }
        let allOutputsAreVideos = !result.outputFiles.isEmpty && result.outputFiles.allSatisfy {
            if case .video = StudioOutputFileCategory.classify(url: $0.url) { return true }
            return false
        }
        let allOutputsAreAudio = !result.outputFiles.isEmpty && result.outputFiles.allSatisfy {
            if case .audio = StudioOutputFileCategory.classify(url: $0.url) { return true }
            return false
        }
        let dualStemPair: (vocals: StudioOutputFile, instrumental: StudioOutputFile)? = {
            guard result.outputFiles.count == 2 else { return nil }
            guard allOutputsAreAudio else { return nil }
            let vIdx = result.outputFiles.firstIndex { $0.filename.localizedCaseInsensitiveContains("vocal") }
            let iIdx = result.outputFiles.firstIndex { $0.filename.localizedCaseInsensitiveContains("instrumental") || $0.filename.localizedCaseInsensitiveContains("karaoke") }
            if let vIdx, let iIdx, vIdx != iIdx {
                return (result.outputFiles[vIdx], result.outputFiles[iIdx])
            }
            return nil
        }()
        // 0: Showcase carousel (2...8 images) or Live Dual-Stem Mixer (Vocal+Instrumental stems), 1: Grid, 2: List/Audio Deck
        let defaultMultiMode: Int = {
            if dualStemPair != nil { return 0 }
            if allOutputsAreImages {
                return result.outputFiles.count <= 8 ? 0 : 1
            }
            if allOutputsAreVideos { return 1 }
            if allOutputsAreAudio { return 2 }
            return result.outputFiles.count >= 4 ? 1 : 2
        }()
        let activeMultiMode = outputDisplayMode ?? defaultMultiMode
        let historyIndex = model.resultHistory.firstIndex(where: { $0.id == result.id })
        let primaryCategory: StudioOutputFileCategory? = result.outputFiles.first.map {
            StudioOutputFileCategory.classify(url: $0.url)
        }
        let cardAccent: Color = chameleonResultAccent ?? primaryCategory?.accentColor ?? Self.studioPrimaryTint
        let cardSecondaryAccent: Color = chameleonResultSecondary ?? primaryCategory?.secondaryAccentColor ?? Self.studioSecondaryTint
        let headerMetaText: String? = {
            if hasMultiStep {
                if let totalDur = result.totalDurationSeconds {
                    return String(localized: "\(completedNodes.count) steps · \(String(format: "%.1fs", totalDur))")
                }
                return String(localized: "\(completedNodes.count) steps")
            }
            if let totalDur = result.totalDurationSeconds {
                return String(format: "%.1fs", totalDur)
            }
            return nil
        }()

        let chameleonFormatBadge: String? = {
            if result.outputFiles.count == 1, let first = result.outputFiles.first {
                if let semantic = primaryCategory?.adaptiveBadgeLabel {
                    return semantic
                }
                if !first.fileExtension.isEmpty {
                    return first.fileExtension.uppercased()
                }
            }
            if result.outputFiles.count >= 2 {
                let exts = Set(result.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })
                if exts.count == 1, let only = exts.first {
                    return "\(result.outputFiles.count)× \(only)"
                }
                return "\(result.outputFiles.count)"
            }
            return nil
        }()
        let headerSavingsPercent: Int? = {
            // Single-file results display exact before → after savings inline below the hero preview
            guard result.outputFiles.count != 1 else { return nil }
            guard let delta = result.sizeDeltaPercentage, delta <= -5 else { return nil }
            return abs(delta)
        }()

        let cardCornerRadius: CGFloat = isCompact ? 22 : 26
        let headerSymbolName: String = primaryCategory?.symbolName ?? result.systemImage

        return AnyView(LiquidGlassSurfaceCard(
            tint: cardAccent,
            secondaryTint: cardSecondaryAccent,
            cornerRadius: cardCornerRadius,
            contentPadding: isCompact ? 16 : 20
        ) {
            VStack(alignment: .leading, spacing: 14) {
                // Clean, restrained single-line chameleon header (type-erased to keep iOS 1 MB stack shallow)
                AnyView(HStack(spacing: 8) {
                    Button {
                        guard !completedNodes.isEmpty else { return }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                cardAccent.opacity(colorScheme == .dark ? 0.30 : 0.18),
                                                cardSecondaryAccent.opacity(colorScheme == .dark ? 0.18 : 0.10)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                    .frame(width: 24, height: 24)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(cardAccent.opacity(colorScheme == .dark ? 0.36 : 0.22), lineWidth: 0.7)
                                    }
                                Image(systemName: headerSymbolName)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(cardAccent)
                                    .symbolEffect(.bounce, value: result.id)
                            }

                            Text(result.actionLabel)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            if let chameleonFormatBadge {
                                Text(chameleonFormatBadge)
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(cardAccent)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 2.5)
                                    .glassEffect(.regular.tint(cardAccent.opacity(colorScheme == .dark ? 0.24 : 0.14)), in: Capsule())
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(
                                                LinearGradient(
                                                    colors: [.white.opacity(colorScheme == .dark ? 0.28 : 0.55), .clear],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                ),
                                                lineWidth: 0.6
                                            )
                                    }
                                    .contentTransition(.numericText())
                            }

                            if let headerSavingsPercent, !isCompact {
                                Text("−\(headerSavingsPercent)%")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 6.5)
                                    .padding(.vertical, 2.5)
                                    .glassEffect(.regular.tint(Color.green.opacity(colorScheme == .dark ? 0.20 : 0.12)), in: Capsule())
                                    .contentTransition(.numericText())
                            }

                            if let headerMetaText {
                                Text("· \(headerMetaText)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            if hasMultiStep {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .rotationEffect(.degrees(isStepTraceExpanded ? 0 : -90))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.008, pressedScale: 0.99))
                    .contextMenu {
                        if !completedNodes.isEmpty {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                    isStepTraceExpanded.toggle()
                                }
                            } label: {
                                Label(isStepTraceExpanded ? "Hide Steps" : "View Steps", systemImage: "list.bullet.indent")
                            }
                        }
                        if let activePrompt = model.lastExecutedPrompt, !activePrompt.isEmpty {
                            let pinned = model.isPromptPinned(activePrompt)
                            Button {
                                model.togglePinPrompt(activePrompt)
                            } label: {
                                Label(
                                    pinned ? "Remove Saved Recipe" : "Save as Recipe",
                                    systemImage: pinned ? "bookmark.slash" : "bookmark"
                                )
                            }
                        }
                    }
                    .help(hasMultiStep ? (isStepTraceExpanded ? "Hide step timeline" : "Show step timeline") : "")

                    Spacer(minLength: 6)

                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            if model.resultHistory.count >= 2, let currentIndex = historyIndex {
                                HStack(spacing: 2) {
                                    Button {
                                        let prev = (currentIndex - 1 + model.resultHistory.count) % model.resultHistory.count
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                            model.selectResultFromHistory(model.resultHistory[prev])
                                        }
                                    } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 20, height: 22)
                                    }
                                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.12, pressedScale: 0.86))

                                    Text("\(currentIndex + 1)/\(model.resultHistory.count)")
                                        .font(.caption2.weight(.medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .contentTransition(.numericText())

                                    Button {
                                        let next = (currentIndex + 1) % model.resultHistory.count
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                            model.selectResultFromHistory(model.resultHistory[next])
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 20, height: 22)
                                    }
                                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.12, pressedScale: 0.86))
                                }
                                .padding(.horizontal, 4)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }

                            if let activePrompt = model.lastExecutedPrompt, !activePrompt.isEmpty {
                                let pinned = model.isPromptPinned(activePrompt)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                        model.togglePinPrompt(activePrompt)
                                    }
                                } label: {
                                    Image(systemName: pinned ? "bookmark.fill" : "bookmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(pinned ? cardAccent : .secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                        .frame(width: 26, height: 26)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(pinned ? "Remove saved recipe" : "Save prompt as recipe")
                                .accessibilityLabel(Text(pinned ? "Remove saved recipe" : "Save prompt as recipe"))
                            }

                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                    model.dismissResult()
                                }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26, height: 26)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .accessibilityLabel(Text("Dismiss result"))
                        }
                    }
                })

                if result.outputFiles.isEmpty && (result.textOutput ?? "").isEmpty && !result.summary.isEmpty {
                    Text(result.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                if isStepTraceExpanded && !completedNodes.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(completedNodes) { node in
                            executionStepDetailRow(node)
                        }
                    }
                    .padding(12)
                    .background {
                        LiquidGlassControlSurface(cornerRadius: 14)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Refined text / markdown / structured output showcase
                if let textOutput = result.textOutput, !textOutput.isEmpty {
                    let isDiffLike = result.actionLabel.localizedCaseInsensitiveContains("Diff")
                        || textOutput.hasPrefix("--- ")
                    let isCodeLike = isDiffLike
                        || result.actionLabel.localizedCaseInsensitiveContains("SRT")
                        || result.actionLabel.localizedCaseInsensitiveContains("JSON")
                        || result.actionLabel.localizedCaseInsensitiveContains("CSV")
                        || result.actionLabel.localizedCaseInsensitiveContains("SHA-256")
                        || result.actionLabel.localizedCaseInsensitiveContains("Base64")
                    AnyView(VStack(alignment: .leading, spacing: 10) {
                        StudioSmartTextVisualStrip(
                            textOutput: textOutput,
                            actionLabel: result.actionLabel,
                            accentColor: cardAccent,
                            onCopyTag: { copyToClipboard($0) }
                        )

                        ScrollView {
                            Group {
                                if isDiffLike {
                                    VStack(alignment: .leading, spacing: 2) {
                                        ForEach(Array(textOutput.components(separatedBy: .newlines).prefix(120).enumerated()), id: \.offset) { _, line in
                                            let isAdd = line.hasPrefix("+") && !line.hasPrefix("+++")
                                            let isDel = line.hasPrefix("-") && !line.hasPrefix("---")
                                            Text(line.isEmpty ? " " : line)
                                                .font(.system(.footnote, design: .monospaced))
                                                .foregroundStyle(isAdd ? Color.green : (isDel ? Color.red : Color.primary))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(
                                                    isAdd
                                                        ? Color.green.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                                        : (isDel ? Color.red.opacity(colorScheme == .dark ? 0.16 : 0.10) : Color.clear),
                                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                )
                                        }
                                    }
                                } else if isCodeLike {
                                    Text(textOutput)
                                        .font(.system(.footnote, design: .monospaced))
                                } else if let md = try? AttributedString(
                                    markdown: textOutput,
                                    options: AttributedString.MarkdownParsingOptions(
                                        interpretedSyntax: .inlineOnlyPreservingWhitespace
                                    )
                                ) {
                                    Text(md)
                                        .font(.callout)
                                        .lineSpacing(3)
                                } else {
                                    Text(textOutput)
                                        .font(.callout)
                                        .lineSpacing(3)
                                }
                            }
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .writingToolsBehavior(.complete)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: isTextOutputExpanded ? 380 : (result.outputFiles.isEmpty ? 196 : 124))
                        .padding(14)
                        .background {
                            LiquidGlassControlSurface(cornerRadius: 16)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if !result.outputFiles.isEmpty && textOutput.count > 180 {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                        isTextOutputExpanded.toggle()
                                    }
                                } label: {
                                    Text(isTextOutputExpanded ? "Less" : "Expand")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(cardAccent)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .padding(8)
                            }
                        }
                        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: isTextOutputExpanded)

                        // Only show dedicated text action bar when there are no output files (avoid double action bars)
                        if result.outputFiles.isEmpty {
                            let textFormatLabel: String = isDiffLike ? "Diff" : (isCodeLike ? "Code" : (textOutput.contains("# ") || textOutput.contains("**") ? "Markdown" : "Text"))
                            HStack(spacing: 8) {
                                Text(textFormatLabel)
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(cardAccent)
                                    .padding(.horizontal, 7.5)
                                    .padding(.vertical, 2.5)
                                    .glassEffect(.regular.tint(cardAccent.opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Capsule())

                                Text("\(textOutput.count.formatted()) chars")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)

                                if textOutput.count > 220 {
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                            isTextOutputExpanded.toggle()
                                        }
                                    } label: {
                                        Text(isTextOutputExpanded ? "Less" : "Expand")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(activeTint)
                                    }
                                    .buttonStyle(.plain)
                                }

                                Spacer(minLength: 8)

                                GlassEffectContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button {
                                            copyToClipboard(textOutput)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                                    .font(.caption.weight(.semibold))
                                                    .contentTransition(.symbolEffect(.replace))
                                                Text(copiedFeedback ? "Copied" : "Copy")
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 14)
                                            .frame(height: 32)
                                            .background(
                                                LinearGradient(
                                                    colors: copiedFeedback
                                                        ? [Color.green, Color.mint]
                                                        : [cardAccent, cardSecondaryAccent],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                in: Capsule()
                                            )
                                            .overlay {
                                                Capsule()
                                                    .strokeBorder(
                                                        LinearGradient(
                                                            colors: [.white.opacity(0.42), .white.opacity(0.06)],
                                                            startPoint: .top,
                                                            endPoint: .bottom
                                                        ),
                                                        lineWidth: 0.75
                                                    )
                                            }
                                            .shadow(color: (copiedFeedback ? Color.green : cardAccent).opacity(colorScheme == .dark ? 0.36 : 0.22), radius: 8, y: 3)
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())

                                        Button {
                                            exportTextAsMarkdown(textOutput, title: result.actionLabel)
                                        } label: {
                                            Label("Save .md", systemImage: "square.and.arrow.down")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .padding(.horizontal, 12)
                                                .frame(height: 32)
                                                .glassEffect(.regular.interactive(), in: Capsule())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Save as Markdown file")

                                        Button {
                                            speechController.toggleSpeak(textOutput)
                                        } label: {
                                            Image(systemName: speechController.isSpeaking ? "stop.fill" : "speaker.wave.2")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(speechController.isSpeaking ? activeTint : .primary)
                                                .contentTransition(.symbolEffect(.replace))
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help(speechController.isSpeaking ? "Stop reading aloud" : "Read aloud")
                                        .accessibilityLabel(Text(speechController.isSpeaking ? "Stop reading aloud" : "Read aloud"))

                                        #if canImport(Translation)
                                        Button {
                                            translationTargetText = textOutput
                                            isShowingTranslationSheet = true
                                        } label: {
                                            Image(systemName: "translate")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Translate with Apple Translation")
                                        .accessibilityLabel(Text("Translate with Apple Translation"))
                                        #endif

                                        ShareLink(item: textOutput) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Share text")

                                        Menu {
                                            Button {
                                                exportTextAsPlainText(textOutput, title: result.actionLabel)
                                            } label: {
                                                Label("Save .txt", systemImage: "doc.plaintext")
                                            }
                                            Button {
                                                model.runFollowUpPrompt(String(localized: "Save this as a clean PDF report"))
                                            } label: {
                                                Label("Export as PDF", systemImage: "doc.richtext")
                                            }
                                            Button {
                                                model.runFollowUpPrompt(String(localized: "Turn this into a 5-slide 16:9 presentation deck"))
                                            } label: {
                                                Label("Create Slide Deck", systemImage: "rectangle.on.rectangle.angled")
                                            }
                                            Button {
                                                model.runFollowUpPrompt(String(localized: "Synthesize spoken voiceover audio (.m4a) from this text"))
                                            } label: {
                                                Label("Create Voiceover (.m4a)", systemImage: "waveform")
                                            }
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        #if os(macOS)
                                        .menuStyle(.borderlessButton)
                                        .menuIndicator(.hidden)
                                        .help("More actions")
                                        #endif
                                        .accessibilityLabel(Text("More actions"))
                                    }
                                }
                            }
                        }
                    })
                }

                // Output files showcase
                if !result.outputFiles.isEmpty {
                    let sizeSavingsPercent: Int? = {
                        guard let delta = result.sizeDeltaPercentage, delta < 0 else {
                            return nil
                        }
                        return abs(delta)
                    }()

                    if result.outputFiles.count == 1, let singleFile = result.outputFiles.first {
                        let singleOriginalImageURL: URL? = {
                            if model.attachedURLs.count == 1 && ContentViewModelSupport.isImageInputURL(model.attachedURLs[0]) {
                                return model.attachedURLs[0]
                            }
                            let outCat = StudioOutputFileCategory.classify(url: singleFile.url)
                            if outCat == .colorLUT || result.actionLabel == String(localized: "3D LUT Color Grade") {
                                return model.attachedURLs.first(where: { ContentViewModelSupport.isImageInputURL($0) })
                            }
                            return nil
                        }()
                        let companionAudioURL = model.attachedURLs.first(where: { StudioWorkspaceModel.isPureAudioURL($0) })
                        let companionAudioURLs = model.attachedURLs.filter {
                            StudioWorkspaceModel.isPureAudioURL($0) || ContentViewModelSupport.isVideoInputURL($0)
                        }
                        let companionVideoURL = model.attachedURLs.first(where: { ContentViewModelSupport.isVideoInputURL($0) })
                        StudioSingleOutputHeroCard(
                            file: singleFile,
                            originalInputImageURL: singleOriginalImageURL,
                            companionAudioURL: companionAudioURL,
                            companionAudioURLs: companionAudioURLs,
                            companionVideoURL: companionVideoURL,
                            companionTextOutput: result.textOutput,
                            isCompact: isCompact,
                            inputTotalBytes: sizeSavingsPercent != nil ? result.inputTotalBytes : nil,
                            sizeSavingsPercent: sizeSavingsPercent,
                            copiedFeedback: copiedFeedback,
                            savedToPhotosFeedback: savedToPhotosFeedback,
                            isSpeakingText: speechController.isSpeaking,
                            onPreview: { previewURL = singleFile.url },
                            onExport: { prepareExport(for: singleFile) },
                            onExportGeneratedFile: { generatedURL, displayName in
                                let size = (try? FileManager.default.attributesOfItem(atPath: generatedURL.path)[.size] as? NSNumber)?.int64Value
                                let generated = StudioOutputFile(
                                    url: generatedURL,
                                    filename: displayName,
                                    sizeBytes: size,
                                    fileExtension: generatedURL.pathExtension.lowercased()
                                )
                                prepareExport(for: generated)
                            },
                            onSaveToPhotos: { saveMediaToPhotoLibrary([singleFile.url]) },
                            onCopyImage: { copyImageToClipboard(singleFile.url) },
                            onCopyCGImage: { copyCGImageToClipboard($0) },
                            onCopyFileText: { copyFileTextToClipboard(singleFile.url) },
                            onCopyRawText: { copyToClipboard($0) },
                            onToggleSpeakText: { speechController.toggleSpeak($0) },
                            onTranslateText: { text in
                                #if canImport(Translation)
                                translationTargetText = text
                                isShowingTranslationSheet = true
                                #endif
                            },
                            onOpenWithSystemApp: { openOutputWithSystemApp(singleFile.url) },
                            onContinueInStudio: {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                    model.useOutputAsInput([singleFile.url])
                                }
                            },
                            onRunFollowUp: { followUpPrompt in
                                let lowerOut = singleFile.filename.lowercased()
                                let preservesOriginalInputs = lowerOut.hasSuffix(".privacyshield.json")
                                    || lowerOut.hasSuffix(".highlights.json")
                                    || lowerOut.hasSuffix(".facecast.json")
                                    || lowerOut.hasSuffix(".audioid.json")
                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                    if !preservesOriginalInputs {
                                        model.useOutputAsInput([singleFile.url])
                                    }
                                    model.runFollowUpPrompt(followUpPrompt)
                                }
                            },
                            onChameleonAccentChanged: { primary, secondary in
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.42)) {
                                    chameleonResultAccent = primary
                                    chameleonResultSecondary = secondary
                                }
                            }
                        )
                        .id(singleFile.url)
                        .transition(.opacity.combined(with: .scale(scale: 0.985)))
                    } else {
                        AnyView(VStack(spacing: 12) {
                            if activeMultiMode == 0, let stems = dualStemPair {
                                StudioInteractiveAudioStemMixerStage(
                                    vocalFile: stems.vocals,
                                    instrumentalFile: stems.instrumental,
                                    isCompact: isCompact,
                                    onExportFile: { prepareExport(for: $0) },
                                    onAccentChanged: { primary, secondary in
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.42)) {
                                            chameleonResultAccent = primary
                                            chameleonResultSecondary = secondary
                                        }
                                    }
                                )
                                .transition(.opacity)
                            } else if activeMultiMode == 0 && allOutputsAreImages {
                                StudioMultiImageShowcaseCarousel(
                                    files: result.outputFiles,
                                    isCompact: isCompact,
                                    accentColor: cardAccent,
                                    onPreview: { previewURL = $0.url },
                                    onExport: { prepareExport(for: $0) },
                                    onCopyImage: { copyImageToClipboard($0.url) },
                                    onContinueInStudio: { file in
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                            model.useOutputAsInput([file.url])
                                        }
                                    },
                                    onActiveAccentChanged: { primary, secondary in
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.42)) {
                                            chameleonResultAccent = primary
                                            chameleonResultSecondary = secondary
                                        }
                                    }
                                )
                                .transition(.opacity)
                            } else if activeMultiMode == 1 {
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: isCompact ? 128 : 148), spacing: 10)],
                                    spacing: 10
                                ) {
                                    ForEach(result.outputFiles) { file in
                                        StudioOutputGridTile(
                                            file: file,
                                            activeTint: activeTint,
                                            onPreview: { previewURL = file.url },
                                            onExport: { prepareExport(for: file) },
                                            onCopyImage: { copyImageToClipboard(file.url) },
                                            onContinueInStudio: {
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                    model.useOutputAsInput([file.url])
                                                }
                                            }
                                        )
                                    }
                                }
                                .transition(.opacity)
                            } else {
                                VStack(spacing: 8) {
                                    let audioFiles = result.outputFiles.filter {
                                        if case .audio = StudioOutputFileCategory.classify(url: $0.url) { return true }
                                        return false
                                    }
                                    if audioFiles.count >= 2 {
                                        let loadedIdx = multiRowAudioController.loadedURL.flatMap { activeURL in
                                            audioFiles.firstIndex(where: { $0.url == activeURL })
                                        }
                                        let activeIdx = loadedIdx ?? 0
                                        let isLoadedCurrent = loadedIdx != nil
                                        StudioMultiAudioPlayerBar(
                                            trackTitle: audioFiles[activeIdx].filename,
                                            trackIndex: activeIdx,
                                            totalTracks: audioFiles.count,
                                            isPlaying: isLoadedCurrent && multiRowAudioController.isPlaying,
                                            currentTime: isLoadedCurrent ? multiRowAudioController.currentTime : 0,
                                            duration: isLoadedCurrent ? multiRowAudioController.duration : 0,
                                            accentColor: cardAccent,
                                            onTogglePlay: {
                                                if !isLoadedCurrent {
                                                    multiRowAudioController.load(url: audioFiles[activeIdx].url)
                                                }
                                                multiRowAudioController.togglePlayPause()
                                            },
                                            onPrevious: {
                                                let prev = (activeIdx - 1 + audioFiles.count) % audioFiles.count
                                                multiRowAudioController.load(url: audioFiles[prev].url)
                                                multiRowAudioController.togglePlayPause()
                                            },
                                            onNext: {
                                                let next = (activeIdx + 1) % audioFiles.count
                                                multiRowAudioController.load(url: audioFiles[next].url)
                                                multiRowAudioController.togglePlayPause()
                                            },
                                            onSeekFraction: { frac in
                                                if !isLoadedCurrent {
                                                    multiRowAudioController.load(url: audioFiles[activeIdx].url)
                                                }
                                                multiRowAudioController.seek(toFraction: frac)
                                            }
                                        )
                                        .transition(.opacity.combined(with: .move(edge: .top)))
                                    }

                                    ForEach(result.outputFiles) { file in
                                        let isRowAudio: Bool = {
                                            if case .audio = StudioOutputFileCategory.classify(url: file.url) { return true }
                                            return false
                                        }()
                                        let isThisAudioPlaying = isRowAudio
                                            && multiRowAudioController.loadedURL == file.url
                                            && multiRowAudioController.isPlaying
                                        StudioOutputFileRow(
                                            file: file,
                                            activeTint: activeTint,
                                            inputTotalBytes: nil,
                                            sizeSavingsPercent: nil,
                                            showsCardSurface: true,
                                            showsLabeledSaveButton: false,
                                            isPlayingInlineAudio: isThisAudioPlaying,
                                            onToggleInlineAudio: isRowAudio ? {
                                                if multiRowAudioController.loadedURL == file.url {
                                                    multiRowAudioController.togglePlayPause()
                                                } else {
                                                    multiRowAudioController.load(url: file.url)
                                                    multiRowAudioController.togglePlayPause()
                                                }
                                            } : nil,
                                            onPreview: { previewURL = file.url },
                                            onExport: { prepareExport(for: file) },
                                            onCopyImage: { copyImageToClipboard(file.url) },
                                            onContinueInStudio: {
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                    model.useOutputAsInput([file.url])
                                                }
                                            }
                                        )
                                    }
                                }
                                .transition(.opacity)
                            }

                            LiquidGlassHairlineDivider()

                            HStack(spacing: 8) {
                                let modeOptions: [(mode: Int, icon: String, label: String)] = {
                                    if dualStemPair != nil {
                                        return [(0, "slider.vertical.3", String(localized: "Mixer")), (1, "square.grid.2x2", String(localized: "Grid")), (2, "list.bullet", String(localized: "List"))]
                                    }
                                    if allOutputsAreImages {
                                        return [(0, "rectangle.on.rectangle", String(localized: "Showcase")), (1, "square.grid.2x2", String(localized: "Grid")), (2, "list.bullet", String(localized: "List"))]
                                    }
                                    return [(1, "square.grid.2x2", String(localized: "Grid")), (2, "list.bullet", String(localized: "List"))]
                                }()
                                GlassEffectContainer(spacing: 2) {
                                    HStack(spacing: 2) {
                                        ForEach(modeOptions, id: \.mode) { opt in
                                            let isSelected = activeMultiMode == opt.mode
                                            Button {
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                                    outputDisplayMode = opt.mode
                                                }
                                            } label: {
                                                Image(systemName: opt.icon)
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                                    .frame(width: 28, height: 26)
                                                    .background {
                                                        if isSelected {
                                                            Capsule(style: .continuous)
                                                                .fill(cardAccent)
                                                                .matchedGeometryEffect(id: "studioMultiOutputMode", in: multiOutputModeNamespace)
                                                        }
                                                    }
                                            }
                                            .buttonStyle(.plain)
                                            .help(opt.label)
                                            .accessibilityLabel(Text(opt.label))
                                        }
                                    }
                                    .padding(3)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }

                                let uniqueExts = Set(result.outputFiles.map { $0.fileExtension.uppercased() }.filter { !$0.isEmpty })
                                let batchCountLabel: String = {
                                    if uniqueExts.count == 1, let onlyExt = uniqueExts.first {
                                        return "\(result.outputFiles.count) \(onlyExt)"
                                    }
                                    return String(localized: "\(result.outputFiles.count) files")
                                }()
                                let quickBatchAction: (title: String, symbol: String, prompt: String)? = {
                                    let exts = result.outputFiles.map { $0.fileExtension.lowercased() }
                                    let imgExts: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "avif"]
                                    let vidExts: Set<String> = ["mp4", "mov", "m4v", "mkv", "webm"]
                                    let audExts: Set<String> = ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus"]
                                    let txtExts: Set<String> = ["md", "markdown", "txt", "srt", "vtt"]
                                    let dataExts: Set<String> = ["csv", "tsv", "json"]
                                    if exts.allSatisfy({ imgExts.contains($0) }) {
                                        return (String(localized: "Combine PDF"), "doc.richtext", String(localized: "Combine these images into a single PDF"))
                                    }
                                    if exts.allSatisfy({ $0 == "pdf" }) {
                                        return (String(localized: "Merge PDF"), "doc.on.doc", String(localized: "Merge all PDFs into a single PDF"))
                                    }
                                    if exts.allSatisfy({ vidExts.contains($0) }) {
                                        return (String(localized: "Merge MP4"), "film.stack", String(localized: "Merge all videos into a single MP4"))
                                    }
                                    if exts.allSatisfy({ audExts.contains($0) }) {
                                        return (String(localized: "Merge M4A"), "waveform", String(localized: "Merge all audio clips into one M4A"))
                                    }
                                    if exts.allSatisfy({ txtExts.contains($0) }) {
                                        return (String(localized: "Merge .md"), "doc.text", String(localized: "Merge all text documents into a single Markdown file"))
                                    }
                                    if exts.allSatisfy({ dataExts.contains($0) }) {
                                        return (String(localized: "Analyze Data"), "chart.bar.fill", String(localized: "Analyze these data files and summarize key findings"))
                                    }
                                    return nil
                                }()

                                Text(batchCountLabel)
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)

                                if let totalBytes = result.totalOutputBytes, totalBytes > 0 {
                                    Text("· \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                if let saved = sizeSavingsPercent, saved > 0, isCompact {
                                    Text("−\(saved)%")
                                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .glassEffect(.regular.tint(Color.green.opacity(colorScheme == .dark ? 0.20 : 0.12)), in: Capsule())
                                }

                                Spacer(minLength: 6)

                                GlassEffectContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button {
                                            saveAllOutputsAsZIP(result.outputFiles)
                                        } label: {
                                            Label(
                                                isBundlingZIP ? "Zipping…" : "Save ZIP",
                                                systemImage: "doc.zipper"
                                            )
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 14)
                                            .frame(height: 32)
                                            .background(
                                                LinearGradient(
                                                    colors: [cardAccent, cardSecondaryAccent],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                in: Capsule()
                                            )
                                            .overlay {
                                                Capsule()
                                                    .strokeBorder(
                                                        LinearGradient(
                                                            colors: [.white.opacity(0.42), .white.opacity(0.06)],
                                                            startPoint: .top,
                                                            endPoint: .bottom
                                                        ),
                                                        lineWidth: 0.75
                                                    )
                                            }
                                            .shadow(color: cardAccent.opacity(colorScheme == .dark ? 0.38 : 0.24), radius: 8, y: 3)
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .disabled(isBundlingZIP)

                                        if let quickBatchAction, !isCompact {
                                            Button {
                                                let urls = result.outputFiles.map(\.url)
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                    model.useOutputAsInput(urls)
                                                    model.runFollowUpPrompt(quickBatchAction.prompt)
                                                }
                                            } label: {
                                                Label(quickBatchAction.title, systemImage: quickBatchAction.symbol)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .padding(.horizontal, 12)
                                                    .frame(height: 32)
                                                    .glassEffect(.regular.interactive(), in: Capsule())
                                            }
                                            .buttonStyle(TactileGlassButtonStyle())
                                        }

                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                model.useOutputAsInput(result.outputFiles.map(\.url))
                                            }
                                        } label: {
                                            Image(systemName: "arrow.uturn.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Continue in Studio")
                                        .accessibilityLabel(Text("Continue in Studio"))

                                        ShareLink(items: result.outputFiles.map(\.url)) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Share all files")

                                        Menu {
                                            if let quickBatchAction, isCompact {
                                                Button {
                                                    let urls = result.outputFiles.map(\.url)
                                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                        model.useOutputAsInput(urls)
                                                        model.runFollowUpPrompt(quickBatchAction.prompt)
                                                    }
                                                } label: {
                                                    Label(quickBatchAction.title, systemImage: quickBatchAction.symbol)
                                                }
                                            }
                                            #if os(iOS)
                                            if allOutputsAreImages {
                                                Button {
                                                    saveMediaToPhotoLibrary(result.outputFiles.map(\.url))
                                                } label: {
                                                    Label("Save All to Photos", systemImage: "photo.badge.arrow.down")
                                                }
                                            }
                                            #endif
                                            if allOutputsAreImages && result.outputFiles.count >= 2 {
                                                Button {
                                                    let urls = result.outputFiles.map(\.url)
                                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                        model.useOutputAsInput(urls)
                                                        model.runFollowUpPrompt(String(localized: "Make a photo collage from these images"))
                                                    }
                                                } label: {
                                                    Label("Create Collage", systemImage: "rectangle.grid.2x2")
                                                }
                                                Button {
                                                    let urls = result.outputFiles.map(\.url)
                                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                        model.useOutputAsInput(urls)
                                                        model.runFollowUpPrompt(String(localized: "Pick the sharpest best photos using Vision"))
                                                    }
                                                } label: {
                                                    Label("Pick Best Photos", systemImage: "sparkles.rectangle.stack")
                                                }
                                            }
                                            if result.outputFiles.count >= 2 && result.outputFiles.allSatisfy({ ["mp3", "m4a", "wav", "flac", "aac", "ogg", "opus", "caf", "aiff"].contains($0.fileExtension.lowercased()) }) {
                                                Button {
                                                    let urls = result.outputFiles.map(\.url)
                                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                        model.useOutputAsInput(urls)
                                                        model.runFollowUpPrompt(String(localized: "Crossfade merge these audio tracks smoothly"))
                                                    }
                                                } label: {
                                                    Label("Crossfade Merge", systemImage: "waveform.path")
                                                }
                                            }
                                            if result.outputFiles.count == 2 && result.outputFiles.allSatisfy({ ["mp4", "mov", "m4v", "mkv", "webm"].contains($0.fileExtension.lowercased()) }) {
                                                Button {
                                                    let urls = result.outputFiles.map(\.url)
                                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                        model.useOutputAsInput(urls)
                                                        model.runFollowUpPrompt(String(localized: "Create a side-by-side split-screen comparison video"))
                                                    }
                                                } label: {
                                                    Label("Split-Screen Compare", systemImage: "rectangle.split.2x1")
                                                }
                                                Button {
                                                    let urls = result.outputFiles.map(\.url)
                                                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                        model.useOutputAsInput(urls)
                                                        model.runFollowUpPrompt(String(localized: "Compare SSIM and PSNR video quality between these 2 videos"))
                                                    }
                                                } label: {
                                                    Label("Compare Quality (SSIM/PSNR)", systemImage: "checkmark.seal")
                                                }
                                            }
                                            #if os(macOS)
                                            Button {
                                                NSWorkspace.shared.activateFileViewerSelecting(result.outputFiles.map(\.url))
                                            } label: {
                                                Label("Reveal All in Finder", systemImage: "folder")
                                            }
                                            #endif
                                        } label: {
                                            Image(systemName: "ellipsis")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 32, height: 32)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        #if os(macOS)
                                        .menuStyle(.borderlessButton)
                                        .menuIndicator(.hidden)
                                        .help("More actions")
                                        #endif
                                        .accessibilityLabel(Text("More actions"))
                                    }
                                }
                            }
                        })
                    }
                }

                // Interactive clarification options when the agent asks a clarifying question
                if let clarification = result.clarification, !clarification.options.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        LiquidGlassHairlineDivider()
                            .opacity(0.65)

                        ScrollView(.horizontal, showsIndicators: false) {
                            GlassEffectContainer(spacing: 6) {
                                HStack(spacing: 6) {
                                    ForEach(clarification.options, id: \.self) { option in
                                        StudioQuickFollowUpPill(
                                            title: option,
                                            accentTint: cardAccent
                                        ) {
                                            #if os(iOS)
                                            hapticRunCount += 1
                                            #endif
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                model.answerClarification(option)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }

                // Minimal interactive next-step action strip tailored to the output format
                let quickFollowUps = Array(model.contextualFollowUpPrompts(for: result).prefix(3))
                if !quickFollowUps.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        LiquidGlassHairlineDivider()
                            .opacity(0.65)

                        ScrollView(.horizontal, showsIndicators: false) {
                            GlassEffectContainer(spacing: 6) {
                                HStack(spacing: 6) {
                                    ForEach(quickFollowUps, id: \.self) { nextPrompt in
                                        StudioQuickFollowUpPill(
                                            title: nextPrompt,
                                            accentTint: cardAccent
                                        ) {
                                            #if os(iOS)
                                            hapticRunCount += 1
                                            #endif
                                            let outputURLs = result.outputFiles.map(\.url)
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                if !outputURLs.isEmpty {
                                                    model.useOutputAsInput(outputURLs)
                                                }
                                                model.runFollowUpPrompt(nextPrompt)
                                            }
                                        }
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .id(result.id)
            .transition(.opacity.combined(with: .scale(scale: 0.985)))
        }
        .overlay {
            StudioChameleonAuraOverlay(
                primaryTint: cardAccent,
                secondaryTint: cardSecondaryAccent,
                cornerRadius: cardCornerRadius,
                shimmerTrigger: result.id,
                pointerLocation: resultCardPointerLocation
            )
        }
        .background {
            GeometryReader { geo in
                Color.clear
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        switch phase {
                        case .active(let pt):
                            let w = max(1, geo.size.width)
                            let h = max(1, geo.size.height)
                            resultCardPointerLocation = UnitPoint(x: pt.x / w, y: pt.y / h)
                        case .ended:
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) {
                                resultCardPointerLocation = nil
                            }
                        }
                    }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: cardAccent)
        #if os(iOS)
        .sensoryFeedback(.success, trigger: result.id)
        #endif
        )
    }

    // MARK: - Helpers

    private var isLoadingPhotosFlag: Bool {
        #if os(iOS)
        isLoadingPhotos
        #else
        false
        #endif
    }

    private func dismissKeyboard() {
        isPromptFocused = false
        #if os(iOS)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    private func triggerRunIfPossible() {
        guard model.canRun else { return }
        #if os(iOS)
        hapticRunCount += 1
        #endif
        dismissKeyboard()
        model.runPrompt()
    }


    private func copyToClipboard(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        triggerCopiedFeedback()
    }

    private func copyImageToClipboard(_ url: URL) {
        #if os(macOS)
        guard let image = NSImage(contentsOf: url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        #else
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return }
        UIPasteboard.general.image = image
        #endif
        triggerCopiedFeedback()
    }

    private func copyCGImageToClipboard(_ cgImage: CGImage) {
        #if os(macOS)
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        #else
        UIPasteboard.general.image = UIImage(cgImage: cgImage)
        #endif
        triggerCopiedFeedback()
    }

    private func copyFileTextToClipboard(_ url: URL) {
        guard let data = try? Data(contentsOf: url) else { return }
        let decoded = StudioAdvancedEngines.decodeTextData(data)
        guard !decoded.isEmpty else { return }
        copyToClipboard(decoded)
    }

    private func triggerCopiedFeedback() {
        copiedFeedback = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copiedFeedback = false
        }
    }

    private func saveMediaToPhotoLibrary(_ urls: [URL]) {
        #if os(iOS)
        guard !urls.isEmpty else { return }
        Task {
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else { return }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    for url in urls {
                        if ContentViewModelSupport.isVideoInputURL(url) {
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                        } else if ContentViewModelSupport.isImageInputURL(url) {
                            PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                        }
                    }
                }
                savedToPhotosFeedback = true
                try? await Task.sleep(for: .seconds(1.6))
                savedToPhotosFeedback = false
            } catch {
                // Silently ignore photo library export cancellations
            }
        }
        #endif
    }

    private func openOutputWithSystemApp(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        previewURL = url
        #endif
    }

    private func exportTextAsMarkdown(_ text: String, title: String) {
        let sanitized = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = sanitized.isEmpty ? "StudioNote" : sanitized
        let data = Data(text.utf8)
        exportContentType = StudioExportFileDocument.preferredExportType(forExtension: "md")
        exportDefaultFilename = "\(baseName).md"
        exportDocument = StudioExportFileDocument(data: data)
        isExportingFile = true
    }

    private func exportTextAsPlainText(_ text: String, title: String) {
        let sanitized = title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = sanitized.isEmpty ? "StudioNote" : sanitized
        let data = Data(text.utf8)
        exportContentType = StudioExportFileDocument.preferredExportType(forExtension: "txt")
        exportDefaultFilename = "\(baseName).txt"
        exportDocument = StudioExportFileDocument(data: data)
        isExportingFile = true
    }

    private func prepareExport(for file: StudioOutputFile) {
        guard let data = try? Data(contentsOf: file.url) else { return }
        let ext = file.url.pathExtension.lowercased()
        exportContentType = StudioExportFileDocument.preferredExportType(forExtension: ext)
        exportDefaultFilename = file.filename
        exportDocument = StudioExportFileDocument(data: data)
        isExportingFile = true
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
        guard !model.isRunning else { return false }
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
    let highlightTokens: [String]
    let isPinned: Bool
    var isTabAcceptable: Bool = false
    var isKeyboardSelected: Bool = false
    let accentTint: Color
    let action: () -> Void
    let onInsert: () -> Void
    let onTogglePin: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var highlightedPrompt: AttributedString {
        var attributed = AttributedString(prompt)
        guard !highlightTokens.isEmpty else { return attributed }

        for token in highlightTokens {
            var didMatch = false
            var searchStart = attributed.startIndex
            while searchStart < attributed.endIndex,
                  let range = attributed[searchStart..<attributed.endIndex].range(
                    of: token,
                    options: [.caseInsensitive, .diacriticInsensitive]
                  ) {
                attributed[range].foregroundColor = .primary
                attributed[range].font = .subheadline.weight(.semibold)
                searchStart = range.upperBound
                didMatch = true
            }
            // Organic Korean Chosung prefix highlight (e.g. typing "ㅂㄱ" highlights "배경")
            if !didMatch, Self.isPureHangulChosung(token) {
                let targetChosung = Self.chosungSequence(of: prompt)
                if let chRange = targetChosung.range(of: token) {
                    let startOffset = targetChosung.distance(from: targetChosung.startIndex, to: chRange.lowerBound)
                    let length = targetChosung.distance(from: chRange.lowerBound, to: chRange.upperBound)
                    if startOffset + length <= prompt.count {
                        let sIdx = prompt.index(prompt.startIndex, offsetBy: startOffset)
                        let eIdx = prompt.index(sIdx, offsetBy: length)
                        if let attrStart = AttributedString.Index(sIdx, within: attributed),
                           let attrEnd = AttributedString.Index(eIdx, within: attributed) {
                            attributed[attrStart..<attrEnd].foregroundColor = .primary
                            attributed[attrStart..<attrEnd].font = .subheadline.weight(.semibold)
                        }
                    }
                }
            }
        }
        return attributed
    }

    private static let hangulChosungList: [Character] = [
        "ㄱ", "ㄲ", "ㄴ", "ㄷ", "ㄸ", "ㄹ", "ㅁ", "ㅂ", "ㅃ", "ㅅ",
        "ㅆ", "ㅇ", "ㅈ", "ㅉ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ"
    ]

    private static func isPureHangulChosung(_ token: String) -> Bool {
        !token.isEmpty && token.unicodeScalars.allSatisfy { (0x3131...0x314E).contains($0.value) }
    }

    private static func chosungSequence(of text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for ch in text {
            if let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1,
               scalar.value >= 0xAC00 && scalar.value <= 0xD7A3 {
                let idx = Int((scalar.value - 0xAC00) / 588)
                result.append(hangulChosungList[idx])
            } else {
                result.append(ch)
            }
        }
        return result
    }

    var body: some View {
        let isActive = isHovered || isKeyboardSelected
        HStack(spacing: 6) {
            Button(action: action) {
                Text(highlightedPrompt)
                    .font(.subheadline)
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .offset(x: (!reduceMotion && isActive) ? 4 : 0)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.0, pressedScale: 0.985))

            #if os(macOS)
            if isHovered {
                Button(action: onInsert) {
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentTint)
                        .frame(width: 24, height: 24)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.92))
                .padding(.trailing, 8)
                .help("Insert into Prompt")
                .accessibilityLabel(Text("Insert into Prompt"))
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            } else if isKeyboardSelected {
                Text("↵")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(accentTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .glassEffect(.regular.tint(accentTint.opacity(colorScheme == .dark ? 0.24 : 0.14)), in: Capsule())
                    .padding(.trailing, 8)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
            } else if isTabAcceptable {
                Text("⇥")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .glassEffect(.regular.tint(accentTint.opacity(colorScheme == .dark ? 0.16 : 0.09)), in: Capsule())
                    .padding(.trailing, 8)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
            }
            #endif
        }
        .background {
            if isActive {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        accentTint.opacity(colorScheme == .dark ? (isKeyboardSelected ? 0.20 : 0.14) : (isKeyboardSelected ? 0.12 : 0.08))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.24 : 0.65),
                                        accentTint.opacity(isKeyboardSelected ? 0.36 : 0.18)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.7
                            )
                    }
            }
        }
        .contextMenu {
            Button(action: action) {
                Label("Run Now", systemImage: "play.fill")
            }
            Button(action: onInsert) {
                Label("Insert into Prompt", systemImage: "text.insert")
            }
            Button(action: onTogglePin) {
                Label(
                    isPinned ? "Remove Saved Recipe" : "Save as Recipe",
                    systemImage: isPinned ? "bookmark.slash" : "bookmark"
                )
            }
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                isHovered = hovering
            }
        }
        .help("Siri: \(siriHint)")
        #endif
    }
}

// MARK: - Format-Adaptive Output Result Components

private enum StudioOutputFileCategory: Equatable {
    case image(hasAlphaPotential: Bool)
    case video
    case audio(isRingtone: Bool)
    case pdf
    case model3D
    case mapRoute
    case vectorSVG
    case ebookEPUB
    case colorLUT
    case midi
    case font
    case haptics
    case database
    case lyrics
    case colorPalette
    case walletPass
    case sheetMusic
    case flashcardDeck
    case diffPatch
    case plistCatalog
    case officeExcel
    case officeWord
    case encryptedVault
    case certificate
    case notebook
    case email
    case comicBook
    case mermaidDiagram
    case presentation
    case chordSheet
    case mindMap
    case bibliography
    case networkTrace
    case iccProfile
    case latexDoc
    case rssFeed
    case subtitle
    case excalidraw
    case configSpec
    case gcode
    case designTokens
    case lottie
    case materialX
    case cadDXF
    case graphql
    case metalShader
    case meshGradient
    case httpRequest
    case regexLab
    case cronSchedule
    case protobuf
    case parallaxCard
    case receiptLedger
    case beatGrid
    case sqlSchema
    case contrastLab
    case soundscape
    case appIconKit
    case timeline
    case clauseXRay
    case kineticPoster
    case photoCoach
    case vocalIQ
    case styleLab
    case decisionMatrix
    case actionHub
    case bestShot
    case soundRadar
    case privacyShield
    case paceDirector
    case semanticAtlas
    case codeForge
    case dataScope
    case faceCast
    case videoHighlights
    case audioID
    case tableForge
    case speechDiarize
    case relightStudio
    case exifLab
    case spatialStage
    case mathLab
    case smartChapters
    case harmonyLab
    case fileXRay
    case calendar
    case contact
    case webpage
    case textData
    case archive
    case generic

    static func classify(url: URL) -> StudioOutputFileCategory {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png", "apng", "webp", "tiff", "tif", "heic", "heif", "heics", "avif":
            return .image(hasAlphaPotential: true)
        case "jpg", "jpeg", "bmp", "gif", "dng", "cr2", "cr3", "nef", "nrw", "arw", "srf", "sr2", "raf", "orf", "rw2", "pef", "srw":
            return .image(hasAlphaPotential: ext == "gif")
        case "mp4", "mov", "m4v", "mkv", "webm", "avi", "ts", "flv", "wmv", "mxf", "3gp":
            return .video
        case "m4r":
            return .audio(isRingtone: true)
        case "mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "opus", "ogg", "caf", "ac3":
            return .audio(isRingtone: false)
        case "pdf":
            return .pdf
        case "usdz", "usd", "usda", "usdc", "obj", "scn", "dae", "stl":
            return .model3D
        case "gpx", "geojson", "kml":
            return .mapRoute
        case "svg":
            return .vectorSVG
        case "epub":
            return .ebookEPUB
        case "cube":
            return .colorLUT
        case "mid", "midi":
            return .midi
        case "ttf", "otf", "ttc":
            return .font
        case "ahap":
            return .haptics
        case "sqlite", "sqlite3", "db":
            return .database
        case "lrc":
            return .lyrics
        case "ase", "gpl":
            return .colorPalette
        case "pkpass":
            return .walletPass
        case "musicxml", "mxl":
            return .sheetMusic
        case "apkg":
            return .flashcardDeck
        case "diff", "patch":
            return .diffPatch
        case "plist", "xcstrings":
            return .plistCatalog
        case "xlsx":
            return .officeExcel
        case "docx":
            return .officeWord
        case "myvault":
            return .encryptedVault
        case "pem", "cer", "crt", "der":
            return .certificate
        case "ipynb":
            return .notebook
        case "eml":
            return .email
        case "cbz":
            return .comicBook
        case "mmd", "mermaid":
            return .mermaidDiagram
        case "pptx":
            return .presentation
        case "cho", "chordpro", "chopro", "crd":
            return .chordSheet
        case "opml":
            return .mindMap
        case "bib", "bibtex", "ris":
            return .bibliography
        case "har":
            return .networkTrace
        case "icc", "icm":
            return .iccProfile
        case "tex":
            return .latexDoc
        case "rss", "atom":
            return .rssFeed
        case "srt", "vtt", "sbv":
            return .subtitle
        case "excalidraw":
            return .excalidraw
        case "yaml", "yml", "toml":
            return .configSpec
        case "gcode", "gco", "nc":
            return .gcode
        case "mtlx":
            return .materialX
        case "dxf":
            return .cadDXF
        case "graphql", "gql":
            return .graphql
        case "metal", "glsl", "wgsl":
            return .metalShader
        case "http", "rest":
            return .httpRequest
        case "proto":
            return .protobuf
        case "sql":
            return .sqlSchema
        case "json":
            let lowerName = url.lastPathComponent.lowercased()
            if lowerName.hasSuffix(".tokens.json") {
                return .designTokens
            }
            if lowerName.hasSuffix(".lottie.json") {
                return .lottie
            }
            if lowerName.hasSuffix(".mesh.json") {
                return .meshGradient
            }
            if lowerName.hasSuffix(".regex.json") {
                return .regexLab
            }
            if lowerName.hasSuffix(".cron.json") {
                return .cronSchedule
            }
            if lowerName.hasSuffix(".parallax.json") {
                return .parallaxCard
            }
            if lowerName.hasSuffix(".receipt.json") {
                return .receiptLedger
            }
            if lowerName.hasSuffix(".beatgrid.json") {
                return .beatGrid
            }
            if lowerName.hasSuffix(".a11y.json") {
                return .contrastLab
            }
            if lowerName.hasSuffix(".soundscape.json") {
                return .soundscape
            }
            if lowerName.hasSuffix(".iconkit.json") {
                return .appIconKit
            }
            if lowerName.hasSuffix(".timeline.json") {
                return .timeline
            }
            if lowerName.hasSuffix(".xray.json") {
                return .clauseXRay
            }
            if lowerName.hasSuffix(".kinetic.json") {
                return .kineticPoster
            }
            if lowerName.hasSuffix(".photocoach.json") {
                return .photoCoach
            }
            if lowerName.hasSuffix(".vocaliq.json") {
                return .vocalIQ
            }
            if lowerName.hasSuffix(".stylelab.json") {
                return .styleLab
            }
            if lowerName.hasSuffix(".matrix.json") {
                return .decisionMatrix
            }
            if lowerName.hasSuffix(".actionhub.json") {
                return .actionHub
            }
            if lowerName.hasSuffix(".bestshot.json") {
                return .bestShot
            }
            if lowerName.hasSuffix(".soundradar.json") {
                return .soundRadar
            }
            if lowerName.hasSuffix(".privacyshield.json") {
                return .privacyShield
            }
            if lowerName.hasSuffix(".pacedirector.json") {
                return .paceDirector
            }
            if lowerName.hasSuffix(".semanticatlas.json") {
                return .semanticAtlas
            }
            if lowerName.hasSuffix(".codelab.json") {
                return .codeForge
            }
            if lowerName.hasSuffix(".datascope.json") {
                return .dataScope
            }
            if lowerName.hasSuffix(".facecast.json") {
                return .faceCast
            }
            if lowerName.hasSuffix(".highlights.json") {
                return .videoHighlights
            }
            if lowerName.hasSuffix(".audioid.json") {
                return .audioID
            }
            if lowerName.hasSuffix(".tableforge.json") {
                return .tableForge
            }
            if lowerName.hasSuffix(".diarize.json") {
                return .speechDiarize
            }
            if lowerName.hasSuffix(".relight.json") {
                return .relightStudio
            }
            if lowerName.hasSuffix(".exiflab.json") {
                return .exifLab
            }
            if lowerName.hasSuffix(".spatialstage.json") {
                return .spatialStage
            }
            if lowerName.hasSuffix(".mathlab.json") {
                return .mathLab
            }
            if lowerName.hasSuffix(".chapters.json") {
                return .smartChapters
            }
            if lowerName.hasSuffix(".harmonylab.json") {
                return .harmonyLab
            }
            if lowerName.hasSuffix(".filexray.json") {
                return .fileXRay
            }
            return .textData
        case "ics":
            return .calendar
        case "vcf":
            return .contact
        case "html", "htm":
            return .webpage
        case "txt", "md", "markdown", "csv", "tsv", "xml", "rtf",
             "swift", "py", "js", "jsx", "tsx", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "css", "sh":
            return .textData
        case "zip":
            return .archive
        default:
            return .generic
        }
    }

    var accentColor: Color {
        switch self {
        case .image: return Color(red: 0.16, green: 0.56, blue: 0.96)
        case .video: return Color(red: 0.92, green: 0.40, blue: 0.22)
        case .audio: return Color(red: 0.90, green: 0.27, blue: 0.52)
        case .pdf: return Color(red: 0.88, green: 0.26, blue: 0.26)
        case .model3D: return Color(red: 0.38, green: 0.44, blue: 0.96)
        case .mapRoute: return Color(red: 0.12, green: 0.72, blue: 0.56)
        case .vectorSVG: return Color(red: 0.52, green: 0.34, blue: 0.96)
        case .ebookEPUB: return Color(red: 0.95, green: 0.48, blue: 0.16)
        case .colorLUT: return Color(red: 0.14, green: 0.68, blue: 0.82)
        case .midi: return Color(red: 0.50, green: 0.34, blue: 0.96)
        case .font: return Color(red: 0.44, green: 0.36, blue: 0.94)
        case .haptics: return Color(red: 0.14, green: 0.80, blue: 0.96)
        case .database: return Color(red: 0.14, green: 0.64, blue: 0.96)
        case .lyrics: return Color(red: 0.92, green: 0.28, blue: 0.56)
        case .colorPalette: return Color(red: 0.94, green: 0.44, blue: 0.32)
        case .walletPass: return Color(red: 0.16, green: 0.44, blue: 0.88)
        case .sheetMusic: return Color(red: 0.42, green: 0.36, blue: 0.96)
        case .flashcardDeck: return Color(red: 0.10, green: 0.66, blue: 0.88)
        case .diffPatch: return Color(red: 0.14, green: 0.72, blue: 0.50)
        case .plistCatalog: return Color(red: 0.24, green: 0.56, blue: 0.96)
        case .officeExcel: return Color(red: 0.08, green: 0.66, blue: 0.42)
        case .officeWord: return Color(red: 0.16, green: 0.46, blue: 0.94)
        case .encryptedVault: return Color(red: 0.28, green: 0.36, blue: 0.92)
        case .certificate: return Color(red: 0.10, green: 0.74, blue: 0.48)
        case .notebook: return Color(red: 0.94, green: 0.46, blue: 0.14)
        case .email: return Color(red: 0.14, green: 0.56, blue: 0.96)
        case .comicBook: return Color(red: 0.86, green: 0.32, blue: 0.54)
        case .mermaidDiagram: return Color(red: 0.14, green: 0.64, blue: 0.96)
        case .presentation: return Color(red: 0.22, green: 0.46, blue: 0.96)
        case .chordSheet: return Color(red: 0.90, green: 0.42, blue: 0.22)
        case .mindMap: return Color(red: 0.16, green: 0.56, blue: 0.98)
        case .bibliography: return Color(red: 0.34, green: 0.42, blue: 0.90)
        case .networkTrace: return Color(red: 0.08, green: 0.70, blue: 0.50)
        case .iccProfile: return Color(red: 0.14, green: 0.72, blue: 0.88)
        case .latexDoc: return Color(red: 0.24, green: 0.36, blue: 0.88)
        case .rssFeed: return Color(red: 0.96, green: 0.48, blue: 0.14)
        case .subtitle: return Color(red: 0.96, green: 0.48, blue: 0.16)
        case .excalidraw: return Color(red: 0.42, green: 0.36, blue: 0.96)
        case .configSpec: return Color(red: 0.08, green: 0.64, blue: 0.94)
        case .gcode: return Color(red: 0.08, green: 0.78, blue: 0.94)
        case .designTokens: return Color(red: 0.88, green: 0.30, blue: 0.62)
        case .lottie: return Color(red: 0.22, green: 0.74, blue: 0.98)
        case .materialX: return Color(red: 0.56, green: 0.62, blue: 0.74)
        case .cadDXF: return Color(red: 0.16, green: 0.62, blue: 1.0)
        case .graphql: return Color(red: 0.88, green: 0.24, blue: 0.58)
        case .metalShader: return Color(red: 0.44, green: 0.36, blue: 0.98)
        case .meshGradient: return Color(red: 0.22, green: 0.72, blue: 0.98)
        case .httpRequest: return Color(red: 0.08, green: 0.72, blue: 0.52)
        case .regexLab: return Color(red: 0.56, green: 0.34, blue: 0.98)
        case .cronSchedule: return Color(red: 0.14, green: 0.68, blue: 0.88)
        case .protobuf: return Color(red: 0.14, green: 0.56, blue: 0.98)
        case .parallaxCard: return Color(red: 0.22, green: 0.68, blue: 0.98)
        case .receiptLedger: return Color(red: 0.08, green: 0.72, blue: 0.56)
        case .beatGrid: return Color(red: 0.94, green: 0.26, blue: 0.44)
        case .sqlSchema: return Color(red: 0.16, green: 0.56, blue: 0.96)
        case .contrastLab: return Color(red: 0.14, green: 0.66, blue: 0.52)
        case .soundscape: return Color(red: 0.06, green: 0.65, blue: 0.91)
        case .appIconKit: return Color(red: 0.24, green: 0.51, blue: 0.96)
        case .timeline: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .clauseXRay: return Color(red: 0.94, green: 0.36, blue: 0.32)
        case .kineticPoster: return Color(red: 0.96, green: 0.25, blue: 0.44)
        case .photoCoach: return Color(red: 0.98, green: 0.45, blue: 0.09)
        case .vocalIQ: return Color(red: 0.02, green: 0.71, blue: 0.83)
        case .styleLab: return Color(red: 0.55, green: 0.36, blue: 0.96)
        case .decisionMatrix: return Color(red: 0.23, green: 0.51, blue: 0.96)
        case .actionHub: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .bestShot: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .soundRadar: return Color(red: 0.02, green: 0.71, blue: 0.83)
        case .privacyShield: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .paceDirector: return Color(red: 0.96, green: 0.25, blue: 0.37)
        case .semanticAtlas: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .codeForge: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .dataScope: return Color(red: 0.05, green: 0.65, blue: 0.91)
        case .faceCast: return Color(red: 0.93, green: 0.28, blue: 0.60)
        case .videoHighlights: return Color(red: 0.96, green: 0.25, blue: 0.37)
        case .audioID: return Color(red: 0.02, green: 0.71, blue: 0.83)
        case .tableForge: return Color(red: 0.05, green: 0.65, blue: 0.91)
        case .speechDiarize: return Color(red: 0.96, green: 0.25, blue: 0.37)
        case .relightStudio: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .exifLab: return Color(red: 0.06, green: 0.73, blue: 0.51)
        case .spatialStage: return Color(red: 0.55, green: 0.36, blue: 0.96)
        case .mathLab: return Color(red: 0.39, green: 0.40, blue: 0.95)
        case .smartChapters: return Color(red: 0.93, green: 0.28, blue: 0.60)
        case .harmonyLab: return Color(red: 0.98, green: 0.45, blue: 0.09)
        case .fileXRay: return Color(red: 0.05, green: 0.65, blue: 0.91)
        case .calendar: return Color(red: 0.94, green: 0.32, blue: 0.26)
        case .contact: return Color(red: 0.18, green: 0.68, blue: 0.54)
        case .webpage: return Color(red: 0.22, green: 0.50, blue: 0.95)
        case .textData: return Color(red: 0.44, green: 0.40, blue: 0.90)
        case .archive: return Color(red: 0.84, green: 0.56, blue: 0.14)
        case .generic: return StudioWorkspaceView.studioPrimaryTint
        }
    }

    var secondaryAccentColor: Color {
        switch self {
        case .image: return .cyan
        case .video: return StudioWorkspaceView.studioSecondaryTint
        case .audio: return .purple
        case .pdf: return .orange
        case .model3D: return .cyan
        case .mapRoute: return .teal
        case .vectorSVG: return .pink
        case .ebookEPUB: return .yellow
        case .colorLUT: return .orange
        case .midi: return .cyan
        case .font: return .teal
        case .haptics: return .pink
        case .database: return .indigo
        case .lyrics: return .purple
        case .colorPalette: return .yellow
        case .walletPass: return .cyan
        case .sheetMusic: return .teal
        case .flashcardDeck: return .green
        case .diffPatch: return .pink
        case .plistCatalog: return .indigo
        case .officeExcel: return .teal
        case .officeWord: return .indigo
        case .encryptedVault: return .cyan
        case .certificate: return .teal
        case .notebook: return .purple
        case .email: return .indigo
        case .comicBook: return .orange
        case .mermaidDiagram: return .indigo
        case .presentation: return .teal
        case .chordSheet: return .yellow
        case .mindMap: return .teal
        case .bibliography: return .teal
        case .networkTrace: return .cyan
        case .iccProfile: return .pink
        case .latexDoc: return .teal
        case .rssFeed: return .purple
        case .subtitle: return .teal
        case .excalidraw: return .cyan
        case .configSpec: return .mint
        case .gcode: return .blue
        case .designTokens: return .indigo
        case .lottie: return .pink
        case .materialX: return .cyan
        case .cadDXF: return .teal
        case .graphql: return .indigo
        case .metalShader: return .cyan
        case .meshGradient: return .pink
        case .httpRequest: return .cyan
        case .regexLab: return .cyan
        case .cronSchedule: return .indigo
        case .protobuf: return .teal
        case .parallaxCard: return .indigo
        case .receiptLedger: return .cyan
        case .beatGrid: return .purple
        case .sqlSchema: return .teal
        case .contrastLab: return .indigo
        case .soundscape: return .indigo
        case .appIconKit: return .purple
        case .timeline: return .cyan
        case .clauseXRay: return .orange
        case .kineticPoster: return .purple
        case .photoCoach: return .cyan
        case .vocalIQ: return .indigo
        case .styleLab: return .pink
        case .decisionMatrix: return .green
        case .actionHub: return .blue
        case .bestShot: return .pink
        case .soundRadar: return .purple
        case .privacyShield: return .cyan
        case .paceDirector: return .purple
        case .semanticAtlas: return .cyan
        case .codeForge: return .cyan
        case .dataScope: return .purple
        case .faceCast: return .purple
        case .videoHighlights: return .orange
        case .audioID: return .indigo
        case .tableForge: return .teal
        case .speechDiarize: return .cyan
        case .relightStudio: return .pink
        case .exifLab: return .cyan
        case .spatialStage: return .cyan
        case .mathLab: return .cyan
        case .smartChapters: return .purple
        case .harmonyLab: return .pink
        case .fileXRay: return .indigo
        case .calendar: return .orange
        case .contact: return .teal
        case .webpage: return .indigo
        case .textData: return .blue
        case .archive: return .yellow
        case .generic: return StudioWorkspaceView.studioSecondaryTint
        }
    }

    var symbolName: String {
        switch self {
        case .image: return "photo.fill"
        case .video: return "film.fill"
        case .audio(let isRingtone): return isRingtone ? "bell.badge.waveform.fill" : "waveform"
        case .pdf: return "doc.richtext.fill"
        case .model3D: return "arkit"
        case .mapRoute: return "map.fill"
        case .vectorSVG: return "scribble.variable"
        case .ebookEPUB: return "book.closed.fill"
        case .colorLUT: return "cube.fill"
        case .midi: return "pianokeys.inverse"
        case .font: return "textformat"
        case .haptics: return "iphone.radiowaves.left.and.right"
        case .database: return "cylinder.split.1x2.fill"
        case .lyrics: return "music.note.list"
        case .colorPalette: return "swatchpalette.fill"
        case .walletPass: return "wallet.pass.fill"
        case .sheetMusic: return "music.quarternote.3"
        case .flashcardDeck: return "rectangle.stack.fill"
        case .diffPatch: return "arrow.left.arrow.right.square.fill"
        case .plistCatalog: return "list.bullet.rectangle.fill"
        case .officeExcel: return "tablecells.fill"
        case .officeWord: return "doc.text.fill"
        case .encryptedVault: return "lock.shield.fill"
        case .certificate: return "checkerboard.shield"
        case .notebook: return "book.pages.fill"
        case .email: return "envelope.open.fill"
        case .comicBook: return "books.vertical.fill"
        case .mermaidDiagram: return "point.3.connected.trianglepath.dotted"
        case .presentation: return "rectangle.on.rectangle.angled"
        case .chordSheet: return "guitars.fill"
        case .mindMap: return "circle.hexagongrid.fill"
        case .bibliography: return "text.book.closed.fill"
        case .networkTrace: return "network"
        case .iccProfile: return "scope"
        case .latexDoc: return "function"
        case .rssFeed: return "dot.radiowaves.up.forward"
        case .subtitle: return "captions.bubble.fill"
        case .excalidraw: return "scribble.variable"
        case .configSpec: return "slider.horizontal.below.square.filled.and.square"
        case .gcode: return "cube.transparent.fill"
        case .designTokens: return "paintpalette.fill"
        case .lottie: return "sparkles.rectangle.stack.fill"
        case .materialX: return "circle.hexagongrid.circle.fill"
        case .cadDXF: return "ruler.fill"
        case .graphql: return "point.3.filled.connected.trianglepath.dotted"
        case .metalShader: return "wand.and.rays"
        case .meshGradient: return "circle.grid.3x3.fill"
        case .httpRequest: return "arrow.left.arrow.right.circle.fill"
        case .regexLab: return "text.magnifyingglass"
        case .cronSchedule: return "clock.arrow.2.circlepath"
        case .protobuf: return "shippingbox.fill"
        case .parallaxCard: return "square.stack.3d.forward.dottedline.fill"
        case .receiptLedger: return "receipt.fill"
        case .beatGrid: return "square.grid.4x3.fill"
        case .sqlSchema: return "cylinder.split.1x2.fill"
        case .contrastLab: return "circle.lefthalf.filled"
        case .soundscape: return "waveform.badge.magnifyingglass"
        case .appIconKit: return "app.badge.checkmark.fill"
        case .timeline: return "calendar.day.timeline.leading"
        case .clauseXRay: return "doc.text.magnifyingglass"
        case .kineticPoster: return "text.word.spacing"
        case .photoCoach: return "camera.viewfinder"
        case .vocalIQ: return "slider.vertical.3"
        case .styleLab: return "text.quote"
        case .decisionMatrix: return "scale.3d"
        case .actionHub: return "checklist"
        case .bestShot: return "crown.fill"
        case .soundRadar: return "waveform.badge.magnifyingglass"
        case .privacyShield: return "lock.shield.fill"
        case .paceDirector: return "film.stack.fill"
        case .semanticAtlas: return "point.3.connected.trianglepath.dotted"
        case .codeForge: return "chevron.left.forwardslash.chevron.right"
        case .dataScope: return "tablecells.badge.ellipsis"
        case .faceCast: return "person.2.crop.square.stack.fill"
        case .videoHighlights: return "sparkles.tv.fill"
        case .audioID: return "shazam.logo.fill"
        case .tableForge: return "tablecells.fill"
        case .speechDiarize: return "person.wave.2.fill"
        case .relightStudio: return "sun.max.fill"
        case .exifLab: return "camera.metering.matrix"
        case .spatialStage: return "dot.radiowaves.left.and.right"
        case .mathLab: return "function"
        case .smartChapters: return "list.bullet.rectangle.portrait.fill"
        case .harmonyLab: return "paintpalette.fill"
        case .fileXRay: return "waveform.path.ecg.rectangle.fill"
        case .calendar: return "calendar"
        case .contact: return "person.crop.circle.fill"
        case .webpage: return "safari.fill"
        case .textData: return "doc.text.fill"
        case .archive: return "doc.zipper"
        case .generic: return "doc.fill"
        }
    }

    var adaptiveBadgeLabel: String? {
        switch self {
        case .bestShot: "BEST SHOT"
        case .soundRadar: "RADAR"
        case .privacyShield: "SHIELD"
        case .paceDirector: "PACING"
        case .semanticAtlas: "ATLAS"
        case .codeForge: "CODE FORGE"
        case .dataScope: "DATA SCOPE"
        case .faceCast: "CAST"
        case .videoHighlights: "HIGHLIGHTS"
        case .audioID: "AUDIO ID"
        case .tableForge: "TABLE FORGE"
        case .speechDiarize: "DIARIZE"
        case .relightStudio: "RELIGHT"
        case .exifLab: "EXIF LAB"
        case .spatialStage: "3D STAGE"
        case .mathLab: "MATH LAB"
        case .smartChapters: "CHAPTERS"
        case .harmonyLab: "HARMONY"
        case .fileXRay: "X-RAY"
        case .photoCoach: "COACH"
        case .vocalIQ: "VOCAL IQ"
        case .styleLab: "STYLE"
        case .decisionMatrix: "MATRIX"
        case .actionHub: "ACTIONS"
        case .soundscape: "SOUNDSCAPE"
        case .appIconKit: "ICON KIT"
        case .timeline: "TIMELINE"
        case .clauseXRay: "X-RAY"
        case .kineticPoster: "KINETIC"
        case .parallaxCard: "PARALLAX"
        case .receiptLedger: "RECEIPT"
        case .beatGrid: "BEAT GRID"
        case .contrastLab: "A11Y"
        case .meshGradient: "MESH"
        case .regexLab: "REGEX"
        case .cronSchedule: "CRON"
        case .lottie: "LOTTIE"
        case .designTokens: "TOKENS"
        default: nil
        }
    }

    var primarySaveTitle: String {
        primarySaveTitle(for: "")
    }

    func primarySaveTitle(for fileExtension: String) -> String {
        let ext = fileExtension.lowercased()
        switch self {
        case .image:
            switch ext {
            case "png": return String(localized: "Save PNG")
            case "webp": return String(localized: "Save WebP")
            case "heic", "heif": return String(localized: "Save HEIC")
            case "jpg", "jpeg": return String(localized: "Save JPG")
            case "gif": return String(localized: "Save GIF")
            case "avif": return String(localized: "Save AVIF")
            case "tiff", "tif": return String(localized: "Save TIFF")
            default: return String(localized: "Save Image")
            }
        case .video:
            switch ext {
            case "mp4", "m4v": return String(localized: "Save MP4")
            case "mov": return String(localized: "Save MOV")
            case "webm": return String(localized: "Save WebM")
            case "mkv": return String(localized: "Save MKV")
            default: return String(localized: "Save Video")
            }
        case .audio(let isRingtone):
            if isRingtone { return String(localized: "Save Ringtone") }
            switch ext {
            case "mp3": return String(localized: "Save MP3")
            case "m4a", "aac": return String(localized: "Save M4A")
            case "wav": return String(localized: "Save WAV")
            case "flac": return String(localized: "Save FLAC")
            case "aiff", "aif": return String(localized: "Save AIFF")
            case "opus", "ogg": return String(localized: "Save Audio")
            default: return String(localized: "Save Audio")
            }
        case .pdf:
            return String(localized: "Save PDF")
        case .model3D:
            return ext == "usdz" ? String(localized: "Save USDZ") : String(localized: "Save 3D")
        case .mapRoute:
            return ext == "gpx" ? String(localized: "Save GPX") : String(localized: "Save Route")
        case .vectorSVG:
            return String(localized: "Save SVG")
        case .ebookEPUB:
            return String(localized: "Save EPUB")
        case .colorLUT:
            return String(localized: "Save LUT")
        case .midi:
            return String(localized: "Save MIDI")
        case .font:
            return String(localized: "Save Font")
        case .haptics:
            return String(localized: "Save AHAP")
        case .database:
            return String(localized: "Save DB")
        case .lyrics:
            return String(localized: "Save LRC")
        case .colorPalette:
            return ext == "gpl" ? String(localized: "Save GPL") : String(localized: "Save ASE")
        case .walletPass:
            return String(localized: "Save Pass")
        case .sheetMusic:
            return String(localized: "Save Score")
        case .flashcardDeck:
            return String(localized: "Save Deck")
        case .diffPatch:
            return String(localized: "Save Diff")
        case .plistCatalog:
            return ext == "xcstrings" ? String(localized: "Save Catalog") : String(localized: "Save Plist")
        case .officeExcel:
            return String(localized: "Save XLSX")
        case .officeWord:
            return String(localized: "Save DOCX")
        case .encryptedVault:
            return String(localized: "Save Vault")
        case .certificate:
            return ext == "der" ? String(localized: "Save DER") : String(localized: "Save Cert")
        case .notebook:
            return String(localized: "Save Notebook")
        case .email:
            return String(localized: "Save Email")
        case .comicBook:
            return String(localized: "Save CBZ")
        case .mermaidDiagram:
            return String(localized: "Save Diagram")
        case .presentation:
            return String(localized: "Save PPTX")
        case .chordSheet:
            return String(localized: "Save Chords")
        case .mindMap:
            return String(localized: "Save OPML")
        case .bibliography:
            return ext == "ris" ? String(localized: "Save RIS") : String(localized: "Save BibTeX")
        case .networkTrace:
            return String(localized: "Save HAR")
        case .iccProfile:
            return String(localized: "Save ICC")
        case .latexDoc:
            return String(localized: "Save LaTeX")
        case .rssFeed:
            return ext == "atom" ? String(localized: "Save Atom") : String(localized: "Save RSS")
        case .subtitle:
            return ext == "vtt" ? String(localized: "Save VTT") : String(localized: "Save SRT")
        case .excalidraw:
            return String(localized: "Save Sketch")
        case .configSpec:
            return ext == "toml" ? String(localized: "Save TOML") : String(localized: "Save YAML")
        case .gcode:
            return String(localized: "Save G-Code")
        case .designTokens:
            return String(localized: "Save Tokens")
        case .lottie:
            return String(localized: "Save Lottie")
        case .materialX:
            return String(localized: "Save MTLX")
        case .cadDXF:
            return String(localized: "Save DXF")
        case .graphql:
            return String(localized: "Save GraphQL")
        case .metalShader:
            return String(localized: "Save Shader")
        case .meshGradient:
            return String(localized: "Save Mesh")
        case .httpRequest:
            return String(localized: "Save HTTP")
        case .regexLab:
            return String(localized: "Save Regex")
        case .cronSchedule:
            return String(localized: "Save Cron")
        case .protobuf:
            return String(localized: "Save Proto")
        case .parallaxCard:
            return String(localized: "Save 3D Card")
        case .receiptLedger:
            return String(localized: "Save Receipt")
        case .beatGrid:
            return String(localized: "Save Beat")
        case .sqlSchema:
            return String(localized: "Save SQL")
        case .contrastLab:
            return String(localized: "Save Audit")
        case .soundscape:
            return String(localized: "Save Mix")
        case .appIconKit:
            return String(localized: "Save Icon Kit")
        case .timeline:
            return String(localized: "Save Timeline")
        case .clauseXRay:
            return String(localized: "Save X-Ray")
        case .kineticPoster:
            return String(localized: "Save Poster")
        case .photoCoach:
            return String(localized: "Save Coach")
        case .vocalIQ:
            return String(localized: "Save Profile")
        case .styleLab:
            return String(localized: "Save Lab")
        case .decisionMatrix:
            return String(localized: "Save Matrix")
        case .actionHub:
            return String(localized: "Save Hub")
        case .bestShot:
            return String(localized: "Save Picks")
        case .soundRadar:
            return String(localized: "Save Radar")
        case .privacyShield:
            return String(localized: "Save Audit")
        case .paceDirector:
            return String(localized: "Save Brief")
        case .semanticAtlas:
            return String(localized: "Save Atlas")
        case .codeForge:
            return String(localized: "Save Lab")
        case .dataScope:
            return String(localized: "Save Profile")
        case .faceCast:
            return String(localized: "Save Cast")
        case .videoHighlights:
            return String(localized: "Save Reel")
        case .audioID:
            return String(localized: "Save ID")
        case .tableForge:
            return String(localized: "Save Table")
        case .speechDiarize:
            return String(localized: "Save Transcript")
        case .relightStudio:
            return String(localized: "Save Relight")
        case .exifLab:
            return String(localized: "Save Audit")
        case .spatialStage:
            return String(localized: "Save Stage")
        case .mathLab:
            return String(localized: "Save Lab")
        case .smartChapters:
            return String(localized: "Save Chapters")
        case .harmonyLab:
            return String(localized: "Save Palette")
        case .fileXRay:
            return String(localized: "Save X-Ray")
        case .archive:
            return String(localized: "Save ZIP")
        case .textData:
            switch ext {
            case "csv", "tsv": return String(localized: "Save CSV")
            case "json": return String(localized: "Save JSON")
            case "yaml", "yml": return String(localized: "Save YAML")
            case "toml": return String(localized: "Save TOML")
            case "srt", "vtt": return String(localized: "Save SRT")
            case "md", "markdown": return String(localized: "Save .md")
            default: return String(localized: "Save Text")
            }
        case .calendar, .contact, .webpage, .generic:
            return String(localized: "Save")
        }
    }

    var systemOpenActionTitle: String? {
        switch self {
        case .calendar: return String(localized: "Add to Calendar")
        case .contact: return String(localized: "Add to Contacts")
        case .webpage: return String(localized: "Open in Browser")
        case .mapRoute: return String(localized: "Open in Maps")
        case .ebookEPUB: return String(localized: "Open in Books")
        default: return nil
        }
    }

    var systemOpenActionSymbol: String? {
        switch self {
        case .calendar: return "calendar.badge.plus"
        case .contact: return "person.crop.circle.badge.plus"
        case .webpage: return "safari"
        case .mapRoute: return "map.fill"
        case .ebookEPUB: return "book.fill"
        default: return nil
        }
    }
}

/// Subtle transparency grid rendered behind PNG/alpha image outputs so cutout subjects remain legible.
private struct StudioTransparencyCheckerboard: View {
    @Environment(\.colorScheme) private var colorScheme
    var squareSize: CGFloat = 10

    var body: some View {
        Canvas { context, size in
            let lightFill = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
            let darkFill = colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.015)
            let cols = Int(ceil(size.width / squareSize))
            let rows = Int(ceil(size.height / squareSize))
            for row in 0..<rows {
                for col in 0..<cols {
                    let rect = CGRect(
                        x: CGFloat(col) * squareSize,
                        y: CGFloat(row) * squareSize,
                        width: squareSize,
                        height: squareSize
                    )
                    context.fill(Path(rect), with: .color((row + col).isMultiple(of: 2) ? lightFill : darkFill))
                }
            }
        }
    }
}

/// Lightweight inline AVAudioPlayer controller with real PCM waveform extraction for tactile scrubbing.
@MainActor
@Observable
private final class StudioInlineAudioPlayerController: NSObject, AVAudioPlayerDelegate {
    var isPlaying = false
    var isLooping = false
    var currentTime: Double = 0
    var duration: Double = 0
    var playbackRate: Float = 1.0
    var loadedURL: URL?
    var audioSpecBadge: String? = nil
    var waveformBars: [CGFloat] = StudioInlineAudioPlayerController.placeholderBars

    var playbackRateLabel: String {
        if playbackRate == 1.5 { return "1.5×" }
        if playbackRate == 2.0 { return "2×" }
        return "1×"
    }

    private var player: AVAudioPlayer?
    private var progressTask: Task<Void, Never>?
    private var waveformTask: Task<Void, Never>?

    private static let placeholderBars: [CGFloat] = (0..<44).map { idx in
        let phase = Double(idx) * 0.42
        return CGFloat(0.22 + 0.48 * abs(sin(phase)) * (0.55 + 0.45 * cos(phase * 0.37)))
    }

    func load(url: URL) {
        if loadedURL == url, player != nil { return }
        stop()
        loadedURL = url
        playbackRate = 1.0
        isLooping = url.pathExtension.lowercased() == "m4r"
        waveformBars = Self.placeholderBars
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            newPlayer.delegate = self
            newPlayer.enableRate = true
            newPlayer.rate = playbackRate
            newPlayer.numberOfLoops = isLooping ? -1 : 0
            newPlayer.prepareToPlay()
            player = newPlayer
            duration = max(newPlayer.duration, 0)
            currentTime = 0
            let rateHz = (newPlayer.settings[AVSampleRateKey] as? Double) ?? 0
            let ch = newPlayer.numberOfChannels
            var specParts: [String] = []
            if rateHz >= 1000 {
                let khz = rateHz / 1000.0
                specParts.append(khz.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz))
            }
            if ch == 1 { specParts.append("Mono") } else if ch == 2 { specParts.append("Stereo") } else if ch > 2 { specParts.append("\(ch)ch") }
            audioSpecBadge = specParts.isEmpty ? nil : specParts.joined(separator: " · ")
        } catch {
            player = nil
            duration = 0
            currentTime = 0
            audioSpecBadge = nil
        }
        waveformTask?.cancel()
        waveformTask = Task.detached(priority: .utility) { [weak self] in
            let bars = await Self.extractWaveformBars(from: url, count: 44)
            guard !Task.isCancelled, let bars, !bars.isEmpty else { return }
            await MainActor.run {
                guard self?.loadedURL == url else { return }
                self?.waveformBars = bars
            }
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            progressTask?.cancel()
        } else {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            if player.currentTime >= max(player.duration - 0.05, 0) {
                player.currentTime = 0
                currentTime = 0
            }
            if player.play() {
                isPlaying = true
                startProgressLoop()
            }
        }
    }

    func toggleLoop() {
        isLooping.toggle()
        player?.numberOfLoops = isLooping ? -1 : 0
    }

    func cyclePlaybackRate() {
        if playbackRate == 1.0 {
            playbackRate = 1.5
        } else if playbackRate == 1.5 {
            playbackRate = 2.0
        } else {
            playbackRate = 1.0
        }
        player?.rate = playbackRate
    }

    func seek(toFraction fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        seek(to: clamped * max(duration, 0))
    }

    func seek(to time: Double) {
        guard let player else { return }
        let clamped = min(max(time, 0), max(player.duration, 0))
        player.currentTime = clamped
        currentTime = clamped
    }

    func stop() {
        progressTask?.cancel()
        progressTask = nil
        waveformTask?.cancel()
        waveformTask = nil
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
    }

    private func startProgressLoop() {
        progressTask?.cancel()
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player, player.isPlaying else { break }
                self.currentTime = player.currentTime
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.currentTime = self.duration
            self.progressTask?.cancel()
        }
    }

    private nonisolated static func extractWaveformBars(from url: URL, count: Int) async -> [CGFloat]? {
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else {
            return nil
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        reader.startReading()

        var samples: [Float] = []
        while let buf = output.copyNextSampleBuffer() {
            if Task.isCancelled { return nil }
            guard let block = CMSampleBufferGetDataBuffer(buf) else { continue }
            let len = CMBlockBufferGetDataLength(block)
            var data = Data(count: len)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                }
            }
            data.withUnsafeBytes { ptr in
                let int16Ptr = ptr.bindMemory(to: Int16.self)
                let step = max(1, int16Ptr.count / 96)
                for i in stride(from: 0, to: int16Ptr.count, by: step) {
                    samples.append(abs(Float(int16Ptr[i])) / Float(Int16.max))
                }
            }
        }
        guard !samples.isEmpty else { return nil }
        let chunk = max(1, samples.count / count)
        var rawPeaks = [Float](repeating: 0, count: count)
        var maxPeak: Float = 0.01
        for b in 0..<count {
            let s = b * chunk
            let e = min(samples.count, s + chunk)
            if s < e {
                let peak = samples[s..<e].max() ?? 0
                rawPeaks[b] = peak
                if peak > maxPeak { maxPeak = peak }
            }
        }
        return rawPeaks.map { CGFloat(max(0.14, min(1.0, $0 / maxPeak))) }
    }

    static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

/// Interactive tactile waveform scrubber inspired by Apple Voice Memos.
private struct StudioAudioWaveformScrubber: View {
    let bars: [CGFloat]
    let progress: Double
    let duration: TimeInterval
    let accentColor: Color
    var isPlaying: Bool = false
    let onSeek: (Double) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isScrubbing = false
    @State private var scrubFraction: Double = 0
    @State private var hoverFraction: Double? = nil
    @State private var scrubbedBarIndex: Int = -1

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = max(geo.size.height, 1)
            let count = max(bars.count, 1)
            let spacing: CGFloat = 2.5
            let barWidth = max(2, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
            let displayProgress = isScrubbing ? scrubFraction : min(max(progress, 0), 1)
            let activeCutoff = Int((displayProgress * Double(count)).rounded(.down))
            let hoverIndex: Int? = hoverFraction.map { Int(($0 * Double(count)).rounded(.down)) }
            let tooltipFraction: Double? = isScrubbing ? scrubFraction : hoverFraction

            ZStack(alignment: .topLeading) {
                HStack(alignment: .center, spacing: spacing) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { idx, amplitude in
                        let isPlayed = idx <= activeCutoff && displayProgress > 0
                        let isHead = idx == activeCutoff && displayProgress > 0
                        let dist = Double(idx - activeCutoff)
                        let hoverBoost: Double = {
                            guard !isScrubbing, let hIdx = hoverIndex else { return 0 }
                            let hDist = Double(idx - hIdx)
                            return 0.22 * exp(-(hDist * hDist) / 2.8)
                        }()
                        let liquidWaveBoost: CGFloat = {
                            if isScrubbing && displayProgress > 0 {
                                return CGFloat(1.0 + 0.28 * exp(-(dist * dist) / 3.4))
                            }
                            let playBoost: Double = (isPlaying && displayProgress > 0)
                                ? (0.13 * exp(-(dist * dist) / 2.2))
                                : (isHead ? 0.05 : 0)
                            return CGFloat(1.0 + max(playBoost, hoverBoost))
                        }()
                        Capsule(style: .continuous)
                            .fill(
                                isHead
                                    ? accentColor
                                    : (isPlayed
                                        ? accentColor.opacity(0.88)
                                        : Color.primary.opacity(hoverBoost > 0.06 ? (colorScheme == .dark ? 0.36 : 0.26) : (colorScheme == .dark ? 0.22 : 0.14)))
                            )
                            .frame(
                                width: isHead && isScrubbing ? barWidth + 1.4 : barWidth,
                                height: max(4, min(height, height * amplitude * liquidWaveBoost))
                            )
                            .shadow(
                                color: isHead ? accentColor.opacity(isPlaying || isScrubbing ? 0.58 : 0.35) : .clear,
                                radius: isHead ? (isScrubbing ? 7 : 4) : 0
                            )
                            .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.70), value: activeCutoff)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)

                if displayProgress > 0.005 {
                    let beamX = min(max(width * displayProgress, 2), width - 2)
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(colorScheme == .dark ? 0.85 : 0.92))
                        .frame(width: isScrubbing ? 2.5 : 1.5, height: isScrubbing ? height + 4 : height * 0.86)
                        .shadow(color: accentColor.opacity(0.65), radius: isScrubbing ? 6 : 3)
                        .position(x: beamX, y: height * 0.5)
                        .allowsHitTesting(false)
                }

                if let tipFrac = tooltipFraction, duration > 0 {
                    let previewSeconds = tipFrac * duration
                    let clampedX = min(max(width * tipFrac, 24), width - 24)
                    Text(StudioInlineAudioPlayerController.formatClock(previewSeconds))
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .glassEffect(.regular, in: Capsule())
                        .position(x: clampedX, y: -11)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.90)))
                }
            }
            .contentShape(Rectangle())
            #if os(macOS)
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let pt):
                    hoverFraction = min(max(pt.x / width, 0), 1)
                case .ended:
                    hoverFraction = nil
                }
            }
            #endif
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: scrubbedBarIndex)
            #endif
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        scrubFraction = fraction
                        let bucket = Int((fraction * Double(count)).rounded(.down))
                        if bucket != scrubbedBarIndex { scrubbedBarIndex = bucket }
                        if !isScrubbing { isScrubbing = true }
                        onSeek(fraction)
                    }
                    .onEnded { value in
                        let fraction = min(max(value.location.x / width, 0), 1)
                        onSeek(fraction)
                        isScrubbing = false
                    }
            )
        }
        .frame(height: 34)
    }
}

/// Lightweight parsed preview metadata for structured output files (.ics, .vcf, .html, .zip, text/code).
private nonisolated struct StudioStructuredFilePreview: Sendable {
    var title: String?
    var subtitle: String?
    var detail: String?
    var monthTag: String?
    var dayTag: String?
    var eventDurationBadge: String?
    var eventCountdownBadge: String?
    var initials: String?
    var contactEmail: String?
    var contactPhone: String?
    var contactWebsite: String?
    var snippet: String?
    var fullTextPreview: String?
    var themeColorHex: String?
    var secondaryThemeColorHex: String?
    var lineCount: Int?
    var wordCount: Int?
    var badgeDetail: String?
    var tableHeaders: [String] = []
    var tableRows: [[String]] = []
    var jsonNodes: [StudioJSONNode] = []
    var subtitleCues: [(timecode: String, text: String, secondaryLine: String?)] = []
    var zipEntries: [(name: String, size: Int64)] = []
    var zipExtensionSummary: [(ext: String, count: Int)] = []

    static func parse(url: URL) -> StudioStructuredFilePreview {
        let ext = url.pathExtension.lowercased()
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return StudioStructuredFilePreview()
        }

        if ext == "zip" {
            let entries = StudioZIPCentralDirectoryParser.parseEntries(from: data, maxEntries: 60)
            guard !entries.isEmpty else { return StudioStructuredFilePreview() }
            let itemNames = entries.prefix(3).map { URL(filePath: $0.name).lastPathComponent }
            let overflow = entries.count > 3 ? " +\(entries.count - 3)" : ""
            let countLabel = entries.count == 1 ? String(localized: "1 item") : String(localized: "\(entries.count) items")
            let mappedEntries: [(name: String, size: Int64)] = entries.map {
                (name: URL(filePath: $0.name).lastPathComponent, size: Int64(max(0, $0.uncompressedSize)))
            }
            var extCounts: [String: Int] = [:]
            for entry in mappedEntries {
                let e = URL(filePath: entry.name).pathExtension.uppercased()
                let label = e.isEmpty ? "FILE" : e
                extCounts[label, default: 0] += 1
            }
            let summary = extCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                .prefix(4)
                .map { (ext: $0.key, count: $0.value) }
            return StudioStructuredFilePreview(
                subtitle: countLabel,
                detail: itemNames.joined(separator: ", ") + overflow,
                zipEntries: mappedEntries,
                zipExtensionSummary: summary
            )
        }

        let headSliceLimit = (ext == "html" || ext == "htm") ? 2_500_000 : 16_384
        let fullDecoded = StudioAdvancedEngines.decodeTextData(Data(data.prefix(headSliceLimit)))
        guard !fullDecoded.isEmpty else { return StudioStructuredFilePreview() }
        let text = (ext == "html" || ext == "htm") ? String(fullDecoded.prefix(16_384)) : fullDecoded
        let trimmedFullText = fullDecoded.trimmingCharacters(in: .whitespacesAndNewlines)

        switch ext {
        case "html", "htm":
            var pageTitle: String?
            if let openRange = text.range(of: "<title>", options: .caseInsensitive),
               let closeRange = text.range(of: "</title>", options: .caseInsensitive, range: openRange.upperBound..<text.endIndex) {
                let rawTitle = String(text[openRange.upperBound..<closeRange.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawTitle.isEmpty { pageTitle = rawTitle }
            }
            var themeHex: String?
            if let rx = try? NSRegularExpression(pattern: #"<meta[^>]*name=[\"']theme-color[\"'][^>]*content=[\"'](#[0-9A-Fa-f]{6})[\"']"#, options: .caseInsensitive),
               let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
               let r = Range(m.range(at: 1), in: text) {
                themeHex = String(text[r])
            } else if let rx = try? NSRegularExpression(pattern: #"--accent\s*:\s*(#[0-9A-Fa-f]{6})"#, options: .caseInsensitive),
                      let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
                      let r = Range(m.range(at: 1), in: text) {
                themeHex = String(text[r])
            }
            var secondaryHex: String?
            if let rx = try? NSRegularExpression(pattern: #"--secondary\s*:\s*(#[0-9A-Fa-f]{6})"#, options: .caseInsensitive),
               let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
               let r = Range(m.range(at: 1), in: text) {
                secondaryHex = String(text[r])
            }
            // Extract visible plain text snippet by stripping tags for a clean browser card preview
            let stripped = text
                .replacingOccurrences(of: #"<(script|style)[^>]*>[\s\S]*?</\1>"#, with: " ", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let descSnippet = stripped.count > 160 ? String(stripped.prefix(160)) + "…" : (stripped.isEmpty ? nil : stripped)
            return StudioStructuredFilePreview(
                title: pageTitle,
                subtitle: String(localized: "HTML Document"),
                detail: descSnippet,
                fullTextPreview: trimmedFullText,
                themeColorHex: themeHex,
                secondaryThemeColorHex: secondaryHex
            )

        case "ics":
            var summary: String?
            var location: String?
            var monthTag: String?
            var dayTag: String?
            var dateDisplay: String?
            var startDateObj: Date?
            var endDateObj: Date?
            func parseICSDate(_ rawVal: String) -> Date? {
                let digits = rawVal.filter(\.isNumber)
                guard digits.count >= 8 else { return nil }
                var comps = DateComponents()
                comps.year = Int(digits.prefix(4))
                comps.month = Int(digits.dropFirst(4).prefix(2))
                comps.day = Int(digits.dropFirst(6).prefix(2))
                if digits.count >= 12 {
                    comps.hour = Int(digits.dropFirst(8).prefix(2))
                    comps.minute = Int(digits.dropFirst(10).prefix(2))
                }
                return Calendar.current.date(from: comps)
            }
            for rawLine in text.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("SUMMARY:") {
                    summary = String(line.dropFirst(8)).replacingOccurrences(of: "\\,", with: ",")
                } else if line.hasPrefix("LOCATION:") {
                    location = String(line.dropFirst(9)).replacingOccurrences(of: "\\,", with: ",")
                } else if line.hasPrefix("DTSTART"), let colon = line.firstIndex(of: ":") {
                    let val = String(line[line.index(after: colon)...])
                    startDateObj = parseICSDate(val)
                    let digits = val.filter(\.isNumber)
                    if digits.count >= 8 {
                        let y = String(digits.prefix(4))
                        let m = Int(digits.dropFirst(4).prefix(2)) ?? 1
                        let d = String(digits.dropFirst(6).prefix(2))
                        let months = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
                        monthTag = months[max(0, min(m - 1, 11))]
                        dayTag = d.hasPrefix("0") ? String(d.dropFirst()) : d
                        if digits.count >= 12 {
                            let hh = String(digits.dropFirst(8).prefix(2))
                            let mm = String(digits.dropFirst(10).prefix(2))
                            dateDisplay = "\(y).\(String(format: "%02d", m)).\(d) · \(hh):\(mm)"
                        } else {
                            dateDisplay = "\(y).\(String(format: "%02d", m)).\(d)"
                        }
                    }
                } else if line.hasPrefix("DTEND"), let colon = line.firstIndex(of: ":") {
                    let val = String(line[line.index(after: colon)...])
                    endDateObj = parseICSDate(val)
                }
            }
            var durationBadge: String?
            if let s = startDateObj, let e = endDateObj, e > s {
                let mins = Int((e.timeIntervalSince(s) / 60.0).rounded())
                if mins >= 60 {
                    let h = mins / 60
                    let rem = mins % 60
                    durationBadge = rem > 0 ? "\(h)h \(rem)m" : "\(h)h"
                } else if mins > 0 {
                    durationBadge = "\(mins)m"
                }
            }
            var countdownBadge: String?
            if let s = startDateObj {
                let cal = Calendar.current
                let dayDiff = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: s)).day ?? 0
                if dayDiff == 0 {
                    countdownBadge = String(localized: "Today")
                } else if dayDiff == 1 {
                    countdownBadge = String(localized: "Tomorrow")
                } else if dayDiff > 1 && dayDiff <= 60 {
                    countdownBadge = String(localized: "In \(dayDiff) days")
                }
            }
            return StudioStructuredFilePreview(
                title: summary,
                subtitle: dateDisplay,
                detail: location,
                monthTag: monthTag,
                dayTag: dayTag,
                eventDurationBadge: durationBadge,
                eventCountdownBadge: countdownBadge
            )

        case "vcf":
            var fullName: String?
            var org: String?
            var email: String?
            var tel: String?
            var website: String?
            for rawLine in text.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.hasPrefix("FN:") {
                    fullName = String(line.dropFirst(3))
                } else if line.hasPrefix("ORG:") {
                    org = String(line.dropFirst(4)).replacingOccurrences(of: ";", with: " ").trimmingCharacters(in: .whitespaces)
                } else if line.uppercased().hasPrefix("EMAIL"), let colon = line.firstIndex(of: ":") {
                    email = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if line.uppercased().hasPrefix("TEL"), let colon = line.firstIndex(of: ":") {
                    tel = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                } else if line.uppercased().hasPrefix("URL"), let colon = line.firstIndex(of: ":") {
                    website = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            let initials: String? = fullName.map { name in
                let parts = name.split(separator: " ")
                if parts.count >= 2 {
                    return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
                }
                return String(name.prefix(2)).uppercased()
            }
            let contactDetail = [email, tel, website].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return StudioStructuredFilePreview(
                title: fullName,
                subtitle: org,
                detail: contactDetail.isEmpty ? nil : contactDetail,
                initials: initials,
                contactEmail: email,
                contactPhone: tel,
                contactWebsite: website
            )

        case "csv", "tsv":
            let sep: Character = ext == "tsv" ? "\t" : ","
            let nonEmpty = text.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let parsedRows: [[String]] = nonEmpty.prefix(9).map { line in
                line.split(separator: sep, omittingEmptySubsequences: false)
                    .prefix(6)
                    .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: " \"")) }
            }
            let headers = parsedRows.first ?? []
            let rows = Array(parsedRows.dropFirst())
            let colCount = nonEmpty.first?.split(separator: sep, omittingEmptySubsequences: false).count ?? headers.count
            let rowCount = max(0, nonEmpty.count - 1)
            let previewLines = nonEmpty.prefix(6).joined(separator: "\n")
            return StudioStructuredFilePreview(
                snippet: previewLines.isEmpty ? nil : previewLines,
                fullTextPreview: trimmedFullText.isEmpty ? nil : trimmedFullText,
                lineCount: nonEmpty.count,
                badgeDetail: colCount > 0 ? "\(rowCount) rows · \(colCount) cols" : nil,
                tableHeaders: headers,
                tableRows: rows
            )

        case "json":
            let lines = text.components(separatedBy: .newlines)
            let previewLines = lines.prefix(6).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            var jsonBadge: String?
            if let obj = try? JSONSerialization.jsonObject(with: data) {
                if let dict = obj as? [String: Any] {
                    jsonBadge = "Object · \(dict.count) keys"
                } else if let arr = obj as? [Any] {
                    jsonBadge = "Array · \(arr.count) items"
                }
            }
            let parsedNodes = StudioJSONNode.parse(data: data, maxTotalNodes: 120)
            return StudioStructuredFilePreview(
                snippet: previewLines.isEmpty ? nil : previewLines,
                fullTextPreview: trimmedFullText.isEmpty ? nil : trimmedFullText,
                lineCount: lines.count,
                badgeDetail: jsonBadge,
                jsonNodes: parsedNodes
            )

        case "srt", "vtt":
            let lines = text.components(separatedBy: .newlines)
            var cues: [(timecode: String, text: String, secondaryLine: String?)] = []
            var totalCueCount = 0
            var idx = 0
            while idx < lines.count {
                let line = lines[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                if line.contains("-->") {
                    totalCueCount += 1
                    let parts = line.components(separatedBy: "-->")
                    let startRaw = (parts.first ?? "").trimmingCharacters(in: .whitespaces)
                    let compactTime = startRaw
                        .replacingOccurrences(of: ",", with: ".")
                        .split(separator: ".").first.map(String.init) ?? startRaw
                    var bodyLines: [String] = []
                    var next = idx + 1
                    while next < lines.count {
                        let body = lines[next].trimmingCharacters(in: .whitespacesAndNewlines)
                        if body.isEmpty || body.contains("-->") { break }
                        bodyLines.append(body)
                        next += 1
                    }
                    if cues.count < 150, !bodyLines.isEmpty {
                        if bodyLines.count >= 2 {
                            cues.append((
                                timecode: compactTime,
                                text: bodyLines[0],
                                secondaryLine: bodyLines.dropFirst().joined(separator: " ")
                            ))
                        } else {
                            cues.append((timecode: compactTime, text: bodyLines[0], secondaryLine: nil))
                        }
                    }
                    idx = next
                } else {
                    idx += 1
                }
            }
            let previewLines = lines.prefix(6).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return StudioStructuredFilePreview(
                snippet: previewLines.isEmpty ? nil : previewLines,
                fullTextPreview: trimmedFullText.isEmpty ? nil : trimmedFullText,
                lineCount: lines.count,
                badgeDetail: totalCueCount > 0 ? "\(totalCueCount) cues" : nil,
                subtitleCues: cues
            )

        case "txt", "md", "markdown", "xml", "rtf",
             "swift", "py", "js", "jsx", "ts", "tsx", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "css", "sql", "sh", "yaml", "yml", "toml":
            let lines = text.components(separatedBy: .newlines)
            let isSourceCode = !["txt", "md", "markdown", "rtf"].contains(ext)
            let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
            let readMins = max(1, Int(ceil(Double(words) / 200.0)))
            let previewLines = lines.prefix(6).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return StudioStructuredFilePreview(
                snippet: previewLines.isEmpty ? nil : previewLines,
                fullTextPreview: trimmedFullText.isEmpty ? nil : trimmedFullText,
                lineCount: lines.count,
                wordCount: words,
                badgeDetail: isSourceCode ? "\(lines.count) lines" : (words > 0 ? "\(words) words · \(readMins) min" : nil)
            )

        default:
            return StudioStructuredFilePreview()
        }
    }
}

/// Tactile interactive Before / After image comparison canvas with Liquid Glass divider handle.
private struct StudioBeforeAfterImageStage: View {
    let beforeImage: CGImage
    let afterImage: CGImage
    let displayScale: CGFloat
    let hasAlphaPotential: Bool
    var accentColor: Color = .accentColor
    @Binding var splitFraction: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDragging = false

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let height = max(geo.size.height, 1)
            let clamped = min(max(splitFraction, 0.06), 0.94)
            let dividerX = width * clamped

            ZStack {
                if hasAlphaPotential {
                    StudioTransparencyCheckerboard(squareSize: 10)
                } else {
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.035)
                }

                // After (processed output) on full canvas
                Image(decorative: afterImage, scale: displayScale)
                    .resizable()
                    .scaledToFit()
                    .padding(hasAlphaPotential ? 10 : 0)
                    .frame(width: width, height: height)

                // Before (original input) clipped to the left of the divider
                ZStack {
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.035)
                    Image(decorative: beforeImage, scale: displayScale)
                        .resizable()
                        .scaledToFit()
                        .padding(hasAlphaPotential ? 10 : 0)
                }
                .frame(width: width, height: height)
                .mask(alignment: .leading) {
                    Rectangle()
                        .frame(width: dividerX, height: height)
                }

                // Crisp vertical hairline + tactile drag handle
                Rectangle()
                    .fill(.white.opacity(0.92))
                    .frame(width: 2, height: height)
                    .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 0)
                    .position(x: dividerX, y: height / 2)

                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isDragging ? accentColor : .primary)
                    .frame(width: 32, height: 32)
                    .glassEffect(.regular.interactive(), in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(accentColor.opacity(isDragging ? 0.65 : 0.18), lineWidth: isDragging ? 1.4 : 0.75)
                    }
                    .scaleEffect(isDragging ? 1.14 : 1.0)
                    .shadow(color: (isDragging ? accentColor : .black).opacity(isDragging ? 0.42 : 0.24), radius: isDragging ? 11 : 6, y: 2)
                    .position(x: dividerX, y: height / 2)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72), value: isDragging)

                if isDragging {
                    Text("\(Int((clamped * 100).rounded()))%")
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .glassEffect(.regular, in: Capsule())
                        .position(x: min(max(dividerX, 34), width - 34), y: max(22, height / 2 - 32))
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .overlay(alignment: .topLeading) {
                Text("Before")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: Capsule())
                    .padding(10)
                    .opacity(clamped > 0.16 ? 1 : 0)
            }
            .overlay(alignment: .bottomTrailing) {
                Text("After")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .glassEffect(.regular, in: Capsule())
                    .padding(10)
                    .opacity(clamped < 0.84 ? 1 : 0)
            }
            .contentShape(Rectangle())
            #if os(iOS)
            .sensoryFeedback(.impact(weight: .light), trigger: abs(splitFraction - 0.5) < 0.015)
            #endif
            .onTapGesture(count: 2) {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                    splitFraction = 0.5
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if !isDragging { isDragging = true }
                        let raw = min(max(value.location.x / width, 0.06), 0.94)
                        // Subtle magnetic center detent at 50% for crisp symmetry
                        splitFraction = abs(raw - 0.5) < 0.018 ? 0.5 : raw
                    }
                    .onEnded { _ in
                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.76)) {
                            isDragging = false
                        }
                    }
            )
        }
    }
}

/// Format-adaptive single-output hero showcase with refined visual hierarchy, tactile inline media
/// previews (AVKit inline video, interactive Before/After image slider, PCM waveform audio),
/// and a clean 1-Primary + 1-Secondary + Share + More action bar tailored to each format.
private struct StudioSingleOutputHeroCard: View {
    let file: StudioOutputFile
    let originalInputImageURL: URL?
    var companionAudioURL: URL? = nil
    var companionAudioURLs: [URL] = []
    var companionVideoURL: URL? = nil
    var companionTextOutput: String? = nil
    let isCompact: Bool
    let inputTotalBytes: Int64?
    let sizeSavingsPercent: Int?
    let copiedFeedback: Bool
    let savedToPhotosFeedback: Bool
    let isSpeakingText: Bool
    let onPreview: () -> Void
    let onExport: () -> Void
    var onExportGeneratedFile: ((URL, String) -> Void)? = nil
    let onSaveToPhotos: () -> Void
    let onCopyImage: () -> Void
    let onCopyCGImage: (CGImage) -> Void
    let onCopyFileText: () -> Void
    let onCopyRawText: (String) -> Void
    let onToggleSpeakText: (String) -> Void
    let onTranslateText: (String) -> Void
    let onOpenWithSystemApp: () -> Void
    let onContinueInStudio: () -> Void
    let onRunFollowUp: (String) -> Void
    var onChameleonAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var metadata: FileRowMetadataLoader.SourceMetadata?
    @State private var heroThumbnail: CGImage?
    @State private var originalImageThumbnail: CGImage?
    @State private var imageFrameCount: Int = 1
    @State private var dynamicHEICInfo: StudioParsedDynamicHEICInfo?
    @State private var imageOpticalInfo: StudioImageOpticalInfo?
    @State private var showImageHistogram = false
    @State private var showAudioSpectrogram = false
    @State private var animatedImageController = StudioAnimatedImageController()
    @State private var imageHasAlpha: Bool = false
    @State private var alphaBackdropMode: Int = 0 // 0: checkerboard, 1: light, 2: dark
    @State private var imageZoomLevel: CGFloat = 1.0 // 1.0 -> 2.0 -> 3.0 (plus continuous pinch)
    @State private var liveMagnification: CGFloat = 1.0
    @State private var imagePanOffset: CGSize = .zero
    @State private var imageDragStartOffset: CGSize = .zero
    @State private var imageDominantSwatches: [(hex: String, color: Color)] = []
    @State private var copiedSwatchHex: String?
    @State private var isComparingBeforeAfter = false
    @State private var isPeekingOriginal = false
    @State private var compareSplitFraction: CGFloat = 0.5
    @State private var inlineVideoPlayer: AVPlayer?
    @State private var isPlayingVideoInline = false
    @State private var isInlineVideoMuted = false
    @State private var isInlineVideoLooping = false
    @State private var inlineVideoRate: Float = 1.0
    @State private var capturedFrameFeedback = false
    @State private var videoFilmstrip: [StudioVideoFilmstripFrame] = []
    @State private var scrubbedFilmstripIndex: Int? = nil
    @State private var pdfPageCount: Int?
    @State private var pdfPageIndex: Int = 0
    @State private var pdfRenderedPage: CGImage?
    @State private var pdfIsLandscape: Bool = false
    @State private var pdfHasSelectableText = false
    @State private var isShowingPDFSearch = false
    @State private var isShowingPDFGrid = false
    @State private var pdfSearchQuery = ""
    @State private var pdfMatchedPageIndices: [Int] = []
    @State private var copiedPDFPageFeedback = false
    @State private var isTextFileExpanded = false
    @State private var prefersRenderedMarkdown = true
    @State private var prefersCSVChart = false
    @State private var prefersJSONTree = true
    @State private var prefersWebPreview = true
    @State private var isWebPreviewExpanded = false
    @State private var isMobileViewportPreview = false
    @State private var copiedCalendarDetails = false
    @State private var subtitleSearchQuery = ""
    @State private var copiedCueIndex: Int? = nil
    @State private var csvSortColumnIndex: Int?
    @State private var csvSortAscending: Bool = true
    @State private var copiedContactField: String?
    @State private var isZIPContentsExpanded = false
    @State private var zipSearchQuery = ""
    @State private var structuredPreview = StudioStructuredFilePreview()
    @State private var isPreviewHovered = false
    @State private var imageHoverUnit: UnitPoint? = nil
    @State private var liveChameleonPrimary: Color? = nil
    @State private var liveChameleonSecondary: Color? = nil
    @Namespace private var stageModeNamespace
    @State private var audioController = StudioInlineAudioPlayerController()

    private var isImageZoomed: Bool { imageZoomLevel > 1.01 }

    private var category: StudioOutputFileCategory {
        StudioOutputFileCategory.classify(url: file.url)
    }

    private var activeAccentColor: Color {
        liveChameleonPrimary ?? category.accentColor
    }

    private var activeSecondaryAccentColor: Color {
        liveChameleonSecondary ?? category.secondaryAccentColor
    }

    private func applyChameleonAccent(_ primary: Color?, secondary: Color?) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.42)) {
            liveChameleonPrimary = primary
            liveChameleonSecondary = secondary
        }
        onChameleonAccentChanged?(primary, secondary)
    }

    /// Tactile Liquid Glass segmented switcher with spring `matchedGeometryEffect` morphing.
    private func liquidGlassModeToggle(
        id: String,
        isFirstSelected: Bool,
        firstTitle: String,
        firstSymbol: String,
        secondTitle: String,
        secondSymbol: String,
        onSelectFirst: @escaping (Bool) -> Void
    ) -> some View {
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 2) {
                Button {
                    guard !isFirstSelected else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                        onSelectFirst(true)
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: firstSymbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(firstTitle)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(isFirstSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background {
                        if isFirstSelected {
                            Capsule(style: .continuous)
                                .fill(activeAccentColor)
                                .matchedGeometryEffect(id: id, in: stageModeNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)

                Button {
                    guard isFirstSelected else { return }
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                        onSelectFirst(false)
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: secondSymbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(secondTitle)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(!isFirstSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background {
                        if !isFirstSelected {
                            Capsule(style: .continuous)
                                .fill(activeAccentColor)
                                .matchedGeometryEffect(id: id, in: stageModeNamespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(2)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: isFirstSelected)
        #endif
    }

    private var compactSizeSummary: String? {
        guard let bytes = file.sizeBytes else { return nil }
        if let inputBytes = inputTotalBytes, inputBytes > bytes {
            return "\(ByteCountFormatter.string(fromByteCount: inputBytes, countStyle: .file)) → \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            previewStage

            // Compact inline file identity row (hidden when already rendered inside PDF/Calendar/Contact/Audio stages)
            if showsStandaloneFileMeta {
                fileIdentityLine
            }

            actionBar
        }
        .draggable(file.url)
        .task(id: file.url) {
            stopInlineVideo()
            animatedImageController.stop()
            liveChameleonPrimary = nil
            liveChameleonSecondary = nil
            imageHoverUnit = nil
            isComparingBeforeAfter = false
            compareSplitFraction = 0.5
            originalImageThumbnail = nil
            imageFrameCount = 1
            dynamicHEICInfo = nil
            imageOpticalInfo = nil
            showImageHistogram = false
            imageHasAlpha = false
            alphaBackdropMode = 0
            imageZoomLevel = 1.0
            imagePanOffset = .zero
            imageDragStartOffset = .zero
            imageDominantSwatches = []
            copiedSwatchHex = nil
            isInlineVideoLooping = false
            videoFilmstrip = []
            scrubbedFilmstripIndex = nil
            pdfPageIndex = 0
            pdfRenderedPage = nil
            pdfIsLandscape = false
            pdfHasSelectableText = false
            isShowingPDFSearch = false
            isShowingPDFGrid = false
            pdfSearchQuery = ""
            pdfMatchedPageIndices = []
            copiedPDFPageFeedback = false
            isTextFileExpanded = false
            prefersCSVChart = false
            prefersJSONTree = true
            prefersWebPreview = true
            subtitleSearchQuery = ""
            copiedCueIndex = nil
            csvSortColumnIndex = nil
            csvSortAscending = true
            copiedContactField = nil
            isZIPContentsExpanded = false
            capturedFrameFeedback = false

            metadata = await FileRowMetadataLoader.loadSourceMetadata(for: file.url)
            let targetURL = file.url
            let cat = StudioOutputFileCategory.classify(url: targetURL)
            switch cat {
            case .audio:
                audioController.load(url: targetURL)
                let acousticProfile = await StudioQuantumAppleEngines.probeAudioMusicologyAndStemProfile(url: targetURL)
                let warmth = acousticProfile.spectralWarmth
                let p = warmth > 0.58
                    ? Color(red: 0.92, green: 0.38, blue: 0.36)
                    : (warmth < 0.40 ? Color(red: 0.18, green: 0.62, blue: 0.96) : Color(red: 0.90, green: 0.27, blue: 0.54))
                let s = warmth > 0.58
                    ? Color(red: 0.96, green: 0.56, blue: 0.22)
                    : (warmth < 0.40 ? Color(red: 0.52, green: 0.34, blue: 0.96) : Color.purple)
                applyChameleonAccent(p, secondary: s)
            case .pdf:
                let pdfMeta: (Int?, CGImage?, Bool, Bool) = await Task.detached(priority: .utility) {
                    guard let doc = PDFDocument(url: targetURL) else { return (nil, nil, false, false) }
                    let hasText = !(doc.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    let firstBounds = doc.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
                    let landscape = firstBounds.width > firstBounds.height * 1.08
                    let maxSide: CGFloat = landscape ? 520 : 320
                    return (doc.pageCount, Self.renderPDFPageImage(from: doc, index: 0, maxSide: maxSide), hasText, landscape)
                }.value
                pdfPageCount = pdfMeta.0
                pdfRenderedPage = pdfMeta.1
                pdfHasSelectableText = pdfMeta.2
                pdfIsLandscape = pdfMeta.3
                if pdfRenderedPage == nil {
                    await loadHeroThumbnail(targetSize: CGSize(width: 240, height: 320))
                }
                if let pageImg = pdfRenderedPage ?? heroThumbnail {
                    let swatches = await Task.detached(priority: .utility) {
                        Self.extractCompactSwatches(from: pageImg, limit: 6)
                    }.value
                    let vibrant = swatches.filter { s in
                        let maxC = max(s.r, max(s.g, s.b))
                        let minC = min(s.r, min(s.g, s.b))
                        return (maxC - minC) >= 0.14 && maxC >= 0.18 && minC <= 0.86
                    }
                    if let first = vibrant.first {
                        let primary = Color(red: first.r, green: first.g, blue: first.b)
                        let secondary = vibrant.dropFirst().first.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
                        applyChameleonAccent(primary, secondary: secondary)
                    }
                }
            case .image:
                let imgInfo: (Int, Bool) = await Task.detached(priority: .utility) {
                    guard let src = CGImageSourceCreateWithURL(targetURL as CFURL, nil) else { return (1, false) }
                    let count = max(1, CGImageSourceGetCount(src))
                    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
                    let alpha = (props?[kCGImagePropertyHasAlpha] as? Bool) == true
                    return (count, alpha)
                }.value
                imageFrameCount = imgInfo.0
                imageHasAlpha = imgInfo.1
                let lowerExt = targetURL.pathExtension.lowercased()
                if imgInfo.0 >= 2 && (lowerExt == "heic" || lowerExt == "heics" || lowerExt == "heif") {
                    let dyn = await Task.detached(priority: .userInitiated) {
                        StudioPrismAppleEngines.inspectDynamicHEIC(url: targetURL, maxPixelSize: 1280)
                    }.value
                    dynamicHEICInfo = dyn
                    if dyn == nil {
                        animatedImageController.load(url: targetURL, reduceMotion: reduceMotion)
                    }
                } else if imgInfo.0 > 1 {
                    animatedImageController.load(url: targetURL, reduceMotion: reduceMotion)
                }
                await loadHeroThumbnail(targetSize: CGSize(width: 640, height: 400))
                if let thumb = heroThumbnail {
                    let (swatches, optical) = await Task.detached(priority: .utility) {
                        (
                            Self.extractCompactSwatches(from: thumb, limit: 4),
                            StudioImageOpticalInfo.inspect(url: targetURL, cgImage: thumb)
                        )
                    }.value
                    imageOpticalInfo = optical
                    let mappedSwatches = swatches.map { (hex: $0.hex, color: Color(red: $0.r, green: $0.g, blue: $0.b)) }
                    imageDominantSwatches = mappedSwatches
                    if let primarySwatch = mappedSwatches.first?.color {
                        let secondarySwatch = mappedSwatches.dropFirst().first?.color
                        applyChameleonAccent(primarySwatch, secondary: secondarySwatch)
                    }
                }
                if let origURL = originalInputImageURL,
                   origURL.standardizedFileURL != targetURL.standardizedFileURL {
                    originalImageThumbnail = await loadThumbnailImage(for: origURL, targetSize: CGSize(width: 640, height: 400))
                }
            case .video:
                await loadHeroThumbnail(targetSize: CGSize(width: 640, height: 400))
                if let thumb = heroThumbnail {
                    let swatches = await Task.detached(priority: .utility) {
                        Self.extractCompactSwatches(from: thumb, limit: 5)
                    }.value
                    let vibrant = swatches.filter { s in
                        let maxC = max(s.r, max(s.g, s.b))
                        let minC = min(s.r, min(s.g, s.b))
                        return (maxC - minC) >= 0.10 && maxC >= 0.16
                    }
                    let picked = vibrant.isEmpty ? swatches : vibrant
                    if let first = picked.first {
                        let primary = Color(red: first.r, green: first.g, blue: first.b)
                        let secondary = picked.dropFirst().first.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
                        applyChameleonAccent(primary, secondary: secondary)
                    }
                }
                let strip = await StudioVideoFilmstripLoader.extractStrip(from: targetURL, count: 6)
                if file.url == targetURL {
                    videoFilmstrip = strip
                }
            case .calendar, .contact, .textData, .webpage, .archive:
                let parsed = await Task.detached(priority: .utility) {
                    StudioStructuredFilePreview.parse(url: targetURL)
                }.value
                structuredPreview = parsed
                if cat == .webpage, let hex = parsed.themeColorHex, let primaryColor = Self.colorFromHex(hex) {
                    let secondaryColor = parsed.secondaryThemeColorHex.flatMap { Self.colorFromHex($0) }
                    applyChameleonAccent(primaryColor, secondary: secondaryColor)
                }
            default:
                break
            }
        }
        .task(id: pdfPageIndex) {
            guard category == .pdf, pdfPageIndex > 0 || pdfRenderedPage == nil else { return }
            let targetURL = file.url
            let idx = pdfPageIndex
            let maxSide: CGFloat = pdfIsLandscape ? 520 : 320
            let rendered = await Task.detached(priority: .utility) {
                guard let doc = PDFDocument(url: targetURL) else { return nil as CGImage? }
                return Self.renderPDFPageImage(from: doc, index: idx, maxSide: maxSide)
            }.value
            if let rendered {
                pdfRenderedPage = rendered
            }
        }
        .onChange(of: pdfSearchQuery) { _, newQuery in
            guard category == .pdf else { return }
            let q = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard q.count >= 2 else {
                pdfMatchedPageIndices = []
                return
            }
            let targetURL = file.url
            Task.detached(priority: .userInitiated) {
                guard let doc = PDFDocument(url: targetURL) else { return }
                let selections = doc.findString(q, withOptions: [.caseInsensitive])
                var matched: [Int] = []
                var seen = Set<Int>()
                for sel in selections {
                    for page in sel.pages {
                        let pageIdx = doc.index(for: page)
                        if pageIdx >= 0, seen.insert(pageIdx).inserted {
                            matched.append(pageIdx)
                        }
                    }
                }
                matched.sort()
                await MainActor.run {
                    guard pdfSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
                    pdfMatchedPageIndices = matched
                    if let firstMatch = matched.first {
                        pdfPageIndex = firstMatch
                    }
                }
            }
        }
        .onDisappear {
            audioController.stop()
            animatedImageController.stop()
            stopInlineVideo()
        }
    }

    private func startInlineVideo() {
        startInlineVideo(at: nil)
    }

    private func startInlineVideo(at seekSeconds: Double?) {
        let player = AVPlayer(url: file.url)
        player.isMuted = isInlineVideoMuted
        if let seekSeconds, seekSeconds > 0.05 {
            let target = CMTime(seconds: seekSeconds, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
        inlineVideoPlayer = player
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.20)) {
            isPlayingVideoInline = true
        }
        player.playImmediately(atRate: inlineVideoRate)
    }

    private func cycleInlineVideoRate() {
        if inlineVideoRate == 1.0 {
            inlineVideoRate = 1.5
        } else if inlineVideoRate == 1.5 {
            inlineVideoRate = 2.0
        } else {
            inlineVideoRate = 1.0
        }
        if let player = inlineVideoPlayer, player.timeControlStatus == .playing {
            player.rate = inlineVideoRate
        }
    }

    private var inlineVideoRateLabel: String {
        if inlineVideoRate == 1.5 { return "1.5×" }
        if inlineVideoRate == 2.0 { return "2×" }
        return "1×"
    }

    private func stopInlineVideo() {
        inlineVideoPlayer?.pause()
        inlineVideoPlayer = nil
        isPlayingVideoInline = false
        isInlineVideoMuted = false
        inlineVideoRate = 1.0
    }

    private func captureCurrentVideoFrame(from player: AVPlayer) {
        let time = player.currentTime()
        let url = file.url
        Task {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            if let result = try? await generator.image(at: time) {
                onCopyCGImage(result.image)
                capturedFrameFeedback = true
                try? await Task.sleep(for: .seconds(1.3))
                capturedFrameFeedback = false
            }
        }
    }

    private var showsStandaloneFileMeta: Bool {
        switch category {
        case .pdf, .ebookEPUB, .font, .haptics, .database, .lyrics, .colorPalette, .calendar, .contact, .webpage, .archive, .generic:
            return false
        default:
            return true
        }
    }

    private var fileIdentityLine: some View {
        let metaParts: [String] = {
            var parts: [String] = []
            switch category {
            case .video:
                if let dims = metadata?.dimensionsText, !dims.isEmpty {
                    parts.append(dims)
                }
                if let codec = metadata?.videoCodec, !codec.isEmpty {
                    parts.append(codec.uppercased())
                }
                if let fps = metadata?.nominalFrameRate, fps > 0 {
                    parts.append("\(Int(fps.rounded()))fps")
                }
                if let dur = metadata?.durationText, !dur.isEmpty {
                    parts.append(dur)
                }
            case .image:
                if let dims = metadata?.dimensionsText, !dims.isEmpty {
                    parts.append(dims)
                }
                if imageFrameCount > 1 {
                    parts.append(String(localized: "\(imageFrameCount) frames"))
                }
            case .audio:
                if let spec = audioController.audioSpecBadge, !spec.isEmpty {
                    parts.append(spec)
                }
                if audioController.duration > 0 {
                    parts.append(StudioInlineAudioPlayerController.formatClock(audioController.duration))
                } else if let dur = metadata?.durationText, !dur.isEmpty {
                    parts.append(dur)
                }
            case .pdf:
                if let count = pdfPageCount, count > 0 {
                    parts.append(count == 1 ? String(localized: "1 page") : String(localized: "\(count) pages"))
                }
            case .archive:
                if let countLabel = structuredPreview.subtitle, !countLabel.isEmpty {
                    parts.append(countLabel)
                }
            case .textData, .subtitle:
                if let detail = structuredPreview.badgeDetail, !detail.isEmpty {
                    parts.append(detail)
                }
            default:
                if let dims = metadata?.dimensionsText, !dims.isEmpty {
                    parts.append(dims)
                }
            }
            if let sizeText = compactSizeSummary {
                parts.append(sizeText)
            }
            return parts
        }()
        let adaptiveTraitTag: String? = {
            switch category {
            case .video:
                if metadata?.videoIsHDR == true { return "HDR" }
                if metadata?.videoHasAlpha == true { return "Alpha" }
            case .image:
                if dynamicHEICInfo != nil { return "Dynamic" }
                if imageFrameCount > 1 { return "Animated" }
                if imageHasAlpha { return "Alpha" }
            case .audio(let isRingtone):
                if isRingtone { return "Ringtone" }
                let ext = file.fileExtension.lowercased()
                if ["flac", "wav", "aiff", "aif", "caf"].contains(ext) { return "Lossless" }
            case .pdf:
                if pdfHasSelectableText { return "Searchable" }
            case .model3D:
                return file.fileExtension.lowercased() == "usdz" ? "AR · 3D" : "3D"
            case .vectorSVG:
                return "Vector"
            case .colorLUT:
                return "3D LUT"
            case .encryptedVault:
                return "Encrypted"
            case .haptics:
                return "Haptics"
            case .subtitle:
                return "Subtitles"
            case .officeExcel, .officeWord, .presentation:
                return "Office"
            case .calendar:
                return "Event"
            case .contact:
                return "Contact"
            case .webpage:
                return "Interactive"
            case .archive:
                return "Archive"
            default:
                break
            }
            return nil
        }()

        return HStack(spacing: 8) {
            Text(file.filename)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                if let adaptiveTraitTag {
                    Text(adaptiveTraitTag)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(activeAccentColor)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .glassEffect(.regular.tint(activeAccentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Capsule())
                }
                if !metaParts.isEmpty {
                    Text(metaParts.joined(separator: " · "))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let saved = sizeSavingsPercent, saved > 0 {
                    Text("−\(saved)%")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .glassEffect(.regular.tint(Color.green.opacity(colorScheme == .dark ? 0.22 : 0.13)), in: Capsule())
                        .contentTransition(.numericText())
                }
            }
        }
    }

    private func loadHeroThumbnail(targetSize: CGSize) async {
        heroThumbnail = await loadThumbnailImage(for: file.url, targetSize: targetSize)
    }

    private func loadThumbnailImage(for url: URL, targetSize: CGSize) async -> CGImage? {
        let scale = max(displayScale, 2)
        if let cached = QuickLookThumbnailProviderService.shared.cachedThumbnail(
            for: url,
            size: targetSize,
            scale: scale
        ) {
            return cached
        }
        return await QuickLookThumbnailProviderService.shared.makeThumbnail(
            for: url,
            size: targetSize,
            scale: scale
        )
    }

    private nonisolated static func colorFromHex(_ hex: String) -> Color? {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let value = UInt64(clean, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    /// Ultra-fast 24x24 color-quantized palette sampler for interactive Liquid Glass color dots.
    private nonisolated static func extractCompactSwatches(
        from cgImage: CGImage,
        limit: Int = 4
    ) -> [(hex: String, r: Double, g: Double, b: Double)] {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var buckets: [Int: (count: Int, rSum: Int, gSum: Int, bSum: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = pixels[i + 3]
            guard a >= 180 else { continue }
            let r = Int(pixels[i])
            let g = Int(pixels[i + 1])
            let b = Int(pixels[i + 2])
            let key = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
            var entry = buckets[key] ?? (0, 0, 0, 0)
            entry.count += 1
            entry.rSum += r
            entry.gSum += g
            entry.bSum += b
            buckets[key] = entry
        }

        let sorted = buckets.values.sorted { $0.count > $1.count }
        var picked: [(hex: String, r: Double, g: Double, b: Double)] = []
        for entry in sorted {
            guard entry.count > 0 else { continue }
            let r = entry.rSum / entry.count
            let g = entry.gSum / entry.count
            let b = entry.bSum / entry.count
            // Keep swatches visually distinct from each other
            let tooClose = picked.contains { prev in
                let dr = prev.r * 255.0 - Double(r)
                let dg = prev.g * 255.0 - Double(g)
                let db = prev.b * 255.0 - Double(b)
                return (dr * dr + dg * dg + db * db) < 1_800
            }
            if tooClose { continue }
            let hex = String(format: "#%02X%02X%02X", r, g, b)
            picked.append((hex: hex, r: Double(r) / 255.0, g: Double(g) / 255.0, b: Double(b) / 255.0))
            if picked.count >= limit { break }
        }
        return picked
    }

    private var previewStage: AnyView {
        switch category {
        case .image(let hasAlphaPotential):
            if let dynInfo = dynamicHEICInfo {
                return AnyView(StudioInteractiveDynamicWallpaperStage(
                    info: dynInfo,
                    isCompact: isCompact,
                    accentColor: activeAccentColor,
                    onPreview: onPreview,
                    onAccentChanged: { primary, secondary in
                        applyChameleonAccent(primary, secondary: secondary)
                    }
                ))
            } else {
                return AnyView(imageHeroStage(hasAlphaPotential: hasAlphaPotential))
            }
        case .video:
            return AnyView(videoHeroStage)
        case .audio(let isRingtone):
            return AnyView(audioHeroStage(isRingtone: isRingtone))
        case .pdf:
            return AnyView(pdfHeroStage)
        case .model3D:
            return AnyView(StudioInteractive3DModelStage(
                url: file.url,
                fileExtension: file.fileExtension,
                isCompact: isCompact,
                onPreviewAR: onPreview,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .mapRoute:
            return AnyView(StudioInteractiveMapRouteStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onOpenExternal: onOpenWithSystemApp,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .vectorSVG:
            return AnyView(StudioInteractiveVectorSVGStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onPreview: onPreview,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .ebookEPUB:
            return AnyView(StudioInteractiveEPUBBookStage(
                url: file.url,
                filename: file.filename,
                sizeText: compactSizeSummary,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onOpenInBooks: onOpenWithSystemApp,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .colorLUT:
            return AnyView(StudioInteractiveColorLUTStage(
                url: file.url,
                sampleSourceImageURL: originalInputImageURL,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .midi:
            return AnyView(StudioInteractiveMIDIStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                secondaryAccentColor: activeSecondaryAccentColor,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .font:
            return AnyView(StudioInteractiveFontSpecimenStage(
                url: file.url,
                filename: file.filename,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .haptics:
            return AnyView(StudioInteractiveHapticsAHAPStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .database:
            return AnyView(StudioInteractiveSQLiteStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .lyrics:
            return AnyView(StudioInteractiveLyricSheetStage(
                url: file.url,
                companionAudioURL: companionAudioURL,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .colorPalette:
            return AnyView(StudioInteractiveColorPaletteStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .walletPass:
            return AnyView(StudioInteractiveWalletPassStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .sheetMusic:
            return AnyView(StudioInteractiveSheetMusicStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .flashcardDeck:
            return AnyView(StudioInteractiveFlashcardDeckStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .diffPatch:
            return AnyView(StudioInteractiveDiffStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .plistCatalog:
            return AnyView(StudioInteractivePlistCatalogStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .officeExcel, .officeWord:
            return AnyView(StudioInteractiveOfficeDocStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .encryptedVault:
            return AnyView(StudioInteractiveVaultStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .certificate:
            return AnyView(StudioInteractiveCertificateStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .notebook:
            return AnyView(StudioInteractiveNotebookStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .email:
            return AnyView(StudioInteractiveEmailStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .comicBook:
            return AnyView(StudioInteractiveComicBookStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .mermaidDiagram:
            return AnyView(StudioInteractiveMermaidStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .presentation:
            return AnyView(StudioInteractivePresentationStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .chordSheet:
            return AnyView(StudioInteractiveChordProStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .mindMap:
            return AnyView(StudioInteractiveMindMapStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .bibliography:
            return AnyView(StudioInteractiveBibliographyStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .networkTrace:
            return AnyView(StudioInteractiveHARTraceStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .iccProfile:
            return AnyView(StudioInteractiveICCProfileStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .latexDoc:
            return AnyView(StudioInteractiveLaTeXStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .rssFeed:
            return AnyView(StudioInteractiveRSSFeedStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .subtitle:
            return AnyView(StudioInteractiveSubtitleStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .excalidraw:
            return AnyView(StudioInteractiveExcalidrawStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .configSpec:
            return AnyView(StudioInteractiveConfigSpecStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .gcode:
            return AnyView(StudioInteractiveGCodeStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .designTokens:
            return AnyView(StudioInteractiveDesignTokensStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .lottie:
            return AnyView(StudioInteractiveLottieStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .materialX:
            return AnyView(StudioInteractiveMaterialXStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .cadDXF:
            return AnyView(StudioInteractiveCADBlueprintStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .graphql:
            return AnyView(StudioInteractiveGraphQLStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .metalShader:
            return AnyView(StudioInteractiveShaderStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .meshGradient:
            return AnyView(StudioInteractiveMeshGradientStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .httpRequest:
            return AnyView(StudioInteractiveHTTPRequestStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .regexLab:
            return AnyView(StudioInteractiveRegexLabStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .cronSchedule:
            return AnyView(StudioInteractiveCronScheduleStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .protobuf:
            return AnyView(StudioInteractiveProtobufStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .parallaxCard:
            return AnyView(StudioInteractiveParallaxStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .receiptLedger:
            return AnyView(StudioInteractiveReceiptLedgerStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .beatGrid:
            return AnyView(StudioInteractiveBeatGridStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .sqlSchema:
            return AnyView(StudioInteractiveSQLSchemaStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .contrastLab:
            return AnyView(StudioInteractiveContrastLabStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .soundscape:
            return AnyView(StudioInteractiveSoundscapeStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .appIconKit:
            return AnyView(StudioInteractiveAppIconKitStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .timeline:
            return AnyView(StudioInteractiveTimelineStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .clauseXRay:
            return AnyView(StudioInteractiveClauseXRayStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .kineticPoster:
            return AnyView(StudioInteractiveKineticPosterStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .photoCoach:
            return AnyView(StudioInteractivePhotoCoachStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .vocalIQ:
            return AnyView(StudioInteractiveVocalIQStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .styleLab:
            return AnyView(StudioInteractiveStyleLabStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .decisionMatrix:
            return AnyView(StudioInteractiveDecisionMatrixStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .actionHub:
            return AnyView(StudioInteractiveActionHubStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .bestShot:
            return AnyView(StudioInteractiveBestShotStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .soundRadar:
            return AnyView(StudioInteractiveSoundRadarStage(
                url: file.url,
                companionAudioURL: companionAudioURL,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .privacyShield:
            return AnyView(StudioInteractivePrivacyShieldStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onRunFollowUp: onRunFollowUp,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .paceDirector:
            return AnyView(StudioInteractivePaceDirectorStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .semanticAtlas:
            return AnyView(StudioInteractiveSemanticAtlasStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .codeForge:
            return AnyView(StudioInteractiveCodeForgeStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .dataScope:
            return AnyView(StudioInteractiveDataScopeStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .faceCast:
            return AnyView(StudioInteractiveFaceCastStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onRunFollowUp: onRunFollowUp,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .videoHighlights:
            return AnyView(StudioInteractiveHighlightsStage(
                url: file.url,
                companionVideoURL: companionVideoURL,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onRunFollowUp: onRunFollowUp,
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .audioID:
            return AnyView(StudioInteractiveAudioIDStage(
                url: file.url,
                companionAudioURLs: companionAudioURLs,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .tableForge:
            return AnyView(StudioInteractiveTableForgeStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .speechDiarize:
            return AnyView(StudioInteractiveDiarizeStage(
                url: file.url,
                companionAudioURL: companionAudioURLs.first ?? companionVideoURL,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .relightStudio:
            return AnyView(StudioInteractiveRelightStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .exifLab:
            return AnyView(StudioInteractiveExifLabStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onCopyText: onCopyRawText,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .spatialStage:
            return AnyView(StudioInteractiveSpatialStage(
                url: file.url,
                isCompact: isCompact,
                accentColor: activeAccentColor,
                onExportGeneratedFile: { outURL, displayName in
                    onExportGeneratedFile?(outURL, displayName)
                },
                onAccentChanged: { primary, secondary in
                    applyChameleonAccent(primary, secondary: secondary)
                }
            ))
        case .mathLab:
            return AnyView(StudioChameleonMathLabStage(
                url: file.url,
                accentColor: activeAccentColor,
                secondaryColor: category.secondaryAccentColor
            ))
        case .smartChapters:
            return AnyView(StudioChameleonSmartChaptersStage(
                url: file.url,
                companionAudioURL: companionAudioURLs.first ?? companionAudioURL ?? companionVideoURL,
                accentColor: activeAccentColor,
                secondaryColor: category.secondaryAccentColor
            ))
        case .harmonyLab:
            return AnyView(StudioChameleonHarmonyLabStage(
                url: file.url,
                accentColor: activeAccentColor,
                secondaryColor: category.secondaryAccentColor
            ))
        case .fileXRay:
            return AnyView(StudioChameleonFileXRayStage(
                url: file.url,
                accentColor: activeAccentColor,
                secondaryColor: category.secondaryAccentColor,
                onRunFollowUpPrompt: onRunFollowUp
            ))
        case .calendar:
            return AnyView(calendarHeroStage)
        case .contact:
            return AnyView(contactHeroStage)
        case .textData:
            return AnyView(textDataHeroStage)
        case .webpage:
            return AnyView(webpageHeroStage)
        case .archive, .generic:
            return AnyView(compactDocumentHeroStage)
        }
    }

    // MARK: Image Gallery Showcase (Interactive Zoom/Pan + Before/After + Dominant Color Dots)

    private func imageHeroStage(hasAlphaPotential: Bool) -> some View {
        let canCompare = originalImageThumbnail != nil && heroThumbnail != nil
        let showsAlphaBackdrop = hasAlphaPotential && imageHasAlpha

        return ZStack {
            if isComparingBeforeAfter, let beforeImg = originalImageThumbnail, let afterImg = heroThumbnail {
                StudioBeforeAfterImageStage(
                    beforeImage: beforeImg,
                    afterImage: afterImg,
                    displayScale: displayScale,
                    hasAlphaPotential: showsAlphaBackdrop,
                    accentColor: activeAccentColor,
                    splitFraction: $compareSplitFraction
                )
            } else {
                Button(action: onPreview) {
                    ZStack {
                        if showsAlphaBackdrop {
                            if alphaBackdropMode == 1 {
                                Color.white
                            } else if alphaBackdropMode == 2 {
                                Color(white: 0.11)
                            } else {
                                StudioTransparencyCheckerboard(squareSize: 10)
                            }
                        } else {
                            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.035)
                        }

                        if let liveAnimatedFrame = animatedImageController.currentFrameImage, imageFrameCount > 1 {
                            Image(decorative: liveAnimatedFrame, scale: displayScale)
                                .resizable()
                                .scaledToFit()
                                .scaleEffect(imageZoomLevel)
                                .offset(isImageZoomed ? imagePanOffset : .zero)
                                .padding(showsAlphaBackdrop ? 10 : 0)
                                .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: imageZoomLevel)
                        } else if let displayCG = (isPeekingOriginal ? originalImageThumbnail : heroThumbnail) ?? heroThumbnail {
                            Image(decorative: displayCG, scale: displayScale)
                                .resizable()
                                .scaledToFit()
                                .scaleEffect(min(max(imageZoomLevel * liveMagnification * (isPeekingOriginal ? 0.985 : 1.0), 0.92), 4.2))
                                .offset(isImageZoomed ? imagePanOffset : .zero)
                                .padding(showsAlphaBackdrop && !isPeekingOriginal ? 10 : 0)
                                .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.76), value: isPeekingOriginal)
                                .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: imageZoomLevel)
                        } else {
                            Image(systemName: category.symbolName)
                                .font(.system(size: 34, weight: .medium))
                                .foregroundStyle(category.accentColor.opacity(0.75))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .buttonStyle(.plain)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            liveMagnification = value.magnification
                        }
                        .onEnded { value in
                            let target = min(max(imageZoomLevel * value.magnification, 1.0), 4.0)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                imageZoomLevel = target < 1.08 ? 1.0 : target
                                liveMagnification = 1.0
                                if imageZoomLevel <= 1.01 {
                                    imagePanOffset = .zero
                                    imageDragStartOffset = .zero
                                }
                            }
                        }
                )
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                            if imageZoomLevel < 1.5 {
                                imageZoomLevel = 2.0
                            } else if imageZoomLevel < 2.5 {
                                imageZoomLevel = 3.0
                            } else {
                                imageZoomLevel = 1.0
                                imagePanOffset = .zero
                                imageDragStartOffset = .zero
                            }
                        }
                    }
                )
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            guard isImageZoomed else { return }
                            let maxShift: CGFloat = imageZoomLevel > 2.5 ? 210 : 140
                            imagePanOffset = CGSize(
                                width: min(max(imageDragStartOffset.width + value.translation.width, -maxShift), maxShift),
                                height: min(max(imageDragStartOffset.height + value.translation.height, -maxShift), maxShift)
                            )
                        }
                        .onEnded { _ in
                            guard isImageZoomed else { return }
                            imageDragStartOffset = imagePanOffset
                        }
                )
                .help(isImageZoomed ? "Drag to pan · pinch or double-click to zoom" : "Quick Look preview (pinch or double-click to zoom)")
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: isCompact ? 204 : 244)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .topLeading) {
            if !isComparingBeforeAfter && isPeekingOriginal {
                Text("Original")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .glassEffect(.regular.tint(activeAccentColor.opacity(0.22)), in: Capsule())
                    .padding(10)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
            } else if !isComparingBeforeAfter && isImageZoomed {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                        imageZoomLevel = 1.0
                        liveMagnification = 1.0
                        imagePanOffset = .zero
                        imageDragStartOffset = .zero
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(String(format: "%.1f×", imageZoomLevel))
                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        Text("Reset")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())
                .padding(10)
                .transition(.opacity.combined(with: .scale(scale: 0.90)))
            }
        }
        .overlay(alignment: .bottomLeading) {
            if !isComparingBeforeAfter {
                if imageFrameCount > 1 && animatedImageController.frames.count > 1 {
                    StudioAnimatedImageOverlayControls(
                        controller: animatedImageController,
                        accentColor: activeAccentColor,
                        onCopyFrame: onCopyCGImage
                    )
                    .padding(10)
                } else {
                    let badgeText: String = {
                        var parts: [String] = [file.fileExtension.uppercased()]
                        if let dims = metadata?.dimensionsText, !dims.isEmpty {
                            parts.append(dims)
                        }
                        if imageFrameCount > 1 {
                            parts.append("\(imageFrameCount) frames")
                        } else if imageHasAlpha && hasAlphaPotential {
                            parts.append("Transparent")
                        }
                        if let opt = imageOpticalInfo {
                            if opt.isCameraRAW { parts.append("RAW") }
                            else if opt.hasHDRGainMap { parts.append("HDR") }
                        }
                        if isImageZoomed {
                            parts.append("\(Int(imageZoomLevel.rounded()))×")
                        }
                        return parts.joined(separator: " · ")
                    }()
                    VStack(alignment: .leading, spacing: 6) {
                        if showImageHistogram, let opt = imageOpticalInfo, !opt.redBins.isEmpty {
                            StudioImageRGBHistogramStrip(info: opt)
                                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottomLeading)))
                        }
                        Text(badgeText)
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .glassEffect(.regular, in: Capsule())
                    }
                    .padding(10)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isComparingBeforeAfter && !imageDominantSwatches.isEmpty {
                HStack(spacing: 5) {
                    if let copiedHex = copiedSwatchHex {
                        Text(copiedHex)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                    ForEach(imageDominantSwatches, id: \.hex) { swatch in
                        Button {
                            onCopyRawText(swatch.hex)
                            let alt = imageDominantSwatches.first(where: { $0.hex != swatch.hex })?.color
                            applyChameleonAccent(swatch.color, secondary: alt)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.8)) {
                                copiedSwatchHex = swatch.hex
                            }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.5))
                                if copiedSwatchHex == swatch.hex {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                        copiedSwatchHex = nil
                                    }
                                }
                            }
                        } label: {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 12, height: 12)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.65), lineWidth: 1)
                                }
                                .scaleEffect(copiedSwatchHex == swatch.hex ? 1.2 : 1.0)
                        }
                        .buttonStyle(.plain)
                        .help("Copy \(swatch.hex)")
                        .accessibilityLabel(Text("Copy color \(swatch.hex)"))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .glassEffect(.regular.interactive(), in: Capsule())
                .padding(10)
            }
        }
        .overlay(alignment: .topTrailing) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if !isComparingBeforeAfter, let opt = imageOpticalInfo, !opt.redBins.isEmpty {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                showImageHistogram.toggle()
                            }
                        } label: {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(showImageHistogram ? Color.white : Color.primary)
                                .frame(width: 28, height: 28)
                                .background {
                                    if showImageHistogram {
                                        Circle().fill(activeAccentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Toggle RGB histogram"))
                        .accessibilityLabel(Text("Toggle RGB histogram"))
                    }
                    if !isComparingBeforeAfter && heroThumbnail != nil {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                                if imageZoomLevel < 1.5 {
                                    imageZoomLevel = 2.0
                                } else if imageZoomLevel < 2.5 {
                                    imageZoomLevel = 3.0
                                } else {
                                    imageZoomLevel = 1.0
                                    imagePanOffset = .zero
                                    imageDragStartOffset = .zero
                                }
                            }
                        } label: {
                            Image(systemName: imageZoomLevel >= 2.5 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isImageZoomed ? Color.white : Color.primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 28, height: 28)
                                .background {
                                    if isImageZoomed {
                                        Circle().fill(activeAccentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(imageZoomLevel >= 2.5 ? "Reset zoom" : "Zoom in to inspect detail")
                    }
                    if !isComparingBeforeAfter && imageHasAlpha && hasAlphaPotential {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                alphaBackdropMode = (alphaBackdropMode + 1) % 3
                            }
                        } label: {
                            Image(systemName: alphaBackdropMode == 0 ? "checkerboard.rectangle" : (alphaBackdropMode == 1 ? "sun.max.fill" : "moon.fill"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Toggle preview backdrop (Checkerboard / Light / Dark)")
                    }
                    if canCompare {
                        if !isComparingBeforeAfter {
                            Image(systemName: "eye.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isPeekingOriginal ? Color.white : Color.primary)
                                .frame(width: 28, height: 28)
                                .background {
                                    if isPeekingOriginal {
                                        Circle().fill(activeAccentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Circle())
                                .scaleEffect(isPeekingOriginal ? 0.92 : 1.0)
                                .contentShape(Circle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { _ in
                                            if !isPeekingOriginal {
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.72)) {
                                                    isPeekingOriginal = true
                                                }
                                            }
                                        }
                                        .onEnded { _ in
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.76)) {
                                                isPeekingOriginal = false
                                            }
                                        }
                                )
                                .help("Hold to peek original")
                                .accessibilityLabel(Text("Hold to peek original"))
                        }

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                isComparingBeforeAfter.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "slider.horizontal.below.rectangle")
                                    .font(.system(size: 10, weight: .semibold))
                                Text(isComparingBeforeAfter ? "Done" : "Compare")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(isComparingBeforeAfter ? Color.white : Color.primary)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background {
                                if isComparingBeforeAfter {
                                    Capsule().fill(activeAccentColor)
                                }
                            }
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Compare before and after")
                    }

                    Button(action: onPreview) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Quick Look preview")
                }
            }
            .padding(10)
        }
        .overlay {
            if let unit = imageHoverUnit, !isComparingBeforeAfter, !isImageZoomed, !reduceMotion {
                RadialGradient(
                    colors: [
                        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.24),
                        activeAccentColor.opacity(colorScheme == .dark ? 0.08 : 0.05),
                        .clear
                    ],
                    center: unit,
                    startRadius: 6,
                    endRadius: 210
                )
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: isPreviewHovered
                            ? [activeAccentColor.opacity(0.45), activeSecondaryAccentColor.opacity(0.22), Color.primary.opacity(0.08)]
                            : [Color.white.opacity(colorScheme == .dark ? 0.20 : 0.55), Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        #if os(macOS)
        .rotation3DEffect(
            .degrees(reduceMotion || isComparingBeforeAfter || isImageZoomed ? 0 : (((imageHoverUnit?.x ?? 0.5) - 0.5) * 3.8)),
            axis: (x: 0, y: 1, z: 0),
            perspective: 0.75
        )
        .rotation3DEffect(
            .degrees(reduceMotion || isComparingBeforeAfter || isImageZoomed ? 0 : ((0.5 - (imageHoverUnit?.y ?? 0.5)) * 3.0)),
            axis: (x: 1, y: 0, z: 0),
            perspective: 0.75
        )
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: imageHoverUnit)
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let pt):
                isPreviewHovered = true
                if !isComparingBeforeAfter && !isImageZoomed {
                    let estW: CGFloat = isCompact ? 340 : 680
                    let estH: CGFloat = isCompact ? 204 : 244
                    imageHoverUnit = UnitPoint(
                        x: min(max(pt.x / estW, 0), 1),
                        y: min(max(pt.y / estH, 0), 1)
                    )
                }
            case .ended:
                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                    isPreviewHovered = false
                    imageHoverUnit = nil
                }
            }
        }
        #endif
    }

    // MARK: Cinematic Video Frame (with Native AVKit Inline Playback)

    private var videoHeroStage: some View {
        ZStack {
            if isPlayingVideoInline, let player = inlineVideoPlayer {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                Button {
                                    captureCurrentVideoFrame(from: player)
                                } label: {
                                    Image(systemName: capturedFrameFeedback ? "checkmark" : "camera")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(capturedFrameFeedback ? Color.white : Color.primary)
                                        .contentTransition(.symbolEffect(.replace))
                                        .frame(width: 28, height: 28)
                                        .background {
                                            if capturedFrameFeedback {
                                                Circle().fill(Color.green)
                                            }
                                        }
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help("Copy current frame as image")

                                Button {
                                    cycleInlineVideoRate()
                                } label: {
                                    Text(inlineVideoRateLabel)
                                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(inlineVideoRate == 1.0 ? Color.primary : Color.white)
                                        .padding(.horizontal, 9)
                                        .frame(height: 28)
                                        .background {
                                            if inlineVideoRate != 1.0 {
                                                Capsule().fill(activeAccentColor)
                                            }
                                        }
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help("Change playback speed")

                                Button {
                                    isInlineVideoLooping.toggle()
                                } label: {
                                    Image(systemName: "repeat")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isInlineVideoLooping ? Color.white : Color.primary)
                                        .frame(width: 28, height: 28)
                                        .background {
                                            if isInlineVideoLooping {
                                                Circle().fill(activeAccentColor)
                                            }
                                        }
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(isInlineVideoLooping ? "Disable loop" : "Loop playback")

                                Button {
                                    isInlineVideoMuted.toggle()
                                    player.isMuted = isInlineVideoMuted
                                } label: {
                                    Image(systemName: isInlineVideoMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isInlineVideoMuted ? activeAccentColor : Color.primary)
                                        .contentTransition(.symbolEffect(.replace))
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(isInlineVideoMuted ? "Unmute video" : "Mute video")

                                Button {
                                    stopInlineVideo()
                                    onPreview()
                                } label: {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help("Quick Look preview")

                                Button {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                        stopInlineVideo()
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.primary)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help("Close inline player")
                            }
                        }
                        .padding(10)
                    }
            } else {
                let scrubbedFrame: StudioVideoFilmstripFrame? = scrubbedFilmstripIndex.flatMap { idx in
                    (idx >= 0 && idx < videoFilmstrip.count) ? videoFilmstrip[idx] : nil
                }
                let displayVideoFrame = scrubbedFrame?.image ?? heroThumbnail

                ZStack {
                    if let displayVideoFrame {
                        Image(decorative: displayVideoFrame, scale: displayScale)
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .clipped()
                            .allowsHitTesting(false)
                    } else {
                        LinearGradient(
                            colors: [
                                Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07),
                                Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .allowsHitTesting(false)
                    }

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.42)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)

                    if scrubbedFrame == nil {
                        Button(action: startInlineVideo) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: 1.5)
                                .frame(width: 54, height: 54)
                                .glassEffect(.regular.tint(activeAccentColor.opacity(0.18)).interactive(), in: Circle())
                                .overlay {
                                    Circle()
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [.white.opacity(0.58), activeAccentColor.opacity(0.28), .clear],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            lineWidth: 1.0
                                        )
                                }
                                .shadow(color: activeAccentColor.opacity(isPreviewHovered ? 0.36 : 0.22), radius: isPreviewHovered ? 16 : 12, y: 4)
                                .scaleEffect(isPreviewHovered ? 1.08 : 1.0)
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.92))
                        .help("Play video inline")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(alignment: .topLeading) {
                    let videoSpecLine: String = {
                        var parts: [String] = [file.fileExtension.uppercased()]
                        if let dims = metadata?.dimensionsText, !dims.isEmpty {
                            parts.append(dims)
                        }
                        if let dur = metadata?.durationText, !dur.isEmpty {
                            parts.append(dur)
                        }
                        return parts.joined(separator: " · ")
                    }()
                    HStack(spacing: 5) {
                        if scrubbedFrame != nil {
                            Image(systemName: "play.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(activeAccentColor)
                        }
                        Text(scrubbedFrame.map { StudioInlineAudioPlayerController.formatClock($0.seconds) } ?? videoSpecLine)
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .contentTransition(.numericText())
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.tint(scrubbedFrame != nil ? activeAccentColor.opacity(colorScheme == .dark ? 0.22 : 0.14) : .clear), in: Capsule())
                    .scaleEffect(scrubbedFrame != nil && !reduceMotion ? 1.04 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78), value: scrubbedFilmstripIndex)
                    .padding(10)
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    if videoFilmstrip.count >= 3 {
                        GeometryReader { stripGeo in
                            HStack(spacing: 3) {
                                ForEach(videoFilmstrip) { frame in
                                    let isActive = scrubbedFilmstripIndex == frame.id
                                    Image(decorative: frame.image, scale: displayScale)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                                        .clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .strokeBorder(isActive ? Color.white : Color.clear, lineWidth: 1.5)
                                        }
                                        .scaleEffect(isActive ? 1.06 : 1.0)
                                        .opacity(scrubbedFilmstripIndex == nil || isActive ? 1.0 : 0.60)
                                        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.78), value: isActive)
                                        #if os(macOS)
                                        .onHover { hovering in
                                            scrubbedFilmstripIndex = hovering ? frame.id : (scrubbedFilmstripIndex == frame.id ? nil : scrubbedFilmstripIndex)
                                        }
                                        #endif
                                }
                            }
                            .padding(4)
                            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let frac = min(max(value.location.x / max(stripGeo.size.width, 1), 0), 0.999)
                                        let idx = min(videoFilmstrip.count - 1, max(0, Int(frac * Double(videoFilmstrip.count))))
                                        if scrubbedFilmstripIndex != videoFilmstrip[idx].id {
                                            scrubbedFilmstripIndex = videoFilmstrip[idx].id
                                        }
                                    }
                                    .onEnded { value in
                                        let frac = min(max(value.location.x / max(stripGeo.size.width, 1), 0), 0.999)
                                        let idx = min(videoFilmstrip.count - 1, max(0, Int(frac * Double(videoFilmstrip.count))))
                                        let targetSec = videoFilmstrip[idx].seconds
                                        scrubbedFilmstripIndex = nil
                                        startInlineVideo(at: targetSec)
                                    }
                            )
                        }
                        .frame(height: 34)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: isCompact ? 194 : 232)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { notification in
            guard isInlineVideoLooping,
                  let player = inlineVideoPlayer,
                  let endedItem = notification.object as? AVPlayerItem,
                  endedItem === player.currentItem else { return }
            player.seek(to: .zero)
            player.playImmediately(atRate: inlineVideoRate)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    lineWidth: 1
                )
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                isPreviewHovered = hovering
            }
        }
        #endif
    }

    // MARK: Interactive PCM Waveform Audio Player (Breathe-First Two-Row Liquid Glass Stage)

    private func audioHeroStage(isRingtone: Bool) -> some View {
        let progress = audioController.duration > 0
            ? (audioController.currentTime / audioController.duration)
            : 0
        let activeBarEnergy: Double = {
            guard audioController.isPlaying, !audioController.waveformBars.isEmpty else { return 0 }
            let idx = min(audioController.waveformBars.count - 1, max(0, Int((progress * Double(audioController.waveformBars.count)).rounded(.down))))
            return Double(audioController.waveformBars[idx])
        }()

        return VStack(alignment: .leading, spacing: 10) {
            // Top row: format + audio spec on left, monospaced time clock on right
            HStack(spacing: 6) {
                if isRingtone {
                    Image(systemName: "bell.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(activeAccentColor)
                }
                Text(isRingtone ? "Ringtone" : file.fileExtension.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(activeAccentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .glassEffect(.regular.tint(activeAccentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Capsule())

                if let spec = audioController.audioSpecBadge {
                    Text(spec)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(StudioInlineAudioPlayerController.formatClock(audioController.currentTime)) / \(StudioInlineAudioPlayerController.formatClock(audioController.duration))")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            // Center: spacious tactile PCM waveform scrubber with live acoustic ambient glow
            StudioAudioWaveformScrubber(
                bars: audioController.waveformBars,
                progress: progress,
                duration: audioController.duration,
                accentColor: activeAccentColor,
                isPlaying: audioController.isPlaying
            ) { fraction in
                audioController.seek(toFraction: fraction)
            }
            .frame(height: 40)
            .background {
                if audioController.isPlaying && !reduceMotion {
                    Capsule(style: .continuous)
                        .fill(
                            RadialGradient(
                                colors: [
                                    activeAccentColor.opacity((colorScheme == .dark ? 0.22 : 0.12) * max(0.35, activeBarEnergy)),
                                    activeSecondaryAccentColor.opacity((colorScheme == .dark ? 0.10 : 0.05) * max(0.35, activeBarEnergy)),
                                    .clear
                                ],
                                center: UnitPoint(x: min(max(progress, 0.08), 0.92), y: 0.5),
                                startRadius: 4,
                                endRadius: 120
                            )
                        )
                        .allowsHitTesting(false)
                        .animation(.easeOut(duration: 0.18), value: activeBarEnergy)
                }
            }

            // Optional toggleable Accelerate vDSP FFT Forensic Spectrogram ribbon
            if showAudioSpectrogram {
                StudioAudioSpectrogramStrip(
                    url: file.url,
                    progress: progress,
                    accentColor: activeAccentColor
                ) { fraction in
                    audioController.seek(toFraction: fraction)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            // Interactive Podcast Speaker / Chapter Jump Strip (automatically adapts when timed transcript is present)
            if let companionTextOutput, !companionTextOutput.isEmpty {
                StudioInteractiveAudioChapterStrip(
                    companionText: companionTextOutput,
                    currentTime: audioController.currentTime,
                    accentColor: activeAccentColor
                ) { targetSec in
                    audioController.seek(to: targetSec)
                    if !audioController.isPlaying {
                        audioController.togglePlayPause()
                    }
                }
            }

            // Bottom: uncramped Liquid Glass playback control strip
            HStack(spacing: 8) {
                Button {
                    audioController.togglePlayPause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: audioController.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(audioController.isPlaying ? "Pause" : "Play")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        LinearGradient(
                            colors: [activeAccentColor, activeSecondaryAccentColor],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.45), .white.opacity(0.06)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    }
                    .shadow(
                        color: activeAccentColor.opacity(audioController.isPlaying ? (0.30 + activeBarEnergy * 0.28) : 0.20),
                        radius: audioController.isPlaying ? (8 + activeBarEnergy * 6) : 8,
                        y: 2
                    )
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.95))
                .accessibilityLabel(Text(audioController.isPlaying ? "Pause audio" : "Play audio"))

                GlassEffectContainer(spacing: 5) {
                    HStack(spacing: 5) {
                        Button {
                            audioController.seek(to: audioController.currentTime - 5)
                        } label: {
                            Image(systemName: "gobackward.5")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Skip back 5 seconds")
                        .accessibilityLabel(Text("Skip back 5 seconds"))

                        Button {
                            audioController.seek(to: audioController.currentTime + 5)
                        } label: {
                            Image(systemName: "goforward.5")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Skip forward 5 seconds")
                        .accessibilityLabel(Text("Skip forward 5 seconds"))
                    }
                }

                Spacer(minLength: 4)

                GlassEffectContainer(spacing: 5) {
                    HStack(spacing: 5) {
                        Button {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.80)) {
                                showAudioSpectrogram.toggle()
                            }
                        } label: {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(showAudioSpectrogram ? Color.white : Color.secondary)
                                .frame(width: 28, height: 28)
                                .background {
                                    if showAudioSpectrogram {
                                        Circle().fill(activeAccentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Toggle FFT forensic spectrogram"))
                        .accessibilityLabel(Text(String(localized: "Toggle FFT forensic spectrogram")))

                        Button {
                            audioController.toggleLoop()
                        } label: {
                            Image(systemName: "repeat")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(audioController.isLooping ? Color.white : Color.secondary)
                                .frame(width: 28, height: 28)
                                .background {
                                    if audioController.isLooping {
                                        Circle().fill(activeAccentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(audioController.isLooping ? "Disable loop" : "Loop audio")
                        .accessibilityLabel(Text(audioController.isLooping ? "Disable loop" : "Loop audio"))

                        Button {
                            audioController.cyclePlaybackRate()
                        } label: {
                            Text(audioController.playbackRateLabel)
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(audioController.playbackRate == 1.0 ? Color.primary : Color.white)
                                .padding(.horizontal, 9)
                                .frame(height: 28)
                                .background {
                                    if audioController.playbackRate != 1.0 {
                                        Capsule().fill(activeAccentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Change playback speed")
                    }
                }
            }
        }
        .padding(14)
        .background {
            ZStack {
                LiquidGlassControlSurface(cornerRadius: 16, accentTint: activeAccentColor)
                if audioController.isPlaying && !reduceMotion {
                    RadialGradient(
                        colors: [
                            activeAccentColor.opacity(colorScheme == .dark ? (0.14 + activeBarEnergy * 0.16) : (0.08 + activeBarEnergy * 0.10)),
                            activeSecondaryAccentColor.opacity(0.05),
                            .clear
                        ],
                        center: UnitPoint(x: min(max(progress, 0.12), 0.88), y: 0.5),
                        startRadius: 8,
                        endRadius: 210
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .allowsHitTesting(false)
                    .animation(.easeOut(duration: 0.14), value: activeBarEnergy)
                }
            }
        }
    }

    // MARK: Paper-Stack PDF Preview

    private nonisolated static func renderPDFPageImage(from doc: PDFDocument, index: Int, maxSide: CGFloat) -> CGImage? {
        guard index >= 0, index < doc.pageCount, let page = doc.page(at: index) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = maxSide / max(bounds.width, bounds.height)
        let w = max(1, Int((bounds.width * scale * 2).rounded()))
        let h = max(1, Int((bounds.height * scale * 2).rounded()))
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: CGFloat(w) / bounds.width, y: CGFloat(h) / bounds.height)
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        page.draw(with: .mediaBox, to: ctx)
        return ctx.makeImage()
    }

    private func printPDFFile() {
        #if os(macOS)
        guard let doc = PDFDocument(url: file.url) else { return }
        let printInfo = NSPrintInfo.shared
        if let op = doc.printOperation(for: printInfo, scalingMode: .pageScaleToFit, autoRotate: true) {
            op.run()
        }
        #elseif os(iOS)
        let controller = UIPrintInteractionController.shared
        controller.printingItem = file.url
        controller.present(animated: true)
        #endif
    }

    private var pdfHeroStage: some View {
        let totalPages = pdfPageCount ?? 1
        let displayPageImage = pdfRenderedPage ?? heroThumbnail

        return VStack(alignment: .leading, spacing: 10) {
            if pdfIsLandscape {
                // Wide Liquid Glass slide/handout stage for 16:9 decks, 2-up handouts, certificates, and weekly planners
                ZStack {
                    Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.04)
                    Button(action: onPreview) {
                        if let displayPageImage {
                            Image(decorative: displayPageImage, scale: displayScale)
                                .resizable()
                                .scaledToFit()
                                .padding(8)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            Image(systemName: "doc.richtext.fill")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(category.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 176 : 212)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                }
                .overlay(alignment: .bottomLeading) {
                    if totalPages >= 2 {
                        Text("\(pdfPageIndex + 1) / \(totalPages)")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .glassEffect(.regular, in: Capsule())
                            .padding(8)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 22)
                        .onEnded { value in
                            guard totalPages >= 2, abs(value.translation.width) > abs(value.translation.height) else { return }
                            if value.translation.width < -22 && pdfPageIndex + 1 < totalPages {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                                    pdfPageIndex += 1
                                }
                            } else if value.translation.width > 22 && pdfPageIndex > 0 {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                                    pdfPageIndex -= 1
                                }
                            }
                        }
                )
            }

            HStack(spacing: 16) {
                if !pdfIsLandscape {
                    Button(action: onPreview) {
                        ZStack {
                            if totalPages >= 2 {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08))
                                    .frame(width: isCompact ? 74 : 88, height: isCompact ? 98 : 118)
                                    .rotationEffect(.degrees(3.5))
                                    .offset(x: 5, y: 2)
                            }

                            if let displayPageImage {
                                Image(decorative: displayPageImage, scale: displayScale)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: isCompact ? 74 : 88, height: isCompact ? 98 : 118)
                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                                    }
                                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 8, y: 3)
                            } else {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(category.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10))
                                    .frame(width: isCompact ? 74 : 88, height: isCompact ? 98 : 118)
                                    .overlay {
                                        Image(systemName: "doc.richtext.fill")
                                            .font(.system(size: 26, weight: .semibold))
                                            .foregroundStyle(category.accentColor)
                                    }
                            }
                        }
                        .padding(.trailing, totalPages >= 2 ? 4 : 0)
                    }
                    .buttonStyle(.plain)
                    .gesture(
                        DragGesture(minimumDistance: 22)
                            .onEnded { value in
                                guard totalPages >= 2, abs(value.translation.width) > abs(value.translation.height) else { return }
                                if value.translation.width < -22 && pdfPageIndex + 1 < totalPages {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                                        pdfPageIndex += 1
                                    }
                                } else if value.translation.width > 22 && pdfPageIndex > 0 {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                                        pdfPageIndex -= 1
                                    }
                                }
                            }
                    )
                    .help("Preview PDF in Quick Look · swipe to flip pages")
                }

                VStack(alignment: .leading, spacing: 6) {
                    Button(action: onPreview) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(file.filename)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            HStack(spacing: 6) {
                                Text("PDF")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(activeAccentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(activeAccentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                                if pdfHasSelectableText {
                                    Text("Searchable")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .glassEffect(.regular, in: Capsule())
                                }

                                if let pdfPageCount {
                                    Text(pdfPageCount == 1 ? "1 page" : "\(pdfPageCount) pages")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                if let sizeText = compactSizeSummary {
                                    Text("· \(sizeText)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            if let saved = sizeSavingsPercent, saved > 0 {
                                Text("↓ \(saved)% smaller")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.green)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    if totalPages >= 2 || pdfHasSelectableText {
                        HStack(spacing: 6) {
                            if totalPages >= 2 {
                                HStack(spacing: 4) {
                                    Button {
                                        if pdfPageIndex > 0 {
                                            pdfPageIndex -= 1
                                        }
                                    } label: {
                                        Image(systemName: "chevron.left")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(pdfPageIndex > 0 ? Color.primary : Color.secondary.opacity(0.35))
                                            .frame(width: 22, height: 22)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(pdfPageIndex == 0)

                                    Text("\(pdfPageIndex + 1) / \(totalPages)")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .contentTransition(.numericText())
                                        .padding(.horizontal, 4)

                                    Button {
                                        if pdfPageIndex + 1 < totalPages {
                                            pdfPageIndex += 1
                                        }
                                    } label: {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(pdfPageIndex + 1 < totalPages ? Color.primary : Color.secondary.opacity(0.35))
                                            .frame(width: 22, height: 22)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(pdfPageIndex + 1 >= totalPages)
                                }
                                .padding(.horizontal, 4)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }

                            if pdfHasSelectableText {
                                Button {
                                    if let doc = PDFDocument(url: file.url),
                                       let pageText = doc.page(at: pdfPageIndex)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !pageText.isEmpty {
                                        onCopyRawText(pageText)
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                                            copiedPDFPageFeedback = true
                                        }
                                        Task { @MainActor in
                                            try? await Task.sleep(for: .seconds(1.5))
                                            copiedPDFPageFeedback = false
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: copiedPDFPageFeedback ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(copiedPDFPageFeedback ? Color.green : Color.secondary)
                                            .contentTransition(.symbolEffect(.replace))
                                        Text(copiedPDFPageFeedback ? "Copied" : (totalPages >= 2 ? "Copy Page" : "Copy Text"))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(copiedPDFPageFeedback ? Color.green : Color.secondary)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 22)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .help("Copy text from the current PDF page")

                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                                        isShowingPDFSearch.toggle()
                                        if !isShowingPDFSearch {
                                            pdfSearchQuery = ""
                                            pdfMatchedPageIndices = []
                                        }
                                    }
                                } label: {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(isShowingPDFSearch ? Color.white : Color.secondary)
                                        .frame(width: 22, height: 22)
                                        .background {
                                            if isShowingPDFSearch {
                                                Circle().fill(activeAccentColor)
                                            }
                                        }
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .help("Find text inside PDF")
                            }

                            if totalPages >= 2 {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                                        isShowingPDFGrid.toggle()
                                    }
                                } label: {
                                    Image(systemName: isShowingPDFGrid ? "rectangle.portrait" : "square.grid.2x2")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(isShowingPDFGrid ? Color.white : Color.secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                        .frame(width: 22, height: 22)
                                        .background {
                                            if isShowingPDFGrid {
                                                Circle().fill(activeAccentColor)
                                            }
                                        }
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(.plain)
                                .help(isShowingPDFGrid ? "Hide page grid" : "Show page thumbnails")
                            }
                        }
                    }
                }
            }

            if totalPages >= 2 && isShowingPDFGrid {
                StudioPDFThumbnailGridView(
                    pdfURL: file.url,
                    pageCount: totalPages,
                    selectedIndex: $pdfPageIndex,
                    accentColor: activeAccentColor,
                    onDismissGrid: {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                            isShowingPDFGrid = false
                        }
                    }
                )
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else if totalPages >= 2 {
                StudioPDFPageThumbRail(
                    pageCount: totalPages,
                    selectedIndex: $pdfPageIndex,
                    matchedIndices: pdfMatchedPageIndices,
                    accentColor: activeAccentColor
                )
            }

            if isShowingPDFSearch && pdfHasSelectableText {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("Search in PDF…", text: $pdfSearchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                    if !pdfSearchQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        if pdfMatchedPageIndices.isEmpty {
                            Text("No matches")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        } else {
                            HStack(spacing: 4) {
                                Text("\(pdfMatchedPageIndices.count)p")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(category.accentColor)
                                if pdfMatchedPageIndices.count >= 2 {
                                    Button {
                                        if let curPos = pdfMatchedPageIndices.firstIndex(of: pdfPageIndex) {
                                            pdfPageIndex = pdfMatchedPageIndices[(curPos + 1) % pdfMatchedPageIndices.count]
                                        } else if let first = pdfMatchedPageIndices.first {
                                            pdfPageIndex = first
                                        }
                                    } label: {
                                        Image(systemName: "arrow.right.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(category.accentColor)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Next matching page")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if totalPages >= 3 {
                GeometryReader { barGeo in
                    let fraction = CGFloat(pdfPageIndex + 1) / CGFloat(max(totalPages, 1))
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07))
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [activeAccentColor, activeSecondaryAccentColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(18, barGeo.size.width * fraction))
                    }
                }
                .frame(height: 3)
                .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), value: pdfPageIndex)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(
                cornerRadius: 16,
                isHighlighted: isPreviewHovered,
                accentTint: activeAccentColor
            )
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: pdfPageIndex)
        #endif
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isPreviewHovered = hovering
            }
        }
        #endif
    }

    // MARK: Native Apple Calendar Event Card (.ics)

    private var calendarHeroStage: some View {
        Button(action: onOpenWithSystemApp) {
            HStack(spacing: 14) {
                VStack(spacing: 0) {
                    Text(structuredPreview.monthTag ?? "CAL")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                        .background(category.accentColor)

                    Text(structuredPreview.dayTag ?? "1")
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white)
                }
                .frame(width: 48, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(structuredPreview.title ?? file.filename)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        if let dateStr = structuredPreview.subtitle {
                            Text(dateStr)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if let dur = structuredPreview.eventDurationBadge {
                            Text(dur)
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(category.accentColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(category.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                        }
                        if let countdown = structuredPreview.eventCountdownBadge {
                            Text(countdown)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .glassEffect(.regular, in: Capsule())
                        }
                    }
                    if let loc = structuredPreview.detail, !loc.isEmpty {
                        Text(loc)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    let parts = [structuredPreview.title, structuredPreview.subtitle, structuredPreview.detail]
                        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    onCopyRawText(parts.isEmpty ? file.filename : parts.joined(separator: " · "))
                    copiedCalendarDetails = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        copiedCalendarDetails = false
                    }
                } label: {
                    Image(systemName: copiedCalendarDetails ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(copiedCalendarDetails ? .green : .secondary)
                        .frame(width: 28, height: 28)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(TactileGlassButtonStyle())
                .help(String(localized: "Copy event details"))
            }
            .padding(14)
            .background {
                LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isPreviewHovered, accentTint: category.accentColor)
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.004, pressedScale: 0.99))
        #if os(macOS)
        .onHover { isPreviewHovered = $0 }
        #endif
    }

    // MARK: Native Apple Contacts Card (.vcf)

    private var contactHeroStage: some View {
        HStack(spacing: 14) {
            Button(action: onOpenWithSystemApp) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle()
                            .fill(category.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14))
                            .frame(width: 48, height: 48)
                        if let initials = structuredPreview.initials, !initials.isEmpty {
                            Text(initials)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(category.accentColor)
                        } else {
                            Image(systemName: "person.fill")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(category.accentColor)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(structuredPreview.title ?? file.filename)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if let org = structuredPreview.subtitle, !org.isEmpty {
                            Text(org)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let detail = structuredPreview.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if structuredPreview.contactEmail != nil || structuredPreview.contactPhone != nil || structuredPreview.contactWebsite != nil {
                GlassEffectContainer(spacing: 5) {
                    HStack(spacing: 5) {
                        if let phone = structuredPreview.contactPhone, !phone.isEmpty {
                            Button {
                                onCopyRawText(phone)
                                copiedContactField = "phone"
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.5))
                                    if copiedContactField == "phone" { copiedContactField = nil }
                                }
                            } label: {
                                Image(systemName: copiedContactField == "phone" ? "checkmark" : "phone.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(copiedContactField == "phone" ? Color.green : category.accentColor)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 28, height: 28)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy phone number")
                        }
                        if let email = structuredPreview.contactEmail, !email.isEmpty {
                            Button {
                                onCopyRawText(email)
                                copiedContactField = "email"
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.5))
                                    if copiedContactField == "email" { copiedContactField = nil }
                                }
                            } label: {
                                Image(systemName: copiedContactField == "email" ? "checkmark" : "envelope.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(copiedContactField == "email" ? Color.green : category.accentColor)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 28, height: 28)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy email address")
                        }
                        if let site = structuredPreview.contactWebsite, !site.isEmpty {
                            Button {
                                onCopyRawText(site)
                                copiedContactField = "web"
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.5))
                                    if copiedContactField == "web" { copiedContactField = nil }
                                }
                            } label: {
                                Image(systemName: copiedContactField == "web" ? "checkmark" : "globe")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(copiedContactField == "web" ? Color.green : category.accentColor)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 28, height: 28)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy website")
                        }
                    }
                }
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isPreviewHovered, accentTint: activeAccentColor)
        }
        #if os(macOS)
        .onHover { isPreviewHovered = $0 }
        #endif
    }

    // MARK: Inline Text / Code / SRT / CSV / JSON Preview (Swift Charts + JSON Tree + Bilingual SRT Timeline)

    private var textDataHeroStage: some View {
        let extLower = file.fileExtension.lowercased()
        let isMarkdownDoc = ["md", "markdown"].contains(extLower)
        let hasTableData = !structuredPreview.tableHeaders.isEmpty && !structuredPreview.tableRows.isEmpty
        let csvAllChartSeries = hasTableData
            ? StudioCSVChartSeries.extractAll(headers: structuredPreview.tableHeaders, rows: structuredPreview.tableRows)
            : []
        let csvChartSeries = csvAllChartSeries.first
        let hasJSONTree = extLower == "json" && !structuredPreview.jsonNodes.isEmpty
        let hasSubtitles = !structuredPreview.subtitleCues.isEmpty
        let canExpandText = (structuredPreview.fullTextPreview?.count ?? 0) > 220
            && !hasTableData
            && !(hasJSONTree && prefersJSONTree)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(file.fileExtension)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(category.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(category.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                if let badge = structuredPreview.badgeDetail {
                    Text(badge)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if let lines = structuredPreview.lineCount {
                    Text("\(lines) lines")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if csvChartSeries != nil {
                    liquidGlassModeToggle(
                        id: "csvModeToggle",
                        isFirstSelected: !prefersCSVChart,
                        firstTitle: String(localized: "Table"),
                        firstSymbol: "tablecells",
                        secondTitle: String(localized: "Chart"),
                        secondSymbol: "chart.bar.fill"
                    ) { isTable in
                        prefersCSVChart = !isTable
                    }
                    .help(prefersCSVChart ? "Show sortable table" : "Visualize with Swift Charts")
                }

                if hasJSONTree {
                    liquidGlassModeToggle(
                        id: "jsonModeToggle",
                        isFirstSelected: prefersJSONTree,
                        firstTitle: String(localized: "Tree"),
                        firstSymbol: "list.bullet.indent",
                        secondTitle: String(localized: "Raw"),
                        secondSymbol: "curlybraces"
                    ) { isTree in
                        prefersJSONTree = isTree
                    }
                }

                if isMarkdownDoc {
                    if let fullText = structuredPreview.fullTextPreview {
                        let wordCount = fullText.split { $0.isWhitespace || $0.isNewline }.count
                        let mins = max(1, Int((Double(wordCount) / 200.0).rounded()))
                        if wordCount >= 25 {
                            Text("~\(mins)m · \(wordCount)w")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    liquidGlassModeToggle(
                        id: "mdModeToggle",
                        isFirstSelected: prefersRenderedMarkdown,
                        firstTitle: String(localized: "Rendered"),
                        firstSymbol: "doc.richtext",
                        secondTitle: String(localized: "Raw"),
                        secondSymbol: "chevron.left.forwardslash.chevron.right"
                    ) { isRendered in
                        prefersRenderedMarkdown = isRendered
                    }
                }

                if canExpandText {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                            isTextFileExpanded.toggle()
                        }
                    } label: {
                        Text(isTextFileExpanded ? "Less" : "Expand")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(category.accentColor)
                    }
                    .buttonStyle(.plain)
                }

                Button(action: onPreview) {
                    Image(systemName: "eye")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Preview file in Quick Look")
            }

            if hasTableData {
                if prefersCSVChart, let series = csvChartSeries {
                    StudioCSVSwiftChartView(
                        series: series,
                        allSeries: csvAllChartSeries,
                        accentColor: category.accentColor,
                        secondaryColor: category.secondaryAccentColor
                    )
                    .transition(.opacity)
                } else {
                    let sortedRows: [[String]] = {
                        guard let sortIdx = csvSortColumnIndex, sortIdx < structuredPreview.tableHeaders.count else {
                            return structuredPreview.tableRows
                        }
                        return structuredPreview.tableRows.sorted { lhs, rhs in
                            let a = sortIdx < lhs.count ? lhs[sortIdx] : ""
                            let b = sortIdx < rhs.count ? rhs[sortIdx] : ""
                            if let na = Double(a.replacingOccurrences(of: ",", with: "")),
                               let nb = Double(b.replacingOccurrences(of: ",", with: "")) {
                                return csvSortAscending ? (na < nb) : (na > nb)
                            }
                            let cmp = a.localizedStandardCompare(b)
                            return csvSortAscending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                        }
                    }()

                    ScrollView(.horizontal, showsIndicators: false) {
                        VStack(spacing: 0) {
                            HStack(spacing: 6) {
                                ForEach(Array(structuredPreview.tableHeaders.enumerated()), id: \.offset) { colIdx, header in
                                    Button {
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                                            if csvSortColumnIndex == colIdx {
                                                csvSortAscending.toggle()
                                            } else {
                                                csvSortColumnIndex = colIdx
                                                csvSortAscending = true
                                            }
                                        }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(header)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            if csvSortColumnIndex == colIdx {
                                                Image(systemName: csvSortAscending ? "chevron.up" : "chevron.down")
                                                    .font(.system(size: 8, weight: .bold))
                                                    .foregroundStyle(category.accentColor)
                                            }
                                        }
                                        .frame(minWidth: 68, maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .help("Sort by \(header)")
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(category.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.08))

                            ForEach(Array(sortedRows.enumerated()), id: \.offset) { rowIdx, row in
                                HStack(spacing: 6) {
                                    ForEach(Array(structuredPreview.tableHeaders.enumerated()), id: \.offset) { colIdx, _ in
                                        Text(colIdx < row.count ? row[colIdx] : "")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .frame(minWidth: 68, maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    rowIdx.isMultiple(of: 2)
                                        ? Color.clear
                                        : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025)
                                )
                            }
                        }
                        .frame(minWidth: isCompact ? 260 : 380)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07), lineWidth: 0.75)
                    }
                    .transition(.opacity)
                }
            } else if hasJSONTree && prefersJSONTree {
                StudioJSONInspectorView(
                    nodes: structuredPreview.jsonNodes,
                    accentColor: category.accentColor,
                    maxHeight: isTextFileExpanded ? 260 : 168,
                    onCopyValue: onCopyRawText
                )
            } else if hasSubtitles && !isTextFileExpanded {
                let query = subtitleSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let filteredCues = query.isEmpty
                    ? structuredPreview.subtitleCues
                    : structuredPreview.subtitleCues.filter {
                        $0.text.lowercased().contains(query)
                            || ($0.secondaryLine?.lowercased().contains(query) == true)
                            || $0.timecode.contains(query)
                    }

                VStack(alignment: .leading, spacing: 7) {
                    if structuredPreview.subtitleCues.count > 6 {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            TextField("Filter cues…", text: $subtitleSearchQuery)
                                .textFieldStyle(.plain)
                                .font(.caption)
                            if !query.isEmpty {
                                Button {
                                    subtitleSearchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: Capsule())
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(filteredCues.prefix(40).enumerated()), id: \.offset) { idx, cue in
                                Button {
                                    let combined = [cue.text, cue.secondaryLine].compactMap { $0 }.joined(separator: "\n")
                                    onCopyRawText(combined)
                                    copiedCueIndex = idx
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(1.2))
                                        if copiedCueIndex == idx { copiedCueIndex = nil }
                                    }
                                } label: {
                                    HStack(alignment: .top, spacing: 8) {
                                        Text(cue.timecode)
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(copiedCueIndex == idx ? Color.green : category.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                (copiedCueIndex == idx ? Color.green : category.accentColor)
                                                    .opacity(colorScheme == .dark ? 0.18 : 0.10),
                                                in: Capsule()
                                            )

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(cue.text)
                                                .font(.caption)
                                                .foregroundStyle(.primary)
                                                .multilineTextAlignment(.leading)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                            if let second = cue.secondaryLine, !second.isEmpty {
                                                Text(second)
                                                    .font(.caption)
                                                    .foregroundStyle(category.accentColor.opacity(0.92))
                                                    .multilineTextAlignment(.leading)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("Tap to copy cue")
                            }
                        }
                    }
                    .frame(maxHeight: 168)
                }
                .padding(.top, 2)
            } else if isMarkdownDoc && prefersRenderedMarkdown, let fullText = structuredPreview.fullTextPreview {
                ScrollView {
                    if let md = try? AttributedString(
                        markdown: fullText,
                        options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                    ) {
                        Text(md)
                            .font(.callout)
                            .lineSpacing(3)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(fullText)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: isTextFileExpanded ? 260 : 148)
            } else if ["swift", "py", "js", "jsx", "ts", "tsx", "go", "rs", "java", "kt", "c", "cpp", "h", "hpp", "cs", "rb", "css", "sql", "sh", "yaml", "yml", "toml"].contains(extLower),
                      let fullText = structuredPreview.fullTextPreview {
                StudioLiquidCodePreviewView(
                    code: fullText,
                    fileExtension: file.fileExtension,
                    accentColor: activeAccentColor,
                    maxHeight: isTextFileExpanded ? 260 : 164
                )
            } else if isTextFileExpanded, let fullText = structuredPreview.fullTextPreview {
                ScrollView {
                    Text(fullText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
            } else if let snippet = structuredPreview.snippet {
                Button(action: onPreview) {
                    Text(snippet)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(5)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isPreviewHovered, accentTint: category.accentColor)
        }
        #if os(macOS)
        .onHover { isPreviewHovered = $0 }
        #endif
    }

    // MARK: Live Interactive Sandboxed Webpage Card (.html)

    private var webpageHeroStage: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Circle().fill(Color.primary.opacity(0.18)).frame(width: 6, height: 6)
                    Circle().fill(Color.primary.opacity(0.14)).frame(width: 6, height: 6)
                    Circle().fill(Color.primary.opacity(0.10)).frame(width: 6, height: 6)
                }

                HStack(spacing: 4) {
                    Image(systemName: "safari.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(activeAccentColor)
                    Text(structuredPreview.title ?? file.filename)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .glassEffect(.regular, in: Capsule())

                Spacer(minLength: 4)

                if structuredPreview.fullTextPreview != nil {
                    liquidGlassModeToggle(
                        id: "webModeToggle",
                        isFirstSelected: prefersWebPreview,
                        firstTitle: String(localized: "Preview"),
                        firstSymbol: "globe",
                        secondTitle: String(localized: "Source"),
                        secondSymbol: "chevron.left.forwardslash.chevron.right"
                    ) { isPreview in
                        prefersWebPreview = isPreview
                    }

                    if prefersWebPreview {
                        if !isCompact {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                                    isMobileViewportPreview.toggle()
                                }
                            } label: {
                                Image(systemName: isMobileViewportPreview ? "macbook" : "iphone")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(isMobileViewportPreview ? activeAccentColor : .secondary)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 24, height: 24)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help(isMobileViewportPreview ? String(localized: "Desktop viewport") : String(localized: "Mobile viewport"))
                        }

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                isWebPreviewExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: isWebPreviewExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(isWebPreviewExpanded ? activeAccentColor : .secondary)
                                .frame(width: 24, height: 24)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(isWebPreviewExpanded ? String(localized: "Collapse preview") : String(localized: "Expand preview"))
                    }
                }

                Button(action: onOpenWithSystemApp) {
                    Image(systemName: "arrow.up.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(TactileGlassButtonStyle())
                .help("Open in Browser")
            }

            if prefersWebPreview, let html = structuredPreview.fullTextPreview, !html.isEmpty {
                StudioLiveHTMLWebView(htmlContent: html, baseURL: file.url.deletingLastPathComponent())
                    .frame(maxWidth: (!isCompact && isMobileViewportPreview) ? 390 : .infinity)
                    .frame(height: isWebPreviewExpanded ? (isCompact ? 320 : 400) : (isCompact ? 188 : 224))
                    .clipShape(RoundedRectangle(cornerRadius: (!isCompact && isMobileViewportPreview) ? 18 : 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: (!isCompact && isMobileViewportPreview) ? 18 : 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
            } else if let html = structuredPreview.fullTextPreview, !html.isEmpty {
                ScrollView {
                    Text(html)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 196)
            } else if let desc = structuredPreview.detail, !desc.isEmpty {
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isPreviewHovered, accentTint: activeAccentColor)
        }
        #if os(macOS)
        .onHover { isPreviewHovered = $0 }
        #endif
    }

    // MARK: Compact ZIP / Generic Document Stage

    private var compactDocumentHeroStage: some View {
        let hasExpandableZIP = category == .archive && !structuredPreview.zipEntries.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if hasExpandableZIP {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                        isZIPContentsExpanded.toggle()
                    }
                } else {
                    onPreview()
                }
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(category.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12))
                            .frame(width: 48, height: 48)

                        Image(systemName: category.symbolName)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(category.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(structuredPreview.title ?? file.filename)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 6) {
                            Text(file.fileExtension)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(category.accentColor)

                            if let sub = structuredPreview.subtitle, !sub.isEmpty {
                                Text("· \(sub)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            if let sizeText = compactSizeSummary {
                                Text("· \(sizeText)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        if !structuredPreview.zipExtensionSummary.isEmpty {
                            VStack(alignment: .leading, spacing: 5) {
                                if structuredPreview.zipExtensionSummary.count >= 2 {
                                    StudioZIPCompositionBar(
                                        summary: structuredPreview.zipExtensionSummary,
                                        accentColor: category.accentColor
                                    )
                                }
                                HStack(spacing: 5) {
                                    ForEach(structuredPreview.zipExtensionSummary, id: \.ext) { item in
                                        Text("\(item.ext) ×\(item.count)")
                                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .glassEffect(.regular, in: Capsule())
                                    }
                                }
                            }
                        } else if !isZIPContentsExpanded, let detail = structuredPreview.detail, !detail.isEmpty {
                            Text(detail)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }

                    Spacer(minLength: 4)

                    if hasExpandableZIP {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isZIPContentsExpanded ? 0 : -90))
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hasExpandableZIP && isZIPContentsExpanded {
                LiquidGlassHairlineDivider()
                    .opacity(0.65)

                let filteredZIP: [(name: String, size: Int64)] = {
                    let q = zipSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !q.isEmpty else { return structuredPreview.zipEntries }
                    return structuredPreview.zipEntries.filter { $0.name.localizedCaseInsensitiveContains(q) }
                }()

                VStack(alignment: .leading, spacing: 6) {
                    if structuredPreview.zipEntries.count >= 8 {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            TextField("Filter archive files…", text: $zipSearchQuery)
                                .textFieldStyle(.plain)
                                .font(.caption)
                            if !zipSearchQuery.isEmpty {
                                Button {
                                    zipSearchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassEffect(.regular, in: Capsule())
                    }

                    ForEach(Array(filteredZIP.prefix(12).enumerated()), id: \.offset) { _, entry in
                        let entryCat = StudioOutputFileCategory.classify(url: URL(filePath: entry.name))
                        HStack(spacing: 8) {
                            Image(systemName: entryCat.symbolName)
                                .font(.caption2)
                                .foregroundStyle(entryCat.accentColor.opacity(0.85))
                                .frame(width: 14)
                            Text(entry.name)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 6)
                            if entry.size > 0 {
                                Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    if filteredZIP.count > 12 {
                        Text("+\(filteredZIP.count - 12) more items")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 2)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isPreviewHovered, accentTint: category.accentColor)
        }
        #if os(macOS)
        .onHover { isPreviewHovered = $0 }
        #endif
    }

    // MARK: Format-Adaptive Clean Action Bar (1 Primary + Format-Specific Secondary + Native Tools + Share + More)

    private var actionBar: some View {
        let extLower = file.fileExtension.lowercased()
        let isReadableTextDoc = ["txt", "md", "markdown", "srt", "vtt"].contains(extLower)
        let isTabularData = ["csv", "tsv"].contains(extLower)

        return HStack(spacing: 8) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if let openTitle = category.systemOpenActionTitle,
                       let openSymbol = category.systemOpenActionSymbol {
                        Button(action: onOpenWithSystemApp) {
                            Label(openTitle, systemImage: openSymbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(
                                    LinearGradient(
                                        colors: [activeAccentColor, activeSecondaryAccentColor],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [.white.opacity(0.42), .white.opacity(0.06)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.75
                                        )
                                }
                                .shadow(color: activeAccentColor.opacity(colorScheme == .dark ? 0.38 : 0.24), radius: 8, y: 3)
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button(action: onExport) {
                            Label("Save", systemImage: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    } else {
                        Button(action: onExport) {
                            Label(category.primarySaveTitle(for: file.fileExtension), systemImage: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(
                                    LinearGradient(
                                        colors: [activeAccentColor, activeSecondaryAccentColor],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [.white.opacity(0.42), .white.opacity(0.06)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            ),
                                            lineWidth: 0.75
                                        )
                                }
                                .shadow(color: activeAccentColor.opacity(colorScheme == .dark ? 0.38 : 0.24), radius: 8, y: 3)
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // Format-tailored secondary action
                    switch category {
                    case .image:
                        if imageFrameCount > 1 {
                            Button {
                                onRunFollowUp(String(localized: "Extract key frames from this animated image as PNGs"))
                            } label: {
                                Label("Extract Frames", systemImage: "photo.stack")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Extract key frames as PNGs")
                        } else {
                            Button(action: onCopyImage) {
                                HStack(spacing: 4) {
                                    Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                        .contentTransition(.symbolEffect(.replace))
                                    Text(copiedFeedback ? "Copied" : "Copy")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy image to clipboard")
                        }

                    case .audio(let isRingtone):
                        if isRingtone {
                            Button(action: onPreview) {
                                Label("Quick Look", systemImage: "eye")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Open ringtone in Quick Look")
                        } else {
                            Button {
                                onRunFollowUp(String(localized: "Transcribe speech and turn into structured meeting notes"))
                            } label: {
                                Label("Transcribe", systemImage: "text.quote")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Transcribe and summarize audio")
                        }

                    case .video:
                        if isPlayingVideoInline, let player = inlineVideoPlayer {
                            Button {
                                captureCurrentVideoFrame(from: player)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: capturedFrameFeedback ? "checkmark" : "camera")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(capturedFrameFeedback ? Color.green : Color.primary)
                                        .contentTransition(.symbolEffect(.replace))
                                    Text(capturedFrameFeedback ? "Copied" : "Grab Frame")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(capturedFrameFeedback ? Color.green : Color.primary)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy current frame as image")
                        } else {
                            Button(action: startInlineVideo) {
                                Label("Play", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Play video inline")
                        }

                    case .pdf:
                        if pdfHasSelectableText {
                            Button {
                                if let doc = PDFDocument(url: file.url),
                                   let text = doc.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                                   !text.isEmpty {
                                    onCopyRawText(text)
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                        .contentTransition(.symbolEffect(.replace))
                                    Text(copiedFeedback ? "Copied" : "Copy Text")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy all text from PDF")
                        } else {
                            Button {
                                onRunFollowUp(String(localized: "Make this scanned PDF text-searchable with Vision OCR"))
                            } label: {
                                Label("OCR", systemImage: "text.viewfinder")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Make scanned PDF searchable with Vision OCR")
                        }

                    case .model3D:
                        Button(action: onPreview) {
                            Group {
                                #if os(iOS)
                                Label("View in AR", systemImage: "arkit")
                                #else
                                Label("Quick Look 3D", systemImage: "cube.transparent")
                                #endif
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Open 3D model in Quick Look / AR")

                    case .vectorSVG:
                        Button(action: onCopyFileText) {
                            HStack(spacing: 4) {
                                Image(systemName: copiedFeedback ? "checkmark" : "chevron.left.forwardslash.chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                    .contentTransition(.symbolEffect(.replace))
                                Text(copiedFeedback ? "Copied" : "Copy SVG")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Copy SVG source code"))

                    case .colorLUT:
                        Button(action: onCopyFileText) {
                            HStack(spacing: 4) {
                                Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                    .contentTransition(.symbolEffect(.replace))
                                Text(copiedFeedback ? "Copied" : "Copy .cube")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Copy 3D LUT file contents"))

                    case .midi:
                        Button {
                            onRunFollowUp(String(localized: "Render this MIDI score into warm studio piano audio (.m4a)"))
                        } label: {
                            Label(String(localized: "Render Audio"), systemImage: "music.note")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Synthesize MIDI into warm studio audio (.m4a)"))

                    case .font:
                        Button {
                            onRunFollowUp(String(localized: "Build an interactive CoreText Type Specimen & CSS/SwiftUI kit (.html)"))
                        } label: {
                            Label(String(localized: "Specimen HTML"), systemImage: "textformat")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Generate interactive HTML Type Specimen"))

                    case .haptics:
                        Button(action: onCopyFileText) {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy JSON"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : .primary)
                                .contentTransition(.symbolEffect(.replace))
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Copy .ahap JSON"))

                    case .database:
                        Button {
                            onRunFollowUp(String(localized: "Inspect this SQLite database schema & rows as an interactive HTML explorer"))
                        } label: {
                            Label(String(localized: "Explorer HTML"), systemImage: "cylinder.split.1x2.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Export interactive SQLite HTML Explorer"))

                    case .lyrics:
                        Button {
                            onRunFollowUp(String(localized: "Render a vertical 9:16 Liquid Glass synced lyric video (.mp4)"))
                        } label: {
                            Label(String(localized: "Lyric Video"), systemImage: "quote.bubble.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Render synced Liquid Glass lyric video (.mp4)"))

                    case .colorPalette:
                        Button {
                            onRunFollowUp(String(localized: "Bundle all generated files into a single ZIP archive"))
                        } label: {
                            Label(String(localized: "Package ZIP"), systemImage: "archivebox")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Bundle palette file into a ZIP archive"))

                    case .walletPass:
                        Button {
                            onRunFollowUp(String(localized: "Compute SHA-256 checksum for this file"))
                        } label: {
                            Label(String(localized: "Verify SHA-256"), systemImage: "checkmark.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .sheetMusic:
                        Button {
                            onRunFollowUp(String(localized: "Transpose this MusicXML sheet score up +2 semitones (.musicxml)"))
                        } label: {
                            Label(String(localized: "Transpose +2"), systemImage: "arrow.up.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .flashcardDeck:
                        Button {
                            onRunFollowUp(String(localized: "Bundle all generated files into a single ZIP archive"))
                        } label: {
                            Label(String(localized: "Package ZIP"), systemImage: "archivebox")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .diffPatch:
                        Button {
                            onRunFollowUp(String(localized: "Summarize the key changes and impact of this patch"))
                        } label: {
                            Label(String(localized: "AI Summary"), systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .plistCatalog:
                        if file.fileExtension.lowercased() == "xcstrings" {
                            Button {
                                onRunFollowUp(String(localized: "Export .xcstrings localization coverage audit to CSV"))
                            } label: {
                                Label(String(localized: "Export CSV"), systemImage: "tablecells")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        } else {
                            Button {
                                onRunFollowUp(String(localized: "Convert this Apple .plist property list to formatted JSON"))
                            } label: {
                                Label(String(localized: "To JSON"), systemImage: "curlybraces")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }

                    case .officeExcel:
                        Button {
                            onRunFollowUp(String(localized: "Export the primary Excel sheet cleanly to CSV"))
                        } label: {
                            Label(String(localized: "Export CSV"), systemImage: "tablecells")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .officeWord:
                        Button {
                            onRunFollowUp(String(localized: "Render this Word document (.docx) into an archival PDF"))
                        } label: {
                            Label(String(localized: "To PDF"), systemImage: "doc.richtext")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .encryptedVault, .comicBook:
                        Button {
                            onRunFollowUp(String(localized: "Compute SHA-256 checksum for this file"))
                        } label: {
                            Label(String(localized: "Verify SHA-256"), systemImage: "checkmark.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .certificate:
                        let isPEM = file.fileExtension.lowercased() == "pem"
                        Button {
                            onRunFollowUp(isPEM
                                ? String(localized: "Convert this X.509 certificate to binary DER format (.der)")
                                : String(localized: "Convert this X.509 certificate to Base64 PEM format (.pem)"))
                        } label: {
                            Label(isPEM ? String(localized: "To DER") : String(localized: "To PEM"), systemImage: "arrow.left.arrow.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .notebook:
                        Button {
                            onRunFollowUp(String(localized: "Extract code cells from this Jupyter notebook into a clean .py script"))
                        } label: {
                            Label(String(localized: "To Python"), systemImage: "chevron.left.forwardslash.chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .email:
                        Button {
                            onRunFollowUp(String(localized: "Summarize this email & draft a ready-to-send reply with AI"))
                        } label: {
                            Label(String(localized: "AI Reply"), systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .mermaidDiagram:
                        Button {
                            onRunFollowUp(String(localized: "Explain this architecture flow step by step"))
                        } label: {
                            Label(String(localized: "Explain Flow"), systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .presentation:
                        Button {
                            onRunFollowUp(String(localized: "Export this PowerPoint presentation (.pptx) to widescreen PDF"))
                        } label: {
                            Label(String(localized: "To PDF"), systemImage: "doc.richtext")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .chordSheet:
                        Button {
                            onRunFollowUp(String(localized: "Render this ChordPro lead sheet into a printable PDF songbook with fretboard diagrams"))
                        } label: {
                            Label(String(localized: "Songbook PDF"), systemImage: "doc.richtext")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .mindMap:
                        Button {
                            onRunFollowUp(String(localized: "Convert this OPML mind map into a 16:9 PowerPoint presentation (.pptx)"))
                        } label: {
                            Label(String(localized: "To PPTX"), systemImage: "rectangle.on.rectangle.angled")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .bibliography:
                        let isRIS = file.fileExtension.lowercased() == "ris"
                        Button {
                            onRunFollowUp(isRIS
                                ? String(localized: "Convert this RIS reference library to BibTeX (.bib)")
                                : String(localized: "Convert this BibTeX library to APA Markdown references"))
                        } label: {
                            Label(isRIS ? String(localized: "To BibTeX") : String(localized: "APA List"), systemImage: "text.quote")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .networkTrace:
                        Button {
                            onRunFollowUp(String(localized: "Sanitize this HAR trace offline by redacting cookies, auth headers, and API tokens"))
                        } label: {
                            Label(String(localized: "Sanitize"), systemImage: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .iccProfile:
                        Button {
                            onRunFollowUp(String(localized: "Compute SHA-256 checksum for this file"))
                        } label: {
                            Label(String(localized: "Verify SHA-256"), systemImage: "checkmark.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .latexDoc:
                        Button {
                            onRunFollowUp(String(localized: "Typeset this LaTeX document (.tex) into a clean offline PDF"))
                        } label: {
                            Label(String(localized: "Typeset PDF"), systemImage: "doc.richtext")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .rssFeed:
                        Button {
                            onRunFollowUp(String(localized: "Convert this RSS / Atom feed into a clean Markdown reader digest"))
                        } label: {
                            Label(String(localized: "To Markdown"), systemImage: "doc.plaintext")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .subtitle:
                        Button {
                            onRunFollowUp(String(localized: "Create bilingual dual-language subtitles from this subtitle file"))
                        } label: {
                            Label(String(localized: "Bilingual"), systemImage: "globe")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .excalidraw:
                        Button {
                            onRunFollowUp(String(localized: "Render this Excalidraw diagram to a crisp PNG image"))
                        } label: {
                            Label(String(localized: "Export PNG"), systemImage: "photo")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .configSpec:
                        Button {
                            onRunFollowUp(String(localized: "Sanitize and redact API keys and secrets in this config offline"))
                        } label: {
                            Label(String(localized: "Redact Secrets"), systemImage: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .gcode:
                        Button {
                            onRunFollowUp(String(localized: "Audit this G-Code toolpath for filament usage, temperatures, and print time"))
                        } label: {
                            Label(String(localized: "Audit Print"), systemImage: "checkmark.seal")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .designTokens:
                        Button {
                            onRunFollowUp(String(localized: "Export these W3C Design Tokens as SwiftUI theme code"))
                        } label: {
                            Label(String(localized: "SwiftUI Code"), systemImage: "swift")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .lottie:
                        Button {
                            onCopyFileText()
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy JSON"), systemImage: copiedFeedback ? "checkmark" : "curlybraces")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .materialX:
                        Button {
                            onCopyFileText()
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy MTLX"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .cadDXF:
                        Button {
                            onCopyFileText()
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy DXF"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .graphql:
                        Button {
                            onCopyFileText()
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy SDL"), systemImage: copiedFeedback ? "checkmark" : "curlybraces")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .metalShader:
                        Button {
                            onCopyFileText()
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy Metal"), systemImage: copiedFeedback ? "checkmark" : "wand.and.rays")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                    case .archive:
                        Button {
                            onRunFollowUp(String(localized: "Extract all files from this ZIP archive"))
                        } label: {
                            Label("Extract", systemImage: "archivebox")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Extract all files from ZIP")

                    case .textData:
                        if isTabularData {
                            Button {
                                onRunFollowUp(String(localized: "Analyze this data and visualize top values as a bar chart PNG"))
                            } label: {
                                Label("Chart PNG", systemImage: "chart.bar.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Visualize data as a bar chart PNG")

                            Button(action: onCopyFileText) {
                                Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 32, height: 32)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy CSV to clipboard")
                        } else {
                            Button(action: onCopyFileText) {
                                HStack(spacing: 4) {
                                    Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                        .contentTransition(.symbolEffect(.replace))
                                    Text(copiedFeedback ? "Copied" : "Copy")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy text to clipboard")
                        }

                    default:
                        EmptyView()
                    }
                }
            }

            Spacer(minLength: 4)

            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if category == .pdf {
                        Button(action: printPDFFile) {
                            Image(systemName: "printer")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Print PDF")
                        .accessibilityLabel(Text("Print PDF"))
                    }

                    if category == .video && !isCompact {
                        Button {
                            onRunFollowUp(String(localized: "Extract MP3 audio from the video"))
                        } label: {
                            Image(systemName: "waveform")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Extract Audio (MP3)")
                        .accessibilityLabel(Text("Extract Audio (MP3)"))
                    }

                    if case .audio(let isRingtone) = category, !isRingtone && !isCompact {
                        Button {
                            onRunFollowUp(String(localized: "Render a waveform poster MP4 video"))
                        } label: {
                            Image(systemName: "waveform.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Create Waveform Video")
                        .accessibilityLabel(Text("Create Waveform Video"))
                    }

                    if category == .textData && extLower == "json" && !isCompact {
                        Button {
                            onRunFollowUp(String(localized: "Convert cleanly between CSV and formatted JSON"))
                        } label: {
                            Image(systemName: "tablecells")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Convert to CSV")
                        .accessibilityLabel(Text("Convert to CSV"))
                    }

                    if category == .textData && (extLower == "srt" || extLower == "vtt") && !isCompact {
                        Button {
                            onRunFollowUp(String(localized: "Strip timestamps into a clean text transcript"))
                        } label: {
                            Image(systemName: "text.alignleft")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Clean Transcript")
                        .accessibilityLabel(Text("Clean Transcript"))
                    }

                    #if os(iOS)
                    if case .image = category {
                        Button(action: onSaveToPhotos) {
                            Image(systemName: savedToPhotosFeedback ? "checkmark" : "photo.badge.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(savedToPhotosFeedback ? Color.green : Color.primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .accessibilityLabel(Text("Save to Photos"))
                    } else if category == .video && (extLower == "mp4" || extLower == "mov" || extLower == "m4v") {
                        Button(action: onSaveToPhotos) {
                            Image(systemName: savedToPhotosFeedback ? "checkmark" : "photo.badge.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(savedToPhotosFeedback ? Color.green : Color.primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .accessibilityLabel(Text("Save to Photos"))
                    }
                    #endif

                    if category == .calendar || category == .contact || category == .webpage {
                        Button {
                            if category == .webpage {
                                onCopyFileText()
                            } else {
                                let parts = [structuredPreview.title, structuredPreview.subtitle, structuredPreview.detail]
                                    .compactMap { $0 }
                                    .filter { !$0.isEmpty }
                                if !parts.isEmpty {
                                    onCopyRawText(parts.joined(separator: "\n"))
                                }
                            }
                        } label: {
                            Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(category == .webpage ? "Copy HTML" : "Copy details")
                        .accessibilityLabel(Text(category == .webpage ? "Copy HTML" : "Copy details"))
                    }

                    if category == .textData && isReadableTextDoc,
                       let readableText = structuredPreview.fullTextPreview, !readableText.isEmpty {
                        Button {
                            onToggleSpeakText(readableText)
                        } label: {
                            Image(systemName: isSpeakingText ? "stop.fill" : "speaker.wave.2")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isSpeakingText ? category.accentColor : .primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(isSpeakingText ? "Stop reading aloud" : "Read aloud")
                        .accessibilityLabel(Text(isSpeakingText ? "Stop reading aloud" : "Read aloud"))

                        #if canImport(Translation)
                        Button {
                            onTranslateText(readableText)
                        } label: {
                            Image(systemName: "translate")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 32, height: 32)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Translate with Apple Translation")
                        .accessibilityLabel(Text("Translate with Apple Translation"))
                        #endif
                    }

                    ShareLink(item: file.url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Share")

                    moreActionsMenu
                }
            }
        }
    }

    @ViewBuilder
    private var moreActionsMenu: some View {
        let menu = Menu {
            if category != .calendar && category != .contact && category != .webpage {
                Button(action: onContinueInStudio) {
                    Label("Continue in Studio", systemImage: "arrow.uturn.up")
                }
            }
            switch category {
            case .image:
                if imageFrameCount > 1 {
                    Button(action: onCopyImage) {
                        Label("Copy Image", systemImage: "doc.on.doc")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Extract key frames from this animated image as PNGs"))
                    } label: {
                        Label("Extract Frames (PNG)", systemImage: "photo.stack")
                    }
                } else if imageHasAlpha {
                    Button {
                        onRunFollowUp(String(localized: "Fit on a clean white 1:1 square"))
                    } label: {
                        Label("Fit on White 1:1", systemImage: "square.dashed")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Add a white die-cut sticker border to this PNG"))
                    } label: {
                        Label("Add Sticker Border", systemImage: "sparkles.rectangle.stack")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Generate a multi-size App Icon & Favicon ZIP"))
                    } label: {
                        Label("App Icon Set (ZIP)", systemImage: "app.badge")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Convert this image to WebP"))
                    } label: {
                        Label("Convert to WebP", systemImage: "arrow.triangle.2.circlepath")
                    }
                } else {
                    Button {
                        onRunFollowUp(String(localized: "Remove background as transparent PNG"))
                    } label: {
                        Label("Remove Background", systemImage: "person.and.background.dotted")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Separate each foreground subject into individual transparent PNGs"))
                    } label: {
                        Label("Separate Subjects (PNGs)", systemImage: "square.on.square.dashed")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Auto-level horizon and pro-enhance color & clarity"))
                    } label: {
                        Label("Pro Auto-Enhance", systemImage: "wand.and.stars")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Auto-trim uniform outer margins tightly around content"))
                    } label: {
                        Label("Auto-Trim Margins", systemImage: "crop")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Score photo aesthetics, composition, and quality with Vision"))
                    } label: {
                        Label("Vision Quality Score", systemImage: "sparkles.rectangle.stack")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Convert this document into clean structured Markdown"))
                    } label: {
                        Label("Document → Markdown", systemImage: "doc.richtext")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Remix this photo into an illustration with Image Playground"))
                    } label: {
                        Label("Remix with Image Playground", systemImage: "wand.and.stars")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Make photo privacy-safe: mosaic faces, redact text, and scrub GPS"))
                    } label: {
                        Label("Privacy Shield", systemImage: "hand.raised.shield")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Convert this image to WebP"))
                    } label: {
                        Label("Convert to WebP", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            case .video:
                Button {
                    onRunFollowUp(String(localized: "Extract MP3 audio from the video"))
                } label: {
                    Label("Extract Audio (MP3)", systemImage: "waveform")
                }
                Button {
                    onRunFollowUp(String(localized: "Generate subtitles and burn them onto the video"))
                } label: {
                    Label("Generate Subtitles", systemImage: "captions.bubble")
                }
                Button {
                    onRunFollowUp(String(localized: "Create bilingual dual-language SRT subtitles with Apple Translation"))
                } label: {
                    Label("Bilingual Subtitles (.srt)", systemImage: "translate")
                }
                Button {
                    onRunFollowUp(String(localized: "Reframe to 9:16 vertical with blurred background"))
                } label: {
                    Label("Reframe 9:16", systemImage: "rectangle.portrait")
                }
                Button {
                    onRunFollowUp(String(localized: "Compress this video under 10 MB for sharing"))
                } label: {
                    Label("Compress under 10 MB", systemImage: "arrow.down.right.and.arrow.up.left")
                }
            case .audio:
                Button {
                    onRunFollowUp(String(localized: "Analyze LUFS loudness, True Peak, and 3-band frequency spectrum"))
                } label: {
                    Label("Loudness & Spectrum", systemImage: "waveform.path.ecg")
                }
                Button {
                    onRunFollowUp(String(localized: "Enhance spoken voice clarity and filter background rumble"))
                } label: {
                    Label("Enhance Voice Clarity", systemImage: "waveform.badge.mic")
                }
                Button {
                    onRunFollowUp(String(localized: "Render a waveform poster MP4 video"))
                } label: {
                    Label("Create Waveform Video", systemImage: "waveform.circle")
                }
                Button {
                    onRunFollowUp(String(localized: "Transcribe speech and turn into structured meeting notes"))
                } label: {
                    Label("Transcribe & Summarize", systemImage: "text.quote")
                }
                Button {
                    onRunFollowUp(String(localized: "Trim silence and normalize audio loudness"))
                } label: {
                    Label("Clean & Normalize", systemImage: "slider.horizontal.3")
                }
                Button {
                    onRunFollowUp(String(localized: "Create a 30-second iPhone ringtone (.m4r)"))
                } label: {
                    Label("Create Ringtone (.m4r)", systemImage: "bell.badge.waveform")
                }
            case .pdf:
                if !pdfHasSelectableText {
                    Button {
                        onRunFollowUp(String(localized: "Make this scanned PDF text-searchable with Vision OCR"))
                    } label: {
                        Label("Make Searchable (OCR)", systemImage: "text.viewfinder")
                    }
                } else {
                    Button {
                        if let doc = PDFDocument(url: file.url),
                           let text = doc.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty {
                            onCopyRawText(text)
                        }
                    } label: {
                        Label("Copy PDF Text", systemImage: "doc.on.doc")
                    }
                }
                Button {
                    printPDFFile()
                } label: {
                    Label("Print PDF", systemImage: "printer")
                }
                Button {
                    onRunFollowUp(String(localized: "Compress this PDF to a smaller file size"))
                } label: {
                    Label("Compress PDF", systemImage: "arrow.down.right.and.arrow.up.left")
                }
                Button {
                    onRunFollowUp(String(localized: "Convert this PDF into eye-friendly Dark Mode"))
                } label: {
                    Label("Dark Mode PDF", systemImage: "moon.fill")
                }
                Button {
                    onRunFollowUp(String(localized: "Convert this document into clean structured Markdown"))
                } label: {
                    Label("Document → Markdown", systemImage: "doc.richtext")
                }
                Button {
                    onRunFollowUp(String(localized: "Extract semantic topics and search tags with Apple Intelligence"))
                } label: {
                    Label("Extract Topics & Tags", systemImage: "tag.fill")
                }
                Button {
                    onRunFollowUp(String(localized: "Convert every page of this PDF to PNG images"))
                } label: {
                    Label("Export Pages as PNG", systemImage: "photo.stack")
                }
            case .calendar:
                Button {
                    let parts = [structuredPreview.title, structuredPreview.subtitle, structuredPreview.detail]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        onCopyRawText(parts.joined(separator: "\n"))
                    }
                } label: {
                    Label("Copy Event Details", systemImage: "doc.on.doc")
                }
            case .contact:
                Button {
                    let parts = [structuredPreview.title, structuredPreview.subtitle, structuredPreview.detail]
                        .compactMap { $0 }
                        .filter { !$0.isEmpty }
                    if !parts.isEmpty {
                        onCopyRawText(parts.joined(separator: "\n"))
                    }
                } label: {
                    Label("Copy Contact Info", systemImage: "doc.on.doc")
                }
            case .webpage:
                Button(action: onCopyFileText) {
                    Label("Copy HTML", systemImage: "doc.on.doc")
                }
            case .archive:
                Button {
                    onRunFollowUp(String(localized: "List all files and sizes inside this ZIP archive"))
                } label: {
                    Label("Inspect Contents", systemImage: "list.bullet.rectangle")
                }
                Button {
                    onRunFollowUp(String(localized: "Compute SHA-256 checksum for this archive"))
                } label: {
                    Label("SHA-256 Checksum", systemImage: "checkmark.shield")
                }
            case .textData:
                let ext = file.fileExtension.lowercased()
                if ext == "srt" || ext == "vtt" {
                    Button {
                        onRunFollowUp(String(localized: "Create bilingual dual-language SRT subtitles with Apple Translation"))
                    } label: {
                        Label("Bilingual Subtitles (.srt)", systemImage: "translate")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Strip timestamps into a clean text transcript"))
                    } label: {
                        Label("Clean Transcript", systemImage: "text.alignleft")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Shift subtitle timing by +1.0 second to fix sync"))
                    } label: {
                        Label("Shift Timing (+1s)", systemImage: "clock.arrow.2.circlepath")
                    }
                } else if ext == "csv" || ext == "tsv" || ext == "json" {
                    Button {
                        onRunFollowUp(String(localized: "Analyze this data and visualize top values as a bar chart PNG"))
                    } label: {
                        Label("Visualize Chart PNG", systemImage: "chart.bar.fill")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Convert cleanly between CSV and formatted JSON"))
                    } label: {
                        Label(ext == "json" ? "Convert to CSV" : "Convert to JSON", systemImage: "arrow.left.arrow.right")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Redact emails, phone numbers, and personal info safely"))
                    } label: {
                        Label("Redact Personal Info", systemImage: "hand.raised.shield")
                    }
                } else {
                    Button {
                        onRunFollowUp(String(localized: "Summarize key points and save as a PDF report"))
                    } label: {
                        Label("Export as PDF", systemImage: "doc.richtext")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Turn this document into a 5-slide 16:9 presentation deck"))
                    } label: {
                        Label("Create Slide Deck", systemImage: "rectangle.on.rectangle.angled")
                    }
                    Button {
                        onRunFollowUp(String(localized: "Synthesize spoken voiceover audio (.m4a) from this text"))
                    } label: {
                        Label("Create Voiceover (.m4a)", systemImage: "waveform")
                    }
                }
            default:
                EmptyView()
            }
            Divider()
            Button(action: onPreview) {
                Label("Quick Look", systemImage: "eye")
            }
            #if os(macOS)
            if category != .calendar && category != .contact && category != .webpage {
                Button(action: onOpenWithSystemApp) {
                    Label("Open with Default App", systemImage: "arrow.up.forward.app")
                }
            }
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            #endif
        } label: {
            Image(systemName: "ellipsis")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 32, height: 32)
                .glassEffect(.regular.interactive(), in: Circle())
        }
        #if os(macOS)
        menu
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("More actions")
            .accessibilityLabel(Text("More actions"))
        #else
        menu
            .accessibilityLabel(Text("More actions"))
        #endif
    }
}

/// Interactive Liquid Glass output file row with clean typography, Quick Look tap, context menu, and Save/Share actions.
private struct StudioOutputFileRow: View {
    let file: StudioOutputFile
    let activeTint: Color
    var inputTotalBytes: Int64? = nil
    let sizeSavingsPercent: Int?
    var showsCardSurface: Bool = true
    var showsLabeledSaveButton: Bool = false
    var isPlayingInlineAudio: Bool = false
    var onToggleInlineAudio: (() -> Void)? = nil
    let onPreview: () -> Void
    let onExport: () -> Void
    var onCopyImage: (() -> Void)? = nil
    var onContinueInStudio: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var category: StudioOutputFileCategory {
        StudioOutputFileCategory.classify(url: file.url)
    }

    var body: some View {
        let badgeTint = category.accentColor
        HStack(spacing: 12) {
            Button(action: onPreview) {
                HStack(spacing: 12) {
                    ZStack {
                        StudioMediaThumbnailView(
                            url: file.url,
                            size: CGSize(width: 48, height: 48),
                            cornerRadius: 11,
                            accentTint: badgeTint
                        )

                        if isHovered {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(.black.opacity(0.30))
                                .overlay {
                                    Image(systemName: "eye.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                }
                                .transition(.opacity)
                        }
                    }
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.filename)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 6) {
                            Text(file.fileExtension)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(badgeTint)

                            if let bytes = file.sizeBytes {
                                Text("· \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            if let saved = sizeSavingsPercent, saved > 0 {
                                Text("↓ \(saved)%")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Quick Look preview")

            Spacer(minLength: 8)

            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if let onToggleInlineAudio {
                        Button(action: onToggleInlineAudio) {
                            Image(systemName: isPlayingInlineAudio ? "pause.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isPlayingInlineAudio ? Color.white : badgeTint)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 30, height: 30)
                                .background {
                                    if isPlayingInlineAudio {
                                        Circle().fill(badgeTint)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(isPlayingInlineAudio ? "Pause audio" : "Play audio")
                    }

                    Button(action: onExport) {
                        Image(systemName: "square.and.arrow.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 30, height: 30)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Save")

                    ShareLink(item: file.url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 30, height: 30)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Share")
                }
            }
        }
        .padding(showsCardSurface ? 10 : 4)
        .background {
            if showsCardSurface {
                LiquidGlassControlSurface(
                    cornerRadius: 14,
                    isHighlighted: isHovered,
                    accentTint: badgeTint
                )
            } else if isHovered {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(badgeTint.opacity(0.06))
            }
        }
        .draggable(file.url)
        .contextMenu {
            Button(action: onPreview) {
                Label("Quick Look", systemImage: "eye")
            }
            Button(action: onExport) {
                Label(category.primarySaveTitle, systemImage: "square.and.arrow.down")
            }
            if case .image = category, let onCopyImage {
                Button(action: onCopyImage) {
                    Label("Copy Image", systemImage: "doc.on.doc")
                }
            }
            if let onContinueInStudio {
                Button(action: onContinueInStudio) {
                    Label("Continue in Studio", systemImage: "arrow.uturn.up")
                }
            }
            #if os(macOS)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            #endif
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
        #endif
    }
}

/// Clean gallery tile for multi-file Studio outputs with Quick Look tap, drag, context menu, and Save/Share actions.
private struct StudioOutputGridTile: View {
    let file: StudioOutputFile
    let activeTint: Color
    let onPreview: () -> Void
    let onExport: () -> Void
    var onCopyImage: (() -> Void)? = nil
    var onContinueInStudio: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var category: StudioOutputFileCategory {
        StudioOutputFileCategory.classify(url: file.url)
    }

    var body: some View {
        let badgeTint = category.accentColor
        VStack(alignment: .leading, spacing: 7) {
            Button(action: onPreview) {
                ZStack(alignment: .bottomLeading) {
                    StudioMediaThumbnailView(
                        url: file.url,
                        size: CGSize(width: 140, height: 96),
                        cornerRadius: 12,
                        accentTint: badgeTint
                    )
                    .frame(maxWidth: .infinity)

                    Text(file.fileExtension)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(6)

                    if isHovered {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.black.opacity(0.24))
                            .overlay {
                                Image(systemName: "eye.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .transition(.opacity)
                    }
                }
                .frame(height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Quick Look: \(file.filename)")

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.filename)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let bytes = file.sizeBytes {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                Button(action: onExport) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 26, height: 26)
                        .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(TactileGlassButtonStyle())
                .help("Save")
            }
        }
        .padding(8)
        .background {
            LiquidGlassControlSurface(
                cornerRadius: 14,
                isHighlighted: isHovered,
                accentTint: badgeTint
            )
        }
        .draggable(file.url)
        .contextMenu {
            Button(action: onPreview) {
                Label("Quick Look", systemImage: "eye")
            }
            Button(action: onExport) {
                Label(category.primarySaveTitle, systemImage: "square.and.arrow.down")
            }
            if case .image = category, let onCopyImage {
                Button(action: onCopyImage) {
                    Label("Copy Image", systemImage: "doc.on.doc")
                }
            }
            if let onContinueInStudio {
                Button(action: onContinueInStudio) {
                    Label("Continue in Studio", systemImage: "arrow.uturn.up")
                }
            }
            #if os(macOS)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            } label: {
                Label("Reveal in Finder", systemImage: "folder")
            }
            #endif
        }
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isHovered = hovering
            }
        }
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
        let cardWidth: CGFloat = isCompact ? 104 : 116
        let thumbHeight: CGFloat = isCompact ? 62 : 68

        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                Button(action: onPreview) {
                    StudioMediaThumbnailView(
                        url: url,
                        size: CGSize(width: cardWidth, height: thumbHeight),
                        cornerRadius: 12,
                        accentTint: activeTint,
                        durationBadge: metadata?.durationText
                    )
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.02, pressedScale: 0.96))
                .help("Quick Look preview")

                HStack(alignment: .top) {
                    Text(formatLabel)
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .glassEffect(.regular, in: Capsule())

                    Spacer(minLength: 4)

                    if canRemove {
                        Button(action: onRemove) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 20, height: 20)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.08, pressedScale: 0.90))
                        #if os(macOS)
                        .opacity(isHovered ? 1 : 0)
                        .scaleEffect(isHovered ? 1 : 0.82)
                        #endif
                        .accessibilityLabel(Text("Remove \(url.lastPathComponent)"))
                    }
                }
                .padding(5)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let compactSpec {
                    Text(compactSpec)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: cardWidth)
        .scaleEffect(reduceMotion ? 1.0 : (isHovered ? 1.02 : 1.0))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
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
            .zip,
            .mpeg4Movie, .quickTimeMovie, .movie, .video, .gif,
            .png, .jpeg, .webP, .heic, .tiff, .image,
            .mp3, .mpeg4Audio, .wav, .aiff, .audio,
            .plainText, .utf8PlainText,
            .data, .item
        ]
        for ext in ["mkv", "webm", "avif", "flac", "opus", "srt", "vtt", "ass", "md", "m4r", "m4v", "ts", "avi", "flv", "wmv", "mxf", "3gp", "apng", "heif", "aac", "ogg", "caf", "ac3", "json", "yaml", "toml", "xml", "plist", "csv", "html", "ics", "vcf", "svg", "epub", "docx", "xlsx", "pptx", "cube", "usdz", "stl", "obj", "gpx", "mid", "midi", "ttf", "otf", "ttc", "ahap", "sqlite", "sqlite3", "db", "lrc", "ase", "gpl", "heics", "diff", "eml", "ipynb", "har", "dxf", "gcode", "pkpass", "apkg", "opml", "bib", "tex", "mmd", "rss"] {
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

// MARK: - On-Device Speech Read-Aloud Controller (AVSpeechSynthesizer)

@MainActor
@Observable
private final class StudioSpeechReadAloudController: NSObject, AVSpeechSynthesizerDelegate {
    var isSpeaking = false
    private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggleSpeak(_ text: String) {
        if isSpeaking || synthesizer.isSpeaking {
            stop()
            return
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: String(cleaned.prefix(4_000)))
        let langCode = StudioLanguageDetector.bcp47LanguageCode(for: cleaned)
        utterance.voice = AVSpeechSynthesisVoice(language: langCode)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.isSpeaking = false
        }
    }
}

// MARK: - Minimal Interactive Format-Adaptive Next-Step Pill

private struct StudioQuickFollowUpPill: View {
    let title: String
    let accentTint: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? accentTint : .secondary)
                    .offset(x: (!reduceMotion && isHovered) ? 1.5 : 0)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .glassEffect(
                isHovered
                    ? .regular.tint(accentTint.opacity(colorScheme == .dark ? 0.22 : 0.14)).interactive()
                    : .regular.interactive(),
                in: Capsule()
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isHovered
                                ? [accentTint.opacity(0.55), Color.white.opacity(colorScheme == .dark ? 0.26 : 0.62)]
                                : [Color.white.opacity(colorScheme == .dark ? 0.22 : 0.58), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isHovered ? 0.85 : 0.6
                    )
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.93))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.68)) {
                isHovered = hovering
            }
        }
        #endif
    }
}
