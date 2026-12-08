import Accelerate
import AppIntents
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreText
import CoreVideo
import Foundation
import ImageIO
import NaturalLanguage
import PDFKit
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Quantum Apple Framework Studio Engines
// Audio-to-MIDI Transcriber & Studio Synth (.mid / .m4a), Accelerate STFT Vocal/Karaoke Stem Isolator,
// AVAudioEnvironmentNode 3D Spatial HRTF Audio, Vision 2.5D Neural Depth-Parallax Cinema & Wipe Video (.mp4),
// CoreText Font Specimen Studio (.ttf/.otf -> .html), and NLEmbedding + FoundationModels Multi-Doc Citation Matrix (.html).

nonisolated enum StudioQuantumEngineError: LocalizedError {
    case unsupportedInput
    case audioAnalysisFailed
    case midiParseFailed
    case midiSynthesisFailed
    case stemSeparationFailed
    case spatialAudioFailed
    case parallaxRenderFailed
    case fontParseFailed
    case emptyDocumentCorpus

    var errorDescription: String? {
        switch self {
        case .unsupportedInput:
            String(localized: "Attach a supported file to run this Studio workflow.")
        case .audioAnalysisFailed:
            String(localized: "Could not analyze pitch and harmony from the attached audio.")
        case .midiParseFailed:
            String(localized: "Could not parse a valid Standard MIDI (.mid) file.")
        case .midiSynthesisFailed:
            String(localized: "Could not render studio audio from the MIDI score.")
        case .stemSeparationFailed:
            String(localized: "Could not separate vocals and instrumental stems from this audio.")
        case .spatialAudioFailed:
            String(localized: "Could not render 3D spatial binaural audio.")
        case .parallaxRenderFailed:
            String(localized: "Could not render the 2.5D depth-parallax motion video.")
        case .fontParseFailed:
            String(localized: "Could not inspect the attached font file via CoreText.")
        case .emptyDocumentCorpus:
            String(localized: "No readable text content was found across the attached documents.")
        }
    }
}

#if canImport(FoundationModels)
@Generable(description: "Editorial typography showcase copy and pairing guidance for a font specimen.")
fileprivate struct GenerableFontSpecimenEditorial {
    @Guide(description: "Evocative 4-8 word display specimen headline showcasing the font's voice.")
    var heroHeadline: String

    @Guide(description: "2-sentence editorial design critique describing the font's personality and ideal use cases.")
    var designNote: String

    @Guide(description: "Recommended companion typeface pairing name and 1-sentence reason.")
    var pairingAdvice: String

    @Guide(description: "3 concise practical UI/editorial usage tags (e.g. 'Editorial Display', 'SwiftUI Hero', 'Brand Identity').")
    var usageTags: [String]
}

@Generable(description: "A single cross-document consensus or conflict finding with source citations.")
fileprivate struct GenerableResearchFinding {
    @Guide(description: "Finding classification.", .anyOf(["consensus", "conflict", "insight"]))
    var kind: String

    @Guide(description: "Crisp finding headline (5-12 words).")
    var headline: String

    @Guide(description: "1-2 sentence synthesis explaining what the sources agree or disagree on.")
    var detail: String

    @Guide(description: "Exact source filenames referenced (1-3 names).")
    var sources: [String]
}

@Generable(description: "A comparative matrix row comparing a single dimension across documents.")
fileprivate struct GenerableResearchMatrixRow {
    @Guide(description: "Comparison topic or dimension (2-5 words).")
    var dimension: String

    @Guide(description: "Concise value or stance for each source in order (format 'Source: stance').")
    var entries: [String]
}

@Generable(description: "Cited multi-document research synthesis comparing findings, consensus, and contradictions.")
fileprivate struct GenerableResearchMatrix {
    @Guide(description: "Clear executive research brief title (4-9 words).")
    var title: String

    @Guide(description: "2-sentence executive synthesis across all documents.")
    var executiveSummary: String

    @Guide(description: "5 to 8 cross-document findings covering consensus, conflicts, and unique insights.")
    var findings: [GenerableResearchFinding]

    @Guide(description: "4 to 6 structured comparison matrix rows across the attached documents.")
    var matrixRows: [GenerableResearchMatrixRow]
}
#endif

// MARK: - Shared Standard MIDI File (.mid) Model & Binary Parser

nonisolated struct StudioParsedMIDINote: Identifiable, Sendable, Hashable {
    let id: Int
    let noteNumber: Int // 0...127
    let velocity: Int   // 1...127
    let startSeconds: Double
    let durationSeconds: Double
    let trackIndex: Int

    var endSeconds: Double { startSeconds + durationSeconds }

    var pitchName: String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let octave = (noteNumber / 12) - 1
        return "\(names[noteNumber % 12])\(octave)"
    }
}

nonisolated struct StudioParsedMIDIFile: Sendable {
    let title: String
    let bpm: Int
    let keySignature: String
    let durationSeconds: Double
    let minNote: Int
    let maxNote: Int
    let trackCount: Int
    let notes: [StudioParsedMIDINote]
    let chordProgression: [String]

    static func parse(url: URL) -> StudioParsedMIDIFile? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count >= 14 else { return nil }
        return parse(data: data, fallbackTitle: url.deletingPathExtension().lastPathComponent)
    }

    static func parse(data: Data, fallbackTitle: String = "MIDI Score") -> StudioParsedMIDIFile? {
        let bytes = [UInt8](data)
        guard bytes.count >= 14,
              bytes[0] == 0x4D, bytes[1] == 0x54, bytes[2] == 0x68, bytes[3] == 0x64 else {
            return nil // Missing "MThd"
        }

        func readUInt32(_ idx: Int) -> Int {
            guard idx + 3 < bytes.count else { return 0 }
            return (Int(bytes[idx]) << 24) | (Int(bytes[idx + 1]) << 16) | (Int(bytes[idx + 2]) << 8) | Int(bytes[idx + 3])
        }
        func readUInt16(_ idx: Int) -> Int {
            guard idx + 1 < bytes.count else { return 0 }
            return (Int(bytes[idx]) << 8) | Int(bytes[idx + 1])
        }
        func readVLQ(_ cursor: inout Int, limit: Int) -> Int {
            var value = 0
            var count = 0
            while cursor < limit && count < 4 {
                let b = bytes[cursor]
                cursor += 1
                value = (value << 7) | Int(b & 0x7F)
                count += 1
                if (b & 0x80) == 0 { break }
            }
            return value
        }

        let headerLen = readUInt32(4)
        let declaredTracks = max(1, readUInt16(10))
        let rawDivision = readUInt16(12)
        let ticksPerQuarter = max(24, (rawDivision & 0x8000) == 0 ? rawDivision : 480)

        struct RawNote {
            let note: Int
            let velocity: Int
            let startTick: Int
            let endTick: Int
            let track: Int
        }
        struct TempoEvent {
            let tick: Int
            let microsecondsPerQuarter: Int
        }

        var tempoEvents: [TempoEvent] = [TempoEvent(tick: 0, microsecondsPerQuarter: 500_000)]
        var rawNotes: [RawNote] = []
        var trackTitle: String? = nil
        var parsedKeySignature: String? = nil
        var cursor = 8 + headerLen
        var trackIdx = 0

        while cursor + 8 <= bytes.count && trackIdx < max(declaredTracks, 32) {
            let isMTrk = bytes[cursor] == 0x4D && bytes[cursor + 1] == 0x54 && bytes[cursor + 2] == 0x72 && bytes[cursor + 3] == 0x6B
            let chunkLen = readUInt32(cursor + 4)
            cursor += 8
            let chunkEnd = min(bytes.count, cursor + max(0, chunkLen))
            if !isMTrk {
                cursor = chunkEnd
                continue
            }

            var tick = 0
            var runningStatus: UInt8 = 0
            var activeNotes: [Int: (startTick: Int, velocity: Int)] = [:]

            while cursor < chunkEnd {
                let delta = readVLQ(&cursor, limit: chunkEnd)
                tick += delta
                guard cursor < chunkEnd else { break }

                var status = bytes[cursor]
                if (status & 0x80) != 0 {
                    cursor += 1
                    if status < 0xF0 {
                        runningStatus = status
                    }
                } else {
                    status = runningStatus
                }

                if status == 0xFF {
                    // Meta event
                    guard cursor < chunkEnd else { break }
                    let metaType = bytes[cursor]
                    cursor += 1
                    let metaLen = readVLQ(&cursor, limit: chunkEnd)
                    let metaEnd = min(chunkEnd, cursor + metaLen)
                    if metaType == 0x51 && metaLen >= 3 && cursor + 2 < metaEnd {
                        let uspq = (Int(bytes[cursor]) << 16) | (Int(bytes[cursor + 1]) << 8) | Int(bytes[cursor + 2])
                        if uspq > 50_000 && uspq < 3_000_000 {
                            tempoEvents.append(TempoEvent(tick: tick, microsecondsPerQuarter: uspq))
                        }
                    } else if metaType == 0x03 && trackTitle == nil && metaEnd > cursor {
                        let sub = Data(bytes[cursor..<metaEnd])
                        if let name = String(data: sub, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                            trackTitle = name
                        }
                    } else if metaType == 0x59 && metaLen >= 2 && cursor + 1 < metaEnd {
                        let sf = Int(Int8(bitPattern: bytes[cursor]))
                        let mi = bytes[cursor + 1]
                        parsedKeySignature = Self.keySignatureName(sharpsFlats: sf, isMinor: mi == 1)
                    }
                    cursor = metaEnd
                } else if status == 0xF0 || status == 0xF7 {
                    let sysLen = readVLQ(&cursor, limit: chunkEnd)
                    cursor = min(chunkEnd, cursor + sysLen)
                } else {
                    let eventType = status & 0xF0
                    let channel = Int(status & 0x0F)
                    let dataByteCount: Int = (eventType == 0xC0 || eventType == 0xD0) ? 1 : 2
                    guard cursor + dataByteCount <= chunkEnd else { break }
                    let d1 = Int(bytes[cursor])
                    let d2 = dataByteCount == 2 ? Int(bytes[cursor + 1]) : 0
                    cursor += dataByteCount

                    let key = (channel << 8) | d1
                    if eventType == 0x90 && d2 > 0 {
                        if let prev = activeNotes[key] {
                            rawNotes.append(RawNote(note: d1, velocity: prev.velocity, startTick: prev.startTick, endTick: max(prev.startTick + 1, tick), track: trackIdx))
                        }
                        activeNotes[key] = (tick, d2)
                    } else if eventType == 0x80 || (eventType == 0x90 && d2 == 0) {
                        if let prev = activeNotes.removeValue(forKey: key) {
                            rawNotes.append(RawNote(note: d1, velocity: prev.velocity, startTick: prev.startTick, endTick: max(prev.startTick + 1, tick), track: trackIdx))
                        }
                    }
                }
            }

            // Close any dangling notes at track end
            for (key, prev) in activeNotes {
                let noteNum = key & 0x7F
                rawNotes.append(RawNote(note: noteNum, velocity: prev.velocity, startTick: prev.startTick, endTick: max(prev.startTick + ticksPerQuarter / 2, tick), track: trackIdx))
            }

            cursor = chunkEnd
            trackIdx += 1
        }

        tempoEvents.sort { $0.tick < $1.tick }
        let primaryUSPQ = tempoEvents.first(where: { $0.tick == 0 })?.microsecondsPerQuarter ?? tempoEvents.first?.microsecondsPerQuarter ?? 500_000
        let primaryBPM = max(40, min(240, Int((60_000_000.0 / Double(primaryUSPQ)).rounded())))

        func tickToSeconds(_ targetTick: Int) -> Double {
            var sec = 0.0
            var lastTick = 0
            var curUSPQ = 500_000
            for te in tempoEvents {
                if te.tick >= targetTick { break }
                if te.tick > lastTick {
                    sec += Double(te.tick - lastTick) * (Double(curUSPQ) / 1_000_000.0) / Double(ticksPerQuarter)
                    lastTick = te.tick
                }
                curUSPQ = te.microsecondsPerQuarter
            }
            if targetTick > lastTick {
                sec += Double(targetTick - lastTick) * (Double(curUSPQ) / 1_000_000.0) / Double(ticksPerQuarter)
            }
            return sec
        }

        let sortedRaw = rawNotes.sorted { $0.startTick < $1.startTick }
        var parsedNotes: [StudioParsedMIDINote] = []
        parsedNotes.reserveCapacity(min(sortedRaw.count, 4000))
        var maxEnd = 0.0
        var minN = 127
        var maxN = 0
        var pcWeights = [Double](repeating: 0, count: 12)

        for (i, rn) in sortedRaw.prefix(4000).enumerated() {
            let s = tickToSeconds(rn.startTick)
            let e = tickToSeconds(rn.endTick)
            let dur = max(0.05, e - s)
            parsedNotes.append(StudioParsedMIDINote(
                id: i,
                noteNumber: max(0, min(127, rn.note)),
                velocity: max(1, min(127, rn.velocity)),
                startSeconds: s,
                durationSeconds: dur,
                trackIndex: rn.track
            ))
            maxEnd = max(maxEnd, s + dur)
            minN = min(minN, rn.note)
            maxN = max(maxN, rn.note)
            pcWeights[rn.note % 12] += dur * Double(rn.velocity)
        }

        guard !parsedNotes.isEmpty else { return nil }

        let inferredKey = parsedKeySignature ?? StudioQuantumAppleEngines.estimateKeyFromChroma(pcWeights)
        let chords = Self.inferChordProgression(from: parsedNotes, bpm: primaryBPM)

        return StudioParsedMIDIFile(
            title: trackTitle ?? fallbackTitle,
            bpm: primaryBPM,
            keySignature: inferredKey,
            durationSeconds: max(0.5, maxEnd),
            minNote: max(21, minN - 2),
            maxNote: min(108, maxN + 2),
            trackCount: max(1, trackIdx),
            notes: parsedNotes,
            chordProgression: chords
        )
    }

    private static func keySignatureName(sharpsFlats: Int, isMinor: Bool) -> String {
        let majorKeys: [Int: String] = [
            -7: "Cb Major", -6: "Gb Major", -5: "Db Major", -4: "Ab Major", -3: "Eb Major", -2: "Bb Major", -1: "F Major",
            0: "C Major", 1: "G Major", 2: "D Major", 3: "A Major", 4: "E Major", 5: "B Major", 6: "F# Major", 7: "C# Major"
        ]
        let minorKeys: [Int: String] = [
            -7: "Ab Minor", -6: "Eb Minor", -5: "Bb Minor", -4: "F Minor", -3: "C Minor", -2: "G Minor", -1: "D Minor",
            0: "A Minor", 1: "E Minor", 2: "B Minor", 3: "F# Minor", 4: "C# Minor", 5: "G# Minor", 6: "D# Minor", 7: "A# Minor"
        ]
        return isMinor ? (minorKeys[sharpsFlats] ?? "A Minor") : (majorKeys[sharpsFlats] ?? "C Major")
    }

    private static func inferChordProgression(from notes: [StudioParsedMIDINote], bpm: Int) -> [String] {
        let barSec = max(1.0, (60.0 / Double(max(40, bpm))) * 4.0)
        let maxTime = notes.map(\.endSeconds).max() ?? 0
        let barCount = min(16, max(1, Int(ceil(maxTime / barSec))))
        var progression: [String] = []
        for bar in 0..<barCount {
            let t0 = Double(bar) * barSec
            let t1 = t0 + barSec
            var chroma = [Double](repeating: 0, count: 12)
            for n in notes where n.endSeconds > t0 && n.startSeconds < t1 {
                let overlap = min(n.endSeconds, t1) - max(n.startSeconds, t0)
                if overlap > 0 {
                    chroma[n.noteNumber % 12] += overlap * Double(n.velocity)
                }
            }
            if chroma.reduce(0, +) > 0, let chord = StudioQuantumAppleEngines.matchTriadChord(chroma: chroma) {
                if progression.last != chord {
                    progression.append(chord)
                }
            }
            if progression.count >= 8 { break }
        }
        return progression
    }
}

