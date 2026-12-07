import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Shared Lumina Color Helper

private func luminaColor(fromHex hex: String, fallback: Color = .accentColor) -> Color {
    let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((val >> 16) & 0xFF) / 255.0
    let g = Double((val >> 8) & 0xFF) / 255.0
    let b = Double(val & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

// MARK: - 0. Minimal Optical Execution Phase Ribbon (In-Progress Liquid Glass View)

/// Whisper-minimal 4-stage Liquid Glass phase beacon that morphs smoothly as Apple Intelligence
/// progresses from Understand -> Plan -> Craft -> Polish during single-step or live runs.
struct StudioExecutionPhaseRibbon: View {
    let phase: StudioExecutionPhase
    let primaryTint: Color
    let secondaryTint: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var phaseBeaconNamespace

    private var activeIndex: Int {
        switch phase {
        case .understanding: 0
        case .planning, .inspecting: 1
        case .executing: 2
        case .synthesizing, .completed: 3
        }
    }

    private let stageTitles: [String] = [
        String(localized: "Understand"),
        String(localized: "Plan"),
        String(localized: "Craft"),
        String(localized: "Polish")
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<stageTitles.count, id: \.self) { idx in
                let isCurrent = idx == activeIndex && phase != .completed
                let isDone = idx < activeIndex || phase == .completed

                HStack(spacing: 4) {
                    Circle()
                        .fill(
                            isDone
                                ? Color.green
                                : (isCurrent ? primaryTint : Color.secondary.opacity(0.32))
                        )
                        .frame(width: isCurrent ? 6 : 5, height: isCurrent ? 6 : 5)
                        .shadow(color: isCurrent ? primaryTint.opacity(0.65) : .clear, radius: 4)

                    if isCurrent || (phase == .completed && idx == stageTitles.count - 1) {
                        Text(phase == .completed ? String(localized: "Done") : stageTitles[idx])
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(phase == .completed ? Color.green : primaryTint)
                            .transition(.opacity.combined(with: .scale(scale: 0.90)))
                    }
                }
                .padding(.horizontal, (isCurrent || (phase == .completed && idx == stageTitles.count - 1)) ? 8 : 5)
                .frame(height: 20)
                .background {
                    if isCurrent {
                        Capsule(style: .continuous)
                            .fill(primaryTint.opacity(colorScheme == .dark ? 0.20 : 0.12))
                            .matchedGeometryEffect(id: "studioPhaseBeaconFill", in: phaseBeaconNamespace)
                    } else if isDone {
                        Capsule(style: .continuous)
                            .fill(Color.green.opacity(colorScheme == .dark ? 0.14 : 0.09))
                    } else {
                        Capsule(style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
                    }
                }
                .overlay {
                    if isCurrent {
                        Capsule(style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [primaryTint.opacity(0.55), secondaryTint.opacity(0.35)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                ),
                                lineWidth: 0.85
                            )
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: activeIndex)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: phase)
    }
}

// MARK: - 1. Chameleon Interactive Spatial Mesh Gradient Stage (.mesh.json)

struct StudioInteractiveMeshGradientStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioMeshGradientDocument?
    @State private var isAnimating = true
    @State private var showCode = false
    @State private var prefersCSS = false
    @State private var dragCenter: SIMD2<Float> = [0.5, 0.5]
    @State private var copiedTag: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                if showCode {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            GlassEffectContainer(spacing: 2) {
                                HStack(spacing: 2) {
                                    ForEach([(false, "SwiftUI"), (true, "CSS")], id: \.0) { cssFlag, label in
                                        let selected = prefersCSS == cssFlag
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                                prefersCSS = cssFlag
                                            }
                                        } label: {
                                            Text(label)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(selected ? .white : .secondary)
                                                .padding(.horizontal, 10)
                                                .frame(height: 24)
                                                .background { if selected { Capsule().fill(accentColor) } }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(2)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }

                            Spacer(minLength: 4)

                            Button {
                                let snippet = prefersCSS ? doc.cssSnippet : doc.swiftUISnippet
                                onCopyText(snippet)
                                flashCopied("code")
                            } label: {
                                Text(copiedTag == "code" ? "Copied" : "Copy")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedTag == "code" ? Color.green : Color.primary)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                    showCode = false
                                }
                            } label: {
                                Image(systemName: "sparkles")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 26, height: 26)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Live Mesh Preview")
                        }

                        StudioLiquidCodePreviewView(
                            code: prefersCSS ? doc.cssSnippet : doc.swiftUISnippet,
                            fileExtension: prefersCSS ? "css" : "swift",
                            accentColor: accentColor,
                            maxHeight: isCompact ? 180 : 210
                        )
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }
                } else {
                    GeometryReader { geo in
                        ZStack(alignment: .topTrailing) {
                            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimating || reduceMotion)) { timeline in
                                let t = Float(timeline.date.timeIntervalSinceReferenceDate * doc.animationSpeed)
                                let dx = sin(t * 0.9) * 0.14
                                let dy = cos(t * 0.7) * 0.14
                                let colors = doc.hexColors.map { luminaColor(fromHex: $0, fallback: accentColor) }
                                MeshGradient(
                                    width: 3,
                                    height: 3,
                                    points: [
                                        [0.0, 0.0], [0.5 + dx * 0.4, 0.0], [1.0, 0.0],
                                        [0.0, 0.5 - dy * 0.4],
                                        [min(max(dragCenter.x + dx * 0.32, 0.14), 0.86), min(max(dragCenter.y + dy * 0.32, 0.14), 0.86)],
                                        [1.0, 0.5 + dy * 0.4],
                                        [0.0, 1.0], [0.5 - dx * 0.4, 1.0], [1.0, 1.0]
                                    ],
                                    colors: colors
                                )
                            }
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let w = max(1, geo.size.width)
                                        let h = max(1, geo.size.height)
                                        dragCenter = [
                                            Float(min(max(value.location.x / w, 0.12), 0.88)),
                                            Float(min(max(value.location.y / h, 0.12), 0.88))
                                        ]
                                    }
                                    .onEnded { _ in
                                        withAnimation(.spring(response: 0.45, dampingFraction: 0.70)) {
                                            dragCenter = [0.5, 0.5]
                                        }
                                    }
                            )

                            HStack(spacing: 6) {
                                Text(doc.mood)
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .glassEffect(.regular, in: Capsule())

                                Spacer(minLength: 4)

                                GlassEffectContainer(spacing: 6) {
                                    HStack(spacing: 6) {
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                                isAnimating.toggle()
                                            }
                                        } label: {
                                            Image(systemName: isAnimating ? "pause.fill" : "play.fill")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                                .contentTransition(.symbolEffect(.replace))
                                                .frame(width: 26, height: 26)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help(isAnimating ? "Pause liquid flow" : "Play liquid flow")

                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                                showCode = true
                                            }
                                        } label: {
                                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                                .frame(width: 26, height: 26)
                                                .glassEffect(.regular.interactive(), in: Circle())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .help("View SwiftUI / CSS code")

                                        Button {
                                            onCopyText(doc.swiftUISnippet)
                                            flashCopied("swiftui")
                                        } label: {
                                            Text(copiedTag == "swiftui" ? "Copied" : "SwiftUI")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(copiedTag == "swiftui" ? Color.green : Color.white)
                                                .padding(.horizontal, 9)
                                                .frame(height: 26)
                                                .glassEffect(.regular.interactive(), in: Capsule())
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                    }
                                }
                            }
                            .padding(10)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: isCompact ? 196 : 232)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.26), lineWidth: 1)
                    }

                    // Minimal 9-point tactile HEX swatch strip
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(doc.hexColors.enumerated()), id: \.offset) { idx, hex in
                                let isCopied = copiedTag == "hex-\(idx)"
                                Button {
                                    onCopyText(hex)
                                    flashCopied("hex-\(idx)")
                                } label: {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(luminaColor(fromHex: hex, fallback: accentColor))
                                            .frame(width: 10, height: 10)
                                            .overlay {
                                                Circle().strokeBorder(.white.opacity(0.65), lineWidth: 0.7)
                                            }
                                        Text(isCopied ? "Copied" : hex)
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(isCopied ? Color.green : Color.primary)
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 24)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: isAnimating)
        .sensoryFeedback(.selection, trigger: showCode)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioMeshGradientDocument? }
                return StudioLuminaAppleEngines.parseMeshGradient(from: data)
            }.value
            doc = parsed
            if let hexes = parsed?.hexColors, hexes.count >= 3 {
                onAccentChanged?(luminaColor(fromHex: hexes[0], fallback: accentColor), luminaColor(fromHex: hexes[2], fallback: .pink))
            }
        }
    }

    private func flashCopied(_ tag: String) {
        copiedTag = tag
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedTag == tag { copiedTag = nil }
        }
    }
}

