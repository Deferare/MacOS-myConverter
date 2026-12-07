import AVFoundation
import Charts
import CoreGraphics
import Foundation
import ImageIO
import Observation
import PDFKit
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - 1. Live Animated Image Player & Frame Scrubber (GIF / APNG / Animated WebP)

@MainActor
@Observable
final class StudioAnimatedImageController {
    struct Frame {
        let image: CGImage
        let delaySeconds: Double
    }

    var frames: [Frame] = []
    var currentIndex: Int = 0
    var isPlaying: Bool = true
    var loadedURL: URL?

    private var loadTask: Task<Void, Never>?
    private var playTask: Task<Void, Never>?

    var currentFrameImage: CGImage? {
        guard currentIndex >= 0, currentIndex < frames.count else { return frames.first?.image }
        return frames[currentIndex].image
    }

    func load(url: URL, reduceMotion: Bool) {
        if loadedURL == url, !frames.isEmpty { return }
        stop()
        loadedURL = url
        isPlaying = !reduceMotion
        loadTask = Task.detached(priority: .utility) { [weak self] in
            let decoded = Self.decodeFrames(from: url, maxFrames: 48, maxPixelSize: 640)
            guard !Task.isCancelled, !decoded.isEmpty else { return }
            await MainActor.run {
                guard let self, self.loadedURL == url else { return }
                self.frames = decoded
                self.currentIndex = 0
                if self.isPlaying && decoded.count > 1 {
                    self.startPlaybackLoop()
                }
            }
        }
    }

    func togglePlayPause() {
        guard frames.count > 1 else { return }
        isPlaying.toggle()
        if isPlaying {
            startPlaybackLoop()
        } else {
            playTask?.cancel()
            playTask = nil
        }
    }

    func seek(toIndex index: Int) {
        guard !frames.isEmpty else { return }
        currentIndex = max(0, min(index, frames.count - 1))
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        playTask?.cancel()
        playTask = nil
    }

    private func startPlaybackLoop() {
        playTask?.cancel()
        playTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPlaying, self.frames.count > 1 else { break }
                let delay = self.frames[self.currentIndex].delaySeconds
                let ms = max(35, min(Int((delay * 1000.0).rounded()), 1500))
                try? await Task.sleep(for: .milliseconds(ms))
                guard !Task.isCancelled, self.isPlaying, !self.frames.isEmpty else { break }
                self.currentIndex = (self.currentIndex + 1) % self.frames.count
            }
        }
    }

    private nonisolated static func decodeFrames(from url: URL, maxFrames: Int, maxPixelSize: Int) -> [Frame] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [] }
        let total = CGImageSourceGetCount(source)
        guard total > 1 else { return [] }

        let strideStep = max(1, Int(ceil(Double(total) / Double(maxFrames))))
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]

        var result: [Frame] = []
        result.reserveCapacity(min(total, maxFrames))
        for idx in stride(from: 0, to: total, by: strideStep) {
            if Task.isCancelled { break }
            guard let img = CGImageSourceCreateThumbnailAtIndex(source, idx, opts as CFDictionary) else { continue }
            var delay: Double = 0.1
            if let props = CGImageSourceCopyPropertiesAtIndex(source, idx, nil) as? [CFString: Any] {
                if let gif = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
                    delay = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                        ?? (gif[kCGImagePropertyGIFDelayTime] as? Double)
                        ?? 0.1
                } else if let png = props[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
                    delay = (png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double)
                        ?? (png[kCGImagePropertyAPNGDelayTime] as? Double)
                        ?? 0.1
                } else if let webp = props[kCGImagePropertyWebPDictionary] as? [CFString: Any] {
                    delay = (webp[kCGImagePropertyWebPUnclampedDelayTime] as? Double)
                        ?? (webp[kCGImagePropertyWebPDelayTime] as? Double)
                        ?? 0.1
                }
            }
            if delay < 0.02 { delay = 0.08 }
            result.append(Frame(image: img, delaySeconds: delay * Double(strideStep)))
        }
        return result
    }
}

struct StudioAnimatedImageOverlayControls: View {
    let controller: StudioAnimatedImageController
    let accentColor: Color
    let onCopyFrame: (CGImage) -> Void

    @State private var copiedFrame = false

    var body: some View {
        if controller.frames.count > 1 {
            HStack(spacing: 8) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.primary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .help(controller.isPlaying ? "Pause animation" : "Play animation")

                // Interactive tactile frame scrubber
                GeometryReader { geo in
                    let width = max(geo.size.width, 1)
                    let maxIdx = max(controller.frames.count - 1, 1)
                    let fraction = Double(controller.currentIndex) / Double(maxIdx)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.16))
                            .frame(height: 4)
                        Capsule()
                            .fill(accentColor)
                            .frame(width: max(4, width * fraction), height: 4)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                if controller.isPlaying {
                                    controller.togglePlayPause()
                                }
                                let f = min(max(val.location.x / width, 0), 1)
                                controller.seek(toIndex: Int((f * Double(maxIdx)).rounded()))
                            }
                    )
                }
                .frame(width: 72, height: 22)

                Text("\(controller.currentIndex + 1)/\(controller.frames.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())

                if let current = controller.currentFrameImage {
                    Button {
                        onCopyFrame(current)
                        copiedFrame = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedFrame = false
                        }
                    } label: {
                        Image(systemName: copiedFrame ? "checkmark" : "camera")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(copiedFrame ? Color.green : Color.primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("Copy current frame as image")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
    }
}

// MARK: - 2. Interactive Video Keyframe Filmstrip Scrubber

struct StudioVideoFilmstripFrame: Identifiable, Sendable {
    let id: Int
    let seconds: Double
    let image: CGImage
}

nonisolated enum StudioVideoFilmstripLoader {
    static func extractStrip(from url: URL, count: Int = 6) async -> [StudioVideoFilmstripFrame] {
        let asset = AVURLAsset(url: url)
        guard let dur = try? await asset.load(.duration) else { return [] }
        let total = CMTimeGetSeconds(dur)
        guard total.isFinite, total > 0.2 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 320)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.35, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.35, preferredTimescale: 600)

        var frames: [StudioVideoFilmstripFrame] = []
        for idx in 0..<count {
            if Task.isCancelled { break }
            let frac = count == 1 ? 0.5 : (Double(idx) / Double(count - 1))
            let sec = min(max(total * frac, 0.05), max(total - 0.05, 0.05))
            let time = CMTime(seconds: sec, preferredTimescale: 600)
            if let res = try? await generator.image(at: time) {
                frames.append(StudioVideoFilmstripFrame(id: idx, seconds: sec, image: res.image))
            }
        }
        return frames
    }
}

