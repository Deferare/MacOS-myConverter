import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Altair Shared Helpers

private enum StudioAltairStageHelpers {
    static func copyText(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
    }

    static func colorFromHex(_ hex: String, fallback: Color = .accentColor) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let intVal = UInt64(cleaned, radix: 16) else {
            return fallback
        }
        let r = Double((intVal >> 16) & 0xFF) / 255.0
        let g = Double((intVal >> 8) & 0xFF) / 255.0
        let b = Double(intVal & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        return String(format: "%02d:%02d", m, s)
    }

    static func formatNumber(_ value: Double) -> String {
        if abs(value) >= 1_000_000 || (abs(value) > 0 && abs(value) < 0.0001) {
            return String(format: "%.4g", value)
        }
        if abs(value - value.rounded()) < 0.0001 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.3f", value)
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }
}

// MARK: - Altair Tactile Liquid Glass Progress Rail (Progress View Upgrade)

/// Ultra-clean, tactile Liquid Glass progress rail for Studio's live execution card:
/// - Refractive capillary track with glowing spring-interpolated Liquid Glass fill
/// - Non-draggable progress readout with optional hover milestone peek and tap-to-expand
/// - Restrained live FoundationModels 27 Codex reasoning/tool-calling whisper pill
struct StudioAltairLiquidProgressRail: View {
    let progress: Double
    let phase: StudioExecutionPhase
    let statusMessage: String?
    let milestones: [String]
    let reasoningWhisper: String?
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool
    var onTapRail: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isHovered = false
    @State private var isPressed = false
    @State private var hoveredMilestoneIndex: Int? = nil
    @State private var hoverFraction: CGFloat? = nil
    @State private var shimmerPhase: CGFloat = -0.35
    @State private var milestoneWavePhase: CGFloat = -0.25
    @State private var milestoneWaveOpacity: Double = 0
    @State private var tapRippleFraction: CGFloat = 0.5
    @State private var tapRippleSpread: CGFloat = 0.04
    @State private var tapRippleOpacity: Double = 0
    @State private var meniscusBreath = false
    @State private var railWidth: CGFloat = 0

    private var clampedProgress: CGFloat {
        let p = progress.isFinite ? min(max(progress, 0.03), 1.0) : 0.08
        return CGFloat(isCompleted ? 1.0 : p)
    }

    private var activeTint: Color {
        isCompleted ? .green : primaryTint
    }

