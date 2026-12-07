import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Hex Color Helper for Solstice Stages

private func solsticeColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private func solsticeRelativeLuminance(hex: String) -> Double {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return 0.5 }
    func channel(_ raw: Double) -> Double {
        raw <= 0.03928 ? raw / 12.92 : pow((raw + 0.055) / 1.055, 2.4)
    }
    let r = channel(Double((val >> 16) & 0xFF) / 255.0)
    let g = channel(Double((val >> 8) & 0xFF) / 255.0)
    let b = channel(Double(val & 0xFF) / 255.0)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

private func solsticeContrastRatio(hex1: String, hex2: String) -> Double {
    let l1 = solsticeRelativeLuminance(hex: hex1)
    let l2 = solsticeRelativeLuminance(hex: hex2)
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
}

// MARK: - 1. Chameleon Interactive Subtitle & Caption Stage (.srt / .vtt)

struct StudioInteractiveSubtitleStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var cues: [StudioSubtitleCue] = []
    @State private var searchQuery: String = ""
    @State private var shiftOffsetSeconds: Double = 0.0
    @State private var copiedCueID: Int? = nil

    private var isVTT: Bool {
        url.pathExtension.lowercased() == "vtt"
    }

    private var filteredCues: [StudioSubtitleCue] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return cues }
        return cues.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    private var sdhCueCount: Int {
        cues.filter { $0.text.contains("[") && $0.text.contains("]") }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Top bar: telemetry + live time-shift nudge controls
            HStack(spacing: 8) {
                Label("\(cues.count) cues", systemImage: "captions.bubble.fill")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular.tint(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)), in: Capsule())

                if sdhCueCount > 0 {
                    Label("\(sdhCueCount) SDH", systemImage: "waveform.badge.magnifyingglass")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .glassEffect(.regular.tint(Color.teal.opacity(0.16)), in: Capsule())
                }

                Spacer(minLength: 4)

                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                shiftOffsetSeconds -= 0.5
                            }
                        } label: {
                            Text("-0.5s")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        if abs(shiftOffsetSeconds) > 0.01 {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                    shiftOffsetSeconds = 0
                                }
                            } label: {
                                Text(String(format: "%+.1fs", shiftOffsetSeconds))
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .frame(height: 26)
                                    .background(accentColor, in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Reset time shift")
                        }

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                shiftOffsetSeconds += 0.5
                            }
                        } label: {
                            Text("+0.5s")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            }

            // Minimal search bar
            if cues.count >= 5 {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Filter subtitle cues…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background {
                    LiquidGlassControlSurface(cornerRadius: 12)
                }
            }

            // Scrollable cue timeline
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(filteredCues.prefix(120)) { cue in
                        let start = max(0, cue.startSeconds + shiftOffsetSeconds)
                        let end = max(start + 0.3, cue.endSeconds + shiftOffsetSeconds)
                        let isSDH = cue.text.hasPrefix("[") && cue.text.hasSuffix("]")

                        Button {
                            onCopyText(cue.text)
                            copiedCueID = cue.id
                            Task {
                                try? await Task.sleep(for: .seconds(1.2))
                                if copiedCueID == cue.id { copiedCueID = nil }
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Text(StudioSolsticeAppleEngines.formatTimestamp(start, isVTT: isVTT).prefix(8))
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(isSDH ? Color.teal : accentColor)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(
                                        (isSDH ? Color.teal : accentColor).opacity(colorScheme == .dark ? 0.18 : 0.11),
                                        in: Capsule()
                                    )

                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(Array(cue.lines.enumerated()), id: \.offset) { idx, line in
                                        Text(line)
                                            .font(idx == 0 ? .callout : .caption)
                                            .foregroundStyle(idx == 0 ? .primary : .secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                }

                                Spacer(minLength: 4)

                                Image(systemName: copiedCueID == cue.id ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedCueID == cue.id ? Color.green : Color.secondary.opacity(0.6))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                            }
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.008, pressedScale: 0.99))
                        .help("Copy cue (\(StudioSolsticeAppleEngines.formatTimestamp(start, isVTT: isVTT)) – \(StudioSolsticeAppleEngines.formatTimestamp(end, isVTT: isVTT)))")
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: isCompact ? 220 : 250)

            // Bottom quick copy strip
            HStack(spacing: 8) {
                Button {
                    let shifted = cues.map {
                        StudioSubtitleCue(id: $0.id, startSeconds: max(0, $0.startSeconds + shiftOffsetSeconds), endSeconds: max(0.3, $0.endSeconds + shiftOffsetSeconds), lines: $0.lines)
                    }
                    onCopyText(StudioSolsticeAppleEngines.renderSubtitles(shifted, format: isVTT ? "vtt" : "srt"))
                } label: {
                    Label(isVTT ? "Copy WebVTT" : "Copy SRT", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .frame(height: 28)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())

                Spacer(minLength: 4)

                if let last = cues.last {
                    Text(StudioSolsticeAppleEngines.formatTimestamp(max(0, last.endSeconds + shiftOffsetSeconds), isVTT: isVTT).prefix(8))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url),
                      let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                    return [StudioSubtitleCue]()
                }
                return StudioSolsticeAppleEngines.parseSubtitles(from: text)
            }.value
            cues = loaded
            onAccentChanged?(Color(red: 0.96, green: 0.48, blue: 0.16), Color(red: 0.08, green: 0.72, blue: 0.78))
        }
    }
}

