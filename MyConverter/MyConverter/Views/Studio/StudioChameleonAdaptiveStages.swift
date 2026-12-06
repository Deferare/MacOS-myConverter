import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - 1. Interactive Chameleon Liquid Glass Vector Stage (.svg)

struct StudioInteractiveVectorSVGStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onPreview: () -> Void
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var rawSVG: String = ""
    @State private var pathCount: Int = 0
    @State private var layerCount: Int = 0
    @State private var dimensionsBadge: String? = nil
    @State private var paletteSwatches: [(hex: String, color: Color)] = []
    @State private var isWireframeMode = false
    @State private var backdropMode: Int = 0 // 0: checkerboard, 1: light, 2: obsidian
    @State private var vectorZoom: CGFloat = 1.0
    @State private var copiedHex: String? = nil
    @State private var isHovered = false
    @Namespace private var svgModeNamespace

    private var activeHexString: String {
        paletteSwatches.first?.hex ?? "#3B82F6"
    }

    private var wrappedHTML: String {
        let zoomStr = String(format: "%.2f", vectorZoom)
        let wireframeCSS: String = isWireframeMode ? """
        svg * {
          fill: none !important;
          stroke: \(activeHexString) !important;
          stroke-width: 1.5px !important;
          vector-effect: non-scaling-stroke !important;
        }
        svg rect#backdrop { display: none !important; }
        """ : ""
        let bgCSS: String = {
            switch backdropMode {
            case 1: return "background:#ffffff;"
            case 2: return "background:#0b101a;"
            default:
                let c1 = colorScheme == .dark ? "rgba(255,255,255,0.06)" : "rgba(0,0,0,0.045)"
                let c2 = colorScheme == .dark ? "rgba(255,255,255,0.02)" : "rgba(0,0,0,0.015)"
                return "background-image:linear-gradient(45deg,\(c1) 25%,transparent 25%),linear-gradient(-45deg,\(c1) 25%,transparent 25%),linear-gradient(45deg,transparent 75%,\(c1) 75%),linear-gradient(-45deg,transparent 75%,\(c1) 75%);background-size:18px 18px;background-position:0 0,0 9px,9px -9px,-9px 0;background-color:\(c2);"
            }
        }()
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width,initial-scale=1"/>
        <style>
        html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;display:flex;align-items:center;justify-content:center;\(bgCSS)}
        .wrap{width:100%;height:100%;display:flex;align-items:center;justify-content:center;padding:14px;box-sizing:border-box;}
        svg{max-width:100%;max-height:100%;width:auto;height:auto;transform:scale(\(zoomStr));transition:transform 0.24s cubic-bezier(0.22,1,0.36,1);filter:drop-shadow(0 6px 18px rgba(0,0,0,0.14));}
        \(wireframeCSS)
        </style>
        </head>
        <body><div class="wrap">\(rawSVG)</div></body>
        </html>
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                if !rawSVG.isEmpty {
                    StudioLiveHTMLWebView(htmlContent: wrappedHTML, baseURL: url.deletingLastPathComponent())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompact ? 208 : 246)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: isHovered
                                ? [accentColor.opacity(0.45), Color.white.opacity(colorScheme == .dark ? 0.16 : 0.65)]
                                : [Color.white.opacity(colorScheme == .dark ? 0.16 : 0.55), Color.primary.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    Image(systemName: isWireframeMode ? "skew" : "scribble.variable")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accentColor)
                        .contentTransition(.symbolEffect(.replace))
                    Text(svgSpecText)
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        // Artwork <-> Wireframe X-Ray morphing glass toggle
                        HStack(spacing: 2) {
                            svgModeButton(isWire: false, title: String(localized: "Vector"), symbol: "scribble.variable")
                            svgModeButton(isWire: true, title: String(localized: "Wireframe"), symbol: "skew")
                        }
                        .padding(2)
                        .glassEffect(.regular.interactive(), in: Capsule())

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                if vectorZoom < 1.8 { vectorZoom = 2.0 }
                                else if vectorZoom < 3.5 { vectorZoom = 4.0 }
                                else if vectorZoom < 6.0 { vectorZoom = 6.0 }
                                else { vectorZoom = 1.0 }
                            }
                        } label: {
                            Text(vectorZoom <= 1.05 ? "1×" : "\(Int(vectorZoom.rounded()))×")
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(vectorZoom > 1.05 ? Color.white : Color.primary)
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background {
                                    if vectorZoom > 1.05 {
                                        Capsule().fill(accentColor)
                                    }
                                }
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Cycle infinite vector zoom"))

                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                backdropMode = (backdropMode + 1) % 3
                            }
                        } label: {
                            Image(systemName: backdropMode == 0 ? "checkerboard.rectangle" : (backdropMode == 1 ? "sun.max.fill" : "moon.fill"))
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 26, height: 26)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help(String(localized: "Toggle preview backdrop"))

                        Button(action: onPreview) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 26, height: 26)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .help("Quick Look preview")
                    }
                }
                .padding(10)
            }
            .overlay(alignment: .bottomTrailing) {
                if !paletteSwatches.isEmpty {
                    HStack(spacing: 5) {
                        if let copiedHex {
                            Text(copiedHex)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.primary)
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                        }
                        ForEach(paletteSwatches, id: \.hex) { swatch in
                            Button {
                                onCopyText(swatch.hex)
                                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                    copiedHex = swatch.hex
                                }
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.4))
                                    if copiedHex == swatch.hex {
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                            copiedHex = nil
                                        }
                                    }
                                }
                            } label: {
                                Circle()
                                    .fill(swatch.color)
                                    .frame(width: 12, height: 12)
                                    .overlay { Circle().strokeBorder(Color.white.opacity(0.68), lineWidth: 1) }
                                    .scaleEffect(copiedHex == swatch.hex ? 1.24 : 1.0)
                            }
                            .buttonStyle(.plain)
                            .help("Copy \(swatch.hex)")
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .glassEffect(.regular.interactive(), in: Capsule())
                    .padding(10)
                }
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: isWireframeMode)
        .sensoryFeedback(.impact(weight: .light), trigger: vectorZoom)
        #endif
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .utility) {
                Self.parseSVGFile(url: url)
            }.value
            rawSVG = parsed.svg
            pathCount = parsed.paths
            layerCount = parsed.layers
            dimensionsBadge = parsed.viewBoxText
            let mapped: [(hex: String, color: Color)] = parsed.hexSwatches.compactMap { hex in
                guard let c = Self.color(fromHex: hex) else { return nil }
                return (hex: hex, color: c)
            }
            paletteSwatches = mapped
            if let first = mapped.first?.color {
                onAccentChanged?(first, mapped.dropFirst().first?.color)
            }
        }
    }

    private var svgSpecText: String {
        var parts = ["SVG"]
        if pathCount > 0 { parts.append(String(localized: "\(pathCount) paths")) }
        if layerCount > 1 { parts.append(String(localized: "\(layerCount) layers")) }
        else if let dimensionsBadge { parts.append(dimensionsBadge) }
        return parts.joined(separator: " · ")
    }

    private func svgModeButton(isWire: Bool, title: String, symbol: String) -> some View {
        let selected = (isWireframeMode == isWire)
        return Button {
            guard !selected else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                isWireframeMode = isWire
            }
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                if !isCompact {
                    Text(title)
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, isCompact ? 7 : 8)
            .frame(height: 22)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .matchedGeometryEffect(id: "svgWireToggle", in: svgModeNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private nonisolated static func parseSVGFile(url: URL) -> (svg: String, paths: Int, layers: Int, viewBoxText: String?, hexSwatches: [String]) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let text = String(data: data.prefix(1_800_000), encoding: .utf8) else {
            return ("", 0, 0, nil, [])
        }
        let paths = text.components(separatedBy: "<path").count - 1
            + text.components(separatedBy: "<circle").count - 1
            + text.components(separatedBy: "<polygon").count - 1
        let layers = max(1, text.components(separatedBy: "<g ").count - 1)

        var viewBoxText: String? = nil
        if let vbRx = try? NSRegularExpression(pattern: #"viewBox=["'][\d.\-]+\s+[\d.\-]+\s+([\d.]+)\s+([\d.]+)["']"#),
           let m = vbRx.firstMatch(in: text, range: NSRange(location: 0, length: min((text as NSString).length, 1200))),
           m.numberOfRanges >= 3 {
            let w = Int((Double((text as NSString).substring(with: m.range(at: 1))) ?? 0).rounded())
            let h = Int((Double((text as NSString).substring(with: m.range(at: 2))) ?? 0).rounded())
            if w > 0 && h > 0 { viewBoxText = "\(w)×\(h)" }
        }

        var swatches: [String] = []
        var seen = Set<String>()
        if let hexRx = try? NSRegularExpression(pattern: #"#[0-9A-Fa-f]{6}\b"#) {
            let sample = String(text.prefix(40_000))
            for m in hexRx.matches(in: sample, range: NSRange(location: 0, length: (sample as NSString).length)) {
                let hex = (sample as NSString).substring(with: m.range).uppercased()
                guard hex != "#FFFFFF", hex != "#000000", seen.insert(hex).inserted else { continue }
                swatches.append(hex)
                if swatches.count >= 5 { break }
            }
        }
        return (text, max(0, paths), layers, viewBoxText, swatches)
    }

    private nonisolated static func color(fromHex hex: String) -> Color? {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return nil }
        return Color(
            red: Double((val >> 16) & 0xFF) / 255.0,
            green: Double((val >> 8) & 0xFF) / 255.0,
            blue: Double(val & 0xFF) / 255.0
        )
    }
}

