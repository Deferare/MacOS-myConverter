import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import os
import SwiftUI

// MARK: - Celestia Chameleon Liquid Glass Adaptive Result Stages
// 1. StudioInteractivePresentationStage (.pptx — 16:9 Keynote-style Liquid Glass slide stage, filmstrip scrubber, speaker notes drawer)
// 2. StudioInteractiveChordProStage (.cho/.chordpro — floating chord pills, live transpose & Capo badge, lock-free AVAudioSourceNode guitar strum, vector fretboard + piano keys, auto-scroll)
// 3. StudioInteractiveMindMapStage (.opml — glowing offline Radial Glass Map w/ branch aura morphing & collapsible Glass Outliner tree)
// 4. StudioInteractiveBibliographyStage (.bib/.ris — live APA/MLA/IEEE/Chicago/BibTeX switcher, year sparkline, one-tap copy)
// 5. StudioInteractiveHARTraceStage (.har — developer waterfall timeline, filter pills, stacked timing bars, expandable headers, Copy cURL, token badge)
// 6. StudioInteractiveICCProfileStage (.icc/.icm — CIE 1931 Chromaticity Horseshoe gamut Canvas, sRGB/P3 reference triangles, RGB TRC tone curves)
// 7. StudioInteractiveLaTeXStage (.tex — offline typeset paper w/ visual stacked fractions + syntax-tinted source + tappable equation pills)
// 8. StudioInteractiveRSSFeedStage (.rss/.atom — podcast & newsletter Liquid Glass magazine stage w/ durations & expandable summaries)

