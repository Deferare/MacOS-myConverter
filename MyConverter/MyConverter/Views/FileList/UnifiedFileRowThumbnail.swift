#if os(macOS)
import AppKit
import QuickLookThumbnailing
import SwiftUI
import Synchronization
import UniformTypeIdentifiers

struct UnifiedFileRowThumbnailView: View {
    let sourceURL: URL
    let size: CGSize
    let cornerRadius: CGFloat
    let borderOpacity: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var thumbnailImage: NSImage?

    init(
        sourceURL: URL,
        size: CGSize,
        cornerRadius: CGFloat,
        borderOpacity: CGFloat
    ) {
        self.sourceURL = sourceURL
        self.size = size
        self.cornerRadius = cornerRadius
        self.borderOpacity = borderOpacity
        _thumbnailImage = State(
            initialValue: UnifiedFileThumbnailGenerator.cachedThumbnail(for: sourceURL)
                ?? UnifiedFileThumbnailGenerator.cachedFallbackIcon(for: sourceURL, size: size)
        )
    }

    private var strokeColor: Color {
        colorScheme == .dark
            ? .white.opacity(borderOpacity)
            : .primary.opacity(borderOpacity)
    }

    private var placeholderFillColor: Color {
        colorScheme == .dark
            ? .white.opacity(0.05)
            : .primary.opacity(0.06)
    }

    var body: some View {
        Group {
            if let thumbnailImage {
                Image(nsImage: thumbnailImage)
                    .resizable()
                    .scaledToFill()
            } else {
                placeholderThumbnail
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
        )
        .overlay(
            RoundedRectangle(
                cornerRadius: cornerRadius,
                style: .continuous
            )
            .stroke(strokeColor, lineWidth: 1)
        )
        .task(id: sourceURL.path) {
            await loadThumbnail()
        }
    }

    private var placeholderThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(placeholderFillColor)

            Image(systemName: "doc")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private func loadThumbnail() async {
        if let cachedThumbnail = UnifiedFileThumbnailGenerator.cachedThumbnail(for: sourceURL) {
            thumbnailImage = cachedThumbnail
            return
        }

        if let icon = UnifiedFileThumbnailGenerator.cachedFallbackIcon(for: sourceURL, size: size) {
            thumbnailImage = icon
        }

        if let generated = await UnifiedFileThumbnailGenerator.generateThumbnail(
            for: sourceURL,
            size: size
        ) {
            guard !Task.isCancelled else { return }
            thumbnailImage = generated
        }
    }
}

private enum UnifiedFileThumbnailGenerator {
    nonisolated(unsafe) private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 120
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    nonisolated(unsafe) private static let fallbackIconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    private final class ThumbnailRequestState: Sendable {
        private struct State: @unchecked Sendable {
            var continuation: CheckedContinuation<NSImage?, Never>?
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

        nonisolated func register(_ continuation: CheckedContinuation<NSImage?, Never>) -> Bool {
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

        nonisolated func complete(with image: NSImage?, onCommit: () -> Void = {}) {
            let pending = state.withLock { current -> (didTransition: Bool, continuation: CheckedContinuation<NSImage?, Never>?) in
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
            let pending = state.withLock { current -> CheckedContinuation<NSImage?, Never>? in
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

    nonisolated private static func thumbnailCacheKey(for url: URL) -> String {
        OutputPathUtilities.fileFingerprint(for: url)
    }

    nonisolated static func cachedThumbnail(for url: URL) -> NSImage? {
        cache.object(forKey: thumbnailCacheKey(for: url) as NSString)
    }

    static func cachedFallbackIcon(for url: URL, size: CGSize) -> NSImage? {
        let ext = url.pathExtension.lowercased()
        let key = "\(ext)|\(Int(size.width))x\(Int(size.height))" as NSString
        if let cached = fallbackIconCache.object(forKey: key) {
            return cached
        }

        let contentType = ext.isEmpty
            ? UTType.data
            : (UTType(filenameExtension: ext) ?? .data)
        let image = NSWorkspace.shared.icon(for: contentType)
        image.size = NSSize(width: size.width, height: size.height)
        fallbackIconCache.setObject(image, forKey: key)
        return image
    }

    static func generateThumbnail(
        for url: URL,
        size: CGSize
    ) async -> NSImage? {
        let keyString = thumbnailCacheKey(for: url)
        if let cachedImage = cache.object(forKey: keyString as NSString) {
            return cachedImage
        }

        guard !Task.isCancelled else { return nil }

        let pointSize = NSSize(width: size.width, height: size.height)
        let scale = NSScreen.main?.backingScaleFactor ?? 2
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

        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<NSImage?, Never>) in
                guard requestState.register(continuation) else { return }

                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    if let cgImage = representation?.cgImage {
                        let image = NSImage(cgImage: cgImage, size: pointSize)
                        let cost = max(1, cgImage.bytesPerRow * cgImage.height)
                        requestState.complete(with: image) {
                            cache.setObject(image, forKey: keyString as NSString, cost: cost)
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
#endif
