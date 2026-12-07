import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Aether Color & Image Helpers

private nonisolated func aetherColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private nonisolated func aetherDecodeBase64CGImage(_ base64: String?) -> CGImage? {
    guard let base64, !base64.isEmpty, let data = Data(base64Encoded: base64),
          let src = CGImageSourceCreateWithData(data as CFData, nil) else {
        return nil
    }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

// MARK: - 0. Interactive Liquid Glass Execution Phase Ribbon (Progress View Upgrade)

/// Minimal, tactile 4-stage Liquid Glass phase ribbon for the Progress View.
/// The active phase glides smoothly with `matchedGeometryEffect`; tapping any phase pill
/// reveals a whisper-clean single-line caption of what Apple Intelligence does in that stage.
struct StudioInteractivePhaseRibbon: View {
    let phase: StudioExecutionPhase
    let primaryTint: Color
    let secondaryTint: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var phaseBeaconNamespace
    @State private var inspectedStageIndex: Int? = nil

    private var activeIndex: Int {
        switch phase {
        case .understanding: 0
        case .planning, .inspecting: 1
        case .executing: 2
        case .synthesizing, .completed: 3
        }
    }

    private var stages: [(title: String, symbol: String, hint: String)] {
        [
            (String(localized: "Understand"), "sparkles", String(localized: "Interpreting your prompt & attached files on-device")),
            (String(localized: "Plan"), "list.bullet.indent", String(localized: "Selecting Apple frameworks & execution pipeline")),
            (String(localized: "Craft"), "wand.and.stars", String(localized: "Running native hardware-accelerated processing")),
            (String(localized: "Polish"), "checkmark.seal", String(localized: "Preparing adaptive Liquid Glass result stage"))
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    ForEach(0..<stages.count, id: \.self) { idx in
                        let isCurrent = idx == activeIndex && phase != .completed
                        let isDone = idx < activeIndex || phase == .completed
                        let isInspected = inspectedStageIndex == idx
                        let showLabel = isCurrent || isInspected || (phase == .completed && idx == stages.count - 1)

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                inspectedStageIndex = (inspectedStageIndex == idx) ? nil : idx
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(
                                        isDone
                                            ? Color.green
                                            : (isCurrent ? primaryTint : Color.secondary.opacity(0.34))
                                    )
                                    .frame(width: isCurrent ? 6.5 : 5, height: isCurrent ? 6.5 : 5)
                                    .shadow(color: isCurrent ? primaryTint.opacity(0.68) : .clear, radius: 4)

                                if showLabel {
                                    Text((phase == .completed && idx == stages.count - 1 && !isInspected) ? String(localized: "Done") : stages[idx].title)
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundStyle(
                                            isDone && !isInspected
                                                ? Color.green
                                                : (isCurrent || isInspected ? primaryTint : Color.secondary)
                                        )
                                        .transition(.opacity.combined(with: .scale(scale: 0.90)))
                                }
                            }
                            .padding(.horizontal, showLabel ? 9.5 : 6.5)
                            .frame(height: 23)
                            .glassEffect(
                                .regular
                                    .tint(
                                        (isCurrent || isInspected)
                                            ? primaryTint.opacity(colorScheme == .dark ? 0.24 : 0.14)
                                            : (isDone
                                                ? Color.green.opacity(colorScheme == .dark ? 0.16 : 0.09)
                                                : Color.clear)
                                    )
                                    .interactive(),
                                in: Capsule()
                            )
                            .background {
                                if isCurrent {
                                    Capsule(style: .continuous)
                                        .fill(primaryTint.opacity(colorScheme == .dark ? 0.14 : 0.08))
                                        .matchedGeometryEffect(id: "studioAetherPhaseFill", in: phaseBeaconNamespace)
                                }
                            }
                            .overlay {
                                if isCurrent || isInspected {
                                    Capsule(style: .continuous)
                                        .strokeBorder(
                                            LinearGradient(
                                                colors: [primaryTint.opacity(0.62), secondaryTint.opacity(0.38)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            ),
                                            lineWidth: 0.9
                                        )
                                }
                            }
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.05, pressedScale: 0.94))
                    }
                    Spacer(minLength: 0)
                }
            }

            if let idx = inspectedStageIndex, stages.indices.contains(idx) {
                HStack(spacing: 6) {
                    Image(systemName: stages[idx].symbol)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(primaryTint)
                    Text(stages[idx].hint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular.tint(primaryTint.opacity(colorScheme == .dark ? 0.12 : 0.06)), in: Capsule())
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: inspectedStageIndex)
        #endif
        .onChange(of: activeIndex) { _, _ in
            if inspectedStageIndex != nil {
                inspectedStageIndex = nil
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.80), value: activeIndex)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80), value: inspectedStageIndex)
    }
}