// MARK: - 2. Chameleon Interactive HTTP / REST Playground Stage (.http / .rest)

struct StudioInteractiveHTTPRequestStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var collection: StudioHTTPCollectionDocument?
    @State private var selectedRequestID: Int = 0
    @State private var copiedKind: String?

    private var activeRequest: StudioHTTPRequestItem? {
        guard let list = collection?.requests, !list.isEmpty else { return nil }
        return list.first(where: { $0.id == selectedRequestID }) ?? list.first
    }

    private func methodColor(_ method: String) -> Color {
        switch method.uppercased() {
        case "GET": Color(red: 0.08, green: 0.72, blue: 0.52)
        case "POST": Color(red: 0.18, green: 0.54, blue: 0.98)
        case "PUT", "PATCH": Color(red: 0.95, green: 0.58, blue: 0.14)
        case "DELETE": Color(red: 0.92, green: 0.28, blue: 0.34)
        default: accentColor
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let list = collection?.requests, !list.isEmpty {
                // Morphing Liquid Glass endpoint pill selector
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(list) { req in
                                let isSelected = activeRequest?.id == req.id
                                let mColor = methodColor(req.method)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                        selectedRequestID = req.id
                                    }
                                    onAccentChanged?(mColor, .cyan)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(req.method)
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(isSelected ? .white : mColor)
                                        Text(req.title)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(isSelected ? .white : .primary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background {
                                        if isSelected { Capsule().fill(mColor) }
                                    }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }

                if let req = activeRequest {
                    let mColor = methodColor(req.method)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(req.method)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(mColor, in: Capsule())

                            Text(req.url)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }

                        if !req.headers.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(req.headers.prefix(4)) { header in
                                    HStack(spacing: 6) {
                                        Text(header.name)
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(mColor)
                                        Text(header.value)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        if let body = req.body, !body.isEmpty {
                            StudioLiquidCodePreviewView(
                                code: body,
                                fileExtension: "json",
                                accentColor: mColor,
                                maxHeight: isCompact ? 110 : 136
                            )
                        }

                        HStack(spacing: 6) {
                            Text("\(req.headers.count) headers")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 4)

                            Button {
                                let cmd = StudioLuminaAppleEngines.generateCURL(for: req, variables: collection?.variables ?? [:])
                                onCopyText(cmd)
                                flashCopy("curl")
                            } label: {
                                Label(copiedKind == "curl" ? "Copied" : "cURL", systemImage: copiedKind == "curl" ? "checkmark" : "terminal")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedKind == "curl" ? Color.green : mColor)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())

                            Button {
                                let swift = StudioLuminaAppleEngines.generateSwiftURLSession(for: req, variables: collection?.variables ?? [:])
                                onCopyText(swift)
                                flashCopy("swift")
                            } label: {
                                Label(copiedKind == "swift" ? "Copied" : "Swift", systemImage: copiedKind == "swift" ? "checkmark" : "swift")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedKind == "swift" ? Color.green : Color.primary)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }
                }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedRequestID)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioHTTPCollectionDocument? }
                return StudioLuminaAppleEngines.parseHTTPCollection(from: raw)
            }.value
            collection = parsed
            selectedRequestID = parsed?.requests.first?.id ?? 0
            if let first = parsed?.requests.first {
                onAccentChanged?(methodColor(first.method), .cyan)
            }
        }
    }

    private func flashCopy(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}

