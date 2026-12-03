import CoreMedia
import Foundation
import Synchronization
import VideoToolbox
#if os(macOS)
import Darwin
#endif

nonisolated enum HardwareCapabilitySupport {
    private static let proResHardwareEncodeSupportCache = Mutex<Bool?>(nil)
    private static let cpuBrandStringCache = Mutex<String??>(nil)

    static var isAppleSiliconHost: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    static var hostCPUBrandString: String? {
        #if os(macOS)
        if let cached = cpuBrandStringCache.withLock({ $0 }) {
            return cached
        }
        var size: size_t = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else {
            cpuBrandStringCache.withLock { $0 = .some(nil) }
            return nil
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else {
            cpuBrandStringCache.withLock { $0 = .some(nil) }
            return nil
        }
        let brand = String(decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = brand.isEmpty ? nil : brand
        cpuBrandStringCache.withLock { $0 = .some(resolved) }
        return resolved
        #else
        return nil
        #endif
    }

    static func estimatedVideoMediaEngineCount(
        cpuBrandString: String? = hostCPUBrandString,
        isAppleSilicon: Bool = isAppleSiliconHost
    ) -> Int {
        guard isAppleSilicon else { return 1 }
        guard let normalized = cpuBrandString?.lowercased(), !normalized.isEmpty else {
            return 1
        }
        if normalized.contains("ultra") {
            return 4
        }
        if normalized.contains("max") {
            return 2
        }
        return 1
    }

    static func supportsHardwareProResEncoding() -> Bool {
        if let cached = proResHardwareEncodeSupportCache.withLock({ $0 }) {
            return cached
        }

        let encoderSpecification: CFDictionary?
        #if os(macOS)
        encoderSpecification = [
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: kCFBooleanTrue as Any
        ] as CFDictionary
        #else
        if #available(iOS 17.4, *) {
            encoderSpecification = [
                kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: kCFBooleanTrue as Any
            ] as CFDictionary
        } else {
            encoderSpecification = nil
        }
        #endif

        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: 1920,
            height: 1080,
            codecType: kCMVideoCodecType_AppleProRes422,
            encoderSpecification: encoderSpecification,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &session
        )

        let supported: Bool
        if status == noErr, let session {
            supported = VTCompressionSessionPrepareToEncodeFrames(session) == noErr
            VTCompressionSessionInvalidate(session)
        } else {
            supported = false
        }

        proResHardwareEncodeSupportCache.withLock { $0 = supported }
        return supported
    }

    enum VideoBatchWorkload: Equatable, Sendable {
        case hardwareEncoded
        case multiThreadedCPU
        case lowThreadCPU
        case gifPalette
    }

    static func recommendedVideoBatchConcurrency(
        isMacOS: Bool,
        workload: VideoBatchWorkload,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        mediaEngineCount: Int = estimatedVideoMediaEngineCount(),
        isAppleSilicon: Bool = isAppleSiliconHost
    ) -> Int {
        guard isMacOS else {
            // Keep iOS/iPadOS video transcode serialized to avoid Jetsam OOM and VideoToolbox session contention.
            return 1
        }
        let cores = max(1, processorCount)
        switch workload {
        case .hardwareEncoded:
            guard isAppleSilicon else {
                // On 8+ core Intel Macs, pipeline 2 sessions to overlap CPU decode/audio/I/O with hardware encode.
                return cores >= 8 ? 2 : 1
            }
            // Pipeline 2 concurrent sessions per Media Engine to overlap decode, encode, audio, and disk I/O.
            let engineTarget = mediaEngineCount * 2
            let target: Int
            if cores >= 16 {
                target = max(engineTarget, 4)
            } else if cores >= 10 {
                target = max(engineTarget, 3)
            } else if cores >= 8 {
                target = max(engineTarget, 2)
            } else {
                target = mediaEngineCount
            }
            return min(max(1, target), 8)
        case .multiThreadedCPU:
            if cores < 4 {
                return 1
            }
            return min(max(2, cores / 2), 8)
        case .lowThreadCPU:
            if cores < 4 {
                return 1
            }
            return min(max(2, cores), 12)
        case .gifPalette:
            return min(max(2, cores), 12)
        }
    }

    static func recommendedVideoBatchConcurrency(
        isMacOS: Bool,
        isHardwareVideoEncoder: Bool,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        mediaEngineCount: Int = estimatedVideoMediaEngineCount(),
        isAppleSilicon: Bool = isAppleSiliconHost
    ) -> Int {
        recommendedVideoBatchConcurrency(
            isMacOS: isMacOS,
            workload: isHardwareVideoEncoder ? .hardwareEncoded : .multiThreadedCPU,
            processorCount: processorCount,
            mediaEngineCount: mediaEngineCount,
            isAppleSilicon: isAppleSilicon
        )
    }

    static func recommendedAudioBatchConcurrency(
        isMacOS: Bool,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        supportsParallelNativeAudio: Bool = false
    ) -> Int {
        let cores = max(1, processorCount)
        if isMacOS {
            return min(max(2, cores), 32)
        }
        if supportsParallelNativeAudio {
            // Native CoreAudio streams use only a few MB each; saturate all iPhone/iPad cores.
            return min(max(2, cores), 10)
        }
        return 1
    }

    static func recommendedImageBatchConcurrency(
        isMacOS: Bool,
        processorCount: Int = ProcessInfo.processInfo.activeProcessorCount,
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory,
        usesAnimatedFFmpeg: Bool
    ) -> Int {
        let cores = max(1, processorCount)
        if isMacOS {
            return min(max(2, cores), 32)
        }
        if usesAnimatedFFmpeg {
            return 1
        }
        let gigabyte: UInt64 = 1024 * 1024 * 1024
        if physicalMemoryBytes >= 12 * gigabyte {
            // High-RAM iPad Pro (16GB, 8-10 cores): saturate all cores for static ImageIO/vImage batches.
            return min(max(4, cores), 10)
        }
        if physicalMemoryBytes >= 8 * gigabyte {
            // 8GB iPhone Pro and M-series iPad Air/Pro: saturate up to 8 cores.
            return min(max(4, cores), 8)
        }
        if physicalMemoryBytes >= 6 * gigabyte {
            return min(max(3, (cores * 2) / 3), 5)
        }
        return 2
    }
}
