import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Synchronization
import VideoToolbox

nonisolated enum CloudAndStoragePreflight {
    enum CloudDownloadError: LocalizedError, Sendable {
        case downloadTimedOut(String)

        var errorDescription: String? {
            switch self {
            case let .downloadTimedOut(filename):
                return String(localized: "Waiting for iCloud download timed out for \(filename). Please download the file first.")
            }
        }
    }

    struct DiskSpaceCheckResult: Equatable, Sendable {
        let isSufficient: Bool
        let requiredBytes: Int64
        let availableBytes: Int64?
    }

    static func ensureUbiquitousFileDownloaded(
        at url: URL,
        timeout: Duration = .seconds(30),
        pollInterval: Duration = .milliseconds(250)
    ) async throws {
        let isUbiquitous = SecurityScopedResourceAccess.withAccess(to: url) {
            (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) ?? false
        }
        guard isUbiquitous else { return }

        func currentDownloadState() -> (status: URLUbiquitousItemDownloadingStatus?, error: NSError?) {
            SecurityScopedResourceAccess.withAccess(to: url) {
                var mutableURL = url
                mutableURL.removeCachedResourceValue(forKey: .ubiquitousItemDownloadingStatusKey)
                mutableURL.removeCachedResourceValue(forKey: .ubiquitousItemDownloadingErrorKey)
                let values = try? mutableURL.resourceValues(
                    forKeys: [.ubiquitousItemDownloadingStatusKey, .ubiquitousItemDownloadingErrorKey]
                )
                return (values?.ubiquitousItemDownloadingStatus, values?.ubiquitousItemDownloadingError)
            }
        }

        if let status = currentDownloadState().status,
           status == .current || status == .downloaded {
            return
        }

        try SecurityScopedResourceAccess.withAccess(to: url) {
            try FileManager.default.startDownloadingUbiquitousItem(at: url)
        }

        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let state = currentDownloadState()
            if let status = state.status,
               status == .current || status == .downloaded {
                return
            }
            if let downloadError = state.error {
                throw downloadError
            }
            try await Task.sleep(for: pollInterval)
        }

        let finalState = currentDownloadState()
        if let status = finalState.status,
           status == .current || status == .downloaded {
            return
        }
        if let downloadError = finalState.error {
            throw downloadError
        }

        throw CloudDownloadError.downloadTimedOut(url.lastPathComponent)
    }

    static func checkDiskSpaceSufficiency(
        sourceURLs: [URL],
        outputDirectory: URL,
        estimatedOutputMultiplier: Double = 1.5,
        minimumHeadroomBytes: Int64 = 50 * 1024 * 1024
    ) -> DiskSpaceCheckResult {
        var totalSourceBytes: Int64 = 0
        for url in sourceURLs {
            if let size = FileRowMetadataLoader.fileSizeBytes(for: url), size > 0 {
                let (sum, overflow) = totalSourceBytes.addingReportingOverflow(size)
                totalSourceBytes = overflow ? Int64.max : sum
            }
        }

        let safeMultiplier = (estimatedOutputMultiplier.isFinite && estimatedOutputMultiplier > 0)
            ? max(0.5, estimatedOutputMultiplier)
            : 1.5
        let rawEstimated = (Double(totalSourceBytes) * safeMultiplier).rounded()
        let maxSafeDoubleBytes = Double(Int64.max / 2)
        let estimatedOutputBytes: Int64 = if !rawEstimated.isFinite || rawEstimated >= maxSafeDoubleBytes {
            Int64.max
        } else {
            Int64(max(0, rawEstimated))
        }
        let safeHeadroom = max(0, minimumHeadroomBytes)
        let (requiredSum, requiredOverflow) = estimatedOutputBytes.addingReportingOverflow(safeHeadroom)
        let requiredBytes = requiredOverflow ? Int64.max : requiredSum

        func availableCapacityBytes(for url: URL) -> Int64? {
            SecurityScopedResourceAccess.withAccess(to: url) {
                let values = try? url.resourceValues(
                    forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
                )
                if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
                    return important
                }
                if let standard = values?.volumeAvailableCapacity, standard >= 0 {
                    return Int64(standard)
                }
                if let important = values?.volumeAvailableCapacityForImportantUsage, important >= 0 {
                    return important
                }
                return nil
            }
        }

        let outputAvailableBytes = availableCapacityBytes(for: outputDirectory)
        let tempAvailableBytes = availableCapacityBytes(for: URL.temporaryDirectory)
        let effectiveAvailableBytes: Int64?
        #if os(macOS)
        let usesSeparateDestinationAdjacentVolume: Bool = {
            let outVolumeID = SecurityScopedResourceAccess.withAccess(to: outputDirectory) {
                try? outputDirectory.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
            }
            let tmpVolumeID = try? URL.temporaryDirectory.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
            guard let outVolumeID, let tmpVolumeID, !outVolumeID.isEqual(tmpVolumeID) else {
                return false
            }
            return SecurityScopedResourceAccess.withAccess(to: outputDirectory) {
                OutputPathUtilities.canWriteDestinationAdjacentFiles(in: outputDirectory)
            }
        }()
        if usesSeparateDestinationAdjacentVolume {
            // On macOS, destination-adjacent working outputs write directly to the output volume
            // rather than URL.temporaryDirectory, so a full boot drive should not block external SSD output.
            effectiveAvailableBytes = outputAvailableBytes
        } else {
            switch (outputAvailableBytes, tempAvailableBytes) {
            case let (out?, tmp?):
                effectiveAvailableBytes = min(out, tmp)
            case let (out?, nil):
                effectiveAvailableBytes = out
            case let (nil, tmp?):
                effectiveAvailableBytes = tmp
            case (nil, nil):
                effectiveAvailableBytes = nil
            }
        }
        #else
        switch (outputAvailableBytes, tempAvailableBytes) {
        case let (out?, tmp?):
            effectiveAvailableBytes = min(out, tmp)
        case let (out?, nil):
            effectiveAvailableBytes = out
        case let (nil, tmp?):
            effectiveAvailableBytes = tmp
        case (nil, nil):
            effectiveAvailableBytes = nil
        }
        #endif

        guard let effectiveAvailableBytes else {
            return DiskSpaceCheckResult(isSufficient: true, requiredBytes: requiredBytes, availableBytes: nil)
        }

        return DiskSpaceCheckResult(
            isSufficient: effectiveAvailableBytes >= requiredBytes,
            requiredBytes: requiredBytes,
            availableBytes: effectiveAvailableBytes
        )
    }

    private struct HardwareEncodeProbeCacheKey: Hashable, Sendable {
        let width: Int
        let height: Int
        let roundedFPS: Int
        let isHEVC: Bool
        let tenBit: Bool
    }

    private struct HardwareEncodeProbeCacheState: Sendable {
        var cache: [HardwareEncodeProbeCacheKey: Bool] = [:]
        var inFlight: [HardwareEncodeProbeCacheKey: InFlightGroupedResult<Bool>] = [:]
    }

    private enum HardwareEncodeProbeError: Error {
        case missingResult
    }

    private static let hardwareEncodeProbeCache = Mutex(HardwareEncodeProbeCacheState())

    static func supportsHardwareVideoEncoding(
        width: Int,
        height: Int,
        fps: Double,
        isHEVC: Bool,
        tenBit: Bool
    ) -> Bool {
        guard width > 0, height > 0 else { return false }
        let safeFPS = (fps.isFinite && fps > 0) ? min(fps, 1_000.0) : 30.0
        let roundedFPS = max(1, Int(safeFPS.rounded()))
        let cacheKey = HardwareEncodeProbeCacheKey(
            width: width,
            height: height,
            roundedFPS: roundedFPS,
            isHEVC: isHEVC,
            tenBit: tenBit
        )

        if let cached = try? InFlightOperationSupport.loadCachedGroupedValue(
            using: hardwareEncodeProbeCache,
            cachedValue: { $0.cache[cacheKey] },
            existingInFlight: { $0.inFlight[cacheKey] },
            storeInFlight: { $0.inFlight[cacheKey] = $1 },
            missingResultError: HardwareEncodeProbeError.missingResult,
            build: {
                probeHardwareVideoEncoding(
                    width: width,
                    height: height,
                    safeFPS: safeFPS,
                    roundedFPS: roundedFPS,
                    isHEVC: isHEVC,
                    tenBit: tenBit
                )
            },
            storeCachedValue: { state, supported in
                if state.cache.count >= 64 {
                    state.cache.removeAll(keepingCapacity: true)
                }
                state.cache[cacheKey] = supported
            }
        ) {
            return cached
        }

        return probeHardwareVideoEncoding(
            width: width,
            height: height,
            safeFPS: safeFPS,
            roundedFPS: roundedFPS,
            isHEVC: isHEVC,
            tenBit: tenBit
        )
    }

    private static func probeHardwareVideoEncoding(
        width: Int,
        height: Int,
        safeFPS: Double,
        roundedFPS: Int,
        isHEVC: Bool,
        tenBit: Bool
    ) -> Bool {
        let cmCodecType: CMVideoCodecType = isHEVC ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        let profileLevel: CFString
        if isHEVC {
            profileLevel = tenBit ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel
        } else {
            profileLevel = kVTProfileLevel_H264_High_AutoLevel
        }

        #if os(macOS)
        let encoderSpecification: CFDictionary? = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: kCFBooleanTrue as Any
        ] as CFDictionary
        #else
        let encoderSpecification: CFDictionary? = nil
        #endif

        var session: VTCompressionSession?
        let createStatus = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(width),
            height: Int32(height),
            codecType: cmCodecType,
            encoderSpecification: encoderSpecification,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )
        guard createStatus == noErr, let session else {
            return false
        }
        defer {
            VTCompressionSessionInvalidate(session)
        }

        guard VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_ProfileLevel,
            value: profileLevel
        ) == noErr else {
            return false
        }

        let expectedFPS = NSNumber(value: roundedFPS)
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_ExpectedFrameRate,
            value: expectedFPS
        )
        _ = VTSessionSetProperty(
            session,
            key: kVTCompressionPropertyKey_AllowFrameReordering,
            value: kCFBooleanTrue
        )

        guard VTCompressionSessionPrepareToEncodeFrames(session) == noErr else {
            return false
        }

        return autoreleasepool {
            let pixelFormat: OSType = tenBit
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
                : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            var pixelBuffer: CVPixelBuffer?
            let bufferStatus = CVPixelBufferCreate(
                kCFAllocatorDefault,
                width,
                height,
                pixelFormat,
                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary,
                &pixelBuffer
            )
            guard bufferStatus == kCVReturnSuccess, let pixelBuffer else {
                return false
            }

            let callbackStatus = Mutex<OSStatus>(noErr)
            let encodeStatus = VTCompressionSessionEncodeFrame(
                session,
                imageBuffer: pixelBuffer,
                presentationTimeStamp: .zero,
                duration: CMTime(value: 1, timescale: CMTimeScale(roundedFPS)),
                frameProperties: nil,
                infoFlagsOut: nil
            ) { status, _, _ in
                if status != noErr {
                    callbackStatus.withLock { $0 = status }
                }
            }
            guard encodeStatus == noErr else {
                return false
            }

            let completeStatus = VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
            return completeStatus == noErr && callbackStatus.withLock { $0 == noErr }
        }
    }
}
