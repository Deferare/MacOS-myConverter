import AVFoundation
import CoreGraphics
import CoreLocation
import Foundation
import ImageIO
import MapKit
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Vega Helpers

private nonisolated func vegaColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private nonisolated func vegaDecodeBase64CGImage(_ base64: String?) -> CGImage? {
    guard let base64, !base64.isEmpty,
          let data = Data(base64Encoded: base64),
          let src = CGImageSourceCreateWithData(data as CFData, nil) else {
        return nil
    }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

private nonisolated func vegaFormatTime(_ seconds: Double) -> String {
    let clamped = max(0, Int(seconds.rounded(.down)))
    return String(format: "%d:%02d", clamped / 60, clamped % 60)
}

// MARK: - 0. Tactile Refractive Liquid Glass Progress Rail (Progress View Upgrade)

/// Silky, ultra-minimal Liquid Glass progress rail with a travelling optical specular wave,
/// cross-platform pointer hover (macOS & iPadOS) and touch-drag scrubbing (iOS/iPadOS/macOS),
/// and a contextual Apple-framework whisper capsule that stays hidden until inspected.
struct StudioVegaLiquidProgressRail: View {
    let progress: Double
    let phase: StudioExecutionPhase
    let statusMessage: String?
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool
    let onTapRail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inspectFraction: Double? = nil
    @State private var isDragging = false
    @State private var isPressed = false
    @State private var touchTick: Int = 0

    private var activeEngineBadge: (label: String, symbol: String) {
        if isCompleted {
            return (String(localized: "Ready"), "checkmark.seal.fill")
        }
        let msg = (statusMessage ?? "").lowercased()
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
                                        Color.white.opacity(colorScheme == .dark ? 0.18 : 0.56),
                                        Color.white.opacity(colorScheme == .dark ? 0.06 : 0.20)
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
                                colors: [
                                    primaryTint.opacity(0.92),
                                    secondaryTint.opacity(0.95),
                                    primaryTint
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )

                    if !reduceMotion && !isCompleted {
                        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate
                            let cycle = (t.truncatingRemainder(dividingBy: 2.1)) / 2.1
                            let sweepX = (cycle * 1.6 - 0.3) * fillW
                            Capsule(style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            .clear,
                                            Color.white.opacity(colorScheme == .dark ? 0.42 : 0.62),
                                            .clear
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(28, fillW * 0.34))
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
                                colors: [Color.white.opacity(0.62), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(height: 3.2)
                        .padding(.horizontal, 3)
                        .padding(.top, 1)
                        .frame(width: fillW)
                }
                .shadow(
                    color: primaryTint.opacity(colorScheme == .dark ? (isActiveGlow ? 0.68 : 0.48) : (isActiveGlow ? 0.46 : 0.30)),
                    radius: isActiveGlow ? 10 : 6,
                    y: 1
                )

                // Leading-edge refractive glass droplet bead
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white, Color.white.opacity(0.85), primaryTint.opacity(0.85)],
                            center: UnitPoint(x: 0.35, y: 0.32),
                            startRadius: 0.4,
                            endRadius: 6
                        )
                    )
                    .frame(width: isActiveGlow ? 12.5 : 9.5, height: isActiveGlow ? 12.5 : 9.5)
                    .shadow(color: primaryTint.opacity(0.78), radius: isActiveGlow ? 8 : 5)
                    .offset(x: max(2, fillW - (isActiveGlow ? 7.5 : 6.0)))

                // Interactive hover / touch-drag caustic bead
                if let frac = inspectFraction {
                    let hx = min(max(w * frac, 10), w - 10)
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(colorScheme == .dark ? 0.50 : 0.72))
                        .frame(width: isDragging ? 30 : 22, height: 8)
                        .blur(radius: 4.5)
                        .position(x: hx, y: geo.size.height / 2)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(y: (isPressed || isDragging) ? 1.24 : (inspectFraction != nil ? 1.10 : 1.0))
            .contentShape(Rectangle().inset(by: -8))
            .onContinuousHover(coordinateSpace: .local) { hoverPhase in
                switch hoverPhase {
                case .active(let pt):
                    inspectFraction = min(max(pt.x / w, 0), 1)
                case .ended:
                    if !isDragging {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                            inspectFraction = nil
                        }
                    }
                }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if !isDragging {
                            isDragging = true
                            touchTick += 1
                        }
                        inspectFraction = min(max(value.location.x / w, 0), 1)
                    }
                    .onEnded { _ in
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78)) {
                            isDragging = false
                            inspectFraction = nil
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
                    let pillX = min(max(w * frac - 68, 0), max(0, w - 142))
                    HStack(spacing: 4.5) {
                        Image(systemName: activeEngineBadge.symbol)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(primaryTint)
                        Text(activeEngineBadge.label)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .glassEffect(.regular.tint(primaryTint.opacity(colorScheme == .dark ? 0.16 : 0.08)), in: Capsule())
                    .offset(x: pillX, y: -28)
                    .transition(.opacity.combined(with: .scale(scale: 0.90)))
                    .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80), value: clamped)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.70), value: isActiveGlow)
        }
        .frame(height: 10)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: touchTick)
        #endif
    }
}

// MARK: - 1. Best-Shot Burst Curator & Lens Doctor Stage (.bestshot.json)

struct StudioInteractiveBestShotStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioBestShotDocument?
    @State private var decodedImages: [String: CGImage] = [:]
    @State private var selectedID: String?
    @State private var keptIDs: Set<String> = []
    @State private var compareWithWinner = false
    @State private var copiedFeedback = false
    @State private var selectionTick = 0

    private var selectedShot: StudioBestShotCandidate? {
        guard let doc else { return nil }
        return doc.candidates.first(where: { $0.id == selectedID }) ?? doc.candidates.first
    }

    var body: some View {
        Group {
            if let doc, let shot = selectedShot {
                let primary = vegaColor(fromHex: shot.accentHex, fallback: accentColor)
                let winner = doc.candidates.first
                let canCompare = doc.candidates.count >= 2 && winner?.id != shot.id

                VStack(alignment: .leading, spacing: 12) {
                    // Compact summary header
                    HStack(alignment: .center, spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: shot.rank == 1 ? "crown.fill" : (shot.smudgeDetected ? "exclamationmark.triangle.fill" : "camera.aperture"))
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(shot.smudgeDetected ? Color.orange : primary)
                            Text("#\(shot.rank) · \(shot.badgeText)")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(shot.smudgeDetected ? Color.orange : primary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .glassEffect(.regular.tint((shot.smudgeDetected ? Color.orange : primary).opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Capsule())

                        if doc.duplicateCount > 0 {
                            Text("\(doc.duplicateCount) " + String(localized: "similar"))
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 4)

                        if canCompare {
                            Button {
                                selectionTick += 1
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                    compareWithWinner.toggle()
                                }
                            } label: {
                                Label(String(localized: "vs #1"), systemImage: "rectangle.split.2x1")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(compareWithWinner ? .white : .primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 24)
                                    .background(compareWithWinner ? primary : Color.clear, in: Capsule())
                                    .glassEffect(compareWithWinner ? .regular.tint(primary.opacity(0.35)) : .regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }

                        Text("\(shot.overallScore)")
                            .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(primary)
                            .contentTransition(.numericText())
                    }

                    // Adaptive Photo Stage (Single Hero or Side-by-Side Winner Compare)
                    if compareWithWinner, let winner, winner.id != shot.id {
                        HStack(spacing: 8) {
                            shotPreviewCard(winner, label: "#1 · \(winner.overallScore)", tint: vegaColor(fromHex: winner.accentHex, fallback: accentColor), height: isCompact ? 136 : 168)
                            shotPreviewCard(shot, label: "#\(shot.rank) · \(shot.overallScore)", tint: primary, height: isCompact ? 136 : 168)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    } else {
                        shotPreviewCard(shot, label: shot.filename, tint: primary, height: isCompact ? 172 : 206)
                            .overlay(alignment: .bottomTrailing) {
                                Button {
                                    selectionTick += 1
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72)) {
                                        if keptIDs.contains(shot.id) {
                                            keptIDs.remove(shot.id)
                                        } else {
                                            keptIDs.insert(shot.id)
                                        }
                                    }
                                } label: {
                                    let kept = keptIDs.contains(shot.id)
                                    HStack(spacing: 4) {
                                        Image(systemName: kept ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(kept ? String(localized: "Keep") : String(localized: "Cull"))
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    }
                                    .foregroundStyle(kept ? Color.green : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .padding(10)
                            }
                    }

                    // 4 crisp optical metric pills
                    HStack(spacing: 6) {
                        metricChip(title: String(localized: "Aesthetics"), value: "\(shot.aestheticScore)", tint: primary)
                        metricChip(title: String(localized: "Sharpness"), value: "\(shot.sharpnessScore)", tint: Color.cyan)
                        if let fq = shot.faceQualityScore, shot.faceCount > 0 {
                            metricChip(title: String(localized: "Face"), value: "\(fq)", tint: Color.pink)
                        } else {
                            metricChip(title: String(localized: "Match #1"), value: "\(shot.similarityToWinner)%", tint: Color.indigo)
                        }
                        metricChip(
                            title: shot.smudgeDetected ? String(localized: "Smudge!") : String(localized: "Lens"),
                            value: "\(shot.lensClarityScore)%",
                            tint: shot.smudgeDetected ? Color.orange : Color.green
                        )
                    }

                    // Verdict note
                    Text(shot.verdictNote.isEmpty ? doc.headline : shot.verdictNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    // Horizontal tactile filmstrip selector (for multi-shot bursts)
                    if doc.candidates.count >= 2 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            GlassEffectContainer(spacing: 8) {
                                HStack(spacing: 8) {
                                    ForEach(doc.candidates) { candidate in
                                        let isSelected = candidate.id == shot.id
                                        let isKept = keptIDs.contains(candidate.id)
                                        let cTint = vegaColor(fromHex: candidate.accentHex, fallback: accentColor)

                                        Button {
                                            selectionTick += 1
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                                selectedID = candidate.id
                                                if candidate.rank == 1 { compareWithWinner = false }
                                            }
                                            onAccentChanged(cTint, vegaColor(fromHex: candidate.secondaryHex, fallback: .cyan))
                                        } label: {
                                            ZStack(alignment: .topLeading) {
                                                Group {
                                                    if let cg = decodedImages[candidate.id] {
                                                        Image(decorative: cg, scale: displayScale)
                                                            .resizable()
                                                            .scaledToFill()
                                                    } else {
                                                        LinearGradient(
                                                            colors: [cTint.opacity(0.45), vegaColor(fromHex: candidate.secondaryHex, fallback: .purple).opacity(0.32)],
                                                            startPoint: .topLeading,
                                                            endPoint: .bottomTrailing
                                                        )
                                                    }
                                                }
                                                .frame(width: 66, height: 50)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                                Text("#\(candidate.rank)")
                                                    .font(.system(size: 8.5, weight: .bold, design: .rounded).monospacedDigit())
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1.5)
                                                    .background(Color.black.opacity(0.55), in: Capsule())
                                                    .padding(4)
                                            }
                                            .overlay(alignment: .bottomTrailing) {
                                                Circle()
                                                    .fill(candidate.smudgeDetected ? Color.orange : (isKept ? Color.green : Color.secondary.opacity(0.45)))
                                                    .frame(width: 8, height: 8)
                                                    .overlay(Circle().stroke(Color.white, lineWidth: 1))
                                                    .padding(4)
                                            }
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(isSelected ? cTint : Color.white.opacity(colorScheme == .dark ? 0.14 : 0.35), lineWidth: isSelected ? 2.2 : 0.8)
                                            }
                                            .scaleEffect(isSelected ? 1.04 : 0.96)
                                        }
                                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.05, pressedScale: 0.94))
                                    }
                                }
                                .padding(.vertical, 2)
                                .padding(.horizontal, 1)
                            }
                        }
                    }

                    // Minimal bottom utility bar
                    HStack(spacing: 8) {
                        Text(String(localized: "Kept \(keptIDs.count) of \(doc.totalAnalyzed)"))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)

                        if !shot.cameraSummary.isEmpty {
                            Text("· \(shot.cameraSummary)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(StudioVegaAppleEngines.generateBestShotMarkdown(for: doc, keptIDs: keptIDs))
                            copiedFeedback = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedFeedback = false
                            }
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy Picks"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectionTick)
        #endif
        .task(id: url) {
            let loaded: (StudioBestShotDocument?, [String: CGImage]) = await Task.detached(priority: .userInitiated) {
                guard let parsed = StudioVegaAppleEngines.parseBestShot(from: url) else { return (nil, [:]) }
                var imgs: [String: CGImage] = [:]
                for c in parsed.candidates {
                    if let cg = vegaDecodeBase64CGImage(c.previewJPEGBase64) {
                        imgs[c.id] = cg
                    }
                }
                return (parsed, imgs)
            }.value
            doc = loaded.0
            decodedImages = loaded.1
            if let parsed = loaded.0 {
                selectedID = parsed.candidates.first?.id
                keptIDs = Set(parsed.candidates.filter(\.recommendedKeep).map(\.id))
                onAccentChanged(
                    vegaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    vegaColor(fromHex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }

    private func shotPreviewCard(_ shot: StudioBestShotCandidate, label: String, tint: Color, height: CGFloat) -> some View {
        ZStack {
            if let cg = decodedImages[shot.id] {
                Image(decorative: cg, scale: displayScale)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [
                        tint.opacity(colorScheme == .dark ? 0.36 : 0.24),
                        vegaColor(fromHex: shot.secondaryHex, fallback: .purple).opacity(colorScheme == .dark ? 0.24 : 0.14)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .overlay {
                    VStack(spacing: 6) {
                        Image(systemName: shot.smudgeDetected ? "camera.metering.unknown" : "photo.stack")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(tint)
                        Text(shot.filename)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.48), lineWidth: 0.9)
        }
        .overlay(alignment: .bottomLeading) {
            Text(label)
                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .glassEffect(.regular, in: Capsule())
                .padding(10)
        }
    }

    private func metricChip(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background {
            LiquidGlassControlSurface(cornerRadius: 12)
        }
    }
}

// MARK: - 2. Sound Event Radar & Acoustic Timeline Stage (.soundradar.json)

@MainActor
@Observable
private final class StudioSoundRadarPlayer {
    var isPlaying = false
    var currentTime: Double = 0
    private var player: AVAudioPlayer?
    private var timerTask: Task<Void, Never>?

    func load(url: URL?) {
        stop()
        guard let url else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
    }

    func seekAndPlay(to seconds: Double) {
        guard let player else { return }
        player.currentTime = min(max(0, seconds), max(0, player.duration - 0.1))
        currentTime = player.currentTime
        if !player.isPlaying {
            player.play()
        }
        isPlaying = true
        startTicker()
    }

    func togglePlay() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            timerTask?.cancel()
        } else {
            player.play()
            isPlaying = true
            startTicker()
        }
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
    }

    var canPlayAudio: Bool { player != nil }

    private func startTicker() {
        timerTask?.cancel()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { break }
                self.currentTime = player.currentTime
                if !player.isPlaying {
                    self.isPlaying = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }
}

struct StudioInteractiveSoundRadarStage: View {
    let url: URL
    var companionAudioURL: URL? = nil
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNS

    @State private var doc: StudioSoundRadarDocument?
    @State private var selectedCategory: String = "all"
    @State private var selectedEventID: Int? = nil
    @State private var copiedMode: String? = nil
    @State private var player = StudioSoundRadarPlayer()
    @State private var selectionTick = 0

    private var categories: [(id: String, title: String)] {
        [
            ("all", String(localized: "All")),
            ("voice", String(localized: "Voice")),
            ("music", String(localized: "Music")),
            ("ambient", String(localized: "Ambient")),
            ("fx", "FX")
        ]
    }

    var body: some View {
        Group {
            if let doc {
                let filtered = selectedCategory == "all"
                    ? doc.events
                    : doc.events.filter { $0.category == selectedCategory }
                let activeEvent = filtered.first(where: { $0.id == selectedEventID }) ?? filtered.first

                VStack(alignment: .leading, spacing: 12) {
                    // Header row: Environment pill + optional play button
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "waveform.badge.magnifyingglass")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(accentColor)
                            Text(doc.environmentLabel)
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(accentColor)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .glassEffect(.regular.tint(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Capsule())

                        Text("\(doc.events.count) " + String(localized: "events") + " · \(vegaFormatTime(doc.durationSeconds))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 4)

                        if player.canPlayAudio {
                            Button {
                                player.togglePlay()
                            } label: {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 28)
                                    .background(accentColor, in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }

                    // Interactive waveform + color-coded radar event bands
                    VStack(alignment: .leading, spacing: 8) {
                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            let h = geo.size.height
                            let dur = max(1.0, doc.durationSeconds)
                            let bars = doc.waveformBars

                            ZStack(alignment: .leading) {
                                // Event duration highlight bands
                                ForEach(filtered.prefix(36)) { ev in
                                    let sx = CGFloat(ev.startSeconds / dur) * w
                                    let ex = CGFloat(max(ev.endSeconds, ev.startSeconds + dur * 0.025) / dur) * w
                                    let isSel = activeEvent?.id == ev.id
                                    let tint = vegaColor(fromHex: ev.colorHex, fallback: accentColor)
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(tint.opacity(isSel ? (colorScheme == .dark ? 0.34 : 0.24) : (colorScheme == .dark ? 0.14 : 0.10)))
                                        .overlay(alignment: .top) {
                                            Capsule()
                                                .fill(tint.opacity(isSel ? 1.0 : 0.7))
                                                .frame(height: isSel ? 3 : 2)
                                        }
                                        .frame(width: max(6, ex - sx), height: h)
                                        .offset(x: sx)
                                }

                                // RMS Waveform bars
                                HStack(alignment: .center, spacing: 2) {
                                    ForEach(Array(bars.enumerated()), id: \.offset) { idx, amp in
                                        let barFrac = Double(idx) / Double(max(1, bars.count - 1))
                                        let barSec = barFrac * dur
                                        let match = filtered.first(where: { barSec >= $0.startSeconds && barSec <= $0.endSeconds })
                                        let barColor = match.map { vegaColor(fromHex: $0.colorHex, fallback: accentColor) } ?? Color.primary.opacity(colorScheme == .dark ? 0.30 : 0.22)
                                        Capsule(style: .continuous)
                                            .fill(barColor.opacity(match != nil ? 0.92 : 0.55))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: max(5, CGFloat(amp) * (h - 20)))
                                    }
                                }
                                .padding(.horizontal, 4)

                                // Live playhead
                                if player.isPlaying || player.currentTime > 0.05 {
                                    let px = CGFloat(min(1, player.currentTime / dur)) * w
                                    Capsule()
                                        .fill(Color.primary)
                                        .frame(width: 2, height: h - 4)
                                        .offset(x: px)
                                }
                            }
                            .contentShape(Rectangle())
                            .onTapGesture { pt in
                                let tappedSec = Double(min(max(pt.x / w, 0), 1)) * dur
                                if let nearest = filtered.min(by: { abs(($0.startSeconds + $0.endSeconds) * 0.5 - tappedSec) < abs(($1.startSeconds + $1.endSeconds) * 0.5 - tappedSec) }) {
                                    selectionTick += 1
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.78)) {
                                        selectedEventID = nearest.id
                                    }
                                    onAccentChanged(vegaColor(fromHex: nearest.colorHex, fallback: accentColor), vegaColor(fromHex: doc.secondaryHex, fallback: .purple))
                                }
                                if player.canPlayAudio {
                                    player.seekAndPlay(to: tappedSec)
                                }
                            }
                        }
                        .frame(height: isCompact ? 86 : 102)

                        // Active radar event readout capsule
                        if let ev = activeEvent {
                            let tint = vegaColor(fromHex: ev.colorHex, fallback: accentColor)
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(tint)
                                    .frame(width: 8, height: 8)
                                    .shadow(color: tint.opacity(0.6), radius: 4)
                                Text(ev.label)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                Text("\(vegaFormatTime(ev.startSeconds)) – \(vegaFormatTime(ev.endSeconds))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 4)
                                Text("\(Int((ev.confidence * 100).rounded()))%")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(tint)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(tint.opacity(colorScheme == .dark ? 0.14 : 0.08), in: Capsule())
                        }
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }

                    // Category filter pills with matchedGeometryEffect
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                ForEach(categories, id: \.id) { cat in
                                    let isSel = selectedCategory == cat.id
                                    Button {
                                        selectionTick += 1
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                                            selectedCategory = cat.id
                                            selectedEventID = nil
                                        }
                                    } label: {
                                        Text(cat.title)
                                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                            .foregroundStyle(isSel ? .white : .secondary)
                                            .padding(.horizontal, 10)
                                            .frame(height: 24)
                                            .background {
                                                if isSel {
                                                    Capsule().fill(accentColor)
                                                        .matchedGeometryEffect(id: "vegaRadarFilter", in: filterNS)
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                    }

                    // Top acoustic signatures confidence strip
                    if !doc.signatures.isEmpty {
                        let visibleSigs = (selectedCategory == "all" ? doc.signatures : doc.signatures.filter { $0.category == selectedCategory }).prefix(4)
                        VStack(spacing: 6) {
                            ForEach(Array(visibleSigs)) { sig in
                                let sTint = vegaColor(fromHex: sig.colorHex, fallback: accentColor)
                                Button {
                                    if let firstMatch = doc.events.first(where: { $0.identifier == sig.id }) {
                                        selectionTick += 1
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.78)) {
                                            selectedEventID = firstMatch.id
                                        }
                                        if player.canPlayAudio {
                                            player.seekAndPlay(to: firstMatch.startSeconds)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(sig.label)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .frame(width: isCompact ? 104 : 132, alignment: .leading)
                                            .lineLimit(1)

                                        GeometryReader { barGeo in
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                                                Capsule()
                                                    .fill(LinearGradient(colors: [sTint, sTint.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                                                    .frame(width: max(8, barGeo.size.width * CGFloat(sig.peakConfidence)))
                                            }
                                        }
                                        .frame(height: 6)

                                        Text("\(Int((sig.peakConfidence * 100).rounded()))%")
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .frame(width: 34, alignment: .trailing)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Bottom export buttons (Markers & SDH SRT)
                    HStack(spacing: 6) {
                        Text(doc.headline)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                Button {
                                    onCopyText(StudioVegaAppleEngines.generateSoundRadarMarkers(for: doc))
                                    flashCopied("markers")
                                } label: {
                                    Label(copiedMode == "markers" ? String(localized: "Copied") : String(localized: "Markers"), systemImage: copiedMode == "markers" ? "checkmark" : "list.bullet")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(copiedMode == "markers" ? Color.green : Color.primary)
                                        .padding(.horizontal, 9)
                                        .frame(height: 26)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                Button {
                                    onCopyText(StudioVegaAppleEngines.generateSoundRadarSDH(for: doc))
                                    flashCopied("sdh")
                                } label: {
                                    Label(copiedMode == "sdh" ? String(localized: "Copied") : "SDH .srt", systemImage: copiedMode == "sdh" ? "checkmark" : "captions.bubble")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(copiedMode == "sdh" ? Color.green : Color.primary)
                                        .padding(.horizontal, 9)
                                        .frame(height: 26)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 150)
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectionTick)
        #endif
        .onDisappear { player.stop() }
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                StudioVegaAppleEngines.parseSoundRadar(from: url)
            }.value
            doc = parsed
            player.load(url: companionAudioURL)
            if let parsed {
                selectedEventID = parsed.events.first?.id
                onAccentChanged(
                    vegaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    vegaColor(fromHex: parsed.secondaryHex, fallback: .purple)
                )
            }
        }
    }

    private func flashCopied(_ key: String) {
        copiedMode = key
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedMode == key { copiedMode = nil }
        }
    }
}

// MARK: - 3. Privacy & Forensics Shield Stage (.privacyshield.json)

struct StudioInteractivePrivacyShieldStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onRunFollowUp: (String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var catNS

    @State private var doc: StudioPrivacyShieldDocument?
    @State private var selectedCategory = "all"
    @State private var revealRawValues = false
    @State private var selectedScrubIDs: Set<String> = []
    @State private var copiedFeedback = false
    @State private var selectionTick = 0

    private var categories: [(id: String, title: String)] {
        [
            ("all", String(localized: "All")),
            ("location", String(localized: "Location")),
            ("pii", "PII"),
            ("metadata", String(localized: "Metadata")),
            ("visual", String(localized: "Visual"))
        ]
    }

    private func severityTint(_ sev: String) -> Color {
        switch sev {
        case "high": .red
        case "medium": .orange
        default: .cyan
        }
    }

    var body: some View {
        Group {
            if let doc {
                let shieldTint = vegaColor(fromHex: doc.accentHex, fallback: accentColor)
                let visibleFindings = selectedCategory == "all"
                    ? doc.findings
                    : doc.findings.filter { $0.category == selectedCategory }

                VStack(alignment: .leading, spacing: 12) {
                    // Hero Safety Ring + Verdict
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 5)
                            Circle()
                                .trim(from: 0, to: CGFloat(doc.safetyScore) / 100.0)
                                .stroke(
                                    AngularGradient(colors: [shieldTint, vegaColor(fromHex: doc.secondaryHex, fallback: .cyan), shieldTint], center: .center),
                                    style: StrokeStyle(lineWidth: 5, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                                .shadow(color: shieldTint.opacity(0.45), radius: 5)
                            VStack(spacing: 0) {
                                Text("\(doc.safetyScore)")
                                    .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(shieldTint)
                                Text(doc.riskLevel.uppercased())
                                    .font(.system(size: 7, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 58, height: 58)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(doc.headline)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            HStack(spacing: 6) {
                                Text(doc.fileKindLabel)
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(shieldTint.opacity(0.16), in: Capsule())
                                    .foregroundStyle(shieldTint)
                                if !doc.fileSizeLabel.isEmpty {
                                    Text(doc.fileSizeLabel)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Text("SHA · \(doc.sha256Short)")
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }

                    // Native Apple MapKit mini pin preview when GPS location is embedded
                    if doc.hasGPS, let lat = doc.latitude, let lon = doc.longitude {
                        let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
                        let region = MKCoordinateRegion(
                            center: coord,
                            span: MKCoordinateSpan(latitudeDelta: 0.018, longitudeDelta: 0.018)
                        )
                        Map(initialPosition: .region(region), interactionModes: []) {
                            Marker(String(localized: "EXIF GPS"), coordinate: coord)
                                .tint(.red)
                        }
                        .frame(height: isCompact ? 84 : 96)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            if !revealRawValues {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(.ultraThinMaterial)
                                    .overlay {
                                        Label(String(localized: "Embedded GPS hidden · Tap eye to peek"), systemImage: "location.slash.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                            }
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.red.opacity(0.32), lineWidth: 0.9)
                        }
                    }

                    // Filter chips + Mask/Peek toggle
                    if !doc.findings.isEmpty {
                        HStack(spacing: 6) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                GlassEffectContainer(spacing: 3) {
                                    HStack(spacing: 3) {
                                        ForEach(categories, id: \.id) { cat in
                                            let isSel = selectedCategory == cat.id
                                            Button {
                                                selectionTick += 1
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.80)) {
                                                    selectedCategory = cat.id
                                                }
                                            } label: {
                                                Text(cat.title)
                                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                                    .foregroundStyle(isSel ? .white : .secondary)
                                                    .padding(.horizontal, 8)
                                                    .frame(height: 23)
                                                    .background {
                                                        if isSel {
                                                            Capsule().fill(shieldTint)
                                                                .matchedGeometryEffect(id: "vegaPrivacyCat", in: catNS)
                                                        }
                                                    }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(2)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                            }

                            Button {
                                selectionTick += 1
                                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.78)) {
                                    revealRawValues.toggle()
                                }
                            } label: {
                                Image(systemName: revealRawValues ? "eye.fill" : "eye.slash")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(revealRawValues ? shieldTint : .secondary)
                                    .frame(width: 27, height: 27)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help(revealRawValues ? "Mask sensitive values" : "Reveal detected values")
                        }

                        // Compact interactive scrub checklist
                        VStack(spacing: 6) {
                            ForEach(visibleFindings.prefix(6)) { item in
                                let checked = selectedScrubIDs.contains(item.id)
                                let sTint = severityTint(item.severity)
                                Button {
                                    selectionTick += 1
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                        if checked { selectedScrubIDs.remove(item.id) }
                                        else { selectedScrubIDs.insert(item.id) }
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(checked ? shieldTint : .secondary.opacity(0.45))

                                        VStack(alignment: .leading, spacing: 1.5) {
                                            HStack(spacing: 5) {
                                                Text(item.label)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Circle()
                                                    .fill(sTint)
                                                    .frame(width: 5.5, height: 5.5)
                                            }
                                            Text(revealRawValues ? item.rawValue : item.maskedValue)
                                                .font(.system(size: 10.5, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background { LiquidGlassControlSurface(cornerRadius: 12) }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Bottom bar: One-tap clean copy action + copy report
                    HStack(spacing: 8) {
                        Button {
                            onRunFollowUp(doc.recommendedScrubPrompt)
                        } label: {
                            Label(String(localized: "Clean & Scrub Copy"), systemImage: "sparkles.rectangle.stack")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .background(shieldTint, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(StudioVegaAppleEngines.generatePrivacyReportMarkdown(for: doc, selectedIDs: selectedScrubIDs))
                            copiedFeedback = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedFeedback = false
                            }
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy Audit"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 150)
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectionTick)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                StudioVegaAppleEngines.parsePrivacyShield(from: url)
            }.value
            doc = parsed
            if let parsed {
                selectedScrubIDs = Set(parsed.findings.filter(\.scrubRecommended).map(\.id))
                onAccentChanged(
                    vegaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    vegaColor(fromHex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }
}

// MARK: - 4. Video Hook & Pacing Director Stage (.pacedirector.json)

struct StudioInteractivePaceDirectorStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeNS

    @State private var doc: StudioPaceDirectorDocument?
    @State private var thumbs: [Int: CGImage] = [:]
    @State private var selectedIndex: Int = 0
    @State private var mode: Int = 0 // 0: Timeline, 1: Hooks & Tips
    @State private var copiedTag: String? = nil
    @State private var selectionTick = 0

    var body: some View {
        Group {
            if let doc {
                let primary = vegaColor(fromHex: doc.accentHex, fallback: accentColor)
                let secondary = vegaColor(fromHex: doc.secondaryHex, fallback: .purple)
                let activeBeat = doc.beats.indices.contains(selectedIndex) ? doc.beats[selectedIndex] : doc.beats[0]

                VStack(alignment: .leading, spacing: 12) {
                    // Header KPI Strip + Mode switcher
                    HStack(spacing: 8) {
                        scorePill(label: String(localized: "3s Hook"), value: "\(doc.hookScore)", tint: primary)
                        scorePill(label: String(localized: "Pacing"), value: "\(doc.pacingScore)", tint: secondary)
                        scorePill(label: String(localized: "Avg Cut"), value: String(format: "%.1fs", doc.avgCutSeconds), tint: .cyan)

                        Spacer(minLength: 4)

                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                modeTab(title: String(localized: "Rhythm"), idx: 0, tint: primary)
                                modeTab(title: String(localized: "Hooks"), idx: 1, tint: primary)
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                    }

                    if mode == 0 {
                        // Active beat preview frame
                        ZStack {
                            if let cg = thumbs[activeBeat.id] {
                                Image(decorative: cg, scale: displayScale)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(maxWidth: .infinity)
                                    .frame(height: isCompact ? 132 : 158)
                                    .clipped()
                            } else {
                                LinearGradient(
                                    colors: [primary.opacity(0.32), secondary.opacity(0.24)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .overlay {
                                    VStack(spacing: 4) {
                                        Image(systemName: activeBeat.isBestThumbnail ? "star.fill" : "film")
                                            .font(.system(size: 24, weight: .light))
                                            .foregroundStyle(primary)
                                        Text("\(vegaFormatTime(activeBeat.timeSeconds)) · \(doc.resolutionLabel) · \(doc.fpsLabel)")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: isCompact ? 132 : 158)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            HStack(spacing: 5) {
                                if activeBeat.isBestThumbnail {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.yellow)
                                }
                                Text(vegaFormatTime(activeBeat.timeSeconds))
                                    .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                if activeBeat.isSceneCut {
                                    Text("· CUT")
                                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                                        .foregroundStyle(primary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .glassEffect(.regular, in: Capsule())
                            .padding(8)
                        }
                        .overlay(alignment: .bottomLeading) {
                            Text(activeBeat.note)
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .glassEffect(.regular, in: Capsule())
                                .padding(8)
                        }

                        // Retention & Energy Curve Canvas (visual change + audio energy + cut spikes)
                        VStack(spacing: 6) {
                            GeometryReader { geo in
                                let w = max(geo.size.width, 1)
                                let h = geo.size.height
                                let count = max(1, doc.beats.count)

                                ZStack(alignment: .leading) {
                                    Canvas { ctx, size in
                                        let stepX = count > 1 ? size.width / CGFloat(count - 1) : size.width
                                        var visualPath = Path()
                                        var audioPath = Path()
                                        for (i, b) in doc.beats.enumerated() {
                                            let x = CGFloat(i) * stepX
                                            let vy = size.height * (1.0 - CGFloat(0.14 + b.visualChange * 0.78))
                                            let ay = size.height * (1.0 - CGFloat(0.10 + b.audioEnergy * 0.72))
                                            if i == 0 {
                                                visualPath.move(to: CGPoint(x: x, y: vy))
                                                audioPath.move(to: CGPoint(x: x, y: ay))
                                            } else {
                                                let prevX = CGFloat(i - 1) * stepX
                                                let midX = (prevX + x) * 0.5
                                                let pvy = size.height * (1.0 - CGFloat(0.14 + doc.beats[i - 1].visualChange * 0.78))
                                                let pay = size.height * (1.0 - CGFloat(0.10 + doc.beats[i - 1].audioEnergy * 0.72))
                                                visualPath.addCurve(to: CGPoint(x: x, y: vy), control1: CGPoint(x: midX, y: pvy), control2: CGPoint(x: midX, y: vy))
                                                audioPath.addCurve(to: CGPoint(x: x, y: ay), control1: CGPoint(x: midX, y: pay), control2: CGPoint(x: midX, y: ay))
                                            }
                                            if b.isSceneCut {
                                                var cutLine = Path()
                                                cutLine.move(to: CGPoint(x: x, y: 2))
                                                cutLine.addLine(to: CGPoint(x: x, y: size.height - 2))
                                                ctx.stroke(cutLine, with: .color(primary.opacity(0.32)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                                            }
                                        }
                                        ctx.stroke(audioPath, with: .color(secondary.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                                        ctx.stroke(visualPath, with: .color(primary), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                                    }

                                    // Selected beat scrub pin
                                    let stepX = count > 1 ? w / CGFloat(count - 1) : 0
                                    let sx = CGFloat(selectedIndex) * stepX
                                    let sy = h * (1.0 - CGFloat(0.14 + activeBeat.visualChange * 0.78))
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().stroke(primary, lineWidth: 2.5))
                                        .shadow(color: primary.opacity(0.6), radius: 4)
                                        .position(x: min(max(sx, 6), w - 6), y: sy)
                                }
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { val in
                                            let frac = min(max(val.location.x / w, 0), 1)
                                            let idx = min(count - 1, max(0, Int((frac * Double(count - 1)).rounded())))
                                            if idx != selectedIndex {
                                                selectedIndex = idx
                                                selectionTick += 1
                                            }
                                        }
                                )
                            }
                            .frame(height: 54)

                            // Compact interactive beat dot strip
                            HStack(spacing: 4) {
                                ForEach(Array(doc.beats.enumerated()), id: \.element.id) { idx, b in
                                    Button {
                                        selectionTick += 1
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                            selectedIndex = idx
                                        }
                                    } label: {
                                        Capsule()
                                            .fill(idx == selectedIndex ? primary : (b.isBestThumbnail ? Color.yellow.opacity(0.85) : Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.12)))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: idx == selectedIndex ? 6 : 4)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(10)
                        .background { LiquidGlassControlSurface(cornerRadius: 14) }
                    } else {
                        // Hooks & Director Coaching Cards
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(doc.titleHooks.enumerated()), id: \.offset) { idx, hook in
                                let key = "hook-\(idx)"
                                Button {
                                    onCopyText(hook)
                                    flashCopied(key)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: copiedTag == key ? "checkmark.circle.fill" : "sparkles")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(copiedTag == key ? Color.green : primary)
                                        Text(hook)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                        Spacer(minLength: 4)
                                        Image(systemName: "doc.on.doc")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8)
                                    .background { LiquidGlassControlSurface(cornerRadius: 12) }
                                }
                                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.01, pressedScale: 0.98))
                            }

                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(doc.coachingTips, id: \.self) { tip in
                                    HStack(alignment: .top, spacing: 6) {
                                        Circle().fill(secondary).frame(width: 5, height: 5).padding(.top, 5)
                                        Text(tip)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.top, 2)
                        }
                        .transition(.opacity)
                    }

                    // Footer metadata & copy brief
                    HStack(spacing: 6) {
                        Text("\(doc.pacingStyle) · \(doc.sceneCutCount) " + String(localized: "cuts") + (doc.isHDR ? " · HDR" : ""))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button {
                            onCopyText(StudioVegaAppleEngines.generatePaceDirectorMarkdown(for: doc))
                            flashCopied("all")
                        } label: {
                            Label(copiedTag == "all" ? String(localized: "Copied") : String(localized: "Copy Brief"), systemImage: copiedTag == "all" ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(copiedTag == "all" ? Color.green : Color.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectionTick)
        #endif
        .task(id: url) {
            let loaded: (StudioPaceDirectorDocument?, [Int: CGImage]) = await Task.detached(priority: .userInitiated) {
                guard let parsed = StudioVegaAppleEngines.parsePaceDirector(from: url) else { return (nil, [:]) }
                var map: [Int: CGImage] = [:]
                for b in parsed.beats {
                    if let cg = vegaDecodeBase64CGImage(b.thumbnailJPEGBase64) { map[b.id] = cg }
                }
                return (parsed, map)
            }.value
            doc = loaded.0
            thumbs = loaded.1
            if let parsed = loaded.0 {
                selectedIndex = parsed.bestThumbnailIndex
                onAccentChanged(
                    vegaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    vegaColor(fromHex: parsed.secondaryHex, fallback: .purple)
                )
            }
        }
    }

    private func scorePill(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
            Text(label)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .glassEffect(.regular.tint(tint.opacity(colorScheme == .dark ? 0.16 : 0.08)), in: Capsule())
    }

    private func modeTab(title: String, idx: Int, tint: Color) -> some View {
        Button {
            selectionTick += 1
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                mode = idx
            }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(mode == idx ? .white : .secondary)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background {
                    if mode == idx {
                        Capsule().fill(tint).matchedGeometryEffect(id: "vegaPaceMode", in: modeNS)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func flashCopied(_ tag: String) {
        copiedTag = tag
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedTag == tag { copiedTag = nil }
        }
    }
}

// MARK: - 5. Semantic Vault & Multi-Doc Atlas Stage (.semanticatlas.json)

struct StudioInteractiveSemanticAtlasStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color?, Color?) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabNS

    @State private var doc: StudioSemanticAtlasDocument?
    @State private var mode: Int = 0 // 0: Constellation, 1: Matrix, 2: Brief
    @State private var selectedNodeID: Int = 0
    @State private var searchQuery: String = ""
    @State private var nodeOffsets: [Int: CGSize] = [:]
    @State private var copiedFeedback = false
    @State private var selectionTick = 0

    private func matchesSearch(_ node: StudioSemanticNode) -> Bool {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        return node.title.lowercased().contains(q)
            || node.clusterName.lowercased().contains(q)
            || node.excerpt.lowercased().contains(q)
            || node.keywords.contains(where: { $0.lowercased().contains(q) })
    }

    private func similarityBetween(_ a: Int, _ b: Int, edges: [StudioSemanticEdge]) -> Double {
        if a == b { return 1.0 }
        return edges.first(where: { ($0.sourceID == a && $0.targetID == b) || ($0.sourceID == b && $0.targetID == a) })?.similarity ?? 0.0
    }

    var body: some View {
        Group {
            if let doc {
                let activeNode = doc.nodes.first(where: { $0.id == selectedNodeID }) ?? doc.nodes[0]
                let nodeTint = vegaColor(fromHex: activeNode.clusterHex, fallback: accentColor)

                VStack(alignment: .leading, spacing: 12) {
                    // Header: Live search pill + segmented mode switcher
                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                            TextField(String(localized: "Search concepts…"), text: $searchQuery)
                                .textFieldStyle(.plain)
                                .font(.caption)
                            if !searchQuery.isEmpty {
                                Button {
                                    searchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 9)
                        .frame(height: 27)
                        .glassEffect(.regular, in: Capsule())

                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                atlasTab(title: String(localized: "Map"), idx: 0, tint: nodeTint)
                                atlasTab(title: String(localized: "Matrix"), idx: 1, tint: nodeTint)
                                atlasTab(title: String(localized: "Brief"), idx: 2, tint: nodeTint)
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                    }

                    if mode == 0 {
                        // Interactive 2D Semantic Constellation Canvas
                        GeometryReader { geo in
                            let w = max(geo.size.width, 1)
                            let h = max(geo.size.height, 1)

                            ZStack {
                                // Cosine-weighted luminous edges
                                Canvas { ctx, size in
                                    for edge in doc.edges where edge.similarity >= 0.24 {
                                        guard let a = doc.nodes.first(where: { $0.id == edge.sourceID }),
                                              let b = doc.nodes.first(where: { $0.id == edge.targetID }) else { continue }
                                        let oa = nodeOffsets[a.id] ?? .zero
                                        let ob = nodeOffsets[b.id] ?? .zero
                                        let pa = CGPoint(x: a.x * size.width + oa.width, y: a.y * size.height + oa.height)
                                        let pb = CGPoint(x: b.x * size.width + ob.width, y: b.y * size.height + ob.height)
                                        let touchesSelected = (a.id == activeNode.id || b.id == activeNode.id)
                                        var path = Path()
                                        path.move(to: pa)
                                        path.addLine(to: pb)
                                        let alpha = touchesSelected ? (0.35 + edge.similarity * 0.55) : (0.08 + edge.similarity * 0.22)
                                        let lineColor = edge.isNearDuplicate ? Color.orange : nodeTint
                                        ctx.stroke(path, with: .color(lineColor.opacity(alpha)), lineWidth: touchesSelected ? CGFloat(1.2 + edge.similarity * 2.0) : 1.0)
                                    }
                                }

                                // Draggable, tappable Liquid Glass concept nodes
                                ForEach(doc.nodes) { node in
                                    let isSel = node.id == activeNode.id
                                    let matched = matchesSearch(node)
                                    let cTint = vegaColor(fromHex: node.clusterHex, fallback: accentColor)
                                    let off = nodeOffsets[node.id] ?? .zero

                                    VStack(spacing: 3) {
                                        HStack(spacing: 4) {
                                            Circle()
                                                .fill(cTint)
                                                .frame(width: isSel ? 8 : 6.5, height: isSel ? 8 : 6.5)
                                                .shadow(color: cTint.opacity(0.75), radius: isSel ? 5 : 2)
                                            Text(node.title)
                                                .font(.system(size: isSel ? 10.5 : 9.5, weight: isSel ? .bold : .semibold, design: .rounded))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, isSel ? 10 : 8)
                                        .padding(.vertical, isSel ? 5.5 : 4)
                                        .glassEffect(
                                            isSel ? .regular.tint(cTint.opacity(colorScheme == .dark ? 0.34 : 0.22)) : .regular.interactive(),
                                            in: Capsule()
                                        )
                                        .overlay {
                                            if isSel {
                                                Capsule().strokeBorder(cTint.opacity(0.85), lineWidth: 1.2)
                                            }
                                        }
                                    }
                                    .frame(maxWidth: 148)
                                    .scaleEffect(isSel ? 1.08 : (matched ? 1.0 : 0.86))
                                    .opacity(matched ? 1.0 : 0.28)
                                    .position(x: min(max(node.x * w + off.width, 46), w - 46), y: min(max(node.y * h + off.height, 20), h - 20))
                                    .onTapGesture {
                                        selectionTick += 1
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.76)) {
                                            selectedNodeID = node.id
                                        }
                                        onAccentChanged(cTint, vegaColor(fromHex: doc.secondaryHex, fallback: .cyan))
                                    }
                                    .gesture(
                                        DragGesture(minimumDistance: 4)
                                            .onChanged { val in
                                                nodeOffsets[node.id] = val.translation
                                            }
                                            .onEnded { _ in
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.68)) {
                                                    nodeOffsets[node.id] = .zero
                                                }
                                            }
                                    )
                                }
                            }
                        }
                        .frame(height: isCompact ? 176 : 206)
                        .background { LiquidGlassControlSurface(cornerRadius: 16) }

                        // Selected node compact inspector card
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(activeNode.title)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(activeNode.clusterName)
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .foregroundStyle(nodeTint)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(nodeTint.opacity(0.16), in: Capsule())
                                Spacer(minLength: 4)
                                Text("\(activeNode.wordCount)w · \(activeNode.languageCode.uppercased())")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            if !activeNode.excerpt.isEmpty {
                                Text(activeNode.excerpt)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            if !activeNode.keywords.isEmpty {
                                HStack(spacing: 4) {
                                    ForEach(activeNode.keywords.prefix(4), id: \.self) { kw in
                                        Text("#\(kw)")
                                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                                            .foregroundStyle(nodeTint)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(nodeTint.opacity(0.10), in: Capsule())
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background { LiquidGlassControlSurface(cornerRadius: 13) }
                    } else if mode == 1 {
                        // Pairwise Cosine Similarity Matrix
                        let displayNodes = Array(doc.nodes.prefix(6))
                        VStack(spacing: 4) {
                            HStack(spacing: 4) {
                                Color.clear.frame(width: 66, height: 18)
                                ForEach(displayNodes) { col in
                                    Text(String(col.title.prefix(6)))
                                        .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.secondary)
                                        .frame(maxWidth: .infinity)
                                        .lineLimit(1)
                                }
                            }
                            ForEach(displayNodes) { row in
                                HStack(spacing: 4) {
                                    Text(row.title)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .frame(width: 66, alignment: .leading)
                                        .lineLimit(1)
                                    ForEach(displayNodes) { col in
                                        let sim = similarityBetween(row.id, col.id, edges: doc.edges)
                                        let pct = Int((sim * 100).rounded())
                                        let isDiag = row.id == col.id
                                        Text(isDiag ? "—" : "\(pct)")
                                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(isDiag ? Color.secondary : (sim >= 0.65 ? Color.white : Color.primary))
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 26)
                                            .background(
                                                isDiag
                                                    ? Color.primary.opacity(0.05)
                                                    : nodeTint.opacity(0.12 + sim * 0.72),
                                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            )
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background { LiquidGlassControlSurface(cornerRadius: 14) }
                    } else {
                        // Synthesized Digest, Themes & Gaps
                        VStack(alignment: .leading, spacing: 8) {
                            Text(doc.digest)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineSpacing(2)

                            if !doc.themes.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 5) {
                                        ForEach(doc.themes, id: \.self) { t in
                                            Text(t)
                                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                                .foregroundStyle(nodeTint)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3.5)
                                                .glassEffect(.regular.tint(nodeTint.opacity(0.16)), in: Capsule())
                                        }
                                    }
                                }
                            }

                            ForEach(doc.gapsAndConflicts, id: \.self) { g in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(nodeTint)
                                        .padding(.top, 2)
                                    Text(g)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(12)
                        .background { LiquidGlassControlSurface(cornerRadius: 14) }
                    }

                    // Footer
                    HStack(spacing: 6) {
                        Text("\(doc.embeddingEngineLabel) · \(doc.clusterCount) " + String(localized: "clusters") + " · \(doc.avgSimilarityPercent)%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            onCopyText(StudioVegaAppleEngines.generateSemanticAtlasMarkdown(for: doc))
                            copiedFeedback = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedFeedback = false
                            }
                        } label: {
                            Label(copiedFeedback ? String(localized: "Copied") : String(localized: "Copy Atlas"), systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(copiedFeedback ? Color.green : Color.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectionTick)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                StudioVegaAppleEngines.parseSemanticAtlas(from: url)
            }.value
            doc = parsed
            if let parsed {
                selectedNodeID = parsed.nodes.first?.id ?? 0
                onAccentChanged(
                    vegaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    vegaColor(fromHex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }

    private func atlasTab(title: String, idx: Int, tint: Color) -> some View {
        Button {
            selectionTick += 1
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                mode = idx
            }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(mode == idx ? .white : .secondary)
                .padding(.horizontal, 8)
                .frame(height: 23)
                .background {
                    if mode == idx {
                        Capsule().fill(tint).matchedGeometryEffect(id: "vegaAtlasTab", in: tabNS)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}