private nonisolated enum StudioCelestiaVisualHelper {
    static func colorFromHex(_ hex: String, fallback: Color = Color(red: 0.22, green: 0.48, blue: 0.96)) -> Color {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let v = UInt32(clean, radix: 16) else { return fallback }
        return Color(
            red: Double((v >> 16) & 0xFF) / 255.0,
            green: Double((v >> 8) & 0xFF) / 255.0,
            blue: Double(v & 0xFF) / 255.0
        )
    }

    static func decodeCGImage(from data: Data?) -> CGImage? {
        guard let data, !data.isEmpty,
              let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    static let branchJewelPalette: [(primary: Color, secondary: Color)] = [
        (Color(red: 0.16, green: 0.56, blue: 0.98), Color(red: 0.02, green: 0.80, blue: 0.78)),
        (Color(red: 0.56, green: 0.34, blue: 0.96), Color(red: 0.90, green: 0.34, blue: 0.68)),
        (Color(red: 0.08, green: 0.72, blue: 0.50), Color(red: 0.16, green: 0.76, blue: 0.88)),
        (Color(red: 0.96, green: 0.48, blue: 0.18), Color(red: 0.95, green: 0.74, blue: 0.16)),
        (Color(red: 0.92, green: 0.28, blue: 0.48), Color(red: 0.58, green: 0.36, blue: 0.96)),
        (Color(red: 0.14, green: 0.66, blue: 0.84), Color(red: 0.32, green: 0.46, blue: 0.96))
    ]
}

// MARK: - 1. Keynote-Style PowerPoint Stage (.pptx)

struct StudioInteractivePresentationStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filmstripNS

    @State private var deck: StudioParsedPPTXDeck?
    @State private var isLoading = true
    @State private var currentIndex = 0
    @State private var showSpeakerNotes = false
    @State private var slideImageCache: [Int: CGImage] = [:]
    @State private var copiedSlide = false
    @State private var hapticTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 170)
            } else if let deck, !deck.slides.isEmpty {
                let safeIdx = min(max(0, currentIndex), deck.slides.count - 1)
                let slide = deck.slides[safeIdx]
                let pCol = StudioCelestiaVisualHelper.colorFromHex(deck.primaryHex)
                let sCol = StudioCelestiaVisualHelper.colorFromHex(deck.secondaryHex)
                let bgCol = StudioCelestiaVisualHelper.colorFromHex(deck.backgroundHex)

                // Whisper-clean top info bar
                HStack(spacing: 8) {
                    Text("PPTX · 16:9")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(pCol)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(pCol.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text("\(safeIdx + 1) / \(deck.slides.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())

                    if !deck.themeName.isEmpty {
                        Text("· \(deck.themeName)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    GlassEffectContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            if !slide.speakerNotes.isEmpty {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                        showSpeakerNotes.toggle()
                                    }
                                    hapticTick += 1
                                } label: {
                                    HStack(spacing: 3.5) {
                                        Image(systemName: "text.bubble")
                                            .font(.system(size: 9.5, weight: .semibold))
                                        if !isCompact {
                                            Text(String(localized: "Notes"))
                                                .font(.system(size: 10, weight: .semibold))
                                        }
                                    }
                                    .foregroundStyle(showSpeakerNotes ? .white : .primary)
                                    .padding(.horizontal, 8)
                                    .frame(height: 24)
                                    .background {
                                        if showSpeakerNotes { Capsule().fill(pCol) }
                                    }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }

                            Button {
                                var parts = [slide.title]
                                if !slide.subtitle.isEmpty { parts.append(slide.subtitle) }
                                parts.append(contentsOf: slide.bullets.map { "• \($0)" })
                                if !slide.speakerNotes.isEmpty { parts.append("\nNotes: \(slide.speakerNotes)") }
                                onCopyText(parts.joined(separator: "\n"))
                                copiedSlide = true
                                hapticTick += 1
                                Task {
                                    try? await Task.sleep(for: .seconds(1.2))
                                    copiedSlide = false
                                }
                            } label: {
                                Image(systemName: copiedSlide ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(copiedSlide ? .green : .primary)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 24, height: 24)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help(String(localized: "Copy current slide text"))
                        }
                    }
                }

                // 16:9 Live Slide Canvas with tactile swipe gesture
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(bgCol)
                        .overlay {
                            RadialGradient(
                                colors: [pCol.opacity(deck.isDarkTheme ? 0.24 : 0.12), sCol.opacity(deck.isDarkTheme ? 0.12 : 0.06), .clear],
                                center: .topTrailing,
                                startRadius: 10,
                                endRadius: 280
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .overlay(alignment: .top) {
                            LinearGradient(colors: [pCol, sCol], startPoint: .leading, endPoint: .trailing)
                                .frame(height: 4)
                        }

                    slideContent(slide, isCover: safeIdx == 0, isDark: deck.isDarkTheme, primary: pCol, secondary: sCol, cgImage: slideImageCache[safeIdx])
                        .id(safeIdx)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .opacity.combined(with: .scale(scale: 0.975)),
                            removal: .opacity
                        ))
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [pCol.opacity(0.45), Color.white.opacity(deck.isDarkTheme ? 0.16 : 0.65), sCol.opacity(0.32)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                }
                .overlay(alignment: .leading) {
                    if safeIdx > 0 {
                        Button { stepSlide(-1, count: deck.slides.count) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 26, height: 26)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .padding(.leading, 8)
                    }
                }
                .overlay(alignment: .trailing) {
                    if safeIdx < deck.slides.count - 1 {
                        Button { stepSlide(1, count: deck.slides.count) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 26, height: 26)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .padding(.trailing, 8)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 28)
                        .onEnded { val in
                            if val.translation.width < -28 {
                                stepSlide(1, count: deck.slides.count)
                            } else if val.translation.width > 28 {
                                stepSlide(-1, count: deck.slides.count)
                            }
                        }
                )
                .shadow(color: pCol.opacity(colorScheme == .dark ? 0.22 : 0.12), radius: 12, y: 5)

                // Compact glass filmstrip pill scrubber
                if deck.slides.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(deck.slides) { s in
                                let active = s.id == safeIdx
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                        currentIndex = s.id
                                    }
                                    hapticTick += 1
                                } label: {
                                    HStack(spacing: 4) {
                                        Text("\(s.id + 1)")
                                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                                        if active {
                                            Text(s.title)
                                                .font(.system(size: 9.5, weight: .medium))
                                                .lineLimit(1)
                                                .frame(maxWidth: 110, alignment: .leading)
                                        }
                                    }
                                    .foregroundStyle(active ? .white : .secondary)
                                    .padding(.horizontal, active ? 9 : 7.5)
                                    .frame(height: 22)
                                    .background {
                                        if active {
                                            Capsule().fill(pCol)
                                                .matchedGeometryEffect(id: "pptxPill", in: filmstripNS)
                                        } else {
                                            Capsule().fill(.primary.opacity(colorScheme == .dark ? 0.10 : 0.06))
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }

                // Collapsible Speaker Notes frosted drawer
                if showSpeakerNotes && !slide.speakerNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: "quote.bubble.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(pCol)
                            Text(String(localized: "Speaker Notes"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text(slide.speakerNotes)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .lineSpacing(2)
                            .textSelection(.enabled)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            } else {
                Label(String(localized: "Preview unavailable for this PowerPoint archive."), systemImage: "rectangle.on.rectangle.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let result = await Task.detached(priority: .userInitiated) { () -> (StudioParsedPPTXDeck?, [Int: CGImage]) in
                guard let parsed = StudioParsedPPTXDeck.inspect(url: target, includeImages: true, maxSlides: 36) else {
                    return (nil, [:])
                }
                var cache: [Int: CGImage] = [:]
                for s in parsed.slides {
                    if let cg = StudioCelestiaVisualHelper.decodeCGImage(from: s.imageData) {
                        cache[s.id] = cg
                    }
                }
                return (parsed, cache)
            }.value
            deck = result.0
            slideImageCache = result.1
            currentIndex = 0
            showSpeakerNotes = false
            if let d = result.0 {
                onAccentChanged(
                    StudioCelestiaVisualHelper.colorFromHex(d.primaryHex),
                    StudioCelestiaVisualHelper.colorFromHex(d.secondaryHex)
                )
            }
            isLoading = false
        }
    }

    private func stepSlide(_ delta: Int, count: Int) {
        let next = min(max(0, currentIndex + delta), count - 1)
        guard next != currentIndex else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
            currentIndex = next
        }
        hapticTick += 1
    }

    @ViewBuilder
    private func slideContent(
        _ slide: StudioParsedPPTXDeck.Slide,
        isCover: Bool,
        isDark: Bool,
        primary: Color,
        secondary: Color,
        cgImage: CGImage?
    ) -> some View {
        let fg: Color = isDark ? .white : Color(red: 0.07, green: 0.10, blue: 0.18)
        let muted: Color = isDark ? Color.white.opacity(0.72) : Color(red: 0.30, green: 0.37, blue: 0.48)
        let cardFill: Color = isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.04)

        if isCover {
            VStack(alignment: .leading, spacing: 8) {
                Capsule()
                    .fill(LinearGradient(colors: [primary, secondary], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 38, height: 4)
                Text(slide.title)
                    .font(.system(size: isCompact ? 17 : 22, weight: .bold, design: .rounded))
                    .foregroundStyle(fg)
                    .lineLimit(3)
                if !slide.subtitle.isEmpty {
                    Text(slide.subtitle)
                        .font(.system(size: isCompact ? 11 : 12.5))
                        .foregroundStyle(muted)
                        .lineLimit(2)
                }
            }
            .padding(isCompact ? 20 : 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(cardFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(isCompact ? 18 : 26)
        } else {
            VStack(alignment: .leading, spacing: isCompact ? 8 : 11) {
                Text(slide.title)
                    .font(.system(size: isCompact ? 13.5 : 16, weight: .bold, design: .rounded))
                    .foregroundStyle(fg)
                    .lineLimit(2)
                    .padding(.top, 2)

                if !slide.metrics.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(slide.metrics.prefix(3)) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.value)
                                    .font(.system(size: isCompact ? 14 : 18, weight: .heavy, design: .rounded).monospacedDigit())
                                    .foregroundStyle(secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Text(m.label)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(muted)
                                    .lineLimit(1)
                            }
                            .padding(isCompact ? 8 : 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }

                HStack(alignment: .top, spacing: 10) {
                    if !slide.bullets.isEmpty {
                        VStack(alignment: .leading, spacing: isCompact ? 5 : 6.5) {
                            ForEach(Array(slide.bullets.prefix(5).enumerated()), id: \.offset) { _, b in
                                HStack(alignment: .top, spacing: 6) {
                                    Circle()
                                        .fill(secondary)
                                        .frame(width: 5, height: 5)
                                        .padding(.top, 4.5)
                                    Text(b)
                                        .font(.system(size: isCompact ? 10 : 11.5))
                                        .foregroundStyle(fg.opacity(0.92))
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(isCompact ? 9 : 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if let cgImage {
                        Image(decorative: cgImage, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: slide.bullets.isEmpty ? .infinity : (isCompact ? 112 : 168), maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            .padding(.horizontal, isCompact ? 26 : 36)
            .padding(.vertical, isCompact ? 14 : 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

// MARK: - 2. Acoustic Strum ChordPro Stage (.cho / .chordpro)

/// Lock-free stereo plucked acoustic guitar chord strummer backed by `AVAudioSourceNode`.
private final class StudioGuitarStrumSynth: @unchecked Sendable {
    private struct StringVoice {
        var freq: Double
        var phase: Double
        var delaySamples: Int
        var amp: Double
        var decayPerSample: Double
        var pan: Double // -0.5...0.5
        var active: Bool
    }

    private let lock = OSAllocatedUnfairLock(initialState: [StringVoice]())
    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private let sampleRate: Double = 44100.0

    func strum(midiNotes: [Int]) {
        guard !midiNotes.isEmpty else { return }
        ensureEngineRunning()
        let count = midiNotes.count
        let voices: [StringVoice] = midiNotes.enumerated().map { idx, note in
            let hz = 440.0 * pow(2.0, Double(note - 69) / 12.0)
            let strumDelay = Int(Double(idx) * 0.028 * sampleRate) // natural 28ms down-strum spread
            let pan = count > 1 ? (-0.36 + 0.72 * Double(idx) / Double(count - 1)) : 0
            return StringVoice(
                freq: hz,
                phase: 0,
                delaySamples: strumDelay,
                amp: 0.22 / sqrt(Double(max(1, count))),
                decayPerSample: pow(0.001, 1.0 / (2.05 * sampleRate)),
                pan: pan,
                active: true
            )
        }
        lock.withLock { $0 = voices }
    }

    func stop() {
        lock.withLock { $0.removeAll() }
        engine?.stop()
        engine = nil
        sourceNode = nil
    }

    private func ensureEngineRunning() {
        if let eng = engine, eng.isRunning { return }
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        let eng = AVAudioEngine()
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else { return }
        let sr = sampleRate
        let stateLock = lock
        let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, audioBufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard let left = abl.first?.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let right = abl.count > 1 ? abl[1].mData?.assumingMemoryBound(to: Float.self) : nil
            let n = Int(frameCount)
            stateLock.withLockUnchecked { voices in
                for f in 0..<n {
                    var lSum = 0.0
                    var rSum = 0.0
                    for vIdx in voices.indices where voices[vIdx].active {
                        if voices[vIdx].delaySamples > 0 {
                            voices[vIdx].delaySamples -= 1
                            continue
                        }
                        let ph = voices[vIdx].phase
                        let a = voices[vIdx].amp
                        // Warm acoustic nylon/steel harmonic spectrum (brightness softens as amplitude decays)
                        let bright = min(1.0, a * 8.0)
                        let sample = a * (
                            sin(ph) * 0.72
                            + sin(ph * 2.0) * 0.28 * bright
                            + sin(ph * 3.0) * 0.14 * bright * bright
                            + sin(ph * 4.0) * 0.05 * bright * bright
                        )
                        let p = voices[vIdx].pan
                        lSum += sample * (0.7 - p * 0.45)
                        rSum += sample * (0.7 + p * 0.45)
                        voices[vIdx].phase += 2.0 * .pi * voices[vIdx].freq / sr
                        if voices[vIdx].phase > 2.0 * .pi * 1024 { voices[vIdx].phase -= 2.0 * .pi * 1024 }
                        voices[vIdx].amp *= voices[vIdx].decayPerSample
                        if voices[vIdx].amp < 0.0002 { voices[vIdx].active = false }
                    }
                    left[f] = Float(max(-0.95, min(0.95, lSum)))
                    right?[f] = Float(max(-0.95, min(0.95, rSum)))
                }
            }
            return noErr
        }
        eng.attach(node)
        eng.connect(node, to: eng.mainMixerNode, format: fmt)
        try? eng.start()
        self.engine = eng
        self.sourceNode = node
    }
}

struct StudioInteractiveChordProStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var sheet: StudioParsedChordProSheet?
    @State private var isLoading = true
    @State private var transposeSemitones = 0
    @State private var selectedChord: String? = nil
    @State private var isAutoScrolling = false
    @State private var autoScrollLineID = 0
    @State private var hapticTick = 0
    @State private var synth = StudioGuitarStrumSynth()

    private let stagePrimary = Color(red: 0.90, green: 0.42, blue: 0.22)
    private let stageSecondary = Color(red: 0.95, green: 0.68, blue: 0.20)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 110)
            } else if let sheet {
                let activeKey = StudioParsedChordProSheet.transposeChord(sheet.key, semitones: transposeSemitones)
                let transposedChords = sheet.uniqueChords.map { StudioParsedChordProSheet.transposeChord($0, semitones: transposeSemitones) }
                let capoHint = StudioParsedChordProSheet.suggestedCapo(forChords: transposedChords)

                // Top header: title/key + live Transpose capsule + Auto-scroll toggle
                HStack(spacing: 6) {
                    Text(activeKey)
                        .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(stagePrimary, in: Capsule())
                        .contentTransition(.numericText())

                    Text("\(sheet.tempoBPM) BPM")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                    if let capo = capoHint {
                        Text(String(localized: "Capo \(capo.capo)"))
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(stagePrimary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(stagePrimary.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    // Tactile Transpose stepper
                    HStack(spacing: 2) {
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                                transposeSemitones = max(-6, transposeSemitones - 1)
                            }
                            hapticTick += 1
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 9, weight: .bold))
                                .frame(width: 20, height: 22)
                        }
                        .buttonStyle(.plain)

                        Text(transposeSemitones == 0 ? "0" : (transposeSemitones > 0 ? "+\(transposeSemitones)" : "\(transposeSemitones)"))
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(transposeSemitones == 0 ? .secondary : stagePrimary)
                            .frame(minWidth: 18)
                            .contentTransition(.numericText())

                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                                transposeSemitones = min(6, transposeSemitones + 1)
                            }
                            hapticTick += 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 9, weight: .bold))
                                .frame(width: 20, height: 22)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 4)
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .help(String(localized: "Transpose semitones"))

                    Button {
                        isAutoScrolling.toggle()
                        hapticTick += 1
                    } label: {
                        Image(systemName: isAutoScrolling ? "pause.fill" : "arrow.down.to.line")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isAutoScrolling ? .white : .primary)
                            .frame(width: 24, height: 24)
                            .background { if isAutoScrolling { Circle().fill(stagePrimary) } }
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                    .help(String(localized: "Auto-scroll lead sheet"))
                }

                // Selected chord fretboard + acoustic strum inspector pill
                if let chord = selectedChord ?? transposedChords.first {
                    let fing = StudioParsedChordProSheet.fingering(forChord: chord)
                    HStack(spacing: 12) {
                        StudioGuitarFretboardDiagram(fingering: fing, accent: stagePrimary)
                            .frame(width: 68, height: 64)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(chord)
                                    .font(.headline.weight(.bold).monospaced())
                                    .foregroundStyle(.primary)
                                Button {
                                    synth.strum(midiNotes: fing.midiNotes)
                                    hapticTick += 1
                                } label: {
                                    Label(String(localized: "Strum"), systemImage: "guitars.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(stagePrimary, in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                            StudioMiniChordPianoStrip(midiNotes: fing.midiNotes, accent: stagePrimary)
                                .frame(width: isCompact ? 132 : 164, height: 26)
                        }

                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(.primary.opacity(colorScheme == .dark ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                // Song sheet body with floating tappable chord pills
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(sheet.sections) { sec in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(sec.label.uppercased())
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .foregroundStyle(stagePrimary)
                                        .tracking(0.8)

                                    ForEach(sec.lines) { line in
                                        let rowKey = sec.id * 1000 + line.id
                                        if line.isComment {
                                            Text(line.segments.map(\.lyric).joined())
                                                .font(.caption2.italic())
                                                .foregroundStyle(.secondary)
                                                .id(rowKey)
                                        } else {
                                            ScrollView(.horizontal, showsIndicators: false) {
                                                HStack(alignment: .bottom, spacing: 1) {
                                                    ForEach(line.segments) { seg in
                                                        VStack(alignment: .leading, spacing: 2) {
                                                            if let rawChord = seg.chord {
                                                                let shown = StudioParsedChordProSheet.transposeChord(rawChord, semitones: transposeSemitones)
                                                                let isSel = selectedChord == shown
                                                                Button {
                                                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                                                                        selectedChord = shown
                                                                    }
                                                                    synth.strum(midiNotes: StudioParsedChordProSheet.fingering(forChord: shown).midiNotes)
                                                                    hapticTick += 1
                                                                } label: {
                                                                    Text(shown)
                                                                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                                                        .foregroundStyle(isSel ? .white : stagePrimary)
                                                                        .padding(.horizontal, 5.5)
                                                                        .padding(.vertical, 1.5)
                                                                        .background(isSel ? stagePrimary : stagePrimary.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                                                                }
                                                                .buttonStyle(.plain)
                                                            } else {
                                                                Text(" ")
                                                                    .font(.system(size: 10.5))
                                                                    .padding(.vertical, 1.5)
                                                            }
                                                            Text(seg.lyric.isEmpty ? "   " : seg.lyric)
                                                                .font(.system(size: 12.5, weight: .regular))
                                                                .foregroundStyle(.primary)
                                                        }
                                                    }
                                                }
                                            }
                                            .id(rowKey)
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                    .frame(maxHeight: isCompact ? 175 : 210)
                    .background(.primary.opacity(colorScheme == .dark ? 0.05 : 0.025), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .task(id: isAutoScrolling) {
                        guard isAutoScrolling else { return }
                        let keys = sheet.sections.flatMap { s in s.lines.map { s.id * 1000 + $0.id } }
                        let delayMs = max(900, Int((60.0 / Double(max(60, sheet.tempoBPM))) * 3200))
                        while !Task.isCancelled && isAutoScrolling {
                            if autoScrollLineID < keys.count {
                                withAnimation(.easeInOut(duration: 0.8)) {
                                    proxy.scrollTo(keys[autoScrollLineID], anchor: .center)
                                }
                                autoScrollLineID += 1
                            } else {
                                autoScrollLineID = 0
                                isAutoScrolling = false
                            }
                            try? await Task.sleep(for: .milliseconds(delayMs))
                        }
                    }
                }
            } else {
                Label(String(localized: "Preview unavailable for this ChordPro sheet."), systemImage: "guitars")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .onDisappear { synth.stop() }
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedChordProSheet.inspect(url: target)
            }.value
            sheet = loaded
            transposeSemitones = 0
            selectedChord = loaded?.uniqueChords.first
            isAutoScrolling = false
            autoScrollLineID = 0
            onAccentChanged(stagePrimary, stageSecondary)
            isLoading = false
        }
    }
}

private struct StudioGuitarFretboardDiagram: View {
    let fingering: StudioChordFingering
    let accent: Color

    var body: some View {
        Canvas { ctx, size in
            let leftPad: CGFloat = 10
            let rightPad: CGFloat = 6
            let topPad: CGFloat = 12
            let botPad: CGFloat = 5
            let w = size.width - leftPad - rightPad
            let h = size.height - topPad - botPad
            let strSpacing = w / 5.0
            let fretSpacing = h / 4.0

            // Nut or base fret indicator
            if fingering.baseFret == 1 {
                var nut = Path()
                nut.move(to: CGPoint(x: leftPad, y: topPad))
                nut.addLine(to: CGPoint(x: leftPad + w, y: topPad))
                ctx.stroke(nut, with: .color(.primary.opacity(0.85)), lineWidth: 2.5)
            } else {
                ctx.draw(Text("\(fingering.baseFret)").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.secondary), at: CGPoint(x: 4, y: topPad + fretSpacing * 0.5))
            }

            // Grid
            var grid = Path()
            for s in 0..<6 {
                let x = leftPad + CGFloat(s) * strSpacing
                grid.move(to: CGPoint(x: x, y: topPad))
                grid.addLine(to: CGPoint(x: x, y: topPad + h))
            }
            for f in 0..<5 {
                let y = topPad + CGFloat(f) * fretSpacing
                grid.move(to: CGPoint(x: leftPad, y: y))
                grid.addLine(to: CGPoint(x: leftPad + w, y: y))
            }
            ctx.stroke(grid, with: .color(.primary.opacity(0.28)), lineWidth: 0.8)

            // Barre bar
            if let bf = fingering.barreFret {
                let rel = bf - fingering.baseFret + 1
                if rel >= 1 && rel <= 4 {
                    let y = topPad + (CGFloat(rel) - 0.5) * fretSpacing
                    let rect = CGRect(x: leftPad - 2.5, y: y - 3.2, width: w + 5, height: 6.4)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 3.2), with: .color(accent.opacity(0.85)))
                }
            }

            // Open/muted & finger dots
            for (s, fret) in fingering.frets.prefix(6).enumerated() {
                let x = leftPad + CGFloat(s) * strSpacing
                if fret < 0 {
                    ctx.draw(Text("×").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary), at: CGPoint(x: x, y: topPad - 6))
                } else if fret == 0 {
                    let c = CGRect(x: x - 2.5, y: topPad - 8.5, width: 5, height: 5)
                    ctx.stroke(Path(ellipseIn: c), with: .color(.primary.opacity(0.7)), lineWidth: 1)
                } else {
                    let rel = fret - fingering.baseFret + 1
                    guard rel >= 1 && rel <= 4 else { continue }
                    let y = topPad + (CGFloat(rel) - 0.5) * fretSpacing
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 3.6, y: y - 3.6, width: 7.2, height: 7.2)), with: .color(accent))
                }
            }
        }
    }
}

private struct StudioMiniChordPianoStrip: View {
    let midiNotes: [Int]
    let accent: Color

    var body: some View {
        let activePCs = Set(midiNotes.map { (($0 % 12) + 12) % 12 })
        let whitePCs = [0, 2, 4, 5, 7, 9, 11]
        let blackSlots: [(afterWhite: Int, pc: Int)] = [(0, 1), (1, 3), (3, 6), (4, 8), (5, 10)]
        GeometryReader { geo in
            let wkW = geo.size.width / 7.0
            ZStack(alignment: .topLeading) {
                HStack(spacing: 1) {
                    ForEach(whitePCs, id: \.self) { pc in
                        let lit = activePCs.contains(pc)
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(lit ? accent : Color.primary.opacity(0.10))
                    }
                }
                ForEach(blackSlots, id: \.pc) { slot in
                    let lit = activePCs.contains(slot.pc)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(lit ? accent : Color.primary.opacity(0.62))
                        .frame(width: wkW * 0.56, height: geo.size.height * 0.58)
                        .offset(x: CGFloat(slot.afterWhite + 1) * wkW - wkW * 0.28)
                }
            }
        }
    }
}

// MARK: - 3. Interactive Radial Mind Map & OPML Outliner Stage (.opml)

struct StudioInteractiveMindMapStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var modeNS

    @State private var map: StudioParsedOPMLMap?
    @State private var isLoading = true
    @State private var showRadial = true
    @State private var focusedBranchIndex: Int? = nil
    @State private var expandedIDs: Set<String> = []
    @State private var panOffset: CGSize = .zero
    @State private var dragStart: CGSize = .zero
    @State private var zoom: CGFloat = 1.0
    @State private var copiedNote: String? = nil
    @State private var hapticTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 140)
            } else if let map {
                let primaryBranches = map.roots.count == 1 && !map.roots[0].children.isEmpty ? map.roots[0].children : map.roots
                let centerTitle = map.roots.count == 1 ? map.roots[0].text : map.title

                // Top header + Radial / Outline Liquid Glass switcher
                HStack(spacing: 8) {
                    Text(map.isRSSSubscriptionList ? "OPML · RSS" : "OPML 2.0")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())

                    Text(String(localized: "\(map.totalNodeCount) nodes"))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)

                    if let copiedNote {
                        Text(copiedNote)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                            .transition(.opacity)
                    }

                    Spacer(minLength: 4)

                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            modePill(title: String(localized: "Map"), symbol: "circle.hexagongrid.fill", active: showRadial) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                    showRadial = true
                                }
                                hapticTick += 1
                            }
                            modePill(title: String(localized: "Tree"), symbol: "list.bullet.indent", active: !showRadial) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) {
                                    showRadial = false
                                }
                                hapticTick += 1
                            }
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                }

                if showRadial {
                    radialCanvas(centerTitle: centerTitle, branches: primaryBranches)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(primaryBranches.enumerated()), id: \.element.id) { idx, node in
                                let col = StudioCelestiaVisualHelper.branchJewelPalette[idx % StudioCelestiaVisualHelper.branchJewelPalette.count].primary
                                outlineRow(node, depth: 0, branchColor: col)
                            }
                        }
                        .padding(10)
                    }
                    .frame(maxHeight: isCompact ? 200 : 240)
                    .background(.primary.opacity(colorScheme == .dark ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            } else {
                Label(String(localized: "Preview unavailable for this OPML outline."), systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedOPMLMap.inspect(url: target)
            }.value
            map = loaded
            focusedBranchIndex = nil
            panOffset = .zero
            zoom = 1.0
            if let loaded {
                let initialRoots = loaded.roots.count == 1 ? loaded.roots[0].children : loaded.roots
                expandedIDs = Set(initialRoots.prefix(4).map(\.id))
                showRadial = !loaded.isRSSSubscriptionList
            }
            let defaultPal = StudioCelestiaVisualHelper.branchJewelPalette[0]
            onAccentChanged(defaultPal.primary, defaultPal.secondary)
            isLoading = false
        }
    }

    private func modePill(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 8.5, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(active ? .white : .secondary)
            .padding(.horizontal, 8)
            .frame(height: 21)
            .background {
                if active { Capsule().fill(accentColor).matchedGeometryEffect(id: "opmlMode", in: modeNS) }
            }
        }
        .buttonStyle(.plain)
    }

    private func radialCanvas(centerTitle: String, branches: [StudioParsedOPMLMap.Node]) -> some View {
        let shown = Array(branches.prefix(8))
        let h: CGFloat = isCompact ? 216 : 254

        return GeometryReader { geo in
            let center = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            let radiusX = min(geo.size.width * 0.34, 155)
            let radiusY = min(geo.size.height * 0.35, 86)

            ZStack {
                // Organic Bézier connectors
                Canvas { ctx, _ in
                    for (i, br) in shown.enumerated() {
                        let angle = (Double(i) / Double(max(1, shown.count))) * 2.0 * .pi - .pi / 2.0
                        let end = CGPoint(x: center.x + CGFloat(cos(angle)) * radiusX, y: center.y + CGFloat(sin(angle)) * radiusY)
                        let pal = StudioCelestiaVisualHelper.branchJewelPalette[i % StudioCelestiaVisualHelper.branchJewelPalette.count]
                        let isDim = focusedBranchIndex != nil && focusedBranchIndex != i

                        var curve = Path()
                        curve.move(to: center)
                        let ctrl1 = CGPoint(x: center.x + (end.x - center.x) * 0.45, y: center.y)
                        let ctrl2 = CGPoint(x: center.x + (end.x - center.x) * 0.55, y: end.y)
                        curve.addCurve(to: end, control1: ctrl1, control2: ctrl2)
                        ctx.stroke(curve, with: .color(pal.primary.opacity(isDim ? 0.14 : 0.62)), style: StrokeStyle(lineWidth: focusedBranchIndex == i ? 2.6 : 1.6, lineCap: .round))

                        // Delicate leaf satellites when branch is focused
                        if focusedBranchIndex == i {
                            let leaves = Array(br.children.prefix(5))
                            for (lIdx, _) in leaves.enumerated() {
                                let spread = (Double(lIdx) - Double(leaves.count - 1) * 0.5) * 0.34
                                let lAngle = angle + spread
                                let leafPt = CGPoint(x: end.x + CGFloat(cos(lAngle)) * 42, y: end.y + CGFloat(sin(lAngle)) * 34)
                                var lp = Path()
                                lp.move(to: end)
                                lp.addLine(to: leafPt)
                                ctx.stroke(lp, with: .color(pal.secondary.opacity(0.6)), lineWidth: 1.1)
                                ctx.fill(Path(ellipseIn: CGRect(x: leafPt.x - 3, y: leafPt.y - 3, width: 6, height: 6)), with: .color(pal.secondary))
                            }
                        }
                    }
                }

                // Branch pills
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, br in
                    let angle = (Double(i) / Double(max(1, shown.count))) * 2.0 * .pi - .pi / 2.0
                    let pos = CGPoint(x: center.x + CGFloat(cos(angle)) * radiusX, y: center.y + CGFloat(sin(angle)) * radiusY)
                    let pal = StudioCelestiaVisualHelper.branchJewelPalette[i % StudioCelestiaVisualHelper.branchJewelPalette.count]
                    let isFocused = focusedBranchIndex == i
                    let isDim = focusedBranchIndex != nil && !isFocused

                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78)) {
                            focusedBranchIndex = isFocused ? nil : i
                        }
                        if !isFocused {
                            onAccentChanged(pal.primary, pal.secondary)
                        }
                        hapticTick += 1
                    } label: {
                        HStack(spacing: 4) {
                            Circle().fill(isFocused ? .white : pal.primary).frame(width: 5.5, height: 5.5)
                            Text(br.text)
                                .font(.system(size: 10, weight: isFocused ? .bold : .semibold))
                                .lineLimit(1)
                                .frame(maxWidth: isCompact ? 86 : 112, alignment: .leading)
                            if !br.children.isEmpty {
                                Text("\(br.children.count)")
                                    .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(isFocused ? .white.opacity(0.85) : .secondary)
                            }
                        }
                        .foregroundStyle(isFocused ? .white : .primary)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5)
                        .background {
                            if isFocused { Capsule().fill(pal.primary) }
                        }
                        .glassEffect(.regular.interactive(), in: Capsule())
                        .opacity(isDim ? 0.42 : 1.0)
                        .scaleEffect(isFocused ? 1.07 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .position(pos)
                }

                // Central root pill
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.8)) {
                        focusedBranchIndex = nil
                        panOffset = .zero
                        zoom = 1.0
                    }
                    hapticTick += 1
                } label: {
                    Text(centerTitle)
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .frame(maxWidth: 128)
                        .background(accentColor, in: Capsule())
                        .shadow(color: accentColor.opacity(0.38), radius: 10, y: 3)
                }
                .buttonStyle(TactileGlassButtonStyle())
                .position(center)
            }
            .scaleEffect(zoom)
            .offset(panOffset)
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in
                        panOffset = CGSize(width: dragStart.width + v.translation.width, height: dragStart.height + v.translation.height)
                    }
                    .onEnded { _ in dragStart = panOffset }
            )
        }
        .frame(height: h)
        .background(.primary.opacity(colorScheme == .dark ? 0.055 : 0.03), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if let fIdx = focusedBranchIndex, fIdx < shown.count {
                let br = shown[fIdx]
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(br.children.prefix(6)) { child in
                            Button {
                                onCopyText(child.text)
                                copiedNote = String(localized: "Copied")
                                Task { try? await Task.sleep(for: .seconds(1)); copiedNote = nil }
                            } label: {
                                Text(child.text)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                Button { withAnimation(.spring(response: 0.25)) { zoom = max(0.75, zoom - 0.15) } } label: {
                    Image(systemName: "minus").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 22).glassEffect(.regular.interactive(), in: Circle())
                }.buttonStyle(.plain)
                Button { withAnimation(.spring(response: 0.25)) { zoom = min(1.5, zoom + 0.15) } } label: {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold)).frame(width: 22, height: 22).glassEffect(.regular.interactive(), in: Circle())
                }.buttonStyle(.plain)
            }
            .padding(8)
        }
    }

    private func outlineRow(_ node: StudioParsedOPMLMap.Node, depth: Int, branchColor: Color) -> AnyView {
        let isOpen = expandedIDs.contains(node.id)
        return AnyView(
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if !node.children.isEmpty {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                if isOpen { expandedIDs.remove(node.id) } else { expandedIDs.insert(node.id) }
                            }
                            hapticTick += 1
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(branchColor)
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                                .frame(width: 14, height: 16)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Circle().fill(branchColor.opacity(0.65)).frame(width: 4.5, height: 4.5).padding(.horizontal, 4.75)
                    }

                    Text(node.text)
                        .font(depth == 0 ? .caption.weight(.semibold) : .caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Spacer(minLength: 4)

                    if let feedLink = node.xmlURL ?? node.htmlURL, let host = URL(string: feedLink)?.host {
                        Text(host)
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if !node.children.isEmpty {
                        Text("\(node.children.count)")
                            .font(.system(size: 9, weight: .medium).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.leading, CGFloat(depth) * 14)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .onTapGesture {
                    onCopyText(node.xmlURL ?? node.text)
                    copiedNote = String(localized: "Copied")
                    hapticTick += 1
                    Task { try? await Task.sleep(for: .seconds(1)); copiedNote = nil }
                }

                if isOpen {
                    ForEach(node.children) { child in
                        outlineRow(child, depth: depth + 1, branchColor: branchColor)
                    }
                }
            }
        )
    }
}