// MARK: - 1. Chameleon 3D Spatial Parallax Card Stage (.parallax.json)

struct StudioInteractiveParallaxStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioParallaxCardDocument?
    @State private var foregroundImage: CGImage?
    @State private var backgroundImage: CGImage?
    @State private var maskImage: CGImage?
    @State private var tiltUnit: CGPoint = CGPoint(x: 0.5, y: 0.5)
    @State private var depthBoost: Double = 1.0 // 1.0 or 2.0
    @State private var showMaskOverlay = false
    @State private var copiedSwift = false

    private var tiltX: Double { (Double(tiltUnit.x) - 0.5) * 2.0 } // -1...1
    private var tiltY: Double { (Double(tiltUnit.y) - 0.5) * 2.0 } // -1...1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = aetherColor(fromHex: doc.accentHex, fallback: accentColor)
                let secondary = aetherColor(fromHex: doc.secondaryHex, fallback: .indigo)

                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let h = max(1, geo.size.height)
                    let shift = 14.0 * depthBoost

                    ZStack {
                        // Layer 1: Atmospheric Background
                        if let bg = backgroundImage {
                            Image(decorative: bg, scale: displayScale)
                                .resizable()
                                .scaledToFill()
                                .frame(width: w * 1.12, height: h * 1.12)
                                .offset(x: -tiltX * shift * 0.65, y: -tiltY * shift * 0.65)
                        } else {
                            LinearGradient(
                                colors: [primary.opacity(0.85), secondary.opacity(0.78), Color.black.opacity(0.65)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Circle()
                                .fill(secondary.opacity(0.45))
                                .frame(width: 180, height: 180)
                                .blur(radius: 36)
                                .offset(x: -tiltX * 26 - 40, y: -tiltY * 22 - 20)
                        }

                        // Layer 2: Vision Cutout Foreground Subject (or floating 3D emblem)
                        if showMaskOverlay, let mask = maskImage {
                            Image(decorative: mask, scale: displayScale)
                                .resizable()
                                .scaledToFit()
                                .padding(14)
                                .opacity(0.88)
                                .transition(.opacity)
                        } else if let fg = foregroundImage {
                            Image(decorative: fg, scale: displayScale)
                                .resizable()
                                .scaledToFit()
                                .padding(doc.hasVisionCutout ? 10 : 0)
                                .offset(x: tiltX * shift, y: tiltY * shift)
                                .shadow(color: .black.opacity(doc.hasVisionCutout ? 0.36 : 0.12), radius: 18, x: -tiltX * 8, y: 12)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "cube.transparent.fill")
                                    .font(.system(size: 46, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: primary.opacity(0.65), radius: 14)
                                Text(doc.title)
                                    .font(.headline.weight(.bold))
                                    .foregroundStyle(.white)
                                Text(doc.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.82))
                            }
                            .offset(x: tiltX * shift * 1.1, y: tiltY * shift * 1.1)
                        }

                        // Layer 3: Optical Liquid Glass Specular Glare
                        RadialGradient(
                            colors: [Color.white.opacity(0.32), Color.white.opacity(0.06), .clear],
                            center: UnitPoint(x: tiltUnit.x, y: tiltUnit.y),
                            startRadius: 8,
                            endRadius: 190
                        )
                        .blendMode(.screen)
                        .allowsHitTesting(false)

                        // Floating Top Glass Controls
                        VStack {
                            HStack(spacing: 6) {
                                Text(doc.hasVisionCutout ? "Vision 3D Lift" : doc.themeName)
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular, in: Capsule())

                                Spacer(minLength: 4)

                                GlassEffectContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                                depthBoost = depthBoost > 1.5 ? 1.0 : 2.0
                                            }
                                        } label: {
                                            Text(depthBoost > 1.5 ? "2×" : "1×")
                                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 8)
                                                .frame(height: 26)
                                                .glassEffect(.regular.interactive(), in: Capsule())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("Toggle parallax depth intensity")

                                        if maskImage != nil {
                                            Button {
                                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                                    showMaskOverlay.toggle()
                                                }
                                            } label: {
                                                Image(systemName: showMaskOverlay ? "person.crop.rectangle.fill" : "person.crop.rectangle")
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(showMaskOverlay ? primary : .white)
                                                    .frame(width: 26, height: 26)
                                                    .glassEffect(.regular.interactive(), in: Circle())
                                            }
                                            .buttonStyle(TactileGlassButtonStyle())
                                            .help("Inspect Vision foreground mask")
                                        }

                                        Button {
                                            onCopyText(doc.swiftUISnippet)
                                            copiedSwift = true
                                            Task {
                                                try? await Task.sleep(for: .seconds(1.2))
                                                copiedSwift = false
                                            }
                                        } label: {
                                            Text(copiedSwift ? "Copied" : "SwiftUI")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(copiedSwift ? Color.green : Color.white)
                                                .padding(.horizontal, 9)
                                                .frame(height: 26)
                                                .glassEffect(.regular.interactive(), in: Capsule())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                    }
                                }
                            }
                            .padding(10)
                            Spacer()
                        }
                    }
                    .frame(width: w, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), primary.opacity(0.28), Color.white.opacity(0.14)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.1
                            )
                    }
                    .rotation3DEffect(
                        .degrees(reduceMotion ? 0 : tiltX * 9.0 * depthBoost * 0.75),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.65
                    )
                    .rotation3DEffect(
                        .degrees(reduceMotion ? 0 : tiltY * -9.0 * depthBoost * 0.75),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.65
                    )
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        switch phase {
                        case .active(let pt):
                            withAnimation(reduceMotion ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.80)) {
                                tiltUnit = CGPoint(x: min(max(pt.x / w, 0.05), 0.95), y: min(max(pt.y / h, 0.05), 0.95))
                            }
                        case .ended:
                            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.72)) {
                                tiltUnit = CGPoint(x: 0.5, y: 0.5)
                            }
                        }
                    }
                    #endif
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                tiltUnit = CGPoint(
                                    x: min(max(value.location.x / w, 0.05), 0.95),
                                    y: min(max(value.location.y / h, 0.05), 0.95)
                                )
                            }
                            .onEnded { _ in
                                withAnimation(reduceMotion ? nil : .spring(response: 0.48, dampingFraction: 0.70)) {
                                    tiltUnit = CGPoint(x: 0.5, y: 0.5)
                                }
                            }
                    )
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 216 : 254)
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: depthBoost)
        #endif
        .task(id: url) {
            let loaded: (StudioParallaxCardDocument?, CGImage?, CGImage?, CGImage?) = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url),
                      let parsed = StudioAetherAppleEngines.parseParallaxCard(from: data) else {
                    return (nil, nil, nil, nil)
                }
                return (
                    parsed,
                    aetherDecodeBase64CGImage(parsed.foregroundPNGBase64),
                    aetherDecodeBase64CGImage(parsed.backgroundPNGBase64),
                    aetherDecodeBase64CGImage(parsed.maskPNGBase64)
                )
            }.value
            doc = loaded.0
            foregroundImage = loaded.1
            backgroundImage = loaded.2
            maskImage = loaded.3
            if let parsed = loaded.0 {
                onAccentChanged?(aetherColor(fromHex: parsed.accentHex, fallback: accentColor), aetherColor(fromHex: parsed.secondaryHex, fallback: .indigo))
            }
        }
    }
}