// MARK: - 2. Chameleon Interactive Excalidraw Whiteboard Stage (.excalidraw)

private enum StudioExcalidrawBoardMood: Int, CaseIterable {
    case paper = 0
    case blueprint = 1
    case obsidian = 2

    var label: String {
        switch self {
        case .paper: String(localized: "Paper")
        case .blueprint: String(localized: "Blueprint")
        case .obsidian: String(localized: "Obsidian")
        }
    }

    var symbol: String {
        switch self {
        case .paper: "sun.max.fill"
        case .blueprint: "grid"
        case .obsidian: "moon.stars.fill"
        }
    }

    var bgColors: [Color] {
        switch self {
        case .paper: [Color(red: 0.98, green: 0.99, blue: 1.0), Color(red: 0.93, green: 0.95, blue: 0.99)]
        case .blueprint: [Color(red: 0.07, green: 0.19, blue: 0.42), Color(red: 0.04, green: 0.12, blue: 0.28)]
        case .obsidian: [Color(red: 0.08, green: 0.09, blue: 0.13), Color(red: 0.04, green: 0.05, blue: 0.08)]
        }
    }

    var accents: (Color, Color) {
        switch self {
        case .paper: (Color(red: 0.40, green: 0.36, blue: 0.96), Color(red: 0.14, green: 0.72, blue: 0.92))
        case .blueprint: (Color(red: 0.20, green: 0.64, blue: 1.0), Color(red: 0.08, green: 0.84, blue: 0.82))
        case .obsidian: (Color(red: 0.68, green: 0.40, blue: 0.98), Color(red: 0.94, green: 0.34, blue: 0.62))
        }
    }
}

struct StudioInteractiveExcalidrawStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scene: StudioExcalidrawScene? = nil
    @State private var mood: StudioExcalidrawBoardMood = .paper
    @State private var zoomScale: CGFloat = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: mood.bgColors, startPoint: .topLeading, endPoint: .bottomTrailing)

                if let scene {
                    Canvas { context, size in
                        drawScene(scene, in: &context, size: size)
                    }
                    .scaleEffect(zoomScale)
                    .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: zoomScale)
                } else {
                    ProgressView()
                }

                // Floating Liquid Glass controls
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                mood = StudioExcalidrawBoardMood(rawValue: (mood.rawValue + 1) % StudioExcalidrawBoardMood.allCases.count) ?? .paper
                                let pair = mood.accents
                                onAccentChanged?(pair.0, pair.1)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: mood.symbol)
                                    .font(.caption2.weight(.semibold))
                                Text(mood.label)
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(mood == .paper ? Color.primary : Color.white)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                zoomScale = zoomScale < 1.25 ? 1.35 : 1.0
                            }
                        } label: {
                            Image(systemName: zoomScale > 1.05 ? "minus.magnifyingglass" : "plus.magnifyingglass")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(mood == .paper ? Color.primary : Color.white)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
                .padding(10)
            }
            .frame(height: isCompact ? 230 : 280)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(mood == .paper ? 0.55 : 0.18), lineWidth: 1)
            }

            HStack(spacing: 8) {
                if let count = scene?.elements.count {
                    Text("\(count) sketch elements")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    if let raw = try? String(contentsOf: url, encoding: .utf8) {
                        onCopyText(raw)
                    }
                } label: {
                    Label("Copy JSON", systemImage: "curlybraces")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
                .buttonStyle(TactileGlassButtonStyle())
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioExcalidrawScene? }
                return StudioSolsticeAppleEngines.parseExcalidraw(from: data)
            }.value
            scene = loaded
            let pair = mood.accents
            onAccentChanged?(pair.0, pair.1)
        }
    }

    private func drawScene(_ scene: StudioExcalidrawScene, in context: inout GraphicsContext, size: CGSize) {
        let xs = scene.elements.flatMap { [$0.x, $0.x + $0.width] }
        let ys = scene.elements.flatMap { [$0.y, $0.y + $0.height] }
        let minX = (xs.min() ?? 0) - 24
        let minY = (ys.min() ?? 0) - 24
        let spanW = max(160, (xs.max() ?? 400) - minX + 48)
        let spanH = max(120, (ys.max() ?? 260) - minY + 48)
        let scale = min((size.width - 24) / spanW, (size.height - 24) / spanH)
        let offsetX = (size.width - spanW * scale) * 0.5 - minX * scale
        let offsetY = (size.height - spanH * scale) * 0.5 - minY * scale

        let isDarkBoard = mood != .paper
        let defaultStroke: Color = isDarkBoard ? .white.opacity(0.92) : Color(red: 0.12, green: 0.16, blue: 0.24)

        for el in scene.elements {
            let rect = CGRect(
                x: offsetX + el.x * scale,
                y: offsetY + el.y * scale,
                width: max(4, el.width * scale),
                height: max(4, el.height * scale)
            )
            let fill = el.backgroundColor == "transparent"
                ? Color.clear
                : solsticeColor(fromHex: el.backgroundColor, fallback: accentColor).opacity(isDarkBoard ? 0.34 : 0.78)

            switch el.type {
            case "rectangle":
                let p = Path(roundedRect: rect, cornerRadius: max(4, 10 * scale))
                if el.backgroundColor != "transparent" { context.fill(p, with: .color(fill)) }
                context.stroke(p, with: .color(defaultStroke), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            case "ellipse":
                let p = Path(ellipseIn: rect)
                if el.backgroundColor != "transparent" { context.fill(p, with: .color(fill)) }
                context.stroke(p, with: .color(defaultStroke), style: StrokeStyle(lineWidth: 1.8))
            case "diamond":
                var p = Path()
                p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
                p.closeSubpath()
                if el.backgroundColor != "transparent" { context.fill(p, with: .color(fill)) }
                context.stroke(p, with: .color(defaultStroke), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
            case "arrow", "line":
                guard el.points.count >= 2 else { continue }
                var p = Path()
                let start = CGPoint(x: offsetX + (el.x + el.points[0].0) * scale, y: offsetY + (el.y + el.points[0].1) * scale)
                p.move(to: start)
                var last = start
                var prev = start
                for pt in el.points.dropFirst() {
                    prev = last
                    last = CGPoint(x: offsetX + (el.x + pt.0) * scale, y: offsetY + (el.y + pt.1) * scale)
                    p.addLine(to: last)
                }
                context.stroke(p, with: .color(defaultStroke.opacity(0.85)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                if el.type == "arrow" {
                    let angle = atan2(last.y - prev.y, last.x - prev.x)
                    let headLen: CGFloat = max(6, 10 * scale)
                    var head = Path()
                    head.move(to: last)
                    head.addLine(to: CGPoint(x: last.x - headLen * cos(angle - 0.45), y: last.y - headLen * sin(angle - 0.45)))
                    head.move(to: last)
                    head.addLine(to: CGPoint(x: last.x - headLen * cos(angle + 0.45), y: last.y - headLen * sin(angle + 0.45)))
                    context.stroke(head, with: .color(defaultStroke), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                }
            case "text":
                if let label = el.text, !label.isEmpty {
                    let resolved = context.resolve(
                        Text(label)
                            .font(.system(size: max(9, min(14, 15 * scale)), weight: .semibold, design: .rounded))
                            .foregroundStyle(defaultStroke)
                    )
                    context.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
                }
            default:
                break
            }
        }
    }
}

// MARK: - 3. Chameleon Interactive Config & OpenAPI 3.1 Explorer Stage (.yaml / .yml / .toml)

private struct StudioParsedOpenAPIEndpoint: Identifiable, Hashable {
    let id: String
    let method: String
    let path: String
    let summary: String
}

private struct StudioParsedConfigEntry: Identifiable, Hashable {
    let id: String
    let section: String?
    let key: String
    let value: String
    let isRedacted: Bool
}

struct StudioInteractiveConfigSpecStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var rawText: String = ""
    @State private var serverBaseURL: String = "https://api.example.com"
    @State private var endpoints: [StudioParsedOpenAPIEndpoint] = []
    @State private var configEntries: [StudioParsedConfigEntry] = []
    @State private var selectedMethod: String = "ALL"
    @State private var searchQuery: String = ""
    @State private var copiedID: String? = nil

    private var isOpenAPI: Bool { !endpoints.isEmpty }

    private func methodColor(_ method: String) -> Color {
        switch method.uppercased() {
        case "GET": return .blue
        case "POST": return .green
        case "PUT", "PATCH": return .orange
        case "DELETE": return .red
        default: return accentColor
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if isOpenAPI {
                openAPIView
            } else {
                configTreeView
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) { () -> (String, String, [StudioParsedOpenAPIEndpoint], [StudioParsedConfigEntry]) in
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    return ("", "https://api.example.com", [], [])
                }
                let lines = text.components(separatedBy: .newlines)
                var baseURL = "https://api.example.com"
                var eps: [StudioParsedOpenAPIEndpoint] = []
                let lower = text.lowercased()
                if lower.contains("openapi:") || lower.contains("swagger:") || lower.contains("\npaths:") {
                    var currentPath: String?
                    var currentMethod: String?
                    for rawLine in lines {
                        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                        if trimmed.hasPrefix("- url:") {
                            baseURL = trimmed.replacingOccurrences(of: "- url:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        if trimmed.hasPrefix("/") && trimmed.hasSuffix(":") {
                            currentPath = String(trimmed.dropLast())
                            currentMethod = nil
                        } else if let path = currentPath,
                                  ["get:", "post:", "put:", "delete:", "patch:"].contains(trimmed.lowercased()) {
                            let m = String(trimmed.dropLast()).uppercased()
                            currentMethod = m
                            eps.append(StudioParsedOpenAPIEndpoint(id: "\(m)_\(path)_\(eps.count)", method: m, path: path, summary: "\(m) \(path)"))
                        } else if let _ = currentMethod, trimmed.lowercased().hasPrefix("summary:"), !eps.isEmpty {
                            let sum = trimmed.dropFirst("summary:".count).trimmingCharacters(in: .whitespacesAndNewlines)
                            let last = eps.removeLast()
                            eps.append(StudioParsedOpenAPIEndpoint(id: last.id, method: last.method, path: last.path, summary: sum))
                        }
                    }
                }

                var entries: [StudioParsedConfigEntry] = []
                var section: String?
                for (idx, rawLine) in lines.enumerated() {
                    let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
                    if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                        section = String(trimmed.dropFirst().dropLast())
                        continue
                    }
                    let sep: Character = trimmed.contains("=") ? "=" : ":"
                    if let sepIdx = trimmed.firstIndex(of: sep) {
                        let k = String(trimmed[..<sepIdx]).trimmingCharacters(in: .whitespaces)
                        let v = String(trimmed[trimmed.index(after: sepIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                        if v.isEmpty && sep == ":" {
                            section = k
                        } else if !k.isEmpty {
                            entries.append(
                                StudioParsedConfigEntry(
                                    id: "\(idx)_\(k)",
                                    section: section,
                                    key: k,
                                    value: v,
                                    isRedacted: v.contains("REDACTED_BY_STUDIO")
                                )
                            )
                        }
                    }
                }
                return (text, baseURL, eps, entries)
            }.value

            rawText = loaded.0
            serverBaseURL = loaded.1
            endpoints = loaded.2
            configEntries = loaded.3
            if !loaded.2.isEmpty {
                onAccentChanged?(Color(red: 0.08, green: 0.64, blue: 0.94), Color(red: 0.16, green: 0.80, blue: 0.62))
            } else {
                onAccentChanged?(Color(red: 0.44, green: 0.40, blue: 0.96), Color(red: 0.18, green: 0.72, blue: 0.88))
            }
        }
    }

    private var openAPIView: some View {
        let methods = ["ALL", "GET", "POST", "PUT", "DELETE"]
        let visible = selectedMethod == "ALL" ? endpoints : endpoints.filter { $0.method == selectedMethod }

        return VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(methods, id: \.self) { m in
                            let isSelected = selectedMethod == m
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                    selectedMethod = m
                                }
                            } label: {
                                Text(m)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(isSelected ? Color.white : (m == "ALL" ? Color.primary : methodColor(m)))
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background {
                                        if isSelected {
                                            Capsule().fill(m == "ALL" ? accentColor : methodColor(m))
                                        }
                                    }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            }

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(visible) { ep in
                        let mColor = methodColor(ep.method)
                        HStack(spacing: 10) {
                            Text(ep.method)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(mColor, in: Capsule())

                            VStack(alignment: .leading, spacing: 1) {
                                Text(ep.path)
                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(ep.summary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)

                            Button {
                                let curl = "curl -X \(ep.method) \"\(serverBaseURL)\(ep.path)\" -H \"Accept: application/json\""
                                onCopyText(curl)
                                copiedID = ep.id
                                Task {
                                    try? await Task.sleep(for: .seconds(1.2))
                                    if copiedID == ep.id { copiedID = nil }
                                }
                            } label: {
                                Text(copiedID == ep.id ? "Copied" : "cURL")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedID == ep.id ? Color.green : mColor)
                                    .padding(.horizontal, 9)
                                    .frame(height: 24)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                        }
                    }
                }
            }
            .frame(maxHeight: isCompact ? 210 : 240)
        }
    }

    private var configTreeView: some View {
        let redactedCount = configEntries.filter(\.isRedacted).count
        let filtered = searchQuery.isEmpty
            ? configEntries
            : configEntries.filter {
                $0.key.localizedCaseInsensitiveContains(searchQuery)
                    || $0.value.localizedCaseInsensitiveContains(searchQuery)
                    || ($0.section?.localizedCaseInsensitiveContains(searchQuery) ?? false)
            }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("\(configEntries.count) keys", systemImage: "list.bullet.indent")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .glassEffect(.regular.tint(accentColor.opacity(0.16)), in: Capsule())

                if redactedCount > 0 {
                    Label("\(redactedCount) Redacted", systemImage: "lock.shield.fill")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.green)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassEffect(.regular.tint(Color.green.opacity(0.16)), in: Capsule())
                }
                Spacer(minLength: 4)
            }

            if configEntries.count >= 6 {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("Search keys or values…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background { LiquidGlassControlSurface(cornerRadius: 12) }
            }

            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(filtered.prefix(80)) { item in
                        Button {
                            onCopyText(item.value)
                            copiedID = item.id
                            Task {
                                try? await Task.sleep(for: .seconds(1.1))
                                if copiedID == item.id { copiedID = nil }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                if let sec = item.section {
                                    Text(sec)
                                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(accentColor.opacity(0.12), in: Capsule())
                                }
                                Text(item.key)
                                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(item.value)
                                    .font(.system(.caption2, design: .monospaced))
                                    .foregroundStyle(item.isRedacted ? Color.green : Color.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                            }
                        }
                        .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.008, pressedScale: 0.99))
                    }
                }
            }
            .frame(maxHeight: isCompact ? 200 : 230)
        }
    }
}