// MARK: - 4. Academic BibTeX / RIS Citation Stage (.bib / .ris)

struct StudioInteractiveBibliographyStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var styleNS

    @State private var bib: StudioParsedBibliography?
    @State private var isLoading = true
    @State private var style: StudioCitationStyle = .apa
    @State private var query = ""
    @State private var copiedID: String? = nil
    @State private var hapticTick = 0

    private let stagePrimary = Color(red: 0.34, green: 0.42, blue: 0.90)
    private let stageSecondary = Color(red: 0.14, green: 0.72, blue: 0.66)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 100)
            } else if let bib {
                let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let filtered = q.isEmpty ? bib.entries : bib.entries.filter {
                    $0.title.lowercased().contains(q)
                    || $0.authors.joined(separator: " ").lowercased().contains(q)
                    || $0.year.contains(q)
                    || $0.venue.lowercased().contains(q)
                }

                // Citation style switcher + Copy All
                HStack(spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                ForEach(StudioCitationStyle.allCases, id: \.self) { st in
                                    let active = st == style
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8)) {
                                            style = st
                                        }
                                        hapticTick += 1
                                    } label: {
                                        Text(st.rawValue)
                                            .font(.system(size: 9.5, weight: active ? .bold : .semibold))
                                            .foregroundStyle(active ? .white : .secondary)
                                            .padding(.horizontal, 8)
                                            .frame(height: 22)
                                            .background {
                                                if active { Capsule().fill(stagePrimary).matchedGeometryEffect(id: "citeStyle", in: styleNS) }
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
                        let allText = filtered.enumerated().map { $0.element.formatted(style: style, index: $0.offset + 1) }.joined(separator: "\n\n")
                        onCopyText(allText)
                        copiedID = "ALL"
                        hapticTick += 1
                        Task { try? await Task.sleep(for: .seconds(1.2)); copiedID = nil }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: copiedID == "ALL" ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9, weight: .semibold))
                            Text(copiedID == "ALL" ? String(localized: "Copied") : String(localized: "All"))
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(copiedID == "ALL" ? .green : .primary)
                        .padding(.horizontal, 8.5)
                        .frame(height: 24)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                }

                if bib.entries.count > 3 {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 10)).foregroundStyle(.secondary)
                        TextField(String(localized: "Filter references"), text: $query)
                            .textFieldStyle(.plain).font(.caption2)
                        Text("\(filtered.count)/\(bib.entries.count)")
                            .font(.system(size: 9.5).monospacedDigit()).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: Capsule())
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(Array(filtered.prefix(40).enumerated()), id: \.element.id) { idx, entry in
                            let formatted = entry.formatted(style: style, index: idx + 1)
                            let isCopied = copiedID == entry.id
                            Button {
                                onCopyText(formatted)
                                copiedID = entry.id
                                hapticTick += 1
                                Task { try? await Task.sleep(for: .seconds(1.2)); copiedID = nil }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(entry.entryType.uppercased())
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(stagePrimary)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(stagePrimary.opacity(0.14), in: Capsule())
                                        if !entry.year.isEmpty {
                                            Text(entry.year)
                                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(entry.citeKey)
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        Image(systemName: isCopied ? "checkmark.circle.fill" : "doc.on.doc")
                                            .font(.system(size: 10))
                                            .foregroundStyle(isCopied ? .green : .secondary)
                                    }
                                    Text(formatted)
                                        .font(style == .bibtex ? .system(size: 10.5, design: .monospaced) : .caption)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                        .lineSpacing(2)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.primary.opacity(colorScheme == .dark ? 0.065 : 0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: isCompact ? 185 : 225)
            } else {
                Label(String(localized: "No valid bibliographic citations found."), systemImage: "books.vertical")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedBibliography.inspect(url: target)
            }.value
            bib = loaded
            onAccentChanged(stagePrimary, stageSecondary)
            isLoading = false
        }
    }
}