// MARK: - Shared CoreText Font Specimen Model (.ttf / .otf / .ttc)

nonisolated struct StudioParsedFontSpecimen: Sendable {
    let displayName: String
    let familyName: String
    let styleName: String
    let postScriptName: String
    let glyphCount: Int
    let ascent: Double
    let descent: Double
    let leading: Double
    let capHeight: Double
    let xHeight: Double
    let unitsPerEm: Int
    let isMonospace: Bool
    let isBold: Bool
    let isItalic: Bool
    let supportedScripts: [String]
    let sampleGlyphs: [String]

    static func parse(url: URL) -> StudioParsedFontSpecimen? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  let desc = descriptors.first else {
                return nil
            }
            let ctFont = CTFontCreateWithFontDescriptor(desc, 48.0, nil)
            let displayName = (CTFontCopyDisplayName(ctFont) as String?) ?? url.deletingPathExtension().lastPathComponent
            let familyName = (CTFontCopyFamilyName(ctFont) as String?) ?? displayName
            let postScriptName = (CTFontCopyPostScriptName(ctFont) as String?) ?? displayName
            let styleAttr = (CTFontCopyAttribute(ctFont, kCTFontStyleNameAttribute) as? String) ?? "Regular"
            let glyphCount = Int(CTFontGetGlyphCount(ctFont))
            let traits = CTFontGetSymbolicTraits(ctFont)
            let isMono = traits.contains(.traitMonoSpace)
            let isBold = traits.contains(.traitBold)
            let isItalic = traits.contains(.traitItalic)

            let charSet = CTFontCopyCharacterSet(ctFont) as CharacterSet
            var scripts: [String] = []
            if charSet.contains("A") && charSet.contains("z") { scripts.append("Latin") }
            if charSet.contains("가") && charSet.contains("한") { scripts.append("Hangul") }
            if charSet.contains("あ") || charSet.contains("ア") { scripts.append("Kana") }
            if charSet.contains("中") || charSet.contains("文") { scripts.append("CJK") }
            if charSet.contains("Ω") || charSet.contains("α") { scripts.append("Greek") }
            if charSet.contains("Д") || charSet.contains("Ж") { scripts.append("Cyrillic") }
            if charSet.contains("€") || charSet.contains("₩") || charSet.contains("¥") { scripts.append("Currency") }

            let candidateChars = Array("AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVvWwXxYyZz0123456789&@#%$€₩¥?!*+—§©®™가나다한글あいう漢字")
            var glyphs: [String] = []
            for ch in candidateChars {
                if let scalar = ch.unicodeScalars.first, charSet.contains(scalar) {
                    glyphs.append(String(ch))
                    if glyphs.count >= 48 { break }
                }
            }

            return StudioParsedFontSpecimen(
                displayName: displayName,
                familyName: familyName,
                styleName: styleAttr,
                postScriptName: postScriptName,
                glyphCount: glyphCount,
                ascent: Double(CTFontGetAscent(ctFont)),
                descent: Double(abs(CTFontGetDescent(ctFont))),
                leading: Double(CTFontGetLeading(ctFont)),
                capHeight: Double(CTFontGetCapHeight(ctFont)),
                xHeight: Double(CTFontGetXHeight(ctFont)),
                unitsPerEm: Int(CTFontGetUnitsPerEm(ctFont)),
                isMonospace: isMono,
                isBold: isBold,
                isItalic: isItalic,
                supportedScripts: scripts.isEmpty ? ["Latin"] : scripts,
                sampleGlyphs: glyphs
            )
        }
    }
}

// MARK: - Deep Pre-Typing Probers & Quantum Engines

