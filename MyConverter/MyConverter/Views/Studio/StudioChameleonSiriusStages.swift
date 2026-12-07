import AVFoundation
import AVKit
import Charts
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Private Cross-Platform Helpers

private func siriusColor(hex: String, fallback: Color = .blue) -> Color {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private func siriusImage(fromBase64 base64: String?) -> Image? {
    guard let base64, let data = Data(base64Encoded: base64) else { return nil }
    #if os(macOS)
    guard let ns = NSImage(data: data) else { return nil }
    return Image(nsImage: ns)
    #else
    guard let ui = UIImage(data: data) else { return nil }
    return Image(uiImage: ui)
    #endif
}

private func siriusFormatNum(_ value: Double?) -> String {
    guard let v = value, v.isFinite else { return "—" }
    if abs(v) >= 1_000_000 {
        return String(format: "%.2fM", v / 1_000_000)
    }
    if abs(v) >= 10_000 {
        return String(format: "%.1fk", v / 1_000)
    }
    if v.rounded() == v {
        return Int64(v).formatted()
    }
    return String(format: "%.3g", v)
}

@MainActor
@Observable
private final class SiriusInlineAudioAuditioner {
    var isPlaying = false
    var activeURL: URL?
    var currentSeconds: Double = 0
    var durationSeconds: Double = 0

    private var player: AVAudioPlayer?
    private var timer: Timer?

    func play(url: URL, at seconds: Double = 0) {
        if activeURL == url, let existing = player {
            if abs(existing.currentTime - seconds) < 0.4 && existing.isPlaying {
                stop()
                return
            }
            existing.currentTime = max(0, min(existing.duration, seconds))
            existing.play()
            isPlaying = true
            startTimer()
            return
        }
        stop()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.prepareToPlay()
        p.currentTime = max(0, min(p.duration, seconds))
        p.play()
        player = p
        activeURL = url
        durationSeconds = p.duration
        currentSeconds = p.currentTime
        isPlaying = true
        startTimer()
    }

    func toggle(url: URL) {
        if activeURL == url, isPlaying {
            stop()
        } else {
            play(url: url, at: 0)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        player = nil
        isPlaying = false
        currentSeconds = 0
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let p = self.player else { return }
                if p.isPlaying {
                    self.currentSeconds = p.currentTime
                } else {
                    self.isPlaying = false
                    self.timer?.invalidate()
                }
            }
        }
    }
}

// MARK: - Studio Sirius Liquid Glass Progress Rail (Milestone-Aware & Tactile)

/// Ultra-simple, interactive Liquid Glass progress rail with frosted milestone beads,
/// a travelling specular wave, cross-platform hover/drag scrubbing with milestone haptic ticks,
/// contextual Apple framework whisper capsule, and optional 1-line OS 27 reasoning whisper.
struct StudioSiriusLiquidProgressRail: View {
    let progress: Double
    let phase: StudioExecutionPhase
    let statusMessage: String?
    let milestones: [String]
    let reasoningWhisper: String?
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool
    let onTapRail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inspectFraction: Double? = nil
    @State private var lastMilestoneTickIndex: Int? = nil
    @State private var isDragging = false
    @State private var isPressed = false
    @State private var touchTick: Int = 0

    private var resolvedMilestones: [String] {
        if milestones.count >= 2 {
            return Array(milestones.prefix(6))
        }
        return [
            String(localized: "Understand"),
            String(localized: "Plan"),
            String(localized: "Inspect"),
            String(localized: "Execute"),
            String(localized: "Polish")
        ]
    }

    private var activeEngineBadge: (label: String, symbol: String) {
        if isCompleted {
            return (String(localized: "Ready"), "checkmark.seal.fill")
        }
        let msg = (statusMessage ?? "").lowercased()
        if msg.contains("javascript") || msg.contains("sandbox") || msg.contains("code forge") || msg.contains("코드 포지") || msg.contains("샌드박스") {
            return ("JavaScriptCore", "chevron.left.forwardslash.chevron.right")
        }
        if msg.contains("tabulardata") || msg.contains("datascope") || msg.contains("dataframe") || msg.contains("correlation") || msg.contains("데이터스코프") || msg.contains("상관관계") {
            return ("TabularData · vDSP", "tablecells.badge.ellipsis")
        }
        if msg.contains("mediaintelligence") || msg.contains("face cast") || msg.contains("facegroup") || msg.contains("인물 그룹") || msg.contains("페이스 캐스트") {
            return ("MediaIntelligence 27", "person.2.crop.square.stack")
        }
        if msg.contains("highlight") || msg.contains("keyframe") || msg.contains("하이라이트") || msg.contains("키프레임") {
            return ("MediaIntelligence 27", "sparkles.tv")
        }
        if msg.contains("shazam") || msg.contains("fingerprint") || msg.contains("acoustic id") || msg.contains("음향 지문") || msg.contains("어쿠스틱") {
            return ("ShazamKit · vDSP", "shazam.logo.fill")
        }
        if msg.contains("smudge") || msg.contains("burst") || msg.contains("lens") {
            return ("Vision 26 · Optics", "camera.aperture")
        }
        if msg.contains("soundanalysis") || msg.contains("sound event") || msg.contains("radar") || msg.contains("소리") {
            return ("SoundAnalysis", "waveform.badge.magnifyingglass")
        }
        if msg.contains("embedding") || msg.contains("semantic") || msg.contains("atlas") || msg.contains("의미") {
            return ("NLEmbedding", "point.3.connected.trianglepath.dotted")
        }
        if msg.contains("privacy") || msg.contains("forensic") || msg.contains("exif") || msg.contains("gps") || msg.contains("프라이버시") {
            return ("ImageIO · CryptoKit", "lock.shield")
        }
        if msg.contains("hook") || msg.contains("pacing") || msg.contains("video") || msg.contains("frame") || msg.contains("영상") {
            return ("AVFoundation · Vision", "film")
        }
        if msg.contains("vision") || msg.contains("ocr") || msg.contains("saliency") || msg.contains("aesthetics") {
            return ("Apple Vision", "eye")
        }
        if msg.contains("vdsp") || msg.contains("fft") || msg.contains("lufs") || msg.contains("eq") || msg.contains("tempo") {
            return ("Accelerate vDSP", "waveform.path.ecg")
        }
        if msg.contains("naturallanguage") || msg.contains("tone") || msg.contains("sentiment") || msg.contains("tag") {
            return ("NaturalLanguage", "text.magnifyingglass")
        }
        if msg.contains("translat") || msg.contains("번역") {
            return ("Apple Translation", "translate")
        }
        if msg.contains("metal") || msg.contains("shader") || msg.contains("lut") || msg.contains("coreimage") {
            return ("Metal · CoreImage", "sparkles.rectangle.stack")
        }
        if msg.contains("pdf") {
            return ("PDFKit · Vision", "doc.richtext")
        }
        if let whisper = reasoningWhisper, whisper.localizedCaseInsensitiveContains("vision 27") {
            return ("FoundationModels Vision", "eye.circle.fill")
        }
        switch phase {
        case .understanding:
            return ("Apple Intelligence", "sparkles")
        case .planning:
            return ("Foundation Models", "cpu")
        case .inspecting:
            return ("Vision · Media Probe", "eye")
        case .executing:
            return ("Apple Silicon Native", "bolt.fill")
        case .synthesizing:
            return ("Liquid Glass Stage", "wand.and.stars")
        case .completed:
            return (String(localized: "Ready"), "checkmark.seal.fill")
        }
    }