// MARK: - 2. Chameleon Smart Receipt & Bill Splitter Stage (.receipt.json)

struct StudioInteractiveReceiptLedgerStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioReceiptLedgerDocument?
    @State private var excludedItemIDs: Set<Int> = []
    @State private var splitPeople: Int = 2
    @State private var tipPercent: Int = 0
    @State private var copiedTag: String?

    private var activeTotal: Double {
        guard let doc else { return 0 }
        let itemsSum = doc.items
            .filter { !excludedItemIDs.contains($0.id) }
            .reduce(0) { $0 + ($1.price * Double($1.quantity)) }
        let base = itemsSum + doc.taxAmount
        return base * (1.0 + Double(tipPercent) / 100.0)
    }

    private var perPersonAmount: Double {
        activeTotal / Double(max(1, splitPeople))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                VStack(alignment: .leading, spacing: 10) {
                    // Header: Merchant + Live Per-Person Hero Total
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.merchant)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(doc.dateText) · \(doc.sourceLabel)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 6)

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(StudioAetherAppleEngines.formatMoney(perPersonAmount, currencySymbol: doc.currencySymbol))
                                .font(.title3.weight(.bold).monospacedDigit())
                                .foregroundStyle(accentColor)
                                .contentTransition(.numericText())
                            Text(splitPeople == 1 ? String(localized: "Total") : String(localized: "Per person (\(splitPeople))"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Tap-to-include itemized rows
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(doc.items) { item in
                                let isExcluded = excludedItemIDs.contains(item.id)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                        if isExcluded { excludedItemIDs.remove(item.id) }
                                        else { excludedItemIDs.insert(item.id) }
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: isExcluded ? "circle" : "checkmark.circle.fill")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(isExcluded ? Color.secondary.opacity(0.5) : accentColor)
                                        Text(item.name)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(isExcluded ? .tertiary : .primary)
                                            .strikethrough(isExcluded)
                                            .lineLimit(1)
                                        if item.quantity > 1 {
                                            Text("×\(item.quantity)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 4)
                                        Text(StudioAetherAppleEngines.formatMoney(item.price * Double(item.quantity), currencySymbol: doc.currencySymbol))
                                            .font(.caption.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(isExcluded ? .tertiary : .primary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: isCompact ? 132 : 156)

                    // Tactile Split People + Tip % Liquid Glass Controls
                    HStack(spacing: 8) {
                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.76)) {
                                        splitPeople = max(1, splitPeople - 1)
                                    }
                                } label: {
                                    Image(systemName: "minus")
                                        .font(.system(size: 10, weight: .bold))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)

                                HStack(spacing: 3) {
                                    Image(systemName: "person.2.fill")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text("\(splitPeople)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .contentTransition(.numericText())
                                }
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 4)

                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.76)) {
                                        splitPeople = min(8, splitPeople + 1)
                                    }
                                } label: {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10, weight: .bold))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 4)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }

                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                ForEach([0, 10, 15, 20], id: \.self) { pct in
                                    let selected = tipPercent == pct
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                            tipPercent = pct
                                        }
                                    } label: {
                                        Text(pct == 0 ? "0%" : "+\(pct)%")
                                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                            .foregroundStyle(selected ? .white : .secondary)
                                            .padding(.horizontal, 7)
                                            .frame(height: 22)
                                            .background { if selected { Capsule().fill(accentColor) } }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(StudioAetherAppleEngines.generateSplitSummary(for: doc, people: splitPeople, tipPercent: tipPercent))
                            flashCopy("split")
                        } label: {
                            Text(copiedTag == "split" ? "Copied" : "Copy Split")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTag == "split" ? Color.green : accentColor)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            onCopyText(StudioAetherAppleEngines.generateReceiptCSV(for: doc))
                            flashCopy("csv")
                        } label: {
                            Text(copiedTag == "csv" ? "Copied" : "CSV")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTag == "csv" ? Color.green : Color.primary)
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: splitPeople)
        .sensoryFeedback(.selection, trigger: tipPercent)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioReceiptLedgerDocument? }
                return StudioAetherAppleEngines.parseReceiptLedger(from: data)
            }.value
            doc = parsed
            excludedItemIDs = []
            onAccentChanged?(Color(red: 0.08, green: 0.72, blue: 0.56), .cyan)
        }
    }

    private func flashCopy(_ tag: String) {
        copiedTag = tag
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedTag == tag { copiedTag = nil }
        }
    }
}