    private var peekMilestoneIndex: Int? {
        guard milestones.count >= 2 else { return nil }
        return hoveredMilestoneIndex
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Refractive Liquid Glass capillary rail (fixed vertical footprint so hover/press never shifts layout)
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let fillWidth = max(14, width * clampedProgress)
                let isInteracting = isHovered || isPressed
                let railHeight: CGFloat = isPressed ? 7.5 : (isHovered ? 9.5 : 8.5)

                ZStack(alignment: .leading) {
                    // Base frosted capillary track with subtle refractive milestone notches
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))
                        .frame(height: railHeight)
                        .overlay {
                            if milestones.count >= 2 {
                                HStack(spacing: 0) {
                                    ForEach(1..<milestones.count, id: \.self) { idx in
                                        Spacer()
                                        let notchFraction = CGFloat(idx) / CGFloat(milestones.count)
                                        let passed = clampedProgress >= notchFraction
                                        Circle()
                                            .fill(
                                                passed
                                                    ? Color.white.opacity(colorScheme == .dark ? 0.55 : 0.78)
                                                    : Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                            )
                                            .frame(width: 2.5, height: 2.5)
                                    }
                                    Spacer()
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        .overlay {
                            if let frac = hoverFraction, !reduceMotion {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                Color.white.opacity(colorScheme == .dark ? 0.24 : 0.44),
                                                .clear
                                            ],
                                            startPoint: UnitPoint(x: max(0, frac - 0.16), y: 0.5),
                                            endPoint: UnitPoint(x: min(1, frac + 0.16), y: 0.5)
                                        )
                                    )
                                    .allowsHitTesting(false)
                            }
                            if !reduceMotion && tapRippleOpacity > 0.01 {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                activeTint.opacity(0.55 * tapRippleOpacity),
                                                Color.white.opacity((colorScheme == .dark ? 0.65 : 0.88) * tapRippleOpacity),
                                                activeTint.opacity(0.55 * tapRippleOpacity),
                                                .clear
                                            ],
                                            startPoint: UnitPoint(x: max(0, tapRippleFraction - tapRippleSpread), y: 0.5),
                                            endPoint: UnitPoint(x: min(1, tapRippleFraction + tapRippleSpread), y: 0.5)
                                        )
                                    )
                                    .blendMode(.plusLighter)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    Color.white.opacity(colorScheme == .dark ? 0.18 : 0.52),
                                    lineWidth: 0.65
                                )
                        }

                    // Liquid gradient fill with top specular sheen, living caustic shimmer & subtle inner meniscus
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    activeTint.opacity(0.84),
                                    (isCompleted ? Color.mint : secondaryTint).opacity(0.92),
                                    activeTint
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillWidth, height: railHeight)
                        .overlay {
                            if !isCompleted && !reduceMotion {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                Color.white.opacity(colorScheme == .dark ? 0.42 : 0.60),
                                                .clear
                                            ],
                                            startPoint: UnitPoint(x: shimmerPhase - 0.25, y: 0.5),
                                            endPoint: UnitPoint(x: shimmerPhase + 0.25, y: 0.5)
                                        )
                                    )
                                    .allowsHitTesting(false)
                            }
                            if !reduceMotion && milestoneWaveOpacity > 0.01 {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                Color.white.opacity(colorScheme == .dark ? 0.72 : 0.92),
                                                .clear
                                            ],
                                            startPoint: UnitPoint(x: milestoneWavePhase - 0.22, y: 0.5),
                                            endPoint: UnitPoint(x: milestoneWavePhase + 0.22, y: 0.5)
                                        )
                                    )
                                    .opacity(milestoneWaveOpacity)
                                    .blendMode(.plusLighter)
                                    .allowsHitTesting(false)
                            }
                            if let frac = hoverFraction, !reduceMotion {
                                let relativeFrac = min(max((frac * width) / max(fillWidth, 1), 0), 1)
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                .clear,
                                                Color.white.opacity(colorScheme == .dark ? 0.44 : 0.68),
                                                .clear
                                            ],
                                            startPoint: UnitPoint(x: max(0, relativeFrac - 0.20), y: 0.5),
                                            endPoint: UnitPoint(x: min(1, relativeFrac + 0.20), y: 0.5)
                                        )
                                    )
                                    .blendMode(.plusLighter)
                                    .allowsHitTesting(false)
                            }
                        }
                        .overlay(alignment: .top) {
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.58), Color.white.opacity(0.0)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: railHeight * 0.48)
                                .padding(.horizontal, 2)
                        }
                        .overlay(alignment: .trailing) {
                            if !isCompleted {
                                HStack(spacing: 0) {
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [.clear, Color.white.opacity(colorScheme == .dark ? 0.52 : 0.78)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: min(14, fillWidth * 0.42), height: railHeight)

                                    Circle()
                                        .fill(Color.white.opacity(colorScheme == .dark ? 0.92 : 0.98))
                                        .frame(width: max(4.5, railHeight * 0.58), height: max(4.5, railHeight * 0.58))
                                        .scaleEffect((!reduceMotion && (isPressed || meniscusBreath)) ? (isPressed ? 1.26 : 1.14) : 0.94)
                                        .shadow(color: activeTint.opacity(isPressed ? 0.90 : 0.70), radius: isPressed ? 7.0 : (isInteracting ? 5.0 : 3.2))
                                        .padding(.trailing, 1.5)
                                }
                                .allowsHitTesting(false)
                            }
                        }
                        .shadow(color: activeTint.opacity(colorScheme == .dark ? (isInteracting ? 0.58 : 0.42) : (isInteracting ? 0.36 : 0.24)), radius: isInteracting ? 11 : 5.5, y: 1)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.40), value: primaryTint)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.40), value: secondaryTint)

                }
                .scaleEffect(x: (!reduceMotion && isPressed) ? 1.012 : 1.0, y: (!reduceMotion && isPressed) ? 0.84 : (isHovered ? 1.08 : 1.0), anchor: .center)
                .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.58), value: isPressed)
                .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.72), value: isHovered)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
                    if abs(newWidth - railWidth) > 1 { railWidth = newWidth }
                }
                .frame(height: 18)
                .contentShape(Rectangle())
                #if os(macOS)
                .onContinuousHover(coordinateSpace: .local) { phase in
                    switch phase {
                    case .active(let pt):
                        let frac = min(max(pt.x / width, 0), 1)
                        hoverFraction = frac
                        if !isHovered {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                                isHovered = true
                            }
                        }
                        if milestones.count >= 2 {
                            let idx = min(max(Int((Double(frac) * Double(milestones.count)).rounded(.down)), 0), milestones.count - 1)
                            if hoveredMilestoneIndex != idx {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80)) {
                                    hoveredMilestoneIndex = idx
                                }
                            }
                        } else if hoveredMilestoneIndex != nil {
                            hoveredMilestoneIndex = nil
                        }
                    case .ended:
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            isHovered = false
                            hoverFraction = nil
                            hoveredMilestoneIndex = nil
                        }
                    }
                }
                #endif
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let frac = min(max(value.location.x / width, 0), 1)
                            if !isPressed {
                                triggerTapRipple(at: frac)
                                withAnimation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.62)) {
                                    isPressed = true
                                }
                            }
                            hoverFraction = frac
                            if milestones.count >= 2 {
                                let idx = min(max(Int((Double(frac) * Double(milestones.count)).rounded(.down)), 0), milestones.count - 1)
                                if hoveredMilestoneIndex != idx {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80)) {
                                        hoveredMilestoneIndex = idx
                                    }
                                }
                            }
                        }
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.62)) {
                                isPressed = false
                                if !isHovered {
                                    hoverFraction = nil
                                    hoveredMilestoneIndex = nil
                                }
                            }
                        }
                )
                .onTapGesture {
                    onTapRail?()
                }
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.82), value: clampedProgress)
            }
            .frame(height: 18)
            .overlay(alignment: .topLeading) {
                // Non-layout-shifting floating Liquid Glass milestone hover tooltip
                if let idx = peekMilestoneIndex, idx < milestones.count {
                    let pos = CGFloat(idx + 1) / CGFloat(max(milestones.count, 1))
                    let targetX = railWidth > 0 ? min(max(railWidth * pos - 72, 0), max(0, railWidth - 180)) : 0
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(activeTint)
                        Text("\(idx + 1)/\(milestones.count) · \(milestones[idx])")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3.5)
                    .glassEffect(.regular.tint(activeTint.opacity(colorScheme == .dark ? 0.24 : 0.14)), in: Capsule())
                    .offset(x: targetX, y: -26)
                    .allowsHitTesting(false)
                    .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80), value: idx)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                } else if let frac = hoverFraction, milestones.count < 2, !isCompleted {
                    let targetX = railWidth > 0 ? min(max(railWidth * frac - 62, 0), max(0, railWidth - 140)) : 0
                    HStack(spacing: 5) {
                        Image(systemName: phase.symbolName)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(activeTint)
                        Text("\(phase.displayTitle) · \(Int((clampedProgress * 100).rounded()))%")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 3.5)
                    .glassEffect(.regular.tint(activeTint.opacity(colorScheme == .dark ? 0.22 : 0.13)), in: Capsule())
                    .offset(x: targetX, y: -26)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                }
            }
            .zIndex(2)
            .onAppear {
                guard !reduceMotion && !isCompleted else { return }
                withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: false)) {
                    shimmerPhase = 1.35
                }
                withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                    meniscusBreath = true
                }
            }
            .onChange(of: milestones.count) { oldCount, newCount in
                if newCount > oldCount {
                    triggerMilestoneWave()
                }
            }
            .onChange(of: isCompleted) { _, done in
                if done {
                    shimmerPhase = -0.35
                    meniscusBreath = false
                    triggerMilestoneWave()
                }
            }

            // Restrained live Codex OS 27 reasoning / tool-calling whisper pill (only shown when it adds info beyond statusMessage)
            if let whisper = reasoningWhisper?.trimmingCharacters(in: .whitespacesAndNewlines),
               !whisper.isEmpty,
               !isCompleted,
               !Self.isRedundantWhisper(whisper, statusMessage: statusMessage) {
                Button {
                    onTapRail?()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "apple.intelligence")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(activeTint)
                        Text(whisper)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.tint(activeTint.opacity(colorScheme == .dark ? 0.14 : 0.08)).interactive(), in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(colorScheme == .dark ? 0.24 : 0.56), .clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.6
                            )
                            .allowsHitTesting(false)
                    }
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.02, pressedScale: 0.96))
                .transition(.opacity.combined(with: .move(edge: .top)))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: whisper)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(statusMessage ?? phase.displayTitle))
        .accessibilityValue(Text("\(Int((clampedProgress * 100).rounded()))%"))
    }

    private static func isRedundantWhisper(_ whisper: String, statusMessage: String?) -> Bool {
        guard let rawStatus = statusMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawStatus.isEmpty else { return false }
        let cleanWhisper = whisper.trimmingCharacters(in: CharacterSet(charactersIn: ".… ")).lowercased()
        let cleanStatus = rawStatus.trimmingCharacters(in: CharacterSet(charactersIn: ".… ")).lowercased()
        return cleanWhisper == cleanStatus || cleanWhisper.contains(cleanStatus) || cleanStatus.contains(cleanWhisper)
    }

    private func triggerMilestoneWave() {
        guard !reduceMotion else { return }
        milestoneWavePhase = -0.25
        milestoneWaveOpacity = 1.0
        withAnimation(.easeOut(duration: 0.72)) {
            milestoneWavePhase = 1.25
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(480))
            withAnimation(.easeOut(duration: 0.28)) {
                milestoneWaveOpacity = 0
            }
        }
    }

    private func triggerTapRipple(at fraction: CGFloat) {
        guard !reduceMotion else { return }
        tapRippleFraction = min(max(fraction, 0.04), 0.96)
        tapRippleSpread = 0.04
        tapRippleOpacity = 0.92
        withAnimation(.easeOut(duration: 0.52)) {
            tapRippleSpread = 0.42
            tapRippleOpacity = 0
        }
    }
}

