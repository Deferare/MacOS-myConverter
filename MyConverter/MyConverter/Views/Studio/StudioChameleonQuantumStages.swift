import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import Observation
import os
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - 1. Live On-Device Polyphonic MIDI Synth Controller (AVAudioEngine + AVAudioSourceNode)

enum StudioMIDITimbre: Int, CaseIterable, Sendable {
    case piano = 0
    case electric = 1
    case synth = 2

    var title: String {
        switch self {
        case .piano: String(localized: "Piano")
        case .electric: String(localized: "Electric")
        case .synth: String(localized: "Synth")
        }
    }

    var symbolName: String {
        switch self {
        case .piano: "pianokeys"
        case .electric: "sparkles"
        case .synth: "waveform.path"
        }
    }
}

private final class StudioMIDISynthRenderState: Sendable {
    struct MutableState {
        var isPlaying: Bool = false
        var playheadSeconds: Double = 0
        var speedRate: Double = 1.0
        var timbreRaw: Int = 0
        var sampleCounter: UInt64 = 0
    }

    let notes: [StudioParsedMIDINote]
    let durationSeconds: Double
    let lock = OSAllocatedUnfairLock(initialState: MutableState())

    init(notes: [StudioParsedMIDINote], durationSeconds: Double) {
        self.notes = notes
        self.durationSeconds = max(0.5, durationSeconds)
    }
}

@MainActor
@Observable
final class StudioLiveMIDISynthController {
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 1.0
    var playbackRate: Double = 1.0
    var timbre: StudioMIDITimbre = .piano

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var renderState: StudioMIDISynthRenderState?
    @ObservationIgnored private var uiTimer: Task<Void, Never>?

    func load(parsed: StudioParsedMIDIFile) {
        stop()
        duration = max(0.5, parsed.durationSeconds)
        currentTime = 0
        renderState = StudioMIDISynthRenderState(notes: parsed.notes, durationSeconds: duration)
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func seek(toFraction fraction: Double) {
        let clamped = min(max(fraction, 0), 1)
        let target = clamped * duration
        currentTime = target
        renderState?.lock.withLock { $0.playheadSeconds = target }
    }

    func setTimbre(_ newTimbre: StudioMIDITimbre) {
        timbre = newTimbre
        renderState?.lock.withLock { $0.timbreRaw = newTimbre.rawValue }
    }

    func cycleRate() {
        if playbackRate < 0.9 { playbackRate = 1.0 }
        else if playbackRate < 1.15 { playbackRate = 1.25 }
        else { playbackRate = 0.75 }
        let rate = playbackRate
        renderState?.lock.withLock { $0.speedRate = rate }
    }

    var rateLabel: String {
        if abs(playbackRate - 0.75) < 0.05 { return "0.75×" }
        if abs(playbackRate - 1.25) < 0.05 { return "1.25×" }
        return "1×"
    }

    private func play() {
        guard let state = renderState else { return }
        if currentTime >= duration - 0.08 {
            currentTime = 0
            state.lock.withLock { $0.playheadSeconds = 0 }
        }

        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif

        if engine == nil {
            let audioEngine = AVAudioEngine()
            let sr = 44_100.0
            guard let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2) else { return }
            let capturedState = state

            let sourceNode = AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                guard abl.count >= 2,
                      let outL = abl[0].mData?.assumingMemoryBound(to: Float.self),
                      let outR = abl[1].mData?.assumingMemoryBound(to: Float.self) else {
                    return noErr
                }

                let snap = capturedState.lock.withLock { s -> (playing: Bool, t0: Double, rate: Double, timbre: Int) in
                    let p = s.isPlaying
                    let t = s.playheadSeconds
                    let r = s.speedRate
                    let tm = s.timbreRaw
                    if p {
                        let advance = (Double(frameCount) / sr) * r
                        s.playheadSeconds = min(capturedState.durationSeconds, t + advance)
                        if s.playheadSeconds >= capturedState.durationSeconds {
                            s.isPlaying = false
                        }
                    }
                    return (p, t, r, tm)
                }

                let count = Int(frameCount)
                for i in 0..<count {
                    outL[i] = 0
                    outR[i] = 0
                }
                guard snap.playing else { return noErr }

                let blockEnd = snap.t0 + (Double(count) / sr) * snap.rate
                let releaseTail = 0.28

                // Gather active notes intersecting this audio block
                var activeIndices: [Int] = []
                activeIndices.reserveCapacity(16)
                for idx in capturedState.notes.indices {
                    let n = capturedState.notes[idx]
                    if n.startSeconds > blockEnd { break }
                    if n.endSeconds + releaseTail >= snap.t0 {
                        activeIndices.append(idx)
                        if activeIndices.count >= 16 { break }
                    }
                }
                guard !activeIndices.isEmpty else { return noErr }

                for idx in activeIndices {
                    let note = capturedState.notes[idx]
                    let freq = 440.0 * pow(2.0, Double(note.noteNumber - 69) / 12.0)
                    let baseGain = Float(0.05 + (Double(note.velocity) / 127.0) * 0.13)
                    let pan = Float(min(max((Double(note.noteNumber - 60) / 36.0) * 0.35, -0.4), 0.4))
                    let lGain = baseGain * cos((pan + 1.0) * .pi * 0.25)
                    let rGain = baseGain * sin((pan + 1.0) * .pi * 0.25)

                    for i in 0..<count {
                        let t = snap.t0 + (Double(i) / sr) * snap.rate
                        let relT = t - note.startSeconds
                        guard relT >= 0 && relT <= note.durationSeconds + releaseTail else { continue }
                        let atk = relT < 0.008 ? (relT / 0.008) : 1.0
                        let rel = relT > note.durationSeconds
                            ? max(0, 1.0 - (relT - note.durationSeconds) / releaseTail)
                            : 1.0

                        let wave: Double
                        if snap.timbre == 1 {
                            // Electric Rhodes bell-like warmth
                            wave = sin(2.0 * .pi * freq * relT) * exp(-relT * 2.0)
                                + 0.30 * sin(4.0 * .pi * freq * relT) * exp(-relT * 4.5)
                                + 0.12 * sin(6.0 * .pi * freq * relT) * exp(-relT * 6.5)
                        } else if snap.timbre == 2 {
                            // Lush detuned glass synth pad
                            wave = 0.72 * sin(2.0 * .pi * freq * relT) * exp(-relT * 1.1)
                                + 0.42 * sin(2.0 * .pi * (freq * 1.004) * relT) * exp(-relT * 1.3)
                                + 0.24 * sin(4.0 * .pi * freq * relT) * exp(-relT * 2.1)
                        } else {
                            // Warm felt piano
                            wave = sin(2.0 * .pi * freq * relT) * exp(-relT * 2.5)
                                + 0.38 * sin(4.0 * .pi * freq * relT) * exp(-relT * 4.0)
                                + 0.16 * sin(6.0 * .pi * freq * relT) * exp(-relT * 5.8)
                        }
                        let sample = Float(wave * atk * rel)
                        outL[i] += sample * lGain
                        outR[i] += sample * rGain
                    }
                }

                // Soft tanh limiter so dense chords stay velvety clean
                for i in 0..<count {
                    outL[i] = tanhf(outL[i] * 1.25) * 0.82
                    outR[i] = tanhf(outR[i] * 1.25) * 0.82
                }
                return noErr
            }

            audioEngine.attach(sourceNode)
            audioEngine.connect(sourceNode, to: audioEngine.mainMixerNode, format: format)
            do {
                try audioEngine.start()
                engine = audioEngine
            } catch {
                return
            }
        }

