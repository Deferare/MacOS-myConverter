import Foundation
import Testing
@testable import MyConverterCore

@Suite("VideoEncodingSupport")
struct VideoEncodingSupportTests {
    @Test
    func parseSourceStreamMetadataExtractsHDRColorInfoAndSkipsAttachedPictures() {
        let sampleProbe = """
        Input #0, matroska,webm, from '/tmp/sample.mkv':
          Stream #0:0: Video: mjpeg (Baseline), yuvj420p(pc, bt470bg/unknown/unknown), 600x600, 90k tbr (attached pic)
          Stream #0:1(eng): Video: hevc (Main 10), yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67, progressive), 3840x2160 [SAR 1:1 DAR 16:9], 59.94 fps
          Stream #0:2(jpn): Audio: eac3, 48000 Hz, 5.1(side), fltp, 640 kb/s
        """

        let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: sampleProbe)
        #expect(metadata.videoCodec == "hevc")
        #expect(metadata.audioCodec == "eac3")
        #expect(metadata.audioSampleFormat == "fltp")
        #expect(metadata.audioSampleRateHz == 48_000)
        #expect(metadata.audioChannelCount == 6)
        #expect(metadata.pixelFormat == "yuv420p10le")
        #expect(metadata.isTenBit)
        #expect(metadata.colorRange == "tv")
        #expect(metadata.colorSpace == "bt2020nc")
        #expect(metadata.colorPrimaries == "bt2020")
        #expect(metadata.colorTransfer == "arib-std-b67")
        #expect(metadata.width == 3840)
        #expect(metadata.height == 2160)
        #expect(metadata.isHDR)
        #expect(metadata.hasEvenDimensions)
    }

    @Test
    func streamCopyCompatibilityAndHEVCTagging() {
        #expect(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "hevc", toMuxer: "mp4"))
        #expect(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "prores", toMuxer: "mov"))
        #expect(!FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "vp9", toMuxer: "mp4"))
        #expect(!FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "vp8", toMuxer: "mp4"))
        #expect(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "vp9", toMuxer: "webm"))

        #expect(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "eac3", toMuxer: "mp4"))
        #expect(!FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "opus", toMuxer: "mp4"))
        #expect(!FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "flac", toMuxer: "mp4"))
        #expect(!FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "dts", toMuxer: "mp4"))
        #expect(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "opus", toMuxer: "webm"))
        #expect(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "aac", toMuxer: "3gp"))
        #expect(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "mjpeg", toMuxer: "mov"))

        #expect(
            FFmpegVideoEncodingSupport.shouldApplyHEVCTagForStreamCopy(
                sourceVideoCodec: "hevc",
                resolvedMuxer: "mp4"
            )
        )
        #expect(
            !FFmpegVideoEncodingSupport.shouldApplyHEVCTagForStreamCopy(
                sourceVideoCodec: "h264",
                resolvedMuxer: "mp4"
            )
        )
    }

    @Test
    func qualityPresetsMapPerEncoderAndHDRProfile() {
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "h264_videotoolbox",
                preset: .best
            ) == ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "70", "-profile:v", "high"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "hevc_videotoolbox",
                preset: .high,
                preserveTenBitHDR: true
            ) == ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "62", "-profile:v", "main10"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_videotoolbox",
                preset: .best
            ) == ["-allow_sw", "1", "-power_efficient", "0", "-profile:v", "hq"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_ks",
                preset: .compact
            ) == ["-profile:v", "1"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libsvtav1",
                preset: .high
            ) == ["-crf", "22", "-preset", "6", "-svtav1-params", "tune=0"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libvpx-vp9",
                preset: .high
            ) == ["-b:v", "0", "-crf", "22", "-row-mt", "1", "-tile-columns", "2", "-cpu-used", "2"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libvpx-vp9",
                preset: .best,
                sourceMetadata: FFmpegSourceStreamMetadata(videoCodec: "hevc", width: 3840, height: 2160)
            ) == ["-b:v", "0", "-crf", "18", "-row-mt", "1", "-tile-columns", "3", "-tile-rows", "1", "-cpu-used", "1"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libvpx",
                preset: .high
            ) == ["-crf", "8", "-b:v", "8M", "-slices", "4"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libvpx-vp9",
                preserveTenBitHDR: false
            ) == ["-row-mt", "1", "-tile-columns", "2", "-cpu-used", "2"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libvpx-vp9",
                preserveTenBitHDR: false,
                targetResolution: (width: 3840, height: 2160)
            ) == ["-row-mt", "1", "-tile-columns", "3", "-tile-rows", "1", "-cpu-used", "2"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "hevc_videotoolbox",
                preserveTenBitHDR: true
            ) == ["-allow_sw", "1", "-power_efficient", "0", "-profile:v", "main10"]
        )
    }

    @Test
    func macOSVideoToolboxCapsLowBitRateSourcesAndKeepsCQForHighBitRateMasters() {
        let compressed4KSource = FFmpegSourceStreamMetadata(
            videoCodec: "h264",
            width: 3840,
            height: 2160,
            frameRate: 30,
            videoBitRateKbps: 10_000
        )
        let cappedFlags = FFmpegVideoEncodingSupport.qualityArguments(
            forVideoCodec: "hevc_videotoolbox",
            preset: .best,
            sourceMetadata: compressed4KSource
        )
        #expect(cappedFlags == ["-allow_sw", "1", "-power_efficient", "0", "-b:v", "9200k", "-profile:v", "main"])

        let highBitRateMaster = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            width: 3840,
            height: 2160,
            frameRate: 30,
            videoBitRateKbps: 80_000
        )
        let masterFlags = FFmpegVideoEncodingSupport.qualityArguments(
            forVideoCodec: "hevc_videotoolbox",
            preset: .best,
            sourceMetadata: highBitRateMaster
        )
        #expect(masterFlags == ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "70", "-profile:v", "main"])

        // Mid-bitrate 4K source (>= 50% of baseline) should stay on constant quality (-q:v)
        // rather than switching to average bitrate (-b:v).
        let midBitRate4KSource = FFmpegSourceStreamMetadata(
            videoCodec: "h264",
            width: 3840,
            height: 2160,
            frameRate: 30,
            videoBitRateKbps: 35_000
        )
        let midBitRateFlags = FFmpegVideoEncodingSupport.qualityArguments(
            forVideoCodec: "hevc_videotoolbox",
            preset: .best,
            sourceMetadata: midBitRate4KSource
        )
        #expect(midBitRateFlags == ["-allow_sw", "1", "-power_efficient", "0", "-q:v", "70", "-profile:v", "main"])
    }

    @Test
    func parseSourceStreamMetadataFallsBackToContainerBitRateAndDetectsAlpha() {
        let mkvProbe = """
        Input #0, matroska,webm, from '/tmp/sample.mkv':
          Duration: 00:05:00.00, start: 0.000000, bitrate: 10200 kb/s
          Stream #0:0: Video: vp9 (Profile 0), yuva420p(tv, bt709), 3840x2160, 30 fps
          Stream #0:1: Audio: opus, 48000 Hz, stereo, fltp, 160 kb/s
        """
        let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: mkvProbe)
        #expect(metadata.durationSeconds == 300.0)
        #expect(metadata.videoBitRateKbps == 10_040)
        #expect(metadata.audioBitRateKbps == 160)
        #expect(metadata.hasAlpha)
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_videotoolbox",
                preset: .high,
                sourceMetadata: metadata
            ) == ["-allow_sw", "1", "-power_efficient", "0", "-profile:v", "4444"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_ks",
                preset: .high,
                sourceMetadata: metadata
            ) == ["-profile:v", "4"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "prores_videotoolbox",
                preserveTenBitHDR: false,
                sourceMetadata: metadata
            ) == ["-allow_sw", "1", "-power_efficient", "0", "-profile:v", "4444"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "prores_ks",
                preserveTenBitHDR: false,
                sourceMetadata: metadata
            ) == ["-profile:v", "4"]
        )
    }

    @Test
    func videoToolboxToneMapFilterRespectsPortraitAndEvenDimensions() {
        let portraitHDR = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            audioCodec: "aac",
            pixelFormat: "yuv420p10le",
            colorSpace: "bt2020nc",
            colorPrimaries: "bt2020",
            colorTransfer: "smpte2084",
            width: 2160,
            height: 3840
        )

        let filter = FFmpegVideoEncodingSupport.makeVideoToolboxToneMapFilter(
            sourceMetadata: portraitHDR,
            targetResolution: (width: 1920, height: 1080)
        )
        #expect(
            filter ==
                "format=p010le,hwupload,scale_vt=w=1080:h=1920:color_matrix=bt709:color_primaries=bt709:color_transfer=bt709,hwdownload,format=p010le,format=yuv420p"
        )

        let softwareFilter = FFmpegVideoEncodingSupport.makeSoftwareToneMapFilter(
            sourceMetadata: portraitHDR,
            targetResolution: (width: 1920, height: 1080)
        )
        #expect(
            softwareFilter ==
                "scale=w=1080:h=1920:flags=lanczos,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc,zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
        )

        let partialMetadataHDR = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            colorTransfer: "arib-std-b67",
            width: 1920,
            height: 1080
        )
        let fallbackSoftwareFilter = FFmpegVideoEncodingSupport.makeSoftwareToneMapFilter(
            sourceMetadata: partialMetadataHDR,
            targetResolution: nil
        )
        #expect(
            fallbackSoftwareFilter ==
                "setparams=color_primaries=bt2020:color_trc=arib-std-b67:colorspace=bt2020nc,zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
        )
        #expect(
            FFmpegVideoEncodingSupport.makeSoftwareHDRToSDRToneMapChain(sourceMetadata: partialMetadataHDR) ==
                fallbackSoftwareFilter
        )
    }

    @Test
    func parseSourceStreamMetadataParsesDisplayMatrixRotationForPortraitHDRToneMapping() {
        let rotatedPortraitProbe = """
        Input #0, mov,mp4,m4a,3gp,3g2,mj2, from '/tmp/iphone_portrait_hdr.mov':
          Stream #0:0[0x1](und): Video: hevc (Main 10) (hvc1 / 0x31637668), yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67), 3840x2160, 48000 kb/s, 60 fps
            Side data:
              displaymatrix: rotation of -90.00 degrees
          Stream #0:1[0x2](und): Audio: aac (LC), 44100 Hz, stereo, fltp, 128 kb/s
        """

        let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: rotatedPortraitProbe)
        #expect(metadata.width == 3840)
        #expect(metadata.height == 2160)
        #expect(metadata.rotationDegrees == -90)
        #expect(metadata.isQuarterTurnRotated)
        #expect(metadata.orientedDimensions?.width == 2160)
        #expect(metadata.orientedDimensions?.height == 3840)

        let vtFilter = FFmpegVideoEncodingSupport.makeVideoToolboxToneMapFilter(
            sourceMetadata: metadata,
            targetResolution: (width: 1920, height: 1080)
        )
        #expect(vtFilter.contains("scale_vt=w=1080:h=1920:"))

        let swFilter = FFmpegVideoEncodingSupport.makeSoftwareToneMapFilter(
            sourceMetadata: metadata,
            targetResolution: (width: 1920, height: 1080)
        )
        #expect(swFilter.hasPrefix("scale=w=1080:h=1920:flags=lanczos,"))

        let multiVideoTrackProbe = """
        Input #0, mov,mp4,m4a,3gp,3g2,mj2, from '/tmp/dual_video.mov':
          Stream #0:0[0x1](und): Video: hevc (Main 10), yuv420p10le(tv, bt709), 3840x2160, 48000 kb/s, 60 fps
          Stream #0:1[0x2](und): Video: h264 (Main), yuv420p(tv, bt709), 1920x1080, 4000 kb/s, 30 fps
            Side data:
              displaymatrix: rotation of -90.00 degrees
        """
        let multiMeta = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: multiVideoTrackProbe)
        #expect(multiMeta.videoCodec == "hevc")
        #expect(multiMeta.rotationDegrees == nil)
        #expect(!multiMeta.hasNonZeroRotation)
        #expect(multiMeta.orientedDimensions?.width == 3840)
        #expect(multiMeta.orientedDimensions?.height == 2160)
    }

    @Test
    func parseSourceStreamMetadataExtractsVideoBitRateAndFrameRate() {
        let av1Probe = """
        Input #0, mov,mp4,m4a,3gp,3g2,mj2, from '/tmp/8k.mp4':
          Stream #0:0[0x1](und): Video: av1 (Main) (av01 / 0x31307661), yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67), 7680x4320 [SAR 1:1 DAR 16:9], 52558 kb/s, 60 fps, 60 tbr, 90k tbn (default)
          Stream #0:1[0x2](und): Audio: aac (LC), 44100 Hz, stereo, fltp, 127 kb/s (default)
        """

        let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: av1Probe)
        #expect(metadata.videoCodec == "av1")
        #expect(metadata.width == 7680)
        #expect(metadata.height == 4320)
        #expect(metadata.frameRate == 60)
        #expect(metadata.videoBitRateKbps == 52_558)
        #expect(metadata.isHDR)
        #expect(metadata.isTenBit)
    }

    @Test
    func iosHardwareBitRateScalesForDownscaleHDRAndSourceCodecTier() {
        let same4K = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
            isHEVC: true,
            outputWidth: 3840,
            outputHeight: 2160,
            outputFPS: 60,
            quality: .best,
            preservesHDR: false,
            sourceWidth: 3840,
            sourceHeight: 2160,
            sourceFPS: 60,
            sourceBitRateBps: 80_000_000,
            sourceCodecTier: .hevcOrVP9
        )
        let downscale4KTo2K = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
            isHEVC: true,
            outputWidth: 2560,
            outputHeight: 1440,
            outputFPS: 60,
            quality: .best,
            preservesHDR: false,
            sourceWidth: 3840,
            sourceHeight: 2160,
            sourceFPS: 60,
            sourceBitRateBps: 80_000_000,
            sourceCodecTier: .hevcOrVP9
        )
        let same4KHDR = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
            isHEVC: true,
            outputWidth: 3840,
            outputHeight: 2160,
            outputFPS: 60,
            quality: .best,
            preservesHDR: true,
            sourceWidth: 3840,
            sourceHeight: 2160,
            sourceFPS: 60,
            sourceBitRateBps: 80_000_000,
            sourceCodecTier: .hevcOrVP9
        )
        let av1ToHEVC = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
            isHEVC: true,
            outputWidth: 3840,
            outputHeight: 2160,
            outputFPS: 30,
            quality: .best,
            preservesHDR: false,
            sourceWidth: 3840,
            sourceHeight: 2160,
            sourceFPS: 30,
            sourceBitRateBps: 60_000_000,
            sourceCodecTier: .av1
        )
        let h264ToHEVC = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
            isHEVC: true,
            outputWidth: 3840,
            outputHeight: 2160,
            outputFPS: 30,
            quality: .best,
            preservesHDR: false,
            sourceWidth: 3840,
            sourceHeight: 2160,
            sourceFPS: 30,
            sourceBitRateBps: 60_000_000,
            sourceCodecTier: .h264OrLegacy
        )

        #expect(downscale4KTo2K < same4K)
        #expect(downscale4KTo2K >= 35_000)
        #expect(same4KHDR > same4K)
        #expect(av1ToHEVC > h264ToHEVC)

        let lowBitRate4KH264ToHEVC = FFmpegVideoEncodingSupport.recommendedIOSHardwareBitRateKbps(
            isHEVC: true,
            outputWidth: 3840,
            outputHeight: 2160,
            outputFPS: 30,
            quality: .best,
            preservesHDR: false,
            sourceWidth: 3840,
            sourceHeight: 2160,
            sourceFPS: 30,
            sourceBitRateBps: 10_000_000,
            sourceCodecTier: .h264OrLegacy
        )
        #expect(lowBitRate4KH264ToHEVC <= 10_000)
        #expect(lowBitRate4KH264ToHEVC >= 8_000)
    }

    @Test
    func videoToolboxHardwareDecodeModeOptimizesZeroCopyParallelScalingAndCPUOffload() {
        let h264SDR = FFmpegSourceStreamMetadata(videoCodec: "h264", pixelFormat: "yuv420p", width: 3840, height: 2160)
        let hevcTenBitHDR = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            pixelFormat: "yuv420p10le",
            colorSpace: "bt2020nc",
            colorPrimaries: "bt2020",
            colorTransfer: "smpte2084",
            width: 3840,
            height: 2160
        )
        let alphaProRes = FFmpegSourceStreamMetadata(videoCodec: "prores", pixelFormat: "yuva444p10le", width: 1920, height: 1080)
        let av1Source = FFmpegSourceStreamMetadata(videoCodec: "av1", pixelFormat: "yuv420p10le", width: 3840, height: 2160)

        // Same-res VT -> VT uses zero-copy hardware frames.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: h264SDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: true
            ) == .zeroCopy
        )
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: hevcTenBitHDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: true,
                isMacOS: true
            ) == .zeroCopy
        )

        // 10-bit SDR -> 8-bit H.264 VT drops to HW decode -> system memory for safe 8-bit conversion.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: hevcTenBitHDR,
                videoCodec: "h264_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: true
            ) == .hardwareToSystemMemory
        )

        // macOS CPU downscale into VT encoder keeps SW decode so CPU + Media Engine run concurrently (~2x faster).
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: h264SDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: true,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: true
            ) == .disabled
        )
        // iOS FFmpeg path still uses HW decode to offload mobile CPU.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: h264SDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: true,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: false
            ) == .hardwareToSystemMemory
        )

        // CPU video encoders offload decoding onto Media Engine.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: h264SDR,
                videoCodec: "libsvtav1",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: true
            ) == .hardwareToSystemMemory
        )

        // HDR -> SDR scale_vt uses direct zero-copy hardware input without hwupload.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: hevcTenBitHDR,
                videoCodec: "h264_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: true,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: true
            ) == .zeroCopy
        )
        let directToneMap = FFmpegVideoEncodingSupport.makeVideoToolboxToneMapFilter(
            sourceMetadata: hevcTenBitHDR,
            targetResolution: nil,
            expectsHardwareFrames: true,
            outputPixelFormat: "nv12"
        )
        #expect(directToneMap == "scale_vt=color_matrix=bt709:color_primaries=bt709:color_transfer=bt709,hwdownload,format=p010le,format=nv12")

        // Alpha and stream-copy disable HW decode; AV1 HW decode is macOS-only.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: alphaProRes,
                videoCodec: "prores_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: true,
                isMacOS: true
            ) == .disabled
        )
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: av1Source,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: true,
                isMacOS: true
            ) == .zeroCopy
        )
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: av1Source,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: true,
                isMacOS: false
            ) == .disabled
        )
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: h264SDR,
                videoCodec: "copy",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                isMacOS: true
            ) == .disabled
        )
    }

    @Test
    func svtAV1AndHardwareConcurrencyScaleWithHostCapabilities() {
        FFmpegExecutionBudget.$preferredThreadCount.withValue(4) {
            #expect(
                FFmpegVideoEncodingSupport.qualityArguments(
                    forVideoCodec: "libsvtav1",
                    preset: .high
                ) == ["-crf", "22", "-preset", "6", "-svtav1-params", "tune=0:lp=4"]
            )
            #expect(
                FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                    forVideoCodec: "libsvtav1",
                    preserveTenBitHDR: false
                ) == ["-preset", "6", "-svtav1-params", "tune=0:lp=4"]
            )
            #expect(
                FFmpegVideoEncodingSupport.qualityArguments(
                    forVideoCodec: "libx265",
                    preset: .high
                ) == ["-crf", "22", "-x265-params", "pools=4"]
            )
            #expect(
                FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                    forVideoCodec: "libx265",
                    preserveTenBitHDR: false
                ) == ["-x265-params", "pools=4"]
            )
        }
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libx265",
                preset: .high
            ) == ["-crf", "22"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libx265",
                preserveTenBitHDR: false
            ) == []
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libsvtav1",
                preserveTenBitHDR: false
            ) == ["-preset", "6", "-svtav1-params", "tune=0"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libaom-av1",
                preserveTenBitHDR: false
            ) == ["-cpu-used", "4", "-row-mt", "1", "-tiles", "2x2"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libaom-av1",
                preserveTenBitHDR: false,
                targetResolution: (width: 3840, height: 2160)
            ) == ["-cpu-used", "4", "-row-mt", "1", "-tiles", "4x2"]
        )

        #expect(HardwareCapabilitySupport.estimatedVideoMediaEngineCount(cpuBrandString: "Apple M4", isAppleSilicon: true) == 1)
        #expect(HardwareCapabilitySupport.estimatedVideoMediaEngineCount(cpuBrandString: "Apple M4 Max", isAppleSilicon: true) == 2)
        #expect(HardwareCapabilitySupport.estimatedVideoMediaEngineCount(cpuBrandString: "Apple M3 Ultra", isAppleSilicon: true) == 4)
        #expect(HardwareCapabilitySupport.estimatedVideoMediaEngineCount(cpuBrandString: "Intel Core i9", isAppleSilicon: false) == 1)

        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                isHardwareVideoEncoder: true,
                processorCount: 8,
                mediaEngineCount: 1,
                isAppleSilicon: true
            ) == 2
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                isHardwareVideoEncoder: true,
                processorCount: 12,
                mediaEngineCount: 1,
                isAppleSilicon: true
            ) == 3
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                isHardwareVideoEncoder: true,
                processorCount: 24,
                mediaEngineCount: 4,
                isAppleSilicon: true
            ) == 8
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                isHardwareVideoEncoder: true,
                processorCount: 8,
                mediaEngineCount: 1,
                isAppleSilicon: false
            ) == 2
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                isHardwareVideoEncoder: true,
                processorCount: 4,
                mediaEngineCount: 1,
                isAppleSilicon: false
            ) == 1
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                isHardwareVideoEncoder: false,
                processorCount: 12,
                mediaEngineCount: 1,
                isAppleSilicon: true
            ) == 6
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                workload: .lowThreadCPU,
                processorCount: 12
            ) == 12
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: true,
                workload: .gifPalette,
                processorCount: 12
            ) == 12
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: false,
                workload: .gifPalette,
                processorCount: 10
            ) == 1
        )
        #expect(
            HardwareCapabilitySupport.recommendedVideoBatchConcurrency(
                isMacOS: false,
                isHardwareVideoEncoder: true,
                processorCount: 10,
                mediaEngineCount: 1,
                isAppleSilicon: true
            ) == 1
        )
        #expect(HardwareCapabilitySupport.recommendedAudioBatchConcurrency(isMacOS: true, processorCount: 12) == 12)
        #expect(HardwareCapabilitySupport.recommendedAudioBatchConcurrency(isMacOS: false, processorCount: 6, supportsParallelNativeAudio: true) == 6)
        #expect(HardwareCapabilitySupport.recommendedAudioBatchConcurrency(isMacOS: false, processorCount: 10, supportsParallelNativeAudio: true) == 10)
        #expect(HardwareCapabilitySupport.recommendedAudioBatchConcurrency(isMacOS: false, processorCount: 6, supportsParallelNativeAudio: false) == 1)
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: true,
                processorCount: 12,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 12
        )
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: true,
                processorCount: 16,
                physicalMemoryBytes: 64 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 16
        )
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: false,
                processorCount: 10,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 10
        )
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: false,
                processorCount: 8,
                physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 8
        )
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: false,
                processorCount: 6,
                physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 6
        )
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: false,
                processorCount: 6,
                physicalMemoryBytes: 6 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 4
        )
        #expect(
            HardwareCapabilitySupport.recommendedImageBatchConcurrency(
                isMacOS: false,
                processorCount: 6,
                physicalMemoryBytes: 4 * 1024 * 1024 * 1024,
                usesAnimatedFFmpeg: false
            ) == 2
        )
    }

    @Test
    func singlePassGIFPaletteRespectsMemoryBudgetAcrossMacOSAndIOS() {
        let source1080 = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            width: 1920,
            height: 1080,
            frameRate: 30
        )

        // Short 640p clip fits easily within macOS 256MB budget (~55MB).
        #expect(
            FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: 3.0,
                playbackSpeed: 1.0,
                targetFrameRate: 20,
                targetResolution: (width: 640, height: 640),
                sourceMetadata: source1080,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                isMacOS: true
            )
        )

        // Long 1080p clip exceeds macOS 256MB budget (~1.6GB) and stays on 2-pass.
        #expect(
            !FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: 10.0,
                playbackSpeed: 1.0,
                targetFrameRate: 20,
                targetResolution: nil,
                sourceMetadata: source1080,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                isMacOS: true
            )
        )

        // Faster playback (2x) halves output frames, keeping a 6s 640p clip inside iOS 64MB budget.
        #expect(
            FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: 6.0,
                playbackSpeed: 2.0,
                targetFrameRate: 20,
                targetResolution: (width: 640, height: 640),
                sourceMetadata: source1080,
                physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
                isMacOS: false
            )
        )

        // Unknown duration or unknown dimensions stay safely on 2-pass.
        #expect(
            !FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: nil,
                playbackSpeed: nil,
                targetFrameRate: 20,
                targetResolution: (width: 640, height: 640),
                sourceMetadata: source1080,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                isMacOS: true
            )
        )
        #expect(
            !FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: 3.0,
                playbackSpeed: nil,
                targetFrameRate: 20,
                targetResolution: nil,
                sourceMetadata: nil,
                physicalMemoryBytes: 16 * 1024 * 1024 * 1024,
                isMacOS: true
            )
        )

        // High parallel GIF batch worker count on an 8GB Mac tightens per-worker RAM cap (~128MB).
        #expect(
            FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: 3.0,
                playbackSpeed: 1.0,
                targetFrameRate: 20,
                targetResolution: (width: 1080, height: 1080),
                sourceMetadata: source1080,
                physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
                activeWorkerCount: 1,
                isMacOS: true
            )
        )
        #expect(
            !FFmpegVideoEncodingSupport.canUseSinglePassGIFPalette(
                durationSeconds: 3.0,
                playbackSpeed: 1.0,
                targetFrameRate: 20,
                targetResolution: (width: 1080, height: 1080),
                sourceMetadata: source1080,
                physicalMemoryBytes: 8 * 1024 * 1024 * 1024,
                activeWorkerCount: 8,
                isMacOS: true
            )
        )

        #expect(FFmpegVideoEncodingSupport.hevcAlphaQuality(for: .best) > FFmpegVideoEncodingSupport.hevcAlphaQuality(for: .compact))
    }

    @Test
    func needsDownscaleSkipsNoOpTargetsAndRespectsPortraitOrientation() {
        let landscape1080 = FFmpegSourceStreamMetadata(videoCodec: "h264", width: 1920, height: 1080)
        let rotatedPortrait1080 = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            width: 1920,
            height: 1080,
            rotationDegrees: -90
        )
        let landscape4K = FFmpegSourceStreamMetadata(videoCodec: "hevc", width: 3840, height: 2160)
        let ultrawide = FFmpegSourceStreamMetadata(videoCodec: "h264", width: 2560, height: 1080)
        let square1500 = FFmpegSourceStreamMetadata(videoCodec: "h264", width: 1500, height: 1500)

        // Same or larger targets do not require CPU scaling (preserving zero-copy HW decode).
        #expect(!FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: landscape1080, targetResolution: (1920, 1080)))
        #expect(!FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: landscape1080, targetResolution: (3840, 2160)))
        #expect(!FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: rotatedPortrait1080, targetResolution: (1920, 1080)))

        // Sources exceeding either long or short edge require downscaling.
        #expect(FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: landscape4K, targetResolution: (1920, 1080)))
        #expect(FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: landscape1080, targetResolution: (1280, 720)))
        #expect(FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: ultrawide, targetResolution: (1920, 1080)))
        #expect(FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: square1500, targetResolution: (1920, 1080)))

        // Unknown source dimensions conservatively keep the scale filter.
        #expect(FFmpegVideoEncodingSupport.needsDownscale(sourceMetadata: nil, targetResolution: (1920, 1080)))
    }

    @Test
    func rotatedVideosAvoidZeroCopyWhenScaleVTOrNonDisplayMatrixContainerWouldCorruptOrientation() {
        let rotatedPortraitHDR = FFmpegSourceStreamMetadata(
            videoCodec: "hevc",
            pixelFormat: "yuv420p10le",
            colorSpace: "bt2020nc",
            colorPrimaries: "bt2020",
            colorTransfer: "smpte2084",
            width: 3840,
            height: 2160,
            rotationDegrees: -90
        )
        let rotatedPortraitSDR = FFmpegSourceStreamMetadata(
            videoCodec: "h264",
            pixelFormat: "yuv420p",
            width: 1920,
            height: 1080,
            rotationDegrees: 90
        )

        #expect(rotatedPortraitHDR.hasNonZeroRotation)
        #expect(rotatedPortraitSDR.hasNonZeroRotation)
        #expect(!FFmpegSourceStreamMetadata(videoCodec: "h264", width: 1920, height: 1080, rotationDegrees: 0).hasNonZeroRotation)
        #expect(!FFmpegSourceStreamMetadata(videoCodec: "h264", width: 1920, height: 1080, rotationDegrees: 360).hasNonZeroRotation)

        // Rotated portrait HDR -> SDR scale_vt must decode to system memory so FFmpeg autorotates
        // before applying portrait-aware scale_vt dimensions (prevents SAR squishing).
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: rotatedPortraitHDR,
                videoCodec: "h264_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: true,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                resolvedMuxer: "mp4",
                isMacOS: true
            ) == .hardwareToSystemMemory
        )

        // Rotated SDR -> MP4/MOV/MKV keeps zero-copy because those containers preserve displaymatrix.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: rotatedPortraitSDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                resolvedMuxer: "mp4",
                isMacOS: true
            ) == .zeroCopy
        )
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: rotatedPortraitSDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                resolvedMuxer: "matroska",
                isMacOS: true
            ) == .zeroCopy
        )

        // Rotated SDR -> AVI/TS/FLV drops displaymatrix, so HW decode goes to system memory for upright autorotate.
        for muxer in ["avi", "mpegts", "flv", "3gp"] {
            #expect(
                FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                    sourceMetadata: rotatedPortraitSDR,
                    videoCodec: "h264_videotoolbox",
                    usesCPUScaleFilter: false,
                    usesVideoToolboxToneMap: false,
                    usesSoftwareToneMap: false,
                    preservesTenBit: false,
                    resolvedMuxer: muxer,
                    isMacOS: true
                ) == .hardwareToSystemMemory
            )
        }
    }

    @Test
    func non420ChromaAndNestedColorSpecsAvoidZeroCopyFailures() {
        let proRes422HQHDR = FFmpegSourceStreamMetadata(
            videoCodec: "prores",
            pixelFormat: "yuv422p10le",
            colorSpace: "bt2020nc",
            colorPrimaries: "bt2020",
            colorTransfer: "arib-std-b67",
            width: 3840,
            height: 2160
        )
        let eightBitHDRTagged = FFmpegSourceStreamMetadata(
            videoCodec: "h264",
            pixelFormat: "yuv420p",
            colorSpace: "bt2020nc",
            colorPrimaries: "bt2020",
            colorTransfer: "smpte2084",
            width: 1920,
            height: 1080
        )

        #expect(proRes422HQHDR.isTenBit)
        #expect(!proRes422HQHDR.isChroma420)
        #expect(FFmpegSourceStreamMetadata(pixelFormat: "ayuv64le").isTenBit)
        #expect(FFmpegSourceStreamMetadata(pixelFormat: "p210le").isTenBit)
        #expect(!FFmpegSourceStreamMetadata(pixelFormat: "p210le").isChroma420)
        #expect(FFmpegSourceStreamMetadata(pixelFormat: "yuv420p10le").isChroma420)

        // ProRes 422 HQ 10-bit 4:2:2 -> HEVC VT (4:2:0 only) must decode to system memory for clean 4:2:0 conversion.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: proRes422HQHDR,
                videoCodec: "hevc_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: true,
                resolvedMuxer: "mp4",
                isMacOS: true
            ) == .hardwareToSystemMemory
        )
        // ProRes 422 HQ HDR -> SDR scale_vt must decode to system memory so format=p010le,hwupload succeeds first try.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: proRes422HQHDR,
                videoCodec: "h264_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: true,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                resolvedMuxer: "mp4",
                isMacOS: true
            ) == .hardwareToSystemMemory
        )
        // 8-bit HDR-tagged source -> scale_vt must decode to system memory so hwdownload,format=p010le does not fail.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: eightBitHDRTagged,
                videoCodec: "h264_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: true,
                usesSoftwareToneMap: false,
                preservesTenBit: false,
                resolvedMuxer: "mp4",
                isMacOS: true
            ) == .hardwareToSystemMemory
        )
        // ProRes 422 HQ -> ProRes VT still allows zero-copy because ProRes natively accepts 4:2:2 10-bit surfaces.
        #expect(
            FFmpegVideoEncodingSupport.recommendedVideoToolboxHardwareDecodeMode(
                sourceMetadata: proRes422HQHDR,
                videoCodec: "prores_videotoolbox",
                usesCPUScaleFilter: false,
                usesVideoToolboxToneMap: false,
                usesSoftwareToneMap: false,
                preservesTenBit: true,
                resolvedMuxer: "mov",
                isMacOS: true
            ) == .zeroCopy
        )

        let nestedParenProbe = """
        Input #0, mpegts, from '/tmp/interlaced_hdr.ts':
          Stream #0:0[0x100]: Video: hevc (Main 10), yuv420p10le(tv, top coded first (swapped), bt2020nc/bt2020/arib-std-b67), 3840x2160, 50 fps
        """
        let parsed = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: nestedParenProbe)
        #expect(parsed.colorRange == "tv")
        #expect(parsed.colorSpace == "bt2020nc")
        #expect(parsed.colorPrimaries == "bt2020")
        #expect(parsed.colorTransfer == "arib-std-b67")
        #expect(parsed.isHDR)
    }
}
