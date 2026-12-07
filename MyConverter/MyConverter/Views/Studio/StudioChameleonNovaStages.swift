import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import os
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Nova Helpers

private nonisolated func novaColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private nonisolated func novaDecodeBase64CGImage(_ base64: String?) -> CGImage? {
    guard let base64, !base64.isEmpty, let data = Data(base64Encoded: base64),
          let src = CGImageSourceCreateWithData(data as CFData, nil) else {
        return nil
    }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

// MARK: - 0. Tactile Interactive Liquid Glass Progress Lens (Progress View Upgrade)

/// Ultra-minimal, pointer/touch-responsive Liquid Glass progress lens rail.
/// Glides with refractive droplet bloom and reveals a subtle on-device Apple engine whisper pill
/// on tap or hover without adding visual clutter to the Progress View.
struct StudioInteractiveLiquidProgressLens: View {
    let progress: Double
    let phase: StudioExecutionPhase
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool
    let onTapRail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoverFraction: Double? = nil
    @State private var isPressed = false

    private var activeEngineBadge: (label: String, symbol: String) {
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
            return ("Ready", "checkmark.seal.fill")
        }
    }

    var body: some View {
        let clamped = min(max(progress, isCompleted ? 1.0 : 0.04), 1.0)

        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let fillW = max(14, w * clamped)

            ZStack(alignment: .leading) {
                // Optical glass track
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.065))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.48), lineWidth: 0.75)
                    }

                // Liquid refractive fill
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                primaryTint.opacity(0.92),
                                secondaryTint.opacity(0.94),
                                primaryTint
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: fillW)
                    .overlay(alignment: .top) {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.55), Color.clear],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(height: 3)
                            .padding(.horizontal, 3)
                            .padding(.top, 1)
                    }
                    .shadow(color: primaryTint.opacity(colorScheme == .dark ? 0.55 : 0.34), radius: isPressed ? 10 : 6, y: 1)

                // Leading-edge optical droplet bead
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [.white, primaryTint.opacity(0.85)],
                            center: .center,
                            startRadius: 0.5,
                            endRadius: 6
                        )
                    )
                    .frame(width: isPressed ? 12 : 9.5, height: isPressed ? 12 : 9.5)
                    .shadow(color: primaryTint.opacity(0.75), radius: 6)
                    .offset(x: max(2, fillW - 6))

                // Interactive hover/touch catchlight shimmer
                if let hover = hoverFraction {
                    let hx = min(max(w * hover, 10), w - 10)
                    Circle()
                        .fill(Color.white.opacity(0.52))
                        .frame(width: 24, height: 10)
                        .blur(radius: 5)
                        .position(x: hx, y: geo.size.height / 2)
                        .allowsHitTesting(false)
                }
            }
            .scaleEffect(y: isPressed ? 1.18 : 1.0)
            .contentShape(Rectangle().inset(by: -6))
            #if os(macOS)
            .onContinuousHover(coordinateSpace: .local) { hoverPhase in
                switch hoverPhase {
                case .active(let pt):
                    hoverFraction = min(max(pt.x / w, 0), 1)
                case .ended:
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                        hoverFraction = nil
                    }
                }
            }
            #endif
            .onTapGesture {
                withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.65)) {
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
            .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82), value: clamped)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: isPressed)
            .overlay(alignment: .topTrailing) {
                if hoverFraction != nil && !isCompleted {
                    HStack(spacing: 4) {
                        Image(systemName: activeEngineBadge.symbol)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(primaryTint)
                        Text(activeEngineBadge.label)
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .glassEffect(.regular, in: Capsule())
                    .offset(y: -26)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(height: 10)
    }
}

// MARK: - 1. Chameleon Spatial Ambient Soundscape Mixer Stage (.soundscape.json)

private nonisolated struct StudioSoundscapeAudioState: Sendable {
    var levels: [Float] = [0.6, 0.45, 0.3, 0.25]
    var baseFreq: Float = 196.0
    var pinkB0: Float = 0, pinkB1: Float = 0, pinkB2: Float = 0
    var windLP: Float = 0
    var phase1: Float = 0, phase2: Float = 0, phase3: Float = 0, lfoPhase: Float = 0
    var seed: UInt32 = 2463534242
}

@MainActor
@Observable
private final class StudioLiveSoundscapeEngine {
    var isPlaying = false

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private let sharedState = OSAllocatedUnfairLock(initialState: StudioSoundscapeAudioState())

    func updateLevels(_ newLevels: [Double], baseFrequency: Double) {
        sharedState.withLock { st in
            for i in 0..<min(4, newLevels.count) {
                st.levels[i] = Float(min(1.0, max(0.0, newLevels[i])))
            }
            st.baseFreq = Float(max(80.0, min(440.0, baseFrequency)))
        }
    }

    func togglePlay(levels: [Double], baseFrequency: Double) {
        if isPlaying {
            stop()
            return
        }
        updateLevels(levels, baseFrequency: baseFrequency)
        let eng = AVAudioEngine()
        let sampleRate: Double = 44100.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }

        let lock = sharedState
        let sr = Float(sampleRate)
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard abl.count >= 1 else { return noErr }
            let leftBuf = abl[0].mData?.assumingMemoryBound(to: Float.self)
            let rightBuf = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil

            lock.withLockUnchecked { st in
                let rainGain = st.levels[0] * 0.22
                let padGain = st.levels[1] * 0.14
                let vinylGain = st.levels[2] * 0.24
                let windGain = st.levels[3] * 0.18
                let f1 = st.baseFreq
                let f2 = f1 * 1.25 // Major 3rd
                let f3 = f1 * 1.50 // Perfect 5th
                let twoPiOverSR = (2.0 * Float.pi) / sr

                for frame in 0..<Int(frameCount) {
                    // Fast xorshift32 white noise
                    var x = st.seed
                    x ^= x << 13; x ^= x >> 17; x ^= x << 5
                    st.seed = x
                    let white = (Float(x & 0xFFFF) / 32768.0) - 1.0

                    // 1. Rain / Surf (3-pole pink noise)
                    st.pinkB0 = 0.997 * st.pinkB0 + white * 0.029
                    st.pinkB1 = 0.985 * st.pinkB1 + white * 0.032
                    st.pinkB2 = 0.950 * st.pinkB2 + white * 0.048
                    let rainSample = (st.pinkB0 + st.pinkB1 + st.pinkB2) * rainGain

                    // 2. Warm Harmonic Pad (slow breathing triad)
                    st.phase1 += f1 * twoPiOverSR
                    st.phase2 += f2 * twoPiOverSR
                    st.phase3 += f3 * twoPiOverSR
                    st.lfoPhase += 0.14 * twoPiOverSR
                    if st.phase1 > 6.2831853 { st.phase1 -= 6.2831853 }
                    if st.phase2 > 6.2831853 { st.phase2 -= 6.2831853 }
                    if st.phase3 > 6.2831853 { st.phase3 -= 6.2831853 }
                    if st.lfoPhase > 6.2831853 { st.lfoPhase -= 6.2831853 }
                    let lfo = 0.78 + 0.22 * sin(st.lfoPhase)
                    let padSample = (sin(st.phase1) * 0.50 + sin(st.phase2) * 0.28 + sin(st.phase3) * 0.22) * padGain * lfo

                    // 3. Warm Crackle (sparse micro-pop impulses + subtle hiss)
                    let pop: Float = (x & 0x3FFF) == 1 ? (white * 0.95) : (white * 0.015)
                    let vinylSample = pop * vinylGain

                    // 4. Wind / Air Breeze (modulated soft lowpass)
                    let cutoff: Float = 0.015 + 0.020 * (0.5 + 0.5 * sin(st.lfoPhase * 0.65))
                    st.windLP += cutoff * (white - st.windLP)
                    let windSample = st.windLP * windGain * 1.4

                    let l = max(-0.85, min(0.85, rainSample + padSample + vinylSample + windSample * 0.92))
                    let r = max(-0.85, min(0.85, rainSample * 0.94 + padSample + vinylSample * 0.90 + windSample))
                    leftBuf?[frame] = l
                    rightBuf?[frame] = r
                }
            }
            return noErr
        }

        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: format)
        do {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            try eng.start()
            engine = eng
            sourceNode = node
            isPlaying = true
        } catch {
            engine = nil
            sourceNode = nil
            isPlaying = false
        }
    }

    func stop() {
        engine?.stop()
        engine = nil
        sourceNode = nil
        isPlaying = false
    }
}

struct StudioInteractiveSoundscapeStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioSoundscapeDocument?
    @State private var levels: [Double] = [0.6, 0.45, 0.3, 0.25]
    @State private var sleepMinutes: Int = 0 // 0 = continuous, 15, 30
    @State private var synth = StudioLiveSoundscapeEngine()
    @State private var copiedRecipe = false
    @State private var sleepTask: Task<Void, Never>?

    private var padBaseFreq: Double {
        doc?.layers.first(where: { $0.kind == "pad" })?.baseFrequency ?? 196.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = novaColor(fromHex: doc.accentHex, fallback: accentColor)
                let secondary = novaColor(fromHex: doc.secondaryHex, fallback: .indigo)

                VStack(alignment: .leading, spacing: 12) {
                    // Header Transport Row
                    HStack(spacing: 8) {
                        Button {
                            synth.togglePlay(levels: levels, baseFrequency: padBaseFreq)
                            if synth.isPlaying && sleepMinutes > 0 {
                                scheduleSleepTimer(minutes: sleepMinutes)
                            } else {
                                sleepTask?.cancel()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: synth.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 11, weight: .bold))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(synth.isPlaying ? "Playing" : "Listen")
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .frame(height: 30)
                            .background(
                                LinearGradient(colors: [primary, secondary], startPoint: .leading, endPoint: .trailing),
                                in: Capsule()
                            )
                            .shadow(color: primary.opacity(synth.isPlaying ? 0.45 : 0.20), radius: synth.isPlaying ? 10 : 4)
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        VStack(alignment: .leading, spacing: 1) {
                            Text(doc.title)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(doc.mood)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 4)

                        // Sleep timer pill
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                sleepMinutes = sleepMinutes == 0 ? 15 : (sleepMinutes == 15 ? 30 : 0)
                            }
                            if synth.isPlaying {
                                if sleepMinutes > 0 { scheduleSleepTimer(minutes: sleepMinutes) }
                                else { sleepTask?.cancel() }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "moon.zzz.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(sleepMinutes == 0 ? "∞" : "\(sleepMinutes)m")
                                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                            }
                            .foregroundStyle(sleepMinutes > 0 ? primary : .secondary)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Toggle sleep timer")

                        Button {
                            onCopyText(StudioNovaAppleEngines.generateSoundscapeRecipeText(for: doc, levels: levels))
                            copiedRecipe = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                copiedRecipe = false
                            }
                        } label: {
                            Text(copiedRecipe ? "Copied" : "Mix")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedRecipe ? Color.green : Color.primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // 4 Tactile Liquid Glass Vertical Faders
                    HStack(spacing: 10) {
                        ForEach(Array(doc.layers.prefix(4).enumerated()), id: \.element.id) { idx, layer in
                            let lColor = novaColor(fromHex: layer.colorHex, fallback: primary)
                            let val = idx < levels.count ? levels[idx] : layer.defaultLevel

                            VStack(spacing: 6) {
                                GeometryReader { geo in
                                    let h = max(1, geo.size.height)
                                    let fillH = max(8, h * val)

                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.8)
                                            }

                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .fill(
                                                LinearGradient(
                                                    colors: [lColor.opacity(0.90), lColor.opacity(0.42)],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                )
                                            )
                                            .frame(height: fillH)
                                            .shadow(color: synth.isPlaying ? lColor.opacity(0.45 * val) : .clear, radius: 8)

                                        VStack {
                                            Text("\(Int((val * 100).rounded()))%")
                                                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                                .foregroundStyle(val > 0.72 ? .white : .secondary)
                                                .padding(.top, 7)
                                            Spacer()
                                            Image(systemName: layer.symbol)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(val > 0.25 ? .white : lColor)
                                                .symbolEffect(.pulse, options: .repeating, isActive: synth.isPlaying && val > 0.15 && !reduceMotion)
                                                .padding(.bottom, 8)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .contentShape(Rectangle())
                                    .gesture(
                                        DragGesture(minimumDistance: 0)
                                            .onChanged { drag in
                                                let norm = min(1.0, max(0.0, 1.0 - Double(drag.location.y / h)))
                                                if idx < levels.count {
                                                    levels[idx] = norm
                                                    synth.updateLevels(levels, baseFrequency: padBaseFreq)
                                                }
                                            }
                                    )
                                }
                                .frame(height: isCompact ? 104 : 120)

                                Text(layer.name)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 18) }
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
                guard let data = try? Data(contentsOf: url) else { return nil as StudioSoundscapeDocument? }
                return StudioNovaAppleEngines.parseSoundscape(from: data)
            }.value
            doc = parsed
            if let parsed {
                levels = parsed.layers.map(\.defaultLevel)
                onAccentChanged?(
                    novaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    novaColor(fromHex: parsed.secondaryHex, fallback: .indigo)
                )
            }
        }
        .onDisappear {
            sleepTask?.cancel()
            synth.stop()
        }
    }

    private func scheduleSleepTimer(minutes: Int) {
        sleepTask?.cancel()
        sleepTask = Task {
            try? await Task.sleep(for: .seconds(minutes * 60))
            if !Task.isCancelled {
                synth.stop()
            }
        }
    }
}