// MARK: - 3. Interactive CSV Native Swift Charts Visualizer

struct StudioCSVChartPoint: Identifiable {
    let id: Int
    let label: String
    let value: Double
}

struct StudioCSVChartSeries: Identifiable {
    var id: String { metricName }
    let metricName: String
    let points: [StudioCSVChartPoint]

    static func extract(headers: [String], rows: [[String]]) -> StudioCSVChartSeries? {
        extractAll(headers: headers, rows: rows).first
    }

    static func extractAll(headers: [String], rows: [[String]]) -> [StudioCSVChartSeries] {
        guard headers.count >= 2, rows.count >= 2 else { return [] }
        var labelCol = 0
        var numericCols: [Int] = []

        for colIdx in 0..<headers.count {
            let numericCount = rows.prefix(12).compactMap { row -> Double? in
                guard colIdx < row.count else { return nil }
                return parseNumeric(row[colIdx])
            }.count
            if numericCount >= max(2, Int(Double(min(rows.count, 12)) * 0.7)) {
                numericCols.append(colIdx)
            } else if numericCols.isEmpty {
                labelCol = colIdx
            }
        }
        guard !numericCols.isEmpty else { return [] }

        var allSeries: [StudioCSVChartSeries] = []
        for valCol in numericCols.prefix(6) where valCol != labelCol {
            var pts: [StudioCSVChartPoint] = []
            for (idx, row) in rows.prefix(10).enumerated() {
                guard labelCol < row.count, valCol < row.count,
                      let val = parseNumeric(row[valCol]) else { continue }
                let rawLabel = row[labelCol].trimmingCharacters(in: .whitespacesAndNewlines)
                let label = rawLabel.isEmpty ? "#\(idx + 1)" : String(rawLabel.prefix(14))
                pts.append(StudioCSVChartPoint(id: idx, label: label, value: val))
            }
            if pts.count >= 2 {
                let metric = headers[valCol].trimmingCharacters(in: .whitespacesAndNewlines)
                allSeries.append(StudioCSVChartSeries(metricName: metric.isEmpty ? "Value \(valCol + 1)" : metric, points: pts))
            }
        }
        return allSeries
    }

    private static func parseNumeric(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "₩", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned)
    }
}

struct StudioCSVSwiftChartView: View {
    let series: StudioCSVChartSeries
    var allSeries: [StudioCSVChartSeries] = []
    let accentColor: Color
    let secondaryColor: Color

    @State private var selectedLabel: String?
    @State private var selectedSeriesIndex: Int = 0
    @State private var chartMode: Int = 0 // 0: Bar, 1: Line, 2: Area

    private var availableSeries: [StudioCSVChartSeries] {
        allSeries.isEmpty ? [series] : allSeries
    }

    private var activeSeries: StudioCSVChartSeries {
        let safe = max(0, min(selectedSeriesIndex, availableSeries.count - 1))
        return availableSeries[safe]
    }

    private var selectedPoint: StudioCSVChartPoint? {
        guard let selectedLabel else { return nil }
        return activeSeries.points.first(where: { $0.label == selectedLabel })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if availableSeries.count >= 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 4) {
                            HStack(spacing: 4) {
                                ForEach(Array(availableSeries.enumerated()), id: \.offset) { idx, item in
                                    let isSelected = idx == selectedSeriesIndex
                                    Button {
                                        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                                            selectedSeriesIndex = idx
                                            selectedLabel = nil
                                        }
                                    } label: {
                                        Text(item.metricName)
                                            .font(.caption2.weight(isSelected ? .bold : .medium))
                                            .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background {
                                                if isSelected {
                                                    Capsule().fill(accentColor)
                                                }
                                            }
                                            .glassEffect(isSelected ? .identity : .regular.interactive(), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                } else {
                    Text(activeSeries.metricName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if let pt = selectedPoint {
                    Text("\(pt.label): \(pt.value.formatted(.number.precision(.fractionLength(0...2))))")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .glassEffect(.regular, in: Capsule())
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }

                // Minimal Liquid Glass chart mode switcher (Bar / Line / Area)
                GlassEffectContainer(spacing: 2) {
                    HStack(spacing: 2) {
                        chartModeButton(index: 0, symbol: "chart.bar.fill", helpText: "Bar chart")
                        chartModeButton(index: 1, symbol: "chart.xyaxis.line", helpText: "Line chart")
                        chartModeButton(index: 2, symbol: "chart.line.uptrend.xyaxis", helpText: "Area chart")
                    }
                    .padding(2)
                    .glassEffect(.regular, in: Capsule())
                }
            }

            Chart(activeSeries.points) { point in
                if chartMode == 0 {
                    BarMark(
                        x: .value("Category", point.label),
                        y: .value(activeSeries.metricName, point.value)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: selectedPoint?.id == point.id
                                ? [accentColor, secondaryColor]
                                : [accentColor.opacity(selectedPoint == nil ? 0.88 : 0.40), secondaryColor.opacity(selectedPoint == nil ? 0.65 : 0.28)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .cornerRadius(6)
                } else {
                    if chartMode == 2 {
                        AreaMark(
                            x: .value("Category", point.label),
                            y: .value(activeSeries.metricName, point.value)
                        )
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [accentColor.opacity(0.32), secondaryColor.opacity(0.04)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    LineMark(
                        x: .value("Category", point.label),
                        y: .value(activeSeries.metricName, point.value)
                    )
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(LinearGradient(colors: [accentColor, secondaryColor], startPoint: .leading, endPoint: .trailing))

                    PointMark(
                        x: .value("Category", point.label),
                        y: .value(activeSeries.metricName, point.value)
                    )
                    .symbolSize(selectedPoint?.id == point.id ? 64 : 32)
                    .foregroundStyle(selectedPoint?.id == point.id ? secondaryColor : accentColor)
                }
            }
            .chartXSelection(value: $selectedLabel)
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel().font(.system(size: 9).monospacedDigit())
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().font(.system(size: 9))
                }
            }
            .frame(height: 152)
            .animation(.spring(response: 0.30, dampingFraction: 0.84), value: chartMode)
        }
        .padding(.top, 4)
    }

    private func chartModeButton(index: Int, symbol: String, helpText: String) -> some View {
        let isActive = chartMode == index
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                chartMode = index
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(isActive ? Color.white : Color.secondary)
                .frame(width: 22, height: 18)
                .background {
                    if isActive {
                        Capsule().fill(accentColor)
                    }
                }
        }
        .buttonStyle(.plain)
        .help(helpText)
    }
}

// MARK: - 4. Interactive Collapsible JSON Tree Inspector

struct StudioJSONNode: Identifiable, Sendable {
    enum ValueKind: Sendable {
        case object([StudioJSONNode])
        case array([StudioJSONNode])
        case string(String)
        case number(String)
        case bool(Bool)
        case null
    }

    let id: String
    let key: String
    let kind: ValueKind

    nonisolated static func parse(data: Data, maxTotalNodes: Int = 120) -> [StudioJSONNode] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var remaining = maxTotalNodes
        return buildChildren(from: obj, path: "root", budget: &remaining, depth: 0)
    }

    private nonisolated static func buildChildren(from any: Any, path: String, budget: inout Int, depth: Int) -> [StudioJSONNode] {
        guard budget > 0, depth < 5 else { return [] }
        if let dict = any as? [String: Any] {
            var nodes: [StudioJSONNode] = []
            for key in dict.keys.sorted() {
                guard budget > 0 else { break }
                budget -= 1
                let childPath = "\(path).\(key)"
                nodes.append(makeNode(key: key, value: dict[key] ?? NSNull(), path: childPath, budget: &budget, depth: depth + 1))
            }
            return nodes
        }
        if let arr = any as? [Any] {
            var nodes: [StudioJSONNode] = []
            for (idx, item) in arr.prefix(24).enumerated() {
                guard budget > 0 else { break }
                budget -= 1
                let childPath = "\(path)[\(idx)]"
                nodes.append(makeNode(key: "[\(idx)]", value: item, path: childPath, budget: &budget, depth: depth + 1))
            }
            return nodes
        }
        return []
    }

    private nonisolated static func makeNode(key: String, value: Any, path: String, budget: inout Int, depth: Int) -> StudioJSONNode {
        if let dict = value as? [String: Any] {
            return StudioJSONNode(id: path, key: key, kind: .object(buildChildren(from: dict, path: path, budget: &budget, depth: depth)))
        }
        if let arr = value as? [Any] {
            return StudioJSONNode(id: path, key: key, kind: .array(buildChildren(from: arr, path: path, budget: &budget, depth: depth)))
        }
        if let str = value as? String {
            return StudioJSONNode(id: path, key: key, kind: .string(str))
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return StudioJSONNode(id: path, key: key, kind: .bool(num.boolValue))
            }
            return StudioJSONNode(id: path, key: key, kind: .number(num.stringValue))
        }
        return StudioJSONNode(id: path, key: key, kind: .null)
    }
}

struct StudioJSONTreeRowView: View {
    let node: StudioJSONNode
    let accentColor: Color
    let depth: Int
    let onCopyValue: (String) -> Void