// MARK: - 5. HTTP Archive Network Waterfall Stage (.har)

struct StudioInteractiveHARTraceStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNS

    @State private var trace: StudioParsedHARTrace?
    @State private var isLoading = true
    @State private var filter = "All"
    @State private var expandedEntryID: Int? = nil
    @State private var copiedCurlID: Int? = nil
    @State private var hapticTick = 0

    private let filters = ["All", "Errors", "Slow", "API", "Media"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            } else if let trace {
                let visible = trace.entries.filter { e in
                    switch filter {
                    case "Errors": return e.status >= 400 || e.status == 0
                    case "Slow": return e.durationMs >= 500
                    case "API": return e.category == "API"
                    case "Media": return e.category == "Media"
                    default: return true
                    }
                }

                // Compact forensic telemetry strip
                HStack(spacing: 6) {
                    statChip("\(trace.entries.count) req", tint: accentColor)
                    statChip(ByteCountFormatter.string(fromByteCount: trace.totalTransferBytes, countStyle: .file), tint: .secondary)
                    statChip(String(format: "%.0f ms", trace.totalSpanMs), tint: .secondary)
                    if trace.errorCount > 0 {
                        statChip("\(trace.errorCount) err", tint: Color(red: 0.94, green: 0.30, blue: 0.32))
                    }
                    Spacer(minLength: 2)
                    if trace.sensitiveFindingCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "exclamationmark.shield.fill").font(.system(size: 9))
                            Text("\(trace.sensitiveFindingCount)")
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        }
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2.5)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                        .help(String(localized: "Sensitive auth headers or tokens detected — run Sanitize before sharing"))
                    }
                }

                // Filter capsules
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            ForEach(filters, id: \.self) { f in
                                let active = filter == f
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                                        filter = f
                                    }
                                    hapticTick += 1
                                } label: {
                                    Text(localizedFilter(f))
                                        .font(.system(size: 9.5, weight: active ? .bold : .medium))
                                        .foregroundStyle(active ? .white : .secondary)
                                        .padding(.horizontal, 8.5)
                                        .frame(height: 21)
                                        .background {
                                            if active { Capsule().fill(accentColor).matchedGeometryEffect(id: "harFilter", in: filterNS) }
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                }

                // Waterfall request rows
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(visible.prefix(80)) { entry in
                            let isOpen = expandedEntryID == entry.id
                            let sColor = statusColor(entry.status)
                            VStack(alignment: .leading, spacing: 6) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                        expandedEntryID = isOpen ? nil : entry.id
                                    }
                                    hapticTick += 1
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("\(entry.status)")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(sColor)
                                            .frame(width: 26, alignment: .leading)
                                        Text(entry.method)
                                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 28, alignment: .leading)
                                        Text(entry.path)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .frame(maxWidth: .infinity, alignment: .leading)

                                        // Stacked phase waterfall bar
                                        GeometryReader { barGeo in
                                            let span = max(1, trace.totalSpanMs)
                                            let startFrac = min(0.95, max(0, entry.startOffsetMs / span))
                                            let durFrac = max(0.03, min(1.0 - startFrac, entry.durationMs / span))
                                            let totalW = barGeo.size.width * durFrac
                                            let sumPh = max(0.1, entry.dnsMs + entry.tlsMs + entry.waitMs + entry.receiveMs)
                                            ZStack(alignment: .leading) {
                                                Capsule().fill(.primary.opacity(0.06)).frame(height: 6)
                                                HStack(spacing: 0) {
                                                    Color.teal.frame(width: totalW * (entry.dnsMs / sumPh))
                                                    Color.purple.frame(width: totalW * (entry.tlsMs / sumPh))
                                                    sColor.frame(width: totalW * (entry.waitMs / sumPh))
                                                    Color.blue.frame(width: max(2, totalW * (entry.receiveMs / sumPh)))
                                                }
                                                .frame(height: 6)
                                                .clipShape(Capsule())
                                                .offset(x: barGeo.size.width * startFrac)
                                            }
                                            .frame(maxHeight: .infinity)
                                        }
                                        .frame(width: isCompact ? 56 : 92, height: 14)

                                        Text("\(Int(entry.durationMs.rounded()))ms")
                                            .font(.system(size: 9, design: .monospaced))
                                            .foregroundStyle(entry.durationMs >= 500 ? .orange : .secondary)
                                            .frame(width: 40, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isOpen {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(entry.url)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .textSelection(.enabled)
                                        HStack(spacing: 8) {
                                            Text("DNS \(Int(entry.dnsMs))ms · TLS \(Int(entry.tlsMs))ms · TTFB \(Int(entry.waitMs))ms · DL \(Int(entry.receiveMs))ms")
                                                .font(.system(size: 9, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                            Spacer(minLength: 4)
                                            Button {
                                                onCopyText(entry.curlCommand)
                                                copiedCurlID = entry.id
                                                hapticTick += 1
                                                Task { try? await Task.sleep(for: .seconds(1.2)); copiedCurlID = nil }
                                            } label: {
                                                Label(copiedCurlID == entry.id ? String(localized: "Copied") : String(localized: "Copy cURL"), systemImage: copiedCurlID == entry.id ? "checkmark" : "terminal")
                                                    .font(.system(size: 9.5, weight: .semibold))
                                                    .foregroundStyle(copiedCurlID == entry.id ? .green : accentColor)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 3)
                                                    .background(accentColor.opacity(0.12), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 7)
                                    .transition(.opacity)
                                }
                            }
                            .background(.primary.opacity(isOpen ? (colorScheme == .dark ? 0.10 : 0.06) : (colorScheme == .dark ? 0.045 : 0.025)), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: isCompact ? 185 : 225)
            } else {
                Label(String(localized: "Preview unavailable for this HAR trace."), systemImage: "network.slash")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedHARTrace.inspect(url: target)
            }.value
            trace = loaded
            if let t = loaded {
                if t.errorCount > 0 {
                    onAccentChanged(Color(red: 0.92, green: 0.32, blue: 0.34), .orange)
                } else if t.sensitiveFindingCount > 0 {
                    onAccentChanged(Color(red: 0.94, green: 0.56, blue: 0.14), .yellow)
                } else {
                    onAccentChanged(Color(red: 0.08, green: 0.70, blue: 0.50), .teal)
                }
            }
            isLoading = false
        }
    }

    private func statChip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
    }

    private func statusColor(_ status: Int) -> Color {
        switch status {
        case 200..<300: return Color(red: 0.10, green: 0.74, blue: 0.48)
        case 300..<400: return Color(red: 0.16, green: 0.58, blue: 0.96)
        case 400..<500: return Color(red: 0.95, green: 0.58, blue: 0.14)
        default: return Color(red: 0.94, green: 0.28, blue: 0.34)
        }
    }

    private func localizedFilter(_ f: String) -> String {
        switch f {
        case "All": return String(localized: "All")
        case "Errors": return String(localized: "Errors")
        case "Slow": return String(localized: "Slow")
        case "API": return "API"
        case "Media": return String(localized: "Media")
        default: return f
        }
    }
}