// MARK: - 2. Chameleon Liquid Glass App Icon & Brand Kit Stage (.iconkit.json)

private enum StudioIconAppearanceMode: String, CaseIterable, Identifiable {
    case light = "Light"
    case dark = "Dark"
    case tinted = "Tinted"
    case clearGlass = "Glass"

    var id: String { rawValue }
}

struct StudioInteractiveAppIconKitStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeNamespace

    @State private var doc: StudioAppIconKitDocument?
    @State private var iconImage: CGImage?
    @State private var mode: StudioIconAppearanceMode = .clearGlass
    @State private var tilt: CGPoint = CGPoint(x: 0.5, y: 0.5)
    @State private var copiedTag: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = novaColor(fromHex: doc.primaryHex, fallback: accentColor)
                let secondary = novaColor(fromHex: doc.secondaryHex, fallback: .purple)
                let tint = novaColor(fromHex: doc.tintHex, fallback: .cyan)

                // Adaptive Wallpaper Preview Canvas
                ZStack {
                    LinearGradient(
                        colors: mode == .dark
                            ? [Color(red: 0.06, green: 0.07, blue: 0.12), Color(red: 0.12, green: 0.10, blue: 0.22)]
                            : (mode == .tinted
                                ? [tint.opacity(0.28), primary.opacity(0.18)]
                                : [primary.opacity(0.22), secondary.opacity(0.18), Color.white.opacity(0.12)]),
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    VStack(spacing: 10) {
                        // Tactile 3D Squircle App Icon
                        appIconSquircle(doc: doc, primary: primary, secondary: secondary, tint: tint)
                            .rotation3DEffect(
                                .degrees(reduceMotion ? 0 : (Double(tilt.x) - 0.5) * 18),
                                axis: (x: 0, y: 1, z: 0),
                                perspective: 0.65
                            )
                            .rotation3DEffect(
                                .degrees(reduceMotion ? 0 : (Double(tilt.y) - 0.5) * -18),
                                axis: (x: 1, y: 0, z: 0),
                                perspective: 0.65
                            )

                        Text(doc.appName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(mode == .dark ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .glassEffect(.regular, in: Capsule())
                    }
                    .padding(.vertical, 18)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 178 : 204)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            tilt = CGPoint(x: min(max(v.location.x / 280.0, 0.1), 0.9), y: min(max(v.location.y / 200.0, 0.1), 0.9))
                        }
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.72)) {
                                tilt = CGPoint(x: 0.5, y: 0.5)
                            }
                        }
                )

                // Appearance Switcher + Copy Controls
                HStack(spacing: 6) {
                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            ForEach(StudioIconAppearanceMode.allCases) { item in
                                let selected = mode == item
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                        mode = item
                                    }
                                    onAccentChanged?(item == .tinted ? tint : primary, secondary)
                                } label: {
                                    Text(item.rawValue)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(selected ? .white : .secondary)
                                        .padding(.horizontal, 8)
                                        .frame(height: 24)
                                        .background {
                                            if selected {
                                                Capsule()
                                                    .fill(primary)
                                                    .matchedGeometryEffect(id: "novaIconMode", in: modeNamespace)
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
                        onCopyText(doc.swiftUISnippet)
                        flash("swift")
                    } label: {
                        Label(copiedTag == "swift" ? "Copied" : "SwiftUI", systemImage: copiedTag == "swift" ? "checkmark" : "swift")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedTag == "swift" ? Color.green : primary)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())

                    Button {
                        onCopyText(doc.assetCatalogJSON)
                        flash("json")
                    } label: {
                        Text(copiedTag == "json" ? "Copied" : "Asset JSON")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedTag == "json" ? Color.green : Color.primary)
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
        .sensoryFeedback(.selection, trigger: mode)
        #endif
        .task(id: url) {
            let loaded: (StudioAppIconKitDocument?, CGImage?) = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url),
                      let parsed = StudioNovaAppleEngines.parseAppIconKit(from: data) else {
                    return (nil, nil)
                }
                return (parsed, novaDecodeBase64CGImage(parsed.iconPNGBase64))
            }.value
            doc = loaded.0
            iconImage = loaded.1
            if let parsed = loaded.0 {
                onAccentChanged?(
                    novaColor(fromHex: parsed.primaryHex, fallback: accentColor),
                    novaColor(fromHex: parsed.secondaryHex, fallback: .purple)
                )
            }
        }
    }

    @ViewBuilder
    private func appIconSquircle(doc: StudioAppIconKitDocument, primary: Color, secondary: Color, tint: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        ZStack {
            switch mode {
            case .light:
                LinearGradient(colors: [primary, secondary], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .dark:
                LinearGradient(colors: [Color(red: 0.11, green: 0.12, blue: 0.17), Color(red: 0.16, green: 0.18, blue: 0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .tinted:
                LinearGradient(colors: [Color(red: 0.12, green: 0.14, blue: 0.19), tint.opacity(0.32)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case .clearGlass:
                LinearGradient(colors: [primary.opacity(0.35), secondary.opacity(0.25)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }

            if let iconImage {
                Image(decorative: iconImage, scale: displayScale)
                    .resizable()
                    .scaledToFit()
                    .padding(doc.hasVisionCutout ? 12 : 0)
                    .saturation(mode == .tinted ? 0.15 : 1.0)
                    .colorMultiply(mode == .tinted ? tint : .white)
            } else {
                Image(systemName: doc.symbolName)
                    .font(.system(size: 46, weight: .semibold))
                    .foregroundStyle(
                        mode == .dark
                            ? AnyShapeStyle(LinearGradient(colors: [primary, secondary], startPoint: .topLeading, endPoint: .bottomTrailing))
                            : (mode == .tinted ? AnyShapeStyle(tint) : AnyShapeStyle(Color.white))
                    )
                    .shadow(color: .black.opacity(0.22), radius: 8, y: 4)
            }
        }
        .frame(width: 108, height: 108)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: mode == .clearGlass ? 1.4 : 0.9
            )
        }
        .shadow(color: primary.opacity(0.32), radius: 16, y: 8)
    }

    private func flash(_ tag: String) {
        copiedTag = tag
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedTag == tag { copiedTag = nil }
        }
    }
}

// MARK: - 3. Chameleon Interactive Timeline & Milestone Scrubber Stage (.timeline.json)

struct StudioInteractiveTimelineStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var nodeNamespace

    @State private var doc: StudioTimelineDocument?
    @State private var selectedIndex: Int = 0
    @State private var copiedTag: String?

    private func categoryTint(_ cat: String) -> Color {
        switch cat {
        case "release": return .green
        case "decision": return .orange
        case "insight": return .cyan
        default: return accentColor
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc, !doc.events.isEmpty {
                let idx = min(max(0, selectedIndex), doc.events.count - 1)
                let current = doc.events[idx]
                let catColor = categoryTint(current.category)

                VStack(alignment: .leading, spacing: 12) {
                    // Interactive Horizontal Milestone Node Scrubber
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                ForEach(Array(doc.events.enumerated()), id: \.element.id) { i, ev in
                                    let isSelected = i == idx
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                            selectedIndex = i
                                        }
                                        onAccentChanged?(categoryTint(ev.category), .indigo)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(isSelected ? .white : categoryTint(ev.category))
                                                .frame(width: 6, height: 6)
                                            Text(ev.dateLabel)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(isSelected ? .white : .primary)
                                        }
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .background {
                                            if isSelected {
                                                Capsule()
                                                    .fill(catColor)
                                                    .matchedGeometryEffect(id: "novaTimelineNode", in: nodeNamespace)
                                            }
                                        }
                                        .glassEffect(.regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(TactileGlassButtonStyle())
                                }
                            }
                        }
                    }

                    // Active Milestone Detail Glass Card
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(current.dateLabel)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(catColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(catColor.opacity(colorScheme == .dark ? 0.22 : 0.13), in: Capsule())

                            Text(current.category.capitalized)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 4)

                            Text("\(idx + 1) / \(doc.events.count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }

                        Text(current.title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)

                        Text(current.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .id(current.id)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))

                    // Stepper + Export Bar
                    HStack(spacing: 6) {
                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                                        selectedIndex = max(0, idx - 1)
                                    }
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 10, weight: .bold))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == 0)

                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                                        selectedIndex = min(doc.events.count - 1, idx + 1)
                                    }
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(.plain)
                                .disabled(idx >= doc.events.count - 1)
                            }
                            .padding(.horizontal, 4)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(StudioNovaAppleEngines.generateTimelineMarkdown(for: doc))
                            flash("md")
                        } label: {
                            Text(copiedTag == "md" ? "Copied" : "Markdown")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTag == "md" ? Color.green : Color.primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            onCopyText(StudioNovaAppleEngines.generateMermaidGantt(for: doc))
                            flash("gantt")
                        } label: {
                            Text(copiedTag == "gantt" ? "Copied" : "Gantt")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTag == "gantt" ? Color.green : accentColor)
                                .padding(.horizontal, 9)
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
        .sensoryFeedback(.selection, trigger: selectedIndex)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioTimelineDocument? }
                return StudioNovaAppleEngines.parseTimeline(from: data)
            }.value
            doc = parsed
            selectedIndex = 0
            if let parsed {
                onAccentChanged?(novaColor(fromHex: parsed.accentHex, fallback: accentColor), .cyan)
            }
        }
    }

    private func flash(_ tag: String) {
        copiedTag = tag
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedTag == tag { copiedTag = nil }
        }
    }
}