// MARK: - 3. Chameleon Interactive Live Regex Lab Stage (.regex.json)

struct StudioInteractiveRegexLabStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioRegexLabDocument?
    @State private var liveTestText: String = ""
    @State private var caseInsensitive = false
    @State private var multiline = true
    @State private var copiedKind: String?

    private var activeFlags: String {
        var f = "g"
        if caseInsensitive { f.append("i") }
        if multiline { f.append("m") }
        return f
    }

    private var liveMatches: [StudioRegexMatchRange] {
        guard let pattern = doc?.pattern, !pattern.isEmpty else { return [] }
        return StudioLuminaAppleEngines.evaluateRegexMatches(pattern: pattern, flags: activeFlags, in: liveTestText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                let matches = liveMatches
                VStack(alignment: .leading, spacing: 10) {
                    // Pattern capsule + flag toggles
                    HStack(spacing: 8) {
                        Text("/\(doc.pattern)/\(activeFlags)")
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(accentColor)
                            .lineLimit(2)
                            .textSelection(.enabled)

                        Spacer(minLength: 4)

                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                        caseInsensitive.toggle()
                                    }
                                } label: {
                                    Text("i")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(caseInsensitive ? .white : .secondary)
                                        .frame(width: 24, height: 24)
                                        .background { if caseInsensitive { Circle().fill(accentColor) } }
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help("Case-insensitive flag")

                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                        multiline.toggle()
                                    }
                                } label: {
                                    Text("m")
                                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(multiline ? .white : .secondary)
                                        .frame(width: 24, height: 24)
                                        .background { if multiline { Circle().fill(accentColor) } }
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help("Multiline anchors flag")
                            }
                        }
                    }

                    // Live editable test input
                    TextField("Type or paste text to test matches live…", text: $liveTestText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(.footnote, design: .monospaced))
                        .lineLimit(2...5)
                        .padding(10)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    // Live match highlight capsules
                    if !matches.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(matches.prefix(12)) { match in
                                    Text(match.matchedText)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12), in: Capsule())
                                }
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(matches.isEmpty ? Color.orange : Color.green)
                                .frame(width: 6, height: 6)
                            Text(matches.count == 1 ? String(localized: "1 live match") : String(localized: "\(matches.count) live matches"))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(doc.pattern)
                            flashCopy("pattern")
                        } label: {
                            Text(copiedKind == "pattern" ? "Copied" : "Pattern")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedKind == "pattern" ? Color.green : Color.primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            onCopyText(doc.swiftSnippet)
                            flashCopy("swift")
                        } label: {
                            Label(copiedKind == "swift" ? "Copied" : "Swift", systemImage: copiedKind == "swift" ? "checkmark" : "swift")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedKind == "swift" ? Color.green : accentColor)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil as StudioRegexLabDocument? }
                return StudioLuminaAppleEngines.parseRegexLab(from: data)
            }.value
            doc = parsed
            if let parsed {
                liveTestText = parsed.sampleText
                caseInsensitive = parsed.flags.contains("i")
                multiline = parsed.flags.contains("m")
            }
            onAccentChanged?(Color(red: 0.56, green: 0.34, blue: 0.98), .cyan)
        }
    }

    private func flashCopy(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}

