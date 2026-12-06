import AVFoundation
import CoreGraphics
import Foundation
import Observation
import os
import SwiftUI
#if canImport(CoreHaptics)
import CoreHaptics
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - 1. Live CoreHaptics + Sub-Pulse Audio Playback Controller (.ahap)

private final class StudioHapticPulseRenderState: Sendable {
    struct State {
        var triggerPhase: Double = 0
        var activeAmplitude: Double = 0
        var activeFrequency: Double = 68
        var decayPerSample: Double = 0.9992
    }
    let lock = OSAllocatedUnfairLock(initialState: State())
}

@MainActor
@Observable
final class StudioLiveHapticsController {
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 1.0
    var activeRippleID = 0
    var activeRippleIntensity: Double = 0
    var activeRippleSharpness: Double = 0.5
    var soundFeedbackEnabled = true
    var hardwareHapticsSupported = false

    @ObservationIgnored private var events: [StudioParsedAHAPEvent] = []
    @ObservationIgnored private var fileURL: URL?
    @ObservationIgnored private var nextEventIndex = 0
    @ObservationIgnored private var playbackTask: Task<Void, Never>?
    @ObservationIgnored private var audioEngine: AVAudioEngine?
    @ObservationIgnored private let pulseState = StudioHapticPulseRenderState()
    #if canImport(CoreHaptics)
    @ObservationIgnored private var hapticEngine: CHHapticEngine?
    #endif

    func load(pattern: StudioParsedAHAPPattern, url: URL) {
        stop()
        events = pattern.events
        fileURL = url
        duration = max(0.5, pattern.durationSeconds)
        currentTime = 0
        nextEventIndex = 0
        #if canImport(CoreHaptics)
        hardwareHapticsSupported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
        #else
        hardwareHapticsSupported = false
        #endif
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        guard !events.isEmpty else { return }
        if currentTime >= duration - 0.04 {
            currentTime = 0
            nextEventIndex = 0
        } else {
            nextEventIndex = events.firstIndex(where: { $0.time >= currentTime }) ?? events.count
        }
        isPlaying = true
        if soundFeedbackEnabled && !hardwareHapticsSupported {
            startSubPulseAudioEngineIfNeeded()
        }
        #if canImport(CoreHaptics)
        if hardwareHapticsSupported, let url = fileURL, currentTime < 0.05 {
            startHardwareAHAP(url: url)
        }
        #endif

        let startOffset = currentTime
        let wallStart = ContinuousClock.now
        playbackTask?.cancel()
        playbackTask = Task { @MainActor [weak self] in
            while let self, self.isPlaying, !Task.isCancelled {
                let elapsed = wallStart.duration(to: ContinuousClock.now)
                let secs = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
                let nowT = startOffset + secs
                if nowT >= self.duration {
                    self.currentTime = self.duration
                    self.pause()
                    self.currentTime = 0
                    self.nextEventIndex = 0
                    break
                }
                self.currentTime = nowT
                while self.nextEventIndex < self.events.count && self.events[self.nextEventIndex].time <= nowT {
                    let ev = self.events[self.nextEventIndex]
                    self.nextEventIndex += 1
                    self.emitVisualAndAudioPulse(intensity: ev.intensity, sharpness: ev.sharpness, isContinuous: ev.kind == .continuous)
                }
                try? await Task.sleep(for: .milliseconds(22))
            }
        }
    }

    func pause() {
        isPlaying = false
        playbackTask?.cancel()
        playbackTask = nil
        #if canImport(CoreHaptics)
        hapticEngine?.stop(completionHandler: nil)
        #endif
    }

    func stop() {
        pause()
        audioEngine?.stop()
        audioEngine = nil
    }

    func scrub(toFraction fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        let target = clamped * duration
        let prevTime = currentTime
        currentTime = target
        nextEventIndex = events.firstIndex(where: { $0.time >= target }) ?? events.count
        let lo = min(prevTime, target)
        let hi = max(prevTime, target)
        if hi - lo < 0.25, let crossed = events.first(where: { $0.time >= lo && $0.time <= hi }) {
            if soundFeedbackEnabled && !hardwareHapticsSupported {
                startSubPulseAudioEngineIfNeeded()
            }
            emitVisualAndAudioPulse(intensity: crossed.intensity, sharpness: crossed.sharpness, isContinuous: crossed.kind == .continuous)
            fireSingleHardwareTap(intensity: crossed.intensity, sharpness: crossed.sharpness)
        }
    }