// MARK: - 3. Chameleon Interactive Audio Beat Grid & Live Synth Stage (.beatgrid.json)

@MainActor
@Observable
private final class StudioLiveBeatSynthEngine {
    var isPlaying = false
    var currentStep = -1

    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var buffers: [AVAudioPCMBuffer] = []
    private var loopTask: Task<Void, Never>?

    private func prepareIfNeeded() {
        guard engine == nil else { return }
        let eng = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1) else { return }

        let kickBuf = Self.makeKickBuffer(format: format)
        let snareBuf = Self.makeSnareBuffer(format: format)
        let hatBuf = Self.makeHatBuffer(format: format)
        let pluckBuf = Self.makePluckBuffer(format: format)
        let allBufs = [kickBuf, snareBuf, hatBuf, pluckBuf].compactMap { $0 }

        var nodes: [AVAudioPlayerNode] = []
        for _ in 0..<allBufs.count {
            let node = AVAudioPlayerNode()
            eng.attach(node)
            eng.connect(node, to: eng.mainMixerNode, format: format)
            nodes.append(node)
        }
        do {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            try eng.start()
            for n in nodes { n.play() }
            engine = eng
            players = nodes
            buffers = allBufs
        } catch {
            engine = nil
        }
    }

    func togglePlay(bpmProvider: @escaping () -> Int, gridProvider: @escaping () -> [[Bool]]) {
        if isPlaying {
            stop()
            return
        }
        prepareIfNeeded()
        isPlaying = true
        currentStep = 0
        loopTask?.cancel()
        loopTask = Task { @MainActor [weak self] in
            var step = 0
            while !Task.isCancelled {
                guard let self, self.isPlaying else { break }
                self.currentStep = step
                let grid = gridProvider()
                for trackIdx in 0..<min(grid.count, self.players.count) {
                    if step < grid[trackIdx].count && grid[trackIdx][step] {
                        self.trigger(trackIndex: trackIdx)
                    }
                }
                let bpm = max(60, min(190, bpmProvider()))
                let stepSeconds = 60.0 / Double(bpm) / 4.0 // 16th note
                try? await Task.sleep(for: .milliseconds(Int((stepSeconds * 1000).rounded())))
                step = (step + 1) % 16
            }
        }
    }

    func trigger(trackIndex: Int) {
        prepareIfNeeded()
        guard trackIndex < players.count, trackIndex < buffers.count else { return }
        players[trackIndex].scheduleBuffer(buffers[trackIndex], at: nil, options: .interrupts, completionHandler: nil)
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        isPlaying = false
        currentStep = -1
        for p in players { p.stop() }
        engine?.stop()
        engine = nil
        players = []
        buffers = []
    }

    private static func makeKickBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(44100 * 0.18)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = count
        var phase: Float = 0
        for i in 0..<Int(count) {
            let t = Float(i) / 44100.0
            let freq: Float = 150.0 * exp(-t * 28.0) + 46.0
            phase += 2.0 * .pi * freq / 44100.0
            let env = exp(-t * 18.0)
            ch[i] = sin(phase) * env * 0.72
        }
        return buf
    }

    private static func makeSnareBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(44100 * 0.14)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = count
        var seed: UInt32 = 1234567
        for i in 0..<Int(count) {
            let t = Float(i) / 44100.0
            seed = seed &* 1664525 &+ 1013904223
            let noise = (Float(seed & 0xFFFF) / 32768.0) - 1.0
            let body = sin(2.0 * .pi * 195.0 * t) * exp(-t * 24.0)
            ch[i] = (noise * 0.45 + body * 0.55) * exp(-t * 22.0) * 0.55
        }
        return buf
    }

    private static func makeHatBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(44100 * 0.06)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = count
        var seed: UInt32 = 9876543
        var prev: Float = 0
        for i in 0..<Int(count) {
            let t = Float(i) / 44100.0
            seed = seed &* 1664525 &+ 1013904223
            let noise = (Float(seed & 0xFFFF) / 32768.0) - 1.0
            let hp = noise - prev * 0.85
            prev = noise
            ch[i] = hp * exp(-t * 62.0) * 0.28
        }
        return buf
    }

    private static func makePluckBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let count = AVAudioFrameCount(44100 * 0.20)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = count
        for i in 0..<Int(count) {
            let t = Float(i) / 44100.0
            let env = exp(-t * 14.0)
            let s = sin(2.0 * .pi * 349.23 * t) + 0.45 * sin(2.0 * .pi * 523.25 * t)
            ch[i] = s * env * 0.26
        }
        return buf
    }
}

struct StudioInteractiveBeatGridStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioBeatGridDocument?
    @State private var liveBPM: Int = 120
    @State private var liveSteps: [[Bool]] = []
    @State private var synth = StudioLiveBeatSynthEngine()
    @State private var copiedPattern = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc, !liveSteps.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    // Transport + BPM Glass Bar
                    HStack(spacing: 8) {
                        Button {
                            synth.togglePlay(bpmProvider: { liveBPM }, gridProvider: { liveSteps })
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: synth.isPlaying ? "stop.fill" : "play.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(synth.isPlaying ? "Stop" : "Play")
                                    .font(.caption2.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(accentColor, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                Button { liveBPM = max(60, liveBPM - 4) } label: {
                                    Image(systemName: "minus").font(.system(size: 9.5, weight: .bold)).frame(width: 20, height: 22)
                                }
                                .buttonStyle(.plain)

                                Text("\(liveBPM) BPM")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .contentTransition(.numericText())

                                Button { liveBPM = min(190, liveBPM + 4) } label: {
                                    Image(systemName: "plus").font(.system(size: 9.5, weight: .bold)).frame(width: 20, height: 22)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 28)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }

                        Text(doc.musicalKey)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Button {
                            let summary = "\(doc.title) · \(liveBPM) BPM · \(doc.musicalKey)\n" + doc.tracks.enumerated().map { idx, t in
                                let row = (idx < liveSteps.count ? liveSteps[idx] : t.steps).map { $0 ? "●" : "·" }.joined()
                                return "\(t.name.padding(toLength: 7, withPad: " ", startingAt: 0)) \(row)"
                            }.joined(separator: "\n")
                            onCopyText(summary)
                            copiedPattern = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                copiedPattern = false
                            }
                        } label: {
                            Text(copiedPattern ? "Copied" : "Copy Grid")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedPattern ? Color.green : Color.primary)
                                .padding(.horizontal, 9)
                                .frame(height: 28)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // Tactile 4×16 Liquid Glass Sequencer Pads
                    VStack(spacing: 6) {
                        ForEach(Array(doc.tracks.enumerated()), id: \.element.id) { trackIdx, track in
                            let tColor = aetherColor(fromHex: track.colorHex, fallback: accentColor)
                            HStack(spacing: 4) {
                                Button {
                                    synth.trigger(trackIndex: trackIdx)
                                } label: {
                                    Text(track.name)
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(tColor)
                                        .frame(width: isCompact ? 38 : 46, alignment: .leading)
                                }
                                .buttonStyle(.plain)

                                ForEach(0..<16, id: \.self) { step in
                                    let isOn = trackIdx < liveSteps.count && step < liveSteps[trackIdx].count && liveSteps[trackIdx][step]
                                    let isPlayhead = synth.isPlaying && synth.currentStep == step
                                    let isBeatStart = step % 4 == 0

                                    Button {
                                        guard trackIdx < liveSteps.count, step < liveSteps[trackIdx].count else { return }
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.72)) {
                                            liveSteps[trackIdx][step].toggle()
                                        }
                                        if liveSteps[trackIdx][step] {
                                            synth.trigger(trackIndex: trackIdx)
                                        }
                                    } label: {
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(
                                                isOn
                                                    ? tColor.opacity(isPlayhead ? 1.0 : 0.82)
                                                    : Color.primary.opacity(
                                                        isPlayhead
                                                            ? (colorScheme == .dark ? 0.22 : 0.14)
                                                            : (isBeatStart ? (colorScheme == .dark ? 0.10 : 0.065) : (colorScheme == .dark ? 0.055 : 0.035))
                                                    )
                                            )
                                            .frame(maxWidth: .infinity)
                                            .frame(height: isCompact ? 22 : 25)
                                            .overlay {
                                                if isPlayhead {
                                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.1)
                                                }
                                            }
                                            .shadow(color: (isOn && isPlayhead) ? tColor.opacity(0.65) : .clear, radius: 6)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: synth.isPlaying)
        #endif
        .task(id: url) {
            synth.stop()
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioBeatGridDocument? }
                return StudioAetherAppleEngines.parseBeatGrid(from: data)
            }.value
            doc = parsed
            if let parsed {
                liveBPM = parsed.bpm
                liveSteps = parsed.tracks.map(\.steps)
            }
            onAccentChanged?(Color(red: 0.94, green: 0.26, blue: 0.44), .purple)
        }
        .onDisappear {
            synth.stop()
        }
    }
}