    @State private var isExpanded: Bool
    @State private var copied = false

    init(node: StudioJSONNode, accentColor: Color, depth: Int = 0, onCopyValue: @escaping (String) -> Void) {
        self.node = node
        self.accentColor = accentColor
        self.depth = depth
        self.onCopyValue = onCopyValue
        self._isExpanded = State(initialValue: depth == 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            switch node.kind {
            case .object(let children):
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Text(node.key)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("{\(children.count)}")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(accentColor.opacity(0.12), in: Capsule())
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(children) { child in
                            StudioJSONTreeRowView(node: child, accentColor: accentColor, depth: depth + 1, onCopyValue: onCopyValue)
                        }
                    }
                    .padding(.leading, 14)
                }

            case .array(let items):
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Text(node.key)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("[\(items.count)]")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.teal)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.teal.opacity(0.12), in: Capsule())
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(items) { child in
                            StudioJSONTreeRowView(node: child, accentColor: accentColor, depth: depth + 1, onCopyValue: onCopyValue)
                        }
                    }
                    .padding(.leading, 14)
                }

            case .string(let val):
                leafRow(valueDisplay: "\"\(val)\"", copyValue: val, valueColor: .green)
            case .number(let num):
                leafRow(valueDisplay: num, copyValue: num, valueColor: .orange)
            case .bool(let flag):
                leafRow(valueDisplay: flag ? "true" : "false", copyValue: flag ? "true" : "false", valueColor: .purple)
            case .null:
                leafRow(valueDisplay: "null", copyValue: "null", valueColor: .secondary)
            }
        }
    }

    private func leafRow(valueDisplay: String, copyValue: String, valueColor: Color) -> some View {
        Button {
            onCopyValue(copyValue)
            copied = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                copied = false
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(node.key)
                    .font(.system(.caption, design: .monospaced).weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(":")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Text(valueDisplay)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(valueColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if copied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.green)
                }
            }
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Tap to copy value")
    }
}

/// Searchable Liquid Glass JSON Tree container with live key/value filtering for structured outputs.
struct StudioJSONInspectorView: View {
    let nodes: [StudioJSONNode]
    let accentColor: Color
    let maxHeight: CGFloat
    let onCopyValue: (String) -> Void

    @State private var filterQuery = ""