// MARK: - 4. Chameleon Contract & Fine-Print Clause X-Ray Stage (.xray.json)

struct StudioInteractiveClauseXRayStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNamespace

    @State private var doc: StudioClauseXRayDocument?
    @State private var filterSeverity: String = "all"
    @State private var expandedClauseID: Int?
    @State private var copiedTag: String?

    private func severityColor(_ sev: String) -> Color {
        switch sev {
        case "high": return Color(red: 0.94, green: 0.27, blue: 0.34)
        case "medium": return Color(red: 0.95, green: 0.60, blue: 0.12)
        default: return Color(red: 0.10, green: 0.72, blue: 0.48)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let scoreColor: Color = doc.safetyScore >= 75 ? .green : (doc.safetyScore >= 50 ? .orange : .red)
                let filtered = doc.clauses.filter { filterSeverity == "all" || $0.severity == filterSeverity }

                VStack(alignment: .leading, spacing: 10) {
                    // Safety Gauge Ring + Summary Header
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .stroke(Color.primary.opacity(0.10), lineWidth: 5)
                            Circle()
                                .trim(from: 0, to: CGFloat(doc.safetyScore) / 100.0)
                                .stroke(scoreColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(doc.safetyScore)")
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(scoreColor)
                        }
                        .frame(width: 44, height: 44)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.documentTitle)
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

                    // Filter Pills + Redline Copy
                    HStack(spacing: 6) {
                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                ForEach(["all", "high", "medium", "safe"], id: \.self) { sev in
                                    let selected = filterSeverity == sev
                                    let pillTint = sev == "all" ? accentColor : severityColor(sev)
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.80)) {
                                            filterSeverity = sev
                                        }
                                        onAccentChanged?(pillTint, .indigo)
                                    } label: {
                                        Text(sev.capitalized)
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(selected ? .white : .secondary)
                                            .padding(.horizontal, 8)
                                            .frame(height: 22)
                                            .background {
                                                if selected {
                                                    Capsule()
                                                        .fill(pillTint)
                                                        .matchedGeometryEffect(id: "novaXRayFilter", in: filterNamespace)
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
                            onCopyText(StudioNovaAppleEngines.generateRedlineEmail(for: doc))
                            copiedTag = "email"
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedTag == "email" { copiedTag = nil }
                            }
                        } label: {
                            Label(copiedTag == "email" ? "Copied" : "Redline", systemImage: copiedTag == "email" ? "checkmark" : "envelope.badge")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedTag == "email" ? Color.green : accentColor)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }

                    // Clause Cards
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(filtered) { clause in
                                let sColor = severityColor(clause.severity)
                                let isExpanded = expandedClauseID == clause.id

                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                        expandedClauseID = isExpanded ? nil : clause.id
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            Circle()
                                                .fill(sColor)
                                                .frame(width: 7, height: 7)
                                            Text(clause.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Spacer(minLength: 4)
                                            Text(clause.severity.uppercased())
                                                .font(.system(size: 8.5, weight: .bold))
                                                .foregroundStyle(sColor)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(sColor.opacity(0.14), in: Capsule())
                                            Image(systemName: "chevron.down")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(.tertiary)
                                                .rotationEffect(.degrees(isExpanded ? 0 : -90))
                                        }

                                        if isExpanded {
                                            Text(clause.explanation)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)

                                            if !clause.counterProposal.isEmpty {
                                                HStack(alignment: .top, spacing: 6) {
                                                    Image(systemName: "wand.and.stars")
                                                        .font(.caption2)
                                                        .foregroundStyle(sColor)
                                                    Text(clause.counterProposal)
                                                        .font(.caption2.weight(.medium))
                                                        .foregroundStyle(.primary)
                                                        .fixedSize(horizontal: false, vertical: true)
                                                }
                                                .padding(8)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(sColor.opacity(colorScheme == .dark ? 0.12 : 0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                            }
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: isCompact ? 168 : 196)
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: filterSeverity)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioClauseXRayDocument? }
                return StudioNovaAppleEngines.parseClauseXRay(from: data)
            }.value
            doc = parsed
            expandedClauseID = parsed?.clauses.first?.id
            if let parsed {
                let scoreColor: Color = parsed.safetyScore >= 75 ? .green : (parsed.safetyScore >= 50 ? .orange : .red)
                onAccentChanged?(scoreColor, .indigo)
            }
        }
    }
}