// MARK: - 1. Interactive Formula & Math Vision Solver Stage (.mathlab.json)

struct StudioChameleonMathLabStage: View {
    let url: URL
    let accentColor: Color
    let secondaryColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var document: StudioMathLabDocument?
    @State private var variableValues: [String: Double] = [:]
    @State private var computedResult: Double?
    @State private var expandedSteps = false
    @State private var copiedKind: String?

    var body: some View {
        Group {
            if let doc = document {
                VStack(alignment: .leading, spacing: 14) {
                    // Hero equation & live numeric readout
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Text(doc.domain.uppercased())
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .glassEffect(.regular.tint(accentColor.opacity(0.16)), in: Capsule())

                            Spacer(minLength: 8)

                            if let liveVal = computedResult ?? doc.initialComputedValue {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(doc.resultLabel)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Text(StudioAltairStageHelpers.formatNumber(liveVal))
                                        .font(.system(.title3, design: .rounded, weight: .bold).monospacedDigit())
                                        .foregroundStyle(accentColor)
                                        .contentTransition(.numericText())
                                    if !doc.resultUnit.isEmpty {
                                        Text(doc.resultUnit)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .glassEffect(.regular.tint(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Capsule())
                            }
                        }

                        Text(doc.extractedExpression)
                            .font(.system(.title3, design: .monospaced, weight: .semibold))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.035))
                            )
                    }

                    // Live interactive variable sliders (60fps JavaScriptCore recalculation)
                    if !doc.variables.isEmpty {
                        VStack(spacing: 10) {
                            ForEach(doc.variables) { variable in
                                let binding = Binding<Double>(
                                    get: { variableValues[variable.symbol] ?? variable.defaultValue },
                                    set: { newValue in
                                        variableValues[variable.symbol] = newValue
                                        recompute(doc: doc)
                                    }
                                )
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("\(variable.label) (\(variable.symbol))")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Spacer()
                                        Text("\(StudioAltairStageHelpers.formatNumber(binding.wrappedValue))\(variable.unit.isEmpty ? "" : " \(variable.unit)")")
                                            .font(.caption.monospacedDigit().weight(.bold))
                                            .foregroundStyle(accentColor)
                                    }
                                    Slider(value: binding, in: variable.minValue...variable.maxValue)
                                        .tint(accentColor)
                                }
                            }
                        }
                        .padding(12)
                        .glassEffect(.regular.tint(secondaryColor.opacity(colorScheme == .dark ? 0.10 : 0.05)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    // Collapsible derivation steps
                    if !doc.steps.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                                    expandedSteps.toggle()
                                }
                            } label: {
                                HStack {
                                    Label(String(localized: "Step-by-Step Derivation (\(doc.steps.count))"), systemImage: "function")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "chevron.down")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .rotationEffect(.degrees(expandedSteps ? 0 : -90))
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if expandedSteps {
                                ForEach(Array(doc.steps.enumerated()), id: \.element.id) { idx, step in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("\(idx + 1). \(step.title)")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(accentColor)
                                        Text(step.expression)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.primary)
                                        Text(step.explanation)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
                                    )
                                }
                            }
                        }
                    }

                    // Clean bottom action bar
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            Button {
                                StudioAltairStageHelpers.copyText(doc.latexExpression)
                                flashCopy("latex")
                            } label: {
                                Label(copiedKind == "latex" ? String(localized: "Copied LaTeX") : String(localized: "Copy LaTeX"), systemImage: copiedKind == "latex" ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                StudioAltairStageHelpers.copyText(StudioAltairAppleEngines.buildMathLabMarkdown(doc))
                                flashCopy("md")
                            } label: {
                                Label(copiedKind == "md" ? String(localized: "Copied Notes") : String(localized: "Copy Steps"), systemImage: copiedKind == "md" ? "checkmark" : "text.alignleft")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Spacer()

                            Text(doc.verificationNote)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            await loadDocument()
        }
    }

    private func loadDocument() async {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(StudioMathLabDocument.self, from: data) else {
            return
        }
        document = decoded
        variableValues = Dictionary(uniqueKeysWithValues: decoded.variables.map { ($0.symbol, $0.defaultValue) })
        computedResult = decoded.initialComputedValue
    }

    private func recompute(doc: StudioMathLabDocument) {
        if let val = StudioAltairAppleEngines.evaluateMathExpression(jsFormula: doc.jsFormula, variables: variableValues) {
            computedResult = val
        }
    }

    private func flashCopy(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}