    private var filteredNodes: [StudioJSONNode] {
        let q = filterQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nodes }
        return nodes.compactMap { Self.filterNode($0, query: q) }
    }

    private static func filterNode(_ node: StudioJSONNode, query: String) -> StudioJSONNode? {
        if node.key.lowercased().contains(query) { return node }
        switch node.kind {
        case .object(let children):
            let matched = children.compactMap { filterNode($0, query: query) }
            return matched.isEmpty ? nil : StudioJSONNode(id: node.id, key: node.key, kind: .object(matched))
        case .array(let items):
            let matched = items.compactMap { filterNode($0, query: query) }
            return matched.isEmpty ? nil : StudioJSONNode(id: node.id, key: node.key, kind: .array(matched))
        case .string(let s):
            return s.lowercased().contains(query) ? node : nil
        case .number(let n):
            return n.lowercased().contains(query) ? node : nil
        case .bool(let b):
            return (b ? "true" : "false").contains(query) ? node : nil
        case .null:
            return "null".contains(query) ? node : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if nodes.count >= 6 {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("Filter JSON keys or values…", text: $filterQuery)
                        .textFieldStyle(.plain)
                        .font(.caption)
                    if !filterQuery.isEmpty {
                        Button {
                            filterQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(.regular, in: Capsule())
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if filteredNodes.isEmpty {
                        Text("No matching fields")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(filteredNodes) { node in
                            StudioJSONTreeRowView(
                                node: node,
                                accentColor: accentColor,
                                onCopyValue: onCopyValue
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: maxHeight)
        }
    }
}

// MARK: - 5. Live Sandboxed WebKit HTML Preview (macOS + iOS/iPadOS)

#if os(macOS)
struct StudioLiveHTMLWebView: NSViewRepresentable {
    let htmlContent: String
    let baseURL: URL?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.loadHTMLString(htmlContent, baseURL: baseURL)
        context.coordinator.lastLoadedHTMLHash = htmlContent.hashValue
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let h = htmlContent.hashValue
        if context.coordinator.lastLoadedHTMLHash != h {
            context.coordinator.lastLoadedHTMLHash = h
            webView.loadHTMLString(htmlContent, baseURL: baseURL)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedHTMLHash: Int = 0
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationAction.navigationType == .other ? .allow : .cancel
        }
    }
}
#elseif os(iOS)
struct StudioLiveHTMLWebView: UIViewRepresentable {
    let htmlContent: String
    let baseURL: URL?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.loadHTMLString(htmlContent, baseURL: baseURL)
        context.coordinator.lastLoadedHTMLHash = htmlContent.hashValue
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let h = htmlContent.hashValue
        if context.coordinator.lastLoadedHTMLHash != h {
            context.coordinator.lastLoadedHTMLHash = h
            webView.loadHTMLString(htmlContent, baseURL: baseURL)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedHTMLHash: Int = 0
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationAction.navigationType == .other ? .allow : .cancel
        }
    }
}
#endif

// MARK: - 6. Smart Liquid Glass Visual Metrics Strip for AI & Diagnostic Text Outputs

struct StudioSmartTextVisualStrip: View {
    let textOutput: String
    let actionLabel: String
    let accentColor: Color
    let onCopyTag: (String) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copiedTag: String?
    @State private var checkedChecklistIndices: Set<Int> = []

    private var parsedChecklistItems: [String] {
        var items: [String] = []
        for rawLine in textOutput.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                let body = String(trimmed.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty {
                    items.append(body)
                    if items.count >= 8 { break }
                }
            }
        }
        return items
    }

    private struct SpectrumMetrics {
        let lufsText: String?
        let peakText: String?
        let lowPct: Double
        let midPct: Double
        let highPct: Double
    }

    private var parsedSpectrum: SpectrumMetrics? {
        let lower = textOutput.lowercased()
        guard lower.contains("lufs") || lower.contains("spectrum") || lower.contains("fft") || actionLabel.localizedCaseInsensitiveContains("Spectrum") else {
            return nil
        }
        func firstMatch(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = regex.firstMatch(in: textOutput, range: NSRange(location: 0, length: (textOutput as NSString).length)),
                  let r = Range(m.range(at: 1), in: textOutput) else { return nil }
            return String(textOutput[r])
        }
        let low = firstMatch(#"(?:low|bass|저음)[^0-9]*([0-9]+(?:\.[0-9]+)?)\s*%"#).flatMap(Double.init)
        let mid = firstMatch(#"(?:mid|중음)[^0-9]*([0-9]+(?:\.[0-9]+)?)\s*%"#).flatMap(Double.init)
        let high = firstMatch(#"(?:high|treble|고음)[^0-9]*([0-9]+(?:\.[0-9]+)?)\s*%"#).flatMap(Double.init)
        guard let l = low, let m = mid, let h = high else { return nil }
        let lufs = firstMatch(#"(-?[0-9]+(?:\.[0-9]+)?\s*LUFS)"#)
        let peak = firstMatch(#"(-?[0-9]+(?:\.[0-9]+)?\s*dBFS)"#)
        return SpectrumMetrics(lufsText: lufs, peakText: peak, lowPct: l, midPct: m, highPct: h)
    }

    private var parsedQualityScore: Int? {
        guard actionLabel.localizedCaseInsensitiveContains("Quality")
            || textOutput.localizedCaseInsensitiveContains("Aesthetics")
            || textOutput.contains("/100") else {
            return nil
        }
        guard let regex = try? NSRegularExpression(pattern: #"(\d{1,3})\s*/\s*100"#),
              let m = regex.firstMatch(in: textOutput, range: NSRange(location: 0, length: (textOutput as NSString).length)),
              let r = Range(m.range(at: 1), in: textOutput),
              let val = Int(textOutput[r]), val >= 0, val <= 100 else {
            return nil
        }
        return val
    }

    private struct ParsedChapter: Identifiable {
        let id: Int
        let timestamp: String
        let title: String
        var fullLine: String { "\(timestamp) \(title)" }
    }

    private var parsedChapters: [ParsedChapter] {
        guard let regex = try? NSRegularExpression(pattern: #"^(?:[-*•]\s*)?\[?(\d{1,2}:\d{2}(?::\d{2})?)\]?\s+(.{2,64})$"#) else {
            return []
        }
        var results: [ParsedChapter] = []
        for rawLine in textOutput.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.contains("-->") else { continue }
            let ns = trimmed as NSString
            if let m = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
               let tsRange = Range(m.range(at: 1), in: trimmed),
               let titleRange = Range(m.range(at: 2), in: trimmed) {
                let ts = String(trimmed[tsRange])
                let title = String(trimmed[titleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !title.isEmpty {
                    results.append(ParsedChapter(id: results.count, timestamp: ts, title: title))
                    if results.count >= 10 { break }
                }
            }
        }
        return results.count >= 2 ? results : []
    }

    private var parsedHashTags: [String] {
        guard let regex = try? NSRegularExpression(pattern: #"#[\p{L}\p{N}_-]{2,28}"#) else { return [] }
        let ns = textOutput as NSString
        let matches = regex.matches(in: textOutput, range: NSRange(location: 0, length: ns.length))
        var seen = Set<String>()
        return matches.compactMap { m -> String? in
            let tag = ns.substring(with: m.range)
            return seen.insert(tag.lowercased()).inserted ? tag : nil
        }.prefix(8).map { $0 }
    }

    private struct AuditBadges {
        let riskLevel: String?
        let riskColor: Color
        let riskCount: Int?
        let actionCount: Int?
        let diffCount: Int?
    }

    private var parsedAuditOrDiff: AuditBadges? {
        let ns = textOutput as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        func firstGroup(_ pattern: String) -> String? {
            guard let rx = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let m = rx.firstMatch(in: textOutput, range: fullRange),
                  let r = Range(m.range(at: 1), in: textOutput) else { return nil }
            return String(textOutput[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let level = firstGroup(#"\*\*(?:Risk Level|위험도|リスクレベル|风险等级|風險等級|Risikostufe|Nivel de riesgo|Niveau de risque|Livello di rischio|Nível de risco)\*\*:\s*([\p{L}]+)"#)
        let risks = firstGroup(#"\*\*(?:Risks|리스크|リスク|风险|風險|Risiken|Riesgos|Risques|Rischi|Riscos)\*\*:\s*(\d+)"#).flatMap(Int.init)
        let actions = firstGroup(#"\*\*(?:Actions|조치|アクション|行动|行動|Maßnahmen|Acciones|Azioni|Ações)\*\*:\s*(\d+)"#).flatMap(Int.init)
        let diffs = firstGroup(#"##\s+(?:Key Differences|주요 차이점|主な違い|主要差异|主要差異|Wichtige Unterschiede|Diferencias clave|Différences clés|Differenze principali|Principais diferenças)\s*\((\d+)\)"#).flatMap(Int.init)
        guard level != nil || risks != nil || actions != nil || diffs != nil else { return nil }
        let lowerLevel = (level ?? "").lowercased()
        let color: Color = (lowerLevel.contains("high") || lowerLevel.contains("높")) ? .red : ((lowerLevel.contains("med") || lowerLevel.contains("중")) ? .orange : .green)
        return AuditBadges(riskLevel: level, riskColor: color, riskCount: risks, actionCount: actions, diffCount: diffs)
    }

    private var parsedEmailDraft: (subject: String, body: String)? {
        let lines = textOutput.components(separatedBy: .newlines)
        guard let firstLine = lines.first?.trimmingCharacters(in: .whitespacesAndNewlines), !firstLine.isEmpty else {
            return nil
        }
        let stripped = firstLine.replacingOccurrences(of: "**", with: "")
        let prefixes = ["Subject:", "제목:", "件名:", "主题:", "主旨:", "Betreff:", "Asunto:", "Objet:", "Oggetto:", "Assunto:"]
        let lowerStripped = stripped.lowercased()
        guard let matchedPrefix = prefixes.first(where: { lowerStripped.hasPrefix($0.lowercased()) }) else {
            return nil
        }
        let subject = String(stripped.dropFirst(matchedPrefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty, !body.isEmpty else { return nil }
        return (subject, body)
    }

    var body: some View {
        if let draft = parsedEmailDraft {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            onCopyTag(draft.subject)
                            copiedTag = "__subject__"
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.5))
                                if copiedTag == "__subject__" { copiedTag = nil }
                            }
                        } label: {
                            Label(
                                copiedTag == "__subject__" ? String(localized: "Copied Subject") : String(localized: "Copy Subject"),
                                systemImage: copiedTag == "__subject__" ? "checkmark" : "envelope"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedTag == "__subject__" ? .green : accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button {
                            onCopyTag(draft.body)
                            copiedTag = "__body__"
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.5))
                                if copiedTag == "__body__" { copiedTag = nil }
                            }
                        } label: {
                            Label(
                                copiedTag == "__body__" ? String(localized: "Copied Body") : String(localized: "Copy Body"),
                                systemImage: copiedTag == "__body__" ? "checkmark" : "doc.on.doc"
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedTag == "__body__" ? .green : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .glassEffect(.regular.interactive(), in: Capsule())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                    .padding(.vertical, 2)
                }
            }
        } else if parsedAuditOrDiff != nil || !parsedChecklistItems.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let audit = parsedAuditOrDiff {
                    ScrollView(.horizontal, showsIndicators: false) {
                        GlassEffectContainer(spacing: 6) {
                            HStack(spacing: 6) {
                                if let level = audit.riskLevel {
                                    HStack(spacing: 5) {
                                        Circle().fill(audit.riskColor).frame(width: 6, height: 6)
                                        Text(level)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.primary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .glassEffect(.regular, in: Capsule())
                                }
                                if let r = audit.riskCount {
                                    Label("\(r) risks", systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(r > 0 ? .orange : .green)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .glassEffect(.regular, in: Capsule())
                                }
                                if let a = audit.actionCount {
                                    Label("\(a) actions", systemImage: "checklist")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .glassEffect(.regular, in: Capsule())
                                }
                                if let d = audit.diffCount {
                                    Label("\(d) differences", systemImage: "arrow.left.arrow.right")
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .glassEffect(.regular, in: Capsule())
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                if !parsedChecklistItems.isEmpty {
                    let items = parsedChecklistItems
                    let doneCount = checkedChecklistIndices.intersection(Set(0..<items.count)).count
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Label("\(doneCount)/\(items.count)", systemImage: "checklist.checked")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(doneCount == items.count ? .green : accentColor)
                            Spacer()
                            Button {
                                let remaining = items.enumerated()
                                    .filter { !checkedChecklistIndices.contains($0.offset) }
                                    .map { "- [ ] \($0.element)" }
                                let payload = remaining.isEmpty
                                    ? items.map { "- [x] \($0)" }.joined(separator: "\n")
                                    : remaining.joined(separator: "\n")
                                onCopyTag(payload)
                                copiedTag = "__tasks__"
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.4))
                                    if copiedTag == "__tasks__" { copiedTag = nil }
                                }
                            } label: {
                                Label(
                                    copiedTag == "__tasks__" ? String(localized: "Copied") : String(localized: "Copy Tasks"),
                                    systemImage: copiedTag == "__tasks__" ? "checkmark" : "doc.on.doc"
                                )
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(copiedTag == "__tasks__" ? .green : .secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                        }
                        ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                            let isChecked = checkedChecklistIndices.contains(idx)
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78)) {
                                    if isChecked {
                                        checkedChecklistIndices.remove(idx)
                                    } else {
                                        checkedChecklistIndices.insert(idx)
                                    }
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(isChecked ? .green : accentColor)
                                        .padding(.top, 1)
                                    Text(item)
                                        .font(.caption)
                                        .strikethrough(isChecked)
                                        .foregroundStyle(isChecked ? .secondary : .primary)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Color.primary.opacity(isChecked ? (colorScheme == .dark ? 0.04 : 0.02) : (colorScheme == .dark ? 0.08 : 0.04)),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                            }
                            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.005, pressedScale: 0.985))
                        }
                    }
                }
            }
        } else if let spec = parsedSpectrum {
            VStack(alignment: .leading, spacing: 8) {
                if spec.lufsText != nil || spec.peakText != nil {
                    HStack(spacing: 6) {
                        if let lufs = spec.lufsText {
                            Text(lufs)
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(accentColor)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                        }
                        if let peak = spec.peakText {
                            Text("Peak \(peak)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .glassEffect(.regular, in: Capsule())
                        }
                    }
                }
                HStack(spacing: 10) {
                    spectrumBandBar(title: "Low", percent: spec.lowPct, color: .pink)
                    spectrumBandBar(title: "Mid", percent: spec.midPct, color: accentColor)
                    spectrumBandBar(title: "High", percent: spec.highPct, color: .cyan)
                }
            }
            .padding(12)
            .background { LiquidGlassControlSurface(cornerRadius: 14) }
        } else if let score = parsedQualityScore {
            let ringColor: Color = score >= 75 ? .green : (score >= 50 ? .orange : .red)
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(ringColor.opacity(0.20), lineWidth: 4.5)
                    Circle()
                        .trim(from: 0, to: CGFloat(score) / 100.0)
                        .stroke(ringColor, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(score)")
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.primary)
                }
                .frame(width: 44, height: 44)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Vision Quality Score")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("\(score) / 100")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(ringColor)
                }
                Spacer(minLength: 4)
            }
            .padding(12)
            .background { LiquidGlassControlSurface(cornerRadius: 14) }
        } else if !parsedChapters.isEmpty {
            let allChaptersText = parsedChapters.map(\.fullLine).joined(separator: "\n")
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Chapters")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button {
                        onCopyTag(allChaptersText)
                        copiedTag = "__all_chapters__"
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.4))
                            if copiedTag == "__all_chapters__" { copiedTag = nil }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedTag == "__all_chapters__" ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9, weight: .semibold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(copiedTag == "__all_chapters__" ? "Copied" : "Copy Chapters")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(copiedTag == "__all_chapters__" ? Color.green : accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .glassEffect(.regular.interactive(), in: Capsule())
                    }
                    .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.96))
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(parsedChapters) { ch in
                                let isCopied = copiedTag == ch.fullLine
                                Button {
                                    onCopyTag(ch.fullLine)
                                    copiedTag = ch.fullLine
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(1.2))
                                        if copiedTag == ch.fullLine { copiedTag = nil }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(ch.timestamp)
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .foregroundStyle(isCopied ? Color.green : accentColor)
                                        Text(ch.title)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.96))
                                .help("Copy \(ch.fullLine)")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        } else if !parsedHashTags.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        ForEach(parsedHashTags, id: \.self) { tag in
                            Button {
                                onCopyTag(tag)
                                copiedTag = tag
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.2))
                                    if copiedTag == tag { copiedTag = nil }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if copiedTag == tag {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.green)
                                    }
                                    Text(tag)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(copiedTag == tag ? Color.green : accentColor)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .glassEffect(.regular.interactive(), in: Capsule())
                            }
                            .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.03, pressedScale: 0.96))
                            .help("Copy \(tag)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func spectrumBandBar(title: String, percent: Double, color: Color) -> some View {
        let clamped = min(max(percent, 0), 100)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(Int(clamped.rounded()))%")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08))
                    Capsule().fill(color.gradient)
                        .frame(width: max(4, geo.size.width * (clamped / 100.0)))
                }
            }
            .frame(height: 5)
        }
    }
}

