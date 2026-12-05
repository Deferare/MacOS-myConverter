import Foundation

// MARK: - Lightweight Binary Container Header Probe (FLAC / OGG / Opus / Matroska / WebM)

nonisolated enum LightweightContainerHeaderProbe {
    struct ProbedMetadata: Sendable {
        var durationSeconds: Double?
        var pixelWidth: Int?
        var pixelHeight: Int?
        var nominalFrameRate: Double?
        var videoCodec: String?
        var audioCodec: String?
        var audioBitRateBps: Double?
        var audioSampleRateHz: Int?
        var audioChannelCount: Int?
        var audioBitsPerChannel: Int?
        var hasAudioTrack: Bool?
        var audioTrackCount: Int?
        var audioCodecs: [String]?
        var videoIsHDR: Bool?
        var videoIsTenBit: Bool?
        var videoHasAlpha: Bool?
    }

    static func probe(url: URL, fileSizeBytes: Int64?) -> ProbedMetadata? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        guard let head = try? handle.read(upToCount: 131_072), head.count >= 12 else {
            return nil
        }

        // 1. FLAC ("fLaC", including ID3v2-tagged FLAC files)
        if head[0] == 0x66 && head[1] == 0x4C && head[2] == 0x61 && head[3] == 0x43 {
            return parseFLAC(head: head, at: 0)
        }
        if let flacOffset = id3v2PayloadOffset(in: head) {
            if flacOffset + 42 <= head.count,
               head[flacOffset] == 0x66, head[flacOffset + 1] == 0x4C,
               head[flacOffset + 2] == 0x61, head[flacOffset + 3] == 0x43 {
                return parseFLAC(head: head, at: flacOffset)
            } else if (try? handle.seek(toOffset: UInt64(flacOffset))) != nil,
                      let flacHead = try? handle.read(upToCount: 64),
                      flacHead.count >= 42,
                      flacHead[0] == 0x66, flacHead[1] == 0x4C,
                      flacHead[2] == 0x61, flacHead[3] == 0x43 {
                return parseFLAC(head: flacHead, at: 0)
            }
        }

        // 2. OGG ("OggS") - Opus, Vorbis, Ogg FLAC, Theora
        if head[0] == 0x4F && head[1] == 0x67 && head[2] == 0x67 && head[3] == 0x53 {
            let tail: Data
            if let fileSizeBytes, fileSizeBytes > Int64(head.count) {
                let tailLen = min(Int64(65_536), fileSizeBytes)
                let offset = UInt64(max(0, fileSizeBytes - tailLen))
                if (try? handle.seek(toOffset: offset)) != nil,
                   let readTail = try? handle.read(upToCount: Int(tailLen)) {
                    tail = readTail
                } else {
                    tail = head
                }
            } else {
                tail = head
            }
            return parseOGG(head: head, tail: tail)
        }

        // 3. Matroska / WebM (EBML magic: 0x1A 0x45 0xDF 0xA3)
        if head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3 {
            return parseMatroska(head: head)
        }

        return nil
    }

    // MARK: FLAC

    private static func id3v2PayloadOffset(in head: Data) -> Int? {
        guard head.count >= 10,
              head[0] == 0x49, head[1] == 0x44, head[2] == 0x33,
              head[3] != 0xFF, head[4] != 0xFF,
              (head[6] & 0x80) == 0, (head[7] & 0x80) == 0,
              (head[8] & 0x80) == 0, (head[9] & 0x80) == 0 else {
            return nil
        }
        let tagSize = (Int(head[6]) << 21) | (Int(head[7]) << 14) | (Int(head[8]) << 7) | Int(head[9])
        let hasFooter = (head[5] & 0x10) != 0
        let offset = 10 + tagSize + (hasFooter ? 10 : 0)
        return offset > 10 ? offset : nil
    }

    private static func parseFLAC(head: Data, at baseOffset: Int) -> ProbedMetadata? {
        // STREAMINFO block must be the first metadata block at baseOffset + 4 (4-byte header + 34-byte body)
        guard baseOffset >= 0, baseOffset + 42 <= head.count else { return nil }
        let blockType = head[baseOffset + 4] & 0x7F
        guard blockType == 0 else { return nil }
        let blockLength = (Int(head[baseOffset + 5]) << 16) | (Int(head[baseOffset + 6]) << 8) | Int(head[baseOffset + 7])
        guard blockLength >= 34 else { return nil }

        // Bytes 18..25 of STREAMINFO (offset 8 + 10 = 18):
        // 20 bits sampleRate, 3 bits (channels-1), 5 bits (bitsPerSample-1), 36 bits totalSamples
        let b0 = UInt64(head[baseOffset + 18])
        let b1 = UInt64(head[baseOffset + 19])
        let b2 = UInt64(head[baseOffset + 20])
        let b3 = UInt64(head[baseOffset + 21])
        let b4 = UInt64(head[baseOffset + 22])
        let b5 = UInt64(head[baseOffset + 23])
        let b6 = UInt64(head[baseOffset + 24])
        let b7 = UInt64(head[baseOffset + 25])

        let sampleRate = Int((b0 << 12) | (b1 << 4) | (b2 >> 4))
        let channels = Int(((b2 >> 1) & 0x07) + 1)
        let bitsPerSample = Int((((b2 & 0x01) << 4) | (b3 >> 4)) + 1)
        let totalSamples = ((b3 & 0x0F) << 32) | (b4 << 24) | (b5 << 16) | (b6 << 8) | b7

        guard sampleRate > 0 else { return nil }
        var result = ProbedMetadata()
        result.audioCodec = "flac"
        result.audioCodecs = ["flac"]
        result.audioSampleRateHz = sampleRate
        result.audioChannelCount = channels
        result.audioBitsPerChannel = bitsPerSample
        result.hasAudioTrack = true
        result.audioTrackCount = 1
        if totalSamples > 0 {
            result.durationSeconds = Double(totalSamples) / Double(sampleRate)
        }
        return result
    }

    // MARK: OGG (Opus / Vorbis / Ogg FLAC)

    private static func parseOGG(head: Data, tail: Data) -> ProbedMetadata? {
        guard head.count >= 28 else { return nil }
        let pageSegments = Int(head[26])
        let payloadOffset = 27 + pageSegments
        guard payloadOffset + 8 <= head.count else { return nil }

        var result = ProbedMetadata()
        var granuleRate: Double?
        var preSkipSamples: UInt64 = 0

        let payload = head.subdata(in: payloadOffset..<min(head.count, payloadOffset + 64))
        if payload.count >= 19, String(data: payload.prefix(8), encoding: .ascii) == "OpusHead" {
            let channels = Int(payload[9])
            preSkipSamples = UInt64(payload[10]) | (UInt64(payload[11]) << 8)
            result.audioCodec = "opus"
            result.audioCodecs = ["opus"]
            result.audioSampleRateHz = 48_000
            result.audioChannelCount = max(1, channels)
            result.hasAudioTrack = true
            result.audioTrackCount = 1
            granuleRate = 48_000.0
        } else if payload.count >= 28,
                  payload[0] == 0x01,
                  String(data: payload.subdata(in: 1..<7), encoding: .ascii) == "vorbis" {
            let channels = Int(payload[11])
            let sampleRate = Int(readUInt32LE(payload, at: 12))
            let nominalBitrate = Int(Int32(bitPattern: readUInt32LE(payload, at: 20)))
            result.audioCodec = "vorbis"
            result.audioCodecs = ["vorbis"]
            if sampleRate > 0 {
                result.audioSampleRateHz = sampleRate
                granuleRate = Double(sampleRate)
            }
            if channels > 0 {
                result.audioChannelCount = channels
            }
            if nominalBitrate > 0 && nominalBitrate < 2_000_000 {
                result.audioBitRateBps = Double(nominalBitrate)
            }
            result.hasAudioTrack = true
            result.audioTrackCount = 1
        } else if payload.count >= 5,
                  payload[0] == 0x7F,
                  String(data: payload.subdata(in: 1..<5), encoding: .ascii) == "FLAC" {
            // Ogg FLAC mapping header is 9 bytes followed immediately by the native "fLaC" STREAMINFO block.
            let embeddedFLACOffset = payloadOffset + 9
            if embeddedFLACOffset + 42 <= head.count,
               head[embeddedFLACOffset] == 0x66,
               head[embeddedFLACOffset + 1] == 0x4C,
               head[embeddedFLACOffset + 2] == 0x61,
               head[embeddedFLACOffset + 3] == 0x43,
               let parsedFLAC = parseFLAC(head: head, at: embeddedFLACOffset) {
                result = parsedFLAC
                if let sr = parsedFLAC.audioSampleRateHz, sr > 0 {
                    granuleRate = Double(sr)
                }
            } else {
                result.audioCodec = "flac"
                result.audioCodecs = ["flac"]
                result.hasAudioTrack = true
                result.audioTrackCount = 1
            }
        } else {
            return nil
        }

        let targetSerial = readUInt32LE(head, at: 14)
        if let granuleRate, granuleRate > 0,
           let lastGranule = findLastOggGranulePosition(in: tail, matchingSerial: targetSerial) {
            if lastGranule > preSkipSamples {
                result.durationSeconds = Double(lastGranule - preSkipSamples) / granuleRate
            }
        }
        return result
    }

    private static func findLastOggGranulePosition(in data: Data, matchingSerial: UInt32) -> UInt64? {
        guard data.count >= 27 else { return nil }
        var fallbackGranule: UInt64?
        var idx = data.count - 27
        while idx >= 0 {
            if data[idx] == 0x4F && data[idx + 1] == 0x67 && data[idx + 2] == 0x67 && data[idx + 3] == 0x53 {
                let granule = readUInt64LE(data, at: idx + 6)
                if granule != UInt64.max && granule > 0 {
                    let pageSerial = readUInt32LE(data, at: idx + 14)
                    if pageSerial == matchingSerial {
                        return granule
                    }
                    if fallbackGranule == nil {
                        fallbackGranule = granule
                    }
                }
            }
            idx -= 1
        }
        return fallbackGranule
    }

    // MARK: Matroska / WebM (EBML)

    private static func parseMatroska(head: Data) -> ProbedMetadata? {
        var result = ProbedMetadata()
        var timecodeScaleNs: Double = 1_000_000.0
        var rawDuration: Double?
        var audioCodecs: [String] = []
        var audioTrackCount = 0

        var cursor = 0
        // Skip EBML header element
        guard let (ebmlID, _, ebmlBodyEnd) = readEBMLElement(head, at: cursor, limit: head.count),
              ebmlID == 0x1A45DFA3 else {
            return nil
        }
        cursor = ebmlBodyEnd

        // Enter Segment (0x18538067)
        guard cursor < head.count,
              let (segID, segBodyStart, _) = readEBMLElement(head, at: cursor, limit: head.count),
              segID == 0x18538067 else {
            return nil
        }
        cursor = segBodyStart

        // Scan top-level Segment children (Info 0x1549A966, Tracks 0x1654AE6B) until Cluster (0x1F43B675)
        while cursor < head.count {
            guard let (elemID, bodyStart, bodyEnd) = readEBMLElement(head, at: cursor, limit: head.count) else { break }
            if elemID == 0x1F43B675 { break } // Cluster starts media payloads

            if elemID == 0x1549A966 { // Info
                var infoCursor = bodyStart
                while infoCursor < bodyEnd {
                    guard let (id, valStart, valEnd) = readEBMLElement(head, at: infoCursor, limit: bodyEnd) else { break }
                    if id == 0x2AD7B1 { // TimecodeScale
                        let scale = readEBMLUInt(head, from: valStart, to: valEnd)
                        if scale > 0 { timecodeScaleNs = Double(scale) }
                    } else if id == 0x4489 { // Duration (float32 or float64)
                        rawDuration = readEBMLFloat(head, from: valStart, to: valEnd)
                    }
                    if valEnd <= infoCursor { break }
                    infoCursor = valEnd
                }
            } else if elemID == 0x1654AE6B { // Tracks
                var tracksCursor = bodyStart
                while tracksCursor < bodyEnd {
                    guard let (id, entryStart, entryEnd) = readEBMLElement(head, at: tracksCursor, limit: bodyEnd) else { break }
                    if id == 0xAE { // TrackEntry
                        parseMatroskaTrackEntry(
                            head,
                            from: entryStart,
                            to: entryEnd,
                            result: &result,
                            audioCodecs: &audioCodecs,
                            audioTrackCount: &audioTrackCount
                        )
                    }
                    if entryEnd <= tracksCursor { break }
                    tracksCursor = entryEnd
                }
            }
            if bodyEnd <= cursor { break }
            cursor = bodyEnd
        }

        if let rawDuration, rawDuration.isFinite, rawDuration > 0 {
            let seconds = (rawDuration * timecodeScaleNs) / 1_000_000_000.0
            if seconds.isFinite, seconds > 0 {
                result.durationSeconds = seconds
            }
        }
        if audioTrackCount > 0 {
            result.hasAudioTrack = true
            result.audioTrackCount = audioTrackCount
            if !audioCodecs.isEmpty {
                result.audioCodecs = audioCodecs
            }
        } else if result.videoCodec != nil {
            result.hasAudioTrack = false
            result.audioTrackCount = 0
        }

        if result.durationSeconds == nil && result.videoCodec == nil && result.audioCodec == nil {
            return nil
        }
        return result
    }

    private static func parseMatroskaTrackEntry(
        _ data: Data,
        from start: Int,
        to end: Int,
        result: inout ProbedMetadata,
        audioCodecs: inout [String],
        audioTrackCount: inout Int
    ) {
        var trackType: UInt64 = 0
        var codecID: String?
        var defaultDurationNs: UInt64 = 0
        var videoW: Int?
        var videoH: Int?
        var videoIsHDR = false
        var videoIsTenBit = false
        var videoHasAlpha = false
        var audioRate: Int?
        var audioCh: Int?
        var audioBits: Int?

        var cursor = start
        while cursor < end {
            guard let (id, valStart, valEnd) = readEBMLElement(data, at: cursor, limit: end) else { break }
            switch id {
            case 0x83: // TrackType (1 = video, 2 = audio)
                trackType = readEBMLUInt(data, from: valStart, to: valEnd)
            case 0x86: // CodecID
                codecID = String(data: data.subdata(in: valStart..<valEnd), encoding: .ascii)?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
            case 0x23E383: // DefaultDuration (nanoseconds per frame)
                defaultDurationNs = readEBMLUInt(data, from: valStart, to: valEnd)
            case 0xE0: // Video settings
                var vc = valStart
                while vc < valEnd {
                    guard let (vid, vstart, vend) = readEBMLElement(data, at: vc, limit: valEnd) else { break }
                    if vid == 0xB0 {
                        videoW = Int(exactly: readEBMLUInt(data, from: vstart, to: vend))
                    } else if vid == 0xBA {
                        videoH = Int(exactly: readEBMLUInt(data, from: vstart, to: vend))
                    } else if vid == 0x53C0 { // AlphaMode
                        if readEBMLUInt(data, from: vstart, to: vend) == 1 {
                            videoHasAlpha = true
                        }
                    } else if vid == 0x55B0 { // Colour
                        var cc = vstart
                        while cc < vend {
                            guard let (cid, cstart, cend) = readEBMLElement(data, at: cc, limit: vend) else { break }
                            if cid == 0x55B2 { // BitsPerChannel
                                if readEBMLUInt(data, from: cstart, to: cend) >= 10 {
                                    videoIsTenBit = true
                                }
                            } else if cid == 0x55BA { // TransferCharacteristics (16 = PQ, 18 = HLG)
                                let trc = readEBMLUInt(data, from: cstart, to: cend)
                                if trc == 16 || trc == 18 {
                                    videoIsHDR = true
                                    videoIsTenBit = true
                                }
                            }
                            if cend <= cc { break }
                            cc = cend
                        }
                    }
                    if vend <= vc { break }
                    vc = vend
                }
            case 0xE1: // Audio settings
                var ac = valStart
                while ac < valEnd {
                    guard let (aid, astart, aend) = readEBMLElement(data, at: ac, limit: valEnd) else { break }
                    if aid == 0xB5,
                       let sr = readEBMLFloat(data, from: astart, to: aend),
                       sr.isFinite, sr > 0, sr <= 1_000_000 {
                        audioRate = Int(sr.rounded())
                    } else if aid == 0x9F {
                        audioCh = Int(exactly: readEBMLUInt(data, from: astart, to: aend))
                    } else if aid == 0x6264 {
                        audioBits = Int(exactly: readEBMLUInt(data, from: astart, to: aend))
                    }
                    if aend <= ac { break }
                    ac = aend
                }
            default:
                break
            }
            if valEnd <= cursor { break }
            cursor = valEnd
        }

        if trackType == 1, result.videoCodec == nil {
            result.videoCodec = mapMatroskaVideoCodec(codecID)
            if let videoW, let videoH, videoW > 0, videoH > 0 {
                result.pixelWidth = videoW
                result.pixelHeight = videoH
            }
            if videoIsHDR {
                result.videoIsHDR = true
            }
            if videoIsTenBit {
                result.videoIsTenBit = true
            }
            if videoHasAlpha {
                result.videoHasAlpha = true
            }
            if defaultDurationNs > 0 {
                let fps = 1_000_000_000.0 / Double(defaultDurationNs)
                if fps.isFinite && fps >= 1.0 && fps <= 240.0 {
                    result.nominalFrameRate = fps
                }
            }
        } else if trackType == 2 {
            audioTrackCount += 1
            let mapped = mapMatroskaAudioCodec(codecID, bits: audioBits)
            if let mapped {
                audioCodecs.append(mapped)
            }
            if result.audioCodec == nil {
                result.audioCodec = mapped
                result.audioSampleRateHz = audioRate
                result.audioChannelCount = audioCh
                result.audioBitsPerChannel = audioBits
            }
        }
    }

    private static func mapMatroskaVideoCodec(_ codecID: String?) -> String? {
        guard let id = codecID?.uppercased() else { return nil }
        return switch id {
        case "V_VP9": "vp9"
        case "V_VP8": "vp8"
        case "V_AV1": "av1"
        case "V_MPEG4/ISO/AVC": "h264"
        case "V_MPEGH/ISO/HEVC": "hevc"
        case _ where id.hasPrefix("V_MPEG4/"): "mpeg4"
        case "V_MPEG2": "mpeg2video"
        case "V_PRORES": "prores"
        case "V_MJPEG": "mjpeg"
        case "V_THEORA": "theora"
        default: nil
        }
    }

    private static func mapMatroskaAudioCodec(_ codecID: String?, bits: Int?) -> String? {
        guard let id = codecID?.uppercased() else { return nil }
        return switch id {
        case "A_OPUS": "opus"
        case "A_VORBIS": "vorbis"
        case _ where id.hasPrefix("A_AAC"): "aac"
        case "A_FLAC": "flac"
        case "A_ALAC": "alac"
        case "A_MPEG/L3": "mp3"
        case "A_AC3": "ac3"
        case "A_EAC3": "eac3"
        case "A_PCM/FLOAT/IEEE": "pcm_f32le"
        case "A_PCM/INT/LIT":
            (bits ?? 16) >= 32 ? "pcm_s32le" : ((bits ?? 16) >= 24 ? "pcm_s24le" : "pcm_s16le")
        case "A_PCM/INT/BIG":
            (bits ?? 16) >= 32 ? "pcm_s32be" : ((bits ?? 16) >= 24 ? "pcm_s24be" : "pcm_s16be")
        default: nil
        }
    }

    private static func readEBMLElement(
        _ data: Data,
        at offset: Int,
        limit: Int
    ) -> (id: UInt32, bodyStart: Int, bodyEnd: Int)? {
        let bound = min(limit, data.count)
        guard offset >= 0, offset < bound else { return nil }
        let firstIDByte = data[offset]
        guard firstIDByte != 0 else { return nil }
        let idLen = firstIDByte.leadingZeroBitCount + 1
        guard idLen <= 4, offset + idLen < bound else { return nil }
        var id: UInt32 = 0
        for i in 0..<idLen {
            id = (id << 8) | UInt32(data[offset + i])
        }

        let sizeOffset = offset + idLen
        guard sizeOffset < bound else { return nil }
        let firstSizeByte = data[sizeOffset]
        guard firstSizeByte != 0 else { return nil }
        let sizeLen = firstSizeByte.leadingZeroBitCount + 1
        guard sizeLen <= 8, sizeOffset + sizeLen <= bound else { return nil }

        let mask: UInt8 = sizeLen == 8 ? 0x00 : UInt8(0xFF >> sizeLen)
        var size = UInt64(firstSizeByte & mask)
        for i in 1..<sizeLen {
            size = (size << 8) | UInt64(data[sizeOffset + i])
        }
        let bodyStart = sizeOffset + sizeLen
        let remaining = bound - bodyStart
        guard remaining >= 0 else { return nil }
        let bodyEnd = bodyStart + Int(min(size, UInt64(remaining)))
        return (id, bodyStart, bodyEnd)
    }

    private static func readEBMLUInt(_ data: Data, from start: Int, to end: Int) -> UInt64 {
        guard start >= 0, end >= start, end <= data.count else { return 0 }
        let len = min(8, end - start)
        var value: UInt64 = 0
        for i in 0..<len {
            value = (value << 8) | UInt64(data[start + i])
        }
        return value
    }

    private static func readEBMLFloat(_ data: Data, from start: Int, to end: Int) -> Double? {
        let len = end - start
        if len == 4 {
            let raw = UInt32(readEBMLUInt(data, from: start, to: end))
            return Double(Float(bitPattern: raw))
        }
        if len == 8 {
            let raw = readEBMLUInt(data, from: start, to: end)
            return Double(bitPattern: raw)
        }
        return nil
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt64LE(_ data: Data, at offset: Int) -> UInt64 {
        var val: UInt64 = 0
        for i in 0..<8 {
            val |= UInt64(data[offset + i]) << (i * 8)
        }
        return val
    }
}