// MARK: - 2. Interactive Chameleon Apple Books eBook Stage (.epub)

struct StudioInteractiveEPUBBookStage: View {
    let url: URL
    let filename: String
    let sizeText: String?
    let isCompact: Bool
    let accentColor: Color
    let onOpenInBooks: () -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var book: StudioParsedEPUBPreview? = nil
    @State private var coverImage: CGImage? = nil
    @State private var selectedChapterIndex: Int = 0
    @State private var isReaderExpanded: Bool = false
    @State private var isCoverHovered: Bool = false
    @Namespace private var chapterPillNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                // Tactile 3D Hardcover Book Stage
                Button(action: onOpenInBooks) {
                    ZStack(alignment: .leading) {
                        // Subtle stacked paper pages behind cover
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.92))
                            .frame(width: isCompact ? 80 : 94, height: isCompact ? 118 : 138)
                            .offset(x: 5, y: 2)
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 8, y: 4)

                        Group {
                            if let coverImage {
                                Image(decorative: coverImage, scale: displayScale)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                LinearGradient(
                                    colors: [accentColor, accentColor.opacity(0.65)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                .overlay {
                                    Image(systemName: "book.closed.fill")
                                        .font(.system(size: 28, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.92))
                                }
                            }
                        }
                        .frame(width: isCompact ? 80 : 94, height: isCompact ? 118 : 138)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .leading) {
                            // Subtle optical book-spine crease
                            LinearGradient(
                                colors: [Color.black.opacity(0.24), Color.white.opacity(0.22), Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 9)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.24 : 0.55), lineWidth: 0.9)
                        }
                        .shadow(color: accentColor.opacity(colorScheme == .dark ? 0.34 : 0.20), radius: 12, y: 5)
                    }
                    .rotation3DEffect(
                        .degrees(!reduceMotion && isCoverHovered ? -7 : -3),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.6
                    )
                    .scaleEffect(!reduceMotion && isCoverHovered ? 1.03 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.72), value: isCoverHovered)
                }
                .buttonStyle(.plain)
                #if os(macOS)
                .onHover { isCoverHovered = $0 }
                #endif
                .help(String(localized: "Open in Apple Books"))

                VStack(alignment: .leading, spacing: 6) {
                    Text(book?.title ?? filename)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    if let author = book?.author, !author.isEmpty {
                        Text(author)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Text("EPUB 3")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13), in: Capsule())

                        if let book, !book.chapters.isEmpty {
                            Text(String(localized: "\(book.chapters.count) chapters · ~\(book.estimatedReadingMinutes)m"))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        if let sizeText {
                            Text("· \(sizeText)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }

                    // Tactile Chapter Pill Switcher
                    if let chapters = book?.chapters, !chapters.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(chapters) { ch in
                                    let isSelected = selectedChapterIndex == ch.id
                                    Button {
                                        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                                            selectedChapterIndex = ch.id
                                        }
                                    } label: {
                                        Text("\(ch.id + 1). \(ch.title)")
                                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                            .lineLimit(1)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4.5)
                                            .background {
                                                if isSelected {
                                                    Capsule(style: .continuous)
                                                        .fill(accentColor)
                                                        .matchedGeometryEffect(id: "epubChPill", in: chapterPillNamespace)
                                                }
                                            }
                                            .glassEffect(.regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Inline Serif eBook Reader Excerpt
            if let chapters = book?.chapters,
               selectedChapterIndex >= 0,
               selectedChapterIndex < chapters.count {
                let activeChapter = chapters[selectedChapterIndex]
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(activeChapter.title)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82)) {
                                isReaderExpanded.toggle()
                            }
                        } label: {
                            Text(isReaderExpanded ? "Less" : "Read")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accentColor)
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView {
                        Text(activeChapter.excerpt)
                            .font(.system(.callout, design: .serif))
                            .lineSpacing(4)
                            .foregroundStyle(.primary.opacity(0.92))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: isReaderExpanded ? 240 : 96)
                }
                .padding(12)
                .background {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
                        }
                }
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, accentTint: accentColor)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedChapterIndex)
        #endif
        .task(id: url) {
            selectedChapterIndex = 0
            isReaderExpanded = false
            let parsed = await Task.detached(priority: .utility) {
                StudioParsedEPUBPreview.parse(url: url)
            }.value
            book = parsed
            if let coverData = parsed?.coverImageData,
               let src = CGImageSourceCreateWithData(coverData as CFData, nil),
               let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                coverImage = cg
                let accents = await Task.detached(priority: .utility) {
                    Self.sampleCoverAccents(from: cg)
                }.value
                if let primary = accents.primary {
                    onAccentChanged?(primary, accents.secondary)
                }
            }
        }
    }

    private nonisolated static func sampleCoverAccents(from cgImage: CGImage) -> (primary: Color?, secondary: Color?) {
        let side = 20
        var px = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &px, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return (nil, nil) }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var best: [(sat: Double, r: Double, g: Double, b: Double)] = []
        for i in stride(from: 0, to: px.count, by: 4) {
            let r = Double(px[i]) / 255.0, g = Double(px[i + 1]) / 255.0, b = Double(px[i + 2]) / 255.0
            let mx = max(r, max(g, b)), mn = min(r, min(g, b))
            let sat = mx > 0.12 ? (mx - mn) / mx : 0
            if sat >= 0.25 && mx >= 0.25 {
                best.append((sat, r, g, b))
            }
        }
        best.sort { $0.sat > $1.sat }
        guard let first = best.first else { return (nil, nil) }
        let p = Color(red: first.r, green: first.g, blue: first.b)
        let s = best.first(where: { abs($0.r - first.r) + abs($0.g - first.g) + abs($0.b - first.b) > 0.35 })
            .map { Color(red: $0.r, green: $0.g, blue: $0.b) }
        return (p, s)
    }
}

