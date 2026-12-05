import AppIntents
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Observation
import PDFKit
import QuickLook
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

    #if os(iOS) && !targetEnvironment(macCatalyst)
    @AppStorage("StudioSiriTipVisibleV1") private var isSiriTipVisible = true
    #endif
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
    @Namespace private var executionStageNamespace
    @State private var isStepTraceExpanded = false
    @State private var selectedStepIndex: Int? = nil
    @State private var isLiveStreamExpanded = false
    @State private var isTextOutputExpanded = false
    @State private var prefersOutputGrid: Bool? = nil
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
        .sensoryFeedback(.selection, trigger: prefersOutputGrid)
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
            isStepTraceExpanded = false
            selectedStepIndex = nil
            isLiveStreamExpanded = false
            isTextOutputExpanded = false
            prefersOutputGrid = nil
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

            #if os(iOS) && !targetEnvironment(macCatalyst)
            SiriTipView(intent: RunStudioAgentIntent(), isVisible: $isSiriTipVisible)
                .siriTipViewStyle(.automatic)
                .frame(maxWidth: emptyDropCardMaxWidth)
            #endif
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
                    .id("studioResultCard")
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82), value: model.shouldDisplaySuggestions)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.isRunning)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: model.errorMessage)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: model.latestResult?.id)
        .onChange(of: model.isRunning) { _, running in
            if running {
                isPromptFocused = false
                selectedStepIndex = nil
                isStepTraceExpanded = false
                isLiveStreamExpanded = false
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

                runActionButton
            }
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

    private var executionActivityGlassCard: some View {
        let nodes = currentExecutionStepNodes
        let percentage = model.executionProgressPercentage
        let isCompletedBeat = model.executionPhase == .completed
        let headlineText = model.statusMessage ?? model.executionPhase.displayTitle
        let currentStepNumber = min(model.liveStepTrace.count + 1, max(model.estimatedTotalSteps, 1))
        let selectedNode: StudioExecutionStepNode? = selectedStepIndex.flatMap { idx in
            nodes.first(where: { $0.id == idx })
        }
        let intermediateURLs = model.liveIntermediateOutputURLs

        return LiquidGlassSurfaceCard(
            tint: isCompletedBeat ? .green : Self.studioPrimaryTint,
            secondaryTint: isCompletedBeat ? .mint : Self.studioSecondaryTint,
            cornerRadius: isCompact ? 22 : 24,
            contentPadding: isCompact ? 15 : 18,
            tracksPointerCatchlight: true
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                            if isStepTraceExpanded {
                                selectedStepIndex = nil
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            studioLiveStatusIcon

                            VStack(alignment: .leading, spacing: 2) {
                                Text(headlineText)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .contentTransition(.opacity)

                                if let started = model.executionStartedAt {
                                    TimelineView(.periodic(from: started, by: 0.2)) { timeline in
                                        let elapsed = max(0, timeline.date.timeIntervalSince(started))
                                        let progress = model.executionProgress
                                        let etaSuffix: String = {
                                            guard elapsed >= 2.0, progress >= 0.15, progress < 0.96 else { return "" }
                                            let remaining = max(1, Int((elapsed * (1.0 - progress) / progress).rounded()))
                                            guard remaining <= 600 else { return "" }
                                            return String(localized: " · ~\(remaining)s left")
                                        }()
                                        let stepMeta = model.estimatedTotalSteps > 1
                                            ? String(localized: "Step \(currentStepNumber) of \(model.estimatedTotalSteps) · \(String(format: "%.1fs", elapsed))") + etaSuffix
                                            : String(format: "%.1fs", elapsed) + etaSuffix
                                        Text(stepMeta)
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }

                            Spacer(minLength: 6)

                            Text("\(percentage)%")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(isCompletedBeat ? Color.green : activeTint)
                                .contentTransition(.numericText(countsDown: false))
                                .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: percentage)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(isStepTraceExpanded ? "Collapse execution details" : "Expand execution details"))

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                            if isStepTraceExpanded {
                                selectedStepIndex = nil
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isStepTraceExpanded ? 0 : -90))
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(isStepTraceExpanded ? "Hide details" : "Show details")
                    .accessibilityLabel(Text(isStepTraceExpanded ? "Hide details" : "Show details"))
                }

                ProgressView(value: model.executionProgress, total: 1.0)
                    .progressViewStyle(
                        ExactLinearProgressViewStyle(
                            tint: isCompletedBeat ? .green : Self.studioPrimaryTint,
                            secondaryTint: isCompletedBeat ? .mint : Self.studioSecondaryTint,
                            trackColor: Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)
                        )
                    )
                    .frame(height: 6)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: model.executionProgress)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                            if isStepTraceExpanded {
                                selectedStepIndex = nil
                            }
                        }
                    }

                if !isStepTraceExpanded && nodes.count >= 2 {
                    ScrollViewReader { scrollProxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            GlassEffectContainer(spacing: 6) {
                                HStack(spacing: 6) {
                                    ForEach(nodes) { node in
                                        executionStepPill(node, isSelected: selectedStepIndex == node.id)
                                            .id(node.id)
                                    }
                                }
                                .padding(.vertical, 1)
                            }
                            .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82), value: model.liveStepTrace.count)
                        }
                        .onChange(of: model.liveStepTrace.count) { _, newCount in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                scrollProxy.scrollTo(newCount, anchor: .center)
                            }
                        }
                    }

                    if let selectedNode {
                        executionStepCallout(selectedNode)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }

                if !intermediateURLs.isEmpty {
                    HStack(spacing: 8) {
                        Text("Ready")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)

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
                            Circle()
                                .fill(activeTint)
                                .frame(width: 6, height: 6)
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

                if isStepTraceExpanded && !nodes.isEmpty {
                    LiquidGlassHairlineDivider()

                    VStack(alignment: .leading, spacing: 10) {
                        if let plan = model.livePlanSummary, !plan.isEmpty {
                            Text(plan)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        ForEach(nodes) { node in
                            executionStepDetailRow(node)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: nodes.count)
                }
            }
        }
    }

    private var studioLiveStatusIcon: some View {
        let isCompletedBeat = model.executionPhase == .completed
        return Image(systemName: model.activeStepSymbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(isCompletedBeat ? Color.green : activeTint)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.pulse, options: .repeating, isActive: !isCompletedBeat && !reduceMotion)
            .frame(width: 24, height: 24)
    }

    private func executionStepPill(_ node: StudioExecutionStepNode, isSelected: Bool) -> some View {
        let iconName: String = switch node.state {
        case .completed: "checkmark.circle.fill"
        case .active: node.symbolName
        case .upcoming: "circle"
        }
        let iconColor: Color = switch node.state {
        case .completed: .green
        case .active: activeTint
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
            .background {
                if node.state == .active {
                    Capsule(style: .continuous)
                        .fill(activeTint.opacity(colorScheme == .dark ? (isSelected ? 0.26 : 0.19) : (isSelected ? 0.16 : 0.11)))
                        .matchedGeometryEffect(id: "studioMultiStepHighlight", in: executionStageNamespace)
                } else if isSelected {
                    Capsule(style: .continuous)
                        .fill(activeTint.opacity(colorScheme == .dark ? 0.24 : 0.14))
                } else if node.state == .completed {
                    Capsule(style: .continuous)
                        .fill(Color.green.opacity(colorScheme == .dark ? 0.14 : 0.09))
                } else {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? activeTint.opacity(0.55)
                            : (node.state == .active ? activeTint.opacity(0.28) : Color.clear),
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

    private var suggestionPromptsList: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !model.pinnedPrompts.isEmpty && !model.isFilteringSuggestionsWhileTyping && model.latestResult == nil {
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

    private func resultGlassCard(_ result: StudioExecutionResult) -> some View {
        let completedNodes = currentExecutionStepNodes
        let hasMultiStep = completedNodes.count >= 2
        let useGridLayout = prefersOutputGrid ?? (result.outputFiles.count >= 4)
        let historyIndex = model.resultHistory.firstIndex(where: { $0.id == result.id })
        let primaryCategory: StudioOutputFileCategory? = result.outputFiles.first.map {
            StudioOutputFileCategory.classify(url: $0.url)
        }
        let cardPrimaryTint: Color = primaryCategory?.accentColor ?? .green
        let cardSecondaryTint: Color = primaryCategory?.secondaryAccentColor ?? Self.studioSecondaryTint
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

        return LiquidGlassSurfaceCard(
            tint: cardPrimaryTint,
            secondaryTint: cardSecondaryTint,
            cornerRadius: isCompact ? 24 : 26,
            contentPadding: isCompact ? 15 : 20
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button {
                        guard !completedNodes.isEmpty else { return }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                            isStepTraceExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 9) {
                            ZStack {
                                Circle()
                                    .fill(Color.green.opacity(colorScheme == .dark ? 0.22 : 0.14))
                                    .frame(width: 26, height: 26)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.green)
                                    .symbolEffect(.bounce, value: result.id)
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(result.actionLabel)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    if let headerMetaText {
                                        Text(headerMetaText)
                                            .font(.caption2.weight(.medium).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                                            .lineLimit(1)
                                    }

                                    if hasMultiStep {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.tertiary)
                                            .rotationEffect(.degrees(isStepTraceExpanded ? 0 : -90))
                                    }
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
                            .buttonStyle(.plain)

                            Text("\(currentIndex + 1)/\(model.resultHistory.count)")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)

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
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 4)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                            model.dismissResult()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .accessibilityLabel(Text("Dismiss result"))
                }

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
                    .padding(10)
                    .background {
                        LiquidGlassControlSurface(cornerRadius: 14)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let textOutput = result.textOutput, !textOutput.isEmpty {
                    let isCodeLike = result.actionLabel.localizedCaseInsensitiveContains("SRT")
                        || result.actionLabel.localizedCaseInsensitiveContains("JSON")
                        || result.actionLabel.localizedCaseInsensitiveContains("CSV")
                    VStack(alignment: .leading, spacing: 10) {
                        ScrollView {
                            Text(textOutput)
                                .font(isCodeLike ? .system(.callout, design: .monospaced) : .callout)
                                .textSelection(.enabled)
                                .writingToolsBehavior(.complete)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: isTextOutputExpanded ? 380 : 184)
                        .padding(14)
                        .background {
                            LiquidGlassControlSurface(cornerRadius: 16)
                        }
                        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: isTextOutputExpanded)

                        HStack(spacing: 8) {
                            Text("\(textOutput.count.formatted()) chars")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())

                            if textOutput.count > 220 {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84)) {
                                        isTextOutputExpanded.toggle()
                                    }
                                } label: {
                                    Image(systemName: isTextOutputExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(isTextOutputExpanded ? "Shrink text" : "Expand text")
                                .accessibilityLabel(Text(isTextOutputExpanded ? "Shrink text" : "Expand text"))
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
                                        .padding(.vertical, 7)
                                        .background(
                                            LinearGradient(
                                                colors: copiedFeedback
                                                    ? [.green, .mint]
                                                    : [Self.studioPrimaryTint, Self.studioSecondaryTint],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            ),
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())

                                    Button {
                                        exportTextAsMarkdown(textOutput, title: result.actionLabel)
                                    } label: {
                                        Label("Save .md", systemImage: "square.and.arrow.down")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 7)
                                            .glassEffect(.regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                    .help("Save as Markdown file")

                                    ShareLink(item: textOutput) {
                                        Image(systemName: "square.and.arrow.up")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .frame(width: 30, height: 30)
                                            .glassEffect(.regular.interactive(), in: Circle())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                    .help("Share text")
                                }
                            }
                        }
                    }
                }

                if !result.outputFiles.isEmpty {
                    let sizeSavingsPercent: Int? = {
                        guard let delta = result.sizeDeltaPercentage, delta < 0 else {
                            return nil
                        }
                        return abs(delta)
                    }()

                    if result.outputFiles.count == 1, let singleFile = result.outputFiles.first {
                        StudioSingleOutputHeroCard(
                            file: singleFile,
                            isCompact: isCompact,
                            inputTotalBytes: sizeSavingsPercent != nil ? result.inputTotalBytes : nil,
                            sizeSavingsPercent: sizeSavingsPercent,
                            copiedFeedback: copiedFeedback,
                            onPreview: { previewURL = singleFile.url },
                            onExport: { prepareExport(for: singleFile) },
                            onCopyImage: { copyImageToClipboard(singleFile.url) },
                            onCopyFileText: { copyFileTextToClipboard(singleFile.url) },
                            onOpenWithSystemApp: { openOutputWithSystemApp(singleFile.url) },
                            onContinueInStudio: {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                    model.useOutputAsInput([singleFile.url])
                                }
                            }
                        )
                    } else {
                        VStack(spacing: 12) {
                            if useGridLayout {
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: isCompact ? 118 : 136), spacing: 10)],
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
                                ForEach(result.outputFiles) { file in
                                    StudioOutputFileRow(
                                        file: file,
                                        activeTint: activeTint,
                                        inputTotalBytes: nil,
                                        sizeSavingsPercent: nil,
                                        showsCardSurface: true,
                                        showsLabeledSaveButton: false,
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
                                .transition(.opacity)
                            }

                            LiquidGlassHairlineDivider()

                            HStack(spacing: 8) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                        prefersOutputGrid = !useGridLayout
                                    }
                                } label: {
                                    Image(systemName: useGridLayout ? "list.bullet" : "square.grid.2x2")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                        .frame(width: 30, height: 30)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(useGridLayout ? "Switch to list view" : "Switch to grid view")
                                .accessibilityLabel(Text(useGridLayout ? "Switch to list view" : "Switch to grid view"))

                                Text("\(result.outputFiles.count) files")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)

                                if let saved = sizeSavingsPercent, saved > 0 {
                                    Text("↓ \(saved)%")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Color.green.opacity(0.13), in: Capsule())
                                }

                                Spacer(minLength: 6)

                                GlassEffectContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                                                model.useOutputAsInput(result.outputFiles.map(\.url))
                                            }
                                        } label: {
                                            Label(isCompact ? "Continue" : "Continue in Studio", systemImage: "arrow.uturn.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 7)
                                                .glassEffect(.regular.interactive(), in: Capsule())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Use these output files as the next Studio input")

                                        Button {
                                            saveAllOutputsAsZIP(result.outputFiles)
                                        } label: {
                                            Label(
                                                isBundlingZIP ? "Zipping…" : "Save ZIP",
                                                systemImage: "doc.zipper"
                                            )
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 13)
                                            .padding(.vertical, 7)
                                            .background(
                                                LinearGradient(
                                                    colors: [Self.studioPrimaryTint, Self.studioSecondaryTint],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                in: Capsule()
                                            )
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .disabled(isBundlingZIP)

                                        ShareLink(items: result.outputFiles.map(\.url)) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .frame(width: 30, height: 30)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Share all files")
                                    }
                                }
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

// MARK: - Format-Adaptive Output Result Components

private enum StudioOutputFileCategory: Equatable {
    case image(hasAlphaPotential: Bool)
    case video
    case audio(isRingtone: Bool)
    case pdf
    case calendar
    case contact
    case webpage
    case textData
    case archive
    case generic

    static func classify(url: URL) -> StudioOutputFileCategory {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "png", "webp", "tiff", "tif", "heic", "heif", "avif":
            return .image(hasAlphaPotential: ext == "png" || ext == "webp" || ext == "tiff" || ext == "tif")
        case "jpg", "jpeg", "bmp", "gif":
            return .image(hasAlphaPotential: ext == "gif")
        case "mp4", "mov", "m4v", "mkv", "webm", "avi", "ts":
            return .video
        case "m4r":
            return .audio(isRingtone: true)
        case "mp3", "m4a", "wav", "aiff", "aif", "flac", "aac", "opus", "ogg", "caf":
            return .audio(isRingtone: false)
        case "pdf":
            return .pdf
        case "ics":
            return .calendar
        case "vcf":
            return .contact
        case "html", "htm":
            return .webpage
        case "txt", "md", "markdown", "srt", "vtt", "csv", "json", "xml", "rtf":
            return .textData
        case "zip":
            return .archive
        default:
            return .generic
        }
    }

    var accentColor: Color {
        switch self {
        case .image: return Color(red: 0.22, green: 0.62, blue: 0.98)
        case .video: return Color(red: 0.95, green: 0.42, blue: 0.24)
        case .audio: return Color(red: 0.92, green: 0.28, blue: 0.56)
        case .pdf: return Color(red: 0.92, green: 0.26, blue: 0.28)
        case .calendar: return Color(red: 0.96, green: 0.34, blue: 0.28)
        case .contact: return Color(red: 0.20, green: 0.72, blue: 0.56)
        case .webpage: return Color(red: 0.24, green: 0.52, blue: 0.96)
        case .textData: return Color(red: 0.48, green: 0.42, blue: 0.94)
        case .archive: return Color(red: 0.88, green: 0.58, blue: 0.16)
        case .generic: return StudioWorkspaceView.studioPrimaryTint
        }
    }

    var secondaryAccentColor: Color {
        switch self {
        case .image: return .cyan
        case .video: return StudioWorkspaceView.studioSecondaryTint
        case .audio: return .purple
        case .pdf: return .orange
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
        case .calendar: return "calendar.badge.plus"
        case .contact: return "person.crop.circle.badge.plus"
        case .webpage: return "safari.fill"
        case .textData: return "doc.text.fill"
        case .archive: return "doc.zipper"
        case .generic: return "doc.fill"
        }
    }

    var primarySaveTitle: String {
        switch self {
        case .image: return String(localized: "Save Image")
        case .video: return String(localized: "Save Video")
        case .audio(let isRingtone):
            return isRingtone ? String(localized: "Save Ringtone") : String(localized: "Save Audio")
        case .pdf: return String(localized: "Save PDF")
        case .archive: return String(localized: "Save ZIP")
        case .calendar, .contact, .webpage, .textData, .generic:
            return String(localized: "Save")
        }
    }

    var systemOpenActionTitle: String? {
        switch self {
        case .calendar: return String(localized: "Add to Calendar")
        case .contact: return String(localized: "Add to Contacts")
        case .webpage: return String(localized: "Open in Browser")
        default: return nil
        }
    }

    var systemOpenActionSymbol: String? {
        switch self {
        case .calendar: return "calendar.badge.plus"
        case .contact: return "person.crop.circle.badge.plus"
        case .webpage: return "safari"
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

/// Lightweight inline AVAudioPlayer controller for immediate audio/ringtone playback inside the result card.
@MainActor
@Observable
private final class StudioInlineAudioPlayerController: NSObject, AVAudioPlayerDelegate {
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 0
    var loadedURL: URL?

    private var player: AVAudioPlayer?
    private var progressTask: Task<Void, Never>?

    func load(url: URL) {
        if loadedURL == url, player != nil { return }
        stop()
        loadedURL = url
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            player = newPlayer
            duration = max(newPlayer.duration, 0)
            currentTime = 0
        } catch {
            player = nil
            duration = 0
            currentTime = 0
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

    func seek(to time: Double) {
        guard let player else { return }
        let clamped = min(max(time, 0), max(player.duration, 0))
        player.currentTime = clamped
        currentTime = clamped
    }

    func stop() {
        progressTask?.cancel()
        progressTask = nil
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
                try? await Task.sleep(for: .milliseconds(80))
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

    static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

/// Format-adaptive single-output hero showcase with tailored preview stage, rich metadata pills,
/// and contextual primary/secondary action buttons for each file type.
private struct StudioSingleOutputHeroCard: View {
    let file: StudioOutputFile
    let isCompact: Bool
    let inputTotalBytes: Int64?
    let sizeSavingsPercent: Int?
    let copiedFeedback: Bool
    let onPreview: () -> Void
    let onExport: () -> Void
    let onCopyImage: () -> Void
    let onCopyFileText: () -> Void
    let onOpenWithSystemApp: () -> Void
    let onContinueInStudio: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var metadata: FileRowMetadataLoader.SourceMetadata?
    @State private var heroThumbnail: CGImage?
    @State private var pdfPageCount: Int?
    @State private var textLineCount: Int?
    @State private var isPreviewHovered = false
    @State private var audioController = StudioInlineAudioPlayerController()

    private var category: StudioOutputFileCategory {
        StudioOutputFileCategory.classify(url: file.url)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            previewStage

            VStack(alignment: .leading, spacing: 7) {
                Text(file.filename)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .textSelection(.enabled)

                metadataPillsRow
            }

            LiquidGlassHairlineDivider()

            actionBar
        }
        .draggable(file.url)
        .task(id: file.url) {
            metadata = await FileRowMetadataLoader.loadSourceMetadata(for: file.url)
            let cat = StudioOutputFileCategory.classify(url: file.url)
            switch cat {
            case .audio:
                audioController.load(url: file.url)
            case .pdf:
                pdfPageCount = await Task.detached(priority: .utility) {
                    PDFDocument(url: file.url)?.pageCount
                }.value
                await loadHeroThumbnail(targetSize: CGSize(width: 240, height: 320))
            case .image, .video:
                await loadHeroThumbnail(targetSize: CGSize(width: 560, height: 340))
            case .textData:
                textLineCount = await Task.detached(priority: .utility) {
                    guard let data = try? Data(contentsOf: file.url) else { return nil }
                    let text = StudioAdvancedEngines.decodeTextData(data)
                    guard !text.isEmpty else { return nil }
                    return text.components(separatedBy: .newlines).count
                }.value
            default:
                break
            }
        }
        .onDisappear {
            audioController.stop()
        }
    }

    private func loadHeroThumbnail(targetSize: CGSize) async {
        let scale = max(displayScale, 2)
        if let cached = QuickLookThumbnailProviderService.shared.cachedThumbnail(
            for: file.url,
            size: targetSize,
            scale: scale
        ) {
            heroThumbnail = cached
            return
        }
        heroThumbnail = await QuickLookThumbnailProviderService.shared.makeThumbnail(
            for: file.url,
            size: targetSize,
            scale: scale
        )
    }

    @ViewBuilder
    private var previewStage: some View {
        switch category {
        case .image(let hasAlphaPotential):
            imageHeroStage(hasAlphaPotential: hasAlphaPotential)
        case .video:
            videoHeroStage
        case .audio(let isRingtone):
            audioHeroStage(isRingtone: isRingtone)
        case .pdf:
            pdfHeroStage
        case .calendar, .contact, .webpage, .textData, .archive, .generic:
            emblemHeroStage
        }
    }

    private func imageHeroStage(hasAlphaPotential: Bool) -> some View {
        Button(action: onPreview) {
            ZStack {
                if hasAlphaPotential {
                    StudioTransparencyCheckerboard(squareSize: 11)
                } else {
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [category.accentColor.opacity(0.14), Color.black.opacity(0.28)]
                            : [category.accentColor.opacity(0.08), Color.black.opacity(0.03)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                if let heroThumbnail {
                    Image(decorative: heroThumbnail, scale: displayScale)
                        .resizable()
                        .scaledToFit()
                        .padding(8)
                } else {
                    Image(systemName: category.symbolName)
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(category.accentColor)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 188 : 228)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Quick Look")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.black.opacity(isPreviewHovered ? 0.68 : 0.48), in: Capsule())
                .padding(10)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.08),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.005, pressedScale: 0.99))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isPreviewHovered = hovering
            }
        }
        #endif
        .help("Quick Look preview")
    }

    private var videoHeroStage: some View {
        Button(action: onPreview) {
            ZStack {
                if let heroThumbnail {
                    Image(decorative: heroThumbnail, scale: displayScale)
                        .resizable()
                        .scaledToFill()
                } else {
                    LinearGradient(
                        colors: [
                            category.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.18),
                            category.secondaryAccentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.36)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 54, height: 54)
                        .overlay {
                            Circle()
                                .strokeBorder(.white.opacity(0.45), lineWidth: 1)
                        }
                        .shadow(color: .black.opacity(0.28), radius: 12, y: 4)

                    Image(systemName: "play.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: 1.5)
                }
                .scaleEffect(isPreviewHovered ? 1.08 : 1.0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 186 : 222)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if let durationText = metadata?.durationText, !durationText.isEmpty {
                    Text(durationText)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.62), in: Capsule())
                        .padding(10)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.08),
                        lineWidth: 1
                    )
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.005, pressedScale: 0.99))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                isPreviewHovered = hovering
            }
        }
        #endif
        .help("Play video preview")
    }

    private func audioHeroStage(isRingtone: Bool) -> some View {
        HStack(spacing: 14) {
            Button {
                audioController.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [category.accentColor, category.secondaryAccentColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)
                        .shadow(color: category.accentColor.opacity(0.32), radius: 10, y: 4)

                    Image(systemName: audioController.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: audioController.isPlaying ? 0 : 1.5)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.94))
            .accessibilityLabel(Text(audioController.isPlaying ? "Pause audio" : "Play audio"))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: category.symbolName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(category.accentColor)
                        .symbolEffect(.variableColor.iterative, isActive: audioController.isPlaying && !reduceMotion)

                    Text(isRingtone ? "iPhone Ringtone Preview" : "Audio Preview")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    Text("\(StudioInlineAudioPlayerController.formatClock(audioController.currentTime)) / \(StudioInlineAudioPlayerController.formatClock(audioController.duration))")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Slider(
                    value: Binding(
                        get: { audioController.currentTime },
                        set: { audioController.seek(to: $0) }
                    ),
                    in: 0...max(audioController.duration, 0.1)
                )
                .tint(category.accentColor)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, accentTint: category.accentColor)
        }
    }

    private var pdfHeroStage: some View {
        Button(action: onPreview) {
            HStack(spacing: 16) {
                ZStack {
                    if let heroThumbnail {
                        Image(decorative: heroThumbnail, scale: displayScale)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.14), radius: 10, y: 4)
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(category.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12))
                            .overlay {
                                Image(systemName: "doc.richtext.fill")
                                    .font(.system(size: 32, weight: .semibold))
                                    .foregroundStyle(category.accentColor)
                            }
                    }
                }
                .frame(width: isCompact ? 86 : 104, height: isCompact ? 114 : 138)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.richtext.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(category.accentColor)
                        Text("PDF Document")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(category.accentColor)
                    }

                    if let pdfPageCount {
                        Text(pdfPageCount == 1 ? "1 page ready to view or export" : "\(pdfPageCount) pages ready to view or export")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    } else {
                        Text("Tap to inspect with Quick Look")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                    }

                    Text("Drag this card anywhere to drop the PDF directly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)
            }
            .padding(14)
            .background {
                LiquidGlassControlSurface(
                    cornerRadius: 16,
                    isHighlighted: isPreviewHovered,
                    accentTint: category.accentColor
                )
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.005, pressedScale: 0.99))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isPreviewHovered = hovering
            }
        }
        #endif
        .help("Preview PDF in Quick Look")
    }

    private var emblemHeroStage: some View {
        let subtitle: String = switch category {
        case .calendar:
            String(localized: "Calendar event file (.ics) ready to add to Apple Calendar")
        case .contact:
            String(localized: "vCard contact (.vcf) ready to add to Apple Contacts")
        case .webpage:
            String(localized: "Standalone HTML document ready to open in your browser")
        case .textData:
            textLineCount.map { String(localized: "\($0) lines · tap to preview or copy text") }
                ?? String(localized: "Text file ready to preview, copy, or save")
        case .archive:
            String(localized: "Compressed ZIP archive ready to save or share")
        default:
            String(localized: "Output file ready to preview, save, or share")
        }

        return Button(action: onPreview) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    category.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16),
                                    category.secondaryAccentColor.opacity(colorScheme == .dark ? 0.18 : 0.10)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 56, height: 56)

                    Image(systemName: category.symbolName)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(category.accentColor)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(file.fileExtension)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(category.accentColor)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)

                Image(systemName: "eye")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background {
                LiquidGlassControlSurface(
                    cornerRadius: 16,
                    isHighlighted: isPreviewHovered,
                    accentTint: category.accentColor
                )
            }
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.005, pressedScale: 0.99))
        #if os(macOS)
        .onHover { hovering in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                isPreviewHovered = hovering
            }
        }
        #endif
    }

    private var metadataPillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text(file.fileExtension)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(category.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(category.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13), in: Capsule())

                if let dims = metadata?.dimensionsText, !dims.isEmpty {
                    Text(dims)
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                }

                if let durationText = metadata?.durationText, !durationText.isEmpty {
                    Text(durationText)
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                }

                if let pdfPageCount {
                    Text(pdfPageCount == 1 ? "1 page" : "\(pdfPageCount) pages")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                }

                if let textLineCount {
                    Text("\(textLineCount) lines")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                }

                if let bytes = file.sizeBytes {
                    let sizeLabel: String = {
                        if let inputBytes = inputTotalBytes, inputBytes > bytes {
                            return "\(ByteCountFormatter.string(fromByteCount: inputBytes, countStyle: .file)) → \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
                        }
                        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                    }()
                    Text(sizeLabel)
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
                }

                if let saved = sizeSavingsPercent, saved > 0 {
                    Text("↓ \(saved)%")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(colorScheme == .dark ? 0.20 : 0.13), in: Capsule())
                }
            }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 8) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if let openTitle = category.systemOpenActionTitle,
                       let openSymbol = category.systemOpenActionSymbol {
                        Button(action: onOpenWithSystemApp) {
                            Label(openTitle, systemImage: openSymbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    LinearGradient(
                                        colors: [category.accentColor, category.secondaryAccentColor],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button(action: onExport) {
                            Label("Save", systemImage: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    } else {
                        Button(action: onExport) {
                            Label(category.primarySaveTitle, systemImage: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(
                                    LinearGradient(
                                        colors: [category.accentColor, category.secondaryAccentColor],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    switch category {
                    case .image:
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
                            .padding(.vertical, 8)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Copy image to clipboard")

                    case .video:
                        Button(action: onPreview) {
                            Label("Play", systemImage: "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Play video in Quick Look")

                    case .pdf:
                        Button(action: onPreview) {
                            Label("Preview", systemImage: "eye")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Preview PDF")

                    case .textData:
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
                            .padding(.vertical, 8)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Copy file text to clipboard")

                    default:
                        EmptyView()
                    }
                }
            }

            Spacer(minLength: 4)

            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if category != .calendar && category != .contact && category != .webpage {
                        Button(action: onContinueInStudio) {
                            if isCompact {
                                Image(systemName: "arrow.uturn.up")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 32, height: 32)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            } else {
                                Label("Continue", systemImage: "arrow.uturn.up")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Use this output as the next Studio input")
                    }

                    #if os(macOS)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    } label: {
                        Image(systemName: "folder")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Reveal in Finder")
                    .accessibilityLabel(Text("Reveal in Finder"))
                    #endif

                    ShareLink(item: file.url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help("Share")
                }
            }
        }
    }
}

/// Interactive Liquid Glass output file row with format-color-coded badge, Quick Look tap, context menu, and Save/Share actions.
private struct StudioOutputFileRow: View {
    let file: StudioOutputFile
    let activeTint: Color
    var inputTotalBytes: Int64? = nil
    let sizeSavingsPercent: Int?
    var showsCardSurface: Bool = true
    var showsLabeledSaveButton: Bool = false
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
                            size: CGSize(width: 52, height: 52),
                            cornerRadius: 12,
                            accentTint: badgeTint
                        )

                        if isHovered {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(.black.opacity(0.32))
                                .overlay {
                                    Image(systemName: "eye.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                }
                                .transition(.opacity)
                        }
                    }
                    .frame(width: 52, height: 52)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.filename)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text(file.fileExtension)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(badgeTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(badgeTint.opacity(0.14), in: Capsule())

                            if let bytes = file.sizeBytes {
                                if let inputBytes = inputTotalBytes, inputBytes > bytes {
                                    Text("\(ByteCountFormatter.string(fromByteCount: inputBytes, countStyle: .file)) → \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                } else {
                                    Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if let saved = sizeSavingsPercent, saved > 0 {
                                Text("↓ \(saved)%")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.green)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Color.green.opacity(0.13), in: Capsule())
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
                    Button(action: onExport) {
                        if showsLabeledSaveButton {
                            Label("Save", systemImage: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(badgeTint)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        } else {
                            Image(systemName: "square.and.arrow.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(badgeTint)
                                .frame(width: 30, height: 30)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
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
                    cornerRadius: 16,
                    isHighlighted: isHovered,
                    accentTint: badgeTint
                )
            } else if isHovered {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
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

/// Compact visual grid tile for multi-file Studio outputs with format-color-coded badge, Quick Look tap, drag, context menu, and Save/Share actions.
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
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onPreview) {
                ZStack(alignment: .topLeading) {
                    StudioMediaThumbnailView(
                        url: file.url,
                        size: CGSize(width: 118, height: 80),
                        cornerRadius: 11,
                        accentTint: badgeTint
                    )
                    .frame(maxWidth: .infinity)

                    Text(file.fileExtension)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(badgeTint.opacity(0.86), in: Capsule())
                        .padding(6)

                    if isHovered {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(.black.opacity(0.28))
                            .overlay {
                                Image(systemName: "eye.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .transition(.opacity)
                    }
                }
                .frame(height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Quick Look: \(file.filename)")

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.filename)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let bytes = file.sizeBytes {
                        Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        Button(action: onExport) {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(badgeTint)
                                .frame(width: 24, height: 24)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Save")

                        ShareLink(item: file.url) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 24, height: 24)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Share")
                    }
                }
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