// MARK: - 4. Chameleon Interactive SQL Schema & ER Stage (.sql)

struct StudioInteractiveSQLSchemaStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioSQLSchemaDocument?
    @State private var selectedTableID: String?
    @State private var copiedTag: String?

    private var activeTable: StudioSQLTable? {
        guard let tables = doc?.tables, !tables.isEmpty else { return nil }
        if let id = selectedTableID, let found = tables.first(where: { $0.id == id }) { return found }
        return tables.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc, !doc.tables.isEmpty {
                // Morphing Liquid Glass table switcher
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(doc.tables) { table in
                                let isSelected = activeTable?.id == table.id
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                        selectedTableID = table.id
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "tablecells.fill")
                                            .font(.system(size: 9.5, weight: .semibold))
                                        Text(table.name)
                                            .font(.caption2.weight(.semibold))
                                        Text("\(table.columns.count)")
                                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                                            .opacity(0.75)
                                    }
                                    .foregroundStyle(isSelected ? .white : accentColor)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background { if isSelected { Capsule().fill(accentColor) } }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }

                if let table = activeTable {
                    VStack(alignment: .leading, spacing: 8) {
                        ScrollView {
                            VStack(spacing: 5) {
                                ForEach(table.columns) { col in
                                    HStack(spacing: 6) {
                                        if col.isPrimaryKey {
                                            Text("PK")
                                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.orange, in: Capsule())
                                        } else if col.isForeignKey {
                                            Text("FK")
                                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.teal, in: Capsule())
                                        }

                                        Text(col.name)
                                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                                            .foregroundStyle(.primary)

                                        Spacer(minLength: 4)

                                        if let ref = col.referencesTable {
                                            Text("→ \(ref)")
                                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(.teal)
                                        }

                                        Text(col.dataType)
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2.5)
                                            .background(accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                        .frame(maxHeight: isCompact ? 168 : 196)

                        HStack(spacing: 6) {
                            Text(doc.relations.isEmpty ? "\(doc.tables.count) tables" : "\(doc.tables.count) tables · \(doc.relations.count) relations")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 4)

                            Button {
                                onCopyText(doc.rawSQL)
                                flashCopy("sql")
                            } label: {
                                Text(copiedTag == "sql" ? "Copied" : "SQL")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedTag == "sql" ? Color.green : Color.primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                onCopyText(StudioAetherAppleEngines.generateSwiftDataModel(for: table))
                                flashCopy("swiftdata")
                            } label: {
                                Label(copiedTag == "swiftdata" ? "Copied" : "SwiftData", systemImage: copiedTag == "swiftdata" ? "checkmark" : "swift")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedTag == "swiftdata" ? Color.green : accentColor)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }
                }
            } else if let doc {
                StudioLiquidCodePreviewView(code: doc.rawSQL, fileExtension: "sql", accentColor: accentColor, maxHeight: isCompact ? 180 : 210)
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedTableID)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioSQLSchemaDocument? }
                return StudioAetherAppleEngines.parseSQLSchema(from: raw)
            }.value
            doc = parsed
            selectedTableID = parsed?.tables.first?.id
            onAccentChanged?(Color(red: 0.16, green: 0.56, blue: 0.96), .teal)
        }
    }

    private func flashCopy(_ tag: String) {
        copiedTag = tag
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedTag == tag { copiedTag = nil }
        }
    }
}

