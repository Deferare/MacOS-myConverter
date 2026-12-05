#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct UnifiedFileRowThumbnailView: View {
    let kind: ContentViewModel.MediaKind
    let sourceURL: URL
    let size: CGSize
    let cornerRadius: CGFloat
    let borderOpacity: CGFloat
    var isHovered: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var thumbnailImage: NSImage?

    init(
        kind: ContentViewModel.MediaKind,
        sourceURL: URL,
        size: CGSize,
        cornerRadius: CGFloat,
        borderOpacity: CGFloat,
        isHovered: Bool = false
    ) {
        self.kind = kind
        self.sourceURL = sourceURL
        self.size = size
        self.cornerRadius = cornerRadius
        self.borderOpacity = borderOpacity
        self.isHovered = isHovered
        _thumbnailImage = State(
            initialValue: UnifiedFileThumbnailFallback.cachedThumbnail(for: sourceURL, size: size)
                ?? UnifiedFileThumbnailFallback.cachedFallbackIcon(for: sourceURL, size: size)
        )
    }

    private var strokeColor: Color {
        colorScheme == .dark
            ? .white.opacity(isHovered ? borderOpacity * 1.5 : borderOpacity)
            : .black.opacity(borderOpacity * 0.75)
    }

    var body: some View {
        Group {
            if let thumbnailImage {
                Image(nsImage: thumbnailImage)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(reduceMotion ? 1.0 : (isHovered ? 1.04 : 1.0))
                    .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: isHovered)
                    .transition(.opacity)
            } else {
                placeholderThumbnail
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.20), value: thumbnailImage != nil)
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
            .strokeBorder(strokeColor, lineWidth: 1)
        )
        .task(id: "\(sourceURL.path(percentEncoded: false))|\(Int(size.width))x\(Int(size.height))|\(Int((displayScale * 100).rounded()))") {
            await loadThumbnail()
        }
    }

    private var placeholderThumbnail: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            kind.liquidGlassTint.opacity(colorScheme == .dark ? 0.22 : 0.14),
                            kind.secondaryGlassTint.opacity(colorScheme == .dark ? 0.10 : 0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Image(systemName: kind.sidebarSystemImage)
                .font(.title3.weight(.semibold))
                .foregroundStyle(kind.accessibleTint(for: colorScheme))
        }
    }

    private func loadThumbnail() async {
        if thumbnailImage == nil,
           let icon = UnifiedFileThumbnailFallback.cachedFallbackIcon(for: sourceURL, size: size) {
            thumbnailImage = icon
        }

        if let cgImage = await QuickLookThumbnailProviderService.shared.makeThumbnail(
            for: sourceURL,
            size: size,
            scale: displayScale
        ) {
            guard !Task.isCancelled else { return }
            thumbnailImage = NSImage(cgImage: cgImage, size: NSSize(width: size.width, height: size.height))
        }
    }
}

private enum UnifiedFileThumbnailFallback {
    private static let fallbackIconCache: NSCache<NSString, NSImage> = {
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