// MARK: - 3. Interactive Chameleon Pro Colorist 3D LUT Stage (.cube)

struct StudioInteractiveColorLUTStage: View {
    let url: URL
    let sampleSourceImageURL: URL?
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var parsedLUT: StudioParsedCubeLUT? = nil
    @State private var basePreviewCIImage: CIImage? = nil
    @State private var renderedGradedCG: CGImage? = nil
    @State private var lutIntensity: Double = 1.0
    @State private var showsCurvesView: Bool = false
    @State private var copiedToneHex: String? = nil
    @Namespace private var lutModeNamespace

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Compact pro colorist header with Preview <-> RGB Curves morphing glass toggle
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "cube.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accentColor)
                    Text(parsedLUT?.title ?? "3D LUT")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                if let lut = parsedLUT {
                    Text("\(lut.dimension)³")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.13), in: Capsule())
                }

                Spacer(minLength: 4)

                HStack(spacing: 2) {
                    lutModeButton(curves: false, title: String(localized: "Preview"), symbol: "camera.filters")
                    lutModeButton(curves: true, title: String(localized: "Curves"), symbol: "waveform.path.ecg")
                }
                .padding(2)
                .glassEffect(.regular.interactive(), in: Capsule())
            }

            if showsCurvesView, let lut = parsedLUT {
                // Interactive RGB Transfer Curves Canvas
                VStack(alignment: .leading, spacing: 8) {
                    Canvas { ctx, size in
                        let w = size.width, h = size.height
                        // Subtle 4x4 reference grid
                        var gridPath = Path()
                        for step in 1..<4 {
                            let x = w * CGFloat(step) / 4.0
                            let y = h * CGFloat(step) / 4.0
                            gridPath.move(to: CGPoint(x: x, y: 0))
                            gridPath.addLine(to: CGPoint(x: x, y: h))
                            gridPath.move(to: CGPoint(x: 0, y: y))
                            gridPath.addLine(to: CGPoint(x: w, y: y))
                        }
                        ctx.stroke(gridPath, with: .color(.primary.opacity(colorScheme == .dark ? 0.08 : 0.06)), lineWidth: 0.75)

                        // Neutral reference diagonal
                        var diag = Path()
                        diag.move(to: CGPoint(x: 0, y: h))
                        diag.addLine(to: CGPoint(x: w, y: 0))
                        ctx.stroke(diag, with: .color(.secondary.opacity(0.26)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                        func drawCurve(_ values: [Double], color: Color) {
                            guard values.count >= 2 else { return }
                            var p = Path()
                            for (i, v) in values.enumerated() {
                                let x = w * CGFloat(i) / CGFloat(values.count - 1)
                                let y = h * (1.0 - CGFloat(min(max(v, 0), 1)))
                                if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                                else { p.addLine(to: CGPoint(x: x, y: y)) }
                            }
                            ctx.stroke(p, with: .color(color.opacity(0.92)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        }

                        drawCurve(lut.diagonalR, color: Color(red: 0.96, green: 0.34, blue: 0.34))
                        drawCurve(lut.diagonalG, color: Color(red: 0.22, green: 0.84, blue: 0.48))
                        drawCurve(lut.diagonalB, color: Color(red: 0.28, green: 0.58, blue: 1.0))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: isCompact ? 136 : 156)
                    .padding(10)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Shadow / Midtone / Highlight Chameleon Color Swatches
                    HStack(spacing: 8) {
                        toneChip(label: String(localized: "Shadows"), rgb: lut.shadowRGB)
                        toneChip(label: String(localized: "Midtones"), rgb: lut.midtoneRGB)
                        toneChip(label: String(localized: "Highlights"), rgb: lut.highlightRGB)
                    }
                }
                .transition(.opacity)
            } else {
                // Live Metal CIColorCube Preview + Silky Liquid Glass Intensity Slider
                VStack(spacing: 9) {
                    ZStack {
                        if let renderedGradedCG {
                            Image(decorative: renderedGradedCG, scale: displayScale)
                                .resizable()
                                .scaledToFill()
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                                .clipped()
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(accentColor.opacity(0.12))
                                .overlay { ProgressView().controlSize(.small) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: isCompact ? 156 : 186)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        Text(lutIntensity <= 0.02 ? String(localized: "Original") : String(localized: "LUT \(Int((lutIntensity * 100).rounded()))%"))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .glassEffect(.regular, in: Capsule())
                            .padding(8)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.50), lineWidth: 0.85)
                    }

                    // Tactile Intensity Scrubber
                    HStack(spacing: 10) {
                        Text("0%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                        Slider(value: $lutIntensity, in: 0...1)
                            .tint(accentColor)
                        Text("100%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                }
                .transition(.opacity)
            }
        }
        .padding(14)
        .background {
            LiquidGlassControlSurface(cornerRadius: 16, accentTint: accentColor)
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: showsCurvesView)
        #endif
        .task(id: url) {
            lutIntensity = 1.0
            showsCurvesView = false
            let lut = await Task.detached(priority: .utility) {
                StudioParsedCubeLUT.parse(url: url)
            }.value
            parsedLUT = lut
            if let lut {
                let sh = Color(red: lut.shadowRGB.r, green: lut.shadowRGB.g, blue: lut.shadowRGB.b)
                let hi = Color(red: lut.highlightRGB.r, green: lut.highlightRGB.g, blue: lut.highlightRGB.b)
                let mid = Color(red: lut.midtoneRGB.r, green: lut.midtoneRGB.g, blue: lut.midtoneRGB.b)
                // Pick the most chromatic LUT zone as Chameleon accent
                let primary = Self.isChromatic(lut.midtoneRGB) ? mid : (Self.isChromatic(lut.highlightRGB) ? hi : sh)
                let secondary = Self.isChromatic(lut.shadowRGB) ? sh : hi
                onAccentChanged?(primary, secondary)
            }
            let baseCI = await Task.detached(priority: .utility) {
                Self.loadPreviewBaseImage(sourceURL: sampleSourceImageURL)
            }.value
            basePreviewCIImage = baseCI
            renderLiveGradedPreview()
        }
        .onChange(of: lutIntensity) { _, _ in
            renderLiveGradedPreview()
        }
    }

    private func renderLiveGradedPreview() {
        guard let base = basePreviewCIImage, let lut = parsedLUT else { return }
        let out = lut.apply(to: base, intensity: lutIntensity)
        if let cg = ciContext.createCGImage(out, from: base.extent) {
            renderedGradedCG = cg
        }
    }

    private func lutModeButton(curves: Bool, title: String, symbol: String) -> some View {
        let selected = (showsCurvesView == curves)
        return Button {
            guard !selected else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78)) {
                showsCurvesView = curves
            }
        } label: {
            HStack(spacing: 3.5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : Color.secondary)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(accentColor)
                        .matchedGeometryEffect(id: "lutModeToggle", in: lutModeNamespace)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func toneChip(label: String, rgb: (r: Double, g: Double, b: Double)) -> some View {
        let hex = String(format: "#%02X%02X%02X", Int((rgb.r * 255).rounded()), Int((rgb.g * 255).rounded()), Int((rgb.b * 255).rounded()))
        let color = Color(red: rgb.r, green: rgb.g, blue: rgb.b)
        let isCopied = copiedToneHex == hex
        return Button {
            onCopyText(hex)
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                copiedToneHex = hex
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.3))
                if copiedToneHex == hex { copiedToneHex = nil }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 14, height: 14)
                    .overlay { Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 1) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(label)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(isCopied ? String(localized: "Copied") : hex)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(isCopied ? Color.green : Color.primary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.02, pressedScale: 0.96))
    }

    private nonisolated static func isChromatic(_ rgb: (r: Double, g: Double, b: Double)) -> Bool {
        let mx = max(rgb.r, max(rgb.g, rgb.b))
        let mn = min(rgb.r, min(rgb.g, rgb.b))
        return (mx - mn) >= 0.06 && mx >= 0.14
    }

    private nonisolated static func loadPreviewBaseImage(sourceURL: URL?) -> CIImage? {
        if let sourceURL,
           let src = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 640,
                kCGImageSourceCreateThumbnailWithTransform: true
            ]
            if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                return CIImage(cgImage: thumb)
            }
        }
        // Built-in pro calibration color-spectrum card when no source photo is attached
        let w = 600, h = 320
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        if let sky = CGGradient(
            colorsSpace: cs,
            colors: [
                CGColor(red: 0.14, green: 0.24, blue: 0.44, alpha: 1),
                CGColor(red: 0.88, green: 0.56, blue: 0.36, alpha: 1),
                CGColor(red: 0.16, green: 0.36, blue: 0.32, alpha: 1)
            ] as CFArray,
            locations: [0, 0.52, 1]
        ) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: CGFloat(h)), end: CGPoint(x: CGFloat(w), y: 0), options: [])
        }
        // Color checker calibration tiles along lower strip
        let patches: [(CGFloat, CGFloat, CGFloat)] = [
            (0.08, 0.08, 0.10), (0.35, 0.35, 0.37), (0.68, 0.68, 0.70), (0.94, 0.94, 0.96),
            (0.84, 0.32, 0.28), (0.92, 0.68, 0.26), (0.24, 0.72, 0.44), (0.20, 0.54, 0.88)
        ]
        let tileW = (CGFloat(w) - 48) / CGFloat(patches.count)
        for (i, c) in patches.enumerated() {
            let rect = CGRect(x: 24 + CGFloat(i) * tileW + 3, y: 22, width: tileW - 6, height: 52)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil))
            ctx.setFillColor(CGColor(red: c.0, green: c.1, blue: c.2, alpha: 1))
            ctx.fillPath()
        }
        guard let cg = ctx.makeImage() else { return nil }
        return CIImage(cgImage: cg)
    }
}