// MARK: - 2. Audio-to-Smart Chapters & Show Notes Stage (.chapters.json)

@MainActor
@Observable
private final class StudioChaptersAudioController {
    var isPlaying = false
    var currentTime: Double = 0
    private var player: AVAudioPlayer?
    private var pollTask: Task<Void, Never>?

    func load(url: URL?) {
        stop()
        guard let url else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.prepareToPlay()
    }

    func togglePlay() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            pollTask?.cancel()
        } else {
            player.play()
            isPlaying = true
            startPolling()
        }
    }

    func seek(to seconds: Double, autoPlay: Bool = true) {
        guard let player else { return }
        player.currentTime = max(0, min(seconds, player.duration))
        currentTime = player.currentTime
        if autoPlay && !player.isPlaying {
            player.play()
            isPlaying = true
            startPolling()
        }
    }

    func stop() {
        pollTask?.cancel()
        player?.stop()
        isPlaying = false
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let player = self.player else { break }
                self.currentTime = player.currentTime
                if !player.isPlaying {
                    self.isPlaying = false
                    break
                }
                try? await Task.sleep(for: .milliseconds(180))
            }
        }
    }
}

struct StudioChameleonSmartChaptersStage: View {
    let url: URL
    let companionAudioURL: URL?
    let accentColor: Color
    let secondaryColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var document: StudioSmartChaptersDocument?
    @State private var editableTitles: [String: String] = [:]
    @State private var audio = StudioChaptersAudioController()
    @State private var copiedKind: String?

