#if os(macOS)
import AppKit
import SwiftUI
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
            initialValue: UnifiedFileThumbnailFallback.cachedThumbnail(for: sourceURL, size: size)
                ?? UnifiedFileThumbnailFallback.cachedFallbackIcon(for: sourceURL, size: size)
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
        .task(id: sourceURL.path(percentEncoded: false)) {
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
        if let cachedThumbnail = UnifiedFileThumbnailFallback.cachedThumbnail(for: sourceURL, size: size) {
            thumbnailImage = cachedThumbnail
            return
        }

        if let icon = UnifiedFileThumbnailFallback.cachedFallbackIcon(for: sourceURL, size: size) {
            thumbnailImage = icon
        }

        if let cgImage = await QuickLookThumbnailProviderService.shared.makeThumbnail(
            for: sourceURL,
            size: size
        ) {
            guard !Task.isCancelled else { return }
            thumbnailImage = NSImage(cgImage: cgImage, size: NSSize(width: size.width, height: size.height))
        }
    }
}

private enum UnifiedFileThumbnailFallback {
    nonisolated(unsafe) private static let fallbackIconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    static func cachedThumbnail(for url: URL, size: CGSize) -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let cgImage = QuickLookThumbnailProviderService.shared.cachedThumbnail(
            for: url,
            size: size,
            scale: scale
        ) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: size.width, height: size.height))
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
}
#endif