// MARK: - 4. Chameleon Interactive Cron Schedule Stage (.cron.json)

struct StudioInteractiveCronScheduleStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioCronScheduleDocument?
    @State private var selectedFieldID: Int = 0
    @State private var nextRuns: [Date] = []
    @State private var copiedKind: String?

    private static let runFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEE, MMM d · HH:mm"
        return df
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let doc {
                VStack(alignment: .leading, spacing: 10) {
                    Text(doc.humanSummary)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)

                    // Interactive 5-field Cron pill strip
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(doc.fields) { field in
                                let isSelected = selectedFieldID == field.id
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.78)) {
                                        selectedFieldID = field.id
                                    }
                                } label: {
                                    VStack(spacing: 2) {
                                        Text(field.expression)
                                            .font(.system(.subheadline, design: .monospaced).weight(.bold))
                                            .foregroundStyle(isSelected ? .white : accentColor)
                                        Text(field.label)
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(isSelected ? .white.opacity(0.85) : .secondary)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background {
                                        if isSelected {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accentColor)
                                        }
                                    }
                                    .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.95))
                            }
                        }
                    }

                    if let activeField = doc.fields.first(where: { $0.id == selectedFieldID }) {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.badge.checkmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(accentColor)
                            Text("\(activeField.label): \(activeField.explanation)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Next 4 upcoming scheduled runs computed locally via Foundation.Calendar
                    if !nextRuns.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(nextRuns.prefix(4).enumerated()), id: \.offset) { idx, date in
                                HStack(spacing: 8) {
                                    Text("#\(idx + 1)")
                                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(idx == 0 ? accentColor : .secondary)
                                        .frame(width: 20, alignment: .leading)
                                    Text(Self.runFormatter.string(from: date))
                                        .font(.system(.caption, design: .monospaced).monospacedDigit())
                                        .foregroundStyle(idx == 0 ? .primary : .secondary)
                                    Spacer()
                                    if idx == 0 {
                                        Text(date, style: .relative)
                                            .font(.caption2.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(accentColor)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Color.primary.opacity(colorScheme == .dark ? (idx == 0 ? 0.08 : 0.04) : (idx == 0 ? 0.05 : 0.025)),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text(doc.timezoneID)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        Button {
                            onCopyText(doc.expression)
                            flashCopy("cron")
                        } label: {
                            Text(copiedKind == "cron" ? "Copied" : "Cron")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedKind == "cron" ? Color.green : accentColor)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            onCopyText(doc.githubActionsSnippet)
                            flashCopy("gh")
                        } label: {
                            Text(copiedKind == "gh" ? "Copied" : "Actions YAML")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedKind == "gh" ? Color.green : Color.primary)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
                .padding(12)
                .background { LiquidGlassControlSurface(cornerRadius: 16) }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedFieldID)
        #endif
        .task(id: url) {
            let loaded: (StudioCronScheduleDocument?, [Date]) = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url),
                      let parsed = StudioLuminaAppleEngines.parseCronSchedule(from: data) else {
                    return (nil, [])
                }
                let runs = StudioLuminaAppleEngines.computeNextRunDates(expression: parsed.expression, count: 6)
                return (parsed, runs)
            }.value
            doc = loaded.0
            nextRuns = loaded.1
            onAccentChanged?(Color(red: 0.14, green: 0.68, blue: 0.88), .indigo)
        }
    }

    private func flashCopy(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}

