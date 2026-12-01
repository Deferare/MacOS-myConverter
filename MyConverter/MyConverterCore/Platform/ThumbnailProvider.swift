#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
import CoreGraphics
import Foundation
import QuickLookThumbnailing
import Synchronization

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

    private final class ThumbnailRequestState: Sendable {
        private struct State: @unchecked Sendable {
            var continuation: CheckedContinuation<CGImage?, Never>?
            var isCancelled = false
            var didFinish = false
        }

        private let state = Mutex(State())
        private let url: URL
        private let shouldStopAccessing: Bool

        nonisolated init(url: URL, shouldStopAccessing: Bool) {
            self.url = url
            self.shouldStopAccessing = shouldStopAccessing
        }

        nonisolated func register(_ continuation: CheckedContinuation<CGImage?, Never>) -> Bool {
            let outcome = state.withLock { current -> (registered: Bool, shouldCleanup: Bool) in
                if current.didFinish || current.isCancelled {
                    let shouldCleanup = !current.didFinish
                    current.didFinish = true
                    return (false, shouldCleanup)
                }
                current.continuation = continuation
                return (true, false)
            }

            if !outcome.registered {
                if outcome.shouldCleanup && shouldStopAccessing {
                    url.stopAccessingSecurityScopedResource()
                }
                continuation.resume(returning: nil)
                return false
            }
            return true
        }

        nonisolated func complete(with image: CGImage?, onCommit: () -> Void = {}) {
            let pending = state.withLock { current -> (didTransition: Bool, continuation: CheckedContinuation<CGImage?, Never>?) in
                guard !current.didFinish else { return (false, nil) }
                current.didFinish = true
                let pending = current.continuation
                current.continuation = nil
                return (true, pending)
            }
            guard pending.didTransition else { return }

            if shouldStopAccessing {
                url.stopAccessingSecurityScopedResource()
            }
            onCommit()
            pending.continuation?.resume(returning: image)
        }

        nonisolated func cancel() {
            let pending = state.withLock { current -> CheckedContinuation<CGImage?, Never>? in
                current.isCancelled = true
                guard !current.didFinish, let pending = current.continuation else {
                    return nil
                }
                current.didFinish = true
                current.continuation = nil
                return pending
            }
            guard let pending else { return }

            if shouldStopAccessing {
                url.stopAccessingSecurityScopedResource()
            }
            pending.resume(returning: nil)
        }
    }

    private let cache = ThumbnailMemoryCache()

    private init() {}

    nonisolated private static func cacheKey(for url: URL, size: CGSize) -> String {
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: url) {
            OutputPathUtilities.fileFingerprint(for: url)
        }
        return "\(fingerprint)|\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    nonisolated func cachedThumbnail(for url: URL, size: CGSize) -> CGImage? {
        cache.image(forKey: Self.cacheKey(for: url, size: size))
    }

    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage? {
        let key = Self.cacheKey(for: url, size: size)
        if let cached = cache.image(forKey: key) {
            return cached
        }

        guard !Task.isCancelled else { return nil }

        #if os(macOS)
        let scale = await MainActor.run { NSScreen.main?.backingScaleFactor ?? 2 }
        #elseif os(iOS)
        let scale = await MainActor.run {
            let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let preferredScene = windowScenes.first(where: { $0.activationState == .foregroundActive }) ?? windowScenes.first
            return preferredScene?.screen.scale ?? 2
        }
        #else
        let scale: CGFloat = 2
        #endif
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: size,
            scale: scale,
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