nonisolated enum StudioQuantumAppleEngines {

    struct AudioMusicologyProfile: Sendable {
        var estimatedMusicalKey: String? = nil
        var isMelodicMusic: Bool = false
        var hasCenterPannedVocals: Bool = false
        var spectralWarmth: Double = 0.5 // 0 = bright/crisp, 1 = warm/deep
    }

    struct FontFileProbeProfile: Sendable {
        let familyName: String
        let styleName: String
        let glyphCount: Int
    }

    struct MIDIFileProbeProfile: Sendable {
        let noteCount: Int
        let bpm: Int
        let keySignature: String
    }

    /// Probes musical key (Krumhansl-Schmuckler chromagram), stereo Mid/Side center-vocal dominance,
    /// and spectral warmth using Accelerate vDSP in ~40ms on an audio sample window.
    static func probeAudioMusicologyAndStemProfile(url: URL) async -> AudioMusicologyProfile {
        await SecurityScopedResourceAccess.withAccess(to: url) {
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                return AudioMusicologyProfile()
            }
            let rawDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard rawDur.isFinite, rawDur > 1.0 else { return AudioMusicologyProfile() }

            let sampleRate = 22_050.0
            let startSec = rawDur > 14 ? min(rawDur * 0.22, 18.0) : 0.0
            let probeDur = min(10.0, max(1.5, rawDur - startSec))
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { return AudioMusicologyProfile() }
            reader.add(output)
            reader.timeRange = CMTimeRange(
                start: CMTime(seconds: startSec, preferredTimescale: 600),
                duration: CMTime(seconds: probeDur, preferredTimescale: 600)
            )
            guard reader.startReading() else { return AudioMusicologyProfile() }

            var interleaved: [Float] = []
            interleaved.reserveCapacity(Int(sampleRate * probeDur * 2))
            while let sb = output.copyNextSampleBuffer() {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    let count = len / MemoryLayout<Float>.size
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    interleaved.append(contentsOf: chunk)
                }
            }
            reader.cancelReading()

            let frameCount = interleaved.count / 2
            guard frameCount >= 4096 else { return AudioMusicologyProfile() }

            var mid = [Float](repeating: 0, count: frameCount)
            var side = [Float](repeating: 0, count: frameCount)
            var midEnergy: Double = 0
            var sideEnergy: Double = 0
            for i in 0..<frameCount {
                let l = interleaved[i * 2]
                let r = interleaved[i * 2 + 1]
                let m = (l + r) * 0.5
                let s = (l - r) * 0.5
                mid[i] = m
                side[i] = s
                midEnergy += Double(m * m)
                sideEnergy += Double(s * s)
            }
            let totalStereo = midEnergy + sideEnergy
            guard totalStereo > 1e-7 else { return AudioMusicologyProfile() }
            let sideRatio = sideEnergy / totalStereo

            // 2048-pt FFT chromagram + spectral centroid via Accelerate vDSP
            let fftSize = 2048
            let halfN = fftSize / 2
            let log2n = vDSP_Length(log2(Double(fftSize)))
            guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
                return AudioMusicologyProfile()
            }
            defer { vDSP_destroy_fftsetup(fftSetup) }

            var window = [Float](repeating: 0, count: fftSize)
            vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

            var chroma = [Double](repeating: 0, count: 12)
            var vocalBandMid: Double = 0
            var vocalBandSide: Double = 0
            var weightedFreqSum: Double = 0
            var magTotalSum: Double = 0
            var peakDominanceSum: Double = 0
            var framesAnalyzed = 0

            var realBuf = [Float](repeating: 0, count: halfN)
            var imagBuf = [Float](repeating: 0, count: halfN)
            var mags = [Float](repeating: 0, count: halfN)

            let hop = 2048
            var offset = 0
            while offset + fftSize <= frameCount && framesAnalyzed < 45 {
                var windowed = [Float](repeating: 0, count: fftSize)
                vDSP_vmul(Array(mid[offset..<(offset + fftSize)]), 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
                realBuf.withUnsafeMutableBufferPointer { rPtr in
                    imagBuf.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        windowed.withUnsafeBytes { raw in
                            raw.bindMemory(to: DSPComplex.self).baseAddress.map { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfN))
                    }
                }

                // Side vocal band energy for stem separability estimation
                var sideWin = [Float](repeating: 0, count: fftSize)
                vDSP_vmul(Array(side[offset..<(offset + fftSize)]), 1, window, 1, &sideWin, 1, vDSP_Length(fftSize))
                var sMags = [Float](repeating: 0, count: halfN)
                realBuf.withUnsafeMutableBufferPointer { rPtr in
                    imagBuf.withUnsafeMutableBufferPointer { iPtr in
                        var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                        sideWin.withUnsafeBytes { raw in
                            raw.bindMemory(to: DSPComplex.self).baseAddress.map { cPtr in
                                vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                            }
                        }
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                        vDSP_zvmags(&split, 1, &sMags, 1, vDSP_Length(halfN))
                    }
                }

                var framePeak: Double = 0
                var frameMean: Double = 0
                for bin in 4..<halfN {
                    let freq = Double(bin) * sampleRate / Double(fftSize)
                    let power = Double(mags[bin])
                    let amp = sqrt(max(0, power))
                    weightedFreqSum += freq * amp
                    magTotalSum += amp
                    if freq >= 240 && freq <= 3_400 {
                        vocalBandMid += power
                        vocalBandSide += Double(sMags[bin])
                    }
                    if freq >= 80 && freq <= 2_400 {
                        let midiFloat = 69.0 + 12.0 * log2(freq / 440.0)
                        let pc = ((Int(midiFloat.rounded()) % 12) + 12) % 12
                        chroma[pc] += amp
                        framePeak = max(framePeak, amp)
                        frameMean += amp
                    }
                }
                if frameMean > 1e-6 {
                    peakDominanceSum += framePeak / (frameMean / 220.0)
                }
                framesAnalyzed += 1
                offset += hop
            }

            guard framesAnalyzed > 0 else { return AudioMusicologyProfile() }
            let centroidHz = magTotalSum > 0 ? (weightedFreqSum / magTotalSum) : 1400
            let warmth = min(1.0, max(0.0, 1.0 - ((centroidHz - 600.0) / 3_200.0)))
            let avgTonality = peakDominanceSum / Double(framesAnalyzed)
            let isMelodic = avgTonality >= 4.2 && chroma.reduce(0, +) > 1e-3
            let vocalTotal = vocalBandMid + vocalBandSide
            let vocalMidShare = vocalTotal > 1e-7 ? (vocalBandMid / vocalTotal) : 0
            // True stereo music mix with prominent center vocals: stereo side exists (>6%) AND vocal band is strongly centered (>58%)
            let hasCenterVocals = sideRatio >= 0.05 && sideRatio <= 0.60 && vocalMidShare >= 0.56
            let keyName = isMelodic ? estimateKeyFromChroma(chroma) : nil

            return AudioMusicologyProfile(
                estimatedMusicalKey: keyName,
                isMelodicMusic: isMelodic,
                hasCenterPannedVocals: hasCenterVocals,
                spectralWarmth: warmth
            )
        }
    }

    static func probeFontFileProfile(url: URL) -> FontFileProbeProfile? {
        guard let parsed = StudioParsedFontSpecimen.parse(url: url) else { return nil }
        return FontFileProbeProfile(familyName: parsed.familyName, styleName: parsed.styleName, glyphCount: parsed.glyphCount)
    }

    static func probeMIDIFileProfile(url: URL) -> MIDIFileProbeProfile? {
        guard let parsed = StudioParsedMIDIFile.parse(url: url) else { return nil }
        return MIDIFileProbeProfile(noteCount: parsed.notes.count, bpm: parsed.bpm, keySignature: parsed.keySignature)
    }

    static func probeCameraLensSummary(props: [CFString: Any]?) -> String? {
        guard let props else { return nil }
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        var parts: [String] = []
        if let model = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !model.isEmpty {
            parts.append(String(model.prefix(24)))
        }
        if let fl = exif?[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double, fl > 0 {
            parts.append("\(Int(fl.rounded()))mm")
        } else if let fl = exif?[kCGImagePropertyExifFocalLength] as? Double, fl > 0 {
            parts.append("\(Int(fl.rounded()))mm")
        }
        if let fnum = exif?[kCGImagePropertyExifFNumber] as? Double, fnum > 0 {
            parts.append(String(format: "f/%.1f", fnum))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - Music Theory Helpers (Krumhansl-Schmuckler Key & Triad Matcher)

    static func estimateKeyFromChroma(_ chroma: [Double]) -> String {
        guard chroma.count == 12 else { return "C Major" }
        let majorProfile = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
        let minorProfile = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
        let noteNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]

        func pearson(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / 12.0
            let mb = b.reduce(0, +) / 12.0
            var num = 0.0, da = 0.0, db = 0.0
            for i in 0..<12 {
                let xa = a[i] - ma
                let xb = b[i] - mb
                num += xa * xb
                da += xa * xa
                db += xb * xb
            }
            let denom = sqrt(da * db)
            return denom > 1e-9 ? num / denom : -1
        }

        var bestName = "C Major"
        var bestScore = -Double.infinity
        for root in 0..<12 {
            let rotated = (0..<12).map { chroma[($0 + root) % 12] }
            let majScore = pearson(rotated, majorProfile)
            if majScore > bestScore {
                bestScore = majScore
                bestName = "\(noteNames[root]) Major"
            }
            let minScore = pearson(rotated, minorProfile)
            if minScore > bestScore {
                bestScore = minScore
                bestName = "\(noteNames[root]) Minor"
            }
        }
        return bestName
    }

    static func matchTriadChord(chroma: [Double]) -> String? {
        guard chroma.count == 12 else { return nil }
        let sum = chroma.reduce(0, +)
        guard sum > 1e-6 else { return nil }
        let norm = chroma.map { $0 / sum }
        let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
        var bestChord = "C"
        var bestScore = -Double.infinity
        for root in 0..<12 {
            let maj = norm[root] * 1.2 + norm[(root + 4) % 12] + norm[(root + 7) % 12] * 0.9
            if maj > bestScore {
                bestScore = maj
                bestChord = names[root]
            }
            let min = norm[root] * 1.2 + norm[(root + 3) % 12] + norm[(root + 7) % 12] * 0.9
            if min > bestScore {
                bestScore = min
                bestChord = "\(names[root])m"
            }
        }
        return bestChord
    }

    // MARK: - 186. On-Device Audio-to-MIDI Melody & Chord Transcriber (.mid)

    static func transcribeAudioToMIDI(
        _ files: [IntentFile],
        maxDurationSeconds: Double = 60.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, bpm: Int, keyName: String, noteCount: Int, chords: [String]) {
        guard let mediaFile = files.first(where: { StudioWorkspaceModel.isAudioFile($0) || StudioWorkspaceModel.isVideoFile($0) }) ?? files.first else {
            throw StudioQuantumEngineError.unsupportedInput
        }
        onSubProgress?(0.08)
        let src = try materialize(mediaFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: mediaFile.filename, fallback: "Melody")
        let beatProfile = await StudioUltraAppleEngines.probeAudioBeatProfile(url: src.url)
        let detectedBPM = beatProfile.estimatedBPM > 0 ? beatProfile.estimatedBPM : 120
        onSubProgress?(0.20)

        let sampleRate = 22_050.0
        let pcmData: [Float] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let rawDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard rawDur.isFinite, rawDur > 0.4 else { throw StudioQuantumEngineError.audioAnalysisFailed }
            let clipDur = min(rawDur, maxDurationSeconds)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                throw StudioQuantumEngineError.audioAnalysisFailed
            }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sampleRate,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { throw StudioQuantumEngineError.audioAnalysisFailed }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipDur, preferredTimescale: 600))
            guard reader.startReading() else { throw StudioQuantumEngineError.audioAnalysisFailed }

            var samples: [Float] = []
            samples.reserveCapacity(Int(sampleRate * (clipDur + 0.5)))
            while let sb = output.copyNextSampleBuffer() {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    let count = len / MemoryLayout<Float>.size
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    samples.append(contentsOf: chunk)
                }
            }
            reader.cancelReading()
            return samples
        }

        guard pcmData.count >= 2048 else { throw StudioQuantumEngineError.audioAnalysisFailed }
        onSubProgress?(0.42)

        // Accelerate vDSP 2048-pt FFT Harmonic Product Spectrum + Chromagram extraction
        let fftSize = 2048
        let hopSize = 1024 // ~46.4 ms per frame
        let halfN = fftSize / 2
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw StudioQuantumEngineError.audioAnalysisFailed
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        let frameTotal = max(1, (pcmData.count - fftSize) / hopSize)
        var rawMIDI = [Int](repeating: -1, count: frameTotal)
        var frameRMS = [Float](repeating: 0, count: frameTotal)
        var frameChromas: [[Double]] = []
        frameChromas.reserveCapacity(frameTotal)
        var globalChroma = [Double](repeating: 0, count: 12)

        var realBuf = [Float](repeating: 0, count: halfN)
        var imagBuf = [Float](repeating: 0, count: halfN)
        var mags = [Float](repeating: 0, count: halfN)

        var maxRMS: Float = 1e-6
        for f in 0..<frameTotal {
            let start = f * hopSize
            var rms: Float = 0
            pcmData.withUnsafeBufferPointer { buf in
                vDSP_rmsqv(buf.baseAddress! + start, 1, &rms, vDSP_Length(fftSize))
            }
            frameRMS[f] = rms
            if rms > maxRMS { maxRMS = rms }
        }
        let rmsGate = max(0.008, maxRMS * 0.14)

        for f in 0..<frameTotal {
            let start = f * hopSize
            var chroma = [Double](repeating: 0, count: 12)
            if frameRMS[f] < rmsGate {
                frameChromas.append(chroma)
                continue
            }

            var windowed = [Float](repeating: 0, count: fftSize)
            pcmData.withUnsafeBufferPointer { buf in
                vDSP_vmul(buf.baseAddress! + start, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))
            }
            realBuf.withUnsafeMutableBufferPointer { rPtr in
                imagBuf.withUnsafeMutableBufferPointer { iPtr in
                    var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                    windowed.withUnsafeBytes { raw in
                        raw.bindMemory(to: DSPComplex.self).baseAddress.map { cPtr in
                            vDSP_ctoz(cPtr, 2, &split, 1, vDSP_Length(halfN))
                        }
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(halfN))
                }
            }

            // Convert power -> magnitude
            var amp = [Float](repeating: 0, count: halfN)
            var count32 = Int32(halfN)
            vvsqrtf(&amp, mags, &count32)

            // Chromagram accumulation (80 Hz - 2400 Hz)
            for bin in 7..<min(halfN, 230) {
                let freq = Double(bin) * sampleRate / Double(fftSize)
                let midiVal = 69.0 + 12.0 * log2(freq / 440.0)
                let pc = ((Int(midiVal.rounded()) % 12) + 12) % 12
                let w = Double(amp[bin])
                chroma[pc] += w
                globalChroma[pc] += w
            }
            frameChromas.append(chroma)

            // Harmonic Product Spectrum (order 3) in fundamental pitch band (95 Hz - 1100 Hz)
            let minBin = max(8, Int((95.0 * Double(fftSize) / sampleRate).rounded()))
            let maxBin = min(halfN / 3 - 2, Int((1100.0 * Double(fftSize) / sampleRate).rounded()))
            var bestBin = -1
            var bestHPS: Float = 0
            for bin in minBin...maxBin {
                let hps = amp[bin] * amp[bin * 2] * amp[bin * 3]
                if hps > bestHPS {
                    bestHPS = hps
                    bestBin = bin
                }
            }

            if bestBin > minBin && bestBin < maxBin && bestHPS > 1e-4 {
                // Parabolic interpolation around peak bin for sub-bin frequency accuracy
                let alpha = Double(amp[bestBin - 1])
                let beta = Double(amp[bestBin])
                let gamma = Double(amp[bestBin + 1])
                let denom = (alpha - 2.0 * beta + gamma)
                let shift = abs(denom) > 1e-9 ? 0.5 * (alpha - gamma) / denom : 0.0
                let refinedFreq = (Double(bestBin) + max(-0.5, min(0.5, shift))) * sampleRate / Double(fftSize)
                if refinedFreq >= 85 && refinedFreq <= 1400 {
                    let midiNote = Int((69.0 + 12.0 * log2(refinedFreq / 440.0)).rounded())
                    if midiNote >= 36 && midiNote <= 88 {
                        rawMIDI[f] = midiNote
                    }
                }
            }
        }

        onSubProgress?(0.68)

        // 3-frame median smoothing to remove pitch glitches
        var smoothedMIDI = rawMIDI
        if frameTotal >= 3 {
            for i in 1..<(frameTotal - 1) {
                let triple = [rawMIDI[i - 1], rawMIDI[i], rawMIDI[i + 1]].filter { $0 >= 0 }.sorted()
                if triple.count >= 2 {
                    smoothedMIDI[i] = triple[triple.count / 2]
                } else {
                    smoothedMIDI[i] = -1
                }
            }
        }

        let keyName = estimateKeyFromChroma(globalChroma)
        let ticksPerQuarter = 480
        let secPerFrame = Double(hopSize) / sampleRate
        let ticksPerSecond = Double(ticksPerQuarter) * Double(detectedBPM) / 60.0
        let gridTicks = ticksPerQuarter / 4 // 1/16th note quantization

        struct QuantizedNote {
            let note: Int
            let velocity: Int
            let startTick: Int
            let endTick: Int
        }

        var melodyNotes: [QuantizedNote] = []
        var activePitch = -1
        var activeStartFrame = 0
        var activeMaxRMS: Float = 0

        func flushNote(endFrame: Int) {
            guard activePitch >= 36 else { return }
            let frameSpan = endFrame - activeStartFrame
            guard frameSpan >= 2 else { return } // Ignore <90ms micro-glitches
            let sTick = max(0, Int(((Double(activeStartFrame) * secPerFrame * ticksPerSecond) / Double(gridTicks)).rounded()) * gridTicks)
            let rawETick = Int(((Double(endFrame) * secPerFrame * ticksPerSecond) / Double(gridTicks)).rounded()) * gridTicks
            let eTick = max(sTick + gridTicks, rawETick)
            let vel = max(52, min(116, Int((Double(activeMaxRMS / maxRMS) * 76.0 + 44.0).rounded())))
            melodyNotes.append(QuantizedNote(note: activePitch, velocity: vel, startTick: sTick, endTick: eTick))
        }

        for f in 0..<frameTotal {
            let p = smoothedMIDI[f]
            let isOnsetJump = f > 0 && frameRMS[f] > frameRMS[f - 1] * 1.55 && (f - activeStartFrame) >= 3
            if p != activePitch || isOnsetJump {
                flushNote(endFrame: f)
                activePitch = p
                activeStartFrame = f
                activeMaxRMS = frameRMS[f]
            } else {
                activeMaxRMS = max(activeMaxRMS, frameRMS[f])
            }
        }
        flushNote(endFrame: frameTotal)

        // Derive chord progression (1 chord per bar of 4 beats)
        let barSec = (60.0 / Double(detectedBPM)) * 4.0
        let totalSec = Double(frameTotal) * secPerFrame
        let barCount = max(1, min(32, Int(ceil(totalSec / barSec))))
        var chordLabels: [String] = []
        var chordNotes: [QuantizedNote] = []

        for bar in 0..<barCount {
            let f0 = max(0, Int((Double(bar) * barSec) / secPerFrame))
            let f1 = min(frameChromas.count, Int((Double(bar + 1) * barSec) / secPerFrame))
            guard f1 > f0 else { continue }
            var barChroma = [Double](repeating: 0, count: 12)
            for idx in f0..<f1 {
                for pc in 0..<12 { barChroma[pc] += frameChromas[idx][pc] }
            }
            guard barChroma.reduce(0, +) > 1e-4, let chord = matchTriadChord(chroma: barChroma) else { continue }
            if chordLabels.last != chord && chordLabels.count < 12 {
                chordLabels.append(chord)
            }
            let triad = midiTriadNotes(forChordName: chord, octaveBase: 48)
            let barStartTick = bar * ticksPerQuarter * 4
            let barEndTick = barStartTick + ticksPerQuarter * 4 - (ticksPerQuarter / 8)
            for n in triad {
                chordNotes.append(QuantizedNote(note: n, velocity: 58, startTick: barStartTick, endTick: barEndTick))
            }
        }

        // If pure percussive/sparse track yielded no melody notes, build playable chord arpeggio notes so MIDI is always musical
        if melodyNotes.isEmpty && !chordNotes.isEmpty {
            melodyNotes = chordNotes.map { QuantizedNote(note: $0.note + 12, velocity: 78, startTick: $0.startTick, endTick: $0.endTick) }
        }
        guard !melodyNotes.isEmpty || !chordNotes.isEmpty else {
            throw StudioQuantumEngineError.audioAnalysisFailed
        }

        onSubProgress?(0.85)
        let midiData = buildStandardMIDIFileData(
            title: stem,
            bpm: detectedBPM,
            keyName: keyName,
            ticksPerQuarter: ticksPerQuarter,
            melody: melodyNotes.map { ($0.note, $0.velocity, $0.startTick, $0.endTick) },
            chords: chordNotes.map { ($0.note, $0.velocity, $0.startTick, $0.endTick) }
        )

        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "\(stem)_transcribed_\(UUID().uuidString.prefix(5)).mid", directoryHint: .notDirectory)
        try midiData.write(to: destURL, options: .atomic)
        onSubProgress?(1.0)

        return (
            output: makeOutputFile(url: destURL, filename: "\(stem)_score.mid"),
            bpm: detectedBPM,
            keyName: keyName,
            noteCount: melodyNotes.count + chordNotes.count,
            chords: chordLabels
        )
    }

    private static func midiTriadNotes(forChordName chord: String, octaveBase: Int) -> [Int] {
        let isMinor = chord.hasSuffix("m")
        let rootStr = isMinor ? String(chord.dropLast()) : chord
        let map: [String: Int] = [
            "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4,
            "F": 5, "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11
        ]
        let root = map[rootStr] ?? 0
        return isMinor ? [octaveBase + root, octaveBase + root + 3, octaveBase + root + 7]
                       : [octaveBase + root, octaveBase + root + 4, octaveBase + root + 7]
    }

    private static func buildStandardMIDIFileData(
        title: String,
        bpm: Int,
        keyName: String,
        ticksPerQuarter: Int,
        melody: [(note: Int, velocity: Int, startTick: Int, endTick: Int)],
        chords: [(note: Int, velocity: Int, startTick: Int, endTick: Int)]
    ) -> Data {
        func appendVLQ(_ value: Int, to data: inout Data) {
            var v = max(0, value)
            var buf: [UInt8] = [UInt8(v & 0x7F)]
            v >>= 7
            while v > 0 {
                buf.insert(UInt8((v & 0x7F) | 0x80), at: 0)
                v >>= 7
            }
            data.append(contentsOf: buf)
        }
        func appendUInt32(_ value: Int, to data: inout Data) {
            let u = UInt32(max(0, value))
            data.append(contentsOf: [UInt8((u >> 24) & 0xFF), UInt8((u >> 16) & 0xFF), UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)])
        }
        func appendUInt16(_ value: Int, to data: inout Data) {
            let u = UInt16(max(0, value))
            data.append(contentsOf: [UInt8((u >> 8) & 0xFF), UInt8(u & 0xFF)])
        }
        func wrapTrack(_ body: Data) -> Data {
            var trk = Data([0x4D, 0x54, 0x72, 0x6B]) // "MTrk"
            appendUInt32(body.count, to: &trk)
            trk.append(body)
            return trk
        }

        // Track 0: Conductor (Title, Tempo, Key Signature)
        var t0 = Data()
        let titleBytes = Array(title.utf8.prefix(64))
        t0.append(contentsOf: [0x00, 0xFF, 0x03])
        appendVLQ(titleBytes.count, to: &t0)
        t0.append(contentsOf: titleBytes)

        let uspq = max(200_000, min(1_500_000, Int((60_000_000.0 / Double(max(40, bpm))).rounded())))
        t0.append(contentsOf: [0x00, 0xFF, 0x51, 0x03, UInt8((uspq >> 16) & 0xFF), UInt8((uspq >> 8) & 0xFF), UInt8(uspq & 0xFF)])

        let isMinor = keyName.lowercased().contains("minor")
        let keySF: Int8 = {
            let root = keyName.components(separatedBy: " ").first ?? "C"
            if isMinor {
                let m: [String: Int8] = ["A": 0, "E": 1, "B": 2, "F#": 3, "C#": 4, "Ab": -4, "Eb": -6, "Bb": -5, "F": -4, "C": -3, "G": -2, "D": -1]
                return m[root] ?? 0
            } else {
                let m: [String: Int8] = ["C": 0, "G": 1, "D": 2, "A": 3, "E": 4, "B": 5, "F#": 6, "F": -1, "Bb": -2, "Eb": -3, "Ab": -4, "C#": 7]
                return m[root] ?? 0
            }
        }()
        t0.append(contentsOf: [0x00, 0xFF, 0x59, 0x02, UInt8(bitPattern: keySF), isMinor ? 1 : 0])
        t0.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00]) // End of Track

        func buildNoteTrack(name: String, channel: UInt8, program: UInt8, notes: [(note: Int, velocity: Int, startTick: Int, endTick: Int)]) -> Data {
            var body = Data()
            let nBytes = Array(name.utf8)
            body.append(contentsOf: [0x00, 0xFF, 0x03])
            appendVLQ(nBytes.count, to: &body)
            body.append(contentsOf: nBytes)
            body.append(contentsOf: [0x00, 0xC0 | (channel & 0x0F), program])

            struct Ev { let tick: Int; let isOn: Bool; let note: UInt8; let vel: UInt8 }
            var events: [Ev] = []
            events.reserveCapacity(notes.count * 2)
            for n in notes {
                let pitch = UInt8(max(0, min(127, n.note)))
                let vel = UInt8(max(1, min(127, n.velocity)))
                events.append(Ev(tick: max(0, n.startTick), isOn: true, note: pitch, vel: vel))
                events.append(Ev(tick: max(n.startTick + 1, n.endTick), isOn: false, note: pitch, vel: 0))
            }
            events.sort {
                if $0.tick != $1.tick { return $0.tick < $1.tick }
                return !$0.isOn && $1.isOn // Note Off before Note On at identical tick
            }
            var lastTick = 0
            for ev in events {
                appendVLQ(max(0, ev.tick - lastTick), to: &body)
                lastTick = ev.tick
                let status: UInt8 = (ev.isOn ? 0x90 : 0x80) | (channel & 0x0F)
                body.append(contentsOf: [status, ev.note, ev.vel])
            }
            body.append(contentsOf: [0x00, 0xFF, 0x2F, 0x00])
            return wrapTrack(body)
        }

        var tracks: [Data] = [wrapTrack(t0)]
        if !melody.isEmpty {
            tracks.append(buildNoteTrack(name: "Lead Melody", channel: 0, program: 0, notes: melody))
        }
        if !chords.isEmpty {
            tracks.append(buildNoteTrack(name: "Harmony Chords", channel: 1, program: 4, notes: chords))
        }

        var smf = Data([0x4D, 0x54, 0x68, 0x64]) // "MThd"
        appendUInt32(6, to: &smf)
        appendUInt16(1, to: &smf) // Format 1 (multi-track)
        appendUInt16(tracks.count, to: &smf)
        appendUInt16(ticksPerQuarter, to: &smf)
        for trk in tracks { smf.append(trk) }
        return smf
    }

    // MARK: - 187. On-Device Studio Felt-Piano MIDI-to-Audio Renderer (.mid -> .m4a)

    static func renderMIDIToAudio(
        _ files: [IntentFile],
        timbre: String = "piano",
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, durationSeconds: Double, noteCount: Int) {
        guard let midiFile = files.first(where: { $0.filename.lowercased().hasSuffix(".mid") || $0.filename.lowercased().hasSuffix(".midi") }) ?? files.first else {
            throw StudioQuantumEngineError.unsupportedInput
        }
        onSubProgress?(0.10)
        let src = try materialize(midiFile, fallbackExtension: "mid")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        guard let parsed = StudioParsedMIDIFile.parse(url: src.url) else {
            throw StudioQuantumEngineError.midiParseFailed
        }
        onSubProgress?(0.25)

        let sr = 44_100.0
        let totalDur = min(120.0, parsed.durationSeconds + 1.6)
        let totalFrames = max(44_100, Int((totalDur * sr).rounded()))
        var left = [Float](repeating: 0, count: totalFrames)
        var right = [Float](repeating: 0, count: totalFrames)

        let mode = timbre.lowercased()
        let harmonics: [(ratio: Double, amp: Double, decay: Double)] = {
            if mode == "electric" {
                return [(1.0, 1.0, 2.2), (2.0, 0.34, 4.2), (3.0, 0.16, 6.0), (5.0, 0.06, 9.0)]
            } else if mode == "synth" {
                return [(1.0, 0.85, 1.2), (1.003, 0.45, 1.4), (2.0, 0.30, 2.0), (4.0, 0.12, 3.6)]
            }
            return [(1.0, 1.0, 2.6), (2.0, 0.42, 4.0), (3.0, 0.20, 5.5), (4.0, 0.09, 7.5)]
        }()

        for note in parsed.notes {
            let startIdx = Int((note.startSeconds * sr).rounded())
            guard startIdx < totalFrames else { continue }
            let releaseSec = 0.42
            let noteSamples = min(totalFrames - startIdx, Int(((note.durationSeconds + releaseSec) * sr).rounded()))
            guard noteSamples > 32 else { continue }

            let freq = 440.0 * pow(2.0, Double(note.noteNumber - 69) / 12.0)
            let velGain = Float(0.06 + (Double(note.velocity) / 127.0) * 0.18)
            // Gentle stereo keyboard spread: lower notes slightly left, higher notes slightly right
            let pan = Float(min(max((Double(note.noteNumber - 60) / 36.0) * 0.35, -0.42), 0.42))
            let lGain = velGain * cos((pan + 1.0) * .pi * 0.25)
            let rGain = velGain * sin((pan + 1.0) * .pi * 0.25)

            let attackSamples = max(1, Int(0.008 * sr))
            let sustainEnd = Int((note.durationSeconds * sr).rounded())

            for i in 0..<noteSamples {
                let t = Double(i) / sr
                let attackEnv = i < attackSamples ? (Double(i) / Double(attackSamples)) : 1.0
                let releaseEnv: Double = i > sustainEnd
                    ? max(0, 1.0 - (Double(i - sustainEnd) / (releaseSec * sr)))
                    : 1.0
                var sample = 0.0
                for h in harmonics {
                    let env = exp(-t * h.decay)
                    sample += sin(2.0 * .pi * freq * h.ratio * t) * h.amp * env
                }
                let val = Float(sample * attackEnv * releaseEnv)
                left[startIdx + i] += val * lGain
                right[startIdx + i] += val * rGain
            }
        }

        onSubProgress?(0.70)
        // Subtle stereo studio delay ambience (37ms / 53ms warm reflections)
        let dL = Int(0.037 * sr)
        let dR = Int(0.053 * sr)
        if totalFrames > dR {
            for i in dR..<totalFrames {
                left[i] += right[i - dL] * 0.14
                right[i] += left[i - dR] * 0.14
            }
        }

        // Peak normalize cleanly to -1.2 dBFS
        var peakL: Float = 0, peakR: Float = 0
        vDSP_maxmgv(left, 1, &peakL, vDSP_Length(totalFrames))
        vDSP_maxmgv(right, 1, &peakR, vDSP_Length(totalFrames))
        let peak = max(peakL, peakR)
        if peak > 1e-6 {
            var scale: Float = 0.87 / peak
            vDSP_vsmul(left, 1, &scale, &left, 1, vDSP_Length(totalFrames))
            vDSP_vsmul(right, 1, &scale, &right, 1, vDSP_Length(totalFrames))
        }

        let stem = safeStem(from: midiFile.filename, fallback: "Score")
        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "\(stem)_studio_\(UUID().uuidString.prefix(5)).m4a", directoryHint: .notDirectory)
        try writeStereoPCMToM4A(left: left, right: right, sampleRate: sr, destinationURL: destURL)
        onSubProgress?(1.0)

        return (
            output: makeOutputFile(url: destURL, filename: "\(stem)_studio.m4a"),
            durationSeconds: totalDur,
            noteCount: parsed.notes.count
        )
    }

    // MARK: - 188. Accelerate vDSP STFT Vocal / Karaoke Stem Separator (.m4a)

    static func separateAudioStems(
        _ files: [IntentFile],
        mode: String = "both", // "both" | "vocals" | "instrumental"
        maxDurationSeconds: Double = 180.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (outputs: [StudioOutputFile], modeLabel: String, hasStereoSeparation: Bool) {
        guard let mediaFile = files.first(where: { StudioWorkspaceModel.isAudioFile($0) || StudioWorkspaceModel.isVideoFile($0) }) ?? files.first else {
            throw StudioQuantumEngineError.unsupportedInput
        }
        onSubProgress?(0.06)
        let src = try materialize(mediaFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: mediaFile.filename, fallback: "Audio")
        let sr = 44_100.0

        let (leftIn, rightIn): ([Float], [Float]) = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let rawDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard rawDur.isFinite, rawDur > 0.4 else { throw StudioQuantumEngineError.stemSeparationFailed }
            let clipDur = min(rawDur, maxDurationSeconds)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                throw StudioQuantumEngineError.stemSeparationFailed
            }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { throw StudioQuantumEngineError.stemSeparationFailed }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipDur, preferredTimescale: 600))
            guard reader.startReading() else { throw StudioQuantumEngineError.stemSeparationFailed }

            var interleaved: [Float] = []
            interleaved.reserveCapacity(Int(sr * (clipDur + 0.5) * 2))
            while let sb = output.copyNextSampleBuffer() {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    let count = len / MemoryLayout<Float>.size
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    interleaved.append(contentsOf: chunk)
                }
            }
            reader.cancelReading()
            let frames = interleaved.count / 2
            guard frames >= 2048 else { throw StudioQuantumEngineError.stemSeparationFailed }
            var l = [Float](repeating: 0, count: frames)
            var r = [Float](repeating: 0, count: frames)
            for i in 0..<frames {
                l[i] = interleaved[i * 2]
                r[i] = interleaved[i * 2 + 1]
            }
            return (l, r)
        }

        let frameCount = leftIn.count
        onSubProgress?(0.22)

        // Check stereo variance (Side energy vs Mid energy)
        var midEnergy: Float = 0
        var sideEnergy: Float = 0
        var midAll = [Float](repeating: 0, count: frameCount)
        var sideAll = [Float](repeating: 0, count: frameCount)
        var half: Float = 0.5
        vDSP_vadd(leftIn, 1, rightIn, 1, &midAll, 1, vDSP_Length(frameCount))
        vDSP_vsmul(midAll, 1, &half, &midAll, 1, vDSP_Length(frameCount))
        vDSP_vsub(rightIn, 1, leftIn, 1, &sideAll, 1, vDSP_Length(frameCount))
        vDSP_vsmul(sideAll, 1, &half, &sideAll, 1, vDSP_Length(frameCount))
        vDSP_svesq(midAll, 1, &midEnergy, vDSP_Length(frameCount))
        vDSP_svesq(sideAll, 1, &sideEnergy, vDSP_Length(frameCount))
        let hasStereo = sideEnergy > (midEnergy * 0.015)

        // Accelerate vDSP 2048-pt 75%-overlap Hann STFT spectral separation
        let fftSize = 2048
        let hop = 512
        let halfN = fftSize / 2
        let log2n = vDSP_Length(log2(Double(fftSize)))
        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            throw StudioQuantumEngineError.stemSeparationFailed
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        // Precompute smooth vocal formant band envelope (170 Hz - 5400 Hz)
        var vocalBandWeight = [Float](repeating: 0, count: halfN)
        for bin in 1..<halfN {
            let freq = Float(bin) * Float(sr) / Float(fftSize)
            let lowSlope = min(1.0, max(0.0, (freq - 150.0) / 170.0))
            let highSlope = min(1.0, max(0.0, (6200.0 - freq) / 1400.0))
            vocalBandWeight[bin] = lowSlope * highSlope
        }

        var vocL = [Float](repeating: 0, count: frameCount)
        var vocR = [Float](repeating: 0, count: frameCount)
        var instL = [Float](repeating: 0, count: frameCount)
        var instR = [Float](repeating: 0, count: frameCount)
        var normAcc = [Float](repeating: 0, count: frameCount)

        var wM = [Float](repeating: 0, count: fftSize)
        var wS = [Float](repeating: 0, count: fftSize)
        var mR = [Float](repeating: 0, count: halfN), mI = [Float](repeating: 0, count: halfN)
        var sR = [Float](repeating: 0, count: halfN), sI = [Float](repeating: 0, count: halfN)
        var vR = [Float](repeating: 0, count: halfN), vI = [Float](repeating: 0, count: halfN)
        var iMR = [Float](repeating: 0, count: halfN), iMI = [Float](repeating: 0, count: halfN)
        var timeVoc = [Float](repeating: 0, count: fftSize)
        var timeInstM = [Float](repeating: 0, count: fftSize)
        var timeSide = [Float](repeating: 0, count: fftSize)
        var winSq = [Float](repeating: 0, count: fftSize)
        vDSP_vsq(window, 1, &winSq, 1, vDSP_Length(fftSize))

        let invScale: Float = 1.0 / Float(2 * fftSize)
        let totalSteps = max(1, (frameCount - fftSize) / hop)
        var stepIdx = 0
        var pos = 0

        while pos + fftSize <= frameCount {
            midAll.withUnsafeBufferPointer { mPtr in
                vDSP_vmul(mPtr.baseAddress! + pos, 1, window, 1, &wM, 1, vDSP_Length(fftSize))
            }
            sideAll.withUnsafeBufferPointer { sPtr in
                vDSP_vmul(sPtr.baseAddress! + pos, 1, window, 1, &wS, 1, vDSP_Length(fftSize))
            }

            // Forward FFT of Mid & Side
            mR.withUnsafeMutableBufferPointer { rP in
                mI.withUnsafeMutableBufferPointer { iP in
                    var split = DSPSplitComplex(realp: rP.baseAddress!, imagp: iP.baseAddress!)
                    wM.withUnsafeBytes { raw in
                        raw.bindMemory(to: DSPComplex.self).baseAddress.map { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(halfN)) }
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                }
            }
            sR.withUnsafeMutableBufferPointer { rP in
                sI.withUnsafeMutableBufferPointer { iP in
                    var split = DSPSplitComplex(realp: rP.baseAddress!, imagp: iP.baseAddress!)
                    wS.withUnsafeBytes { raw in
                        raw.bindMemory(to: DSPComplex.self).baseAddress.map { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(halfN)) }
                    }
                    vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                }
            }

            // Soft Wiener Center-Vocal Spectral Mask
            vR[0] = 0; vI[0] = 0
            iMR[0] = mR[0]; iMI[0] = mI[0]
            for b in 1..<halfN {
                let bw = vocalBandWeight[b]
                let mPow = mR[b] * mR[b] + mI[b] * mI[b]
                let sPow = sR[b] * sR[b] + sI[b] * sI[b]
                let mask: Float
                if hasStereo {
                    // Center-channel dominance ratio shaped with smooth power curve
                    let centerRatio = mPow / max(1e-9, mPow + sPow * 2.2)
                    let shaped = max(0, min(1, (centerRatio - 0.30) / 0.52))
                    mask = bw * shaped * shaped
                } else {
                    // Mono fallback: smooth vocal presence band isolation
                    mask = bw * 0.88
                }
                let invMask = 1.0 - mask
                vR[b] = mR[b] * mask
                vI[b] = mI[b] * mask
                iMR[b] = mR[b] * invMask
                iMI[b] = mI[b] * invMask
            }

            // Inverse FFT for Vocals (Mid*mask), Instrumental Mid (Mid*(1-mask)), and preserved Side
            func inverseFFT(r: inout [Float], i: inout [Float], dest: inout [Float]) {
                r.withUnsafeMutableBufferPointer { rP in
                    i.withUnsafeMutableBufferPointer { iP in
                        var split = DSPSplitComplex(realp: rP.baseAddress!, imagp: iP.baseAddress!)
                        vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_INVERSE))
                        dest.withUnsafeMutableBytes { raw in
                            raw.bindMemory(to: DSPComplex.self).baseAddress.map { vDSP_ztoc(&split, 1, $0, 2, vDSP_Length(halfN)) }
                        }
                    }
                }
                var sc = invScale
                vDSP_vsmul(dest, 1, &sc, &dest, 1, vDSP_Length(fftSize))
                vDSP_vmul(dest, 1, window, 1, &dest, 1, vDSP_Length(fftSize))
            }

            inverseFFT(r: &vR, i: &vI, dest: &timeVoc)
            inverseFFT(r: &iMR, i: &iMI, dest: &timeInstM)
            if hasStereo {
                inverseFFT(r: &sR, i: &sI, dest: &timeSide)
            }

            for k in 0..<fftSize {
                let idx = pos + k
                let vSample = timeVoc[k]
                let imSample = timeInstM[k]
                let sSample = hasStereo ? timeSide[k] : 0
                vocL[idx] += vSample + sSample * 0.08
                vocR[idx] += vSample - sSample * 0.08
                instL[idx] += imSample + sSample
                instR[idx] += imSample - sSample
                normAcc[idx] += winSq[k]
            }

            stepIdx += 1
            if stepIdx % 400 == 0 {
                onSubProgress?(0.22 + 0.56 * min(1.0, Double(stepIdx) / Double(totalSteps)))
            }
            pos += hop
        }

        // Overlap-add normalization
        for i in 0..<frameCount {
            let n = normAcc[i] > 1e-4 ? (1.0 / normAcc[i]) : 1.0
            vocL[i] *= n; vocR[i] *= n
            instL[i] *= n; instR[i] *= n
        }

        onSubProgress?(0.82)
        let outDir = try studioOutputDirectory()
        let lowerMode = mode.lowercased()
        var outputs: [StudioOutputFile] = []

        if lowerMode != "instrumental" {
            let vURL = outDir.appending(path: "\(stem)_Vocals_\(UUID().uuidString.prefix(5)).m4a", directoryHint: .notDirectory)
            try writeStereoPCMToM4A(left: vocL, right: vocR, sampleRate: sr, destinationURL: vURL)
            outputs.append(makeOutputFile(url: vURL, filename: "\(stem)_Vocals.m4a"))
        }
        if lowerMode != "vocals" {
            let iURL = outDir.appending(path: "\(stem)_Instrumental_\(UUID().uuidString.prefix(5)).m4a", directoryHint: .notDirectory)
            try writeStereoPCMToM4A(left: instL, right: instR, sampleRate: sr, destinationURL: iURL)
            outputs.append(makeOutputFile(url: iURL, filename: "\(stem)_Instrumental.m4a"))
        }

        onSubProgress?(1.0)
        let label = lowerMode == "vocals" ? "Vocals" : (lowerMode == "instrumental" ? "Instrumental" : "Vocals + Instrumental")
        return (outputs: outputs, modeLabel: label, hasStereoSeparation: hasStereo)
    }

    // MARK: - 189. AVAudioEngine + AVAudioEnvironmentNode 3D Spatial Binaural Audio (.m4a)

    static func renderSpatial3DAudio(
        _ files: [IntentFile],
        preset: String = "orbit8d", // "orbit8d" | "concertHall" | "studio"
        maxDurationSeconds: Double = 180.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, presetTitle: String) {
        guard let mediaFile = files.first(where: { StudioWorkspaceModel.isAudioFile($0) || StudioWorkspaceModel.isVideoFile($0) }) ?? files.first else {
            throw StudioQuantumEngineError.unsupportedInput
        }
        onSubProgress?(0.08)
        let src = try materialize(mediaFile, fallbackExtension: "m4a")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        let stem = safeStem(from: mediaFile.filename, fallback: "Spatial")
        let sr = 44_100.0

        // Decode audio to mono float buffer (AVAudioEnvironmentNode spatializes mono sources through HRTF)
        let monoSamples: [Float] = try await SecurityScopedResourceAccess.withAccess(to: src.url) {
            let asset = AVURLAsset(url: src.url)
            let rawDur = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            guard rawDur.isFinite, rawDur > 0.3 else { throw StudioQuantumEngineError.spatialAudioFailed }
            let clipDur = min(rawDur, maxDurationSeconds)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else {
                throw StudioQuantumEngineError.spatialAudioFailed
            }
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: sr,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(output) else { throw StudioQuantumEngineError.spatialAudioFailed }
            reader.add(output)
            reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: clipDur, preferredTimescale: 600))
            guard reader.startReading() else { throw StudioQuantumEngineError.spatialAudioFailed }

            var samples: [Float] = []
            samples.reserveCapacity(Int(sr * (clipDur + 0.5)))
            while let sb = output.copyNextSampleBuffer() {
                if let block = CMSampleBufferGetDataBuffer(sb) {
                    let len = CMBlockBufferGetDataLength(block)
                    let count = len / MemoryLayout<Float>.size
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { ptr in
                        if let base = ptr.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                        }
                    }
                    samples.append(contentsOf: chunk)
                }
            }
            reader.cancelReading()
            return samples
        }

        guard monoSamples.count >= 2048 else { throw StudioQuantumEngineError.spatialAudioFailed }
        onSubProgress?(0.26)

        guard let monoFmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1),
              let stereoFmt = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 2),
              let sourceBuffer = AVAudioPCMBuffer(pcmFormat: monoFmt, frameCapacity: AVAudioFrameCount(monoSamples.count)) else {
            throw StudioQuantumEngineError.spatialAudioFailed
        }
        sourceBuffer.frameLength = AVAudioFrameCount(monoSamples.count)
        if let dst = sourceBuffer.floatChannelData?[0] {
            monoSamples.withUnsafeBufferPointer { srcPtr in
                dst.update(from: srcPtr.baseAddress!, count: monoSamples.count)
            }
        }

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let envNode = AVAudioEnvironmentNode()
        let reverb = AVAudioUnitReverb()

        let normalizedPreset = preset.lowercased()
        let presetTitle: String
        if normalizedPreset.contains("hall") || normalizedPreset.contains("concert") {
            reverb.loadFactoryPreset(.largeHall2)
            reverb.wetDryMix = 34
            presetTitle = String(localized: "Concert Hall 3D")
        } else if normalizedPreset.contains("studio") || normalizedPreset.contains("room") {
            reverb.loadFactoryPreset(.mediumRoom)
            reverb.wetDryMix = 20
            presetTitle = String(localized: "Intimate 3D Studio")
        } else {
            reverb.loadFactoryPreset(.largeRoom2)
            reverb.wetDryMix = 26
            presetTitle = String(localized: "8D Binaural Orbit")
        }

        envNode.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        envNode.listenerAngularOrientation = AVAudio3DAngularOrientation(yaw: 0, pitch: 0, roll: 0)
        envNode.reverbParameters.enable = true
        envNode.reverbParameters.level = -10
        player.renderingAlgorithm = .HRTFHQ
        player.reverbBlend = 0.25

        engine.attach(player)
        engine.attach(envNode)
        engine.attach(reverb)
        engine.connect(player, to: envNode, format: monoFmt)
        engine.connect(envNode, to: reverb, format: stereoFmt)
        engine.connect(reverb, to: engine.mainMixerNode, format: stereoFmt)

        let maxFramesPerRender: AVAudioFrameCount = 1024
        try engine.enableManualRenderingMode(.offline, format: stereoFmt, maximumFrameCount: maxFramesPerRender)
        try engine.start()
        scheduleOfflineBuffer(player, sourceBuffer)
        player.play()

        let tailFrames = Int(sr * 1.4)
        let totalOutFrames = monoSamples.count + tailFrames
        var outL = [Float](repeating: 0, count: totalOutFrames)
        var outR = [Float](repeating: 0, count: totalOutFrames)

        guard let renderBuf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFramesPerRender) else {
            throw StudioQuantumEngineError.spatialAudioFailed
        }

        var rendered = 0
        while rendered < totalOutFrames {
            let t = Double(rendered) / sr
            if normalizedPreset.contains("hall") || normalizedPreset.contains("concert") {
                // Wide stage drift with elevated acoustic depth
                let sway = Float(sin(t * 0.25) * 1.1)
                player.position = AVAudio3DPoint(x: sway, y: 0.4, z: -2.4)
            } else if normalizedPreset.contains("studio") || normalizedPreset.contains("room") {
                let sway = Float(sin(t * 0.45) * 0.7)
                player.position = AVAudio3DPoint(x: sway, y: 0.1, z: -1.3)
            } else {
                // Smooth 9-second 360-degree binaural orbital trajectory around listener
                let angle = Float(t * (2.0 * .pi / 9.0))
                let radius: Float = 2.0
                player.position = AVAudio3DPoint(
                    x: sin(angle) * radius,
                    y: sin(angle * 2.0) * 0.35,
                    z: -cos(angle) * radius
                )
            }

            let toRender = min(maxFramesPerRender, AVAudioFrameCount(totalOutFrames - rendered))
            let status = try engine.renderOffline(toRender, to: renderBuf)
            if status == .success || status == .insufficientDataFromInputNode {
                let n = Int(renderBuf.frameLength)
                if let ch0 = renderBuf.floatChannelData?[0], let ch1 = renderBuf.floatChannelData?[1] {
                    for i in 0..<n where rendered + i < totalOutFrames {
                        outL[rendered + i] = ch0[i]
                        outR[rendered + i] = ch1[i]
                    }
                }
                rendered += max(1, n)
            } else {
                break
            }

            if (rendered / Int(maxFramesPerRender)) % 80 == 0 {
                onSubProgress?(0.26 + 0.58 * min(1.0, Double(rendered) / Double(totalOutFrames)))
            }
        }
        engine.stop()

        // Gentle peak limit / normalization to -1 dBFS
        var pL: Float = 0, pR: Float = 0
        vDSP_maxmgv(outL, 1, &pL, vDSP_Length(totalOutFrames))
        vDSP_maxmgv(outR, 1, &pR, vDSP_Length(totalOutFrames))
        let peak = max(pL, pR)
        if peak > 1e-6 {
            var gain: Float = 0.89 / peak
            vDSP_vsmul(outL, 1, &gain, &outL, 1, vDSP_Length(totalOutFrames))
            vDSP_vsmul(outR, 1, &gain, &outR, 1, vDSP_Length(totalOutFrames))
        }

        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "\(stem)_spatial3d_\(UUID().uuidString.prefix(5)).m4a", directoryHint: .notDirectory)
        try writeStereoPCMToM4A(left: outL, right: outR, sampleRate: sr, destinationURL: destURL)
        onSubProgress?(1.0)
        return (output: makeOutputFile(url: destURL, filename: "\(stem)_Spatial3D.m4a"), presetTitle: presetTitle)
    }

    // MARK: - 190. Vision 2.5D Neural Depth-Parallax Cinema & Before/After Reveal Video (.mp4)

    static func createDepthParallaxVideo(
        _ files: [IntentFile],
        durationSeconds: Double = 5.0,
        motionStyle: String = "orbit", // "orbit" | "dollyZoom" | "beforeAfterWipe"
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, subjectLifted: Bool, isBeforeAfterWipe: Bool) {
        let imageFiles = files.filter { StudioWorkspaceModel.isImageFile($0) }
        guard let firstFile = imageFiles.first else {
            throw StudioQuantumEngineError.unsupportedInput
        }
        onSubProgress?(0.06)

        // If 2 photos and wipe requested (or explicitly beforeAfterWipe) -> Vision-aligned Before/After Liquid Wipe Reveal
        if imageFiles.count >= 2 && motionStyle.lowercased().contains("wipe") {
            let out = try await renderBeforeAfterWipeRevealVideo(
                beforeFile: imageFiles[0],
                afterFile: imageFiles[1],
                durationSeconds: durationSeconds,
                onSubProgress: onSubProgress
            )
            return (output: out, subjectLifted: false, isBeforeAfterWipe: true)
        }

        let src = try materialize(firstFile, fallbackExtension: "png")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        guard let cgSource = loadOrientedCGImage(from: src.url, maxPixelSize: 2048) else {
            throw StudioQuantumEngineError.parallaxRenderFailed
        }
        onSubProgress?(0.14)

        let srcAspect = Double(cgSource.width) / Double(max(1, cgSource.height))
        let canvasW: Int
        let canvasH: Int
        if srcAspect >= 1.15 {
            canvasW = 1280; canvasH = 720
        } else if srcAspect <= 0.88 {
            canvasW = 720; canvasH = 1280
        } else {
            canvasW = 1080; canvasH = 1080
        }

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let baseCI = CIImage(cgImage: cgSource)
        let extent = baseCI.extent

        // Lift foreground subject cleanly via Apple Vision VNGenerateForegroundInstanceMaskRequest
        var subjectCI: CIImage? = nil
        var backgroundPlateCI = baseCI
        var subjectLifted = false

        let maskRequest = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgSource, options: [:])
        if (try? handler.perform([maskRequest])) != nil,
           let obs = maskRequest.results?.first,
           !obs.allInstances.isEmpty,
           let maskBuffer = try? obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler) {
            let maskCI = CIImage(cvPixelBuffer: maskBuffer)
            let sx = extent.width / max(1, maskCI.extent.width)
            let sy = extent.height / max(1, maskCI.extent.height)
            let scaledMask = maskCI
                .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
                .clampedToExtent()
                .applyingGaussianBlur(sigma: 1.4)
                .cropped(to: extent)

            // Foreground cutout layer
            let clearBg = CIImage(color: .clear).cropped(to: extent)
            if let fgBlend = CIFilter(name: "CIBlendWithMask", parameters: [
                kCIInputImageKey: baseCI,
                kCIInputBackgroundImageKey: clearBg,
                kCIInputMaskImageKey: scaledMask
            ])?.outputImage {
                subjectCI = fgBlend.cropped(to: extent)
                subjectLifted = true

                // Softly fill background behind subject cutout (prevents dark halo during parallax shift)
                let softFill = baseCI
                    .clampedToExtent()
                    .applyingGaussianBlur(sigma: max(18.0, extent.width * 0.025))
                    .cropped(to: extent)
                let dilatedMask = scaledMask
                    .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 12.0])
                    .applyingGaussianBlur(sigma: 8.0)
                    .cropped(to: extent)
                if let bgFill = CIFilter(name: "CIBlendWithMask", parameters: [
                    kCIInputImageKey: softFill,
                    kCIInputBackgroundImageKey: baseCI,
                    kCIInputMaskImageKey: dilatedMask
                ])?.outputImage {
                    // Add subtle cinematic background depth-of-field bokeh
                    backgroundPlateCI = bgFill
                        .clampedToExtent()
                        .applyingGaussianBlur(sigma: 3.2)
                        .cropped(to: extent)
                }
            }
        }

        onSubProgress?(0.28)
        let fps = 30
        let totalFrames = max(60, Int((min(max(durationSeconds, 3.0), 10.0) * Double(fps)).rounded()))
        let stem = safeStem(from: firstFile.filename, fallback: "Parallax")
        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "\(stem)_parallax_\(UUID().uuidString.prefix(5)).mp4", directoryHint: .notDirectory)

        let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: canvasW,
            AVVideoHeightKey: canvasH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 6_500_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: canvasW,
                kCVPixelBufferHeightKey as String: canvasH
            ]
        )
        guard writer.canAdd(input) else { throw StudioQuantumEngineError.parallaxRenderFailed }
        writer.add(input)
        guard writer.startWriting() else { throw StudioQuantumEngineError.parallaxRenderFailed }
        writer.startSession(atSourceTime: .zero)

        let canvasRect = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
        let fillScale = max(CGFloat(canvasW) / extent.width, CGFloat(canvasH) / extent.height)
        let isDolly = motionStyle.lowercased().contains("dolly") || motionStyle.lowercased().contains("zoom")
        let cs = CGColorSpaceCreateDeviceRGB()

        func transformLayer(_ img: CIImage, scaleMult: CGFloat, shiftX: CGFloat, shiftY: CGFloat) -> CIImage {
            let s = fillScale * scaleMult
            let tx = (CGFloat(canvasW) - extent.width * s) * 0.5 + shiftX
            let ty = (CGFloat(canvasH) - extent.height * s) * 0.5 + shiftY
            return img
                .transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: tx, y: ty)))
                .cropped(to: canvasRect)
        }

        for frameIdx in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let pool = adaptor.pixelBufferPool else { throw StudioQuantumEngineError.parallaxRenderFailed }
            var pbOpt: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOpt)
            guard let pb = pbOpt else { throw StudioQuantumEngineError.parallaxRenderFailed }

            let t = Double(frameIdx) / Double(max(1, totalFrames - 1))
            let smooth = 0.5 - 0.5 * cos(t * 2.0 * .pi) // Seamless loop easing 0 -> 1 -> 0
            let orbitAngle = t * 2.0 * .pi

            let bgScale: CGFloat
            let fgScale: CGFloat
            let bgShiftX: CGFloat
            let bgShiftY: CGFloat
            let fgShiftX: CGFloat
            let fgShiftY: CGFloat

            if isDolly {
                // Cinematic Vertigo / Dolly-Zoom parallax
                bgScale = 1.16 - CGFloat(smooth) * 0.08
                fgScale = 1.06 + CGFloat(smooth) * 0.11
                bgShiftX = CGFloat(sin(orbitAngle)) * CGFloat(canvasW) * 0.012
                bgShiftY = CGFloat(cos(orbitAngle)) * CGFloat(canvasH) * 0.008
                fgShiftX = -bgShiftX * 1.4
                fgShiftY = -bgShiftY * 1.2
            } else {
                // Smooth 3D Optical Parallax Orbit
                let rx = CGFloat(sin(orbitAngle))
                let ry = CGFloat(cos(orbitAngle) - 1.0) * 0.5
                bgScale = 1.12 + CGFloat(smooth) * 0.025
                fgScale = 1.10 + CGFloat(smooth) * 0.065
                bgShiftX = rx * CGFloat(canvasW) * 0.024
                bgShiftY = ry * CGFloat(canvasH) * 0.014
                fgShiftX = -rx * CGFloat(canvasW) * 0.036
                fgShiftY = -ry * CGFloat(canvasH) * 0.020
            }

            var frameCI = transformLayer(backgroundPlateCI, scaleMult: bgScale, shiftX: bgShiftX, shiftY: bgShiftY)
            if let fg = subjectCI {
                let movedFG = transformLayer(fg, scaleMult: fgScale, shiftX: fgShiftX, shiftY: fgShiftY)
                frameCI = movedFG.composited(over: frameCI).cropped(to: canvasRect)
            }

            // Subtle dynamic cinematic vignette
            if let vig = CIFilter(name: "CIVignette", parameters: [
                kCIInputImageKey: frameCI,
                kCIInputIntensityKey: 0.35,
                kCIInputRadiusKey: 1.65
            ])?.outputImage {
                frameCI = vig.cropped(to: canvasRect)
            }

            ciContext.render(frameCI, to: pb, bounds: canvasRect, colorSpace: cs)
            let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
            adaptor.append(pb, withPresentationTime: pts)

            if frameIdx % 12 == 0 {
                onSubProgress?(0.28 + 0.68 * (Double(frameIdx) / Double(totalFrames)))
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioQuantumEngineError.parallaxRenderFailed }
        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: destURL, filename: "\(stem)_3DParallax.mp4"),
            subjectLifted: subjectLifted,
            isBeforeAfterWipe: false
        )
    }

    /// Vision-aligned Before/After Liquid Glass Wipe Reveal Video (.mp4) from 2 photos.
    static func renderBeforeAfterWipeRevealVideo(
        beforeFile: IntentFile,
        afterFile: IntentFile,
        durationSeconds: Double = 5.0,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> StudioOutputFile {
        let src1 = try materialize(beforeFile, fallbackExtension: "png")
        let src2 = try materialize(afterFile, fallbackExtension: "png")
        defer {
            if src1.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src1.url) }
            if src2.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src2.url) }
        }
        guard let cg1 = loadOrientedCGImage(from: src1.url, maxPixelSize: 1920),
              let cg2 = loadOrientedCGImage(from: src2.url, maxPixelSize: 1920) else {
            throw StudioQuantumEngineError.parallaxRenderFailed
        }
        onSubProgress?(0.16)

        let aspect = Double(cg1.width) / Double(max(1, cg1.height))
        let canvasW = aspect >= 1.15 ? 1280 : (aspect <= 0.88 ? 720 : 1080)
        let canvasH = aspect >= 1.15 ? 720 : (aspect <= 0.88 ? 1280 : 1080)
        let canvasRect = CGRect(x: 0, y: 0, width: canvasW, height: canvasH)
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let cs = CGColorSpaceCreateDeviceRGB()

        func fitToCanvas(_ cg: CGImage) -> CIImage {
            let img = CIImage(cgImage: cg)
            let s = max(CGFloat(canvasW) / img.extent.width, CGFloat(canvasH) / img.extent.height)
            let tx = (CGFloat(canvasW) - img.extent.width * s) * 0.5
            let ty = (CGFloat(canvasH) - img.extent.height * s) * 0.5
            return img.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: tx, y: ty))).cropped(to: canvasRect)
        }

        let beforeCI = fitToCanvas(cg1)
        var afterCI = fitToCanvas(cg2)

        // Vision translational alignment so slightly shifted Before/After shots snap cleanly
        if let cgBeforeFit = ciContext.createCGImage(beforeCI, from: canvasRect),
           let cgAfterFit = ciContext.createCGImage(afterCI, from: canvasRect) {
            let regReq = VNTranslationalImageRegistrationRequest(targetedCGImage: cgAfterFit, options: [:])
            let handler = VNImageRequestHandler(cgImage: cgBeforeFit, options: [:])
            if (try? handler.perform([regReq])) != nil,
               let obs = regReq.results?.first {
                let t = obs.alignmentTransform
                if abs(t.tx) < CGFloat(canvasW) * 0.12 && abs(t.ty) < CGFloat(canvasH) * 0.12 {
                    afterCI = afterCI.clampedToExtent().transformed(by: t.inverted()).cropped(to: canvasRect)
                }
            }
        }

        onSubProgress?(0.26)
        let fps = 30
        let totalFrames = max(60, Int((min(max(durationSeconds, 3.0), 10.0) * Double(fps)).rounded()))
        let stem = safeStem(from: beforeFile.filename, fallback: "Compare")
        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "\(stem)_wipe_\(UUID().uuidString.prefix(5)).mp4", directoryHint: .notDirectory)

        let writer = try AVAssetWriter(outputURL: destURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: canvasW,
            AVVideoHeightKey: canvasH,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: canvasW,
                kCVPixelBufferHeightKey as String: canvasH
            ]
        )
        guard writer.canAdd(input) else { throw StudioQuantumEngineError.parallaxRenderFailed }
        writer.add(input)
        guard writer.startWriting() else { throw StudioQuantumEngineError.parallaxRenderFailed }
        writer.startSession(atSourceTime: .zero)

        let whiteLine = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.94))
        let glowLine = CIImage(color: CIColor(red: 0.35, green: 0.72, blue: 1.0, alpha: 0.42))

        for frameIdx in 0..<totalFrames {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard let pool = adaptor.pixelBufferPool else { throw StudioQuantumEngineError.parallaxRenderFailed }
            var pbOpt: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pbOpt)
            guard let pb = pbOpt else { throw StudioQuantumEngineError.parallaxRenderFailed }

            let t = Double(frameIdx) / Double(max(1, totalFrames - 1))
            // Sweep smoothly from 0.12 -> 0.88 -> 0.12
            let frac = 0.12 + 0.76 * (0.5 - 0.5 * cos(t * 2.0 * .pi))
            let splitX = (CGFloat(canvasW) * CGFloat(frac)).rounded()

            let leftPart = beforeCI.cropped(to: CGRect(x: 0, y: 0, width: splitX, height: CGFloat(canvasH)))
            let glowBar = glowLine.cropped(to: CGRect(x: splitX - 10, y: 0, width: 20, height: CGFloat(canvasH)))
                .applyingGaussianBlur(sigma: 8)
                .cropped(to: canvasRect)
            let crispBar = whiteLine.cropped(to: CGRect(x: splitX - 2, y: 0, width: 4, height: CGFloat(canvasH)))

            let composed = crispBar
                .composited(over: glowBar)
                .composited(over: leftPart)
                .composited(over: afterCI)
                .cropped(to: canvasRect)

            ciContext.render(composed, to: pb, bounds: canvasRect, colorSpace: cs)
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps)))
            if frameIdx % 12 == 0 {
                onSubProgress?(0.26 + 0.70 * (Double(frameIdx) / Double(totalFrames)))
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw StudioQuantumEngineError.parallaxRenderFailed }
        onSubProgress?(1.0)
        return makeOutputFile(url: destURL, filename: "\(stem)_BeforeAfterWipe.mp4")
    }

    // MARK: - 191. CoreText Interactive Font Specimen & Typography Pairing Studio (.ttf/.otf -> .html)

    static func generateFontSpecimenStudio(
        _ files: [IntentFile],
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, familyName: String, glyphCount: Int) {
        guard let fontFile = files.first(where: {
            let e = URL(filePath: $0.filename).pathExtension.lowercased()
            return ["ttf", "otf", "ttc", "woff", "woff2"].contains(e)
        }) ?? files.first else {
            throw StudioQuantumEngineError.unsupportedInput
        }
        onSubProgress?(0.12)
        let src = try materialize(fontFile, fallbackExtension: "ttf")
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }

        guard let spec = StudioParsedFontSpecimen.parse(url: src.url) else {
            throw StudioQuantumEngineError.fontParseFailed
        }
        let rawFontData = (try? Data(contentsOf: src.url, options: .mappedIfSafe)) ?? Data()
        let fontBase64 = rawFontData.count <= 4_500_000 ? rawFontData.base64EncodedString() : ""
        let ext = src.url.pathExtension.lowercased()
        let mime = ext == "otf" ? "font/otf" : (ext == "woff2" ? "font/woff2" : "font/ttf")
        let formatHint = ext == "otf" ? "opentype" : (ext == "woff2" ? "woff2" : "truetype")

        onSubProgress?(0.36)
        let langName = activeLocalizedLanguageName()
        var heroHeadline = String(localized: "Optical clarity crafted for modern screens.")
        var designNote = String(localized: "Inspected on-device with Apple CoreText. Explore live optical scale, typographic metrics, and ready-to-paste CSS & SwiftUI tokens.")
        var pairingAdvice = spec.isMonospace
            ? String(localized: "Pair with SF Pro Display for crisp technical editorial contrast.")
            : String(localized: "Pair with SF Mono for tabular code, figures, and metadata badges.")
        var usageTags = [spec.styleName, "\(spec.glyphCount) Glyphs", spec.isMonospace ? "Monospace" : "Proportional"]

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let prompt = """
            Create an inspiring typography specimen editorial note strictly in \(langName) for the typeface "\(spec.displayName)" (Family: \(spec.familyName), Style: \(spec.styleName), Glyphs: \(spec.glyphCount), Monospace: \(spec.isMonospace), Scripts: \(spec.supportedScripts.joined(separator: ", "))).
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are an Apple typography director writing concise specimen notes strictly in \(langName)."
            ).respond(to: prompt, generating: GenerableFontSpecimenEditorial.self, options: GenerationOptions(samplingMode: .greedy)) {
                let c = resp.content
                if !c.heroHeadline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { heroHeadline = c.heroHeadline }
                if !c.designNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { designNote = c.designNote }
                if !c.pairingAdvice.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pairingAdvice = c.pairingAdvice }
                let tags = c.usageTags.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                if !tags.isEmpty { usageTags = tags }
            }
        }
        #endif

        onSubProgress?(0.78)
        let fontFaceCSS = fontBase64.isEmpty ? "" : """
        @font-face{font-family:'StudioLoadedFont';src:url('data:\(mime);base64,\(fontBase64)') format('\(formatHint)');font-display:swap;}
        """
        let glyphGridHTML = spec.sampleGlyphs.map { g in
            "<button class=\"glyph\" onclick=\"navigator.clipboard&&navigator.clipboard.writeText(this.dataset.g);this.classList.add('hit');setTimeout(()=>this.classList.remove('hit'),700)\" data-g=\"\(htmlEscape(g))\">\(htmlEscape(g))</button>"
        }.joined()
        let tagPills = (usageTags + spec.supportedScripts).prefix(6).map { "<span class=\"pill\">\(htmlEscape($0))</span>" }.joined()
        let cssSnippet = "@font-face { font-family: '\(spec.familyName)'; src: url('\(fontFile.filename)') format('\(formatHint)'); }\nbody { font-family: '\(spec.familyName)', -apple-system, sans-serif; }"
        let swiftUISnippet = "Text(\"Hello Studio\")\n  .font(.custom(\"\(spec.postScriptName)\", size: 24))"

        let html = """
        <!DOCTYPE html>
        <html lang="\(htmlEscape(resolvedActiveAppLanguageCode()))">
        <head>
        <meta charset="UTF-8"/>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <meta name="theme-color" content="#7C3AED"/>
        <meta name="theme-color-secondary" content="#06B6D4"/>
        <title>\(htmlEscape(spec.displayName)) — Studio Type Specimen</title>
        <style>
        \(fontFaceCSS)
        :root{color-scheme:light dark;--bg:#f6f7fb;--glass:rgba(255,255,255,.76);--border:rgba(15,23,42,.09);--text:#0f172a;--muted:#64748b;--accent:#7c3aed;--accent2:#0891b2;}
        @media(prefers-color-scheme:dark){:root{--bg:#090b12;--glass:rgba(22,28,44,.72);--border:rgba(255,255,255,.11);--text:#f8fafc;--muted:#94a3b8;--accent:#a78bfa;--accent2:#22d3ee;}}
        *{box-sizing:border-box}
        body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Display",sans-serif;background:radial-gradient(circle at 12% 10%,rgba(124,58,237,.16),transparent 42%),radial-gradient(circle at 88% 88%,rgba(6,182,212,.14),transparent 42%),var(--bg);color:var(--text);padding:24px;line-height:1.5}
        .shell{max-width:860px;margin:0 auto;display:grid;gap:16px}
        .card{background:var(--glass);border:1px solid var(--border);border-radius:22px;padding:20px;backdrop-filter:blur(22px)}
        .pills{display:flex;flex-wrap:wrap;gap:6px;margin-top:8px}
        .pill{font-size:.72rem;font-weight:600;padding:4px 10px;border-radius:999px;background:rgba(124,58,237,.12);color:var(--accent)}
        .specimen{font-family:'StudioLoadedFont',-apple-system,sans-serif;width:100%;background:transparent;border:none;color:var(--text);outline:none;resize:none;line-height:1.18}
        .controls{display:flex;gap:14px;align-items:center;flex-wrap:wrap;margin-top:12px;font-size:.78rem;color:var(--muted)}
        input[type=range]{accent-color:var(--accent)}
        .metrics{display:grid;grid-template-columns:repeat(auto-fit,minmax(120px,1fr));gap:10px}
        .metric{padding:12px;border-radius:14px;background:rgba(127,127,127,.06);border:1px solid var(--border)}
        .metric b{display:block;font-size:1.05rem;color:var(--accent);font-variant-numeric:tabular-nums}
        .metric span{font-size:.72rem;color:var(--muted)}
        .scale-row{display:flex;align-items:baseline;gap:14px;padding:8px 0;border-bottom:1px solid var(--border)}
        .scale-row small{width:46px;font-variant-numeric:tabular-nums;color:var(--muted);flex-shrink:0}
        .scale-sample{font-family:'StudioLoadedFont',-apple-system,sans-serif;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
        .glyphs{display:grid;grid-template-columns:repeat(auto-fill,minmax(46px,1fr));gap:6px}
        .glyph{font-family:'StudioLoadedFont',-apple-system,sans-serif;font-size:1.35rem;height:46px;border-radius:11px;border:1px solid var(--border);background:rgba(127,127,127,.05);color:var(--text);cursor:pointer;transition:.16s}
        .glyph:hover,.glyph.hit{background:var(--accent);color:#fff;transform:scale(1.06)}
        pre{margin:0;padding:12px;border-radius:12px;background:rgba(15,23,42,.08);overflow:auto;font-size:.76rem}
        </style>
        </head>
        <body>
        <div class="shell">
          <div class="card">
            <div style="display:flex;justify-content:space-between;align-items:flex-start;gap:12px;flex-wrap:wrap">
              <div>
                <h1 style="margin:0;font-size:1.3rem">\(htmlEscape(spec.displayName))</h1>
                <div style="color:var(--muted);font-size:.82rem">\(htmlEscape(spec.familyName)) · \(htmlEscape(spec.postScriptName))</div>
              </div>
              <div class="pills">\(tagPills)</div>
            </div>
            <textarea id="play" class="specimen" rows="2" style="font-size:44px;margin-top:16px">\(htmlEscape(heroHeadline))</textarea>
            <div class="controls">
              <label>Size <input id="sz" type="range" min="18" max="84" value="44" oninput="play.style.fontSize=this.value+'px';szv.textContent=this.value+'px'"/> <b id="szv">44px</b></label>
              <label>Tracking <input id="tr" type="range" min="-4" max="12" value="0" oninput="play.style.letterSpacing=(this.value/100)+'em';trv.textContent=(this.value/100).toFixed(2)+'em'"/> <b id="trv">0.00em</b></label>
            </div>
            <p style="margin:12px 0 4px;font-size:.86rem;color:var(--muted)">\(htmlEscape(designNote))</p>
            <p style="margin:0;font-size:.82rem;color:var(--accent2)"><b>Pairing:</b> \(htmlEscape(pairingAdvice))</p>
          </div>
          <div class="card metrics">
            <div class="metric"><b>\(spec.glyphCount.formatted())</b><span>Glyphs</span></div>
            <div class="metric"><b>\(spec.unitsPerEm)</b><span>Units / Em</span></div>
            <div class="metric"><b>\(Int(spec.ascent.rounded()))pt</b><span>Ascent @48pt</span></div>
            <div class="metric"><b>\(Int(spec.capHeight.rounded()))pt</b><span>Cap Height</span></div>
            <div class="metric"><b>\(Int(spec.xHeight.rounded()))pt</b><span>x-Height</span></div>
            <div class="metric"><b>\(Int(spec.descent.rounded()))pt</b><span>Descent</span></div>
          </div>
          <div class="card">
            <div class="scale-row"><small>48px</small><div class="scale-sample" style="font-size:48px">\(htmlEscape(spec.displayName))</div></div>
            <div class="scale-row"><small>32px</small><div class="scale-sample" style="font-size:32px">\(htmlEscape(heroHeadline))</div></div>
            <div class="scale-row"><small>20px</small><div class="scale-sample" style="font-size:20px">The quick brown fox jumps over the lazy dog · 0123456789</div></div>
            <div class="scale-row" style="border:none"><small>14px</small><div class="scale-sample" style="font-size:14px">다람쥐 헌 쳇바퀴에 타고파 · あいうえお · 123,456.78 € ₩ $</div></div>
          </div>
          <div class="card">
            <div style="font-size:.8rem;font-weight:700;margin-bottom:10px;color:var(--muted)">Interactive Glyph Map (Click to Copy)</div>
            <div class="glyphs">\(glyphGridHTML)</div>
          </div>
          <div class="card" style="display:grid;gap:10px">
            <div style="font-size:.8rem;font-weight:700;color:var(--muted)">CSS &amp; SwiftUI Tokens</div>
            <pre>\(htmlEscape(cssSnippet))</pre>
            <pre>\(htmlEscape(swiftUISnippet))</pre>
          </div>
        </div>
        </body>
        </html>
        """

        let stem = safeStem(from: spec.displayName, fallback: "FontSpecimen")
        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "\(stem)_specimen_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try html.write(to: destURL, atomically: true, encoding: .utf8)
        onSubProgress?(1.0)
        return (output: makeOutputFile(url: destURL, filename: "\(stem)_Specimen.html"), familyName: spec.familyName, glyphCount: spec.glyphCount)
    }

    // MARK: - 192. NLEmbedding + FoundationModels Multi-Document Cited Research Matrix (.html)

    static func synthesizeMultiDocumentResearchMatrix(
        _ files: [IntentFile],
        userPrompt: String? = nil,
        onSubProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> (output: StudioOutputFile, summaryText: String, documentCount: Int, findingCount: Int) {
        guard !files.isEmpty else { throw StudioQuantumEngineError.unsupportedInput }
        onSubProgress?(0.08)

        struct ExtractedDoc {
            let name: String
            let text: String
            let passages: [String]
        }

        var docs: [ExtractedDoc] = []
        for (idx, file) in files.prefix(8).enumerated() {
            let extracted = await extractTextFromSingleFile(file)
            let cleaned = extracted.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                let rawParagraphs = cleaned
                    .components(separatedBy: "\n\n")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.count >= 25 }
                let passages = rawParagraphs.isEmpty ? [String(cleaned.prefix(900))] : Array(rawParagraphs.prefix(10))
                docs.append(ExtractedDoc(name: file.filename, text: cleaned, passages: passages))
            }
            onSubProgress?(0.08 + 0.24 * (Double(idx + 1) / Double(min(files.count, 8))))
        }

        guard !docs.isEmpty else { throw StudioQuantumEngineError.emptyDocumentCorpus }

        // Use Apple NLEmbedding.sentenceEmbedding to pick the highest-signal passages aligned to userPrompt or cross-document overlap
        let focus = userPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let embeddingLang: NLLanguage = {
            let sample = focus.count >= 6 ? focus : String(docs[0].text.prefix(400))
            let rec = NLLanguageRecognizer()
            rec.processString(sample)
            return rec.dominantLanguage ?? .english
        }()
        let sentEmb = NLEmbedding.sentenceEmbedding(for: embeddingLang) ?? NLEmbedding.sentenceEmbedding(for: .english)

        var selectedDigestParts: [String] = []
        let perDocBudget = max(500, 4_600 / max(1, docs.count))
        for doc in docs {
            var ranked = doc.passages
            if let emb = sentEmb, !focus.isEmpty, ranked.count > 2 {
                ranked.sort { lhs, rhs in
                    let d1 = emb.distance(between: focus, and: String(lhs.prefix(320)), distanceType: .cosine)
                    let d2 = emb.distance(between: focus, and: String(rhs.prefix(320)), distanceType: .cosine)
                    return d1 < d2
                }
            }
            let snippet = String(ranked.joined(separator: "\n").prefix(perDocBudget))
            selectedDigestParts.append("=== SOURCE: \(doc.name) ===\n\(snippet)")
        }
        let corpusPromptBlock = selectedDigestParts.joined(separator: "\n\n")
        onSubProgress?(0.45)

        struct FindingItem {
            let kind: String
            let headline: String
            let detail: String
            let sources: [String]
        }
        struct MatrixRowItem {
            let dimension: String
            let entries: [String]
        }

        let langName = activeLocalizedLanguageName()
        var title = String(localized: "Cross-Document Research Matrix")
        var executiveSummary = String(localized: "Synthesized \(docs.count) source documents on-device with Apple NaturalLanguage and FoundationModels.")
        var findings: [FindingItem] = []
        var matrixRows: [MatrixRowItem] = []

        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let focusClause = focus.isEmpty ? "" : "\nUser research focus: \(focus)"
            let prompt = """
            Analyze and cross-reference these \(docs.count) source documents strictly in \(langName).\(focusClause)
            Identify areas of consensus, contradictions/divergences, and unique key insights, citing the exact source filenames. Also build a clean comparative matrix across the sources.

            \(corpusPromptBlock)
            """
            if let resp = try? await StudioOnDeviceModelProvider.makePermissiveLocalSession(
                instructions: "You are an objective research analyst synthesizing multiple documents with explicit source citations strictly in \(langName)."
            ).respond(to: prompt, generating: GenerableResearchMatrix.self, options: GenerationOptions(samplingMode: .greedy)) {
                let c = resp.content
                if !c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = c.title }
                if !c.executiveSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { executiveSummary = c.executiveSummary }
                findings = c.findings.map {
                    FindingItem(
                        kind: $0.kind,
                        headline: $0.headline.trimmingCharacters(in: .whitespacesAndNewlines),
                        detail: $0.detail.trimmingCharacters(in: .whitespacesAndNewlines),
                        sources: $0.sources.isEmpty ? [docs[0].name] : $0.sources
                    )
                }.filter { !$0.headline.isEmpty }
                matrixRows = c.matrixRows.map {
                    MatrixRowItem(dimension: $0.dimension.trimmingCharacters(in: .whitespacesAndNewlines), entries: $0.entries)
                }.filter { !$0.dimension.isEmpty }
            }
        }
        #endif

        // Deterministic fallback synthesis if Apple Intelligence unavailable
        if findings.isEmpty {
            for doc in docs {
                let firstLine = doc.passages.first.map { String($0.prefix(150)) } ?? String(doc.text.prefix(150))
                findings.append(FindingItem(
                    kind: "insight",
                    headline: doc.name,
                    detail: firstLine,
                    sources: [doc.name]
                ))
            }
        }
        if matrixRows.isEmpty {
            matrixRows.append(MatrixRowItem(
                dimension: String(localized: "Document Length"),
                entries: docs.map { "\($0.name): \($0.text.count.formatted()) chars" }
            ))
        }

        onSubProgress?(0.82)
        let docNamesJSON = "[\(docs.map { "\"\(jsEscape($0.name))\"" }.joined(separator: ","))]"
        let findingsJSON: String = {
            let items = findings.enumerated().map { idx, f in
                let srcs = f.sources.map { "\"\(jsEscape($0))\"" }.joined(separator: ",")
                return "{\"id\":\(idx + 1),\"kind\":\"\(jsEscape(f.kind))\",\"headline\":\"\(jsEscape(f.headline))\",\"detail\":\"\(jsEscape(f.detail))\",\"sources\":[\(srcs)]}"
            }.joined(separator: ",")
            return "[\(items)]"
        }()

        let matrixHTML = matrixRows.map { row in
            let cells = row.entries.map { "<div class=\"mcell\">\(htmlEscape($0))</div>" }.joined()
            return "<div class=\"mrow\"><div class=\"mdim\">\(htmlEscape(row.dimension))</div><div class=\"mentries\">\(cells)</div></div>"
        }.joined()

        let html = """
        <!DOCTYPE html>
        <html lang="\(htmlEscape(resolvedActiveAppLanguageCode()))">
        <head>
        <meta charset="UTF-8"/>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <meta name="theme-color" content="#2563EB"/>
        <meta name="theme-color-secondary" content="#8B5CF6"/>
        <title>\(htmlEscape(title))</title>
        <style>
        :root{color-scheme:light dark;--bg:#f4f7fc;--glass:rgba(255,255,255,.78);--border:rgba(15,23,42,.09);--text:#0f172a;--muted:#64748b;--accent:#2563eb;--accent2:#8b5cf6;--ok:#10b981;--warn:#f59e0b;}
        @media(prefers-color-scheme:dark){:root{--bg:#090d16;--glass:rgba(22,30,48,.74);--border:rgba(255,255,255,.11);--text:#f8fafc;--muted:#94a3b8;--accent:#60a5fa;--accent2:#a78bfa;--ok:#34d399;--warn:#fbbf24;}}
        *{box-sizing:border-box}
        body{margin:0;font-family:-apple-system,BlinkMacSystemFont,"SF Pro Display",sans-serif;background:radial-gradient(circle at 10% 8%,rgba(37,99,235,.15),transparent 42%),radial-gradient(circle at 90% 90%,rgba(139,92,246,.14),transparent 42%),var(--bg);color:var(--text);padding:22px;line-height:1.5}
        .wrap{max-width:900px;margin:0 auto;display:grid;gap:16px}
        .card{background:var(--glass);border:1px solid var(--border);border-radius:22px;padding:20px;backdrop-filter:blur(22px)}
        h1{margin:0;font-size:1.35rem;letter-spacing:-.02em}
        .sub{margin:6px 0 0;color:var(--muted);font-size:.88rem}
        .bar{display:flex;flex-wrap:wrap;gap:6px;margin-top:12px}
        .chip{border:1px solid var(--border);background:rgba(127,127,127,.07);color:var(--text);padding:5px 11px;border-radius:999px;font-size:.74rem;font-weight:600;cursor:pointer;transition:.16s}
        .chip.active{background:linear-gradient(135deg,var(--accent),var(--accent2));color:#fff;border-color:transparent}
        .grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(250px,1fr));gap:12px}
        .fcard{padding:14px;border-radius:16px;border:1px solid var(--border);background:rgba(127,127,127,.04)}
        .tag{display:inline-block;font-size:.66rem;font-weight:700;text-transform:uppercase;padding:2px 8px;border-radius:999px;margin-bottom:6px}
        .tag.consensus{background:rgba(16,185,129,.16);color:var(--ok)}
        .tag.conflict{background:rgba(245,158,11,.18);color:var(--warn)}
        .tag.insight{background:rgba(37,99,235,.15);color:var(--accent)}
        .fcard h3{margin:0 0 6px;font-size:.94rem}
        .fcard p{margin:0 0 10px;font-size:.82rem;color:var(--muted)}
        .cites{display:flex;flex-wrap:wrap;gap:5px}
        .cite{font-size:.68rem;font-weight:600;padding:2px 8px;border-radius:999px;background:rgba(139,92,246,.13);color:var(--accent2)}
        .mrow{padding:11px 0;border-bottom:1px solid var(--border);display:grid;gap:6px}
        .mrow:last-child{border:none}
        .mdim{font-size:.82rem;font-weight:700;color:var(--accent)}
        .mentries{display:grid;grid-template-columns:repeat(auto-fit,minmax(200px,1fr));gap:8px}
        .mcell{font-size:.8rem;padding:8px 10px;border-radius:10px;background:rgba(127,127,127,.06);border:1px solid var(--border)}
        </style>
        </head>
        <body>
        <div class="wrap">
          <div class="card">
            <h1>\(htmlEscape(title))</h1>
            <p class="sub">\(htmlEscape(executiveSummary))</p>
            <div class="bar" id="kindBar">
              <button class="chip active" onclick="setKind('all',this)">All (\(findings.count))</button>
              <button class="chip" onclick="setKind('consensus',this)">Consensus</button>
              <button class="chip" onclick="setKind('conflict',this)">Conflicts</button>
              <button class="chip" onclick="setKind('insight',this)">Insights</button>
            </div>
            <div class="bar" id="srcBar"></div>
          </div>
          <div class="grid" id="findingsGrid"></div>
          <div class="card">
            <div style="font-size:.82rem;font-weight:700;color:var(--muted);margin-bottom:6px">Comparative Fact Matrix</div>
            \(matrixHTML)
          </div>
        </div>
        <script>
        const DOCS=\(docNamesJSON);
        const FINDINGS=\(findingsJSON);
        let activeKind='all', activeSrc='all';
        const srcBar=document.getElementById('srcBar');
        ['all',...DOCS].forEach((d,i)=>{
          const b=document.createElement('button');
          b.className='chip'+(i===0?' active':'');
          b.textContent=i===0?'All Sources ('+DOCS.length+')':d;
          b.onclick=()=>{activeSrc=d;[...srcBar.children].forEach(c=>c.classList.remove('active'));b.classList.add('active');render();};
          srcBar.appendChild(b);
        });
        function setKind(k,btn){activeKind=k;[...document.getElementById('kindBar').children].forEach(c=>c.classList.remove('active'));btn.classList.add('active');render();}
        function render(){
          const g=document.getElementById('findingsGrid');
          const list=FINDINGS.filter(f=>(activeKind==='all'||f.kind===activeKind)&&(activeSrc==='all'||f.sources.includes(activeSrc)));
          g.innerHTML=list.map(f=>`<div class="fcard"><span class="tag ${f.kind}">${f.kind}</span><h3>${f.headline}</h3><p>${f.detail}</p><div class="cites">${f.sources.map(s=>`<span class="cite">${s}</span>`).join('')}</div></div>`).join('');
        }
        render();
        </script>
        </body>
        </html>
        """

        let outDir = try studioOutputDirectory()
        let destURL = outDir.appending(path: "ResearchMatrix_\(UUID().uuidString.prefix(5)).html", directoryHint: .notDirectory)
        try html.write(to: destURL, atomically: true, encoding: .utf8)

        let mdSummary = (["# \(title)", "", executiveSummary, ""] + findings.prefix(6).map { f in
            "- **[\(f.kind.uppercased())] \(f.headline)** — \(f.detail) (`\(f.sources.joined(separator: ", "))`)"
        }).joined(separator: "\n")

        onSubProgress?(1.0)
        return (
            output: makeOutputFile(url: destURL, filename: "Research_Citation_Matrix.html"),
            summaryText: mdSummary,
            documentCount: docs.count,
            findingCount: findings.count
        )
    }

    // MARK: - Internal Helpers

    private static func scheduleOfflineBuffer(_ player: AVAudioPlayerNode, _ buffer: AVAudioPCMBuffer) {
        player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    private static func writeStereoPCMToM4A(
        left: [Float],
        right: [Float],
        sampleRate: Double,
        destinationURL: URL
    ) throws {
        let frameCount = min(left.count, right.count)
        guard frameCount > 0,
              let stereoFmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2) else {
            throw StudioQuantumEngineError.midiSynthesisFailed
        }
        try? OutputPathUtilities.removeFileIfExists(at: destinationURL)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000
        ]
        let audioFile = try AVAudioFile(
            forWriting: destinationURL,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        let chunkFrames = 16_384
        var offset = 0
        while offset < frameCount {
            let n = min(chunkFrames, frameCount - offset)
            guard let buf = AVAudioPCMBuffer(pcmFormat: stereoFmt, frameCapacity: AVAudioFrameCount(n)) else {
                throw StudioQuantumEngineError.midiSynthesisFailed
            }
            buf.frameLength = AVAudioFrameCount(n)
            if let ch0 = buf.floatChannelData?[0], let ch1 = buf.floatChannelData?[1] {
                left.withUnsafeBufferPointer { lPtr in
                    ch0.update(from: lPtr.baseAddress! + offset, count: n)
                }
                right.withUnsafeBufferPointer { rPtr in
                    ch1.update(from: rPtr.baseAddress! + offset, count: n)
                }
            }
            try audioFile.write(from: buf)
            offset += n
        }
    }

    private static func extractTextFromSingleFile(_ file: IntentFile) async -> String {
        guard let src = try? materialize(file, fallbackExtension: "txt") else { return "" }
        defer { if src.ownsTemp { try? OutputPathUtilities.removeFileIfExists(at: src.url) } }
        let ext = src.url.pathExtension.lowercased()
        if ext == "pdf" {
            let pdfText: String = SecurityScopedResourceAccess.withAccess(to: src.url) {
                guard let doc = PDFDocument(url: src.url) else { return "" }
                var chunks: [String] = []
                for p in 0..<min(doc.pageCount, 24) {
                    if let s = doc.page(at: p)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                        chunks.append("[Page \(p + 1)] \(s)")
                    }
                }
                return chunks.joined(separator: "\n\n")
            }
            if !pdfText.isEmpty { return pdfText }
        }
        if StudioWorkspaceModel.isImageFile(file), let cg = loadOrientedCGImage(from: src.url, maxPixelSize: 2000) {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            if (try? handler.perform([req])) != nil, let obs = req.results {
                return obs.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }
        }
        if let data = try? Data(contentsOf: src.url, options: .mappedIfSafe) {
            return StudioAdvancedEngines.decodeTextData(Data(data.prefix(250_000)))
        }
        return ""
    }

    private static func loadOrientedCGImage(from url: URL, maxPixelSize: Int) -> CGImage? {
        SecurityScopedResourceAccess.withAccess(to: url) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
    }

    private static func materialize(_ file: IntentFile, fallbackExtension: String) throws -> (url: URL, ownsTemp: Bool) {
        if let existing = file.fileURL, FileManager.default.fileExists(atPath: existing.path(percentEncoded: false)) {
            return (existing, false)
        }
        let dir = URL.temporaryDirectory.appending(path: "StudioQuantumTemp", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        let ext = URL(filePath: file.filename).pathExtension.isEmpty ? fallbackExtension : URL(filePath: file.filename).pathExtension
        let tempURL = dir.appending(path: "\(UUID().uuidString).\(ext)", directoryHint: .notDirectory)
        try file.data.write(to: tempURL, options: .atomic)
        return (tempURL, true)
    }

    private static func studioOutputDirectory() throws -> URL {
        let dir = URL.temporaryDirectory.appending(path: "StudioOutputs", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: nil)
        return dir
    }

    private static func makeOutputFile(url: URL, filename: String) -> StudioOutputFile {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        let ext = url.pathExtension.uppercased()
        return StudioOutputFile(url: url, filename: filename, sizeBytes: size, fileExtension: ext)
    }

    private static func safeStem(from filename: String, fallback: String) -> String {
        let base = URL(filePath: filename).deletingPathExtension().lastPathComponent
        let cleaned = base.replacingOccurrences(of: #"[^\p{L}\p{N}_\-]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        return cleaned.isEmpty ? fallback : String(cleaned.prefix(40))
    }

    private static func resolvedActiveAppLanguageCode() -> String {
        let raw = (Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en").lowercased()
        if raw.hasPrefix("ko") { return "ko" }
        if raw.hasPrefix("ja") { return "ja" }
        if raw.hasPrefix("zh-hant") || raw.hasPrefix("zh-tw") || raw.hasPrefix("zh-hk") { return "zh-Hant" }
        if raw.hasPrefix("zh") { return "zh-Hans" }
        if raw.hasPrefix("de") { return "de" }
        if raw.hasPrefix("es") { return "es" }
        if raw.hasPrefix("fr") { return "fr" }
        if raw.hasPrefix("it") { return "it" }
        if raw.hasPrefix("pt") { return "pt-BR" }
        return "en"
    }

    private static func activeLocalizedLanguageName() -> String {
        switch resolvedActiveAppLanguageCode() {
        case "ko": return "Korean"
        case "ja": return "Japanese"
        case "zh-Hans": return "Simplified Chinese"
        case "zh-Hant": return "Traditional Chinese"
        case "de": return "German"
        case "es": return "Spanish"
        case "fr": return "French"
        case "it": return "Italian"
        case "pt-BR": return "Brazilian Portuguese"
        default: return "English"
        }
    }

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func jsEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "")
    }
}