// MARK: - 7. ZIP File-Type Composition Bar

struct StudioZIPCompositionBar: View {
    let summary: [(ext: String, count: Int)]
    let accentColor: Color

    private static let palette: [Color] = [
        Color(red: 0.16, green: 0.56, blue: 0.96),
        Color(red: 0.92, green: 0.40, blue: 0.22),
        Color(red: 0.18, green: 0.68, blue: 0.54),
        Color(red: 0.56, green: 0.42, blue: 0.92)
    ]

    var body: some View {
        let total = max(1, summary.map(\.count).reduce(0, +))
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(summary.enumerated()), id: \.offset) { idx, item in
                    let frac = CGFloat(item.count) / CGFloat(total)
                    Capsule()
                        .fill(Self.palette[idx % Self.palette.count].opacity(0.85))
                        .frame(width: max(6, (geo.size.width - CGFloat(max(summary.count - 1, 0)) * 2) * frac))
                }
            }
        }
        .frame(height: 4)
    }
}

// MARK: - 8. Multi-Image Interactive Liquid Glass Showcase Carousel

struct StudioMultiImageShowcaseCarousel: View {
    let files: [StudioOutputFile]
    let isCompact: Bool
    let accentColor: Color
    let onPreview: (StudioOutputFile) -> Void
    let onExport: (StudioOutputFile) -> Void
    let onCopyImage: (StudioOutputFile) -> Void
    let onContinueInStudio: (StudioOutputFile) -> Void
    var onActiveAccentChanged: ((Color?, Color?) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedIndex: Int = 0
    @State private var activeHeroImage: CGImage?
    @State private var activeHasAlpha = false
    @State private var alphaBackdrop = 0
    @State private var copiedCurrent = false
    @State private var isSideBySideCompare = false

    private var activeAspectBadge: String? {
        guard let img = activeHeroImage, img.width > 0, img.height > 0 else { return nil }
        let ratio = Double(img.width) / Double(img.height)
        let known: [(String, Double)] = [
            ("1:1", 1.0), ("4:5", 0.8), ("9:16", 9.0 / 16.0), ("16:9", 16.0 / 9.0),
            ("4:3", 4.0 / 3.0), ("3:4", 0.75), ("3:2", 1.5), ("2:3", 2.0 / 3.0)
        ]
        if let match = known.first(where: { abs($0.1 - ratio) < 0.035 }) {
            return match.0
        }
        return "\(img.width)×\(img.height)"
    }

    private var currentFile: StudioOutputFile? {
        guard !files.isEmpty else { return nil }
        let safeIdx = max(0, min(selectedIndex, files.count - 1))
        return files[safeIdx]
    }

    var body: some View {
        if let file = currentFile {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    if activeHasAlpha {
                        if alphaBackdrop == 1 {
                            Color.white
                        } else if alphaBackdrop == 2 {
                            Color(white: 0.11)
                        } else {
                            Canvas { ctx, size in
                                let sq: CGFloat = 10
                                let light = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
                                let dark = colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.015)
                                let cols = Int(ceil(size.width / sq))
                                let rows = Int(ceil(size.height / sq))
                                for r in 0..<rows {
                                    for c in 0..<cols {
                                        ctx.fill(Path(CGRect(x: CGFloat(c) * sq, y: CGFloat(r) * sq, width: sq, height: sq)),
                                                 with: .color((r + c).isMultiple(of: 2) ? light : dark))
                                    }
                                }
                            }
                        }
                    } else {
                        Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.035)
                    }

                    if isSideBySideCompare && files.count >= 2 {
                        let compareIndices: [Int] = selectedIndex == 0 ? [0, 1] : [0, min(selectedIndex, files.count - 1)]
                        HStack(spacing: 6) {
                            ForEach(compareIndices, id: \.self) { idx in
                                let item = files[idx]
                                Button {
                                    onPreview(item)
                                } label: {
                                    StudioMiniOutputThumb(
                                        url: item.url,
                                        size: CGSize(width: 240, height: 220),
                                        accentColor: accentColor
                                    )
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .overlay(alignment: .bottomLeading) {
                                        Text("#\(idx + 1)")
                                            .font(.system(size: 9, weight: .bold).monospacedDigit())
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 2)
                                            .glassEffect(.regular, in: Capsule())
                                            .padding(6)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(6)
                    } else {
                        Button {
                            onPreview(file)
                        } label: {
                            if let activeHeroImage {
                                Image(decorative: activeHeroImage, scale: displayScale)
                                    .resizable()
                                    .scaledToFit()
                                    .padding(activeHasAlpha ? 10 : 0)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                Image(systemName: "photo.fill")
                                    .font(.system(size: 32, weight: .medium))
                                    .foregroundStyle(accentColor.opacity(0.7))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: isCompact ? 196 : 232)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 1)
                }
                .overlay(alignment: .bottomLeading) {
                    if !isSideBySideCompare {
                        HStack(spacing: 5) {
                            if let ratio = activeAspectBadge {
                                Text(ratio)
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                            }
                            Text("\(selectedIndex + 1) / \(files.count) · \(file.filename)")
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .glassEffect(.regular, in: Capsule())
                        .padding(10)
                        .frame(maxWidth: isCompact ? 240 : 340, alignment: .leading)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    GlassEffectContainer(spacing: 6) {
                        HStack(spacing: 6) {
                            if files.count >= 2 {
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                        isSideBySideCompare.toggle()
                                    }
                                } label: {
                                    Image(systemName: isSideBySideCompare ? "rectangle" : "rectangle.split.2x1")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(isSideBySideCompare ? accentColor : .primary)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                                .help(isSideBySideCompare ? "Single view" : "Side-by-side compare")
                            }
                            if activeHasAlpha {
                                Button {
                                    alphaBackdrop = (alphaBackdrop + 1) % 3
                                } label: {
                                    Image(systemName: alphaBackdrop == 0 ? "checkerboard.rectangle" : (alphaBackdrop == 1 ? "sun.max.fill" : "moon.fill"))
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .frame(width: 28, height: 28)
                                        .glassEffect(.regular.interactive(), in: Circle())
                                }
                                .buttonStyle(TactileGlassButtonStyle())
                            }
                            Button {
                                onCopyImage(file)
                                copiedCurrent = true
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.2))
                                    copiedCurrent = false
                                }
                            } label: {
                                Image(systemName: copiedCurrent ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(copiedCurrent ? Color.green : Color.primary)
                                    .contentTransition(.symbolEffect(.replace))
                                    .frame(width: 28, height: 28)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Copy selected image")

                            Button {
                                onExport(file)
                            } label: {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 28, height: 28)
                                    .glassEffect(.regular.interactive(), in: Circle())
                            }
                            .buttonStyle(TactileGlassButtonStyle())
                            .help("Save selected image")
                        }
                    }
                    .padding(10)
                }
                .overlay(alignment: .leading) {
                    if files.count >= 2 && selectedIndex > 0 {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                                selectedIndex -= 1
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .padding(.leading, 10)
                    }
                }
                .overlay(alignment: .trailing) {
                    if files.count >= 2 && selectedIndex + 1 < files.count {
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.84)) {
                                selectedIndex += 1
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 28, height: 28)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                        .padding(.trailing, 10)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onEnded { value in
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            if value.translation.width < -24, selectedIndex + 1 < files.count {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                    selectedIndex += 1
                                }
                            } else if value.translation.width > 24, selectedIndex > 0 {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.84)) {
                                    selectedIndex -= 1
                                }
                            }
                        }
                )
                .draggable(file.url)

                // Interactive Liquid Glass filmstrip thumbnails
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(files.enumerated()), id: \.element.id) { idx, item in
                            let isSelected = idx == selectedIndex
                            Button {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                                    selectedIndex = idx
                                }
                            } label: {
                                StudioMiniOutputThumb(url: item.url, size: CGSize(width: 56, height: 42), accentColor: accentColor)
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(
                                                isSelected ? accentColor : Color.primary.opacity(0.10),
                                                lineWidth: isSelected ? 2 : 0.75
                                            )
                                    }
                                    .scaleEffect(isSelected ? 1.04 : 0.96)
                                    .opacity(isSelected ? 1.0 : 0.74)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { onPreview(item) } label: { Label("Quick Look", systemImage: "eye") }
                                Button { onExport(item) } label: { Label("Save", systemImage: "square.and.arrow.down") }
                                Button { onCopyImage(item) } label: { Label("Copy Image", systemImage: "doc.on.doc") }
                                Button { onContinueInStudio(item) } label: { Label("Continue in Studio", systemImage: "arrow.uturn.up") }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: selectedIndex)
            #endif
            .task(id: file.url) {
                let targetURL = file.url
                let scale = max(displayScale, 2)
                let alpha: Bool = await Task.detached(priority: .utility) {
                    guard let src = CGImageSourceCreateWithURL(targetURL as CFURL, nil),
                          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
                        return false
                    }
                    return (props[kCGImagePropertyHasAlpha] as? Bool) == true
                }.value
                activeHasAlpha = alpha
                let loadedImg: CGImage?
                if let cached = QuickLookThumbnailProviderService.shared.cachedThumbnail(
                    for: targetURL,
                    size: CGSize(width: 640, height: 400),
                    scale: scale
                ) {
                    loadedImg = cached
                } else {
                    loadedImg = await QuickLookThumbnailProviderService.shared.makeThumbnail(
                        for: targetURL,
                        size: CGSize(width: 640, height: 400),
                        scale: scale
                    )
                }
                activeHeroImage = loadedImg
                if let img = loadedImg, let onActiveAccentChanged {
                    let swatches = await Task.detached(priority: .utility) {
                        Self.sampleCarouselSwatches(from: img)
                    }.value
                    if let first = swatches.first {
                        let primary = Color(red: first.r, green: first.g, blue: first.b)
                        let secondary = swatches.dropFirst().first.map { Color(red: $0.r, green: $0.g, blue: $0.b) }
                        onActiveAccentChanged(primary, secondary)
                    }
                }
            }
        }
    }

    private nonisolated static func sampleCarouselSwatches(from cgImage: CGImage) -> [(r: Double, g: Double, b: Double)] {
        let side = 20
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return [] }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var buckets: [Int: (count: Int, rSum: Int, gSum: Int, bSum: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            guard pixels[i + 3] >= 180 else { continue }
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = ((r >> 5) << 6) | ((g >> 5) << 3) | (b >> 5)
            var e = buckets[key] ?? (0, 0, 0, 0)
            e.count += 1; e.rSum += r; e.gSum += g; e.bSum += b
            buckets[key] = e
        }
        var picked: [(r: Double, g: Double, b: Double)] = []
        for e in buckets.values.sorted(by: { $0.count > $1.count }) {
            guard e.count > 0 else { continue }
            let r = Double(e.rSum / e.count) / 255.0
            let g = Double(e.gSum / e.count) / 255.0
            let b = Double(e.bSum / e.count) / 255.0
            let chroma = max(r, max(g, b)) - min(r, min(g, b))
            if chroma < 0.08 && !picked.isEmpty { continue }
            picked.append((r, g, b))
            if picked.count >= 2 { break }
        }
        return picked
    }
}