// MARK: - 5. Chameleon Kinetic Typography Motion Poster Stage (.kinetic.json)

private enum StudioKineticMotionMode: String, CaseIterable, Identifiable {
    case wave = "Wave"
    case breathe = "Breathe"
    case cascade = "Cascade"
    case pulse = "Pulse"

    var id: String { rawValue }
}

struct StudioInteractiveKineticPosterStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var styleNamespace

    @State private var doc: StudioKineticPosterDocument?
    @State private var motionMode: StudioKineticMotionMode = .wave
    @State private var speedMultiplier: Double = 1.0
    @State private var isAnimating = true
    @State private var copiedSwift = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let primary = novaColor(fromHex: doc.accentHex, fallback: accentColor)
                let secondary = novaColor(fromHex: doc.secondaryHex, fallback: .purple)
                let bg = novaColor(fromHex: doc.backgroundHex, fallback: Color(red: 0.05, green: 0.05, blue: 0.08))

                // Live 60/120fps Kinetic Typography Canvas
                TimelineView(.animation(paused: !isAnimating || reduceMotion)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate * speedMultiplier

                    ZStack {
                        bg
                        // Atmospheric liquid blobs behind typography
                        Circle()
                            .fill(primary.opacity(0.36))
                            .frame(width: 190, height: 190)
                            .blur(radius: 46)
                            .offset(x: cos(t * 0.7) * 52 - 30, y: sin(t * 0.6) * 26 - 16)
                        Circle()
                            .fill(secondary.opacity(0.32))
                            .frame(width: 170, height: 170)
                            .blur(radius: 44)
                            .offset(x: sin(t * 0.8) * 48 + 44, y: cos(t * 0.5) * 28 + 18)

                        VStack(alignment: .center, spacing: 4) {
                            ForEach(Array(doc.lines.enumerated()), id: \.offset) { idx, line in
                                let phase = Double(idx) * 0.85
                                let xOff: CGFloat = motionMode == .wave ? CGFloat(sin(t * 2.2 + phase) * 14) : 0
                                let yOff: CGFloat = motionMode == .cascade ? CGFloat(sin(t * 2.6 + phase) * 8) : 0
                                let scale: CGFloat = {
                                    switch motionMode {
                                    case .breathe: return CGFloat(1.0 + 0.07 * sin(t * 1.8 + phase))
                                    case .pulse: return CGFloat(1.0 + 0.11 * max(0, sin(t * 3.2 - phase)))
                                    default: return 1.0
                                    }
                                }()
                                let tracking: CGFloat = motionMode == .breathe ? CGFloat(2.0 + 2.5 * sin(t * 1.6 + phase)) : 1.0

                                Text(line)
                                    .font(.system(size: isCompact ? 22 : 27, weight: .black, design: .rounded))
                                    .tracking(tracking)
                                    .foregroundStyle(
                                        LinearGradient(
                                            colors: [.white, primary.opacity(0.95), secondary.opacity(0.92)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .scaleEffect(scale)
                                    .offset(x: xOff, y: yOff)
                                    .shadow(color: primary.opacity(0.35), radius: 10, y: 4)
                            }
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: isCompact ? 174 : 204)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(
                                LinearGradient(colors: [.white.opacity(0.40), primary.opacity(0.28)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 1
                            )
                    }
                }

                // Motion Style + Tempo + Copy SwiftUI Controls
                HStack(spacing: 6) {
                    Button {
                        isAnimating.toggle()
                    } label: {
                        Image(systemName: isAnimating ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(primary, in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())

                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            ForEach(StudioKineticMotionMode.allCases) { item in
                                let selected = motionMode == item
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                        motionMode = item
                                    }
                                } label: {
                                    Text(item.rawValue)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(selected ? .white : .secondary)
                                        .padding(.horizontal, 7)
                                        .frame(height: 22)
                                        .background {
                                            if selected {
                                                Capsule()
                                                    .fill(primary)
                                                    .matchedGeometryEffect(id: "novaKineticStyle", in: styleNamespace)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }

                    Button {
                        speedMultiplier = speedMultiplier < 0.9 ? 1.0 : (speedMultiplier < 1.3 ? 1.5 : 0.7)
                    } label: {
                        Text(String(format: "%.1f×", speedMultiplier))
                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())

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
                            .foregroundStyle(copiedSwift ? Color.green : primary)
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
        .sensoryFeedback(.selection, trigger: motionMode)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioKineticPosterDocument? }
                return StudioNovaAppleEngines.parseKineticPoster(from: data)
            }.value
            doc = parsed
            if let parsed {
                speedMultiplier = parsed.tempo
                onAccentChanged?(
                    novaColor(fromHex: parsed.accentHex, fallback: accentColor),
                    novaColor(fromHex: parsed.secondaryHex, fallback: .purple)
                )
            }
        }
    }
}
