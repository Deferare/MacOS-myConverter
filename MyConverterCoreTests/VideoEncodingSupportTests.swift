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
            ) == ["-allow_sw", "1", "-q:v", "70", "-profile:v", "high"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "hevc_videotoolbox",
                preset: .high,
                preserveTenBitHDR: true
            ) == ["-allow_sw", "1", "-q:v", "62", "-profile:v", "main10"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_videotoolbox",
                preset: .best
            ) == ["-allow_sw", "1", "-profile:v", "hq"]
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
            ) == ["-b:v", "0", "-crf", "22", "-row-mt", "1", "-cpu-used", "2"]
        )
        #expect(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libvpx-vp9",
                preserveTenBitHDR: false
            ) == ["-row-mt", "1", "-cpu-used", "2"]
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
        #expect(cappedFlags == ["-allow_sw", "1", "-b:v", "9200k", "-profile:v", "main"])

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
        #expect(masterFlags == ["-allow_sw", "1", "-q:v", "70", "-profile:v", "main"])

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
        #expect(midBitRateFlags == ["-allow_sw", "1", "-q:v", "70", "-profile:v", "main"])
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
        #expect(metadata.videoBitRateKbps == 10_040)
        #expect(metadata.audioBitRateKbps == 160)
        #expect(metadata.hasAlpha)
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_videotoolbox",
                preset: .high,
                sourceMetadata: metadata
            ) == ["-allow_sw", "1", "-profile:v", "4444"]
        )
        #expect(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_ks",
                preset: .high,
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
}