private struct StudioMiniOutputThumb: View {
    let url: URL
    let size: CGSize
    let accentColor: Color

    @Environment(\.displayScale) private var displayScale
    @State private var thumb: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(accentColor.opacity(0.10))
            if let thumb {
                Image(decorative: thumb, scale: displayScale)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.caption2)
                    .foregroundStyle(accentColor.opacity(0.6))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .task(id: url) {
            let s = max(displayScale, 2)
            if let cached = QuickLookThumbnailProviderService.shared.cachedThumbnail(for: url, size: size, scale: s) {
                thumb = cached
            } else {
                thumb = await QuickLookThumbnailProviderService.shared.makeThumbnail(for: url, size: size, scale: s)
            }
        }
    }
}

// MARK: - 9. Interactive Liquid Glass PDF Page Jump Rail

struct StudioPDFPageThumbRail: View {
    let pageCount: Int
    @Binding var selectedIndex: Int
    let matchedIndices: [Int]
    let accentColor: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if pageCount >= 2 {
            let visibleCount = min(pageCount, 16)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    GlassEffectContainer(spacing: 4) {
                        HStack(spacing: 4) {
                            ForEach(0..<visibleCount, id: \.self) { idx in
                                let isSelected = idx == selectedIndex
                                let isMatch = matchedIndices.contains(idx)
                                Button {
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82)) {
                                        selectedIndex = idx
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        if isMatch {
                                            Circle()
                                                .fill(isSelected ? Color.white : Color.yellow)
                                                .frame(width: 4, height: 4)
                                        }
                                        Text("\(idx + 1)")
                                            .font(.system(size: 10, weight: isSelected ? .bold : .medium).monospacedDigit())
                                            .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                    }
                                    .padding(.horizontal, isSelected ? 9 : 7)
                                    .frame(height: 22)
                                    .background {
                                        if isSelected {
                                            Capsule().fill(accentColor)
                                        }
                                    }
                                    .glassEffect(.regular.interactive(), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .id(idx)
                            }
                            if pageCount > visibleCount {
                                Text("+\(pageCount - visibleCount)")
                                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .padding(.horizontal, 5)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
                .onChange(of: selectedIndex) { _, newIdx in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo(newIdx, anchor: .center)
                    }
                }
            }
        }
    }
}