    var body: some View {
        let clamped = min(max(isCompleted ? 1.0 : progress, 0.045), 1.0)
        let isActiveGlow = isPressed || isDragging || inspectFraction != nil
        let marks = resolvedMilestones
        let nodeCount = marks.count

        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let fillW = max(16, w * clamped)

                ZStack(alignment: .leading) {
                    // Optical frosted glass track
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.065))
                        .overlay {
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(colorScheme == .dark ? 0.20 : 0.62),
                                            Color.white.opacity(colorScheme == .dark ? 0.05 : 0.18)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.75
                                )
                        }

                    // Liquid refractive fill capsule with flowing specular sheen
                    ZStack(alignment: .leading) {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: isCompleted
                                        ? [Color.green.opacity(0.92), Color.mint, Color.green]
                                        : [primaryTint.opacity(0.92), secondaryTint.opacity(0.95), primaryTint],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )

                        if !reduceMotion && !isCompleted {
                            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                                let t = timeline.date.timeIntervalSinceReferenceDate
                                let cycle = (t.truncatingRemainder(dividingBy: 1.9)) / 1.9
                                let sweepX = (cycle * 1.6 - 0.3) * fillW
                                Capsule(style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                Color.white.opacity(colorScheme == .dark ? 0.45 : 0.68),
                                                .clear
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(28, fillW * 0.36))
                                    .offset(x: sweepX)
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .frame(width: fillW)
                    .clipShape(Capsule(style: .continuous))
                    .overlay(alignment: .top) {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.68), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(height: 3.0)
                            .padding(.horizontal, 3)
                            .padding(.top, 1)
                            .frame(width: fillW)
                    }
                    .shadow(
                        color: (isCompleted ? Color.green : primaryTint)
                            .opacity(colorScheme == .dark ? (isActiveGlow ? 0.72 : 0.48) : (isActiveGlow ? 0.46 : 0.28)),
                        radius: isActiveGlow ? 11 : 6,
                        y: 1
                    )

                    // Subtle frosted milestone glass beads along the rail
                    if nodeCount >= 2 {
                        ForEach(1..<nodeCount, id: \.self) { idx in
                            let posFrac = Double(idx) / Double(nodeCount)
                            let passed = clamped >= posFrac - 0.01
                            let isNearInspect = inspectFraction.map { abs($0 - posFrac) < 0.09 } ?? false
                            Circle()
                                .fill(
                                    passed
                                        ? Color.white.opacity(colorScheme == .dark ? 0.72 : 0.88)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.16)
                                )
                                .frame(width: isNearInspect ? 5.5 : 3.2, height: isNearInspect ? 5.5 : 3.2)
                                .position(x: w * posFrac, y: geo.size.height / 2)
                                .allowsHitTesting(false)
                        }
                    }

                    // Leading-edge refractive glass droplet bead
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    .white,
                                    Color.white.opacity(0.88),
                                    (isCompleted ? Color.green : primaryTint).opacity(0.85)
                                ],
                                center: UnitPoint(x: 0.34, y: 0.30),
                                startRadius: 0.4,
                                endRadius: 6.5
                            )
                        )
                        .frame(width: isActiveGlow ? 13 : 9.5, height: isActiveGlow ? 13 : 9.5)
                        .shadow(color: (isCompleted ? Color.green : primaryTint).opacity(0.78), radius: isActiveGlow ? 8 : 5)
                        .offset(x: max(2, fillW - (isActiveGlow ? 7.5 : 6.0)))

                    // Interactive hover / touch-drag caustic lens bead
                    if let frac = inspectFraction {
                        let hx = min(max(w * frac, 10), w - 10)
                        Capsule(style: .continuous)
                            .fill(Color.white.opacity(colorScheme == .dark ? 0.54 : 0.76))
                            .frame(width: isDragging ? 32 : 22, height: 8)
                            .blur(radius: 4.5)
                            .position(x: hx, y: geo.size.height / 2)
                            .allowsHitTesting(false)
                    }
                }
                .scaleEffect(y: (isPressed || isDragging) ? 1.28 : (inspectFraction != nil ? 1.12 : 1.0))
                .contentShape(Rectangle().inset(by: -9))
                .onContinuousHover(coordinateSpace: .local) { hoverPhase in
                    switch hoverPhase {
                    case .active(let pt):
                        let frac = min(max(pt.x / w, 0), 1)
                        inspectFraction = frac
                    case .ended:
                        if !isDragging {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                inspectFraction = nil
                                lastMilestoneTickIndex = nil
                            }
                        }
                    }
                }
                .highPriorityGesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            let frac = min(max(value.location.x / w, 0), 1)
                            if !isDragging {
                                isDragging = true
                                touchTick += 1
                            }
                            let mIdx = min(max(0, Int(frac * Double(nodeCount))), max(0, nodeCount - 1))
                            if lastMilestoneTickIndex != mIdx {
                                lastMilestoneTickIndex = mIdx
                                touchTick += 1
                            }
                            inspectFraction = frac
                        }
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78)) {
                                isDragging = false
                                inspectFraction = nil
                                lastMilestoneTickIndex = nil
                            }
                        }
                )
                .onTapGesture {
                    touchTick += 1
                    withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.62)) {
                        isPressed = true
                    }
                    onTapRail()
                    Task {
                        try? await Task.sleep(for: .milliseconds(160))
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                            isPressed = false
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let frac = inspectFraction, !isCompleted {
                        let mIdx = min(max(0, Int(frac * Double(nodeCount))), max(0, nodeCount - 1))
                        let milestoneName = marks.indices.contains(mIdx) ? marks[mIdx] : ""
                        let estWidth: CGFloat = 196
                        let pillX = min(max(w * frac - estWidth / 2, 0), max(0, w - estWidth))
                        HStack(spacing: 4.5) {
                            Image(systemName: activeEngineBadge.symbol)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(primaryTint)
                            Text(activeEngineBadge.label)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if !milestoneName.isEmpty {
                                Text("· \(milestoneName)")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 3.5)
                        .glassEffect(.regular.tint(primaryTint.opacity(colorScheme == .dark ? 0.18 : 0.09)), in: Capsule())
                        .offset(x: pillX, y: -29)
                        .transition(.opacity.combined(with: .scale(scale: 0.90)))
                        .allowsHitTesting(false)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80), value: clamped)
                .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.70), value: isActiveGlow)
            }
            .frame(height: 10)

            // Whisper-quiet 1-line OS 27 multimodal vision / reasoning cue (only when emitted)
            if let whisper = reasoningWhisper?.trimmingCharacters(in: .whitespacesAndNewlines),
               !whisper.isEmpty,
               !isCompleted {
                HStack(spacing: 5) {
                    Image(systemName: whisper.localizedCaseInsensitiveContains("vision") ? "eye.fill" : "sparkles")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(primaryTint.opacity(0.85))
                    Text(whisper)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .glassEffect(.regular.tint(primaryTint.opacity(colorScheme == .dark ? 0.10 : 0.05)), in: Capsule())
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: touchTick)
        #endif
    }
}

// MARK: - 1. Live Code Forge & Data Sandbox Stage (.codelab.json)

struct StudioInteractiveCodeForgeStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onExportGeneratedFile: (URL, String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var document: StudioCodeForgeDocument?
    @State private var editableScript: String = ""
    @State private var activeRun: StudioCodeForgeRunResult?
    @State private var activeTab: Int = 0 // 0: Output, 1: Script, 2: Diff
    @State private var isExecuting = false
    @State private var showConsole = false
    @State private var runTick = 0
    @State private var copiedFlag = false
    @Namespace private var tabNamespace

    var body: some View {
        Group {
            if let doc = document {
                let run = activeRun ?? doc.runResult
                let tint = siriusColor(hex: doc.accentHex, fallback: accentColor)

                VStack(alignment: .leading, spacing: 12) {
                    // Header summary + live execution telemetry
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(doc.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)

                        HStack(spacing: 5) {
                            Image(systemName: run.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(run.succeeded ? Color.green : Color.orange)
                            Text(String(format: "%.1fms", run.elapsedMilliseconds))
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.primary)
                                .contentTransition(.numericText())
                        }
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .glassEffect(.regular.tint((run.succeeded ? Color.green : Color.orange).opacity(colorScheme == .dark ? 0.18 : 0.10)), in: Capsule())
                    }

                    // Minimal segmented mode picker + Run button
                    HStack(spacing: 8) {
                        segmentedBar(
                            items: [
                                (0, String(localized: "Output"), "doc.plaintext"),
                                (1, String(localized: "Script"), "chevron.left.forwardslash.chevron.right"),
                                (2, String(localized: "Diff"), "arrow.left.arrow.right")
                            ],
                            selection: $activeTab,
                            tint: tint,
                            namespace: tabNamespace
                        )

                        Spacer(minLength: 4)

                        if doc.repairAttempts > 0 && !isCompact {
                            Label(
                                String(localized: "Auto-fixed"),
                                systemImage: "wand.and.stars"
                            )
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(tint.opacity(0.12), in: Capsule())
                        }

                        Button {
                            reExecute(doc: doc)
                        } label: {
                            HStack(spacing: 4) {
                                if isExecuting {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                Text(isExecuting ? "Running…" : "Run")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 27)
                            .background(tint, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .disabled(isExecuting)
                    }

                    // Tab body
                    if activeTab == 0 {
                        codeForgeOutputView(run: run, tint: tint)
                    } else if activeTab == 1 {
                        codeForgeScriptEditorView(doc: doc, run: run, tint: tint)
                    } else {
                        codeForgeDiffView(doc: doc, run: run)
                    }

                    // Console drawer toggle if logs exist
                    if !run.consoleLogs.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                                    showConsole.toggle()
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "terminal")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text(String(localized: "Console (\(run.consoleLogs.count))"))
                                        .font(.caption2.weight(.semibold))
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .rotationEffect(.degrees(showConsole ? 90 : 0))
                                }
                                .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)

                            if showConsole {
                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(run.consoleLogs.prefix(20).enumerated()), id: \.offset) { _, line in
                                        Text("› \(line)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }

                    // Crisp bottom action strip
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Text("\(run.outputFormat.uppercased()) · \(run.outputLineCount) lines · \(ByteCountFormatter.string(fromByteCount: Int64(run.outputBytes), countStyle: .file))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            if run.succeeded && !run.outputText.isEmpty {
                                Button {
                                    if let outURL = try? StudioSiriusAppleEngines.writeCodeForgeTransformedArtifact(
                                        outputText: run.outputText,
                                        suggestedFilename: doc.suggestedOutputFilename,
                                        suggestedExtension: doc.suggestedOutputExtension
                                    ) {
                                        onExportGeneratedFile(outURL, doc.suggestedOutputFilename)
                                    }
                                } label: {
                                    Label(
                                        String(localized: "Export .\(doc.suggestedOutputExtension)"),
                                        systemImage: "arrow.down.doc"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tint)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.tint(tint.opacity(colorScheme == .dark ? 0.16 : 0.08)).interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }

                            Button {
                                onCopyText(activeTab == 1 ? editableScript : run.outputText)
                                copiedFlag = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.4))
                                    copiedFlag = false
                                }
                            } label: {
                                Label(
                                    copiedFlag ? String(localized: "Copied") : (activeTab == 1 ? String(localized: "Copy JS") : String(localized: "Copy Output")),
                                    systemImage: copiedFlag ? "checkmark" : "doc.on.doc"
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(copiedFlag ? Color.green : .primary)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            if let data = try? Data(contentsOf: url),
               let parsed = StudioSiriusAppleEngines.parseCodeForge(from: data) {
                document = parsed
                editableScript = parsed.script
                activeRun = parsed.runResult
                onAccentChanged(
                    siriusColor(hex: parsed.accentHex, fallback: accentColor),
                    siriusColor(hex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: runTick)
        #endif
    }

    @ViewBuilder
    private func codeForgeOutputView(run: StudioCodeForgeRunResult, tint: Color) -> some View {
        if !run.succeeded, let err = run.errorMessage {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if let table = run.detectedRows, table.count >= 2 {
            let headers = table[0]
            let rows = Array(table.dropFirst().prefix(40))
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                            Text(h)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(tint)
                                .lineLimit(1)
                                .frame(width: 112, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                    }
                    .background(tint.opacity(colorScheme == .dark ? 0.15 : 0.08))

                    ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .frame(width: 112, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4.5)
                            }
                        }
                        .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025))
                    }
                }
            }
            .frame(maxHeight: isCompact ? 220 : 260)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .background { LiquidGlassControlSurface(cornerRadius: 14) }
        } else {
            ScrollView {
                Text(run.outputText.isEmpty ? String(localized: "(Empty output)") : String(run.outputText.prefix(24_000)))
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxHeight: isCompact ? 210 : 255)
            .background { LiquidGlassControlSurface(cornerRadius: 14) }
        }
    }

    @ViewBuilder
    private func codeForgeScriptEditorView(doc: StudioCodeForgeDocument, run: StudioCodeForgeRunResult, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("JavaScriptCore ES6 · Offline Sandbox")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if editableScript != doc.script {
                    Button(String(localized: "Reset")) {
                        editableScript = doc.script
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .buttonStyle(.plain)
                }
            }

            TextEditor(text: $editableScript)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: isCompact ? 190 : 230)
                .background { LiquidGlassControlSurface(cornerRadius: 14) }

            if !run.succeeded, let err = run.errorMessage {
                Text(err)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder
    private func codeForgeDiffView(doc: StudioCodeForgeDocument, run: StudioCodeForgeRunResult) -> some View {
        let beforeLines = Array((doc.inputs.first?.content ?? "").components(separatedBy: .newlines).prefix(14))
        let afterLines = Array(run.outputText.components(separatedBy: .newlines).prefix(14))

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(String(localized: "Before: \(run.inputLineCount) lines"))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "arrow.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text(String(localized: "After: \(run.outputLineCount) lines"))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.green)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if !beforeLines.isEmpty {
                        Text(doc.inputs.first?.filename ?? "Input")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(Array(beforeLines.enumerated()), id: \.offset) { _, line in
                                Text("− \(line)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Color.red.opacity(0.85))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(8)
                        .background(Color.red.opacity(colorScheme == .dark ? 0.10 : 0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    Text(doc.suggestedOutputFilename)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(afterLines.enumerated()), id: \.offset) { _, line in
                            Text("+ \(line)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Color.green.opacity(0.92))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(8)
                    .background(Color.green.opacity(colorScheme == .dark ? 0.11 : 0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .frame(maxHeight: isCompact ? 200 : 240)
        }
    }

    private func reExecute(doc: StudioCodeForgeDocument) {
        let code = editableScript
        let inputs = doc.inputs
        isExecuting = true
        runTick += 1
        Task {
            let result = await StudioSiriusAppleEngines.executeSandboxedJavaScript(script: code, files: inputs)
            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                activeRun = result
                isExecuting = false
                if result.succeeded && activeTab == 1 {
                    activeTab = 0
                }
            }
        }
    }
}

// MARK: - 2. DataScope Statistical DataFrame Profiler Stage (.datascope.json)

struct StudioInteractiveDataScopeStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onExportGeneratedFile: (URL, String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var document: StudioDataScopeDocument?
    @State private var activeTab: Int = 0 // 0: Columns, 1: Matrix, 2: Outliers, 3: Table
    @State private var selectedColumnID: Int = 0
    @State private var selectedCell: (r: Int, c: Int)? = nil
    @State private var searchQuery: String = ""
    @State private var sortColumnIndex: Int? = nil
    @State private var sortAscending: Bool = true
    @State private var copiedFlag = false
    @Namespace private var tabNamespace

    var body: some View {
        Group {
            if let doc = document {
                let tint = siriusColor(hex: doc.accentHex, fallback: accentColor)
                let healthColor: Color = doc.healthScore >= 85 ? .green : (doc.healthScore >= 65 ? .orange : .red)

                VStack(alignment: .leading, spacing: 12) {
                    // Minimal top hero with Health Ring & shape telemetry
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(0.08), lineWidth: 4.5)
                            Circle()
                                .trim(from: 0, to: CGFloat(doc.healthScore) / 100.0)
                                .stroke(healthColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(doc.healthScore)")
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(healthColor)
                        }
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(doc.headline)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)

                            HStack(spacing: 6) {
                                miniPill("\(doc.rowCount.formatted()) × \(doc.columnCount)", tint: tint)
                                miniPill("\(doc.completenessScore)% full", tint: healthColor)
                                if doc.duplicateRowCount > 0 {
                                    miniPill("\(doc.duplicateRowCount) dup", tint: .orange)
                                }
                                if !doc.anomalies.isEmpty {
                                    miniPill("\(doc.anomalies.count) outlier", tint: .pink)
                                }
                            }
                        }
                    }

                    // Tab switcher
                    segmentedBar(
                        items: [
                            (0, String(localized: "Columns"), "chart.bar"),
                            (1, String(localized: "Matrix"), "square.grid.3x3"),
                            (2, String(localized: "Outliers"), "exclamationmark.circle"),
                            (3, String(localized: "Table"), "tablecells")
                        ],
                        selection: $activeTab,
                        tint: tint,
                        namespace: tabNamespace
                    )

                    if activeTab == 0 {
                        columnsTab(doc: doc, tint: tint)
                    } else if activeTab == 1 {
                        correlationMatrixTab(doc: doc, tint: tint)
                    } else if activeTab == 2 {
                        outliersTab(doc: doc)
                    } else {
                        explorerTableTab(doc: doc, tint: tint)
                    }

                    // Action strip
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Text(doc.engineLabel)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Button {
                                let csv = StudioSiriusAppleEngines.generateCleanedCSV(for: doc)
                                let base = URL(fileURLWithPath: doc.sourceFilename).deletingPathExtension().lastPathComponent
                                if let outURL = try? StudioSiriusAppleEngines.writeCodeForgeTransformedArtifact(
                                    outputText: csv,
                                    suggestedFilename: "\(base)_cleaned.csv",
                                    suggestedExtension: "csv"
                                ) {
                                    onExportGeneratedFile(outURL, "\(base)_cleaned.csv")
                                }
                            } label: {
                                Label(String(localized: "Clean CSV"), systemImage: "sparkles.rectangle.stack")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(tint)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.tint(tint.opacity(colorScheme == .dark ? 0.16 : 0.08)).interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                onCopyText(StudioSiriusAppleEngines.generateDataScopeMarkdown(for: doc))
                                copiedFlag = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.4))
                                    copiedFlag = false
                                }
                            } label: {
                                Label(copiedFlag ? String(localized: "Copied") : String(localized: "Copy Report"), systemImage: copiedFlag ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFlag ? Color.green : .primary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            if let data = try? Data(contentsOf: url),
               let parsed = StudioSiriusAppleEngines.parseDataScope(from: data) {
                document = parsed
                selectedColumnID = parsed.columns.first?.id ?? 0
                onAccentChanged(
                    siriusColor(hex: parsed.accentHex, fallback: accentColor),
                    siriusColor(hex: parsed.secondaryHex, fallback: .purple)
                )
            }
        }
    }

    @ViewBuilder
    private func columnsTab(doc: StudioDataScopeDocument, tint: Color) -> some View {
        let activeCol = doc.columns.first(where: { $0.id == selectedColumnID }) ?? doc.columns.first
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(doc.columns) { col in
                        let selected = col.id == activeCol?.id
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82)) {
                                selectedColumnID = col.id
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(col.name)
                                    .font(.caption.weight(selected ? .semibold : .medium))
                                    .lineLimit(1)
                                Text(col.inferredType.prefix(3).uppercased())
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .opacity(selected ? 0.88 : 0.55)
                            }
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 9.5)
                            .padding(.vertical, 5)
                            .background(
                                selected ? tint : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.96))
                    }
                }
            }

            if let col = activeCol {
                VStack(alignment: .leading, spacing: 10) {
                    if !col.histogram.isEmpty {
                        Chart(col.histogram) { bin in
                            BarMark(
                                x: .value("Bin", bin.label),
                                y: .value("Count", bin.count)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [tint, siriusColor(hex: doc.secondaryHex, fallback: .purple)],
                                    startPoint: .bottom,
                                    endPoint: .top
                                )
                            )
                            .cornerRadius(4)
                        }
                        .chartYAxis {
                            AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
                        }
                        .frame(height: 122)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                            statChip("Mean", siriusFormatNum(col.mean))
                            statChip("Median", siriusFormatNum(col.median))
                            statChip("Std σ", siriusFormatNum(col.stdDev))
                            statChip("Min", siriusFormatNum(col.minVal))
                            statChip("Max", siriusFormatNum(col.maxVal))
                            statChip("Null", String(format: "%.1f%%", col.nullPercent))
                        }
                    } else if !col.topCategories.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(col.topCategories.prefix(6)) { cat in
                                HStack(spacing: 8) {
                                    Text(cat.value)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                        .frame(width: isCompact ? 96 : 136, alignment: .leading)
                                    GeometryReader { g in
                                        Capsule()
                                            .fill(tint.opacity(0.14))
                                            .overlay(alignment: .leading) {
                                                Capsule()
                                                    .fill(tint)
                                                    .frame(width: max(6, g.size.width * CGFloat(cat.share)))
                                            }
                                    }
                                    .frame(height: 7)
                                    Text("\(cat.count)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 36, alignment: .trailing)
                                }
                            }
                        }
                        HStack(spacing: 6) {
                            statChip("Unique", col.uniqueCount.formatted())
                            statChip("Non-Null", col.nonNullCount.formatted())
                            statChip("Null", String(format: "%.1f%%", col.nullPercent))
                        }
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 15) }
            }

            if !doc.insights.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(doc.insights.prefix(3), id: \.self) { insight in
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "sparkle")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(tint)
                                .padding(.top, 3)
                            Text(insight)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func correlationMatrixTab(doc: StudioDataScopeDocument, tint: Color) -> some View {
        let names = doc.numericColumnNames
        if names.count < 2 {
            Text(String(localized: "At least 2 numeric columns are needed to compute a Pearson correlation matrix."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 90)
                .background { LiquidGlassControlSurface(cornerRadius: 14) }
        } else {
            let cellSize: CGFloat = isCompact ? 34 : 42
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) {
                            Color.clear.frame(width: 72, height: 20)
                            ForEach(Array(names.enumerated()), id: \.offset) { _, n in
                                Text(n)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: cellSize)
                            }
                        }
                        ForEach(Array(names.enumerated()), id: \.offset) { r, rowName in
                            HStack(spacing: 3) {
                                Text(rowName)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 72, alignment: .trailing)
                                ForEach(Array(names.enumerated()), id: \.offset) { c, _ in
                                    let rVal = (r < doc.correlationMatrix.count && c < doc.correlationMatrix[r].count) ? doc.correlationMatrix[r][c] : 0
                                    let isSel = selectedCell?.r == r && selectedCell?.c == c
                                    let cellColor: Color = r == c
                                        ? Color.primary.opacity(0.08)
                                        : (rVal >= 0 ? Color.cyan.opacity(max(0.08, abs(rVal) * 0.78)) : Color.pink.opacity(max(0.08, abs(rVal) * 0.78)))
                                    Button {
                                        selectedCell = (r, c)
                                    } label: {
                                        Text(r == c ? "1.0" : String(format: "%.2f", rVal))
                                            .font(.system(size: 9, weight: abs(rVal) >= 0.55 ? .bold : .medium, design: .rounded).monospacedDigit())
                                            .foregroundStyle(abs(rVal) >= 0.55 && r != c ? Color.white : Color.primary)
                                            .frame(width: cellSize, height: 28)
                                            .background(cellColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            .overlay {
                                                if isSel {
                                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                        .strokeBorder(tint, lineWidth: 1.5)
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(10)
                }
                .background { LiquidGlassControlSurface(cornerRadius: 14) }

                if let sel = selectedCell, sel.r < names.count, sel.c < names.count {
                    let rVal = doc.correlationMatrix[sel.r][sel.c]
                    Text("\(names[sel.r]) ↔ \(names[sel.c]) · Pearson r = \(String(format: "%+.3f", rVal))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(tint)
                } else if let top = doc.topCorrelations.first {
                    Text(String(localized: "Strongest: \(top.columnA) ↔ \(top.columnB) (r = \(String(format: "%+.3f", top.rValue)))"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func outliersTab(doc: StudioDataScopeDocument) -> some View {
        if doc.anomalies.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Text(String(localized: "No statistical Z-score or IQR anomalies detected."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 82)
            .background { LiquidGlassControlSurface(cornerRadius: 14) }
        } else {
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(doc.anomalies.prefix(20)) { anom in
                        let col: Color = anom.severity == "high" ? .red : .orange
                        HStack(spacing: 8) {
                            Text("R\(anom.rowIndex)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(anom.columnName) = \(anom.rawValue)")
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(String(localized: "Expected \(anom.expectedRange)"))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Text(String(format: "%+.1fσ", anom.zScore))
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(col)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(col.opacity(0.14), in: Capsule())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.025), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            .frame(maxHeight: 205)
        }
    }

    @ViewBuilder
    private func explorerTableTab(doc: StudioDataScopeDocument, tint: Color) -> some View {
        let filtered: [[String]] = {
            let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            var base = q.isEmpty
                ? doc.previewRows
                : doc.previewRows.filter { row in row.contains { $0.lowercased().contains(q) } }
            if let sIdx = sortColumnIndex {
                base.sort { a, b in
                    let sa = sIdx < a.count ? a[sIdx] : ""
                    let sb = sIdx < b.count ? b[sIdx] : ""
                    if let da = Double(sa), let db = Double(sb) {
                        return sortAscending ? da < db : da > db
                    }
                    return sortAscending ? sa.localizedStandardCompare(sb) == .orderedAscending : sa.localizedStandardCompare(sb) == .orderedDescending
                }
            }
            return base
        }()

        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                TextField(String(localized: "Filter preview rows…"), text: $searchQuery)
                    .font(.caption)
                    .textFieldStyle(.plain)
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background { LiquidGlassControlSurface(cornerRadius: 10) }

            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(Array(doc.previewHeaders.enumerated()), id: \.offset) { idx, h in
                            Button {
                                if sortColumnIndex == idx {
                                    sortAscending.toggle()
                                } else {
                                    sortColumnIndex = idx
                                    sortAscending = true
                                }
                            } label: {
                                HStack(spacing: 2) {
                                    Text(h)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(sortColumnIndex == idx ? tint : .primary)
                                        .lineLimit(1)
                                    if sortColumnIndex == idx {
                                        Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 7, weight: .bold))
                                            .foregroundStyle(tint)
                                    }
                                }
                                .frame(width: 106, alignment: .leading)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(tint.opacity(colorScheme == .dark ? 0.14 : 0.08))

                    ForEach(Array(filtered.prefix(50).enumerated()), id: \.offset) { rIdx, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineLimit(1)
                                    .frame(width: 106, alignment: .leading)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                            }
                        }
                        .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025))
                    }
                }
            }
            .frame(maxHeight: 175)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .background { LiquidGlassControlSurface(cornerRadius: 12) }
        }
    }

    private func statChip(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func miniPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(tint.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
    }
}

// MARK: - 3. Face Cast & People Cluster Studio Stage (.facecast.json)

struct StudioInteractiveFaceCastStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onRunFollowUp: ((String) -> Void)?
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var document: StudioFaceCastDocument?
    @State private var selectedPersonID: String? = nil
    @State private var customNames: [String: String] = [:]
    @State private var copiedFlag = false

    private func displayName(for person: StudioFacePersonCluster) -> String {
        let custom = customNames[person.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? person.defaultName : custom
    }

    var body: some View {
        Group {
            if let doc = document {
                let selectedPerson = selectedPersonID.flatMap { id in doc.people.first(where: { $0.id == id }) }
                let activeTint = selectedPerson.map { siriusColor(hex: $0.accentHex, fallback: accentColor) }
                    ?? siriusColor(hex: doc.accentHex, fallback: accentColor)
                let visibleAssets: [StudioFaceAssetFrame] = {
                    guard let pid = selectedPersonID else { return doc.assets }
                    return doc.assets.filter { asset in asset.faces.contains { $0.personID == pid } }
                }()

                VStack(alignment: .leading, spacing: 12) {
                    // Header telemetry
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.headline)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text("\(doc.uniquePeopleCount) people · \(doc.totalFacesDetected) faces · \(doc.totalAssetsAnalyzed) frames · \(doc.engineLabel)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }

                    // Circular Liquid Glass face avatar ring strip
                    if !doc.people.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                // "All" reset ring
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                        selectedPersonID = nil
                                        onAccentChanged(
                                            siriusColor(hex: doc.accentHex, fallback: accentColor),
                                            siriusColor(hex: doc.secondaryHex, fallback: .purple)
                                        )
                                    }
                                } label: {
                                    VStack(spacing: 4) {
                                        ZStack {
                                            Circle()
                                                .fill(selectedPersonID == nil ? activeTint.opacity(0.22) : Color.primary.opacity(0.06))
                                            Image(systemName: "person.3.fill")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(selectedPersonID == nil ? activeTint : .secondary)
                                        }
                                        .frame(width: 48, height: 48)
                                        .overlay {
                                            Circle()
                                                .strokeBorder(selectedPersonID == nil ? activeTint : Color.clear, lineWidth: 2)
                                        }
                                        Text(String(localized: "All"))
                                            .font(.system(size: 10, weight: selectedPersonID == nil ? .bold : .medium))
                                            .foregroundStyle(selectedPersonID == nil ? .primary : .secondary)
                                    }
                                }
                                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.05, pressedScale: 0.94))

                                ForEach(doc.people) { person in
                                    let pColor = siriusColor(hex: person.accentHex, fallback: accentColor)
                                    let isSel = selectedPersonID == person.id
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                            selectedPersonID = isSel ? nil : person.id
                                            onAccentChanged(
                                                isSel ? siriusColor(hex: doc.accentHex, fallback: accentColor) : pColor,
                                                siriusColor(hex: doc.secondaryHex, fallback: .purple)
                                            )
                                        }
                                    } label: {
                                        VStack(spacing: 4) {
                                            ZStack(alignment: .bottomTrailing) {
                                                Group {
                                                    if let img = siriusImage(fromBase64: person.avatarJPEGBase64) {
                                                        img.resizable().scaledToFill()
                                                    } else {
                                                        pColor.opacity(0.22)
                                                            .overlay {
                                                                Image(systemName: "person.fill")
                                                                    .foregroundStyle(pColor)
                                                            }
                                                    }
                                                }
                                                .frame(width: 48, height: 48)
                                                .clipShape(Circle())
                                                .overlay {
                                                    Circle()
                                                        .strokeBorder(isSel ? pColor : Color.white.opacity(0.35), lineWidth: isSel ? 2.5 : 1)
                                                }

                                                Text("\(person.appearanceCount)")
                                                    .font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit())
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 4.5)
                                                    .padding(.vertical, 1)
                                                    .background(pColor, in: Capsule())
                                                    .offset(x: 2, y: 2)
                                            }

                                            Text(displayName(for: person))
                                                .font(.system(size: 10, weight: isSel ? .bold : .medium))
                                                .foregroundStyle(isSel ? pColor : .primary)
                                                .lineLimit(1)
                                                .frame(maxWidth: 58)
                                        }
                                    }
                                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.06, pressedScale: 0.94))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    // Inline person rename + quality bar when a person is selected
                    if let person = selectedPerson {
                        HStack(spacing: 8) {
                            Image(systemName: "pencil")
                                .font(.caption2)
                                .foregroundStyle(activeTint)
                            TextField(
                                person.defaultName,
                                text: Binding(
                                    get: { customNames[person.id] ?? "" },
                                    set: { customNames[person.id] = $0 }
                                )
                            )
                            .font(.caption.weight(.semibold))
                            .textFieldStyle(.plain)

                            Spacer()
                            Text(String(localized: "Quality \(person.averageQuality)/100"))
                                .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(activeTint)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(activeTint.opacity(0.14), in: Capsule())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background { LiquidGlassControlSurface(cornerRadius: 11) }
                    }

                    // Photo appearance grid with bounding-box overlays
                    let gridCols = [GridItem(.adaptive(minimum: isCompact ? 112 : 132), spacing: 8)]
                    LazyVGrid(columns: gridCols, spacing: 8) {
                        ForEach(visibleAssets.prefix(12)) { asset in
                            VStack(alignment: .leading, spacing: 4) {
                                GeometryReader { g in
                                    ZStack(alignment: .topLeading) {
                                        if let img = siriusImage(fromBase64: asset.previewJPEGBase64) {
                                            img.resizable()
                                                .scaledToFill()
                                                .frame(width: g.size.width, height: g.size.height)
                                                .clipped()
                                        } else {
                                            Color.primary.opacity(0.06)
                                                .overlay {
                                                    Image(systemName: "photo")
                                                        .foregroundStyle(.tertiary)
                                                }
                                        }

                                        ForEach(asset.faces) { box in
                                            let isHighlighted = selectedPersonID == nil || selectedPersonID == box.personID
                                            let boxColor = doc.people.first(where: { $0.id == box.personID })
                                                .map { siriusColor(hex: $0.accentHex, fallback: activeTint) } ?? activeTint
                                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                                .strokeBorder(boxColor.opacity(isHighlighted ? 0.92 : 0.25), lineWidth: isHighlighted ? 1.8 : 0.8)
                                                .frame(
                                                    width: max(12, g.size.width * CGFloat(box.width)),
                                                    height: max(12, g.size.height * CGFloat(box.height))
                                                )
                                                .offset(
                                                    x: g.size.width * CGFloat(box.x),
                                                    y: g.size.height * CGFloat(box.y)
                                                )
                                        }
                                    }
                                }
                                .frame(height: isCompact ? 82 : 96)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                Text(asset.timestampLabel ?? asset.filename)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }

                    // Co-appearance chips
                    if !doc.coAppearances.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(doc.coAppearances.prefix(6)) { link in
                                    let nameA = doc.people.first(where: { $0.id == link.personAID }).map(displayName(for:)) ?? link.personAID
                                    let nameB = doc.people.first(where: { $0.id == link.personBID }).map(displayName(for:)) ?? link.personBID
                                    HStack(spacing: 4) {
                                        Image(systemName: "link")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(activeTint)
                                        Text("\(nameA) & \(nameB) · \(link.sharedPhotoCount)")
                                            .font(.system(size: 10, weight: .medium))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: Capsule())
                                }
                            }
                        }
                    }

                    // Bottom action bar
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Spacer()
                            if let onRunFollowUp {
                                Button {
                                    onRunFollowUp(String(localized: "Rank burst photos & check lens smudge with Vision 26 (.bestshot.json)"))
                                } label: {
                                    Label(String(localized: "Rank Best Shots"), systemImage: "crown")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(activeTint)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .glassEffect(.regular.tint(activeTint.opacity(colorScheme == .dark ? 0.16 : 0.08)).interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                            Button {
                                onCopyText(StudioSiriusAppleEngines.generateFaceCastMarkdown(for: doc, customNames: customNames))
                                copiedFlag = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.4))
                                    copiedFlag = false
                                }
                            } label: {
                                Label(copiedFlag ? String(localized: "Copied") : String(localized: "Copy Cast"), systemImage: copiedFlag ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFlag ? Color.green : .primary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            if let data = try? Data(contentsOf: url),
               let parsed = StudioSiriusAppleEngines.parseFaceCast(from: data) {
                document = parsed
                onAccentChanged(
                    siriusColor(hex: parsed.accentHex, fallback: accentColor),
                    siriusColor(hex: parsed.secondaryHex, fallback: .purple)
                )
            }
        }
    }
}