// MARK: - 4. Chameleon Interactive 3D Printer G-Code Toolpath Stage (.gcode)

struct StudioInteractiveGCodeStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @State private var summary: StudioGCodeSummary? = nil
    @State private var selectedLayerIndex: Double = 0
    @State private var showTravelMoves: Bool = false

    private var activeLayer: StudioGCodeLayer? {
        guard let layers = summary?.layers, !layers.isEmpty else { return nil }
        let idx = max(0, min(Int(selectedLayerIndex.rounded()), layers.count - 1))
        return layers[idx]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [Color(red: 0.05, green: 0.08, blue: 0.14), Color(red: 0.02, green: 0.04, blue: 0.08)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let summary, let layer = activeLayer {
                    Canvas { context, size in
                        let spanX = max(10, summary.maxX - summary.minX)
                        let spanY = max(10, summary.maxY - summary.minY)
                        let scale = min((size.width - 36) / spanX, (size.height - 36) / spanY)
                        let ox = (size.width - spanX * scale) * 0.5 - summary.minX * scale
                        let oy = (size.height - spanY * scale) * 0.5 + summary.maxY * scale

                        // Subtle build plate grid
                        var gridPath = Path()
                        let step: CGFloat = 24
                        for gx in stride(from: step, to: size.width, by: step) {
                            gridPath.move(to: CGPoint(x: gx, y: 0))
                            gridPath.addLine(to: CGPoint(x: gx, y: size.height))
                        }
                        for gy in stride(from: step, to: size.height, by: step) {
                            gridPath.move(to: CGPoint(x: 0, y: gy))
                            gridPath.addLine(to: CGPoint(x: size.width, y: gy))
                        }
                        context.stroke(gridPath, with: .color(Color.white.opacity(0.05)), lineWidth: 0.5)

                        var extrudePath = Path()
                        var travelPath = Path()
                        for seg in layer.segments {
                            let p1 = CGPoint(x: ox + seg.x1 * scale, y: oy - seg.y1 * scale)
                            let p2 = CGPoint(x: ox + seg.x2 * scale, y: oy - seg.y2 * scale)
                            if seg.isExtrusion {
                                extrudePath.move(to: p1)
                                extrudePath.addLine(to: p2)
                            } else if showTravelMoves {
                                travelPath.move(to: p1)
                                travelPath.addLine(to: p2)
                            }
                        }
                        if showTravelMoves {
                            context.stroke(travelPath, with: .color(Color.orange.opacity(0.35)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                        }
                        context.stroke(extrudePath, with: .color(Color.cyan.opacity(0.32)), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        context.stroke(extrudePath, with: .color(Color(red: 0.30, green: 0.92, blue: 1.0)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                    }
                } else {
                    ProgressView().tint(.cyan)
                }

                // Floating layer pill & travel toggle
                HStack {
                    if let layer = activeLayer, let total = summary?.layers.count {
                        Text(String(format: "Layer %d/%d · Z %.2fmm", layer.id, total, layer.zHeight))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .glassEffect(.regular.tint(Color.cyan.opacity(0.22)), in: Capsule())
                    }
                    Spacer()
                    Button {
                        showTravelMoves.toggle()
                    } label: {
                        Label("Travel", systemImage: showTravelMoves ? "eye.fill" : "eye.slash")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(showTravelMoves ? .orange : .white.opacity(0.85))
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle())
                }
                .padding(10)
            }
            .frame(height: isCompact ? 210 : 250)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.cyan.opacity(0.28), lineWidth: 1)
            }

            if let summary, summary.layers.count > 1 {
                Slider(value: $selectedLayerIndex, in: 0...Double(summary.layers.count - 1), step: 1)
                    .tint(.cyan)
            }

            if let summary {
                HStack(spacing: 8) {
                    Label(String(format: "%.2fm · %.1fg", summary.filamentMeters, summary.filamentGrams), systemImage: "cylinder.split.1x2")
                    if let nozzle = summary.nozzleTempC {
                        Label("\(nozzle)°C", systemImage: "flame.fill")
                    }
                    if let bed = summary.bedTempC {
                        Label("Bed \(bed)°C", systemImage: "square.grid.2x2")
                    }
                    Spacer(minLength: 4)
                    Text("~\(summary.estimatedMinutes) min")
                }
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioGCodeSummary? }
                return StudioSolsticeAppleEngines.parseGCode(from: text)
            }.value
            summary = parsed
            if let count = parsed?.layers.count, count > 0 {
                selectedLayerIndex = Double(count / 2)
            }
            onAccentChanged?(Color(red: 0.08, green: 0.78, blue: 0.94), Color(red: 0.16, green: 0.44, blue: 0.98))
        }
    }
}