// MARK: - 10. Compact Multi-Audio Liquid Glass Mini-Player Bar

struct StudioMultiAudioPlayerBar: View {
    let trackTitle: String
    let trackIndex: Int
    let totalTracks: Int
    let isPlaying: Bool
    let currentTime: Double
    let duration: Double
    let accentColor: Color
    let onTogglePlay: () -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onSeekFraction: (Double) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let progress = duration > 0 ? min(max(currentTime / duration, 0), 1) : 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                    .symbolEffect(.variableColor.iterative, isActive: isPlaying)

                Text(trackTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 4)

                Text("\(trackIndex + 1) / \(totalTracks)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                GlassEffectContainer(spacing: 4) {
                    HStack(spacing: 4) {
                        Button(action: onPrevious) {
                            Image(systemName: "backward.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 24, height: 24)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button(action: onTogglePlay) {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .contentTransition(.symbolEffect(.replace))
                                .frame(width: 26, height: 26)
                                .background(accentColor, in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())

                        Button(action: onNext) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 24, height: 24)
                                .glassEffect(.regular.interactive(), in: Circle())
                        }
                        .buttonStyle(TactileGlassButtonStyle())
                    }
                }
            }

            HStack(spacing: 8) {
                Text(Self.formatClock(currentTime))
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)

                GeometryReader { geo in
                    let w = max(geo.size.width, 1)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10))
                            .frame(height: 4)
                        Capsule()
                            .fill(accentColor)
                            .frame(width: max(4, w * progress), height: 4)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                onSeekFraction(min(max(val.location.x / w, 0), 1))
                            }
                    )
                }
                .frame(height: 14)

                Text(Self.formatClock(duration))
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            LiquidGlassControlSurface(cornerRadius: 14, accentTint: accentColor)
        }
    }

    private static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - 11. Interactive Liquid Glass PDF Multi-Page Thumbnail Grid