// MARK: - 5. Chameleon Interactive Protocol Buffers & gRPC Stage (.proto)

struct StudioInteractiveProtobufStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var doc: StudioProtobufDocument?
    @State private var selectedBlockID: String?
    @State private var copiedKind: String?

    private var activeBlock: StudioProtoBlock? {
        guard let blocks = doc?.blocks, !blocks.isEmpty else { return nil }
        if let id = selectedBlockID, let found = blocks.first(where: { $0.id == id }) { return found }
        return blocks.first
    }

    private func blockColor(_ kind: String) -> Color {
        switch kind {
        case "service": Color(red: 0.10, green: 0.72, blue: 0.56)
        case "enum": Color(red: 0.62, green: 0.36, blue: 0.96)
        default: accentColor
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let blocks = doc?.blocks, !blocks.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(blocks) { block in
                                let isSelected = activeBlock?.id == block.id
                                let bColor = blockColor(block.kind)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                        selectedBlockID = block.id
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(block.kind.uppercased())
                                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                            .opacity(isSelected ? 0.88 : 0.65)
                                        Text(block.name)
                                            .font(.caption2.weight(.semibold))
                                    }
                                    .foregroundStyle(isSelected ? .white : bColor)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background { if isSelected { Capsule().fill(bColor) } }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }
                }

                if let active = activeBlock {
                    let bColor = blockColor(active.kind)
                    VStack(alignment: .leading, spacing: 6) {
                        ScrollView {
                            VStack(spacing: 5) {
                                if active.kind == "message" {
                                    ForEach(active.fields) { field in
                                        HStack(spacing: 6) {
                                            Text("#\(field.tag)")
                                                .font(.system(size: 10, weight: .bold, design: .monospaced).monospacedDigit())
                                                .foregroundStyle(bColor)
                                                .frame(width: 24, alignment: .leading)
                                            Text(field.name)
                                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer(minLength: 4)
                                            if !field.label.isEmpty {
                                                Text(field.label)
                                                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(.secondary)
                                            }
                                            Text(field.typeName)
                                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(bColor)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2.5)
                                                .background(bColor.opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                } else if active.kind == "enum" {
                                    ForEach(active.enumValues) { item in
                                        HStack {
                                            Text(item.name)
                                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Text("= \(item.number)")
                                                .font(.system(size: 10.5, weight: .bold, design: .monospaced).monospacedDigit())
                                                .foregroundStyle(bColor)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                } else {
                                    ForEach(active.rpcs) { rpc in
                                        HStack(spacing: 6) {
                                            Text(rpc.name)
                                                .font(.system(.caption, design: .monospaced).weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer(minLength: 4)
                                            if rpc.clientStreaming || rpc.serverStreaming {
                                                Text("STREAM")
                                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                                    .foregroundStyle(.white)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(bColor, in: Capsule())
                                            }
                                            Text("\(rpc.requestType) → \(rpc.responseType)")
                                                .font(.system(size: 10, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: isCompact ? 176 : 208)

                        HStack(spacing: 6) {
                            Text(doc?.packageName ?? (doc?.syntax ?? "proto3"))
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 4)

                            Button {
                                let swift = StudioLuminaAppleEngines.generateSwiftProtobufSnippet(for: active)
                                onCopyText(swift)
                                flashCopy("swift")
                            } label: {
                                Label(copiedKind == "swift" ? "Copied" : "Swift", systemImage: copiedKind == "swift" ? "checkmark" : "swift")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copiedKind == "swift" ? Color.green : bColor)
                                    .padding(.horizontal, 10)
                                    .frame(height: 26)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                    .padding(12)
                    .background { LiquidGlassControlSurface(cornerRadius: 16) }
                }
            } else {
                ProgressView()
            }
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: selectedBlockID)
        #endif
        .task(id: url) {
            let parsed = await Task.detached(priority: .userInitiated) {
                guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil as StudioProtobufDocument? }
                return StudioLuminaAppleEngines.parseProtobufSchema(from: raw)
            }.value
            doc = parsed
            selectedBlockID = parsed?.blocks.first?.id
            onAccentChanged?(Color(red: 0.14, green: 0.56, blue: 0.98), .teal)
        }
    }

    private func flashCopy(_ kind: String) {
        copiedKind = kind
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            if copiedKind == kind { copiedKind = nil }
        }
    }
}
