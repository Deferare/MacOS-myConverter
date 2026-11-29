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

    private final class ThumbnailRequestState: @unchecked Sendable {
        private let lock = NSLock()
        private let url: URL
        private let shouldStopAccessing: Bool
        nonisolated(unsafe) private var continuation: CheckedContinuation<CGImage?, Never>?
        nonisolated(unsafe) private var isCancelled = false
        nonisolated(unsafe) private var didFinish = false

        nonisolated init(url: URL, shouldStopAccessing: Bool) {
            self.url = url
            self.shouldStopAccessing = shouldStopAccessing
        }

        nonisolated func register(_ continuation: CheckedContinuation<CGImage?, Never>) -> Bool {
            lock.lock()
            if didFinish || isCancelled {
                let shouldCleanup = !didFinish
                didFinish = true
                lock.unlock()
                if shouldCleanup && shouldStopAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
                continuation.resume(returning: nil)
                return false
            }
            self.continuation = continuation
            lock.unlock()
            return true
        }

        nonisolated func complete(with image: CGImage?, onCommit: () -> Void = {}) {
            lock.lock()
            guard !didFinish else {
                lock.unlock()
                return
            }
            didFinish = true
            let pending = continuation
            continuation = nil
            lock.unlock()

            if shouldStopAccessing {
                url.stopAccessingSecurityScopedResource()
            }
            onCommit()
            pending?.resume(returning: image)
        }

        nonisolated func cancel() {
            lock.lock()
            isCancelled = true
            guard !didFinish, let pending = continuation else {
                lock.unlock()
                return
            }
            didFinish = true
            continuation = nil
            lock.unlock()

            if shouldStopAccessing {
                url.stopAccessingSecurityScopedResource()
            }
            pending.resume(returning: nil)
        }
    }

    private let cache = ThumbnailMemoryCache()

    private init() {}

    nonisolated private static func cacheKey(for url: URL, size: CGSize) -> String {
        let path = url.standardizedFileURL.path
        let values = SecurityScopedResourceAccess.withAccess(to: url) {
            try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        }
        let fileSize = values?.fileSize ?? -1
        let modifiedEpochMs = Int64(((values?.contentModificationDate?.timeIntervalSince1970) ?? -1) * 1000)
        return "\(path)|\(fileSize)|\(modifiedEpochMs)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage? {
        let key = Self.cacheKey(for: url, size: size)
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
        let requestState = ThumbnailRequestState(
            url: url,
            shouldStopAccessing: shouldStopAccessing
        )
        let cache = self.cache

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard requestState.register(continuation) else { return }

                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumbnail, _ in
                    if let cgImage = thumbnail?.cgImage {
                        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
                        requestState.complete(with: cgImage) {
                            cache.store(cgImage, forKey: key, cost: cost)
                        }
                    } else {
                        requestState.complete(with: nil)
                    }
                }
            }
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(request)
            requestState.cancel()
        }
    }
}