// MARK: - 5. Chameleon Interactive WCAG Contrast & Vision Simulator Stage (.a11y.json)

private enum StudioVisionSimulationMode: String, CaseIterable, Identifiable {
    case normal = "Normal"
    case protanopia = "Protan"
    case deuteranopia = "Deutan"
    case tritanopia = "Tritan"

    var id: String { rawValue }

    func transform(hex: String) -> Color {
        let (r, g, b) = StudioAetherAppleEngines.hexToRGB(hex)
        switch self {
        case .normal:
            return Color(red: r, green: g, blue: b)
        case .protanopia:
            return Color(
                red: min(1, 0.567 * r + 0.433 * g),
                green: min(1, 0.558 * r + 0.442 * g),
                blue: min(1, 0.242 * g + 0.758 * b)
            )
        case .deuteranopia:
            return Color(
                red: min(1, 0.625 * r + 0.375 * g),
                green: min(1, 0.700 * r + 0.300 * g),
                blue: min(1, 0.300 * g + 0.700 * b)
            )
        case .tritanopia:
            return Color(
                red: min(1, 0.950 * r + 0.050 * g),
                green: min(1, 0.433 * g + 0.567 * b),
                blue: min(1, 0.475 * g + 0.525 * b)
            )
        }
    }
}

struct StudioInteractiveContrastLabStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioContrastLabDocument?
    @State private var selectedPairID: Int = 0
    @State private var visionMode: StudioVisionSimulationMode = .normal
    @State private var copiedSwift = false

    private var activePair: StudioContrastPair? {
        guard let pairs = doc?.pairs, !pairs.isEmpty else { return nil }
        return pairs.first(where: { $0.id == selectedPairID }) ?? pairs.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc, let pair = activePair {
                let fgColor = visionMode.transform(hex: pair.foregroundHex)
                let bgColor = visionMode.transform(hex: pair.backgroundHex)
                let gradeText = pair.passesAAA ? "AAA" : (pair.passesAA ? "AA" : (pair.passesLargeAA ? "AA Large" : "Fail"))
                let gradeColor: Color = pair.passesAA ? .green : (pair.passesLargeAA ? .orange : .red)

                // Live Legibility & Vision Simulation Preview Canvas
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(String(format: "%.2f : 1", pair.ratio))
                            .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                            .foregroundStyle(fgColor)
                            .contentTransition(.numericText())

                        Text(gradeText)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(gradeColor, in: Capsule())

                        Spacer(minLength: 4)

                        Text("\(pair.foregroundHex) / \(pair.backgroundHex)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(fgColor.opacity(0.82))
                    }

                    Text("The quick brown fox jumps over the lazy dog · 다람쥐 헌 쳇바퀴에 타고파")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(fgColor)
                        .lineLimit(2)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(bgColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                }

                // Pair Selector + Vision Simulation Bar
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(doc.pairs) { item in
                                let selected = item.id == pair.id
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                                        selectedPairID = item.id
                                    }
                                    onAccentChanged?(aetherColor(fromHex: item.backgroundHex, fallback: accentColor), aetherColor(fromHex: item.foregroundHex, fallback: .teal))
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(aetherColor(fromHex: item.backgroundHex, fallback: accentColor))
                                            .frame(width: 11, height: 11)
                                            .overlay {
                                                Circle().fill(aetherColor(fromHex: item.foregroundHex, fallback: .white)).frame(width: 5, height: 5)
                                            }
                                        Text(item.label)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(selected ? .white : .primary)
                                    }
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .background { if selected { Capsule().fill(accentColor) } }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }

                HStack(spacing: 6) {
                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            ForEach(StudioVisionSimulationMode.allCases) { mode in
                                let selected = visionMode == mode
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                        visionMode = mode
                                    }
                                } label: {
                                    Text(mode.rawValue)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(selected ? .white : .secondary)
                                        .padding(.horizontal, 7)
                                        .frame(height: 22)
                                        .background { if selected { Capsule().fill(accentColor) } }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    Button {
                        onCopyText(doc.swiftUISnippet)
                        copiedSwift = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedSwift = false
                        }
                    } label: {
                        Label(copiedSwift ? "Copied" : "SwiftUI", systemImage: copiedSwift ? "checkmark" : "swift")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedSwift ? Color.green : accentColor)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedPairID)
        .sensoryFeedback(.selection, trigger: visionMode)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioContrastLabDocument? }
                return StudioAetherAppleEngines.parseContrastLab(from: data)
            }.value
            doc = parsed
            selectedPairID = parsed?.pairs.first?.id ?? 0
            onAccentChanged?(Color(red: 0.14, green: 0.66, blue: 0.52), .indigo)
        }
    }
}