// MARK: - 5. Chameleon Interactive W3C Design Tokens Playground (.tokens.json)

struct StudioInteractiveDesignTokensStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var system: StudioDesignTokenSystem? = nil
    @State private var activeTab: Int = 0 // 0: Palette, 1: Type & Space
    @State private var copiedTokenID: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Compact Liquid Glass segmented switcher + export pills
            HStack(spacing: 8) {
                GlassEffectContainer(spacing: 2) {
                    HStack(spacing: 2) {
                        ForEach([(0, "Palette"), (1, "Type & Space")], id: \.0) { idx, title in
                            let selected = activeTab == idx
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
                                    activeTab = idx
                                }
                            } label: {
                                Text(title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(selected ? Color.white : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .background {
                                        if selected { Capsule().fill(accentColor) }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .glassEffect(.regular.interactive(), in: Capsule())
                }

                Spacer(minLength: 4)

                if let system {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            Button {
                                onCopyText(StudioSolsticeAppleEngines.exportDesignTokensToSwiftUI(system))
                            } label: {
                                Text("SwiftUI")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                onCopyText(StudioSolsticeAppleEngines.exportDesignTokensToCSS(system))
                            } label: {
                                Text("CSS")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            }

            if let system {
                if activeTab == 0 {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: isCompact ? 132 : 156), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(system.colors) { token in
                            let swatch = solsticeColor(fromHex: token.hex, fallback: accentColor)
                            let ratioWhite = solsticeContrastRatio(hex1: token.hex, hex2: "#FFFFFF")
                            let ratioDark = solsticeContrastRatio(hex1: token.hex, hex2: "#0F172A")
                            let bestRatio = max(ratioWhite, ratioDark)
                            let wcag = bestRatio >= 7.0 ? "AAA" : (bestRatio >= 4.5 ? "AA" : "UI")
                            let onColor: Color = ratioWhite >= ratioDark ? .white : Color(red: 0.06, green: 0.09, blue: 0.16)

                            Button {
                                onCopyText(token.hex)
                                copiedTokenID = token.id
                                Task {
                                    try? await Task.sleep(for: .seconds(1.1))
                                    if copiedTokenID == token.id { copiedTokenID = nil }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack(alignment: .topTrailing) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(swatch)
                                            .frame(height: 54)
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.8)
                                            }

                                        Text(wcag)
                                            .font(.system(size: 9, weight: .bold, design: .rounded))
                                            .foregroundStyle(onColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(onColor.opacity(0.16), in: Capsule())
                                            .padding(6)
                                    }

                                    HStack {
                                        Text(token.name.capitalized)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        Text(copiedTokenID == token.id ? "Copied" : token.hex)
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundStyle(copiedTokenID == token.id ? Color.green : Color.secondary)
                                    }
                                }
                                .padding(8)
                                .background {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035))
                                }
                            }
                            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.025, pressedScale: 0.96))
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(system.typography) { t in
                            HStack(alignment: .firstTextBaseline) {
                                Text("Aa \(t.name.capitalized)")
                                    .font(.system(size: min(24, max(12, CGFloat(t.sizePt) * 0.78)), weight: t.weight == "bold" ? .bold : (t.weight == "semibold" ? .semibold : .regular)))
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(Int(t.sizePt))pt · \(t.weight)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if !system.spacing.isEmpty {
                            LiquidGlassHairlineDivider()
                            HStack(spacing: 10) {
                                ForEach(system.spacing) { sp in
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(accentColor.opacity(0.65))
                                            .frame(width: max(8, min(42, CGFloat(sp.valuePt))), height: 10)
                                        Text("\(sp.name) \(Int(sp.valuePt))")
                                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 14) }
                }
            }
        }
        .task(id: url) {
            let loaded = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioDesignTokenSystem? }
                return StudioSolsticeAppleEngines.parseDesignTokens(from: data)
            }.value
            system = loaded
            if let first = loaded?.colors.first {
                let primary = solsticeColor(fromHex: first.hex, fallback: accentColor)
                let secondary = loaded?.colors.dropFirst().first.map { solsticeColor(fromHex: $0.hex, fallback: .teal) } ?? .teal
                onAccentChanged?(primary, secondary)
            }
        }
    }
}