struct StudioPDFThumbnailGridView: View {
    let pdfURL: URL
    let pageCount: Int
    @Binding var selectedIndex: Int
    let accentColor: Color
    let onDismissGrid: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale
    @State private var thumbs: [Int: CGImage] = [:]

    private var visibleCount: Int { min(pageCount, 12) }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 68), spacing: 8)], spacing: 8) {
            ForEach(0..<visibleCount, id: \.self) { idx in
                let isSelected = idx == selectedIndex
                Button {
                    selectedIndex = idx
                    onDismissGrid()
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05))
                            if let img = thumbs[idx] {
                                Image(decorative: img, scale: displayScale)
                                    .resizable()
                                    .scaledToFit()
                                    .padding(3)
                            } else {
                                Text("\(idx + 1)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .frame(height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isSelected ? accentColor : Color.primary.opacity(0.10), lineWidth: isSelected ? 2 : 0.75)
                        }

                        Text("\(idx + 1)")
                            .font(.system(size: 10, weight: isSelected ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? accentColor : .secondary)
                    }
                }
                .buttonStyle(TactileGlassButtonStyle(hoverScale: 1.04, pressedScale: 0.96))
            }
        }
        .padding(.top, 4)
        .task(id: pdfURL) {
            let url = pdfURL
            let limit = visibleCount
            let rendered: [Int: CGImage] = await Task.detached(priority: .utility) {
                guard let doc = PDFDocument(url: url) else { return [:] }
                var map: [Int: CGImage] = [:]
                for i in 0..<min(doc.pageCount, limit) {
                    if Task.isCancelled { break }
                    guard let page = doc.page(at: i) else { continue }
                    let bounds = page.bounds(for: .mediaBox)
                    guard bounds.width > 0, bounds.height > 0 else { continue }
                    let scale: CGFloat = 150.0 / max(bounds.width, bounds.height)
                    let w = max(1, Int((bounds.width * scale).rounded()))
                    let h = max(1, Int((bounds.height * scale).rounded()))
                    guard let ctx = CGContext(
                        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    ) else { continue }
                    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    ctx.scaleBy(x: CGFloat(w) / bounds.width, y: CGFloat(h) / bounds.height)
                    ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
                    page.draw(with: .mediaBox, to: ctx)
                    if let cg = ctx.makeImage() { map[i] = cg }
                }
                return map
            }.value
            thumbs = rendered
        }
    }
}
