import CoreGraphics
import Foundation
import QuickLookThumbnailing

protocol ThumbnailProvider: AnyObject {
    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage?
}

final class QuickLookThumbnailProviderService: ThumbnailProvider, @unchecked Sendable {
    static let shared = QuickLookThumbnailProviderService()

    private final class CachedThumbnail: NSObject {
        let cgImage: CGImage

        nonisolated init(cgImage: CGImage) {
            self.cgImage = cgImage
        }
    }

    private final class ThumbnailMemoryCache: @unchecked Sendable {
        nonisolated(unsafe) private let storage: NSCache<NSString, CachedThumbnail> = {
            let cache = NSCache<NSString, CachedThumbnail>()
            cache.countLimit = 120
            cache.totalCostLimit = 24 * 1024 * 1024
            return cache
        }()

        nonisolated init() {}

        nonisolated func image(forKey key: String) -> CGImage? {
            storage.object(forKey: key as NSString)?.cgImage
        }

        nonisolated func store(_ cgImage: CGImage, forKey key: String, cost: Int) {
            storage.setObject(CachedThumbnail(cgImage: cgImage), forKey: key as NSString, cost: cost)
        }
    }

    private final class ContinuationGuard: @unchecked Sendable {
        private let lock = NSLock()
        nonisolated(unsafe) private var didResume = false

        nonisolated init() {}

        nonisolated func claimResume() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !didResume else { return false }
            didResume = true
            return true
        }
    }

    private let cache = ThumbnailMemoryCache()

    private init() {}

    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage? {
        let key = "\(url.standardizedFileURL.path)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
        if let cached = cache.image(forKey: key) {
            return cached
        }

        guard !Task.isCancelled else { return nil }

        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: 2,
            representationTypes: .thumbnail
        )
        let shouldStopAccessing = url.startAccessingSecurityScopedResource()
        let resumeGuard = ContinuationGuard()
        let cache = self.cache

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
                    if shouldStopAccessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                    guard resumeGuard.claimResume() else { return }

                    if let cgImage = thumbnail?.cgImage {
                        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
                        cache.store(cgImage, forKey: key, cost: cost)
                        continuation.resume(returning: cgImage)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
        }
    }
}
