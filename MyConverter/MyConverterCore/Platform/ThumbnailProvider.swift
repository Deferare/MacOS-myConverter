#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
import CoreGraphics
import Foundation
import QuickLookThumbnailing

nonisolated protocol ThumbnailProvider: AnyObject, Sendable {
    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage?
}

nonisolated final class QuickLookThumbnailProviderService: ThumbnailProvider, @unchecked Sendable {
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

    private struct SendableThumbnailRequest: @unchecked Sendable {
        let request: QLThumbnailGenerator.Request
    }

    private let cache = ThumbnailMemoryCache()

    private init() {}

    private static func cacheKey(for url: URL, size: CGSize, scale: CGFloat) -> String {
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: url) {
            OutputPathUtilities.fileFingerprint(for: url)
        }
        let safeScale = (scale.isFinite && scale > 0) ? min(scale, 8) : 2
        let safeW = (size.width.isFinite && size.width > 0) ? min(size.width, 16_384) : 0
        let safeH = (size.height.isFinite && size.height > 0) ? min(size.height, 16_384) : 0
        let scaledPercent = max(100, Int((safeScale * 100).rounded()))
        return "\(fingerprint)|\(Int(safeW.rounded()))x\(Int(safeH.rounded()))@\(scaledPercent)"
    }

    func cachedThumbnail(for url: URL, size: CGSize, scale: CGFloat = 2) -> CGImage? {
        cache.image(forKey: Self.cacheKey(for: url, size: size, scale: scale))
    }

    @concurrent
    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage? {
        guard !Task.isCancelled,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return nil
        }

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

        guard !Task.isCancelled else { return nil }

        let key = Self.cacheKey(for: url, size: size, scale: scale)
        if let cached = cache.image(forKey: key) {
            return cached
        }

        guard !Task.isCancelled else { return nil }

        let sendableRequest = SendableThumbnailRequest(
            request: QLThumbnailGenerator.Request(
                fileAt: url,
                size: size,
                scale: scale,
                representationTypes: .thumbnail
            )
        )
        let shouldStopAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if shouldStopAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let representation = try? await withTaskCancellationHandler {
            try await QLThumbnailGenerator.shared.generateBestRepresentation(for: sendableRequest.request)
        } onCancel: {
            QLThumbnailGenerator.shared.cancel(sendableRequest.request)
        }

        guard !Task.isCancelled, let cgImage = representation?.cgImage else {
            return nil
        }

        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
        cache.store(cgImage, forKey: key, cost: cost)
        return cgImage
    }
}
