import AVFoundation
import CoreGraphics
import ImageIO
import MapKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Private Helpers

private func polarisColor(hex: String, fallback: Color = .blue) -> Color {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return fallback }
    let r = Double((value >> 16) & 0xFF) / 255.0
    let g = Double((value >> 8) & 0xFF) / 255.0
    let b = Double(value & 0xFF) / 255.0
    return Color(red: r, green: g, blue: b)
}

private func polarisRGB(hex: String) -> (Double, Double, Double) {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return (1.0, 0.94, 0.84) }
    return (
        Double((value >> 16) & 0xFF) / 255.0,
        Double((value >> 8) & 0xFF) / 255.0,
        Double(value & 0xFF) / 255.0
    )
}

private func polarisCGImage(fromBase64 base64: String?) -> CGImage? {
    guard let base64, let data = Data(base64Encoded: base64),
          let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(src, 0, nil)
}

private func polarisSwiftUIImage(from cgImage: CGImage) -> Image {
    #if os(macOS)
    Image(nsImage: NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
    #else
    Image(uiImage: UIImage(cgImage: cgImage))
    #endif
}

private func polarisTimecode(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    return String(format: "%02d:%02d", Int(clamped) / 60, Int(clamped) % 60)
}

// MARK: - 0. Studio Polaris Liquid Glass Progress Rail (Ultra-Simple, Squishy & Refractive)

/// Tactile Liquid Glass progress rail for the Studio Execution Card.
/// Features a luminous refractive droplet leading edge, interactive frosted milestone beads
/// with magnetic scrub-peek, spring compression on touch, and a restrained engine + reasoning whisper.
struct StudioPolarisLiquidProgressRail: View {
    let progress: Double
    let phase: StudioExecutionPhase
    let statusMessage: String?
    let milestones: [String]
    let reasoningWhisper: String?
    let primaryTint: Color
    let secondaryTint: Color
    let isCompleted: Bool
    let onTapRail: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrubFraction: Double? = nil
    @State private var isDragging = false
    @State private var isPressed = false
    @State private var snappedMilestoneIndex: Int? = nil
    @State private var hapticTick: Int = 0

    private var clampedProgress: Double {
        let p = progress.isFinite ? progress : 0
        return isCompleted ? 1.0 : min(max(p, 0.04), 1.0)
    }

    private var resolvedMilestones: [String] {
        if milestones.count >= 2 {
            return Array(milestones.prefix(6))
        }
        return [
            String(localized: "Understand"),
            String(localized: "Plan"),
            String(localized: "Inspect"),
            String(localized: "Execute"),
            String(localized: "Polish")
        ]
    }

    private var activeEngineBadge: (label: String, symbol: String) {
        if isCompleted {
            return (String(localized: "Ready"), "checkmark.seal.fill")
        }
        let msg = (statusMessage ?? "").lowercased()
        if msg.contains("table") || msg.contains("표") {
            return ("Vision Table Forge", "tablecells.fill")
        }
        if msg.contains("diariz") || msg.contains("화자") || msg.contains("speech") {
            return ("Speech + vDSP", "person.wave.2.fill")
        }
        if msg.contains("relight") || msg.contains("bokeh") || msg.contains("조명") || msg.contains("리라이트") {
            return ("Vision + CoreImage", "sun.max.trianglebadge.exclamationmark.fill")
        }
        if msg.contains("exif") || msg.contains("포렌식") || msg.contains("forensic") {
            return ("ImageIO Forensics", "camera.metering.matrix")
        }
        if msg.contains("spatial") || msg.contains("hrtf") || msg.contains("공간 음향") {
            return ("AVAudio 3D HRTF", "dot.radiowaves.left.and.right")
        }
        if msg.contains("javascript") || msg.contains("code forge") || msg.contains("샌드박스") {
            return ("JavaScriptCore", "chevron.left.forwardslash.chevron.right")
        }
        if msg.contains("shazam") || msg.contains("fingerprint") {
            return ("ShazamKit", "shazam.logo.fill")
        }
        if msg.contains("tabular") || msg.contains("datascope") {
            return ("TabularData", "chart.xyaxis.line")
        }
        switch phase {
        case .understanding, .planning:
            return ("Apple Intelligence", "apple.intelligence")
        case .inspecting:
            return ("On-Device Vision", "eye.fill")
        case .executing:
            return ("Native Engine", "cpu.fill")
        case .synthesizing:
            return ("Foundation Models", "sparkles")
        case .completed:
            return (String(localized: "Ready"), "checkmark.seal.fill")
        }
    }

    var body: some View {
        let items = resolvedMilestones
        let activeColor = isCompleted ? Color.green : primaryTint
        let displayFraction = scrubFraction ?? clampedProgress

        VStack(alignment: .leading, spacing: 8) {
            // Tactile Liquid Glass Rail
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fillWidth = max(14, width * CGFloat(clampedProgress))
                let isDark = colorScheme == .dark

                ZStack(alignment: .leading) {
                    // Recessed frosted glass channel
                    Capsule()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055))
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isDark ? 0.18 : 0.65),
                                            Color.white.opacity(0.04)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.75
                                )
                        }

                    // Luminous liquid fill with specular caustic highlight
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [activeColor, isCompleted ? Color.mint : secondaryTint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillWidth)
                        .overlay(alignment: .top) {
                            Capsule()
                                .fill(Color.white.opacity(isDark ? 0.34 : 0.52))
                                .frame(height: 2.5)
                                .padding(.horizontal, 4)
                                .padding(.top, 1.5)
                        }
                        .shadow(color: activeColor.opacity(isDark ? 0.45 : 0.28), radius: 6, y: 1)

                    // Milestone glass beads
                    if items.count >= 2 {
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, _ in
                            let frac = Double(idx) / Double(max(1, items.count - 1))
                            let xPos = CGFloat(frac) * (width - 12) + 6
                            let reached = clampedProgress >= frac - 0.01
                            let isSnapped = snappedMilestoneIndex == idx

                            Circle()
                                .fill(reached ? Color.white : (isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.18)))
                                .frame(width: isSnapped ? 8.5 : 5, height: isSnapped ? 8.5 : 5)
                                .shadow(color: reached ? activeColor.opacity(0.55) : .clear, radius: 3)
                                .position(x: xPos, y: geo.size.height / 2)
                                .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: isSnapped)
                        }
                    }

                    // Refractive droplet bead at the leading edge
                    if !isCompleted {
                        Circle()
                            .fill(.white)
                            .frame(width: isDragging ? 14 : 11, height: isDragging ? 14 : 11)
                            .overlay {
                                Circle()
                                    .strokeBorder(activeColor.opacity(0.85), lineWidth: 1.5)
                            }
                            .shadow(color: activeColor.opacity(0.65), radius: 6)
                            .position(x: min(width - 7, max(7, fillWidth - 4)), y: geo.size.height / 2)
                    }
                }
                .frame(height: isDragging ? 13 : 10)
                .frame(maxHeight: .infinity)
                .scaleEffect(y: isPressed ? 0.88 : (isDragging ? 1.12 : 1.0))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let frac = min(max(Double(value.location.x / width), 0), 1)
                            isDragging = abs(value.translation.width) > 3
                            isPressed = !isDragging
                            scrubFraction = frac
                            let nearest = Int((frac * Double(max(1, items.count - 1))).rounded())
                            if snappedMilestoneIndex != nearest {
                                snappedMilestoneIndex = nearest
                                hapticTick += 1
                            }
                        }
                        .onEnded { value in
                            let wasTap = abs(value.translation.width) < 6 && abs(value.translation.height) < 6
                            withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.76)) {
                                isDragging = false
                                isPressed = false
                                scrubFraction = nil
                                snappedMilestoneIndex = nil
                            }
                            if wasTap {
                                onTapRail()
                            }
                        }
                )
                .onContinuousHover(coordinateSpace: .local) { hover in
                    switch hover {
                    case .active(let pt):
                        let frac = min(max(Double(pt.x / width), 0), 1)
                        let nearest = Int((frac * Double(max(1, items.count - 1))).rounded())
                        if snappedMilestoneIndex != nearest {
                            snappedMilestoneIndex = nearest
                        }
                    case .ended:
                        if !isDragging {
                            snappedMilestoneIndex = nil
                        }
                    }
                }
            }
            .frame(height: 18)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.80), value: clampedProgress)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: isDragging)
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: hapticTick)
            #endif

            // Single ultra-clean whisper row: Engine pill + Peeked Milestone OR OS 27 Reasoning Whisper
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: activeEngineBadge.symbol)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(activeColor)
                    Text(activeEngineBadge.label)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .glassEffect(.regular.tint(activeColor.opacity(colorScheme == .dark ? 0.16 : 0.09)), in: Capsule())

                if let idx = snappedMilestoneIndex, idx >= 0, idx < items.count {
                    Text(items[idx])
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(activeColor)
                        .lineLimit(1)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else if let whisper = reasoningWhisper, !whisper.isEmpty, !isCompleted {
                    Text(whisper)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .transition(.opacity)
                }

                Spacer(minLength: 4)

                if isDragging {
                    Text("\(Int((displayFraction * 100).rounded()))%")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(activeColor)
                        .contentTransition(.numericText())
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: snappedMilestoneIndex)
        }
    }
}