// MARK: - 4. Neural Video Highlight & Keyframe Director Stage (.highlights.json)

struct StudioInteractiveHighlightsStage: View {
    let url: URL
    let companionVideoURL: URL?
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onExportGeneratedFile: (URL, String) -> Void
    let onRunFollowUp: ((String) -> Void)?
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var document: StudioVideoHighlightsDocument?
    @State private var selectedClipIDs: Set<Int> = []
    @State private var scrubbedTime: Double? = nil
    @State private var player: AVPlayer? = nil
    @State private var isShowingPlayer = false
    @State private var copiedKind: String? = nil

    var body: some View {
        Group {
            if let doc = document {
                let tint = siriusColor(hex: doc.accentHex, fallback: accentColor)
                let secTint = siriusColor(hex: doc.secondaryHex, fallback: .orange)
                let selectedDuration = doc.clips
                    .filter { selectedClipIDs.contains($0.id) }
                    .reduce(0.0) { $0 + $1.durationSeconds }

                VStack(alignment: .leading, spacing: 12) {
                    // Hero Poster KeyFrame / Inline Video Player
                    ZStack(alignment: .bottomLeading) {
                        if isShowingPlayer, let player {
                            VideoPlayer(player: player)
                                .frame(height: isCompact ? 175 : 220)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        } else {
                            ZStack {
                                if let poster = siriusImage(fromBase64: doc.heroPosterJPEGBase64) {
                                    poster.resizable()
                                        .scaledToFill()
                                } else {
                                    LinearGradient(colors: [tint.opacity(0.35), secTint.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: isCompact ? 168 : 206)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                LinearGradient(
                                    colors: [.clear, .clear, Color.black.opacity(0.62)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .overlay(alignment: .topLeading) {
                                HStack(spacing: 4.5) {
                                    Image(systemName: "sparkles.tv")
                                        .font(.system(size: 9, weight: .bold))
                                    Text("KeyFrame · \(StudioSiriusAppleEngines.formatTimecode(doc.heroKeyFrameSeconds))")
                                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .glassEffect(.regular.tint(tint.opacity(0.30)), in: Capsule())
                                .padding(10)
                            }
                            .overlay(alignment: .topTrailing) {
                                if companionVideoURL != nil {
                                    Button {
                                        jumpPlayer(to: doc.heroKeyFrameSeconds)
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 30, height: 30)
                                            .glassEffect(.regular.interactive(), in: Circle())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                    .padding(10)
                                }
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(doc.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text("\(doc.width)×\(doc.height) · \(Int(doc.fps.rounded()))fps · \(StudioSiriusAppleEngines.formatTimecode(doc.durationSeconds)) · \(doc.engineLabel)")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(1)
                            }
                            .padding(12)
                        }
                    }

                    // Interactive Excitement Curve
                    if !doc.energyCurve.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(String(localized: "Excitement Curve"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if let t = scrubbedTime {
                                    let pt = doc.energyCurve.min(by: { abs($0.timeSeconds - t) < abs($1.timeSeconds - t) })
                                    Text("\(StudioSiriusAppleEngines.formatTimecode(t)) · \(Int(((pt?.energy ?? 0) * 100).rounded()))%")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(tint)
                                } else {
                                    Text(String(localized: "\(selectedClipIDs.count) selected · \(String(format: "%.1fs", selectedDuration))"))
                                        .font(.caption2.weight(.medium).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Chart {
                                ForEach(doc.clips) { clip in
                                    if selectedClipIDs.contains(clip.id) {
                                        RectangleMark(
                                            xStart: .value("Start", clip.startSeconds),
                                            xEnd: .value("End", clip.endSeconds),
                                            yStart: .value("Min", 0),
                                            yEnd: .value("Max", 1)
                                        )
                                        .foregroundStyle(tint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                                    }
                                }
                                ForEach(doc.energyCurve) { pt in
                                    AreaMark(
                                        x: .value("Time", pt.timeSeconds),
                                        y: .value("Energy", pt.energy)
                                    )
                                    .interpolationMethod(.catmullRom)
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [tint.opacity(0.42), secTint.opacity(0.05)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    LineMark(
                                        x: .value("Time", pt.timeSeconds),
                                        y: .value("Energy", pt.energy)
                                    )
                                    .interpolationMethod(.catmullRom)
                                    .foregroundStyle(LinearGradient(colors: [tint, secTint], startPoint: .leading, endPoint: .trailing))
                                    .lineStyle(StrokeStyle(lineWidth: 2))
                                }
                                if let t = scrubbedTime {
                                    RuleMark(x: .value("Scrub", t))
                                        .foregroundStyle(tint)
                                        .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
                                }
                            }
                            .chartXScale(domain: 0...max(doc.durationSeconds, 1))
                            .chartYScale(domain: 0...1.05)
                            .chartXAxis(.hidden)
                            .chartYAxis(.hidden)
                            .chartOverlay { proxy in
                                GeometryReader { geo in
                                    Rectangle().fill(.clear).contentShape(Rectangle())
                                        .gesture(
                                            DragGesture(minimumDistance: 0)
                                                .onChanged { val in
                                                    let x = min(max(val.location.x, 0), geo.size.width)
                                                    if let sec: Double = proxy.value(atX: x) {
                                                        scrubbedTime = max(0, min(doc.durationSeconds, sec))
                                                    }
                                                }
                                                .onEnded { _ in
                                                    if let t = scrubbedTime, companionVideoURL != nil {
                                                        jumpPlayer(to: t)
                                                    }
                                                }
                                        )
                                }
                            }
                            .frame(height: 76)
                        }
                        .padding(10)
                        .background { LiquidGlassControlSurface(cornerRadius: 14) }
                    }

                    // Selectable Highlight Clip Cards
                    VStack(spacing: 6) {
                        ForEach(doc.clips) { clip in
                            let isSelected = selectedClipIDs.contains(clip.id)
                            HStack(spacing: 10) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.80)) {
                                        if isSelected { selectedClipIDs.remove(clip.id) } else { selectedClipIDs.insert(clip.id) }
                                    }
                                } label: {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(isSelected ? tint : .secondary.opacity(0.5))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    if companionVideoURL != nil {
                                        jumpPlayer(to: clip.startSeconds)
                                    } else {
                                        scrubbedTime = clip.startSeconds
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Group {
                                            if let thumb = siriusImage(fromBase64: clip.thumbnailJPEGBase64) {
                                                thumb.resizable().scaledToFill()
                                            } else {
                                                tint.opacity(0.18)
                                            }
                                        }
                                        .frame(width: 64, height: 38)
                                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(clip.label)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(StudioSiriusAppleEngines.formatTimecode(clip.startSeconds)) – \(StudioSiriusAppleEngines.formatTimecode(clip.endSeconds)) · \(clip.captionHook)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)

                                        Text("\(clip.score)")
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(tint)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(tint.opacity(0.13), in: Capsule())
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                isSelected
                                    ? tint.opacity(colorScheme == .dark ? 0.12 : 0.06)
                                    : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                        }
                    }

                    // Bottom Action Strip
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                Button {
                                    Task {
                                        let base = URL(fileURLWithPath: doc.sourceFilename).deletingPathExtension().lastPathComponent
                                        if let posterURL = try? await StudioSiriusAppleEngines.exportHeroPosterPNG(
                                            companionVideoURL: companionVideoURL,
                                            keyFrameSeconds: doc.heroKeyFrameSeconds,
                                            fallbackJPEGBase64: doc.heroPosterJPEGBase64,
                                            baseName: base
                                        ) {
                                            onExportGeneratedFile(posterURL, posterURL.lastPathComponent)
                                        }
                                    }
                                } label: {
                                    Label(String(localized: "Save Poster"), systemImage: "photo.badge.arrow.down")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tint)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .glassEffect(.regular.tint(tint.opacity(colorScheme == .dark ? 0.16 : 0.08)).interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                if let topClip = doc.clips.first(where: { selectedClipIDs.contains($0.id) }) ?? doc.clips.first,
                                   let onRunFollowUp {
                                    Button {
                                        onRunFollowUp(
                                            String(localized: "Trim this video from \(String(format: "%.1f", topClip.startSeconds))s to \(String(format: "%.1f", topClip.endSeconds))s as MP4")
                                        )
                                    } label: {
                                        Label(String(localized: "Trim Top Clip"), systemImage: "scissors")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 10)
                                            .frame(height: 28)
                                            .glassEffect(.regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                }

                                Button {
                                    onCopyText(StudioSiriusAppleEngines.generateYouTubeChapters(for: doc, selectedClipIDs: selectedClipIDs))
                                    flashCopied("chapters")
                                } label: {
                                    Label(copiedKind == "chapters" ? String(localized: "Copied") : String(localized: "Chapters"), systemImage: copiedKind == "chapters" ? "checkmark" : "list.bullet")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedKind == "chapters" ? Color.green : .primary)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                Button {
                                    onCopyText(StudioSiriusAppleEngines.generateCMX3600EDL(for: doc, selectedClipIDs: selectedClipIDs))
                                    flashCopied("edl")
                                } label: {
                                    Label(copiedKind == "edl" ? String(localized: "Copied") : "EDL", systemImage: copiedKind == "edl" ? "checkmark" : "film")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(copiedKind == "edl" ? Color.green : .primary)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            if let data = try? Data(contentsOf: url),
               let parsed = StudioSiriusAppleEngines.parseVideoHighlights(from: data) {
                document = parsed
                selectedClipIDs = Set(parsed.clips.map(\.id))
                onAccentChanged(
                    siriusColor(hex: parsed.accentHex, fallback: accentColor),
                    siriusColor(hex: parsed.secondaryHex, fallback: .orange)
                )
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    private func jumpPlayer(to seconds: Double) {
        guard let vURL = companionVideoURL else { return }
        if player == nil {
            player = AVPlayer(url: vURL)
        }
        isShowingPlayer = true
        let cm = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        player?.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        player?.play()
    }

    private func flashCopied(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}

// MARK: - 5. ShazamKit Acoustic ID & Audio Fingerprint Stage (.audioid.json)

struct StudioInteractiveAudioIDStage: View {
    let url: URL
    let companionAudioURLs: [URL]
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onExportGeneratedFile: (URL, String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var document: StudioAudioIDDocument?
    @State private var selectedTrackID: String? = nil
    @State private var auditioner = SiriusInlineAudioAuditioner()
    @State private var copiedFlag = false

    private let bandLabels = ["Sub", "Bass", "Low", "Mid", "HiM", "Pres", "Bril", "Air"]

    var body: some View {
        Group {
            if let doc = document {
                let activeTrack = selectedTrackID.flatMap { id in doc.tracks.first(where: { $0.id == id }) } ?? doc.tracks.first
                let tint = activeTrack.map { siriusColor(hex: $0.accentHex, fallback: accentColor) }
                    ?? siriusColor(hex: doc.accentHex, fallback: accentColor)
                let secTint = siriusColor(hex: doc.secondaryHex, fallback: .indigo)

                VStack(alignment: .leading, spacing: 12) {
                    // Constellation Glyph + Provenance Hero
                    if let track = activeTrack {
                        HStack(spacing: 14) {
                            audioFingerprintGlyph(points: track.glyphPoints, primary: tint, secondary: secTint)
                                .frame(width: 72, height: 72)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(track.filename)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    statusBadge(doc.duplicateRiskLabel)
                                }
                                Text("\(StudioSiriusAppleEngines.formatTimecode(track.durationSeconds)) · \(track.sampleRate / 1000)kHz \(track.channels)ch · Peak \(String(format: "%.1f", track.peakDBFS))dB · RMS \(String(format: "%.1f", track.rmsDBFS))dB")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)

                                HStack(spacing: 6) {
                                    Text("SIG \(track.signatureSHA256Short)")
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(tint)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .background(tint.opacity(0.13), in: Capsule())

                                    if track.signatureByteCount > 0 {
                                        Text("\(track.signatureByteCount.formatted()) B")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                            Spacer(minLength: 0)

                            if let matchURL = matchCompanionURL(for: track.filename) {
                                let playingThis = auditioner.isPlaying && auditioner.activeURL == matchURL
                                Button {
                                    auditioner.toggle(url: matchURL)
                                } label: {
                                    Image(systemName: playingThis ? "stop.fill" : "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(playingThis ? .white : tint)
                                        .frame(width: 32, height: 32)
                                        .background(playingThis ? tint : Color.clear, in: Circle())
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }

                        // Multi-track selector pills
                        if doc.tracks.count >= 2 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(doc.tracks) { trk in
                                        let isSel = trk.id == track.id
                                        let tc = siriusColor(hex: trk.accentHex, fallback: tint)
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82)) {
                                                selectedTrackID = trk.id
                                            }
                                        } label: {
                                            Text(trk.filename)
                                                .font(.caption.weight(isSel ? .semibold : .medium))
                                                .foregroundStyle(isSel ? Color.white : Color.primary)
                                                .lineLimit(1)
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4.5)
                                                .background(isSel ? tc : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: Capsule())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                    }
                                }
                            }
                        }

                        // 8-Band Spectral Balance Bars
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(String(localized: "8-Band Spectral Fingerprint"))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("Warmth \(track.warmthPercent)% · Air \(track.brightnessPercent)% · Crest \(String(format: "%.1f", track.crestFactorDB))dB")
                                    .font(.system(size: 9.5, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            HStack(alignment: .bottom, spacing: 6) {
                                ForEach(Array(track.spectralBands.prefix(8).enumerated()), id: \.offset) { idx, level in
                                    VStack(spacing: 3) {
                                        GeometryReader { g in
                                            VStack {
                                                Spacer(minLength: 0)
                                                Capsule(style: .continuous)
                                                    .fill(
                                                        LinearGradient(
                                                            colors: [tint, secTint],
                                                            startPoint: .bottom,
                                                            endPoint: .top
                                                        )
                                                    )
                                                    .frame(height: max(6, g.size.height * CGFloat(level)))
                                            }
                                        }
                                        .frame(height: 54)
                                        Text(bandLabels[idx])
                                            .font(.system(size: 8.5, weight: .medium))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                        }
                        .padding(11)
                        .background { LiquidGlassControlSurface(cornerRadius: 14) }
                    }

                    // ShazamKit Matches & Internal Loops
                    if !doc.matches.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(String(localized: "Detected Acoustic Matches & Loops"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            ForEach(doc.matches.prefix(6)) { m in
                                let badgeColor: Color = m.matchKind.hasPrefix("shazam") ? .cyan : (m.matchKind == "internal_loop" ? .purple : .orange)
                                HStack(spacing: 8) {
                                    Image(systemName: m.matchKind == "internal_loop" ? "repeat" : "waveform.path.ecg")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(badgeColor)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(m.note)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text("\(m.queryFilename) @ \(StudioSiriusAppleEngines.formatTimecode(m.queryOffsetSeconds)) → \(StudioSiriusAppleEngines.formatTimecode(m.referenceOffsetSeconds))")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text("\(m.confidencePercent)%")
                                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(badgeColor)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2.5)
                                        .background(badgeColor.opacity(0.14), in: Capsule())

                                    if let jumpURL = matchCompanionURL(for: m.queryFilename) {
                                        Button {
                                            auditioner.play(url: jumpURL, at: m.queryOffsetSeconds)
                                        } label: {
                                            Image(systemName: "play.fill")
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(badgeColor)
                                                .frame(width: 24, height: 24)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.028), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                        }
                    }

                    // Bottom action bar
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Text(doc.engineLabel)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Spacer()
                            if let track = activeTrack, track.shazamSignatureBase64 != nil {
                                Button {
                                    if let sigURL = try? StudioSiriusAppleEngines.exportShazamSignatureFile(for: track) {
                                        let base = URL(fileURLWithPath: track.filename).deletingPathExtension().lastPathComponent
                                        onExportGeneratedFile(sigURL, "\(base).shazamsignature")
                                    }
                                } label: {
                                    Label(String(localized: "Save .shazamsignature"), systemImage: "shazam.logo")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(tint)
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .glassEffect(.regular.tint(tint.opacity(colorScheme == .dark ? 0.16 : 0.08)).interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                            Button {
                                onCopyText(StudioSiriusAppleEngines.generateAudioIDReceipt(for: doc))
                                copiedFlag = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.4))
                                    copiedFlag = false
                                }
                            } label: {
                                Label(copiedFlag ? String(localized: "Copied") : String(localized: "Copy Receipt"), systemImage: copiedFlag ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(copiedFlag ? Color.green : .primary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            if let data = try? Data(contentsOf: url),
               let parsed = StudioSiriusAppleEngines.parseAudioID(from: data) {
                document = parsed
                selectedTrackID = parsed.tracks.first?.id
                onAccentChanged(
                    siriusColor(hex: parsed.accentHex, fallback: accentColor),
                    siriusColor(hex: parsed.secondaryHex, fallback: .indigo)
                )
            }
        }
        .onDisappear {
            auditioner.stop()
        }
    }

    private func matchCompanionURL(for filename: String) -> URL? {
        companionAudioURLs.first(where: { $0.lastPathComponent == filename }) ?? companionAudioURLs.first
    }

    private func statusBadge(_ status: String) -> some View {
        let color: Color = {
            switch status {
            case "Duplicate Found": return .orange
            case "Shared Segment": return .cyan
            case "Loop Detected": return .purple
            default: return .green
            }
        }()
        return Text(status)
            .font(.system(size: 8.5, weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }

    private func audioFingerprintGlyph(points: [Double], primary: Color, secondary: Color) -> some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let maxR = min(size.width, size.height) * 0.45
            let ringRect = CGRect(x: center.x - maxR, y: center.y - maxR, width: maxR * 2, height: maxR * 2)
            ctx.stroke(Path(ellipseIn: ringRect), with: .color(primary.opacity(0.22)), lineWidth: 1)

            guard !points.isEmpty else { return }
            var poly = Path()
            for (i, val) in points.enumerated() {
                let angle = (Double(i) / Double(points.count)) * (.pi * 2) - .pi / 2
                let r = maxR * CGFloat(0.26 + val * 0.72)
                let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                if i == 0 { poly.move(to: pt) } else { poly.addLine(to: pt) }

                var spoke = Path()
                spoke.move(to: center)
                spoke.addLine(to: pt)
                ctx.stroke(spoke, with: .color(primary.opacity(0.16)), lineWidth: 0.65)
            }
            poly.closeSubpath()
            ctx.fill(poly, with: .linearGradient(
                Gradient(colors: [primary.opacity(0.32), secondary.opacity(0.22)]),
                startPoint: .zero,
                endPoint: CGPoint(x: size.width, y: size.height)
            ))
            ctx.stroke(poly, with: .color(primary.opacity(0.85)), lineWidth: 1.25)

            for (i, val) in points.enumerated() where i % 2 == 0 {
                let angle = (Double(i) / Double(points.count)) * (.pi * 2) - .pi / 2
                let r = maxR * CGFloat(0.26 + val * 0.72)
                let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                let dot = CGRect(x: pt.x - 1.8, y: pt.y - 1.8, width: 3.6, height: 3.6)
                ctx.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.92)))
            }
        }
        .padding(4)
        .glassEffect(.regular.tint(primary.opacity(colorScheme == .dark ? 0.18 : 0.09)), in: Circle())
    }
}

// MARK: - Shared Tactile Liquid Glass Segmented Bar

private func segmentedBar(
    items: [(id: Int, title: String, symbol: String)],
    selection: Binding<Int>,
    tint: Color,
    namespace: Namespace.ID
) -> some View {
    GlassEffectContainer(spacing: 2) {
        HStack(spacing: 2) {
            ForEach(items, id: \.id) { item in
                let isSelected = selection.wrappedValue == item.id
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                        selection.wrappedValue = item.id
                    }
                } label: {
                    HStack(spacing: 3.5) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(item.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                    .padding(.horizontal, 8.5)
                    .frame(height: 24)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(tint)
                                .matchedGeometryEffect(id: "siriusSegmentPill", in: namespace)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}