// MARK: - 6. ICC Color Profile CIE 1931 Gamut Stage (.icc / .icm)

struct StudioInteractiveICCProfileStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var iccNS

    @State private var profile: StudioParsedICCProfile?
    @State private var isLoading = true
    @State private var showGamut = true
    @State private var copiedCoords = false
    @State private var hapticTick = 0

    // Sampled CIE 1931 2-degree spectral locus boundary (380nm..700nm)
    private static let spectralLocus: [(Double, Double)] = [
        (0.1741, 0.0050), (0.1738, 0.0049), (0.1714, 0.0051), (0.1644, 0.0109),
        (0.1440, 0.0297), (0.1241, 0.0578), (0.0913, 0.1327), (0.0454, 0.2950),
        (0.0082, 0.5384), (0.0139, 0.7502), (0.0743, 0.8338), (0.1547, 0.8059),
        (0.2296, 0.7543), (0.3016, 0.6923), (0.3731, 0.6245), (0.4441, 0.5547),
        (0.5125, 0.4866), (0.5752, 0.4242), (0.6270, 0.3725), (0.6658, 0.3340),
        (0.6915, 0.3083), (0.7140, 0.2859), (0.7347, 0.2653)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 160)
            } else if let profile {
                HStack(spacing: 6) {
                    Text(profile.colorSpace)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(accentColor.opacity(0.16), in: Capsule())

                    Text(profile.version)
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)

                    if let g = profile.estimatedGamma {
                        Text(String(format: "· γ %.2f", g))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    if !profile.redCurve.isEmpty {
                        GlassEffectContainer(spacing: 2) {
                            HStack(spacing: 2) {
                                iccTab(String(localized: "Gamut"), active: showGamut) {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { showGamut = true }
                                    hapticTick += 1
                                }
                                iccTab(String(localized: "TRC"), active: !showGamut) {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { showGamut = false }
                                    hapticTick += 1
                                }
                            }
                            .padding(2)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                    }
                }

                if showGamut {
                    cieGamutCanvas(profile)
                        .frame(height: isCompact ? 190 : 220)
                } else {
                    trcCurveCanvas(profile)
                        .frame(height: isCompact ? 170 : 196)
                }

                HStack(spacing: 6) {
                    if let s = profile.sRGBCoveragePercent {
                        metricBadge(String(format: "%.0f%% sRGB", s), color: .cyan)
                    }
                    if let p = profile.displayP3CoveragePercent {
                        metricBadge(String(format: "%.0f%% Display P3", p), color: .pink)
                    }
                    metricBadge(profile.renderingIntent, color: .secondary)
                    Spacer(minLength: 4)
                    if let r = profile.redXY, let g = profile.greenXY, let b = profile.blueXY {
                        Button {
                            let summary = "\(profile.name) (\(profile.version)) — R(\(String(format: "%.4f, %.4f", r.x, r.y))) G(\(String(format: "%.4f, %.4f", g.x, g.y))) B(\(String(format: "%.4f, %.4f", b.x, b.y)))"
                            onCopyText(summary)
                            copiedCoords = true
                            hapticTick += 1
                            Task { try? await Task.sleep(for: .seconds(1.2)); copiedCoords = false }
                        } label: {
                            Image(systemName: copiedCoords ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(copiedCoords ? .green : .secondary)
                                .frame(width: 24, height: 24)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                Label(String(localized: "Preview unavailable for this ICC profile."), systemImage: "paintpalette")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedICCProfile.inspect(url: target)
            }.value
            profile = loaded
            onAccentChanged(Color(red: 0.14, green: 0.72, blue: 0.88), Color(red: 0.92, green: 0.32, blue: 0.64))
            isLoading = false
        }
    }

    private func iccTab(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: active ? .bold : .semibold))
                .foregroundStyle(active ? .white : .secondary)
                .padding(.horizontal, 8.5)
                .frame(height: 21)
                .background { if active { Capsule().fill(accentColor).matchedGeometryEffect(id: "iccTab", in: iccNS) } }
        }
        .buttonStyle(.plain)
    }

    private func metricBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: Capsule())
    }

    private func cieGamutCanvas(_ profile: StudioParsedICCProfile) -> some View {
        Canvas { ctx, size in
            let pad: CGFloat = 18
            let plotSize = min(size.width - pad * 2, size.height - pad * 2)
            let originX = (size.width - plotSize) * 0.5
            let originY = (size.height - plotSize) * 0.5
            func pt(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: originX + CGFloat(x / 0.8) * plotSize, y: originY + plotSize - CGFloat(y / 0.9) * plotSize)
            }

            // Soft grid
            var grid = Path()
            for step in stride(from: 0.1, through: 0.8, by: 0.1) {
                grid.move(to: pt(step, 0)); grid.addLine(to: pt(step, 0.9))
                grid.move(to: pt(0, step)); grid.addLine(to: pt(0.8, step))
            }
            ctx.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 0.6)

            // Spectral horseshoe filled with rich RGB chromatic blend
            var locus = Path()
            for (i, p) in Self.spectralLocus.enumerated() {
                if i == 0 { locus.move(to: pt(p.0, p.1)) } else { locus.addLine(to: pt(p.0, p.1)) }
            }
            locus.closeSubpath()

            ctx.drawLayer { layerCtx in
                layerCtx.clip(to: locus)
                layerCtx.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(Gradient(colors: [.green.opacity(0.85), .clear]), center: pt(0.16, 0.78), startRadius: 2, endRadius: plotSize * 0.85)
                )
                layerCtx.blendMode = .plusLighter
                layerCtx.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(Gradient(colors: [.red.opacity(0.9), .clear]), center: pt(0.70, 0.30), startRadius: 2, endRadius: plotSize * 0.78)
                )
                layerCtx.fill(
                    Path(CGRect(origin: .zero, size: size)),
                    with: .radialGradient(Gradient(colors: [.blue.opacity(0.92), .clear]), center: pt(0.14, 0.04), startRadius: 2, endRadius: plotSize * 0.68)
                )
            }
            ctx.stroke(locus, with: .color(.white.opacity(0.45)), lineWidth: 1.0)

            func triPath(_ t: (r: StudioParsedICCProfile.ChromaticityPoint, g: StudioParsedICCProfile.ChromaticityPoint, b: StudioParsedICCProfile.ChromaticityPoint)) -> Path {
                var p = Path()
                p.move(to: pt(t.r.x, t.r.y)); p.addLine(to: pt(t.g.x, t.g.y)); p.addLine(to: pt(t.b.x, t.b.y)); p.closeSubpath()
                return p
            }

            // Reference sRGB (dashed cyan) & Display P3 (dashed white)
            ctx.stroke(triPath(StudioParsedICCProfile.sRGBTriangle), with: .color(.white.opacity(0.48)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            ctx.stroke(triPath(StudioParsedICCProfile.displayP3Triangle), with: .color(.cyan.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [5, 3]))

            // Active profile gamut polygon
            if let r = profile.redXY, let g = profile.greenXY, let b = profile.blueXY {
                let p = triPath((r, g, b))
                ctx.fill(p, with: .color(.white.opacity(0.10)))
                ctx.stroke(p, with: .color(.white), lineWidth: 2.0)
                for (vertex, col) in [(r, Color.red), (g, Color.green), (b, Color.blue)] {
                    let c = pt(vertex.x, vertex.y)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)), with: .color(col))
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9)), with: .color(.white), lineWidth: 1.4)
                }
            }
            if let wp = profile.whitePointXY {
                let c = pt(wp.x, wp.y)
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)), with: .color(.white), lineWidth: 1.3)
            }
        }
        .background(
            LinearGradient(colors: [Color(red: 0.05, green: 0.07, blue: 0.13), Color(red: 0.02, green: 0.03, blue: 0.07)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(alignment: .topLeading) {
            Text(profile.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(10)
        }
        .overlay(alignment: .bottomTrailing) {
            Text("CIE 1931 xy")
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.55))
                .padding(10)
        }
    }

    private func trcCurveCanvas(_ profile: StudioParsedICCProfile) -> some View {
        Canvas { ctx, size in
            let pad: CGFloat = 18
            let w = size.width - pad * 2
            let h = size.height - pad * 2
            var diag = Path()
            diag.move(to: CGPoint(x: pad, y: pad + h))
            diag.addLine(to: CGPoint(x: pad + w, y: pad))
            ctx.stroke(diag, with: .color(.white.opacity(0.22)), style: StrokeStyle(lineWidth: 0.9, dash: [4, 4]))

            let channels: [([Double], Color)] = [
                (profile.redCurve, .red),
                (profile.greenCurve, .green),
                (profile.blueCurve, .cyan)
            ]
            for (vals, col) in channels where vals.count >= 2 {
                var p = Path()
                for (i, v) in vals.enumerated() {
                    let x = pad + CGFloat(i) / CGFloat(vals.count - 1) * w
                    let y = pad + h - CGFloat(max(0, min(1, v))) * h
                    if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(p, with: .color(col.opacity(0.85)), lineWidth: 1.8)
            }
        }
        .background(Color(red: 0.05, green: 0.07, blue: 0.13), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - 7. Offline LaTeX Scientific & Math Paper Stage (.tex)

struct StudioInteractiveLaTeXStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var texNS

    @State private var doc: StudioParsedLaTeXDoc?
    @State private var isLoading = true
    @State private var showTypeset = true
    @State private var copiedEqIdx: Int? = nil
    @State private var hapticTick = 0

    private let stagePrimary = Color(red: 0.24, green: 0.36, blue: 0.88)
    private let stageSecondary = Color(red: 0.08, green: 0.68, blue: 0.68)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            } else if let doc {
                HStack(spacing: 6) {
                    Text("LaTeX · \\\(doc.documentClass)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(stagePrimary)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(stagePrimary.opacity(0.14), in: Capsule())

                    if !doc.equations.isEmpty {
                        Text(String(localized: "\(doc.equations.count) eq"))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 4)

                    GlassEffectContainer(spacing: 2) {
                        HStack(spacing: 2) {
                            texPill(String(localized: "Paper"), active: showTypeset) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8)) { showTypeset = true }
                                hapticTick += 1
                            }
                            texPill(String(localized: "Source"), active: !showTypeset) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.8)) { showTypeset = false }
                                hapticTick += 1
                            }
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                }

                ScrollView {
                    if showTypeset {
                        VStack(alignment: .leading, spacing: 9) {
                            VStack(alignment: .center, spacing: 3) {
                                Text(doc.title)
                                    .font(.system(size: isCompact ? 15 : 17, weight: .bold, design: .serif))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.center)
                                if !doc.author.isEmpty || !doc.date.isEmpty {
                                    Text([doc.author, doc.date].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.system(size: 10.5, design: .serif))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.bottom, 4)

                            if !doc.abstractText.isEmpty {
                                Text(doc.abstractText)
                                    .font(.system(size: 11, design: .serif).italic())
                                    .foregroundStyle(.secondary)
                                    .padding(9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(stagePrimary.opacity(colorScheme == .dark ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }

                            ForEach(doc.blocks) { block in
                                switch block.kind {
                                case .section(let n, let t):
                                    Text("\(n).  \(t)")
                                        .font(.system(size: 13.5, weight: .bold, design: .serif))
                                        .foregroundStyle(.primary)
                                        .padding(.top, 4)
                                case .subsection(let n, let t):
                                    Text("\(n)  \(t)")
                                        .font(.system(size: 12, weight: .semibold, design: .serif))
                                        .foregroundStyle(.primary)
                                case .paragraph(let txt):
                                    Text(txt)
                                        .font(.system(size: 11.8, design: .serif))
                                        .foregroundStyle(.primary.opacity(0.92))
                                        .lineSpacing(2.5)
                                case .equation(let raw, let num):
                                    HStack {
                                        Spacer(minLength: 4)
                                        StudioLaTeXEquationView(raw: raw, accent: stagePrimary)
                                        Spacer(minLength: 4)
                                        if let num {
                                            Text("(\(num))")
                                                .font(.system(size: 10, design: .serif).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        onCopyText(raw)
                                        copiedEqIdx = block.id
                                        hapticTick += 1
                                        Task { try? await Task.sleep(for: .seconds(1.2)); copiedEqIdx = nil }
                                    }
                                case .callout(let kind, let body):
                                    HStack(alignment: .top, spacing: 8) {
                                        Capsule().fill(stagePrimary).frame(width: 2.5)
                                        Text("\(Text("\(kind). ").bold())\(Text(body).italic())")
                                            .font(.system(size: 11.2, design: .serif))
                                            .foregroundStyle(.primary)
                                    }
                                    .padding(.vertical, 3)
                                case .itemize(let items):
                                    VStack(alignment: .leading, spacing: 3) {
                                        ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                                            HStack(alignment: .top, spacing: 6) {
                                                Text("•").foregroundStyle(stagePrimary)
                                                Text(it).font(.system(size: 11.5, design: .serif))
                                            }
                                        }
                                    }
                                    .padding(.leading, 8)
                                case .table(let rows):
                                    VStack(spacing: 0) {
                                        ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { rIdx, row in
                                            HStack(spacing: 6) {
                                                ForEach(Array(row.enumerated()), id: \.offset) { _, val in
                                                    Text(val)
                                                        .font(.system(size: 10, weight: rIdx == 0 ? .bold : .regular, design: .serif))
                                                        .frame(maxWidth: .infinity, alignment: .leading)
                                                }
                                            }
                                            .padding(.vertical, 3.5).padding(.horizontal, 6)
                                            .background(rIdx == 0 ? stagePrimary.opacity(0.10) : .clear)
                                        }
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(syntaxTintedLaTeX(doc.rawText))
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: isCompact ? 195 : 240)
                .background(
                    (showTypeset && colorScheme == .light ? Color.white.opacity(0.75) : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03)),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )

                // Quick tappable Equation copy pills
                if !doc.equations.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(Array(doc.equations.prefix(8).enumerated()), id: \.offset) { idx, eq in
                                let key = 9000 + idx
                                let isCopied = copiedEqIdx == key
                                Button {
                                    onCopyText(eq)
                                    copiedEqIdx = key
                                    hapticTick += 1
                                    Task { try? await Task.sleep(for: .seconds(1.2)); copiedEqIdx = nil }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: isCopied ? "checkmark" : "function")
                                            .font(.system(size: 8.5, weight: .bold))
                                            .foregroundStyle(isCopied ? .green : stagePrimary)
                                        Text(StudioParsedLaTeXDoc.renderInlineMathUnicode(eq))
                                            .font(.system(size: 9.5, design: .serif))
                                            .lineLimit(1)
                                            .frame(maxWidth: 120)
                                    }
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            } else {
                Label(String(localized: "Preview unavailable for this LaTeX file."), systemImage: "function")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedLaTeXDoc.inspect(url: target)
            }.value
            doc = loaded
            onAccentChanged(stagePrimary, stageSecondary)
            isLoading = false
        }
    }

    private func texPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: active ? .bold : .semibold))
                .foregroundStyle(active ? .white : .secondary)
                .padding(.horizontal, 8.5)
                .frame(height: 21)
                .background { if active { Capsule().fill(stagePrimary).matchedGeometryEffect(id: "texTab", in: texNS) } }
        }
        .buttonStyle(.plain)
    }

    private func syntaxTintedLaTeX(_ raw: String) -> AttributedString {
        let clipped = String(raw.prefix(4000))
        var attr = AttributedString(clipped)
        if let cmdRx = try? NSRegularExpression(pattern: #"\\[A-Za-z]+"#) {
            let ns = clipped as NSString
            for m in cmdRx.matches(in: clipped, range: NSRange(location: 0, length: ns.length)) {
                if let r = Range(m.range, in: clipped), let ar = Range(r, in: attr) {
                    attr[ar].foregroundColor = stagePrimary
                }
            }
        }
        return attr
    }
}

/// Renders top-level `\frac{num}{den}` expressions as true stacked visual fractions offline!
private struct StudioLaTeXEquationView: View {
    let raw: String
    let accent: Color

    private enum Token: Identifiable {
        case text(id: Int, value: String)
        case frac(id: Int, num: String, den: String)
        var id: Int {
            switch self {
            case .text(let id, _), .frac(let id, _, _): return id
            }
        }
    }

    private var tokens: [Token] {
        guard let rx = try? NSRegularExpression(pattern: #"\\d?frac\{([^{}]+)\}\{([^{}]+)\}"#) else {
            return [.text(id: 0, value: StudioParsedLaTeXDoc.renderInlineMathUnicode(raw))]
        }
        let ns = raw as NSString
        let matches = rx.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return [.text(id: 0, value: StudioParsedLaTeXDoc.renderInlineMathUnicode(raw))]
        }
        var out: [Token] = []
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                let prefix = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                out.append(.text(id: out.count, value: StudioParsedLaTeXDoc.renderInlineMathUnicode(prefix)))
            }
            let num = StudioParsedLaTeXDoc.renderInlineMathUnicode(ns.substring(with: m.range(at: 1)))
            let den = StudioParsedLaTeXDoc.renderInlineMathUnicode(ns.substring(with: m.range(at: 2)))
            out.append(.frac(id: out.count, num: num, den: den))
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            let tail = ns.substring(from: cursor)
            out.append(.text(id: out.count, value: StudioParsedLaTeXDoc.renderInlineMathUnicode(tail)))
        }
        return out
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 4) {
                ForEach(tokens) { tok in
                    switch tok {
                    case .text(_, let val):
                        Text(val)
                            .font(.system(size: 13.5, design: .serif).italic())
                            .foregroundStyle(accent)
                    case .frac(_, let num, let den):
                        VStack(spacing: 1.5) {
                            Text(num)
                                .font(.system(size: 10.5, design: .serif).italic())
                                .foregroundStyle(accent)
                            Rectangle()
                                .fill(accent.opacity(0.85))
                                .frame(height: 1)
                            Text(den)
                                .font(.system(size: 10.5, design: .serif).italic())
                                .foregroundStyle(accent)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 2)
                    }
                }
            }
        }
    }
}