// MARK: - 1. Live Vision Document & Table Forge Stage (.tableforge.json)

struct StudioInteractiveTableForgeStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onExportGeneratedFile: ((URL, String) -> Void)? = nil
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doc: StudioTableForgeDocument?
    @State private var editableRows: [[String]] = []
    @State private var searchQuery: String = ""
    @State private var sortColumnIndex: Int? = nil
    @State private var sortAscending: Bool = true
    @State private var editingCell: (row: Int, col: Int)? = nil
    @State private var editingDraft: String = ""
    @State private var showsSourceImage = false
    @State private var copiedMarkdown = false

    private var displayedRowIndices: [Int] {
        var indices = Array(editableRows.indices)
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            indices = indices.filter { rIdx in
                editableRows[rIdx].contains { $0.lowercased().contains(q) }
            }
        }
        if let col = sortColumnIndex {
            indices.sort { a, b in
                let va = col < editableRows[a].count ? editableRows[a][col] : ""
                let vb = col < editableRows[b].count ? editableRows[b][col] : ""
                let na = Double(va.replacingOccurrences(of: ",", with: "").filter { "0123456789.-".contains($0) })
                let nb = Double(vb.replacingOccurrences(of: ",", with: "").filter { "0123456789.-".contains($0) })
                if let na, let nb {
                    return sortAscending ? na < nb : na > nb
                }
                return sortAscending ? va.localizedStandardCompare(vb) == .orderedAscending : va.localizedStandardCompare(vb) == .orderedDescending
            }
        }
        return indices
    }

    var body: some View {
        Group {
            if let doc {
                VStack(alignment: .leading, spacing: 12) {
                    // Clean header + toggle
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(doc.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)

                        if doc.previewImageBase64 != nil {
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.80)) {
                                    showsSourceImage.toggle()
                                }
                            } label: {
                                Label(showsSourceImage ? "Table" : "Source", systemImage: showsSourceImage ? "tablecells" : "photo")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }

                    // Numeric column stat pills (if any)
                    let statCols = doc.columns.filter { $0.sum != nil }
                    if !statCols.isEmpty && !showsSourceImage {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(statCols.prefix(4)) { col in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(col.name)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text("Σ \(String(format: "%.2f", col.sum ?? 0))")
                                            .font(.caption.weight(.bold).monospacedDigit())
                                            .foregroundStyle(accentColor)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .glassEffect(.regular.tint(accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                    }

                    if showsSourceImage, let cg = polarisCGImage(fromBase64: doc.previewImageBase64) {
                        polarisSwiftUIImage(from: cg)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 280)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    } else {
                        // Search bar
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("Filter rows…", text: $searchQuery)
                                .textFieldStyle(.plain)
                                .font(.caption)
                            if !searchQuery.isEmpty {
                                Button {
                                    searchQuery = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background { LiquidGlassControlSurface(cornerRadius: 10) }

                        // Interactive Editable Grid
                        ScrollView(.horizontal, showsIndicators: true) {
                            VStack(alignment: .leading, spacing: 0) {
                                // Sortable Header Row
                                HStack(spacing: 0) {
                                    ForEach(Array(doc.headers.enumerated()), id: \.offset) { colIdx, header in
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.82)) {
                                                if sortColumnIndex == colIdx {
                                                    sortAscending.toggle()
                                                } else {
                                                    sortColumnIndex = colIdx
                                                    sortAscending = true
                                                }
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Text(header)
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                if sortColumnIndex == colIdx {
                                                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                                        .font(.system(size: 8, weight: .bold))
                                                        .foregroundStyle(accentColor)
                                                }
                                                Spacer(minLength: 2)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 8)
                                            .frame(width: isCompact ? 116 : 138, alignment: .leading)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .background(accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10))

                                // Data Rows (Tap any cell to edit inline)
                                ScrollView(.vertical, showsIndicators: true) {
                                    LazyVStack(alignment: .leading, spacing: 0) {
                                        ForEach(displayedRowIndices.prefix(80), id: \.self) { rIdx in
                                            HStack(spacing: 0) {
                                                ForEach(0..<doc.headers.count, id: \.self) { cIdx in
                                                    let value = cIdx < editableRows[rIdx].count ? editableRows[rIdx][cIdx] : ""
                                                    let isEditing = editingCell?.row == rIdx && editingCell?.col == cIdx

                                                    Group {
                                                        if isEditing {
                                                            TextField("", text: $editingDraft)
                                                                .textFieldStyle(.plain)
                                                                .font(.caption.monospacedDigit())
                                                                .onSubmit {
                                                                    if cIdx < editableRows[rIdx].count {
                                                                        editableRows[rIdx][cIdx] = editingDraft
                                                                    }
                                                                    editingCell = nil
                                                                }
                                                        } else {
                                                            Text(value.isEmpty ? "—" : value)
                                                                .font(.caption.monospacedDigit())
                                                                .foregroundStyle(value.isEmpty ? .tertiary : .primary)
                                                                .lineLimit(2)
                                                        }
                                                    }
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 7)
                                                    .frame(width: isCompact ? 116 : 138, alignment: .leading)
                                                    .background(isEditing ? accentColor.opacity(0.14) : Color.clear)
                                                    .contentShape(Rectangle())
                                                    .onTapGesture {
                                                        if let prev = editingCell, prev.row < editableRows.count, prev.col < editableRows[prev.row].count {
                                                            editableRows[prev.row][prev.col] = editingDraft
                                                        }
                                                        editingCell = (rIdx, cIdx)
                                                        editingDraft = value
                                                    }
                                                }
                                            }
                                            .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(colorScheme == .dark ? 0.035 : 0.025))
                                        }
                                    }
                                }
                                .frame(maxHeight: 220)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        }
                    }

                    // Clean 1-line export bar
                    HStack(spacing: 8) {
                        Text("\(displayedRowIndices.count) rows")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)

                        Spacer()

                        Button {
                            let md = StudioPolarisAppleEngines.generateTableMarkdown(headers: doc.headers, rows: editableRows, title: doc.title)
                            onCopyText(md)
                            copiedMarkdown = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copiedMarkdown = false
                            }
                        } label: {
                            Label(copiedMarkdown ? "Copied" : "Markdown", systemImage: copiedMarkdown ? "checkmark" : "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            if let csvURL = try? StudioPolarisAppleEngines.exportTableCSV(headers: doc.headers, rows: editableRows, baseName: doc.title) {
                                onExportGeneratedFile?(csvURL, csvURL.lastPathComponent)
                            }
                        } label: {
                            Label("Export CSV", systemImage: "tablecells.badge.ellipsis")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(accentColor, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url),
               let parsed = StudioPolarisAppleEngines.parseTableForge(from: data) {
                doc = parsed
                editableRows = parsed.rows
                onAccentChanged?(
                    polarisColor(hex: parsed.accentHex, fallback: .cyan),
                    polarisColor(hex: parsed.secondaryHex, fallback: .teal)
                )
            }
        }
    }
}

// MARK: - 2. On-Device Speech Diarization & Transcript Lab Stage (.diarize.json)

@MainActor
@Observable
private final class PolarisInlineAudioPlayer {
    var isPlaying = false
    var currentTime: Double = 0
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func play(path: String, at seconds: Double) {
        let url = URL(fileURLWithPath: path)
        if let existing = player, existing.url == url {
            existing.currentTime = max(0, min(existing.duration, seconds))
            existing.play()
            isPlaying = true
            startTimer()
            return
        }
        stop()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.prepareToPlay()
        p.currentTime = max(0, min(p.duration, seconds))
        p.play()
        player = p
        currentTime = p.currentTime
        isPlaying = true
        startTimer()
    }

    func toggle(path: String) {
        if isPlaying {
            stop()
        } else {
            play(path: path, at: currentTime)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.stop()
        isPlaying = false
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let p = self.player else { return }
                if p.isPlaying {
                    self.currentTime = p.currentTime
                } else {
                    self.isPlaying = false
                    self.timer?.invalidate()
                }
            }
        }
    }
}

