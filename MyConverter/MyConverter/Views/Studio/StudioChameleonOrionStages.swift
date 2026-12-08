import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Orion Helpers

private nonisolated func orionColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private nonisolated func orionDecodeBase64CGImage(_ base64: String?) -> CGImage? {
    guard let base64, !base64.isEmpty, let data = Data(base64Encoded: base64),
          let src = CGImageSourceCreateWithData(data as CFData, nil) else {
        return nil
    }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

// MARK: - 0. Tactile Refractive Liquid Glass Progress Orb (Progress View Upgrade)

/// Minimal, squishy, touch-responsive Liquid Glass status orb with a live circular progress arc,
/// phase-reactive prismatic halo, and an optical ripple ring on tap/interaction.
struct StudioInteractiveProgressOrb: View {
    let progress: Double
    let symbolName: String
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var haloRotation: Double = 0
    @State private var bloomBreathing = false
    @State private var rippleScale: CGFloat = 0.85
    @State private var rippleOpacity: Double = 0.0
    @State private var isHovered = false
    @State private var isPressed = false

    var body: some View {
        let clamped = min(max(isCompleted ? 1.0 : progress, 0.06), 1.0)

        ZStack {
            // Soft breathing outer optical bloom
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            primaryTint.opacity(colorScheme == .dark ? 0.38 : 0.24),
                            secondaryTint.opacity(colorScheme == .dark ? 0.15 : 0.09),
                            .clear
                        ],
                        center: .center,
                        startRadius: 2,
                        endRadius: 23
                    )
                )
                .frame(width: 42, height: 42)
                .scaleEffect((!reduceMotion && !isCompleted && bloomBreathing) ? 1.12 : 0.96)
                .opacity((!reduceMotion && !isCompleted && bloomBreathing) ? 1.0 : 0.78)

            // Expanding dual optical ripple rings on phase change, press, or completion
            if !reduceMotion {
                Circle()
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                (isCompleted ? Color.green : primaryTint).opacity(rippleOpacity),
                                (isCompleted ? Color.mint : secondaryTint).opacity(rippleOpacity * 0.72)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isCompleted ? 1.8 : 1.4
                    )
                    .frame(width: 36, height: 36)
                    .scaleEffect(rippleScale)
                    .allowsHitTesting(false)

                if isCompleted {
                    Circle()
                        .strokeBorder(Color.mint.opacity(rippleOpacity * 0.55), lineWidth: 1.0)
                        .frame(width: 36, height: 36)
                        .scaleEffect(max(0.86, rippleScale * 1.14))
                        .allowsHitTesting(false)
                }
            }

            // Frosted Liquid Glass core sphere with curved top specular crescent & inner refraction rim
            Circle()
                .fill(primaryTint.opacity(colorScheme == .dark ? 0.18 : 0.10))
                .frame(width: 34, height: 34)
                .glassEffect(.regular.tint(primaryTint.opacity(colorScheme == .dark ? 0.22 : 0.12)), in: Circle())
                .overlay(alignment: .top) {
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(colorScheme == .dark ? 0.34 : 0.62), .clear],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 22, height: 11)
                        .padding(.top, 2.5)
                        .allowsHitTesting(false)
                }
                .overlay {
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(colorScheme == .dark ? 0.36 : 0.72),
                                    Color.white.opacity(0.05)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                }

            // Base optical track ring
            Circle()
                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 2.0)
                .frame(width: 34, height: 34)

            // Live circular Liquid Glass progress arc
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(
                    AngularGradient(
                        stops: [
                            .init(color: primaryTint, location: 0.0),
                            .init(color: secondaryTint, location: 0.55),
                            .init(color: Color.white.opacity(colorScheme == .dark ? 0.85 : 0.96), location: 0.95),
                            .init(color: primaryTint, location: 1.0)
                        ],
                        center: .center,
                        angle: .degrees(reduceMotion ? 0 : haloRotation)
                    ),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: 34, height: 34)
                .shadow(color: primaryTint.opacity(0.45), radius: 4)
                .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.80), value: clamped)

            Image(systemName: isCompleted ? "checkmark" : symbolName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isCompleted ? Color.green : primaryTint)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: !isCompleted && !reduceMotion)
        }
        .frame(width: 38, height: 38)
        .scaleEffect(
            x: reduceMotion ? 1.0 : (isPressed ? 0.94 : (isCompleted ? 1.06 : (isHovered ? 1.06 : 1.0))),
            y: reduceMotion ? 1.0 : (isPressed ? 0.89 : (isCompleted ? 1.06 : (isHovered ? 1.06 : 1.0)))
        )
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.60), value: isPressed)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: isHovered)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.65), value: isCompleted)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.42), value: primaryTint)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.42), value: secondaryTint)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isPressed {
                        isPressed = true
                        triggerOpticalRipple()
                    }
                }
                .onEnded { _ in
                    isPressed = false
                }
        )
        #if os(macOS)
        .onHover { hovering in
            isHovered = hovering
        }
        #endif
        .onAppear {
            guard !reduceMotion && !isCompleted else { return }
            withAnimation(.linear(duration: 3.0).repeatForever(autoreverses: false)) {
                haloRotation = 360
            }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                bloomBreathing = true
            }
        }
        .onChange(of: symbolName) { _, _ in
            triggerOpticalRipple()
        }
        .onChange(of: isCompleted) { _, done in
            if done { triggerOpticalRipple() }
        }
    }

    private func triggerOpticalRipple() {
        guard !reduceMotion else { return }
        rippleScale = 0.86
        rippleOpacity = 0.65
        withAnimation(.easeOut(duration: 0.55)) {
            rippleScale = 1.48
            rippleOpacity = 0.0
        }
    }
}

