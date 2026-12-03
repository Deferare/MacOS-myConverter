#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif
import CoreGraphics
import Foundation
import QuickLookThumbnailing
import Synchronization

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
            #if os(macOS)
            cache.countLimit = 400
            cache.totalCostLimit = 64 * 1024 * 1024
            #else
            cache.countLimit = 200
            cache.totalCostLimit = 32 * 1024 * 1024
            #endif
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

    private struct InFlightState: Sendable {
        var inFlight: [String: InFlightContinuation<CGImage?>] = [:]
        var latestCacheKeyByPathAndGeometry = BoundedKeyedCache<String>(maxEntries: 512)
        var cachedDisplayScale: CGFloat?
    }

    private let cache = ThumbnailMemoryCache()
    private let inFlightState = Mutex(InFlightState())

    private init() {}

    private static func geometrySuffix(size: CGSize, scale: CGFloat) -> String {
        let safeScale = (scale.isFinite && scale > 0) ? min(scale, 8) : 2
        let safeW = (size.width.isFinite && size.width > 0) ? min(size.width, 16_384) : 0
        let safeH = (size.height.isFinite && size.height > 0) ? min(size.height, 16_384) : 0
        let scaledPercent = max(100, Int((safeScale * 100).rounded()))
        return "\(Int(safeW.rounded()))x\(Int(safeH.rounded()))@\(scaledPercent)"
    }

    private static func fastLookupKey(for url: URL, size: CGSize, scale: CGFloat) -> String {
        "\(url.standardizedFileURL.path(percentEncoded: false))|\(geometrySuffix(size: size, scale: scale))"
    }

    private static func cacheKey(for url: URL, size: CGSize, scale: CGFloat) -> String {
        let fingerprint = SecurityScopedResourceAccess.withAccess(to: url) {
            OutputPathUtilities.fileFingerprint(for: url)
        }
        return "\(fingerprint)|\(geometrySuffix(size: size, scale: scale))"
    }

    func cachedThumbnail(for url: URL, size: CGSize, scale: CGFloat = 2) -> CGImage? {
        let lookupKey = Self.fastLookupKey(for: url, size: size, scale: scale)
        guard let resolvedKey = inFlightState.withLock({ $0.latestCacheKeyByPathAndGeometry[lookupKey] }) else {
            return nil
        }
        return cache.image(forKey: resolvedKey)
    }

    @MainActor
    func resolvedDefaultDisplayScale() -> CGFloat {
        if let cachedScale = inFlightState.withLock({ $0.cachedDisplayScale }) {
            return cachedScale
        }
        #if os(macOS)
        let resolvedScale = NSScreen.main?.backingScaleFactor ?? 2
        #elseif os(iOS)
        let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let preferredScene = windowScenes.first(where: { $0.activationState == .foregroundActive }) ?? windowScenes.first
        let resolvedScale = preferredScene?.screen.scale ?? 2
        #else
        let resolvedScale: CGFloat = 2
        #endif
        inFlightState.withLock { $0.cachedDisplayScale = resolvedScale }
        return resolvedScale
    }

    @concurrent
    func makeThumbnail(for url: URL, size: CGSize) async -> CGImage? {
        guard !Task.isCancelled,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return nil
        }

        let scale: CGFloat
        if let cachedScale = inFlightState.withLock({ $0.cachedDisplayScale }) {
            scale = cachedScale
        } else {
            scale = await resolvedDefaultDisplayScale()
        }

        return await makeThumbnail(for: url, size: size, scale: scale)
    }

    @concurrent
    func makeThumbnail(for url: URL, size: CGSize, scale: CGFloat) async -> CGImage? {
        guard !Task.isCancelled,
              size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else {
            return nil
        }

        let safeScale = (scale.isFinite && scale > 0) ? min(scale, 8) : 2
        let key = Self.cacheKey(for: url, size: size, scale: safeScale)
        if let cached = cache.image(forKey: key) {
            return cached
        }

        guard !Task.isCancelled else { return nil }

        return await InFlightOperationSupport.loadCachedAsyncValue(
            using: inFlightState,
            cachedValue: { [cache] _ in
                cache.image(forKey: key).map(Optional.some)
            },
            existingInFlight: { $0.inFlight[key] },
            storeInFlight: { $0.inFlight[key] = $1 },
            build: { [cache] in
                guard !Task.isCancelled else { return nil }
                let sendableRequest = SendableThumbnailRequest(
                    request: QLThumbnailGenerator.Request(
                        fileAt: url,
                        size: size,
                        scale: safeScale,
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
            },
            shouldCache: { $0 != nil },
            storeCachedValue: { state, _ in
                let lookupKey = Self.fastLookupKey(for: url, size: size, scale: safeScale)
                state.latestCacheKeyByPathAndGeometry.insert(key, forKey: lookupKey)
            }
        )
    }
}