        let currentTimbreRaw = timbre.rawValue
        let currentRate = playbackRate
        state.lock.withLock {
            $0.timbreRaw = currentTimbreRaw
            $0.speedRate = currentRate
            $0.isPlaying = true
        }
        isPlaying = true
        startUITimer()
    }

    private func pause() {
        renderState?.lock.withLock { $0.isPlaying = false }
        isPlaying = false
        uiTimer?.cancel()
        uiTimer = nil
    }

    func stop() {
        pause()
        engine?.stop()
        engine = nil
    }

    private func startUITimer() {
        uiTimer?.cancel()
        uiTimer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, let state = self.renderState else { break }
                let (playing, t) = state.lock.withLock { ($0.isPlaying, $0.playheadSeconds) }
                self.currentTime = t
                if !playing {
                    self.isPlaying = false
                    break
                }
            }
        }
    }

    isolated deinit {
        uiTimer?.cancel()
        engine?.stop()
    }
}

// MARK: - 2. Interactive Chameleon Liquid Glass MIDI Piano Roll Stage (.mid / .midi)

struct StudioInteractiveMIDIStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let secondaryAccentColor: Color
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var parsed: StudioParsedMIDIFile? = nil
    @State private var synth = StudioLiveMIDISynthController()
    @State private var isScrubbing = false
    @State private var scrubFraction: Double = 0
    @State private var isHovered = false
    @Namespace private var timbreNamespace

    private var activeProgress: Double {
        if isScrubbing { return scrubFraction }
        return synth.duration > 0 ? min(max(synth.currentTime / synth.duration, 0), 1) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Top telemetry strip: Key + BPM + Notes + Timbre Morph Switcher
            HStack(spacing: 6) {
                if let parsed {
                    HStack(spacing: 4) {
                        Image(systemName: "pianokeys.inverse")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(accentColor)
                        Text(parsed.keySignature)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text("\(parsed.bpm) BPM")
                        .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .glassEffect(.regular, in: Capsule())

                    if !isCompact {
                        Text(String(localized: "\(parsed.notes.count) notes"))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 4)

                // Morphing Liquid Glass Timbre Switcher
                HStack(spacing: 2) {
                    ForEach(StudioMIDITimbre.allCases, id: \.self) { t in
                        let selected = synth.timbre == t
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                synth.setTimbre(t)
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: t.symbolName)
                                    .font(.system(size: 8.5, weight: .semibold))
                                if !isCompact {
                                    Text(t.title)
                                        .font(.system(size: 9.5, weight: .semibold))
                                }
                            }
                            .foregroundStyle(selected ? Color.white : Color.secondary)
                            .padding(.horizontal, isCompact ? 7 : 8)
                            .frame(height: 22)
                            .background {
                                if selected {
                                    Capsule(style: .continuous)
                                        .fill(accentColor)
                                        .matchedGeometryEffect(id: "midiTimbrePill", in: timbreNamespace)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .glassEffect(.regular.interactive(), in: Capsule())
            }

            // Interactive Glowing Liquid Glass Piano Roll Canvas
            GeometryReader { geo in
                let rollW = max(1, geo.size.width)
                let rollH = max(1, geo.size.height)
                let keyGutterW: CGFloat = 18
                let laneW = max(1, rollW - keyGutterW)
                let playheadX = keyGutterW + laneW * CGFloat(activeProgress)
                let playheadSec = activeProgress * synth.duration

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.primary.opacity(0.035))

                    Canvas { ctx, size in
                        guard let parsed else { return }
                        let minPitch = parsed.minNote
                        let maxPitch = max(minPitch + 12, parsed.maxNote)
                        let pitchSpan = CGFloat(maxPitch - minPitch + 1)
                        let rowH = size.height / pitchSpan
                        let dur = max(0.5, parsed.durationSeconds)
                        let isBlackKey: Set<Int> = [1, 3, 6, 8, 10]

                        // Subtle horizontal pitch lanes + miniature left keyboard gutter
                        for p in minPitch...maxPitch {
                            let y = size.height - CGFloat(p - minPitch + 1) * rowH
                            let black = isBlackKey.contains(p % 12)
                            let keyRect = CGRect(x: 0, y: y, width: keyGutterW - 2, height: max(1.5, rowH - 0.5))
                            ctx.fill(
                                Path(roundedRect: keyRect, cornerRadius: 1.5),
                                with: .color(black ? Color.primary.opacity(colorScheme == .dark ? 0.32 : 0.42) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                            )
                            if p % 12 == 0 {
                                var octLine = Path()
                                octLine.move(to: CGPoint(x: keyGutterW, y: y + rowH))
                                octLine.addLine(to: CGPoint(x: size.width, y: y + rowH))
                                ctx.stroke(octLine, with: .color(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)), lineWidth: 0.6)
                            }
                        }

                        // Glowing MIDI note capsules
                        for note in parsed.notes {
                            let x0 = keyGutterW + CGFloat(note.startSeconds / dur) * laneW
                            let nw = max(3.5, CGFloat(note.durationSeconds / dur) * laneW)
                            let y = size.height - CGFloat(note.noteNumber - minPitch + 1) * rowH
                            let nh = max(3.2, rowH * 0.84)
                            let rect = CGRect(x: x0, y: y + (rowH - nh) * 0.5, width: nw, height: nh)
                            let isHit = (synth.isPlaying || isScrubbing) && playheadSec >= note.startSeconds && playheadSec <= note.endSeconds + 0.08
                            let isMelody = note.trackIndex <= 1
                            let baseColor = isMelody ? accentColor : secondaryAccentColor
                            let alpha = isHit ? 1.0 : (isMelody ? 0.80 : 0.46)

                            if isHit {
                                let glowRect = rect.insetBy(dx: -2, dy: -1.5)
                                ctx.fill(Path(roundedRect: glowRect, cornerRadius: 4), with: .color(baseColor.opacity(0.38)))
                            }
                            ctx.fill(Path(roundedRect: rect, cornerRadius: min(3.5, nh * 0.5)), with: .color(baseColor.opacity(alpha)))
                        }
                    }

                    // Refractive vertical laser playhead beam
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [accentColor.opacity(0.25), Color.white.opacity(0.95), secondaryAccentColor.opacity(0.35)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: isScrubbing ? 2.5 : 1.8, height: rollH)
                        .shadow(color: accentColor.opacity(0.70), radius: isScrubbing ? 8 : 5)
                        .position(x: playheadX, y: rollH * 0.5)
                        .allowsHitTesting(false)

                    if isScrubbing {
                        Text(Self.formatClock(playheadSec))
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .glassEffect(.regular, in: Capsule())
                            .position(x: min(max(playheadX, 34), rollW - 34), y: 14)
                            .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.75)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let frac = min(max((value.location.x - keyGutterW) / laneW, 0), 1)
                            isScrubbing = true
                            scrubFraction = frac
                            synth.seek(toFraction: frac)
                        }
                        .onEnded { value in
                            let frac = min(max((value.location.x - keyGutterW) / laneW, 0), 1)
                            synth.seek(toFraction: frac)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                isScrubbing = false
                            }
                        }
                )
            }
            .frame(height: isCompact ? 116 : 138)

            // Detected Chord Progression Chips (if harmonic chords found)
            if let chords = parsed?.chordProgression, !chords.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(chords.enumerated()), id: \.offset) { idx, chord in
                            HStack(spacing: 4) {
                                Text(chord)
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(accentColor)
                                if idx < chords.count - 1 {
                                    Image(systemName: "arrow.right")
                                        .font(.system(size: 7.5, weight: .bold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .glassEffect(.regular, in: Capsule())
                        }
                    }
                }
            }

            // Bottom Liquid Glass Transport Row
            HStack(spacing: 8) {
                Button {
                    synth.togglePlayPause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: synth.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 11.5, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(synth.isPlaying ? "Pause" : "Play")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        LinearGradient(colors: [accentColor, secondaryAccentColor], startPoint: .leading, endPoint: .trailing),
                        in: Capsule()
                    )
                    .shadow(color: accentColor.opacity(synth.isPlaying ? 0.38 : 0.20), radius: 8, y: 2)
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.94))

                Text("\(Self.formatClock(synth.currentTime)) / \(Self.formatClock(synth.duration))")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())

                Spacer(minLength: 4)

                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.78)) {
                        synth.cycleRate()
                    }
                } label: {
                    Text(synth.rateLabel)
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(abs(synth.playbackRate - 1.0) < 0.05 ? Color.primary : Color.white)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background {
                            if abs(synth.playbackRate - 1.0) >= 0.05 {
                                Capsule().fill(accentColor)
                            }
                        }
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())
                .help(String(localized: "Change MIDI playback tempo"))
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isHovered, accentTint: accentColor)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: synth.timbre)
        .sensoryFeedback(.impact(weight: .light), trigger: isScrubbing)
        #endif
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .task(id: url) {
            let loaded = await Task.detached(priority: .utility) {
                StudioParsedMIDIFile.parse(url: url)
            }.value
            parsed = loaded
            if let loaded {
                synth.load(parsed: loaded)
                let keyPalette = Self.harmonicPalette(forKey: loaded.keySignature)
                onAccentChanged?(keyPalette.primary, keyPalette.secondary)
            }
        }
        .onDisappear {
            synth.stop()
        }
    }

    private static func formatClock(_ sec: Double) -> String {
        let clamped = max(0, Int(sec.rounded(.down)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }

    private static func harmonicPalette(forKey key: String) -> (primary: Color, secondary: Color) {
        let lower = key.lowercased()
        if lower.contains("minor") {
            return (Color(red: 0.48, green: 0.32, blue: 0.96), Color(red: 0.14, green: 0.72, blue: 0.92))
        }
        return (Color(red: 0.94, green: 0.42, blue: 0.24), Color(red: 0.92, green: 0.26, blue: 0.56))
    }
}

// MARK: - 3. Interactive Chameleon CoreText Live Font Playground Stage (.ttf / .otf / .ttc)

struct StudioInteractiveFontSpecimenStage: View {
    let url: URL
    let filename: String
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var specimen: StudioParsedFontSpecimen? = nil
    @State private var loadedCTFontDescriptor: CTFontDescriptor? = nil
    @State private var sampleText: String = "Liquid Glass Studio · 0123"
    @State private var previewSize: CGFloat = 34
    @State private var showsMetricsXRay: Bool = true
    @State private var showsGlyphGrid: Bool = false
    @State private var copiedGlyph: String? = nil
    @State private var isHovered: Bool = false
    @Namespace private var fontModeNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header: Family + Glyph Count + Playground/Glyphs morphing toggle
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "textformat")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accentColor)
                    Text(specimen?.displayName ?? filename)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                if let spec = specimen {
                    Text("\(spec.glyphCount)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                }

                Spacer(minLength: 4)

                if !showsGlyphGrid {
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                            showsMetricsXRay.toggle()
                        }
                    } label: {
                        Image(systemName: "ruler")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(showsMetricsXRay ? Color.white : Color.secondary)
                            .frame(width: 24, height: 24)
                            .background {
                                if showsMetricsXRay { Circle().fill(accentColor) }
                            }
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Toggle CoreText baseline & cap-height guides"))
                }

                HStack(spacing: 2) {
                    fontModeButton(glyphs: false, title: String(localized: "Type"), symbol: "text.cursor")
                    fontModeButton(glyphs: true, title: String(localized: "Glyphs"), symbol: "square.grid.3x3")
                }
                .padding(2)
                .glassEffect(.regular.interactive(), in: Capsule())
            }

            if showsGlyphGrid, let spec = specimen {
                // Interactive Copyable Glyph Map rendered directly with CoreText
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 38), spacing: 6)], spacing: 6) {
                    ForEach(Array(spec.sampleGlyphs.prefix(36).enumerated()), id: \.offset) { _, g in
                        let isCopied = copiedGlyph == g
                        Button {
                            onCopyText(g)
                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72)) {
                                copiedGlyph = g
                            }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedGlyph == g { copiedGlyph = nil }
                            }
                        } label: {
                            ZStack {
                                if isCopied {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                } else {
                                    StudioCoreTextSingleLineCanvas(
                                        descriptor: loadedCTFontDescriptor,
                                        text: g,
                                        fontSize: 20,
                                        textColor: colorScheme == .dark ? .white : .black,
                                        accentColor: accentColor,
                                        showMetricsGuides: false
                                    )
                                }
                            }
                            .frame(height: 38)
                            .frame(maxWidth: .infinity)
                            .background {
                                if isCopied {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.green)
                                }
                            }
                            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .scaleEffect(isCopied ? 1.08 : 1.0)
                        }
                        .buttonStyle(.plain)
                        .help("Copy \(g)")
                    }
                }
                .transition(.opacity)
            } else {
                // Live Interactive Type Playground with CoreText Metrics X-Ray
                VStack(alignment: .leading, spacing: 8) {
                    StudioCoreTextSingleLineCanvas(
                        descriptor: loadedCTFontDescriptor,
                        text: sampleText.isEmpty ? (specimen?.displayName ?? "Studio") : sampleText,
                        fontSize: previewSize,
                        textColor: colorScheme == .dark ? .white : .black,
                        accentColor: accentColor,
                        showMetricsGuides: showsMetricsXRay
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: isCompact ? 104 : 118)
                    .padding(.horizontal, 10)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45), lineWidth: 0.75)
                    }

                    HStack(spacing: 8) {
                        TextField(String(localized: "Type sample text…"), text: $sampleText)
                            .textFieldStyle(.plain)
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .glassEffect(.regular, in: Capsule())

                        HStack(spacing: 6) {
                            Text("\(Int(previewSize.rounded()))pt")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(accentColor)
                                .frame(width: 32, alignment: .trailing)
                            Slider(value: $previewSize, in: 18...60)
                                .tint(accentColor)
                                .frame(width: isCompact ? 82 : 116)
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, isHighlighted: isHovered, accentTint: accentColor)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: showsGlyphGrid)
        .sensoryFeedback(.impact(weight: .light), trigger: showsMetricsXRay)
        #endif
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .task(id: url) {
            showsGlyphGrid = false
            let parsed = await Task.detached(priority: .utility) {
                StudioParsedFontSpecimen.parse(url: url)
            }.value
            specimen = parsed
            loadedCTFontDescriptor = SecurityScopedResourceAccess.withAccess(to: url) {
                (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
            }
            if let parsed {
                if parsed.supportedScripts.contains("Hangul") {
                    sampleText = "\(parsed.familyName) · 다람쥐 0123"
                } else {
                    sampleText = "\(parsed.familyName) · Aa Bb 0123"
                }
                let primary = parsed.isMonospace ? Color(red: 0.08, green: 0.68, blue: 0.78) : Color(red: 0.52, green: 0.34, blue: 0.96)
                let secondary = parsed.isItalic ? Color(red: 0.92, green: 0.34, blue: 0.56) : Color(red: 0.22, green: 0.56, blue: 0.96)
                onAccentChanged?(primary, secondary)
            }
        }
    }

    private func fontModeButton(glyphs: Bool, title: String, symbol: String) -> some View {
        let selected = (showsGlyphGrid == glyphs)
        return Button {
            guard !selected else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                showsGlyphGrid = glyphs
            }
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .matchedGeometryEffect(id: "fontModePill", in: fontModeNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

private struct StudioCoreTextSingleLineCanvas: View {
    let descriptor: CTFontDescriptor?
    let text: String
    let fontSize: CGFloat
    let textColor: Color
    let accentColor: Color
    let showMetricsGuides: Bool

    var body: some View {
        Canvas { ctx, size in
            let ctFont: CTFont = descriptor.map { CTFontCreateWithFontDescriptor($0, fontSize, nil) }
                ?? CTFontCreateWithName("HelveticaNeue" as CFString, fontSize, nil)
            let ascent = CTFontGetAscent(ctFont)
            let descent = abs(CTFontGetDescent(ctFont))
            let capHeight = CTFontGetCapHeight(ctFont)
            let xHeight = CTFontGetXHeight(ctFont)
            let baselineY = (size.height + capHeight) * 0.5

            if showMetricsGuides {
                func drawGuide(_ y: CGFloat, color: Color, dashed: Bool) {
                    var p = Path()
                    p.move(to: CGPoint(x: 4, y: y))
                    p.addLine(to: CGPoint(x: size.width - 4, y: y))
                    ctx.stroke(
                        p,
                        with: .color(color),
                        style: dashed ? StrokeStyle(lineWidth: 0.8, dash: [4, 4]) : StrokeStyle(lineWidth: 0.9)
                    )
                }
                drawGuide(baselineY, color: accentColor.opacity(0.65), dashed: false)
                drawGuide(baselineY - capHeight, color: accentColor.opacity(0.35), dashed: true)
                drawGuide(baselineY - xHeight, color: Color.cyan.opacity(0.35), dashed: true)
                drawGuide(baselineY + descent, color: Color.secondary.opacity(0.26), dashed: true)
                _ = ascent
            }

            ctx.withCGContext { cgCtx in
                cgCtx.saveGState()
                cgCtx.textMatrix = .identity
                cgCtx.translateBy(x: 0, y: size.height)
                cgCtx.scaleBy(x: 1, y: -1)

                #if os(macOS)
                let cgColor = NSColor(textColor).cgColor
                #else
                let cgColor = UIColor(textColor).cgColor
                #endif

                let attrs: [CFString: Any] = [
                    kCTFontAttributeName: ctFont,
                    kCTForegroundColorAttributeName: cgColor
                ]
                let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
                let line = CTLineCreateWithAttributedString(attrStr)
                let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                let drawX = max(6, (size.width - lineWidth) * 0.5)
                let flippedBaseline = size.height - baselineY
                cgCtx.textPosition = CGPoint(x: drawX, y: flippedBaseline)
                CTLineDraw(line, cgCtx)
                cgCtx.restoreGState()
            }
        }
    }
}

// MARK: - 4. Phase-Locked Dual-Stem Live Audio Mixer Stage (Vocals <-> Karaoke Instrumental)

@MainActor
@Observable
final class StudioDualStemAudioController {
    var isPlaying = false
    var currentTime: Double = 0
    var duration: Double = 1.0
    var vocalGain: Float = 1.0 {
        didSet { vocalPlayer?.volume = vocalGain }
    }
    var instrumentalGain: Float = 1.0 {
        didSet { instPlayer?.volume = instrumentalGain }
    }
    var vocalBars: [CGFloat] = []
    var instBars: [CGFloat] = []

    @ObservationIgnored private var vocalPlayer: AVAudioPlayer?
    @ObservationIgnored private var instPlayer: AVAudioPlayer?
    @ObservationIgnored private var timerTask: Task<Void, Never>?

    func load(vocalURL: URL, instrumentalURL: URL) {
        stop()
        do {
            let vp = try AVAudioPlayer(contentsOf: vocalURL)
            let ip = try AVAudioPlayer(contentsOf: instrumentalURL)
            vp.prepareToPlay()
            ip.prepareToPlay()
            vp.volume = vocalGain
            ip.volume = instrumentalGain
            vocalPlayer = vp
            instPlayer = ip
            duration = max(0.5, max(vp.duration, ip.duration))
            currentTime = 0
        } catch {
            vocalPlayer = nil
            instPlayer = nil
        }

        Task.detached(priority: .utility) { [weak self] in
            let vBars = Self.extractBars(url: vocalURL, count: 44)
            let iBars = Self.extractBars(url: instrumentalURL, count: 44)
            await MainActor.run { [weak self] in
                self?.vocalBars = vBars
                self?.instBars = iBars
            }
        }
    }

    func togglePlayPause() {
        guard let vp = vocalPlayer, let ip = instPlayer else { return }
        if isPlaying {
            vp.pause()
            ip.pause()
            isPlaying = false
            timerTask?.cancel()
            timerTask = nil
        } else {
            #if os(iOS)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try? AVAudioSession.sharedInstance().setActive(true)
            #endif
            if currentTime >= duration - 0.1 {
                currentTime = 0
                vp.currentTime = 0
                ip.currentTime = 0
            }
            // Start both stems phase-locked at the exact same audio device timestamp
            let syncStart = vp.deviceCurrentTime + 0.04
            vp.play(atTime: syncStart)
            ip.play(atTime: syncStart)
            isPlaying = true
            startTimer()
        }
    }

    func seek(toFraction fraction: Double) {
        guard let vp = vocalPlayer, let ip = instPlayer else { return }
        let target = min(max(fraction, 0), 1) * duration
        let wasPlaying = isPlaying
        if wasPlaying {
            vp.pause()
            ip.pause()
        }
        vp.currentTime = min(target, vp.duration)
        ip.currentTime = min(target, ip.duration)
        currentTime = target
        if wasPlaying {
            let syncStart = vp.deviceCurrentTime + 0.03
            vp.play(atTime: syncStart)
            ip.play(atTime: syncStart)
        }
    }

    func stop() {
        timerTask?.cancel()
        timerTask = nil
        vocalPlayer?.stop()
        instPlayer?.stop()
        vocalPlayer = nil
        instPlayer = nil
        isPlaying = false
    }

    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(45))
                guard let self, let vp = self.vocalPlayer else { break }
                self.currentTime = vp.currentTime
                if !vp.isPlaying {
                    self.isPlaying = false
                    break
                }
            }
        }
    }

    private nonisolated static func extractBars(url: URL, count: Int) -> [CGFloat] {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let file = try? AVAudioFile(forReading: url) else {
                return Array(repeating: CGFloat(0.28), count: count)
            }
            let totalFrames = Int(file.length)
            guard totalFrames > 0 else { return Array(repeating: CGFloat(0.28), count: count) }
            let strideFrames = max(1, totalFrames / count)
            let chunkLen = min(4096, strideFrames)
            guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(chunkLen)) else {
                return Array(repeating: CGFloat(0.28), count: count)
            }
            var raw: [Float] = []
            raw.reserveCapacity(count)
            for i in 0..<count {
                file.framePosition = AVAudioFramePosition(min(totalFrames - 1, i * strideFrames))
                do {
                    try file.read(into: buf, frameCount: AVAudioFrameCount(chunkLen))
                    if let ch = buf.floatChannelData?[0], buf.frameLength > 0 {
                        var sumSq: Float = 0
                        let n = Int(buf.frameLength)
                        for k in 0..<n { sumSq += ch[k] * ch[k] }
                        raw.append(sqrt(sumSq / Float(n)))
                    } else {
                        raw.append(0.05)
                    }
                } catch {
                    raw.append(0.05)
                }
            }
            let mx = max(raw.max() ?? 0.01, 0.001)
            return raw.map { CGFloat(min(1.0, max(0.12, $0 / mx))) }
        }
    }

    isolated deinit {
        timerTask?.cancel()
        vocalPlayer?.stop()
        instPlayer?.stop()
    }
}