    private func emitVisualAndAudioPulse(intensity: Double, sharpness: Double, isContinuous: Bool) {
        activeRippleIntensity = intensity
        activeRippleSharpness = sharpness
        activeRippleID &+= 1
        if soundFeedbackEnabled && !hardwareHapticsSupported {
            let freq = isContinuous ? (48.0 + sharpness * 42.0) : (62.0 + sharpness * 155.0)
            let decay = isContinuous ? 0.99965 : 0.9986
            pulseState.lock.withLock { s in
                s.activeAmplitude = max(s.activeAmplitude * 0.4, min(0.32, intensity * 0.28))
                s.activeFrequency = freq
                s.decayPerSample = decay
            }
        }
    }

    private func startSubPulseAudioEngineIfNeeded() {
        guard audioEngine == nil else {
            if audioEngine?.isRunning == false { try? audioEngine?.start() }
            return
        }
        let engine = AVAudioEngine()
        let sr = 44_100.0
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1) else { return }
        let state = pulseState
        let src = AVAudioSourceNode(format: fmt) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let buf = abl.first, let rawPtr = buf.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            nonisolated(unsafe) let ptr = rawPtr
            state.lock.withLock { s in
                for i in 0..<Int(frameCount) {
                    if s.activeAmplitude < 0.0005 {
                        ptr[i] = 0
                        s.activeAmplitude = 0
                    } else {
                        let sample = sin(s.triggerPhase) * s.activeAmplitude
                        ptr[i] = Float(sample)
                        s.triggerPhase += 2.0 * .pi * s.activeFrequency / sr
                        if s.triggerPhase > 2.0 * .pi { s.triggerPhase -= 2.0 * .pi }
                        s.activeAmplitude *= s.decayPerSample
                    }
                }
            }
            return noErr
        }
        engine.attach(src)
        engine.connect(src, to: engine.mainMixerNode, format: fmt)
        try? engine.start()
        audioEngine = engine
    }

    #if canImport(CoreHaptics)
    private func startHardwareAHAP(url: URL) {
        do {
            if hapticEngine == nil {
                hapticEngine = try CHHapticEngine()
            }
            try hapticEngine?.start()
            try hapticEngine?.playPattern(from: url)
        } catch {
            // Gracefully fall back to visual ripple + optional sub-pulse audio
        }
    }

    private func fireSingleHardwareTap(intensity: Double, sharpness: Double) {
        guard hardwareHapticsSupported else { return }
        do {
            if hapticEngine == nil { hapticEngine = try CHHapticEngine() }
            try hapticEngine?.start()
            let ev = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(intensity)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(sharpness))
                ],
                relativeTime: 0
            )
            let pat = try CHHapticPattern(events: [ev], parameters: [])
            let player = try hapticEngine?.makePlayer(with: pat)
            try player?.start(atTime: 0)
        } catch {}
    }
    #else
    private func fireSingleHardwareTap(intensity: Double, sharpness: Double) {}
    #endif
}

// MARK: - 1B. Chameleon Liquid Glass CoreHaptics Stage (.ahap)

struct StudioInteractiveHapticsAHAPStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color, Color) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var parsed: StudioParsedAHAPPattern?
    @State private var controller = StudioLiveHapticsController()
    @State private var rippleScale: CGFloat = 0.65
    @State private var rippleOpacity: Double = 0
    @State private var copiedJSON = false

    private var crispColor: Color { Color(red: 0.14, green: 0.82, blue: 0.98) }
    private var rumbleColor: Color { Color(red: 0.96, green: 0.34, blue: 0.58) }

    var body: some View {
        VStack(spacing: 10) {
            if let pat = parsed {
                // Header: ultra-clean title + minimal stats + sound/copy pills
                HStack(spacing: 8) {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)

                    Text("\(pat.transientCount) hits · \(pat.continuousCount) swells")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            if !controller.hardwareHapticsSupported {
                                Button {
                                    controller.soundFeedbackEnabled.toggle()
                                } label: {
                                    Image(systemName: controller.soundFeedbackEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(controller.soundFeedbackEnabled ? accentColor : .secondary)
                                        .contentTransition(.symbolEffect(.replace))
                                        .frame(width: 26, height: 26)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(String(localized: "Toggle tactile sub-pulse audio preview"))
                            }

                            Button {
                                onCopyText(pat.rawJSON)
                                copiedJSON = true
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.5))
                                    copiedJSON = false
                                }
                            } label: {
                                Image(systemName: copiedJSON ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(copiedJSON ? Color.green : .secondary)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 26, height: 26)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help(String(localized: "Copy .ahap JSON"))
                        }
                    }
                }

                // Luminous tactile timeline canvas + concentric pulse orb
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    let h = max(1, geo.size.height)
                    let progress = controller.duration > 0 ? min(max(controller.currentTime / controller.duration, 0), 1) : 0
                    let playX = w * progress

                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.primary.opacity(0.045))

                        // Concentric expanding ripple orb centered on active pulse
                        if !reduceMotion && rippleOpacity > 0.01 {
                            Circle()
                                .strokeBorder(
                                    controller.activeRippleSharpness >= 0.5 ? crispColor : rumbleColor,
                                    lineWidth: 2.0
                                )
                                .frame(width: 44 + controller.activeRippleIntensity * 42, height: 44 + controller.activeRippleIntensity * 42)
                                .scaleEffect(rippleScale)
                                .opacity(rippleOpacity)
                                .position(x: min(max(playX, 24), w - 24), y: h * 0.5)
                                .blur(radius: 0.6)
                        }

                        Canvas { ctx, size in
                            let midY = size.height * 0.54
                            let dur = max(0.5, pat.durationSeconds)
                            // Center hairline
                            var baseline = Path()
                            baseline.move(to: CGPoint(x: 0, y: midY))
                            baseline.addLine(to: CGPoint(x: size.width, y: midY))
                            ctx.stroke(baseline, with: .color(.primary.opacity(0.10)), lineWidth: 0.75)

                            // Continuous bass swells (velvety ribbons)
                            for ev in pat.events where ev.kind == .continuous {
                                let x0 = CGFloat(ev.time / dur) * size.width
                                let xw = max(4, CGFloat(ev.duration / dur) * size.width)
                                let amp = CGFloat(ev.intensity) * (size.height * 0.34)
                                let rect = CGRect(x: x0, y: midY - amp * 0.5, width: xw, height: amp)
                                let isPast = ev.time <= controller.currentTime
                                ctx.fill(
                                    Path(roundedRect: rect, cornerRadius: amp * 0.5),
                                    with: .color(rumbleColor.opacity(isPast ? 0.55 : 0.24))
                                )
                            }

                            // Transient onset spikes (crisp vertical prism bars + glowing diamond head)
                            for ev in pat.events where ev.kind == .transient {
                                let x = CGFloat(ev.time / dur) * size.width
                                let amp = max(8, CGFloat(ev.intensity) * (size.height * 0.42))
                                let isPast = ev.time <= controller.currentTime
                                let c = ev.sharpness >= 0.48 ? crispColor : rumbleColor
                                var stem = Path()
                                stem.move(to: CGPoint(x: x, y: midY - amp))
                                stem.addLine(to: CGPoint(x: x, y: midY + amp * 0.65))
                                ctx.stroke(stem, with: .color(c.opacity(isPast ? 0.92 : 0.45)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))

                                let dotR: CGFloat = isPast ? 2.6 : 1.9
                                let dotRect = CGRect(x: x - dotR, y: midY - amp - dotR, width: dotR * 2, height: dotR * 2)
                                ctx.fill(Path(ellipseIn: dotRect), with: .color(c.opacity(isPast ? 1.0 : 0.58)))
                            }
                        }

                        // Glowing playhead hairline
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.92 : 0.72))
                            .frame(width: 2, height: h - 14)
                            .shadow(color: accentColor.opacity(0.65), radius: 5)
                            .position(x: min(max(playX, 3), w - 3), y: h * 0.5)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                controller.scrub(toFraction: Double(value.location.x / w))
                            }
                    )
                }
                .frame(height: isCompact ? 116 : 132)

                // Minimal playback capsule bar
                HStack(spacing: 10) {
                    Button {
                        controller.togglePlayPause()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(controller.hardwareHapticsSupported ? String(localized: "Feel") : String(localized: "Preview"))
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())

                    Text("\(formatSec(controller.currentTime)) / \(formatSec(controller.duration))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Circle().fill(crispColor).frame(width: 6, height: 6)
                            Text(String(localized: "Crisp"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                        HStack(spacing: 4) {
                            Circle().fill(rumbleColor).frame(width: 6, height: 6)
                            Text(String(localized: "Bass"))
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 96)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: controller.isPlaying, accentTint: accentColor)
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedAHAPPattern.parse(url: url)
            }.value
            parsed = loaded
            if let loaded {
                controller.load(pattern: loaded, url: url)
                let primary = loaded.averageSharpness >= 0.48 ? crispColor : rumbleColor
                let secondary = loaded.averageSharpness >= 0.48 ? rumbleColor : crispColor
                onAccentChanged?(primary, secondary)
            }
        }
        .onChange(of: controller.activeRippleID) { _, _ in
            guard !reduceMotion else { return }
            rippleScale = 0.45
            rippleOpacity = 0.72
            withAnimation(.easeOut(duration: 0.34)) {
                rippleScale = 1.65
                rippleOpacity = 0
            }
            if controller.activeRippleSharpness >= 0.56 {
                onAccentChanged?(crispColor, Color.indigo)
            } else if controller.activeRippleSharpness <= 0.34 {
                onAccentChanged?(rumbleColor, Color.orange)
            }
        }
        .onDisappear {
            controller.stop()
        }
        #if os(iOS)
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.65), trigger: controller.activeRippleID)
        #endif
    }

    private func formatSec(_ s: Double) -> String {
        let m = Int(max(0, s)) / 60
        let sec = Int(max(0, s)) % 60
        return String(format: "%d:%02d", m, sec)
    }
}