// MARK: - 6. Refractive Liquid Glass Progress Rail (In-Progress Execution View)

/// Bespoke tactile Liquid Glass progress rail featuring a frosted recessed channel,
/// chromatic fluid fill, leading-edge optical bloom, and a gentle specular caustic glint.
struct StudioLiquidProgressRail: View {
    let progress: Double
    let primaryTint: Color
    let secondaryTint: Color
    var isCompleted: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glintPhase: CGFloat = -0.3

    private var clampedProgress: Double {
        guard progress.isFinite else { return 0 }
        return min(max(progress, 0.03), 1.0)
    }

    var body: some View {
        GeometryReader { proxy in
            let w = max(1, proxy.size.width)
            let h = max(4, proxy.size.height)
            let fillWidth = max(h, w * clampedProgress)

            ZStack(alignment: .leading) {
                // Recessed Liquid Glass channel
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.14 : 0.55),
                                        Color.primary.opacity(0.05)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.65
                            )
                    }

                // Flowing refractive fluid bar
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [primaryTint, secondaryTint],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay {
                        // Top specular glass highlight inside the liquid bar
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.45), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                            .padding(.horizontal, 2)
                            .padding(.top, 0.5)
                    }
                    .overlay {
                        if !isCompleted && !reduceMotion {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: Color.white.opacity(0.55), location: 0.5),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: UnitPoint(x: glintPhase - 0.25, y: 0.5),
                                endPoint: UnitPoint(x: glintPhase + 0.25, y: 0.5)
                            )
                            .blendMode(.plusLighter)
                            .clipShape(Capsule(style: .continuous))
                        }
                    }
                    .frame(width: fillWidth, height: h)
                    .overlay(alignment: .trailing) {
                        if !isCompleted && clampedProgress > 0.05 && clampedProgress < 0.99 {
                            Circle()
                                .fill(Color.white.opacity(colorScheme == .dark ? 0.90 : 0.96))
                                .frame(width: max(4, h - 2), height: max(4, h - 2))
                                .shadow(color: secondaryTint.opacity(0.85), radius: 5)
                                .padding(.trailing, 1)
                        }
                    }
                    .shadow(
                        color: primaryTint.opacity(colorScheme == .dark ? 0.55 : 0.35),
                        radius: 6,
                        x: 0,
                        y: 1
                    )
                    .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: clampedProgress)
            }
        }
        .onAppear {
            guard !reduceMotion && !isCompleted else { return }
            withAnimation(.easeInOut(duration: 1.65).repeatForever(autoreverses: false)) {
                glintPhase = 1.3
            }
        }
    }
}