struct StudioInteractiveAudioStemMixerStage: View {
    let vocalFile: StudioOutputFile
    let instrumentalFile: StudioOutputFile
    let isCompact: Bool
    let onExportFile: (StudioOutputFile) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var controller = StudioDualStemAudioController()
    @State private var activePreset: Int = 0 // 0: Full Mix, 1: Vocals Solo, 2: Karaoke
    @Namespace private var stemPresetNamespace

    private let vocalTint = Color(red: 0.94, green: 0.28, blue: 0.56)
    private let instTint = Color(red: 0.08, green: 0.72, blue: 0.88)

    private var blendedAccent: Color {
        if controller.vocalGain > controller.instrumentalGain + 0.25 { return vocalTint }
        if controller.instrumentalGain > controller.vocalGain + 0.25 { return instTint }
        return Color(red: 0.56, green: 0.36, blue: 0.96)
    }

    var body: some View {
        let progress = controller.duration > 0 ? min(max(controller.currentTime / controller.duration, 0), 1) : 0

        VStack(alignment: .leading, spacing: 12) {
            // Top bar: Tactile Morphing Preset Pills (Full Mix / Vocals / Karaoke) + Clock
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    presetPill(index: 0, title: String(localized: "Mix"), symbol: "slider.vertical.3")
                    presetPill(index: 1, title: String(localized: "Vocals"), symbol: "mic.fill")
                    presetPill(index: 2, title: String(localized: "Karaoke"), symbol: "music.note")
                }
                .padding(2)
                .glassEffect(.regular.interactive(), in: Capsule())

                Spacer(minLength: 4)

                Text("\(Self.formatClock(controller.currentTime)) / \(Self.formatClock(controller.duration))")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }

            // Dual Synchronized Glowing Waveform Deck (scrub anywhere in phase)
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                VStack(spacing: 6) {
                    stemWaveStrip(bars: controller.vocalBars, progress: progress, tint: vocalTint, gain: Double(controller.vocalGain))
                    stemWaveStrip(bars: controller.instBars, progress: progress, tint: instTint, gain: Double(controller.instrumentalGain))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let frac = min(max(val.location.x / w, 0), 1)
                            controller.seek(toFraction: frac)
                        }
                )
            }
            .frame(height: 64)

            // Two Squishy Liquid Glass Channel Faders (Vocals & Instrumental)
            VStack(spacing: 8) {
                liquidStemFaderRow(
                    title: String(localized: "Vocals"),
                    symbol: "mic.fill",
                    tint: vocalTint,
                    gain: $controller.vocalGain,
                    onExport: { onExportFile(vocalFile) }
                )
                liquidStemFaderRow(
                    title: String(localized: "Instrumental"),
                    symbol: "music.note",
                    tint: instTint,
                    gain: $controller.instrumentalGain,
                    onExport: { onExportFile(instrumentalFile) }
                )
            }

            // Bottom Transport Row
            HStack(spacing: 8) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 12, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(controller.isPlaying ? "Pause" : "Play")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .background(
                        LinearGradient(colors: [vocalTint, instTint], startPoint: .leading, endPoint: .trailing),
                        in: Capsule()
                    )
                    .shadow(color: blendedAccent.opacity(0.32), radius: 8, y: 2)
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.94))

                Spacer(minLength: 4)

                Text(String(localized: "Phase-locked STFT stems"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, accentTint: blendedAccent)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: activePreset)
        #endif
        .task(id: "\(vocalFile.url.path)|\(instrumentalFile.url.path)") {
            controller.vocalGain = 1.0
            controller.instrumentalGain = 1.0
            activePreset = 0
            controller.load(vocalURL: vocalFile.url, instrumentalURL: instrumentalFile.url)
            onAccentChanged?(vocalTint, instTint)
        }
        .onChange(of: controller.vocalGain) { _, _ in syncChameleonAura() }
        .onChange(of: controller.instrumentalGain) { _, _ in syncChameleonAura() }
        .onDisappear {
            controller.stop()
        }
    }

    private func syncChameleonAura() {
        let v = controller.vocalGain
        let i = controller.instrumentalGain
        if v > i + 0.3 {
            onAccentChanged?(vocalTint, Color.purple)
        } else if i > v + 0.3 {
            onAccentChanged?(instTint, Color.blue)
        } else {
            onAccentChanged?(vocalTint, instTint)
        }
    }

    private func presetPill(index: Int, title: String, symbol: String) -> some View {
        let selected = activePreset == index
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.76)) {
                activePreset = index
                switch index {
                case 1:
                    controller.vocalGain = 1.0
                    controller.instrumentalGain = 0.0
                case 2:
                    controller.vocalGain = 0.0
                    controller.instrumentalGain = 1.0
                default:
                    controller.vocalGain = 1.0
                    controller.instrumentalGain = 1.0
                }
            }
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 8.5)
            .frame(height: 22)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(index == 1 ? vocalTint : (index == 2 ? instTint : blendedAccent))
                        .matchedGeometryEffect(id: "stemPresetPill", in: stemPresetNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func stemWaveStrip(bars: [CGFloat], progress: Double, tint: Color, gain: Double) -> some View {
        let safeBars = bars.isEmpty ? Array(repeating: CGFloat(0.25), count: 40) : bars
        return HStack(spacing: 2.5) {
            ForEach(Array(safeBars.enumerated()), id: \.offset) { idx, amp in
                let frac = Double(idx) / Double(max(1, safeBars.count - 1))
                let isPassed = frac <= progress
                Capsule(style: .continuous)
                    .fill(isPassed ? tint.opacity(0.35 + gain * 0.65) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(4, amp * 26 * CGFloat(0.45 + gain * 0.55)))
            }
        }
        .frame(height: 28, alignment: .center)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: gain)
    }

    private func liquidStemFaderRow(
        title: String,
        symbol: String,
        tint: Color,
        gain: Binding<Float>,
        onExport: @escaping () -> Void
    ) -> some View {
        let pct = Int((gain.wrappedValue * 100).rounded())
        return HStack(spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.76)) {
                    gain.wrappedValue = gain.wrappedValue > 0.05 ? 0.0 : 1.0
                    activePreset = (controller.vocalGain > 0.5 && controller.instrumentalGain > 0.5) ? 0 : (controller.vocalGain > 0.5 ? 1 : 2)
                }
            } label: {
                Image(systemName: gain.wrappedValue > 0.05 ? symbol : "speaker.slash.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(gain.wrappedValue > 0.05 ? tint : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 26, height: 26)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(TactileGlassButtonStyle())
            .help(title)

            // Tactile Liquid Glass Drag Fader Bar
            GeometryReader { barGeo in
                let w = max(1, barGeo.size.width)
                let fillW = max(24, w * CGFloat(gain.wrappedValue))
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.88), tint.opacity(0.55)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillW)
                        .shadow(color: tint.opacity(gain.wrappedValue > 0.05 ? 0.30 : 0), radius: 6, y: 1)

                    HStack {
                        Text(title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(gain.wrappedValue > 0.25 ? Color.white : Color.primary)
                        Spacer()
                        Text("\(pct)%")
                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(gain.wrappedValue > 0.85 ? Color.white : Color.secondary)
                    }
                    .padding(.horizontal, 10)
                }
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { val in
                            let newVal = Float(min(max(val.location.x / w, 0), 1))
                            gain.wrappedValue = newVal
                        }
                )
            }
            .frame(height: 26)

            Button(action: onExport) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 26, height: 26)
                    .glassEffect(.regular.interactive(), in: Circle())
            }
            .buttonStyle(TactileGlassButtonStyle())
            .help(String(localized: "Save \(title)"))
        }
    }

    private static func formatClock(_ sec: Double) -> String {
        let clamped = max(0, Int(sec.rounded(.down)))
        return String(format: "%d:%02d", clamped / 60, clamped % 60)
    }
}