// MARK: - 2. Chameleon Liquid Glass Dynamic Light/Dark Wallpaper Stage (.heic / .heics)

struct StudioInteractiveDynamicWallpaperStage: View {
    let info: StudioParsedDynamicHEICInfo
    let isCompact: Bool
    let accentColor: Color
    let onPreview: () -> Void
    var onAccentChanged: ((Color, Color) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeNS
    @State private var nightMix: Double = 0.0 // 0 = Day (Light), 1 = Night (Dark)
    @State private var isSplitCurtain = false
    @State private var splitPosition: CGFloat = 0.5
    @State private var isHovered = false

    private var dayAccent: Color { Color(red: 0.96, green: 0.62, blue: 0.18) }
    private var daySecondary: Color { Color(red: 0.20, green: 0.68, blue: 0.96) }
    private var nightAccent: Color { Color(red: 0.42, green: 0.46, blue: 0.98) }
    private var nightSecondary: Color { Color(red: 0.14, green: 0.76, blue: 0.88) }

    var body: some View {
        VStack(spacing: 10) {
            // Minimal visual canvas
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = max(1, geo.size.height)

                ZStack {
                    platformImage(info.lightImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: w, height: h)
                        .clipped()

                    if isSplitCurtain {
                        platformImage(info.darkImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                            .clipped()
                            .mask(alignment: .trailing) {
                                Rectangle().frame(width: max(0, w * (1 - splitPosition)))
                            }

                        // Tactile Liquid Glass curtain handle
                        let lineX = w * splitPosition
                        Rectangle()
                            .fill(Color.white.opacity(0.86))
                            .frame(width: 1.5, height: h)
                            .shadow(color: .black.opacity(0.35), radius: 4)
                            .position(x: lineX, y: h * 0.5)

                        HStack(spacing: 3) {
                            Image(systemName: "sun.max.fill")
                            Image(systemName: "moon.stars.fill")
                        }
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .glassEffect(.regular.interactive(), in: Capsule())
                        .position(x: min(max(lineX, 34), w - 34), y: h * 0.5)
                    } else {
                        platformImage(info.darkImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: w, height: h)
                            .clipped()
                            .opacity(nightMix)
                    }

                    // Floating top-left badge + top-right Quick Look pill
                    VStack {
                        HStack {
                            HStack(spacing: 5) {
                                Image(systemName: isSplitCurtain ? "rectangle.split.2x1" : (nightMix >= 0.5 ? "moon.stars.fill" : "sun.max.fill"))
                                    .font(.system(size: 10, weight: .bold))
                                    .contentTransition(.symbolEffect(.replace))
                                Text(isSplitCurtain
                                     ? String(localized: "Light / Dark")
                                     : (nightMix >= 0.5 ? String(localized: "Dark") : String(localized: "Light")))
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(.black.opacity(0.32), in: Capsule())
                            .glassEffect(.regular, in: Capsule())

                            Spacer()

                            HStack(spacing: 4) {
                                modePill(title: String(localized: "Blend"), active: !isSplitCurtain) {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                        isSplitCurtain = false
                                    }
                                }
                                modePill(title: String(localized: "Split"), active: isSplitCurtain) {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                        isSplitCurtain = true
                                    }
                                }
                            }
                            .padding(2)
                            .glassEffect(.regular, in: Capsule())

                            Button(action: onPreview) {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(.black.opacity(0.28), in: Circle())
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                        .padding(10)
                        Spacer()
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.20 : 0.45), lineWidth: 0.9)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let frac = min(max(val.location.x / w, 0.02), 0.98)
                            if isSplitCurtain {
                                splitPosition = frac
                                updateChameleonForMix(Double(1.0 - frac))
                            } else {
                                nightMix = Double(frac)
                                updateChameleonForMix(nightMix)
                            }
                        }
                )
            }
            .frame(height: isCompact ? 210 : 258)

            // Tactile Sun-to-Moon scrubber bar
            if !isSplitCurtain {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
                            nightMix = 0
                        }
                        updateChameleonForMix(0)
                    } label: {
                        Image(systemName: "sun.max.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(nightMix < 0.5 ? dayAccent : .secondary)
                    }
                    .buttonStyle(.plain)

                    Slider(value: $nightMix, in: 0...1)
                        .tint(nightMix >= 0.5 ? nightAccent : dayAccent)
                        .onChange(of: nightMix) { _, val in
                            updateChameleonForMix(val)
                        }

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84)) {
                            nightMix = 1
                        }
                        updateChameleonForMix(1)
                    } label: {
                        Image(systemName: "moon.stars.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(nightMix >= 0.5 ? nightAccent : .secondary)
                    }
                    .buttonStyle(.plain)

                    Text("\(info.pixelWidth)×\(info.pixelHeight)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: Capsule())
            }
        }
        .onAppear {
            nightMix = colorScheme == .dark ? 0.82 : 0.12
            updateChameleonForMix(nightMix)
        }
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
    }

    private func modePill(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(active ? Color.primary : Color.white.opacity(0.85))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background {
                    if active {
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .matchedGeometryEffect(id: "dynWallMode", in: modeNS)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    private func updateChameleonForMix(_ mix: Double) {
        if mix >= 0.5 {
            onAccentChanged?(nightAccent, nightSecondary)
        } else {
            onAccentChanged?(dayAccent, daySecondary)
        }
    }

    private func platformImage(_ cg: CGImage) -> Image {
        #if os(macOS)
        Image(nsImage: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
        #else
        Image(uiImage: UIImage(cgImage: cg))
        #endif
    }
}

// MARK: - 3. Chameleon Liquid Glass SQLite Database Stage (.sqlite / .sqlite3 / .db)

struct StudioInteractiveSQLiteStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color, Color) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tableTabNS
    @State private var database: StudioParsedSQLiteDatabase?
    @State private var selectedTableIdx = 0
    @State private var showSchema = false
    @State private var filterText = ""
    @State private var copiedCSV = false

    private let tablePalette: [(Color, Color)] = [
        (Color(red: 0.14, green: 0.64, blue: 0.96), Color(red: 0.36, green: 0.44, blue: 0.96)),
        (Color(red: 0.12, green: 0.72, blue: 0.58), Color(red: 0.14, green: 0.58, blue: 0.88)),
        (Color(red: 0.56, green: 0.36, blue: 0.96), Color(red: 0.90, green: 0.32, blue: 0.62)),
        (Color(red: 0.94, green: 0.52, blue: 0.18), Color(red: 0.88, green: 0.30, blue: 0.42))
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let db = database, !db.tables.isEmpty {
                let table = db.tables[min(selectedTableIdx, db.tables.count - 1)]

                // Header controls
                HStack(spacing: 8) {
                    Image(systemName: "cylinder.split.1x2.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                    Text("\(db.tables.count) tables · \(db.totalRowCount) rows")
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 4)

                    HStack(spacing: 2) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.84)) {
                                showSchema = false
                            }
                        } label: {
                            Text(String(localized: "Rows"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(!showSchema ? Color.white : Color.secondary)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(!showSchema ? accentColor : .clear, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.84)) {
                                showSchema = true
                            }
                        } label: {
                            Text(String(localized: "Schema"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(showSchema ? Color.white : Color.secondary)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(showSchema ? accentColor : .clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(2)
                    .glassEffect(.regular, in: Capsule())

                    Button {
                        onCopyText(buildCSV(for: table))
                        copiedCSV = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedCSV = false
                        }
                    } label: {
                        Image(systemName: copiedCSV ? "checkmark" : "tablecells")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(copiedCSV ? Color.green : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Copy active table as CSV"))
                }

                // Sliding Liquid Glass table pills
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(db.tables.enumerated()), id: \.element.id) { idx, tb in
                            let isSelected = idx == selectedTableIdx
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                    selectedTableIdx = idx
                                }
                                let pair = tablePalette[idx % tablePalette.count]
                                onAccentChanged?(pair.0, pair.1)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tb.name)
                                        .font(.caption2.weight(.semibold))
                                    Text("\(tb.rowCount)")
                                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                                        .foregroundStyle(isSelected ? Color.white.opacity(0.88) : Color.secondary)
                                }
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background {
                                    if isSelected {
                                        Capsule()
                                            .fill(accentColor)
                                            .matchedGeometryEffect(id: "sqliteTbl", in: tableTabNS)
                                    } else {
                                        Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if showSchema {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(table.columns) { col in
                                HStack(spacing: 8) {
                                    Image(systemName: col.isPrimaryKey ? "key.fill" : "circle.fill")
                                        .font(.system(size: col.isPrimaryKey ? 9 : 4))
                                        .foregroundStyle(col.isPrimaryKey ? accentColor : .secondary.opacity(0.6))
                                        .frame(width: 12)
                                    Text(col.name)
                                        .font(.caption2.monospaced().weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if col.isNotNull {
                                        Text("NOT NULL")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.07), in: Capsule())
                                    }
                                    Text(col.typeName)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                            }
                            if !table.foreignKeys.isEmpty {
                                Divider().opacity(0.4).padding(.vertical, 2)
                                ForEach(Array(table.foreignKeys.enumerated()), id: \.offset) { _, fk in
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.triangle.branch")
                                            .font(.system(size: 9))
                                            .foregroundStyle(accentColor)
                                        Text("\(table.name).\(fk.fromColumn) → \(fk.targetTable).\(fk.targetColumn)")
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(maxHeight: isCompact ? 155 : 185)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    // Compact inline search pill
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        TextField(String(localized: "Filter rows…"), text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.caption2)
                        if !filterText.isEmpty {
                            Button { filterText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: Capsule())

                    let filteredRows: [[String]] = {
                        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        guard !q.isEmpty else { return Array(table.sampleRows.prefix(24)) }
                        return table.sampleRows.filter { row in
                            row.contains { $0.lowercased().contains(q) }
                        }.prefix(24).map { $0 }
                    }()

                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 8) {
                                ForEach(table.columns) { col in
                                    Text(col.name)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .frame(width: 96, alignment: .leading)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10))

                            ForEach(Array(filteredRows.enumerated()), id: \.offset) { rIdx, row in
                                HStack(spacing: 8) {
                                    ForEach(Array(table.columns.enumerated()), id: \.offset) { cIdx, _ in
                                        Text(cIdx < row.count ? row[cIdx] : "")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle((cIdx < row.count && row[cIdx] == "NULL") ? .tertiary : .secondary)
                                            .lineLimit(1)
                                            .frame(width: 96, alignment: .leading)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.025))
                            }
                        }
                    }
                    .frame(maxHeight: isCompact ? 150 : 176)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.07), lineWidth: 0.75)
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 90)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedSQLiteDatabase.inspect(url: url, maxSampleRows: 60, maxTables: 24)
            }.value
            database = loaded
            selectedTableIdx = 0
            if loaded != nil {
                onAccentChanged?(tablePalette[0].0, tablePalette[0].1)
            }
        }
    }

    private func buildCSV(for table: StudioParsedSQLiteTable) -> String {
        func esc(_ s: String) -> String {
            (s.contains(",") || s.contains("\"") || s.contains("\n")) ? "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" : s
        }
        var lines = [table.columns.map { esc($0.name) }.joined(separator: ",")]
        for r in table.sampleRows {
            lines.append(r.map(esc).joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 4. Chameleon Liquid Glass Synced Lyrics Stage (.lrc)

struct StudioInteractiveLyricSheetStage: View {
    let url: URL
    let companionAudioURL: URL?
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color, Color) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var parsed: StudioParsedLRCFile?
    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var copiedAll = false
    @State private var timerTask: Task<Void, Never>?
    @State private var audioPlayer: AVAudioPlayer?

    private var activeIndex: Int {
        guard let lines = parsed?.lines, !lines.isEmpty else { return 0 }
        var idx = 0
        for (i, l) in lines.enumerated() {
            if currentTime >= l.startTime { idx = i } else { break }
        }
        return idx
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let lrc = parsed {
                HStack(spacing: 8) {
                    Image(systemName: "music.note.list")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                    Text(lrc.title ?? url.deletingPathExtension().lastPathComponent)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text("· \(lrc.lines.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button {
                        togglePlay()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accentColor)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(isPlaying ? String(localized: "Pause") : String(localized: "Play synced lyrics"))

                    Button {
                        onCopyText(lrc.lines.map(\.text).joined(separator: "\n"))
                        copiedAll = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            copiedAll = false
                        }
                    } label: {
                        Image(systemName: copiedAll ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(copiedAll ? Color.green : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 26, height: 26)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Copy plain lyrics"))
                }

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(lrc.lines.enumerated()), id: \.element.id) { idx, line in
                                lyricRowView(line: line, isActive: idx == activeIndex, distance: abs(idx - activeIndex))
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 8)
                    }
                    .frame(height: isCompact ? 156 : 186)
                    .onChange(of: activeIndex) { _, newIdx in
                        guard newIdx < lrc.lines.count else { return }
                        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86)) {
                            proxy.scrollTo(lrc.lines[newIdx].id, anchor: .center)
                        }
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 88)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isPlaying, accentTint: accentColor)
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedLRCFile.parse(url: url)
            }.value
            parsed = loaded
            if let audioURL = companionAudioURL {
                SecurityScopedResourceAccess.withAccess(to: audioURL) {
                    audioPlayer = try? AVAudioPlayer(contentsOf: audioURL)
                    audioPlayer?.prepareToPlay()
                }
            }
            onAccentChanged?(Color(red: 0.92, green: 0.28, blue: 0.56), Color(red: 0.44, green: 0.36, blue: 0.96))
        }
        .onDisappear {
            stopPlayback()
        }
    }

    private func lyricRowView(line: StudioParsedLRCLine, isActive: Bool, distance: Int) -> some View {
        let timeColor: Color = isActive ? accentColor : Color.secondary.opacity(0.45)
        let textColor: Color = isActive ? Color.primary : Color.secondary.opacity(distance == 1 ? 0.62 : 0.34)
        let blurRadius: CGFloat = (!isPlaying || isActive || distance <= 1 || reduceMotion) ? 0 : 0.7
        let rowFont: Font = isActive ? .subheadline.weight(.bold) : .footnote.weight(.medium)
        return Button {
            seek(to: line.startTime)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(formatShortTime(line.startTime))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(timeColor)
                    .frame(width: 34, alignment: .leading)
                Text(line.text)
                    .font(rowFont)
                    .foregroundStyle(textColor)
                    .multilineTextAlignment(.leading)
                    .blur(radius: blurRadius)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .scaleEffect(isActive ? 1.01 : 0.99, anchor: .leading)
        }
        .buttonStyle(.plain)
        .id(line.id)
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: activeIndex)
    }

    private func togglePlay() {
        if isPlaying {
            stopPlayback()
        } else {
            guard let lrc = parsed else { return }
            if currentTime >= lrc.totalDuration - 0.1 { currentTime = 0 }
            isPlaying = true
            audioPlayer?.currentTime = currentTime
            audioPlayer?.play()
            let baseTime = currentTime
            let startClock = ContinuousClock.now
            timerTask?.cancel()
            timerTask = Task { @MainActor in
                while isPlaying && !Task.isCancelled {
                    if let p = audioPlayer, p.isPlaying {
                        currentTime = p.currentTime
                    } else {
                        let d = startClock.duration(to: ContinuousClock.now)
                        currentTime = baseTime + Double(d.components.seconds) + Double(d.components.attoseconds) * 1e-18
                    }
                    if currentTime >= lrc.totalDuration {
                        stopPlayback()
                        currentTime = 0
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
        }
    }

    private func seek(to time: Double) {
        currentTime = time
        audioPlayer?.currentTime = time
        if isPlaying {
            stopPlayback()
            togglePlay()
        }
    }

    private func stopPlayback() {
        isPlaying = false
        timerTask?.cancel()
        timerTask = nil
        audioPlayer?.pause()
    }

    private func formatShortTime(_ sec: Double) -> String {
        let m = Int(max(0, sec)) / 60
        let s = Int(max(0, sec)) % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - 5. Chameleon Liquid Glass Interactive Color Swatch Palette Stage (.ase / .gpl)

struct StudioInteractiveColorPaletteStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color, Color) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var palette: StudioParsedColorPalette?
    @State private var selectedIndex = 0
    @State private var copyFormat = 0 // 0: HEX, 1: RGB, 2: SwiftUI
    @State private var copiedFlag = false

    private var formatLabels: [String] { ["HEX", "RGB", "SwiftUI"] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let pal = palette, !pal.swatches.isEmpty {
                let active = pal.swatches[min(selectedIndex, pal.swatches.count - 1)]
                let activeColor = Color(red: active.r, green: active.g, blue: active.b)

                // Expanding spring Liquid Glass swatch strip
                HStack(spacing: 5) {
                    ForEach(Array(pal.swatches.prefix(12).enumerated()), id: \.element.id) { idx, sw in
                        let isSel = idx == selectedIndex
                        let c = Color(red: sw.r, green: sw.g, blue: sw.b)
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.76)) {
                                selectedIndex = idx
                            }
                            let nextSw = pal.swatches[(idx + 1) % pal.swatches.count]
                            onAccentChanged?(c, Color(red: nextSw.r, green: nextSw.g, blue: nextSw.b))
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(c)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(
                                                LinearGradient(
                                                    colors: [.white.opacity(isSel ? 0.72 : 0.28), .clear, .black.opacity(0.18)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                ),
                                                lineWidth: isSel ? 1.5 : 0.75
                                            )
                                    }
                                    .shadow(color: isSel ? c.opacity(0.45) : .clear, radius: 10, y: 4)

                                if isSel {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(sw.name)
                                            .font(.caption2.weight(.bold))
                                            .lineLimit(1)
                                        Text(sw.hex)
                                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                            .opacity(0.86)
                                    }
                                    .foregroundStyle(sw.relativeLuminance > 0.62 ? Color.black.opacity(0.84) : Color.white)
                                    .padding(.horizontal, 9)
                                    .padding(.bottom, 8)
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                                }
                            }
                            .frame(maxWidth: isSel ? .infinity : (isCompact ? 30 : 42))
                            .frame(height: isCompact ? 104 : 122)
                            .layoutPriority(isSel ? 2 : 0)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("\(sw.name) \(sw.hex)"))
                    }
                }

                // Minimal inspector & one-tap copy capsule bar
                HStack(spacing: 8) {
                    Circle()
                        .fill(activeColor)
                        .frame(width: 14, height: 14)
                        .overlay { Circle().strokeBorder(.white.opacity(0.55), lineWidth: 0.75) }

                    Text(formattedValue(for: active))
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.85)) {
                            copyFormat = (copyFormat + 1) % formatLabels.count
                        }
                    } label: {
                        Text(formatLabels[copyFormat])
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())

                    Button {
                        onCopyText(formattedValue(for: active))
                        copiedFlag = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.4))
                            copiedFlag = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedFlag ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(copiedFlag ? String(localized: "Copied") : String(localized: "Copy"))
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(copiedFlag ? Color.green : .primary)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 90)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: false, accentTint: accentColor)
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedColorPalette.parse(url: url)
            }.value
            palette = loaded
            selectedIndex = 0
            if let first = loaded?.swatches.first {
                let second = (loaded?.swatches.count ?? 0) > 1 ? loaded!.swatches[1] : first
                onAccentChanged?(
                    Color(red: first.r, green: first.g, blue: first.b),
                    Color(red: second.r, green: second.g, blue: second.b)
                )
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedIndex)
        #endif
    }

    private func formattedValue(for sw: StudioParsedColorSwatch) -> String {
        switch copyFormat {
        case 1: return sw.rgbString
        case 2: return sw.swiftUIString
        default: return sw.hex
        }
    }
}