// MARK: - 8. RSS / Atom Podcast & Feed Magazine Stage (.rss / .atom)

struct StudioInteractiveRSSFeedStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    let onAccentChanged: (Color, Color) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var feed: StudioParsedRSSFeed?
    @State private var isLoading = true
    @State private var query = ""
    @State private var expandedItemID: Int? = nil
    @State private var copiedItemID: Int? = nil
    @State private var hapticTick = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isLoading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 110)
            } else if let feed {
                let pCol = feed.isPodcast ? Color(red: 0.56, green: 0.28, blue: 0.94) : Color(red: 0.96, green: 0.48, blue: 0.14)
                let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let filtered = q.isEmpty ? feed.items : feed.items.filter {
                    $0.title.lowercased().contains(q) || $0.summary.lowercased().contains(q)
                }

                // Channel masthead
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(pCol.gradient)
                            .frame(width: 30, height: 30)
                        Image(systemName: feed.isPodcast ? "antenna.radiowaves.left.and.right" : "dot.radiowaves.up.forward")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(feed.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text([feed.kind, "\(feed.items.count)", feed.author].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if feed.items.count > 3 {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass").font(.system(size: 9.5)).foregroundStyle(.secondary)
                            TextField(String(localized: "Filter"), text: $query)
                                .textFieldStyle(.plain).font(.caption2)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .frame(maxWidth: 115)
                        .background(.primary.opacity(colorScheme == .dark ? 0.08 : 0.045), in: Capsule())
                    }
                }

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(filtered.prefix(50)) { item in
                            let isOpen = expandedItemID == item.id
                            VStack(alignment: .leading, spacing: 5) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                        expandedItemID = isOpen ? nil : item.id
                                    }
                                    hapticTick += 1
                                } label: {
                                    HStack(alignment: .top, spacing: 8) {
                                        VStack(alignment: .leading, spacing: 2.5) {
                                            Text(item.title)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .multilineTextAlignment(.leading)
                                                .lineLimit(isOpen ? 4 : 1)
                                            if !item.pubDate.isEmpty {
                                                Text(item.pubDate)
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.tertiary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer(minLength: 4)
                                        if !item.durationText.isEmpty {
                                            Text(item.durationText)
                                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                                .foregroundStyle(pCol)
                                                .padding(.horizontal, 6.5).padding(.vertical, 2)
                                                .background(pCol.opacity(0.14), in: Capsule())
                                        }
                                        if item.enclosureURL != nil && item.durationText.isEmpty {
                                            Image(systemName: "headphones")
                                                .font(.system(size: 10))
                                                .foregroundStyle(pCol)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if isOpen {
                                    if !item.summary.isEmpty {
                                        Text(item.summary)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineSpacing(2)
                                    }
                                    let copyTarget = item.enclosureURL ?? (item.link.isEmpty ? "\(item.title)\n\(item.summary)" : item.link)
                                    Button {
                                        onCopyText(copyTarget)
                                        copiedItemID = item.id
                                        hapticTick += 1
                                        Task { try? await Task.sleep(for: .seconds(1.2)); copiedItemID = nil }
                                    } label: {
                                        Label(copiedItemID == item.id ? String(localized: "Copied") : String(localized: "Copy Link"), systemImage: copiedItemID == item.id ? "checkmark" : "link")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(copiedItemID == item.id ? .green : pCol)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.primary.opacity(colorScheme == .dark ? 0.06 : 0.032), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                    }
                }
                .frame(maxHeight: isCompact ? 175 : 210)
            } else {
                Label(String(localized: "Preview unavailable for this RSS / Atom feed."), systemImage: "dot.radiowaves.up.forward")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .sensoryFeedback(.selection, trigger: hapticTick)
        .task(id: url) {
            isLoading = true
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) {
                StudioParsedRSSFeed.inspect(url: target)
            }.value
            feed = loaded
            if loaded?.isPodcast == true {
                onAccentChanged(Color(red: 0.56, green: 0.28, blue: 0.94), .pink)
            } else {
                onAccentChanged(Color(red: 0.96, green: 0.48, blue: 0.14), .yellow)
            }
            isLoading = false
        }
    }
}