struct StudioInteractiveDiarizeStage: View {
    let url: URL
    let companionAudioURL: URL?
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onExportGeneratedFile: ((URL, String) -> Void)? = nil
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doc: StudioDiarizeDocument?
    @State private var selectedSpeakerId: String? = nil
    @State private var customNames: [String: String] = [:]
    @State private var renamingSpeakerId: String? = nil
    @State private var renameDraft: String = ""
    @State private var audioPlayer = PolarisInlineAudioPlayer()

    private func displayName(for speaker: StudioDiarizeSpeaker) -> String {
        if let custom = customNames[speaker.id], !custom.trimmingCharacters(in: .whitespaces).isEmpty {
            return custom
        }
        return speaker.label
    }

    private var playbackPath: String? {
        companionAudioURL?.path(percentEncoded: false) ?? doc?.sourcePath
    }

    var body: some View {
        Group {
            if let doc {
                let filteredSegments = doc.segments.filter { selectedSpeakerId == nil || $0.speakerId == selectedSpeakerId }
                let speakerById = Dictionary(uniqueKeysWithValues: doc.speakers.map { ($0.id, $0) })

                VStack(alignment: .leading, spacing: 12) {
                    // Header + Play toggle
                    HStack(spacing: 10) {
                        if let path = playbackPath {
                            Button {
                                audioPlayer.toggle(path: path)
                            } label: {
                                Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 32, height: 32)
                                    .background(accentColor, in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(doc.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(doc.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }

                    // Speaker Share Bar + Tactile Filter/Rename Pills
                    VStack(alignment: .leading, spacing: 8) {
                        GeometryReader { geo in
                            HStack(spacing: 2) {
                                ForEach(doc.speakers) { sp in
                                    let share = max(0.08, Double(sp.sharePercent) / 100.0)
                                    Capsule()
                                        .fill(polarisColor(hex: sp.colorHex))
                                        .frame(width: max(12, geo.size.width * CGFloat(share) - 2))
                                        .opacity(selectedSpeakerId == nil || selectedSpeakerId == sp.id ? 1.0 : 0.28)
                                }
                            }
                        }
                        .frame(height: 6)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(doc.speakers) { sp in
                                    let spColor = polarisColor(hex: sp.colorHex)
                                    let isSelected = selectedSpeakerId == sp.id

                                    if renamingSpeakerId == sp.id {
                                        HStack(spacing: 4) {
                                            TextField("Name", text: $renameDraft)
                                                .textFieldStyle(.plain)
                                                .font(.caption.weight(.semibold))
                                                .frame(width: 84)
                                                .onSubmit {
                                                    customNames[sp.id] = renameDraft
                                                    renamingSpeakerId = nil
                                                }
                                            Button {
                                                customNames[sp.id] = renameDraft
                                                renamingSpeakerId = nil
                                            } label: {
                                                Image(systemName: "checkmark")
                                                    .font(.caption2.weight(.bold))
                                                    .foregroundStyle(spColor)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .glassEffect(.regular.tint(spColor.opacity(0.20)), in: Capsule())
                                    } else {
                                        Button {
                                            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80)) {
                                                selectedSpeakerId = isSelected ? nil : sp.id
                                            }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Circle()
                                                    .fill(spColor)
                                                    .frame(width: 7, height: 7)
                                                Text(displayName(for: sp))
                                                    .font(.caption.weight(.semibold))
                                                Text("\(sp.sharePercent)%")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .glassEffect(
                                                .regular.tint(spColor.opacity(isSelected ? 0.28 : 0.10)).interactive(),
                                                in: Capsule()
                                            )
                                        }
                                        .buttonStyle(TactileGlassButtonStyle())
                                        .contextMenu {
                                            Button {
                                                renameDraft = displayName(for: sp)
                                                renamingSpeakerId = sp.id
                                            } label: {
                                                Label("Rename Speaker", systemImage: "pencil")
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Conversation Timeline (Tap any turn to jump audio)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(filteredSegments) { seg in
                                let sp = speakerById[seg.speakerId]
                                let spColor = polarisColor(hex: sp?.colorHex ?? "#0EA5E9")
                                let isActive = audioPlayer.isPlaying && audioPlayer.currentTime >= seg.startSeconds && audioPlayer.currentTime <= seg.endSeconds

                                Button {
                                    if let path = playbackPath {
                                        audioPlayer.play(path: path, at: seg.startSeconds)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(sp.map(displayName(for:)) ?? seg.speakerId)
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(spColor)
                                            Text(polarisTimecode(seg.startSeconds))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                            Spacer()
                                            if isActive {
                                                Image(systemName: "waveform")
                                                    .font(.caption2)
                                                    .foregroundStyle(spColor)
                                            }
                                        }
                                        Text(seg.text)
                                            .font(.callout)
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        isActive ? spColor.opacity(colorScheme == .dark ? 0.20 : 0.12) : Color.primary.opacity(colorScheme == .dark ? 0.04 : 0.03),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxHeight: 220)

                    // Export Row
                    HStack(spacing: 8) {
                        Spacer()
                        Button {
                            onCopyText(StudioPolarisAppleEngines.generateDiarizeMarkdown(doc: doc, customNames: customNames))
                        } label: {
                            Label("Copy Transcript", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            if let srtURL = try? StudioPolarisAppleEngines.exportDiarizeSRT(doc: doc, customNames: customNames) {
                                onExportGeneratedFile?(srtURL, srtURL.lastPathComponent)
                            }
                        } label: {
                            Label("Export SRT", systemImage: "captions.bubble")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(accentColor, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .onDisappear { audioPlayer.stop() }
        .task(id: url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url),
               let parsed = StudioPolarisAppleEngines.parseDiarize(from: data) {
                doc = parsed
                onAccentChanged?(
                    polarisColor(hex: parsed.accentHex, fallback: .pink),
                    polarisColor(hex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }
}

// MARK: - 3. Neural Photo Relight & Depth Bokeh Studio Stage (.relight.json)

struct StudioInteractiveRelightStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    var onExportGeneratedFile: ((URL, String) -> Void)? = nil
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doc: StudioRelightDocument?
    @State private var sourceCG: CGImage?
    @State private var maskCG: CGImage?
    @State private var renderedCG: CGImage?

    @State private var lightX: Double = 0.25
    @State private var lightY: Double = 0.24
    @State private var intensity: Double = 0.68
    @State private var bokehRadius: Double = 10.0
    @State private var warmth: Double = 0.28
    @State private var rimGlow: Double = 0.35
    @State private var tintHex: String = "#FFB347"
    @State private var activePresetId: String = "golden"
    @State private var isComparingOriginal = false
    @State private var isExportingPNG = false

    private func rerender() {
        guard let sourceCG else { return }
        let rgb = polarisRGB(hex: tintHex)
        renderedCG = StudioPolarisAppleEngines.renderRelitImage(
            source: sourceCG,
            mask: maskCG,
            lightX: lightX,
            lightY: lightY,
            intensity: intensity,
            bokehRadius: bokehRadius,
            warmth: warmth,
            rimGlow: rimGlow,
            tintRGB: rgb
        )
    }

    private func applyPreset(_ preset: StudioRelightPreset) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78)) {
            activePresetId = preset.id
            lightX = preset.lightX
            lightY = preset.lightY
            intensity = preset.intensity
            bokehRadius = preset.bokehRadius
            warmth = preset.warmth
            rimGlow = preset.rimGlow
            tintHex = preset.tintHex
        }
        rerender()
    }

    var body: some View {
        Group {
            if let doc {
                let orbColor = polarisColor(hex: tintHex, fallback: .orange)
                VStack(alignment: .leading, spacing: 12) {
                    // Interactive Live Light Stage Canvas (Drag glowing orb directly on photo!)
                    ZStack {
                        if let cg = (isComparingOriginal ? sourceCG : (renderedCG ?? sourceCG)) {
                            GeometryReader { geo in
                                ZStack {
                                    polarisSwiftUIImage(from: cg)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .clipped()

                                    // Draggable Virtual 3D Light Orb
                                    if !isComparingOriginal {
                                        ZStack {
                                            Circle()
                                                .fill(orbColor.opacity(0.32))
                                                .frame(width: 44, height: 44)
                                                .blur(radius: 8)
                                            Circle()
                                                .fill(.white)
                                                .frame(width: 22, height: 22)
                                                .overlay {
                                                    Image(systemName: "sun.max.fill")
                                                        .font(.system(size: 11, weight: .bold))
                                                        .foregroundStyle(orbColor)
                                                }
                                                .shadow(color: orbColor.opacity(0.75), radius: 8)
                                        }
                                        .position(
                                            x: CGFloat(lightX) * geo.size.width,
                                            y: CGFloat(lightY) * geo.size.height
                                        )
                                        .gesture(
                                            DragGesture(minimumDistance: 0)
                                                .onChanged { value in
                                                    lightX = min(max(Double(value.location.x / max(1, geo.size.width)), 0.04), 0.96)
                                                    lightY = min(max(Double(value.location.y / max(1, geo.size.height)), 0.04), 0.96)
                                                    rerender()
                                                }
                                        )
                                    }
                                }
                            }
                        }
                    }
                    .frame(height: isCompact ? 240 : 300)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button {
                            isComparingOriginal.toggle()
                        } label: {
                            Text(isComparingOriginal ? "Original" : "Compare")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .padding(10)
                    }

                    // Studio Lighting Presets
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(doc.presets) { preset in
                                let isSelected = activePresetId == preset.id
                                let pColor = polarisColor(hex: preset.tintHex, fallback: accentColor)
                                Button {
                                    applyPreset(preset)
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(pColor)
                                            .frame(width: 8, height: 8)
                                        Text(preset.name)
                                            .font(.caption.weight(.semibold))
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .glassEffect(.regular.tint(pColor.opacity(isSelected ? 0.28 : 0.08)).interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }

                    // Minimal Dual Sliders (Intensity & Depth Bokeh)
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Light")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int((intensity * 100).rounded()))%")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $intensity, in: 0...1)
                                .onChange(of: intensity) { _, _ in rerender() }
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Bokeh")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(bokehRadius.rounded()))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $bokehRadius, in: 0...24)
                                .onChange(of: bokehRadius) { _, _ in rerender() }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background { LiquidGlassControlSurface(cornerRadius: 14) }

                    // Export Full-Res PNG
                    HStack {
                        Text(doc.hasSubjectMask ? "Vision Subject Mask" : "Global Light Stage")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            isExportingPNG = true
                            defer { isExportingPNG = false }
                            if let pngURL = try? StudioPolarisAppleEngines.exportRelitPNG(
                                doc: doc,
                                lightX: lightX,
                                lightY: lightY,
                                intensity: intensity,
                                bokehRadius: bokehRadius,
                                warmth: warmth,
                                rimGlow: rimGlow,
                                tintRGB: polarisRGB(hex: tintHex)
                            ) {
                                onExportGeneratedFile?(pngURL, pngURL.lastPathComponent)
                            }
                        } label: {
                            Label("Export Relit PNG", systemImage: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(accentColor, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .disabled(isExportingPNG)
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 140)
            }
        }
        .task(id: url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url),
               let parsed = StudioPolarisAppleEngines.parseRelight(from: data) {
                doc = parsed
                sourceCG = polarisCGImage(fromBase64: parsed.previewBase64)
                maskCG = polarisCGImage(fromBase64: parsed.maskBase64)
                if let firstPreset = parsed.presets.first {
                    activePresetId = firstPreset.id
                    lightX = firstPreset.lightX
                    lightY = firstPreset.lightY
                    intensity = firstPreset.intensity
                    bokehRadius = firstPreset.bokehRadius
                    warmth = firstPreset.warmth
                    rimGlow = firstPreset.rimGlow
                    tintHex = firstPreset.tintHex
                }
                rerender()
                onAccentChanged?(
                    polarisColor(hex: parsed.accentHex, fallback: .orange),
                    polarisColor(hex: parsed.secondaryHex, fallback: .pink)
                )
            }
        }
    }
}

// MARK: - 4. Media Authenticity, EXIF Forensics & Privacy Scrub Lab Stage (.exiflab.json)

struct StudioInteractiveExifLabStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    let onCopyText: (String) -> Void
    var onExportGeneratedFile: ((URL, String) -> Void)? = nil
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var doc: StudioExifForensicsDocument?
    @State private var scrubbedSuccess = false

    var body: some View {
        Group {
            if let doc {
                let riskColor: Color = doc.privacyRiskScore >= 50 ? .pink : (doc.privacyRiskScore >= 20 ? .orange : .green)

                VStack(alignment: .leading, spacing: 12) {
                    // Optical Telemetry Dial Strip (Aperture / Shutter / ISO / Focal Length)
                    let dials: [(String, String)] = [
                        doc.aperture.map { ("Aperture", $0) },
                        doc.shutterSpeed.map { ("Shutter", $0) },
                        doc.isoValue.map { ("ISO", $0) },
                        doc.focalLength.map { ("Focal", $0) }
                    ].compactMap { $0 }

                    HStack(spacing: 12) {
                        if let cg = polarisCGImage(fromBase64: doc.previewImageBase64) {
                            polarisSwiftUIImage(from: cg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(doc.authenticityVerdict)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(doc.cameraModel ?? doc.sourceFilename)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            HStack(spacing: 6) {
                                Text("Privacy Risk \(doc.privacyRiskScore)%")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(riskColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .glassEffect(.regular.tint(riskColor.opacity(0.18)), in: Capsule())

                                if doc.hasHDRGainMap {
                                    Text("HDR")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .glassEffect(.regular.tint(Color.orange.opacity(0.18)), in: Capsule())
                                }
                            }
                        }
                        Spacer()
                    }

                    if !dials.isEmpty {
                        HStack(spacing: 8) {
                            ForEach(dials, id: \.0) { label, val in
                                VStack(spacing: 2) {
                                    Text(val)
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(label)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }

                    // Privacy Findings & Compact Telemetry
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(doc.privacyFindings.prefix(3), id: \.self) { finding in
                            HStack(spacing: 6) {
                                Image(systemName: doc.privacyRiskScore >= 20 ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(riskColor)
                                Text(finding)
                                    .font(.caption)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { LiquidGlassControlSurface(cornerRadius: 12) }

                    // SHA-256 + One-Tap Privacy Scrub Action
                    HStack(spacing: 8) {
                        Button {
                            onCopyText(doc.sha256Hex)
                        } label: {
                            Label("SHA-256", systemImage: "number")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Spacer()

                        if doc.mediaKind == "photo", let srcPath = doc.sourcePath {
                            Button {
                                if let cleanURL = try? StudioPolarisAppleEngines.exportScrubbedCleanCopy(sourcePath: srcPath, baseName: doc.sourceFilename) {
                                    scrubbedSuccess = true
                                    onExportGeneratedFile?(cleanURL, cleanURL.lastPathComponent)
                                }
                            } label: {
                                Label(scrubbedSuccess ? "Scrubbed" : "Scrub EXIF & Export", systemImage: scrubbedSuccess ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(riskColor, in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task(id: url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url),
               let parsed = StudioPolarisAppleEngines.parseExifForensics(from: data) {
                doc = parsed
                onAccentChanged?(
                    polarisColor(hex: parsed.accentHex, fallback: .green),
                    polarisColor(hex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }
}

// MARK: - 5. Interactive Spatial Audio 3D Soundstage Stage (.spatialstage.json)

@MainActor
@Observable
private final class PolarisSpatialAudioEngine {
    var isPlaying = false
    private let engine = AVAudioEngine()
    private let env = AVAudioEnvironmentNode()
    private var players: [String: AVAudioPlayerNode] = [:]
    private var files: [String: AVAudioFile] = [:]

    func configure(nodes: [StudioSpatialSourceNode], reverbWetDry: Double, reverbKind: String) {
        stop()
        engine.stop()
        engine.reset()
        players.removeAll()
        files.removeAll()

        env.listenerPosition = AVAudio3DPoint(x: 0, y: 0, z: 0)
        env.reverbParameters.enable = true
        applyReverb(wetDry: reverbWetDry, kind: reverbKind)
        engine.attach(env)
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        engine.connect(env, to: engine.mainMixerNode, format: stereo)

        for node in nodes {
            guard let path = node.sourcePath else { continue }
            let url = URL(fileURLWithPath: path)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let file = try? AVAudioFile(forReading: url) else { continue }
            let player = AVAudioPlayerNode()
            player.renderingAlgorithm = .HRTFHQ
            player.position = AVAudio3DPoint(x: Float(node.x * 5.0), y: Float(node.elevation * 3.0), z: Float(node.z * 5.0))
            player.volume = Float(node.gain)
            engine.attach(player)
            let mono = AVAudioFormat(standardFormatWithSampleRate: file.processingFormat.sampleRate, channels: 1)!
            engine.connect(player, to: env, format: mono)
            players[node.id] = player
            files[node.id] = file
        }
    }

    func applyReverb(wetDry: Double, kind: String) {
        env.reverbParameters.level = Float(max(-40, min(0, (wetDry / 100.0) * 24.0 - 24.0)))
        switch kind {
        case "cathedral": env.reverbParameters.loadFactoryReverbPreset(.cathedral)
        case "mediumHall": env.reverbParameters.loadFactoryReverbPreset(.mediumHall)
        case "plate": env.reverbParameters.loadFactoryReverbPreset(.plate)
        default: env.reverbParameters.loadFactoryReverbPreset(.smallRoom)
        }
    }

    func updatePosition(nodeId: String, x: Double, z: Double, elevation: Double) {
        players[nodeId]?.position = AVAudio3DPoint(x: Float(x * 5.0), y: Float(elevation * 3.0), z: Float(z * 5.0))
    }

    func togglePlay() {
        if isPlaying {
            stop()
            return
        }
        guard !players.isEmpty else { return }
        do {
            try engine.start()
            for (id, player) in players {
                if let file = files[id] {
                    player.stop()
                    player.scheduleFile(file, at: nil)
                    player.play()
                }
            }
            isPlaying = true
        } catch {
            isPlaying = false
        }
    }

    func stop() {
        for player in players.values {
            player.stop()
        }
        if engine.isRunning {
            engine.stop()
        }
        isPlaying = false
    }
}

struct StudioInteractiveSpatialStage: View {
    let url: URL
    let isCompact: Bool
    let accentColor: Color
    var onExportGeneratedFile: ((URL, String) -> Void)? = nil
    var onAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var doc: StudioSpatialStageDocument?
    @State private var liveNodes: [StudioSpatialSourceNode] = []
    @State private var activePresetId: String = "hall"
    @State private var isAutoOrbiting = false
    @State private var orbitTask: Task<Void, Never>? = nil
    @State private var isBouncing = false
    @State private var spatialEngine = PolarisSpatialAudioEngine()

    private var activePreset: StudioSpatialRoomPreset? {
        doc?.roomPresets.first(where: { $0.id == activePresetId }) ?? doc?.roomPresets.first
    }

    var body: some View {
        Group {
            if let doc {
                VStack(alignment: .leading, spacing: 12) {
                    // Top-Down Interactive Liquid Glass 3D Acoustic Radar
                    GeometryReader { geo in
                        let size = min(geo.size.width, geo.size.height)
                        let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                        let radius = max(40, size * 0.44)

                        ZStack {
                            // Concentric Acoustic Rings
                            ForEach([0.33, 0.66, 1.0], id: \.self) { ring in
                                Circle()
                                    .strokeBorder(
                                        accentColor.opacity(colorScheme == .dark ? 0.22 : 0.16),
                                        style: StrokeStyle(lineWidth: 1, dash: ring == 1.0 ? [] : [4, 4])
                                    )
                                    .frame(width: radius * 2 * ring, height: radius * 2 * ring)
                                    .position(center)
                            }

                            // Center Listener Head
                            VStack(spacing: 2) {
                                Image(systemName: "headphones")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(accentColor)
                                Text("You")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 44, height: 44)
                            .glassEffect(.regular.tint(accentColor.opacity(0.16)), in: Circle())
                            .position(center)

                            // Draggable 3D Audio Source Orbs
                            ForEach(Array(liveNodes.enumerated()), id: \.element.id) { idx, node in
                                let orbColor = polarisColor(hex: node.colorHex, fallback: accentColor)
                                let px = center.x + CGFloat(node.x) * radius
                                let py = center.y + CGFloat(node.z) * radius

                                VStack(spacing: 2) {
                                    ZStack {
                                        Circle()
                                            .fill(orbColor.opacity(spatialEngine.isPlaying ? 0.34 : 0.18))
                                            .frame(width: 42, height: 42)
                                            .blur(radius: 6)
                                        Circle()
                                            .fill(orbColor)
                                            .frame(width: 26, height: 26)
                                            .overlay {
                                                Image(systemName: "waveform")
                                                    .font(.system(size: 10, weight: .bold))
                                                    .foregroundStyle(.white)
                                            }
                                            .shadow(color: orbColor.opacity(0.6), radius: 6)
                                    }
                                    Text(node.label)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                        .frame(maxWidth: 74)
                                }
                                .position(x: px, y: py)
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            let nx = max(-1.0, min(1.0, Double((value.location.x - center.x) / radius)))
                                            let nz = max(-1.0, min(1.0, Double((value.location.y - center.y) / radius)))
                                            let old = liveNodes[idx]
                                            liveNodes[idx] = StudioSpatialSourceNode(
                                                id: old.id, label: old.label, filename: old.filename,
                                                sourcePath: old.sourcePath, durationSeconds: old.durationSeconds,
                                                x: nx, z: nz, elevation: old.elevation, gain: old.gain,
                                                colorHex: old.colorHex, rmsLevel: old.rmsLevel, brightnessHz: old.brightnessHz
                                            )
                                            spatialEngine.updatePosition(nodeId: old.id, x: nx, z: nz, elevation: old.elevation)
                                        }
                                )
                            }
                        }
                    }
                    .frame(height: isCompact ? 220 : 250)
                    .background { LiquidGlassControlSurface(cornerRadius: 18) }

                    // Room Acoustic Presets
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(doc.roomPresets) { preset in
                                let isSelected = activePresetId == preset.id
                                Button {
                                    activePresetId = preset.id
                                    spatialEngine.applyReverb(wetDry: preset.reverbWetDry, kind: preset.reverbKind)
                                } label: {
                                    Text(preset.name)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .glassEffect(.regular.tint(accentColor.opacity(isSelected ? 0.28 : 0.08)).interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                        }
                    }

                    // Play + Auto-Orbit + Bounce Binaural M4A
                    HStack(spacing: 8) {
                        Button {
                            spatialEngine.togglePlay()
                        } label: {
                            Label(spatialEngine.isPlaying ? "Stop" : "Listen 3D", systemImage: spatialEngine.isPlaying ? "stop.fill" : "play.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 7)
                                .background(accentColor, in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            isAutoOrbiting.toggle()
                            orbitTask?.cancel()
                            if isAutoOrbiting {
                                orbitTask = Task {
                                    var angle = 0.0
                                    while !Task.isCancelled {
                                        try? await Task.sleep(for: .milliseconds(50))
                                        angle += 0.07
                                        for i in liveNodes.indices {
                                            let old = liveNodes[i]
                                            let phase = angle + Double(i) * (2.0 * .pi / Double(max(1, liveNodes.count)))
                                            let nx = cos(phase) * 0.65
                                            let nz = sin(phase) * 0.65
                                            liveNodes[i] = StudioSpatialSourceNode(
                                                id: old.id, label: old.label, filename: old.filename,
                                                sourcePath: old.sourcePath, durationSeconds: old.durationSeconds,
                                                x: nx, z: nz, elevation: old.elevation, gain: old.gain,
                                                colorHex: old.colorHex, rmsLevel: old.rmsLevel, brightnessHz: old.brightnessHz
                                            )
                                            spatialEngine.updatePosition(nodeId: old.id, x: nx, z: nz, elevation: old.elevation)
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label("Orbit", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(isAutoOrbiting ? accentColor : .primary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .glassEffect(.regular.tint(isAutoOrbiting ? accentColor.opacity(0.24) : .clear).interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Spacer()

                        Button {
                            isBouncing = true
                            let nodesSnapshot = liveNodes
                            let preset = activePreset
                            let docTitle = doc.title
                            Task.detached(priority: .userInitiated) {
                                let bounced = try? StudioPolarisAppleEngines.bounceSpatialBinauralM4A(
                                    nodes: nodesSnapshot,
                                    reverbWetDry: preset?.reverbWetDry ?? 40,
                                    reverbKind: preset?.reverbKind ?? "mediumHall",
                                    title: docTitle
                                )
                                await MainActor.run {
                                    isBouncing = false
                                    if let bounced {
                                        onExportGeneratedFile?(bounced, bounced.lastPathComponent)
                                    }
                                }
                            }
                        } label: {
                            Label(isBouncing ? "Bouncing…" : "Bounce M4A", systemImage: "waveform.badge.plus")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .disabled(isBouncing)
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 140)
            }
        }
        .onDisappear {
            orbitTask?.cancel()
            spatialEngine.stop()
        }
        .task(id: url) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url),
               let parsed = StudioPolarisAppleEngines.parseSpatialStage(from: data) {
                doc = parsed
                liveNodes = parsed.nodes
                activePresetId = parsed.defaultPresetId
                let preset = parsed.roomPresets.first(where: { $0.id == parsed.defaultPresetId }) ?? parsed.roomPresets.first
                spatialEngine.configure(
                    nodes: parsed.nodes,
                    reverbWetDry: preset?.reverbWetDry ?? 40,
                    reverbKind: preset?.reverbKind ?? "mediumHall"
                )
                onAccentChanged?(
                    polarisColor(hex: parsed.accentHex, fallback: .purple),
                    polarisColor(hex: parsed.secondaryHex, fallback: .cyan)
                )
            }
        }
    }
}
