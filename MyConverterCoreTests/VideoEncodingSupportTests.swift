import Foundation
import XCTest
@testable import MyConverterCore

final class VideoEncodingSupportTests: XCTestCase {
    func testParseSourceStreamMetadataExtractsHDRColorInfoAndSkipsAttachedPictures() {
        let sampleProbe = """
        Input #0, matroska,webm, from '/tmp/sample.mkv':
          Stream #0:0: Video: mjpeg (Baseline), yuvj420p(pc, bt470bg/unknown/unknown), 600x600, 90k tbr (attached pic)
          Stream #0:1(eng): Video: hevc (Main 10), yuv420p10le(tv, bt2020nc/bt2020/arib-std-b67, progressive), 3840x2160 [SAR 1:1 DAR 16:9], 59.94 fps
          Stream #0:2(jpn): Audio: eac3, 48000 Hz, 5.1(side), fltp, 640 kb/s
        """

        let metadata = FFmpegVideoEncodingSupport.parseSourceStreamMetadata(from: sampleProbe)
        XCTAssertEqual(metadata.videoCodec, "hevc")
        XCTAssertEqual(metadata.audioCodec, "eac3")
        XCTAssertEqual(metadata.audioSampleFormat, "fltp")
        XCTAssertEqual(metadata.audioChannelCount, 6)
        XCTAssertEqual(metadata.pixelFormat, "yuv420p10le")
        XCTAssertTrue(metadata.isTenBit)
        XCTAssertEqual(metadata.colorRange, "tv")
        XCTAssertEqual(metadata.colorSpace, "bt2020nc")
        XCTAssertEqual(metadata.colorPrimaries, "bt2020")
        XCTAssertEqual(metadata.colorTransfer, "arib-std-b67")
        XCTAssertEqual(metadata.width, 3840)
        XCTAssertEqual(metadata.height, 2160)
        XCTAssertTrue(metadata.isHDR)
        XCTAssertTrue(metadata.hasEvenDimensions)
    }

    func testStreamCopyCompatibilityAndHEVCTagging() {
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "hevc", toMuxer: "mp4"))
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "prores", toMuxer: "mov"))
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "vp9", toMuxer: "mp4"))
        XCTAssertFalse(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "vp8", toMuxer: "mp4"))
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "vp9", toMuxer: "webm"))

        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "eac3", toMuxer: "mp4"))
        XCTAssertFalse(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "dts", toMuxer: "mp4"))
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "opus", toMuxer: "webm"))
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyAudio(sourceCodec: "aac", toMuxer: "3gp"))
        XCTAssertTrue(FFmpegVideoEncodingSupport.canStreamCopyVideo(sourceCodec: "mjpeg", toMuxer: "mov"))

        XCTAssertTrue(
            FFmpegVideoEncodingSupport.shouldApplyHEVCTagForStreamCopy(
                sourceVideoCodec: "hevc",
                resolvedMuxer: "mp4"
            )
        )
        XCTAssertFalse(
            FFmpegVideoEncodingSupport.shouldApplyHEVCTagForStreamCopy(
                sourceVideoCodec: "h264",
                resolvedMuxer: "mp4"
            )
        )
    }

    func testQualityPresetsMapPerEncoderAndHDRProfile() {
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "h264_videotoolbox",
                preset: .best
            ),
            ["-allow_sw", "1", "-q:v", "88", "-profile:v", "high"]
        )
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "hevc_videotoolbox",
                preset: .high,
                preserveTenBitHDR: true
            ),
            ["-allow_sw", "1", "-q:v", "78", "-profile:v", "main10"]
        )
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_videotoolbox",
                preset: .best
            ),
            ["-allow_sw", "1", "-profile:v", "hq"]
        )
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "prores_ks",
                preset: .compact
            ),
            ["-profile:v", "1"]
        )
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libsvtav1",
                preset: .high
            ),
            ["-crf", "22", "-preset", "6"]
        )
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.qualityArguments(
                forVideoCodec: "libvpx-vp9",
                preset: .high
            ),
            ["-b:v", "0", "-crf", "22", "-row-mt", "1", "-cpu-used", "2"]
        )
        XCTAssertEqual(
            FFmpegVideoEncodingSupport.explicitBitRateEncoderFlags(
                forVideoCodec: "libvpx-vp9",
                preserveTenBitHDR: false
            ),
            ["-row-mt", "1", "-cpu-used", "2"]
        )
    }

    func testVideoToolboxToneMapFilterRespectsPortraitAndEvenDimensions() {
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
        XCTAssertEqual(
            filter,
            "format=p010le,hwupload,scale_vt=w=1080:h=1920:color_matrix=bt709:color_primaries=bt709:color_transfer=bt709,hwdownload,format=p010le,format=yuv420p"
        )

        let softwareFilter = FFmpegVideoEncodingSupport.makeSoftwareToneMapFilter(
            sourceMetadata: portraitHDR,
            targetResolution: (width: 1920, height: 1080)
        )
        XCTAssertEqual(
            softwareFilter,
            "scale=w=1080:h=1920:flags=lanczos,zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
        )
    }
}