// MARK: - 1. Chameleon Apple Vision Photo Aesthetics & Composition Coach Stage (.photocoach.json)

private enum StudioPhotoOverlayMode: String, CaseIterable, Identifiable {
    case saliency = "Focus"
    case thirds = "Thirds"
    case horizon = "Level"
    case clean = "Clean"

    var id: String { rawValue }
}

struct StudioInteractivePhotoCoachStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var overlayNamespace

    @State private var doc: StudioPhotoCoachDocument?
    @State private var previewImage: CGImage?
    @State private var overlayMode: StudioPhotoOverlayMode = .saliency
    @State private var showRecipe = false
    @State private var copiedRecipe = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = orionColor(fromHex: doc.accentHex, fallback: accentColor)
                let secondary = orionColor(fromHex: doc.secondaryHex, fallback: .cyan)
                let scoreColor: Color = doc.aestheticScore >= 80 ? .green : (doc.aestheticScore >= 60 ? .orange : .red)

                // Interactive Photo Canvas with Live Vision Overlays
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let h = max(1, geo.size.height)

                    ZStack {
                        if let previewImage {
                            Image(decorative: previewImage, scale: displayScale)
                                .resizable()
                                .scaledToFill()
                                .frame(width: w, height: h)
                        } else {
                            LinearGradient(colors: [primary.opacity(0.65), secondary.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 42, weight: .light))
                                .foregroundStyle(.white.opacity(0.75))
                        }

                        // Rule-of-Thirds Grid Overlay
                        if overlayMode == .thirds || overlayMode == .saliency {
                            Path { p in
                                p.move(to: CGPoint(x: w / 3, y: 0)); p.addLine(to: CGPoint(x: w / 3, y: h))
                                p.move(to: CGPoint(x: 2 * w / 3, y: 0)); p.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                                p.move(to: CGPoint(x: 0, y: h / 3)); p.addLine(to: CGPoint(x: w, y: h / 3))
                                p.move(to: CGPoint(x: 0, y: 2 * h / 3)); p.addLine(to: CGPoint(x: w, y: 2 * h / 3))
                            }
                            .stroke(Color.white.opacity(overlayMode == .thirds ? 0.55 : 0.22), lineWidth: 0.8)
                        }

                        // Apple Vision Attention Saliency Reticle
                        if overlayMode == .saliency {
                            let sx = w * doc.saliencyX
                            let sy = h * doc.saliencyY
                            ZStack {
                                Circle()
                                    .fill(RadialGradient(colors: [primary.opacity(0.45), .clear], center: .center, startRadius: 4, endRadius: 42))
                                    .frame(width: 84, height: 84)
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.92), lineWidth: 1.5)
                                    .frame(width: 30, height: 30)
                                    .shadow(color: primary.opacity(0.8), radius: 6)
                                Circle()
                                    .fill(primary)
                                    .frame(width: 7, height: 7)
                            }
                            .position(x: sx, y: sy)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }

                        // Apple Vision Horizon Tilt Level Line
                        if overlayMode == .horizon {
                            ZStack {
                                Rectangle()
                                    .fill(abs(doc.horizonDegrees) < 0.8 ? Color.green : Color.orange)
                                    .frame(width: w * 0.72, height: 1.6)
                                    .rotationEffect(.degrees(doc.horizonDegrees))
                                    .shadow(color: .black.opacity(0.45), radius: 3)

                                Text(String(format: "%+.1f°", doc.horizonDegrees))
                                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .glassEffect(.regular, in: Capsule())
                                    .offset(y: -22)
                            }
                            .transition(.opacity)
                        }

                        // Floating Aesthetic Score Ring Badge (Top Left)
                        VStack {
                            HStack {
                                HStack(spacing: 7) {
                                    ZStack {
                                        Circle().stroke(Color.white.opacity(0.24), lineWidth: 3)
                                        Circle()
                                            .trim(from: 0, to: CGFloat(doc.aestheticScore) / 100.0)
                                            .stroke(scoreColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                            .rotationEffect(.degrees(-90))
                                        Text("\(doc.aestheticScore)")
                                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                            .foregroundStyle(.white)
                                    }
                                    .frame(width: 28, height: 28)

                                    VStack(alignment: .leading, spacing: 0) {
                                        Text("Aesthetics")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(.white)
                                        Text(doc.faceCount > 0 ? "\(doc.faceCount) face(s)" : doc.sourceLabel)
                                            .font(.system(size: 8.5, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.8))
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .glassEffect(.regular, in: Capsule())

                                Spacer()
                            }
                            .padding(10)
                            Spacer()
                        }
                    }
                    .frame(width: w, height: h)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 186 : 214)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.26), lineWidth: 1)
                }

                // Overlay Mode Switcher + Edit Recipe Toggle + Copy
                HStack(spacing: 6) {
                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            ForEach(StudioPhotoOverlayMode.allCases) { item in
                                let selected = overlayMode == item
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                        overlayMode = item
                                    }
                                } label: {
                                    Text(item.rawValue)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(selected ? .white : .secondary)
                                        .padding(.horizontal, 8)
                                        .frame(height: 22)
                                        .background {
                                            if selected {
                                                Capsule()
                                                    .fill(primary)
                                                    .matchedGeometryEffect(id: "orionPhotoOverlay", in: overlayNamespace)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                            showRecipe.toggle()
                        }
                    } label: {
                        Label(showRecipe ? "Tips" : "Edit Recipe", systemImage: "slider.horizontal.3")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(showRecipe ? primary : .primary)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())

                    Button {
                        onCopyText(StudioOrionAppleEngines.generatePhotoRecipeText(for: doc))
                        copiedRecipe = true
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedRecipe = false
                        }
                    } label: {
                        Text(copiedRecipe ? "Copied" : "Copy")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedRecipe ? Color.green : primary)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                }

                // Critique / Apple Photos Edit Recipe Surface
                VStack(alignment: .leading, spacing: 8) {
                    Text(doc.critiqueHeadline)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    if showRecipe {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                            ForEach(doc.editRecipe) { adj in
                                HStack {
                                    Text(adj.label)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(adj.valueText)
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(primary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(doc.tips, id: \.self) { tip in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle()
                                        .fill(primary)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 5)
                                    Text(tip)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .padding(11)
                .background { LiquidGlassControlSurface(cornerRadius: 15) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: overlayMode)
        #endif
        .task(id: url) {
            let loaded: (StudioPhotoCoachDocument?, CGImage?) = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url),
                      let parsed = StudioOrionAppleEngines.parsePhotoCoach(from: data) else {
                    return (nil, nil)
                }
                return (parsed, orionDecodeBase64CGImage(parsed.previewPNGBase64))
            }.value
            doc = loaded.0
            previewImage = loaded.1
            if let parsed = loaded.0 {
                onAccentChanged?(
                    orionColor(fromHex: parsed.accentHex, fallback: accentColor),
                    orionColor(fromHex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }
}

// MARK: - 2. Chameleon Acoustic Mastering & Vocal IQ Stage (.vocaliq.json)

private enum StudioVocalEQPreset: String, CaseIterable, Identifiable {
    case optimal = "AI Mix"
    case podcast = "Podcast"
    case airy = "Airy"
    case flat = "Flat"

    var id: String { rawValue }
}

struct StudioInteractiveVocalIQStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var presetNamespace

    @State private var doc: StudioVocalIQDocument?
    @State private var liveGains: [Double] = [0, 0, 0, 0, 0]
    @State private var preset: StudioVocalEQPreset = .optimal
    @State private var copiedEQ = false

    private func applyPreset(_ target: StudioVocalEQPreset) {
        preset = target
        guard let doc else { return }
        switch target {
        case .optimal:
            liveGains = doc.bands.map(\.recommendedGainDB)
        case .podcast:
            liveGains = [-2.5, 1.5, 0.5, 2.8, 1.2]
        case .airy:
            liveGains = [-1.5, 0.0, -0.5, 2.0, 3.8]
        case .flat:
            liveGains = [0.0, 0.0, 0.0, 0.0, 0.0]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = orionColor(fromHex: doc.accentHex, fallback: accentColor)

                VStack(alignment: .leading, spacing: 11) {
                    // Loudness & Dynamics Telemetry Strip
                    HStack(spacing: 8) {
                        metricBadge(title: "Loudness", value: String(format: "%.1f LUFS", doc.lufsEstimate), tint: primary)
                        metricBadge(title: "Peak", value: String(format: "%.1f dB", doc.peakDB), tint: doc.peakDB > -0.5 ? .orange : .green)
                        metricBadge(title: "Dynamics", value: String(format: "%.1f dB", doc.dynamicRangeDB), tint: .indigo)
                    }

                    // Tactile 5-Band Liquid Glass Draggable EQ Equalizer
                    HStack(spacing: 8) {
                        ForEach(Array(doc.bands.prefix(5).enumerated()), id: \.element.id) { idx, band in
                            let bColor = orionColor(fromHex: band.colorHex, fallback: primary)
                            let gain = idx < liveGains.count ? liveGains[idx] : band.recommendedGainDB
                            let norm = min(1.0, max(0.0, (gain + 6.0) / 12.0))

                            VStack(spacing: 5) {
                                Text(String(format: "%+.1f", gain))
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(abs(gain) > 0.2 ? bColor : .secondary)

                                GeometryReader { geo in
                                    let h = max(1, geo.size.height)
                                    let thumbY = h * (1.0 - norm)
                                    let midY = h * 0.5

                                    ZStack(alignment: .top) {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                            .overlay {
                                                // Measured spectrum energy whisper backdrop
                                                VStack {
                                                    Spacer()
                                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                        .fill(bColor.opacity(0.16))
                                                        .frame(height: max(6, h * band.measuredEnergy))
                                                }
                                            }

                                        // Center 0 dB hairline
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.16))
                                            .frame(height: 1)
                                            .offset(y: midY)

                                        // Active gain bar from 0 dB center
                                        let barTop = min(midY, thumbY)
                                        let barHeight = max(3, abs(thumbY - midY))
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(bColor.opacity(0.85))
                                            .frame(width: 8, height: barHeight)
                                            .offset(y: barTop)

                                        // Optical glass thumb bead
                                        Circle()
                                            .fill(.white)
                                            .frame(width: 14, height: 14)
                                            .overlay { Circle().strokeBorder(bColor, lineWidth: 2) }
                                            .shadow(color: bColor.opacity(0.45), radius: 5)
                                            .offset(y: max(0, min(h - 14, thumbY - 7)))
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .contentShape(Rectangle())
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .onChanged { drag in
                                                let f = min(1.0, max(0.0, 1.0 - Double(drag.location.y / h)))
                                                let db = ((f * 12.0 - 6.0) * 10).rounded() / 10.0
                                                if idx < liveGains.count { liveGains[idx] = db }
                                            }
                                    )
                                }
                                .frame(height: isCompact ? 96 : 112)

                                VStack(spacing: 0) {
                                    Text(band.label)
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(band.frequencyLabel)
                                        .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }

                    // Preset Switcher + Copy EQ Bar
                    HStack(spacing: 6) {
                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                ForEach(StudioVocalEQPreset.allCases) { item in
                                    let selected = preset == item
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                            applyPreset(item)
                                        }
                                    } label: {
                                        Text(item.rawValue)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(selected ? .white : .secondary)
                                            .padding(.horizontal, 8)
                                            .frame(height: 22)
                                            .background {
                                                if selected {
                                                    Capsule()
                                                        .fill(primary)
                                                        .matchedGeometryEffect(id: "orionEQPreset", in: presetNamespace)
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(StudioOrionAppleEngines.generateVocalEQRecipeText(for: doc, gains: liveGains))
                            copiedEQ = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                copiedEQ = false
                            }
                        } label: {
                            Text(copiedEQ ? "Copied" : "Copy EQ")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedEQ ? Color.green : primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    if !doc.advice.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform.badge.mic")
                                .font(.caption2)
                                .foregroundStyle(primary)
                            Text(doc.advice)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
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
        .sensoryFeedback(.selection, trigger: preset)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioVocalIQDocument? }
                return StudioOrionAppleEngines.parseVocalIQ(from: data)
            }.value
            doc = parsed
            if let parsed {
                liveGains = parsed.bands.map(\.recommendedGainDB)
                onAccentChanged?(
                    orionColor(fromHex: parsed.accentHex, fallback: accentColor),
                    orionColor(fromHex: parsed.secondaryHex, fallback: .indigo)
                )
            }
        }
    }

    private func metricBadge(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 3. Chameleon NaturalLanguage Tone & Readability Lab Stage (.stylelab.json)

struct StudioInteractiveStyleLabStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var toneNamespace

    @State private var doc: StudioStyleLabDocument?
    @State private var selectedVariantID: String = "executive"
    @State private var copiedTone = false

    private var activeVariant: StudioStyleRewriteVariant? {
        guard let variants = doc?.variants, !variants.isEmpty else { return nil }
        return variants.first(where: { $0.id == selectedVariantID }) ?? variants.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc, let variant = activeVariant {
                let primary = orionColor(fromHex: doc.accentHex, fallback: accentColor)
                let secondary = orionColor(fromHex: doc.secondaryHex, fallback: .pink)
                let sentimentNorm = min(1.0, max(0.0, (doc.sentimentScore + 1.0) * 0.5))

                VStack(alignment: .leading, spacing: 11) {
                    // Readability Ring + Sentiment Spectrum Header
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 4.5)
                            Circle()
                                .trim(from: 0, to: CGFloat(doc.readabilityScore) / 100.0)
                                .stroke(primary, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(doc.readabilityScore)")
                                .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(primary)
                        }
                        .frame(width: 40, height: 40)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(doc.toneBadge)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                Text("· \(doc.wordCount)w · \(doc.lexicalDiversity)% rich")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            // NaturalLanguage Sentiment Spectrum Bar
                            GeometryReader { geo in
                                let w = max(1, geo.size.width)
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [.orange.opacity(0.65), .secondary.opacity(0.28), .green.opacity(0.75)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(height: 5)
                                    Circle()
                                        .fill(.white)
                                        .frame(width: 10, height: 10)
                                        .overlay { Circle().strokeBorder(primary, lineWidth: 2) }
                                        .offset(x: max(0, min(w - 10, w * sentimentNorm - 5)))
                                }
                            }
                            .frame(height: 10)
                        }
                    }

                    // Liquid Glass Tone Morph Switcher
                    HStack(spacing: 6) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            GlassEffectContainer(spacing: 2) {
                                HStack(spacing: 2) {
                                    ForEach(doc.variants) { item in
                                        let selected = item.id == variant.id
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                                selectedVariantID = item.id
                                            }
                                        } label: {
                                            Text(item.label)
                                                .font(.system(size: 10, weight: .semibold))
                                                .foregroundStyle(selected ? .white : .secondary)
                                                .padding(.horizontal, 9)
                                                .frame(height: 24)
                                                .background {
                                                    if selected {
                                                        Capsule()
                                                            .fill(LinearGradient(colors: [primary, secondary], startPoint: .leading, endPoint: .trailing))
                                                            .matchedGeometryEffect(id: "orionToneMorph", in: toneNamespace)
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
                            onCopyText(variant.text)
                            copiedTone = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                copiedTone = false
                            }
                        } label: {
                            Text(copiedTone ? "Copied" : "Copy")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTone ? Color.green : primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // Active Morphed Text Preview
                    ScrollView {
                        Text(variant.text)
                            .font(.callout)
                            .lineSpacing(3)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: isCompact ? 118 : 138)
                    .padding(11)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .id(variant.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedVariantID)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioStyleLabDocument? }
                return StudioOrionAppleEngines.parseStyleLab(from: data)
            }.value
            doc = parsed
            if let parsed {
                selectedVariantID = parsed.variants.dropFirst().first?.id ?? parsed.variants.first?.id ?? "original"
                onAccentChanged?(
                    orionColor(fromHex: parsed.accentHex, fallback: accentColor),
                    orionColor(fromHex: parsed.secondaryHex, fallback: .pink)
                )
            }
        }
    }
}

// MARK: - 4. Chameleon Interactive Weighted Decision Matrix Stage (.matrix.json)

struct StudioInteractiveDecisionMatrixStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioDecisionMatrixDocument?
    @State private var weights: [String: Int] = [:]
    @State private var copiedTable = false

    private func rankedOptions(for doc: StudioDecisionMatrixDocument) -> [(option: StudioDecisionOption, percent: Int)] {
        let maxPossible = max(1, doc.criteria.reduce(0) { $0 + (weights[$1.id] ?? $1.defaultWeight) * 10 })
        return doc.options.map { opt in
            let sum = doc.criteria.reduce(0) { $0 + (opt.scores[$1.id] ?? 5) * (weights[$1.id] ?? $1.defaultWeight) }
            let pct = Int((Double(sum) / Double(maxPossible) * 100.0).rounded())
            return (opt, pct)
        }
        .sorted { $0.percent > $1.percent }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let ranked = rankedOptions(for: doc)
                let winner = ranked.first

                VStack(alignment: .leading, spacing: 11) {
                    // Header + Copy Markdown
                    HStack(spacing: 8) {
                        if let winner {
                            let wColor = orionColor(fromHex: winner.option.colorHex, fallback: accentColor)
                            HStack(spacing: 6) {
                                Image(systemName: "trophy.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(wColor)
                                Text(winner.option.name)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("\(winner.percent)%")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(wColor)
                                    .contentTransition(.numericText())
                            }
                        }

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(StudioOrionAppleEngines.generateDecisionMarkdown(for: doc, weights: weights))
                            copiedTable = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                copiedTable = false
                            }
                        } label: {
                            Text(copiedTable ? "Copied" : "Markdown")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTable ? Color.green : accentColor)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // Live Re-Ranking Option Bars
                    VStack(spacing: 7) {
                        ForEach(Array(ranked.enumerated()), id: \.element.option.id) { rankIdx, item in
                            let oColor = orionColor(fromHex: item.option.colorHex, fallback: accentColor)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("#\(rankIdx + 1)")
                                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(rankIdx == 0 ? oColor : .secondary)
                                    Text(item.option.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if !item.option.tagline.isEmpty {
                                        Text("· \(item.option.tagline)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                    Text("\(item.percent)%")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(oColor)
                                        .contentTransition(.numericText())
                                }

                                GeometryReader { geo in
                                    let w = max(1, geo.size.width)
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                        Capsule()
                                            .fill(LinearGradient(colors: [oColor, oColor.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                                            .frame(width: max(12, w * CGFloat(item.percent) / 100.0))
                                    }
                                }
                                .frame(height: 7)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.78), value: ranked.map(\.option.id))

                    // Tactile Tap-to-Weight Criterion Pills (1..5)
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                ForEach(doc.criteria) { criterion in
                                    let wVal = weights[criterion.id] ?? criterion.defaultWeight
                                    Button {
                                        let next = wVal >= 5 ? 1 : wVal + 1
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.76)) {
                                            weights[criterion.id] = next
                                        }
                                        if let top = rankedOptions(for: doc).first {
                                            onAccentChanged?(orionColor(fromHex: top.option.colorHex, fallback: accentColor), .teal)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Text(criterion.name)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Text("×\(wVal)")
                                                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 5.5)
                                                .padding(.vertical, 1.5)
                                                .background(accentColor, in: Capsule())
                                                .contentTransition(.numericText())
                                        }
                                        .padding(.horizontal, 9)
                                        .frame(height: 27)
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                    .help("Tap to adjust weight (1–5)")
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
        .sensoryFeedback(.selection, trigger: weights)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioDecisionMatrixDocument? }
                return StudioOrionAppleEngines.parseDecisionMatrix(from: data)
            }.value
            doc = parsed
            if let parsed {
                var initWeights: [String: Int] = [:]
                for c in parsed.criteria { initWeights[c.id] = c.defaultWeight }
                weights = initWeights
                onAccentChanged?(
                    orionColor(fromHex: parsed.accentHex, fallback: accentColor),
                    orionColor(fromHex: parsed.secondaryHex, fallback: .green)
                )
            }
        }
    }
}

// MARK: - 5. Chameleon Interactive Smart Meeting & Action Hub Stage (.actionhub.json)

private enum StudioActionHubTab: String, CaseIterable, Identifiable {
    case actions = "Actions"
    case decisions = "Decisions"
    case followUp = "Follow-Up"

    var id: String { rawValue }
}

struct StudioInteractiveActionHubStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabNamespace

    @State private var doc: StudioActionHubDocument?
    @State private var activeTab: StudioActionHubTab = .actions
    @State private var completedIDs: Set<Int> = []
    @State private var copiedTag: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = orionColor(fromHex: doc.accentHex, fallback: accentColor)
                let completionRatio = doc.actions.isEmpty ? 0.0 : Double(completedIDs.count) / Double(doc.actions.count)

                VStack(alignment: .leading, spacing: 10) {
                    // Completion Progress Ring + Title Header
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().stroke(Color.primary.opacity(0.10), lineWidth: 4.5)
                            Circle()
                                .trim(from: 0, to: completionRatio)
                                .stroke(primary, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(completedIDs.count)/\(doc.actions.count)")
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(primary)
                        }
                        .frame(width: 38, height: 38)
                        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: completionRatio)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(doc.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(doc.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        Spacer(minLength: 4)
                    }

                    // Morphing Tab Bar + Quick Copy
                    HStack(spacing: 6) {
                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                ForEach(StudioActionHubTab.allCases) { tab in
                                    let selected = activeTab == tab
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                            activeTab = tab
                                        }
                                    } label: {
                                        Text(tab.rawValue)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(selected ? .white : .secondary)
                                            .padding(.horizontal, 8)
                                            .frame(height: 22)
                                            .background {
                                                if selected {
                                                    Capsule()
                                                        .fill(primary)
                                                        .matchedGeometryEffect(id: "orionHubTab", in: tabNamespace)
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        Button {
                            let text = activeTab == .followUp
                                ? doc.followUpEmail
                                : StudioOrionAppleEngines.generateActionHubMarkdown(for: doc, completedIDs: completedIDs)
                            onCopyText(text)
                            copiedTag = "copy"
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedTag == "copy" { copiedTag = nil }
                            }
                        } label: {
                            Text(copiedTag == "copy" ? "Copied" : (activeTab == .followUp ? "Copy Email" : "Markdown"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTag == "copy" ? Color.green : primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // Active Tab Body
                    switch activeTab {
                    case .actions:
                        ScrollView {
                            VStack(spacing: 6) {
                                ForEach(doc.actions) { item in
                                    let isDone = completedIDs.contains(item.id)
                                    let prioColor: Color = item.priority == "high" ? .red : (item.priority == "low" ? .secondary : primary)

                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.76)) {
                                            if isDone { completedIDs.remove(item.id) }
                                            else { completedIDs.insert(item.id) }
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(isDone ? primary : prioColor.opacity(0.75))
                                                .contentTransition(.symbolEffect(.replace))

                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.title)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(isDone ? .tertiary : .primary)
                                                    .strikethrough(isDone)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)

                                                HStack(spacing: 6) {
                                                    Text(item.owner)
                                                        .font(.system(size: 9.5, weight: .bold))
                                                        .foregroundStyle(primary)
                                                    Text("· \(item.dueLabel)")
                                                        .font(.system(size: 9.5, weight: .medium))
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            Spacer(minLength: 4)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: isCompact ? 156 : 182)

                    case .decisions:
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(doc.decisions, id: \.self) { decision in
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.caption)
                                        .foregroundStyle(primary)
                                    Text(decision)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                        }

                    case .followUp:
                        ScrollView {
                            Text(doc.followUpEmail)
                                .font(.caption)
                                .lineSpacing(2.5)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: isCompact ? 136 : 158)
                        .padding(10)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: activeTab)
        .sensoryFeedback(.impact(weight: .light), trigger: completedIDs.count)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioActionHubDocument? }
                return StudioOrionAppleEngines.parseActionHub(from: data)
            }.value
            doc = parsed
            completedIDs = []
            if let parsed {
                onAccentChanged?(
                    orionColor(fromHex: parsed.accentHex, fallback: accentColor),
                    orionColor(fromHex: parsed.secondaryHex, fallback: .blue)
                )
            }
        }
    }
}
