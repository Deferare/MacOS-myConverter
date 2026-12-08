import Accelerate
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - Studio Zenith Engine Errors

nonisolated enum StudioZenithEngineError: LocalizedError, Sendable {
    case lottieBuildFailed
    case materialXBuildFailed
    case cadDXFFailed
    case graphqlBuildFailed
    case metalShaderFailed

    var errorDescription: String? {
        switch self {
        case .lottieBuildFailed:
            String(localized: "Unable to create or parse the Lottie vector animation.")
        case .materialXBuildFailed:
            String(localized: "Unable to synthesize or inspect the MaterialX 3D PBR material.")
        case .cadDXFFailed:
            String(localized: "Unable to parse or generate the CAD DXF blueprint.")
        case .graphqlBuildFailed:
            String(localized: "Unable to synthesize or parse the GraphQL schema.")
        case .metalShaderFailed:
            String(localized: "Unable to generate or inspect the Apple Metal shader.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioZenithEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Lottie Data Model (.lottie.json)

nonisolated struct StudioLottieLayerSummary: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let shapeKind: String // "ellipse", "rect", "polystar", "path"
    let fillHex: String
    let strokeHex: String?
    let radius: Double
    let phaseOffset: Double
}

nonisolated struct StudioLottieDocument: Sendable {
    let name: String
    let width: Double
    let height: Double
    let frameRate: Double
    let inPoint: Double
    let outPoint: Double
    let presetStyle: String // "pulseOrb", "spinnerRing", "checkmarkBurst", "equalizerWave", "orbitingNodes"
    let paletteHexes: [String]
    let layers: [StudioLottieLayerSummary]

    var durationSeconds: Double {
        guard frameRate > 0 else { return 2.0 }
        return max(0.4, (outPoint - inPoint) / frameRate)
    }
}

// MARK: - 2. MaterialX 3D PBR Data Model (.mtlx)

nonisolated struct StudioMaterialXDocument: Sendable {
    let name: String
    let category: String // "metal", "glass", "ceramic", "stone", "wood", "fabric"
    let baseColorHex: String
    let secondaryColorHex: String
    let metalness: Double
    let roughness: Double
    let coat: Double
    let ior: Double
    let bumpDepth: Double
    let transmission: Double
}

// MARK: - 3. CAD 2D Blueprint Data Model (.dxf)

nonisolated enum StudioDXFEntity: Identifiable, Sendable {
    case line(id: Int, layer: String, x1: Double, y1: Double, x2: Double, y2: Double)
    case circle(id: Int, layer: String, cx: Double, cy: Double, radius: Double)
    case polyline(id: Int, layer: String, points: [(Double, Double)], closed: Bool)
    case text(id: Int, layer: String, x: Double, y: Double, content: String, height: Double)

    var id: Int {
        switch self {
        case .line(let id, _, _, _, _, _): return id
        case .circle(let id, _, _, _, _): return id
        case .polyline(let id, _, _, _): return id
        case .text(let id, _, _, _, _, _): return id
        }
    }

    var layerName: String {
        switch self {
        case .line(_, let l, _, _, _, _): return l
        case .circle(_, let l, _, _, _): return l
        case .polyline(_, let l, _, _): return l
        case .text(_, let l, _, _, _, _): return l
        }
    }
}

nonisolated struct StudioDXFDocument: Sendable {
    let entities: [StudioDXFEntity]
    let layers: [String]
    let minX: Double
    let maxX: Double
    let minY: Double
    let maxY: Double

    var widthMM: Double { max(1, maxX - minX) }
    var heightMM: Double { max(1, maxY - minY) }
}

// MARK: - 4. GraphQL SDL Data Model (.graphql / .gql)

nonisolated struct StudioGraphQLField: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let args: String?
    let returnType: String
    let isNonNull: Bool
    let isList: Bool
}

nonisolated struct StudioGraphQLTypeDef: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String // "type", "input", "enum", "interface"
    let name: String
    let fields: [StudioGraphQLField]
    let enumValues: [String]
}

nonisolated struct StudioGraphQLSchema: Sendable {
    let types: [StudioGraphQLTypeDef]
}

// MARK: - 5. Apple Metal Shader Data Model (.metal / .glsl)

nonisolated struct StudioMetalShaderDocument: Sendable {
    let title: String
    let functionName: String
    let visualMode: String // "aurora", "liquidGlass", "hologram", "ripple", "scanline", "plasma"
    let primaryHex: String
    let secondaryHex: String
    let accentHex: String
    let sourceCode: String
    let swiftUISnippet: String
}

// MARK: - Studio Zenith Apple Engines

nonisolated enum StudioZenithAppleEngines {

    // MARK: - Shared Helpers

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioZenith" : String(cleaned.prefix(44))
        let unique = "\(safeBase)_\(UUID().uuidString.prefix(6)).\(ext)"
        return FileManager.default.temporaryDirectory.appendingPathComponent(unique)
    }

    private static func makeOutputFile(url: URL, displayFilename: String) -> StudioOutputFile {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        return StudioOutputFile(
            url: url,
            filename: displayFilename,
            sizeBytes: size,
            fileExtension: url.pathExtension.lowercased()
        )
    }

    private static func extractDominantHexPalette(from imageURL: URL, count: Int = 4) -> [String] {
        guard let src = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return []
        }
        let side = 24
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
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var buckets: [Int: (r: Int, g: Int, b: Int, n: Int)] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            if pixels[i + 3] < 140 { continue }
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            let key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4)
            var cur = buckets[key] ?? (0, 0, 0, 0)
            cur.r += r; cur.g += g; cur.b += b; cur.n += 1
            buckets[key] = cur
        }
        let sorted = buckets.values.sorted { $0.n > $1.n }
        var picked: [(Int, Int, Int)] = []
        for entry in sorted {
            let avg = (entry.r / entry.n, entry.g / entry.n, entry.b / entry.n)
            let tooClose = picked.contains { p in
                abs(p.0 - avg.0) + abs(p.1 - avg.1) + abs(p.2 - avg.2) < 68
            }
            if !tooClose {
                picked.append(avg)
                if picked.count >= count { break }
            }
        }
        return picked.map { String(format: "#%02X%02X%02X", $0.0, $0.1, $0.2) }
    }

    private static func hexToNormalizedRGB(_ hex: String) -> [Double] {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return [0.22, 0.56, 0.98] }
        return [
            Double((val >> 16) & 0xFF) / 255.0,
            Double((val >> 8) & 0xFF) / 255.0,
            Double(val & 0xFF) / 255.0
        ]
    }

    private static func normalizedRGBToHex(_ arr: [Double]) -> String {
        guard arr.count >= 3 else { return "#3B82F6" }
        let scale: Double = (arr[0] <= 1.0 && arr[1] <= 1.0 && arr[2] <= 1.0) ? 255.0 : 1.0
        let r = max(0, min(255, Int((arr[0] * scale).rounded())))
        let g = max(0, min(255, Int((arr[1] * scale).rounded())))
        let b = max(0, min(255, Int((arr[2] * scale).rounded())))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    // MARK: - 1. Lottie Vector Animation Studio (.lottie.json)

    static func parseLottieAnimation(from data: Data) -> StudioLottieDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let w = (root["w"] as? NSNumber)?.doubleValue,
              let h = (root["h"] as? NSNumber)?.doubleValue,
              let fr = (root["fr"] as? NSNumber)?.doubleValue else {
            return nil
        }
        let ip = (root["ip"] as? NSNumber)?.doubleValue ?? 0
        let op = (root["op"] as? NSNumber)?.doubleValue ?? max(60, fr * 2)
        let name = (root["nm"] as? String) ?? "Studio Lottie"
        let meta = root["meta"] as? [String: Any]
        let preset = (meta?["studioPreset"] as? String) ?? inferLottiePreset(name: name)
        var palette = (meta?["studioPalette"] as? [String]) ?? []

        var parsedLayers: [StudioLottieLayerSummary] = []
        if let rawLayers = root["layers"] as? [[String: Any]] {
            for (idx, layer) in rawLayers.prefix(16).enumerated() {
                let nm = (layer["nm"] as? String) ?? "Layer \(idx + 1)"
                var fillHex = palette.indices.contains(idx % max(1, palette.count)) ? palette[idx % max(1, palette.count)] : "#38BDF8"
                var strokeHex: String?
                var kind = "ellipse"
                if let shapes = layer["shapes"] as? [[String: Any]] {
                    for sh in shapes {
                        let ty = (sh["ty"] as? String) ?? ""
                        if ty == "rc" { kind = "rect" }
                        else if ty == "sr" { kind = "polystar" }
                        else if ty == "sh" { kind = "path" }
                        else if ty == "fl", let c = sh["c"] as? [String: Any], let k = c["k"] as? [Double] {
                            fillHex = normalizedRGBToHex(k)
                            if !palette.contains(fillHex) { palette.append(fillHex) }
                        } else if ty == "st", let c = sh["c"] as? [String: Any], let k = c["k"] as? [Double] {
                            strokeHex = normalizedRGBToHex(k)
                            if let sHex = strokeHex, !palette.contains(sHex) { palette.append(sHex) }
                        } else if ty == "gr", let items = sh["it"] as? [[String: Any]] {
                            for sub in items {
                                let subTy = (sub["ty"] as? String) ?? ""
                                if subTy == "rc" { kind = "rect" }
                                else if subTy == "fl", let c = sub["c"] as? [String: Any], let k = c["k"] as? [Double] {
                                    fillHex = normalizedRGBToHex(k)
                                    if !palette.contains(fillHex) { palette.append(fillHex) }
                                } else if subTy == "st", let c = sub["c"] as? [String: Any], let k = c["k"] as? [Double] {
                                    strokeHex = normalizedRGBToHex(k)
                                    if let sHex = strokeHex, !palette.contains(sHex) { palette.append(sHex) }
                                }
                            }
                        }
                    }
                }
                parsedLayers.append(
                    StudioLottieLayerSummary(
                        id: idx,
                        name: nm,
                        shapeKind: kind,
                        fillHex: fillHex,
                        strokeHex: strokeHex,
                        radius: Double(32 + idx * 14),
                        phaseOffset: Double(idx) * 0.22
                    )
                )
            }
        }
        if palette.isEmpty {
            palette = ["#38BDF8", "#818CF8", "#F472B6"]
        }
        return StudioLottieDocument(
            name: name,
            width: w,
            height: h,
            frameRate: fr,
            inPoint: ip,
            outPoint: op,
            presetStyle: preset,
            paletteHexes: Array(palette.prefix(5)),
            layers: parsedLayers
        )
    }

    private static func inferLottiePreset(name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("check") || lower.contains("success") || lower.contains("완료") || lower.contains("체크") {
            return "checkmarkBurst"
        }
        if lower.contains("equalizer") || lower.contains("wave") || lower.contains("audio") || lower.contains("파형") || lower.contains("이퀄라이저") {
            return "equalizerWave"
        }
        if lower.contains("spin") || lower.contains("load") || lower.contains("로딩") || lower.contains("스피너") {
            return "spinnerRing"
        }
        if lower.contains("orbit") || lower.contains("atom") || lower.contains("planet") || lower.contains("궤도") {
            return "orbitingNodes"
        }
        return "pulseOrb"
    }

    static func createOrCustomizeLottieAnimation(
        _ files: [URL],
        preset: String?,
        fps: Int,
        primaryHex: String?,
        promptTopic: String?
    ) async throws -> StudioZenithEngineResult {
        // If user attached an existing .lottie.json and just wants to inspect or adjust FPS
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".lottie.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseLottieAnimation(from: data),
           primaryHex == nil && preset == nil {
            return StudioZenithEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Lottie \(Int(doc.width))×\(Int(doc.height)) · \(Int(doc.frameRate)) fps · \(String(format: "%.1fs", doc.durationSeconds)) · \(doc.layers.count) layers"),
                companionText: nil
            )
        }

        let resolvedPreset = preset ?? inferLottiePreset(name: promptTopic ?? "Liquid Glass Pulse")
        var palette: [String] = []
        if let primaryHex, !primaryHex.isEmpty {
            palette.append(primaryHex)
        }
        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }) {
            palette.append(contentsOf: extractDominantHexPalette(from: imgURL, count: 4))
        }
        if palette.count < 3 {
            let defaults: [String]
            switch resolvedPreset {
            case "checkmarkBurst": defaults = ["#10B981", "#34D399", "#06B6D4"]
            case "equalizerWave": defaults = ["#EC4899", "#8B5CF6", "#38BDF8"]
            case "spinnerRing": defaults = ["#3B82F6", "#06B6D4", "#818CF8"]
            case "orbitingNodes": defaults = ["#6366F1", "#38BDF8", "#F472B6"]
            default: defaults = ["#38BDF8", "#6366F1", "#EC4899"]
            }
            for c in defaults where !palette.contains(c) { palette.append(c) }
        }
        palette = Array(palette.prefix(4))

        let resolvedFPS = max(24, min(120, fps))
        let totalFrames = resolvedFPS * 2 // crisp 2-second seamless loop
        let title = (promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? String(promptTopic!.prefix(36))
            : "Studio \(resolvedPreset.capitalized)"

        // Build valid Bodymovin v5.9.6 vector layers
        var layers: [[String: Any]] = []
        let layerCount = resolvedPreset == "equalizerWave" ? 5 : 4
        for idx in 0..<layerCount {
            let hex = palette[idx % palette.count]
            let rgb = hexToNormalizedRGB(hex)
            let isStroke = (resolvedPreset == "spinnerRing" || resolvedPreset == "orbitingNodes") && idx > 0
            let shapeSize = Double(110 + idx * 44)
            let shapeItem: [String: Any] = resolvedPreset == "equalizerWave"
                ? [
                    "ty": "rc",
                    "nm": "Bar \(idx + 1)",
                    "p": ["a": 0, "k": [Double(idx - 2) * 48.0, 0.0]],
                    "s": ["a": 0, "k": [28.0, 120.0 + Double((idx % 2) * 44)]],
                    "r": ["a": 0, "k": 14.0]
                ]
                : [
                    "ty": "el",
                    "nm": "Orb \(idx + 1)",
                    "p": ["a": 0, "k": [0.0, 0.0]],
                    "s": ["a": 0, "k": [shapeSize, shapeSize]]
                ]
            let paintItem: [String: Any] = isStroke
                ? [
                    "ty": "st",
                    "nm": "Stroke",
                    "c": ["a": 0, "k": [rgb[0], rgb[1], rgb[2], 1.0]],
                    "o": ["a": 0, "k": 85],
                    "w": ["a": 0, "k": 10]
                ]
                : [
                    "ty": "fl",
                    "nm": "Fill",
                    "c": ["a": 0, "k": [rgb[0], rgb[1], rgb[2], 1.0]],
                    "o": ["a": 0, "k": max(35, 92 - idx * 14)]
                ]

            let layerDict: [String: Any] = [
                "ddd": 0,
                "ind": idx + 1,
                "ty": 4,
                "nm": "\(resolvedPreset)_\(idx + 1)",
                "sr": 1,
                "ks": [
                    "o": ["a": 0, "k": 100],
                    "r": [
                        "a": 1,
                        "k": [
                            ["t": 0, "s": [0]],
                            ["t": totalFrames, "s": [idx.isMultiple(of: 2) ? 360 : -360]]
                        ]
                    ],
                    "p": ["a": 0, "k": [256.0, 256.0, 0.0]],
                    "a": ["a": 0, "k": [0.0, 0.0, 0.0]],
                    "s": [
                        "a": 1,
                        "k": [
                            ["t": 0, "s": [88.0, 88.0, 100.0]],
                            ["t": totalFrames / 2, "s": [108.0, 108.0, 100.0]],
                            ["t": totalFrames, "s": [88.0, 88.0, 100.0]]
                        ]
                    ]
                ],
                "ip": 0,
                "op": totalFrames,
                "st": 0,
                "shapes": [
                    [
                        "ty": "gr",
                        "nm": "Group \(idx + 1)",
                        "it": [shapeItem, paintItem]
                    ]
                ]
            ]
            layers.append(layerDict)
        }

        let lottiePayload: [String: Any] = [
            "v": "5.9.6",
            "fr": resolvedFPS,
            "ip": 0,
            "op": totalFrames,
            "w": 512,
            "h": 512,
            "nm": title,
            "ddd": 0,
            "assets": [],
            "layers": layers,
            "meta": [
                "g": "MyConverter Studio Zenith",
                "studioPreset": resolvedPreset,
                "studioPalette": palette
            ]
        ]

        let jsonData = try JSONSerialization.data(withJSONObject: lottiePayload, options: [.prettyPrinted, .sortedKeys])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioMotion"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "lottie.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioZenithEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).lottie.json"),
            summaryText: String(localized: "Lottie 512×512 · \(resolvedFPS) fps · 2.0s loop · \(layers.count) vector layers"),
            companionText: nil
        )
    }

    // MARK: - 2. MaterialX 3D PBR Material Studio (.mtlx)

    static func parseMaterialX(from data: Data) -> StudioMaterialXDocument? {
        guard let xml = String(data: data, encoding: .utf8), xml.contains("<materialx") else {
            return nil
        }

        func extractAttr(_ pattern: String) -> String? {
            guard let rx = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
            let ns = xml as NSString
            guard let m = rx.firstMatch(in: xml, range: NSRange(location: 0, length: ns.length)),
                  m.numberOfRanges >= 2,
                  let r = Range(m.range(at: 1), in: xml) else { return nil }
            return String(xml[r])
        }

        let name = extractAttr(#"surfacematerial[^>]*name="([^"]+)""#) ?? "StudioPBRMaterial"
        let category = extractAttr(#"studioCategory="([^"]+)""#) ?? "metal"
        let secondaryHex = extractAttr(#"studioSecondaryColor="([^"]+)""#) ?? "#38BDF8"

        var baseHex = "#94A3B8"
        if let rawRGB = extractAttr(#"name="base_color"[^>]*value="([^"]+)""#) {
            let comps = rawRGB.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if comps.count >= 3 { baseHex = normalizedRGBToHex(comps) }
        }
        let metalness = extractAttr(#"name="metalness"[^>]*value="([^"]+)""#).flatMap(Double.init) ?? 0.5
        let roughness = extractAttr(#"name="specular_roughness"[^>]*value="([^"]+)""#).flatMap(Double.init) ?? 0.28
        let coat = extractAttr(#"name="coat"[^>]*value="([^"]+)""#).flatMap(Double.init) ?? 0.35
        let ior = extractAttr(#"name="specular_IOR"[^>]*value="([^"]+)""#).flatMap(Double.init) ?? 1.5
        let transmission = extractAttr(#"name="transmission"[^>]*value="([^"]+)""#).flatMap(Double.init) ?? 0.0
        let bumpDepth = extractAttr(#"studioBumpDepth="([^"]+)""#).flatMap(Double.init) ?? 0.18

        return StudioMaterialXDocument(
            name: name,
            category: category,
            baseColorHex: baseHex,
            secondaryColorHex: secondaryHex,
            metalness: min(max(metalness, 0), 1),
            roughness: min(max(roughness, 0.02), 1),
            coat: min(max(coat, 0), 1),
            ior: min(max(ior, 1.0), 2.5),
            bumpDepth: min(max(bumpDepth, 0), 1),
            transmission: min(max(transmission, 0), 1)
        )
    }

    static func synthesizeOrInspectMaterialX(
        _ files: [URL],
        finishHint: String?,
        promptTopic: String?
    ) async throws -> StudioZenithEngineResult {
        if let existing = files.first(where: { $0.pathExtension.lowercased() == "mtlx" }),
           let data = try? Data(contentsOf: existing),
           let doc = parseMaterialX(from: data) {
            return StudioZenithEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(format: "MaterialX 1.38 · Metal %.0f%% · Roughness %.0f%% · IOR %.2f", doc.metalness * 100, doc.roughness * 100, doc.ior),
                companionText: nil
            )
        }

        var baseHex = "#8E9AAF"
        var secondaryHex = "#38BDF8"
        var metalness = 0.78
        var roughness = 0.24
        var coat = 0.35
        var ior = 1.52
        var transmission = 0.0
        var bumpDepth = 0.22
        var category = "metal"
        var materialName = "BrushedTitanium"

        let hintLower = "\(finishHint ?? "") \(promptTopic ?? "")".lowercased()
        if hintLower.contains("glass") || hintLower.contains("crystal") || hintLower.contains("유리") || hintLower.contains("크리스탈") {
            category = "glass"; materialName = "LiquidCrystalGlass"
            baseHex = "#E0F2FE"; secondaryHex = "#38BDF8"
            metalness = 0.05; roughness = 0.06; coat = 0.95; ior = 1.52; transmission = 0.85; bumpDepth = 0.04
        } else if hintLower.contains("gold") || hintLower.contains("brass") || hintLower.contains("골드") || hintLower.contains("금") {
            category = "metal"; materialName = "AnodizedGold"
            baseHex = "#EAB308"; secondaryHex = "#F59E0B"
            metalness = 0.96; roughness = 0.18; coat = 0.4; ior = 1.8; bumpDepth = 0.12
        } else if hintLower.contains("wood") || hintLower.contains("oak") || hintLower.contains("walnut") || hintLower.contains("원목") || hintLower.contains("나무") {
            category = "wood"; materialName = "SatinWalnutWood"
            baseHex = "#8B5A3C"; secondaryHex = "#C68B59"
            metalness = 0.02; roughness = 0.54; coat = 0.25; ior = 1.48; bumpDepth = 0.42
        } else if hintLower.contains("marble") || hintLower.contains("stone") || hintLower.contains("concrete") || hintLower.contains("대리석") || hintLower.contains("콘크리트") {
            category = "stone"; materialName = "PolishedCarraraMarble"
            baseHex = "#E2E8F0"; secondaryHex = "#94A3B8"
            metalness = 0.04; roughness = 0.16; coat = 0.72; ior = 1.56; bumpDepth = 0.26
        } else if hintLower.contains("ceramic") || hintLower.contains("porcelain") || hintLower.contains("세라믹") || hintLower.contains("도자기") {
            category = "ceramic"; materialName = "GlazedCobaltCeramic"
            baseHex = "#2563EB"; secondaryHex = "#60A5FA"
            metalness = 0.08; roughness = 0.12; coat = 0.90; ior = 1.54; bumpDepth = 0.08
        } else if hintLower.contains("fabric") || hintLower.contains("velvet") || hintLower.contains("leather") || hintLower.contains("패브릭") || hintLower.contains("가죽") {
            category = "fabric"; materialName = "WovenAlcantara"
            baseHex = "#475569"; secondaryHex = "#94A3B8"
            metalness = 0.0; roughness = 0.82; coat = 0.05; ior = 1.38; bumpDepth = 0.55
        }

        // If an image is attached, measure real luminance variance (Accelerate/CGContext) to estimate physical roughness & albedo
        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }) {
            let palette = extractDominantHexPalette(from: imgURL, count: 3)
            if let first = palette.first { baseHex = first }
            if palette.count >= 2 { secondaryHex = palette[1] }
            let variance = estimateSurfaceRoughnessFromImage(url: imgURL)
            roughness = min(0.92, max(0.08, variance))
            bumpDepth = min(0.75, max(0.08, variance * 0.85))
            materialName = imgURL.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: " ", with: "_")
        }

        let rgb = hexToNormalizedRGB(baseHex)
        let rgbString = String(format: "%.3f, %.3f, %.3f", rgb[0], rgb[1], rgb[2])
        let xml = """
        <?xml version="1.0"?>
        <materialx version="1.38" colorspace="lin_rec709">
          <!-- Generated on-device by MyConverter Studio MaterialX PBR Lab -->
          <standard_surface name="SR_\(materialName)" type="surfaceshader" studioCategory="\(category)" studioSecondaryColor="\(secondaryHex)" studioBumpDepth="\(String(format: "%.2f", bumpDepth))">
            <input name="base" type="float" value="1.0" />
            <input name="base_color" type="color3" value="\(rgbString)" />
            <input name="metalness" type="float" value="\(String(format: "%.3f", metalness))" />
            <input name="specular" type="float" value="1.0" />
            <input name="specular_roughness" type="float" value="\(String(format: "%.3f", roughness))" />
            <input name="specular_IOR" type="float" value="\(String(format: "%.2f", ior))" />
            <input name="coat" type="float" value="\(String(format: "%.3f", coat))" />
            <input name="coat_roughness" type="float" value="0.08" />
            <input name="transmission" type="float" value="\(String(format: "%.3f", transmission))" />
          </standard_surface>
          <surfacematerial name="\(materialName)" type="material">
            <input name="surfaceshader" type="surfaceshader" nodename="SR_\(materialName)" />
          </surfacematerial>
        </materialx>
        """

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? materialName
        let outURL = makeTempOutputURL(baseName: baseName, ext: "mtlx")
        try xml.write(to: outURL, atomically: true, encoding: .utf8)

        return StudioZenithEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).mtlx"),
            summaryText: String(format: "MaterialX 1.38 · Metal %.0f%% · Rough %.0f%% · Coat %.0f%%", metalness * 100, roughness * 100, coat * 100),
            companionText: nil
        )
    }

    private static func estimateSurfaceRoughnessFromImage(url: URL) -> Double {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return 0.35
        }
        let side = 48
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.35 }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var lum = [Float](repeating: 0, count: side * side)
        for i in 0..<(side * side) {
            let o = i * 4
            lum[i] = (0.2126 * Float(pixels[o]) + 0.7152 * Float(pixels[o + 1]) + 0.0722 * Float(pixels[o + 2])) / 255.0
        }
        var mean: Float = 0
        var stdDev: Float = 0
        vDSP_normalize(lum, 1, nil, 1, &mean, &stdDev, vDSP_Length(lum.count))
        return min(0.88, max(0.12, Double(stdDev) * 1.9 + 0.14))
    }

    // MARK: - 3. CAD 2D Blueprint & Floor Plan Lab (.dxf)

    static func parseDXF(from text: String) -> StudioDXFDocument {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var entities: [StudioDXFEntity] = []
        var layerSet: Set<String> = []
        var nextID = 1
        var i = 0

        while i + 1 < lines.count {
            let code = lines[i]
            let value = lines[i + 1]
            if code == "0" && ["LINE", "CIRCLE", "LWPOLYLINE", "TEXT"].contains(value.uppercased()) {
                let kind = value.uppercased()
                i += 2
                var layer = "0"
                var x1 = 0.0, y1 = 0.0, x2 = 0.0, y2 = 0.0, r = 10.0, txt = "", h = 120.0
                var polyPts: [(Double, Double)] = []
                var pendingX: Double?
                var closed = false

                while i + 1 < lines.count && lines[i] != "0" {
                    let c = lines[i]
                    let v = lines[i + 1]
                    switch c {
                    case "8": layer = v.isEmpty ? "0" : v
                    case "10":
                        if let d = Double(v) {
                            if kind == "LWPOLYLINE" { pendingX = d } else { x1 = d }
                        }
                    case "20":
                        if let d = Double(v) {
                            if kind == "LWPOLYLINE", let px = pendingX {
                                polyPts.append((px, d))
                                pendingX = nil
                            } else {
                                y1 = d
                            }
                        }
                    case "11": x2 = Double(v) ?? x2
                    case "21": y2 = Double(v) ?? y2
                    case "40":
                        if kind == "CIRCLE" { r = Double(v) ?? r } else { h = Double(v) ?? h }
                    case "1": txt = v
                    case "70": closed = ((Int(v) ?? 0) & 1) == 1
                    default: break
                    }
                    i += 2
                }
                layerSet.insert(layer)
                switch kind {
                case "LINE":
                    entities.append(.line(id: nextID, layer: layer, x1: x1, y1: y1, x2: x2, y2: y2))
                case "CIRCLE":
                    entities.append(.circle(id: nextID, layer: layer, cx: x1, cy: y1, radius: r))
                case "LWPOLYLINE":
                    if polyPts.count >= 2 {
                        entities.append(.polyline(id: nextID, layer: layer, points: polyPts, closed: closed))
                    }
                case "TEXT":
                    if !txt.isEmpty {
                        entities.append(.text(id: nextID, layer: layer, x: x1, y: y1, content: txt, height: h))
                    }
                default: break
                }
                nextID += 1
            } else {
                i += 2
            }
        }

        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        func expand(_ x: Double, _ y: Double) {
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
        for e in entities {
            switch e {
            case .line(_, _, let x1, let y1, let x2, let y2):
                expand(x1, y1); expand(x2, y2)
            case .circle(_, _, let cx, let cy, let r):
                expand(cx - r, cy - r); expand(cx + r, cy + r)
            case .polyline(_, _, let pts, _):
                for p in pts { expand(p.0, p.1) }
            case .text(_, _, let x, let y, _, _):
                expand(x, y)
            }
        }
        if minX == Double.greatestFiniteMagnitude {
            minX = 0; maxX = 1000; minY = 0; maxY = 800
        }
        return StudioDXFDocument(
            entities: entities,
            layers: layerSet.sorted(),
            minX: minX,
            maxX: maxX,
            minY: minY,
            maxY: maxY
        )
    }

    static func createOrInspectDXFBlueprint(
        _ files: [URL],
        targetFormat: String,
        promptTopic: String?
    ) async throws -> StudioZenithEngineResult {
        if let existing = files.first(where: { $0.pathExtension.lowercased() == "dxf" }),
           let raw = try? String(contentsOf: existing, encoding: .utf8), !raw.isEmpty {
            let doc = parseDXF(from: raw)
            return StudioZenithEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(format: "CAD DXF · %d entities · %d layers · %.0f×%.0f mm", doc.entities.count, max(1, doc.layers.count), doc.widthMM, doc.heightMM),
                companionText: nil
            )
        }

        // Gather room/label hints from Vision OCR if an image is attached
        var detectedLabels: [String] = []
        if let imageURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }) {
            detectedLabels = await recognizeCADLabelsWithVision(url: imageURL)
        }

        let rooms = await synthesizeFloorPlanOrPartLayout(labels: detectedLabels, promptTopic: promptTopic)
        let dxfContent = buildASCIIDXF(rooms: rooms)

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioBlueprint"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "dxf")
        try dxfContent.write(to: outURL, atomically: true, encoding: .utf8)
        let parsed = parseDXF(from: dxfContent)

        return StudioZenithEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).dxf"),
            summaryText: String(format: "CAD DXF · %d entities · %d layers · %.0f×%.0f mm", parsed.entities.count, parsed.layers.count, parsed.widthMM, parsed.heightMM),
            companionText: nil
        )
    }

    private static func recognizeCADLabelsWithVision(url: URL) async -> [String] {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
        return await withCheckedContinuation { continuation in
            let req = VNRecognizeTextRequest { r, _ in
                let obs = (r.results as? [VNRecognizedTextObservation]) ?? []
                let strings = obs.compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: strings)
            }
            req.recognitionLevel = .accurate
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([req])
        }
    }

    private static func synthesizeFloorPlanOrPartLayout(
        labels: [String],
        promptTopic: String?
    ) async -> [(name: String, x: Double, y: Double, w: Double, h: Double)] {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            let context = ([promptTopic ?? ""] + labels).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !context.isEmpty {
                do {
                    let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                        instructions: """
                        Design a clean 2D CAD floor plan or mechanical layout with 4 to 6 rectangular zones in millimeters (total bounds roughly 0..10000 x 0..7000).
                        Output ONLY lines in format: ZONE|Name|x|y|width|height
                        No markdown or commentary.
                        """
                    )
                    let reply = try await session.respond(to: String(context.prefix(800)))
                    var zones: [(String, Double, Double, Double, Double)] = []
                    for line in reply.content.components(separatedBy: .newlines) {
                        let parts = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                        if parts.first?.uppercased() == "ZONE", parts.count >= 6,
                           let x = Double(parts[2]), let y = Double(parts[3]),
                           let w = Double(parts[4]), let h = Double(parts[5]), w > 100, h > 100 {
                            zones.append((String(parts[1].prefix(22)), x, y, w, h))
                        }
                    }
                    if zones.count >= 2 { return zones }
                } catch {
                    // Fall through to architectural studio layout
                }
            }
        }
        #endif

        let names = labels.count >= 3 ? Array(labels.prefix(5)) : ["Living Studio", "Kitchen", "Primary Suite", "Workspace", "Bath"]
        return [
            (names[0], 0, 0, 5200, 3800),
            (names[min(1, names.count - 1)], 5200, 0, 3400, 3800),
            (names[min(2, names.count - 1)], 0, 3800, 4200, 3200),
            (names[min(3, names.count - 1)], 4200, 3800, 2600, 3200),
            (names[min(4, names.count - 1)], 6800, 3800, 1800, 3200)
        ]
    }

    private static func buildASCIIDXF(rooms: [(name: String, x: Double, y: Double, w: Double, h: Double)]) -> String {
        var out: [String] = [
            "0", "SECTION", "2", "HEADER",
            "9", "$ACADVER", "1", "AC1015",
            "0", "ENDSEC",
            "0", "SECTION", "2", "ENTITIES"
        ]
        for room in rooms {
            // Outer structural wall LWPOLYLINE
            out += [
                "0", "LWPOLYLINE", "8", "WALLS", "90", "4", "70", "1",
                "10", "\(room.x)", "20", "\(room.y)",
                "10", "\(room.x + room.w)", "20", "\(room.y)",
                "10", "\(room.x + room.w)", "20", "\(room.y + room.h)",
                "10", "\(room.x)", "20", "\(room.y + room.h)"
            ]
            // Room label TEXT
            out += [
                "0", "TEXT", "8", "LABELS",
                "10", "\(room.x + room.w * 0.5)", "20", "\(room.y + room.h * 0.5)",
                "40", "220", "1", room.name
            ]
            // Subtle architectural door swing / fixture circle on FIXTURES layer
            out += [
                "0", "CIRCLE", "8", "FIXTURES",
                "10", "\(room.x + min(450, room.w * 0.18))",
                "20", "\(room.y + min(450, room.h * 0.18))",
                "40", "\(min(320, min(room.w, room.h) * 0.12))"
            ]
        }
        out += ["0", "ENDSEC", "0", "EOF"]
        return out.joined(separator: "\n")
    }

    // MARK: - 4. GraphQL Schema & Query Studio (.graphql / .gql)

    static func parseGraphQLSchema(from text: String) -> StudioGraphQLSchema {
        var types: [StudioGraphQLTypeDef] = []
        let pattern = #"(type|input|enum|interface)\s+([A-Za-z_][A-Za-z0-9_]*)[^{]*\{([^}]*)\}"#
        guard let rx = try? NSRegularExpression(pattern: pattern, options: []) else {
            return StudioGraphQLSchema(types: [])
        }
        let ns = text as NSString
        for match in rx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let kindR = Range(match.range(at: 1), in: text),
                  let nameR = Range(match.range(at: 2), in: text),
                  let bodyR = Range(match.range(at: 3), in: text) else { continue }
            let kind = String(text[kindR])
            let name = String(text[nameR])
            let body = String(text[bodyR])

            if kind == "enum" {
                let vals = body
                    .components(separatedBy: .newlines)
                    .map { $0.split(separator: "#").first.map(String.init) ?? "" }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                types.append(StudioGraphQLTypeDef(id: "\(kind)_\(name)", kind: kind, name: name, fields: [], enumValues: vals))
            } else {
                var fields: [StudioGraphQLField] = []
                for rawLine in body.components(separatedBy: .newlines) {
                    let clean = (rawLine.split(separator: "#").first.map(String.init) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty, let colonIdx = clean.lastIndex(of: ":") else { continue }
                    let left = String(clean[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                    let ret = String(clean[clean.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                    var fieldName = left
                    var args: String?
                    if let lp = left.firstIndex(of: "("), let rp = left.lastIndex(of: ")") {
                        fieldName = String(left[..<lp]).trimmingCharacters(in: .whitespaces)
                        args = String(left[lp...rp])
                    }
                    fields.append(
                        StudioGraphQLField(
                            id: "\(name).\(fieldName)",
                            name: fieldName,
                            args: args,
                            returnType: ret,
                            isNonNull: ret.hasSuffix("!"),
                            isList: ret.contains("[")
                        )
                    )
                }
                types.append(StudioGraphQLTypeDef(id: "\(kind)_\(name)", kind: kind, name: name, fields: fields, enumValues: []))
            }
        }
        return StudioGraphQLSchema(types: types)
    }

    static func generateSampleQuery(for typeDef: StudioGraphQLTypeDef) -> String {
        if typeDef.name == "Query" || typeDef.name == "Mutation" {
            let op = typeDef.name.lowercased()
            let lines = typeDef.fields.prefix(5).map { "  \($0.name)" }.joined(separator: "\n")
            return "\(op) StudioSample {\n\(lines)\n}"
        }
        let scalarFields = typeDef.fields.prefix(6).map { "    \($0.name)" }.joined(separator: "\n")
        return "query Get\(typeDef.name) {\n  \(typeDef.name.lowercased()) {\n\(scalarFields)\n  }\n}"
    }

    static func generateOrInspectGraphQLSchema(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioZenithEngineResult {
        if let existing = files.first(where: { ["graphql", "gql"].contains($0.pathExtension.lowercased()) }),
           let raw = try? String(contentsOf: existing, encoding: .utf8), !raw.isEmpty {
            let schema = parseGraphQLSchema(from: raw)
            return StudioZenithEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "GraphQL SDL · \(schema.types.count) types"),
                companionText: nil
            )
        }

        // Direct JSON -> GraphQL SDL structural inference if JSON attached
        var sdl = ""
        if let jsonURL = files.first(where: { $0.pathExtension.lowercased() == "json" }),
           let data = try? Data(contentsOf: jsonURL),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            let rootName = jsonURL.deletingPathExtension().lastPathComponent
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .map(\.capitalized)
                .joined()
            let safeRoot = rootName.isEmpty ? "Item" : rootName
            if let dict = obj as? [String: Any] {
                sdl = inferGraphQLFromJSONDict(dict, rootTypeName: safeRoot)
            } else if let arr = obj as? [[String: Any]], let first = arr.first {
                sdl = inferGraphQLFromJSONDict(first, rootTypeName: safeRoot)
            }
        }

        // Otherwise synthesize via FoundationModels
        if sdl.isEmpty {
            sdl = await synthesizeGraphQLWithAI(files: files, promptTopic: promptTopic)
        }

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioSchema"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "graphql")
        try sdl.write(to: outURL, atomically: true, encoding: .utf8)
        let parsed = parseGraphQLSchema(from: sdl)

        return StudioZenithEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).graphql"),
            summaryText: String(localized: "GraphQL SDL · \(max(1, parsed.types.count)) types · Ready for Apollo / Relay"),
            companionText: nil
        )
    }

    private static func inferGraphQLFromJSONDict(_ dict: [String: Any], rootTypeName: String) -> String {
        var fieldLines: [String] = []
        for key in dict.keys.sorted() {
            let val = dict[key]!
            let gqlType: String
            if key.lowercased() == "id" { gqlType = "ID!" }
            else if val is Bool { gqlType = "Boolean!" }
            else if val is Int { gqlType = "Int!" }
            else if val is Double { gqlType = "Float!" }
            else if val is [Any] { gqlType = "[String!]!" }
            else { gqlType = "String" }
            fieldLines.append("  \(key): \(gqlType)")
        }
        return """
        type \(rootTypeName) {
        \(fieldLines.joined(separator: "\n"))
        }

        type Query {
          \(rootTypeName.lowercased())(id: ID!): \(rootTypeName)
          all\(rootTypeName)s(limit: Int = 20): [\(rootTypeName)!]!
        }

        type Mutation {
          delete\(rootTypeName)(id: ID!): Boolean!
        }
        """
    }

    private static func synthesizeGraphQLWithAI(files: [URL], promptTopic: String?) async -> String {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            var context = promptTopic ?? "Modern collaborative media studio app"
            if let first = files.first, let raw = try? String(contentsOf: first, encoding: .utf8), !raw.isEmpty {
                context = String(raw.prefix(1600))
            }
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Generate a clean, valid GraphQL SDL schema with 3 to 5 types (including Query, Mutation, and at least one enum). Return raw GraphQL SDL only without markdown fences."
                )
                let reply = try await session.respond(to: context)
                let cleaned = reply.content
                    .replacingOccurrences(of: "```graphql", with: "")
                    .replacingOccurrences(of: "```gql", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.contains("type ") && cleaned.contains("{") {
                    return cleaned
                }
            } catch {
                // Fall back to clean template
            }
        }
        #endif

        return """
        enum AssetStatus {
          DRAFT
          PROCESSING
          READY
        }

        type MediaAsset {
          id: ID!
          title: String!
          format: String!
          sizeBytes: Int!
          status: AssetStatus!
          tags: [String!]!
        }

        input CreateAssetInput {
          title: String!
          format: String!
        }

        type Query {
          asset(id: ID!): MediaAsset
          assets(status: AssetStatus, limit: Int = 20): [MediaAsset!]!
        }

        type Mutation {
          createAsset(input: CreateAssetInput!): MediaAsset!
          deleteAsset(id: ID!): Boolean!
        }
        """
    }

    // MARK: - 5. Apple Metal Shader Studio (.metal / .glsl)

    static func parseMetalShader(from text: String) -> StudioMetalShaderDocument {
        let lower = text.lowercased()
        let mode: String
        if lower.contains("ripple") || lower.contains("wave") || lower.contains("water") {
            mode = "ripple"
        } else if lower.contains("holo") || lower.contains("foil") || lower.contains("iridesc") || lower.contains("prism") {
            mode = "hologram"
        } else if lower.contains("scanline") || lower.contains("crt") || lower.contains("retro") {
            mode = "scanline"
        } else if lower.contains("plasma") || lower.contains("nebula") {
            mode = "plasma"
        } else if lower.contains("glass") || lower.contains("caustic") || lower.contains("refract") {
            mode = "liquidGlass"
        } else {
            mode = "aurora"
        }

        func extractMeta(_ tag: String, fallback: String) -> String {
            let pat = "//\\s*@\(tag):\\s*([^\\n]+)"
            guard let rx = try? NSRegularExpression(pattern: pat, options: .caseInsensitive),
                  let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
                  let r = Range(m.range(at: 1), in: text) else { return fallback }
            return String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let fnName: String = {
            let pat = #"half4\s+([A-Za-z_][A-Za-z0-9_]*)\s*\("#
            if let rx = try? NSRegularExpression(pattern: pat),
               let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
               let r = Range(m.range(at: 1), in: text) {
                return String(text[r])
            }
            return "studioLiquidAurora"
        }()

        let pHex = extractMeta("primary", fallback: "#38BDF8")
        let sHex = extractMeta("secondary", fallback: "#818CF8")
        let aHex = extractMeta("accent", fallback: "#F472B6")
        let title = extractMeta("title", fallback: fnName)

        let snippet = """
        TimelineView(.animation) { timeline in
            let t = Float(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000))
            RoundedRectangle(cornerRadius: 24)
                .colorEffect(ShaderLibrary.\(fnName)(.boundingRect, .float(t), .float(1.0)))
        }
        """

        return StudioMetalShaderDocument(
            title: title,
            functionName: fnName,
            visualMode: mode,
            primaryHex: pHex,
            secondaryHex: sHex,
            accentHex: aHex,
            sourceCode: text,
            swiftUISnippet: snippet
        )
    }

    static func generateOrInspectMetalShader(
        _ files: [URL],
        styleHint: String?,
        promptTopic: String?
    ) async throws -> StudioZenithEngineResult {
        if let existing = files.first(where: { ["metal", "glsl", "wgsl"].contains($0.pathExtension.lowercased()) }),
           let raw = try? String(contentsOf: existing, encoding: .utf8), !raw.isEmpty {
            let parsed = parseMetalShader(from: raw)
            return StudioZenithEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Apple Metal Shader · \(parsed.functionName)() · SwiftUI Stitchable"),
                companionText: nil
            )
        }

        var palette = ["#38BDF8", "#818CF8", "#F472B6"]
        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }) {
            let extracted = extractDominantHexPalette(from: imgURL, count: 3)
            if extracted.count >= 2 {
                palette = extracted + (extracted.count == 2 ? ["#38BDF8"] : [])
            }
        }

        let combinedHint = "\(styleHint ?? "") \(promptTopic ?? "")".lowercased()
        let mode: String
        let fnName: String
        let title: String
        if combinedHint.contains("ripple") || combinedHint.contains("물결") || combinedHint.contains("리플") {
            mode = "ripple"; fnName = "studioLiquidRipple"; title = "Liquid Ripple"
        } else if combinedHint.contains("holo") || combinedHint.contains("홀로그램") || combinedHint.contains("프리즘") || combinedHint.contains("foil") {
            mode = "hologram"; fnName = "studioHologramPrism"; title = "Hologram Prism"
        } else if combinedHint.contains("crt") || combinedHint.contains("scanline") || combinedHint.contains("스캔라인") || combinedHint.contains("레트로") {
            mode = "scanline"; fnName = "studioCRTScanline"; title = "CRT Scanline"
        } else if combinedHint.contains("glass") || combinedHint.contains("리퀴드") || combinedHint.contains("글래스") || combinedHint.contains("caustic") {
            mode = "liquidGlass"; fnName = "studioLiquidGlassCaustic"; title = "Liquid Glass Caustic"
        } else {
            mode = "aurora"; fnName = "studioLiquidAurora"; title = "Liquid Aurora"
        }

        let c1 = hexToNormalizedRGB(palette[0])
        let c2 = hexToNormalizedRGB(palette[1])
        let c3 = hexToNormalizedRGB(palette[2])

        let msl = """
        // @title: \(title)
        // @mode: \(mode)
        // @primary: \(palette[0])
        // @secondary: \(palette[1])
        // @accent: \(palette[2])
        #include <metal_stdlib>
        #include <SwiftUI/SwiftUI_Metal.h>
        using namespace metal;

        [[ stitchable ]] half4 \(fnName)(
            float2 position,
            half4 color,
            float4 bounds,
            float time,
            float intensity
        ) {
            float2 uv = (position - bounds.xy) / max(bounds.zw, float2(1.0));
            float2 p = uv * 2.0 - 1.0;

            float waveA = sin(p.x * 3.2 + time * 1.4) * cos(p.y * 2.6 - time * 1.1);
            float waveB = cos(length(p) * 5.0 - time * 2.1);
            float blend = clamp(0.5 + 0.5 * (waveA * 0.65 + waveB * 0.35), 0.0, 1.0);

            half3 colA = half3(\(String(format: "%.3f, %.3f, %.3f", c1[0], c1[1], c1[2])));
            half3 colB = half3(\(String(format: "%.3f, %.3f, %.3f", c2[0], c2[1], c2[2])));
            half3 colC = half3(\(String(format: "%.3f, %.3f, %.3f", c3[0], c3[1], c3[2])));

            half3 mixed = mix(mix(colA, colB, half(blend)), colC, half(pow(blend, 2.2) * 0.65));
            half specular = half(pow(max(0.0, 1.0 - abs(p.y + waveA * 0.25)), 6.0) * 0.35 * intensity);
            return half4(mixed + specular, color.a);
        }
        """

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? fnName
        let outURL = makeTempOutputURL(baseName: baseName, ext: "metal")
        try msl.write(to: outURL, atomically: true, encoding: .utf8)

        return StudioZenithEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).metal"),
            summaryText: String(localized: "Apple Metal Shader · \(fnName)() · SwiftUI [[ stitchable ]]"),
            companionText: nil
        )
    }
}