    var body: some View {
        Group {
            if let doc = document {
                VStack(alignment: .leading, spacing: 12) {
                    // Header with optional inline audio playback button
                    HStack(spacing: 10) {
                        if companionAudioURL != nil {
                            Button {
                                audio.togglePlay()
                            } label: {
                                Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(accentColor)
                                    .frame(width: 34, height: 34)
                                    .glassEffect(.regular.tint(accentColor.opacity(0.18)).interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("\(doc.chapters.count) chapters · \(StudioAltairStageHelpers.formatTime(doc.durationSeconds))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }

                    // Interactive chapter rows
                    VStack(spacing: 6) {
                        ForEach(doc.chapters) { chapter in
                            let isActive = audio.isPlaying
                                && audio.currentTime >= chapter.startSeconds
                                && audio.currentTime < chapter.endSeconds
                            let titleBinding = Binding<String>(
                                get: { editableTitles[chapter.id] ?? chapter.title },
                                set: { editableTitles[chapter.id] = $0 }
                            )

                            HStack(alignment: .top, spacing: 10) {
                                Button {
                                    audio.seek(to: chapter.startSeconds, autoPlay: true)
                                } label: {
                                    Text(StudioAltairStageHelpers.formatTime(chapter.startSeconds))
                                        .font(.caption2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(isActive ? .white : accentColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule().fill(isActive ? accentColor : accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12))
                                        )
                                }
                                .buttonStyle(TactileGlassButtonStyle())

                                VStack(alignment: .leading, spacing: 3) {
                                    TextField("Chapter title", text: titleBinding)
                                        .font(.caption.weight(.semibold))
                                        .textFieldStyle(.plain)
                                    Text(chapter.takeaway)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 4)
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(
                                        isActive
                                            ? accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09)
                                            : (colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.025))
                                    )
                            )
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isActive)
                        }
                    }

                    // One-tap Copy YouTube Timestamps / Show Notes
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            Button {
                                let lines = doc.chapters.map { ch in
                                    "\(StudioAltairStageHelpers.formatTime(ch.startSeconds)) \(editableTitles[ch.id] ?? ch.title)"
                                }.joined(separator: "\n")
                                StudioAltairStageHelpers.copyText(lines)
                                flashCopy("yt")
                            } label: {
                                Label(copiedKind == "yt" ? String(localized: "Copied Timestamps") : String(localized: "Copy YouTube Chapters"), systemImage: copiedKind == "yt" ? "checkmark" : "list.bullet.rectangle")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                StudioAltairStageHelpers.copyText(doc.showNotesMarkdown)
                                flashCopy("notes")
                            } label: {
                                Label(copiedKind == "notes" ? String(localized: "Copied Notes") : String(localized: "Copy Show Notes"), systemImage: copiedKind == "notes" ? "checkmark" : "doc.text")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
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
               let decoded = try? JSONDecoder().decode(StudioSmartChaptersDocument.self, from: data) {
                document = decoded
                editableTitles = Dictionary(uniqueKeysWithValues: decoded.chapters.map { ($0.id, $0.title) })
                audio.load(url: companionAudioURL)
            }
        }
        .onDisappear {
            audio.stop()
        }
    }

    private func flashCopy(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}

// MARK: - 3. Photo-to-Color Harmony & Token Lab Stage (.harmonylab.json)

struct StudioChameleonHarmonyLabStage: View {
    let url: URL
    let accentColor: Color
    let secondaryColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var document: StudioHarmonyLabDocument?
    @State private var selectedMode = "Extracted"
    @State private var copiedHex: String?
    @State private var copiedCode: String?

    var body: some View {
        Group {
            if let doc = document {
                let activeHarmony = doc.harmonies.first(where: { $0.mode == selectedMode }) ?? doc.harmonies.first

                VStack(alignment: .leading, spacing: 14) {
                    // Palette title & mood
                    VStack(alignment: .leading, spacing: 3) {
                        Text(doc.title)
                            .font(.subheadline.weight(.semibold))
                        Text(doc.moodSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    // Harmony mode switcher
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                ForEach(doc.harmonies) { variant in
                                    let isSelected = variant.mode == selectedMode
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                            selectedMode = variant.mode
                                        }
                                    } label: {
                                        Text(variant.label)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(isSelected ? accentColor : .secondary)
                                            .padding(.horizontal, 11)
                                            .padding(.vertical, 5.5)
                                            .glassEffect(
                                                isSelected
                                                    ? .regular.tint(accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16)).interactive()
                                                    : .regular.interactive(),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                }
                            }
                        }
                    }

                    // Tactile liquid color droplets (tap any droplet to copy HEX)
                    if let activeHarmony {
                        HStack(spacing: 10) {
                            ForEach(Array(activeHarmony.hexColors.enumerated()), id: \.offset) { idx, hex in
                                let swatchColor = StudioAltairStageHelpers.colorFromHex(hex)
                                let isCopied = copiedHex == hex
                                let swatchInfo = selectedMode == "Extracted" && idx < doc.swatches.count ? doc.swatches[idx] : nil

                                Button {
                                    StudioAltairStageHelpers.copyText(hex)
                                    copiedHex = hex
                                    Task {
                                        try? await Task.sleep(for: .seconds(1.3))
                                        if copiedHex == hex { copiedHex = nil }
                                    }
                                } label: {
                                    VStack(spacing: 6) {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .fill(swatchColor)
                                            .frame(height: 62)
                                            .overlay(alignment: .top) {
                                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                    .fill(
                                                        LinearGradient(
                                                            colors: [Color.white.opacity(0.32), Color.clear],
                                                            startPoint: .top,
                                                            endPoint: .center
                                                        )
                                                    )
                                            }
                                            .overlay {
                                                if isCopied {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.title3.weight(.bold))
                                                        .foregroundStyle(.white)
                                                        .shadow(radius: 3)
                                                }
                                            }
                                            .shadow(color: swatchColor.opacity(0.32), radius: 6, y: 2)

                                        Text(hex)
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)

                                        if let swatchInfo {
                                            Text(swatchInfo.name)
                                                .font(.system(size: 9.5, weight: .medium))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.94))
                            }
                        }
                    }

                    // One-tap SwiftUI & CSS token export
                    GlassEffectContainer(spacing: 8) {
                        HStack(spacing: 8) {
                            Button {
                                StudioAltairStageHelpers.copyText(doc.swiftUICode)
                                flashCode("swift")
                            } label: {
                                Label(copiedCode == "swift" ? String(localized: "Copied SwiftUI") : String(localized: "Copy SwiftUI"), systemImage: copiedCode == "swift" ? "checkmark" : "swift")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                StudioAltairStageHelpers.copyText(doc.cssVariablesCode)
                                flashCode("css")
                            } label: {
                                Label(copiedCode == "css" ? String(localized: "Copied CSS") : String(localized: "Copy CSS Tokens"), systemImage: copiedCode == "css" ? "checkmark" : "curlybraces")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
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
               let decoded = try? JSONDecoder().decode(StudioHarmonyLabDocument.self, from: data) {
                document = decoded
            }
        }
    }

    private func flashCode(_ kind: String) {
        copiedCode = kind
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copiedCode == kind { copiedCode = nil }
        }
    }
}

// MARK: - 4. Universal File Forensic X-Ray Stage (.filexray.json)

struct StudioChameleonFileXRayStage: View {
    let url: URL
    let accentColor: Color
    let secondaryColor: Color
    var onRunFollowUpPrompt: ((String) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var document: StudioFileXRayDocument?
    @State private var copiedHash = false

    var body: some View {
        Group {
            if let doc = document {
                VStack(alignment: .leading, spacing: 14) {
                    // Verdict + copyable SHA-256 pill
                    VStack(alignment: .leading, spacing: 8) {
                        Text(doc.verdict)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        HStack(spacing: 8) {
                            Button {
                                StudioAltairStageHelpers.copyText(doc.sha256Full)
                                copiedHash = true
                                Task {
                                    try? await Task.sleep(for: .seconds(1.4))
                                    copiedHash = false
                                }
                            } label: {
                                Label(copiedHash ? String(localized: "SHA-256 Copied") : "SHA-256 · \(doc.sha256Prefix)…", systemImage: copiedHash ? "checkmark" : "lock.shield")
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .glassEffect(.regular.tint(accentColor.opacity(0.14)).interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Text(doc.magicSignature)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }

                    // Telemetry glass grid
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(doc.metrics) { metric in
                            VStack(alignment: .leading, spacing: 3) {
                                Label(metric.label, systemImage: metric.symbolName)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(metric.value)
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let detail = metric.detail, !detail.isEmpty {
                                    Text(detail)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.03))
                            )
                        }
                    }

                    // Platform compatibility pills
                    if !doc.compatibility.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(doc.compatibility) { item in
                                let badgeColor: Color = item.status == "optimal" ? .green : (item.status == "caution" ? .orange : .blue)
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(badgeColor)
                                        .frame(width: 6, height: 6)
                                    Text(item.platform)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .glassEffect(.regular.tint(badgeColor.opacity(0.12)), in: Capsule())
                                .help(item.note)
                            }
                        }
                    }

                    // One-tap executable optimization recommendations
                    if !doc.recommendations.isEmpty, let onRunFollowUpPrompt {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Recommended Actions")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)

                            GlassEffectContainer(spacing: 6) {
                                VStack(spacing: 6) {
                                    ForEach(doc.recommendations) { rec in
                                        Button {
                                            onRunFollowUpPrompt(rec.prompt)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: rec.symbolName)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(accentColor)
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(rec.title)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                    Text(rec.subtitle)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                                Spacer()
                                                Image(systemName: "arrow.up.right")
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundStyle(accentColor)
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .glassEffect(.regular.tint(accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08)).interactive(), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                    }
                                }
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
               let decoded = try? JSONDecoder().decode(StudioFileXRayDocument.self, from: data) {
                document = decoded
            }
        }
    }
}
