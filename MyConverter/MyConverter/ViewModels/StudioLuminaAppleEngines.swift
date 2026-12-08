import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Studio Lumina Engine Errors

nonisolated enum StudioLuminaEngineError: LocalizedError, Sendable {
    case meshGradientFailed
    case httpCollectionFailed
    case regexLabFailed
    case cronScheduleFailed
    case protobufSchemaFailed

    var errorDescription: String? {
        switch self {
        case .meshGradientFailed:
            String(localized: "Unable to synthesize or parse the Mesh Gradient specification.")
        case .httpCollectionFailed:
            String(localized: "Unable to synthesize or parse the HTTP request collection.")
        case .regexLabFailed:
            String(localized: "Unable to synthesize or verify the regular expression lab.")
        case .cronScheduleFailed:
            String(localized: "Unable to synthesize or parse the Cron schedule.")
        case .protobufSchemaFailed:
            String(localized: "Unable to synthesize or parse the Protocol Buffers schema.")
        }
    }
}

// MARK: - Shared Result Type

nonisolated struct StudioLuminaEngineResult: Sendable {
    let output: StudioOutputFile
    let summaryText: String
    let companionText: String?
}

// MARK: - 1. Mesh Gradient Data Model (.mesh.json)

nonisolated struct StudioMeshGradientDocument: Sendable {
    let title: String
    let mood: String
    let columns: Int
    let rows: Int
    let hexColors: [String] // 9 colors for 3x3 grid
    let animationSpeed: Double
    let swiftUISnippet: String
    let cssSnippet: String
}

// MARK: - 2. HTTP / REST Request Collection Data Model (.http / .rest)

nonisolated struct StudioHTTPHeaderItem: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let value: String
}

nonisolated struct StudioHTTPRequestItem: Identifiable, Hashable, Sendable {
    let id: Int
    let title: String
    let method: String
    let url: String
    let headers: [StudioHTTPHeaderItem]
    let body: String?
}

nonisolated struct StudioHTTPCollectionDocument: Sendable {
    let variables: [String: String]
    let requests: [StudioHTTPRequestItem]
}

// MARK: - 3. Regex Pattern Lab Data Model (.regex.json)

nonisolated struct StudioRegexTokenExplanation: Identifiable, Hashable, Sendable {
    let id: Int
    let token: String
    let meaning: String
}

nonisolated struct StudioRegexMatchRange: Identifiable, Hashable, Sendable {
    let id: Int
    let startUTF16: Int
    let lengthUTF16: Int
    let matchedText: String
    let groups: [String]
}

nonisolated struct StudioRegexLabDocument: Sendable {
    let title: String
    let pattern: String
    let flags: String
    let summary: String
    let sampleText: String
    let tokens: [StudioRegexTokenExplanation]
    let swiftSnippet: String
}

// MARK: - 4. Cron Schedule Data Model (.cron.json)

nonisolated struct StudioCronFieldBreakdown: Identifiable, Hashable, Sendable {
    let id: Int
    let label: String
    let expression: String
    let explanation: String
}

nonisolated struct StudioCronScheduleDocument: Sendable {
    let title: String
    let expression: String
    let humanSummary: String
    let timezoneID: String
    let fields: [StudioCronFieldBreakdown]
    let githubActionsSnippet: String
}

// MARK: - 5. Protocol Buffers (.proto) Data Model

nonisolated struct StudioProtoField: Identifiable, Hashable, Sendable {
    let id: String
    let tag: Int
    let label: String // "", "repeated", "optional"
    let typeName: String
    let name: String
}

nonisolated struct StudioProtoRPC: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let requestType: String
    let responseType: String
    let clientStreaming: Bool
    let serverStreaming: Bool
}

nonisolated struct StudioProtoEnumValue: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let number: Int
}

nonisolated struct StudioProtoBlock: Identifiable, Hashable, Sendable {
    let id: String
    let kind: String // "message", "enum", "service"
    let name: String
    let fields: [StudioProtoField]
    let enumValues: [StudioProtoEnumValue]
    let rpcs: [StudioProtoRPC]
}

nonisolated struct StudioProtobufDocument: Sendable {
    let syntax: String
    let packageName: String?
    let blocks: [StudioProtoBlock]
    let rawSource: String
}

// MARK: - Studio Lumina Apple Engines

nonisolated enum StudioLuminaAppleEngines {

    // MARK: - Shared Helpers

    private static func makeTempOutputURL(baseName: String, ext: String) -> URL {
        let cleaned = baseName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBase = cleaned.isEmpty ? "StudioLumina" : String(cleaned.prefix(44))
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

    private static func hexToRGBComponents(_ hex: String) -> (Double, Double, Double) {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else {
            return (0.22, 0.56, 0.98)
        }
        return (
            Double((val >> 16) & 0xFF) / 255.0,
            Double((val >> 8) & 0xFF) / 255.0,
            Double(val & 0xFF) / 255.0
        )
    }

    // MARK: - 1. SwiftUI & CSS Spatial Mesh Gradient Studio (.mesh.json)

    /// Samples a true 3×3 spatial color matrix from an attached image using CoreGraphics
    /// so every mesh control point reflects the real regional light & hue of the photo.
    private static func sampleSpatial3x3HexGrid(from imageURL: URL) -> [String]? {
        guard let src = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        let side = 36
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))

        var grid: [String] = []
        let cell = side / 3
        for row in 0..<3 {
            for col in 0..<3 {
                var rSum: Float = 0
                var gSum: Float = 0
                var bSum: Float = 0
                var count: Float = 0
                for y in (row * cell)..<((row + 1) * cell) {
                    for x in (col * cell)..<((col + 1) * cell) {
                        let offset = (y * side + x) * 4
                        let a = Float(pixels[offset + 3]) / 255.0
                        guard a > 0.15 else { continue }
                        rSum += Float(pixels[offset])
                        gSum += Float(pixels[offset + 1])
                        bSum += Float(pixels[offset + 2])
                        count += 1
                    }
                }
                let denom = max(1, count)
                let r = max(0, min(255, Int((rSum / denom).rounded())))
                let g = max(0, min(255, Int((gSum / denom).rounded())))
                let b = max(0, min(255, Int((bSum / denom).rounded())))
                grid.append(String(format: "#%02X%02X%02X", r, g, b))
            }
        }
        return grid.count == 9 ? grid : nil
    }

    private static func buildMeshCodeSnippets(hexColors: [String]) -> (swiftUI: String, css: String) {
        let safe = hexColors.count >= 9 ? Array(hexColors.prefix(9)) : [
            "#0EA5E9", "#6366F1", "#EC4899",
            "#14B8A6", "#8B5CF6", "#F43F5E",
            "#0284C7", "#4F46E5", "#F97316"
        ]
        let swiftColorLines = safe.map { hex -> String in
            let (r, g, b) = hexToRGBComponents(hex)
            return String(format: "        Color(red: %.3f, green: %.3f, blue: %.3f)", r, g, b)
        }.joined(separator: ",\n")

        let swiftUI = """
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                [0.0, 0.5], [0.5, 0.5], [1.0, 0.5],
                [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
            ],
            colors: [
        \(swiftColorLines)
            ]
        )
        .ignoresSafeArea()
        """

        let css = """
        .studio-mesh-gradient {
          background-color: \(safe[4]);
          background-image:
            radial-gradient(at 0% 0%, \(safe[0]) 0px, transparent 58%),
            radial-gradient(at 50% 0%, \(safe[1]) 0px, transparent 55%),
            radial-gradient(at 100% 0%, \(safe[2]) 0px, transparent 58%),
            radial-gradient(at 0% 55%, \(safe[3]) 0px, transparent 55%),
            radial-gradient(at 100% 55%, \(safe[5]) 0px, transparent 55%),
            radial-gradient(at 0% 100%, \(safe[6]) 0px, transparent 58%),
            radial-gradient(at 50% 100%, \(safe[7]) 0px, transparent 55%),
            radial-gradient(at 100% 100%, \(safe[8]) 0px, transparent 58%);
        }
        """
        return (swiftUI, css)
    }

    static func parseMeshGradient(from data: Data) -> StudioMeshGradientDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let colors = root["colors"] as? [String], colors.count >= 4 else {
            return nil
        }
        var padded = colors
        while padded.count < 9 {
            padded.append(colors[padded.count % colors.count])
        }
        let nine = Array(padded.prefix(9))
        let title = (root["title"] as? String) ?? "Liquid Mesh"
        let mood = (root["mood"] as? String) ?? "Prism"
        let speed = (root["animationSpeed"] as? NSNumber)?.doubleValue ?? 1.0
        let snippets = buildMeshCodeSnippets(hexColors: nine)
        return StudioMeshGradientDocument(
            title: title,
            mood: mood,
            columns: 3,
            rows: 3,
            hexColors: nine,
            animationSpeed: speed,
            swiftUISnippet: snippets.swiftUI,
            cssSnippet: snippets.css
        )
    }

    static func createOrInspectMeshGradient(
        _ files: [URL],
        moodHint: String?,
        promptTopic: String?
    ) async throws -> StudioLuminaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".mesh.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseMeshGradient(from: data) {
            return StudioLuminaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "3×3 MeshGradient · \(doc.title) · 9 optical control points"),
                companionText: nil
            )
        }

        var colors: [String] = []
        var mood = "Liquid Prism"
        var title = "Studio Mesh Gradient"

        if let imgURL = files.first(where: { ContentViewModelSupport.isImageInputURL($0) }),
           let sampled = sampleSpatial3x3HexGrid(from: imgURL) {
            colors = sampled
            mood = "Photo Spatial"
            title = imgURL.deletingPathExtension().lastPathComponent
        } else {
            let hint = "\(moodHint ?? "") \(promptTopic ?? "")".lowercased()
            if hint.contains("sunset") || hint.contains("노을") || hint.contains("석양") || hint.contains("warm") || hint.contains("따뜻") {
                mood = "Golden Sunset"
                title = "Sunset Prism Mesh"
                colors = [
                    "#FF6B6B", "#FF9E5E", "#FACC15",
                    "#EC4899", "#F97316", "#FB7185",
                    "#7C3AED", "#DB2777", "#F59E0B"
                ]
            } else if hint.contains("ocean") || hint.contains("바다") || hint.contains("심해") || hint.contains("aqua") || hint.contains("시원") {
                mood = "Deep Ocean"
                title = "Oceanic Glass Mesh"
                colors = [
                    "#06B6D4", "#38BDF8", "#818CF8",
                    "#0D9488", "#0284C7", "#3B82F6",
                    "#0F172A", "#1D4ED8", "#2DD4BF"
                ]
            } else if hint.contains("forest") || hint.contains("emerald") || hint.contains("숲") || hint.contains("민트") || hint.contains("초록") {
                mood = "Botanical Mint"
                title = "Emerald Mist Mesh"
                colors = [
                    "#34D399", "#10B981", "#2DD4BF",
                    "#059669", "#14B8A6", "#38BDF8",
                    "#064E3B", "#0F766E", "#6EE7B7"
                ]
            } else if hint.contains("neon") || hint.contains("cyber") || hint.contains("네온") || hint.contains("사이버") {
                mood = "Neon Cyber"
                title = "Hyper Neon Mesh"
                colors = [
                    "#F43F5E", "#A855F7", "#06B6D4",
                    "#EC4899", "#6366F1", "#22D3EE",
                    "#1E1B4B", "#7E22CE", "#38BDF8"
                ]
            } else {
                let aiColors = await synthesizeMeshPaletteWithAI(promptTopic: promptTopic)
                if aiColors.count == 9 {
                    colors = aiColors
                    mood = "Apple Intelligence"
                    if let raw = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                        title = String(raw.prefix(30))
                    }
                } else {
                    mood = "Liquid Glass"
                    title = "Apple Liquid Aurora"
                    colors = [
                        "#38BDF8", "#818CF8", "#F472B6",
                        "#22D3EE", "#6366F1", "#FB7185",
                        "#0284C7", "#4F46E5", "#C084FC"
                    ]
                }
            }
        }

        let snippets = buildMeshCodeSnippets(hexColors: colors)
        let payload: [String: Any] = [
            "format": "studio-mesh-gradient-v1",
            "title": title,
            "mood": mood,
            "columns": 3,
            "rows": 3,
            "animationSpeed": 1.0,
            "colors": colors,
            "swiftUI": snippets.swiftUI,
            "css": snippets.css
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioMesh"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "mesh.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioLuminaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).mesh.json"),
            summaryText: String(localized: "3×3 SwiftUI MeshGradient · \(mood) · SwiftUI & CSS ready"),
            companionText: nil
        )
    }

    private static func synthesizeMeshPaletteWithAI(promptTopic: String?) async -> [String] {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability,
           let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Generate exactly 9 harmonious 6-digit HEX colors (for a 3x3 Apple Liquid Glass MeshGradient) matching the user's mood. Return ONLY 9 comma-separated #RRGGBB values and nothing else."
                )
                let reply = try await session.respond(to: String(topic.prefix(240)))
                let pattern = #"#[0-9A-Fa-f]{6}"#
                if let rx = try? NSRegularExpression(pattern: pattern) {
                    let ns = reply.content as NSString
                    let found = rx.matches(in: reply.content, range: NSRange(location: 0, length: ns.length))
                        .compactMap { Range($0.range, in: reply.content).map { String(reply.content[$0]).uppercased() } }
                    if found.count >= 9 {
                        return Array(found.prefix(9))
                    }
                }
            } catch {
                // Fall back to default Liquid Aurora palette
            }
        }
        #endif
        return []
    }

    // MARK: - 2. Interactive HTTP / REST Request Playground (.http / .rest)

    static func parseHTTPCollection(from text: String) -> StudioHTTPCollectionDocument {
        var variables: [String: String] = [:]
        var requests: [StudioHTTPRequestItem] = []

        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n###")

        for (blockIdx, rawBlock) in blocks.enumerated() {
            let lines = rawBlock.components(separatedBy: .newlines)
            var title = "Request \(blockIdx + 1)"
            var method: String?
            var url: String?
            var headers: [StudioHTTPHeaderItem] = []
            var bodyLines: [String] = []
            var inBody = false

            for rawLine in lines {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if !inBody {
                    if trimmed.isEmpty {
                        if method != nil { inBody = true }
                        continue
                    }
                    if trimmed.hasPrefix("###") {
                        let candidate = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                        if !candidate.isEmpty { title = candidate }
                        continue
                    }
                    if trimmed.hasPrefix("#") || trimmed.hasPrefix("//") {
                        let comment = trimmed.drop(while: { $0 == "#" || $0 == "/" || $0 == " " })
                        if method == nil && !comment.isEmpty { title = String(comment) }
                        continue
                    }
                    if trimmed.hasPrefix("@"), let eq = trimmed.firstIndex(of: "=") {
                        let k = String(trimmed[trimmed.index(after: trimmed.startIndex)..<eq]).trimmingCharacters(in: .whitespaces)
                        let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                        if !k.isEmpty { variables[k] = v }
                        continue
                    }
                    if method == nil {
                        let parts = trimmed.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                        let validMethods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
                        if let first = parts.first, validMethods.contains(first.uppercased()), parts.count >= 2 {
                            method = first.uppercased()
                            url = String(parts[1])
                            continue
                        }
                    } else if let colon = trimmed.firstIndex(of: ":") {
                        let hName = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
                        let hVal = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                        if !hName.isEmpty {
                            headers.append(StudioHTTPHeaderItem(id: "\(blockIdx)-\(headers.count)-\(hName)", name: hName, value: hVal))
                        }
                    }
                } else {
                    bodyLines.append(rawLine)
                }
            }

            if let m = method, let u = url {
                let bodyText = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                requests.append(
                    StudioHTTPRequestItem(
                        id: requests.count,
                        title: title,
                        method: m,
                        url: u,
                        headers: headers,
                        body: bodyText.isEmpty ? nil : bodyText
                    )
                )
            }
        }

        return StudioHTTPCollectionDocument(variables: variables, requests: requests)
    }

    private static func resolveHTTPVariables(_ raw: String, variables: [String: String]) -> String {
        var result = raw
        for (k, v) in variables {
            result = result.replacingOccurrences(of: "{{\(k)}}", with: v)
        }
        return result
    }

    static func generateCURL(for request: StudioHTTPRequestItem, variables: [String: String]) -> String {
        let resolvedURL = resolveHTTPVariables(request.url, variables: variables)
        var lines: [String] = ["curl -X \(request.method) \"\(resolvedURL)\""]
        for h in request.headers {
            let val = resolveHTTPVariables(h.value, variables: variables)
            lines.append("  -H \"\(h.name): \(val)\"")
        }
        if let body = request.body, !body.isEmpty {
            let escaped = body.replacingOccurrences(of: "'", with: "'\\''")
            lines.append("  -d '\(escaped)'")
        }
        return lines.joined(separator: " \\\n")
    }

    static func generateSwiftURLSession(for request: StudioHTTPRequestItem, variables: [String: String]) -> String {
        let resolvedURL = resolveHTTPVariables(request.url, variables: variables)
        var lines: [String] = [
            "var request = URLRequest(url: URL(string: \"\(resolvedURL)\")!)",
            "request.httpMethod = \"\(request.method)\""
        ]
        for h in request.headers {
            let val = resolveHTTPVariables(h.value, variables: variables)
            lines.append("request.setValue(\"\(val)\", forHTTPHeaderField: \"\(h.name)\")")
        }
        if let body = request.body, !body.isEmpty {
            lines.append("request.httpBody = \"\"\"\n\(body)\n\"\"\".data(using: .utf8)")
        }
        lines.append("let (data, response) = try await URLSession.shared.data(for: request)")
        return lines.joined(separator: "\n")
    }

    static func createOrInspectHTTPCollection(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioLuminaEngineResult {
        if let existing = files.first(where: { ["http", "rest"].contains($0.pathExtension.lowercased()) }),
           let raw = try? String(contentsOf: existing, encoding: .utf8), !raw.isEmpty {
            let doc = parseHTTPCollection(from: raw)
            return StudioLuminaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "HTTP Collection · \(doc.requests.count) requests · cURL & Swift ready"),
                companionText: nil
            )
        }

        var httpText = ""
        if let jsonURL = files.first(where: { $0.pathExtension.lowercased() == "json" }),
           let rawJSON = try? String(contentsOf: jsonURL, encoding: .utf8), !rawJSON.isEmpty {
            let resource = jsonURL.deletingPathExtension().lastPathComponent.lowercased()
            let cleanJSON = String(rawJSON.prefix(1200))
            httpText = """
            @baseUrl = https://api.example.com/v1
            @clientName = MyConverterStudio

            ### List \(resource)
            GET {{baseUrl}}/\(resource)?limit=20 HTTP/1.1
            X-Studio-Client: {{clientName}}
            Accept: application/json

            ### Create \(resource)
            POST {{baseUrl}}/\(resource) HTTP/1.1
            X-Studio-Client: {{clientName}}
            Content-Type: application/json

            \(cleanJSON)

            ### Delete \(resource)
            DELETE {{baseUrl}}/\(resource)/1 HTTP/1.1
            X-Studio-Client: {{clientName}}
            """
        } else {
            httpText = await synthesizeHTTPWithAI(files: files, promptTopic: promptTopic)
        }

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioAPI"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "http")
        try httpText.write(to: outURL, atomically: true, encoding: .utf8)
        let parsed = parseHTTPCollection(from: httpText)

        return StudioLuminaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).http"),
            summaryText: String(localized: "HTTP Playground · \(max(1, parsed.requests.count)) endpoints · cURL & Swift URLSession"),
            companionText: nil
        )
    }

    private static func synthesizeHTTPWithAI(files: [URL], promptTopic: String?) async -> String {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            var context = promptTopic ?? "Modern REST API for a cloud file studio"
            if let first = files.first, let raw = try? String(contentsOf: first, encoding: .utf8), !raw.isEmpty {
                context = String(raw.prefix(1400))
            }
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Generate a clean VS Code REST Client (.http) file with @baseUrl variable and 3 to 4 realistic HTTP requests separated by `### Title`. Include GET, POST, PATCH/DELETE with JSON body where appropriate. Return raw .http text only without markdown fences.
                    """
                )
                let reply = try await session.respond(to: context)
                let cleaned = reply.content
                    .replacingOccurrences(of: "```http", with: "")
                    .replacingOccurrences(of: "```rest", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.contains("GET ") || cleaned.contains("POST ") {
                    return cleaned
                }
            } catch {
                // Fall back to clean template
            }
        }
        #endif

        return """
        @baseUrl = https://api.example.com/v1
        @clientName = MyConverterStudio

        ### Health & Workspace Status
        GET {{baseUrl}}/status HTTP/1.1
        X-Studio-Client: {{clientName}}
        Accept: application/json

        ### Create Conversion Job
        POST {{baseUrl}}/jobs HTTP/1.1
        X-Studio-Client: {{clientName}}
        Content-Type: application/json

        {
          "source": "photo.heic",
          "targetFormat": "webp",
          "quality": 0.88
        }

        ### Poll Job Progress
        GET {{baseUrl}}/jobs/job_01 HTTP/1.1
        X-Studio-Client: {{clientName}}

        ### Cancel Job
        DELETE {{baseUrl}}/jobs/job_01 HTTP/1.1
        X-Studio-Client: {{clientName}}
        """
    }

    // MARK: - 3. Interactive Regex Pattern Lab (.regex.json)

    static func evaluateRegexMatches(pattern: String, flags: String, in text: String) -> [StudioRegexMatchRange] {
        var options: NSRegularExpression.Options = []
        if flags.contains("i") { options.insert(.caseInsensitive) }
        if flags.contains("m") { options.insert(.anchorsMatchLines) }
        if flags.contains("s") { options.insert(.dotMatchesLineSeparators) }
        guard let rx = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = text as NSString
        let matches = rx.matches(in: text, range: NSRange(location: 0, length: ns.length))
        return matches.prefix(64).enumerated().map { idx, m in
            let full = ns.substring(with: m.range)
            var groups: [String] = []
            if m.numberOfRanges > 1 {
                for g in 1..<m.numberOfRanges {
                    let r = m.range(at: g)
                    if r.location != NSNotFound {
                        groups.append(ns.substring(with: r))
                    }
                }
            }
            return StudioRegexMatchRange(
                id: idx,
                startUTF16: m.range.location,
                lengthUTF16: m.range.length,
                matchedText: full,
                groups: groups
            )
        }
    }

    static func parseRegexLab(from data: Data) -> StudioRegexLabDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pattern = root["pattern"] as? String, !pattern.isEmpty else {
            return nil
        }
        let title = (root["title"] as? String) ?? "Regex Lab"
        let flags = (root["flags"] as? String) ?? "gm"
        let summary = (root["summary"] as? String) ?? "On-device verified regular expression"
        let sampleText = (root["sampleText"] as? String) ?? ""
        var tokens: [StudioRegexTokenExplanation] = []
        if let rawTokens = root["tokens"] as? [[String: String]] {
            for (idx, item) in rawTokens.enumerated() {
                if let tok = item["token"], let mean = item["meaning"] {
                    tokens.append(StudioRegexTokenExplanation(id: idx, token: tok, meaning: mean))
                }
            }
        }
        let swiftSnippet = "let regex = try Regex(#\"\(pattern)\"#)\nlet matches = input.matches(of: regex)"
        return StudioRegexLabDocument(
            title: title,
            pattern: pattern,
            flags: flags,
            summary: summary,
            sampleText: sampleText,
            tokens: tokens,
            swiftSnippet: swiftSnippet
        )
    }

    static func createOrInspectRegexLab(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioLuminaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".regex.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseRegexLab(from: data) {
            let count = evaluateRegexMatches(pattern: doc.pattern, flags: doc.flags, in: doc.sampleText).count
            return StudioLuminaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Regex Lab · \(doc.title) · \(count) sample matches"),
                companionText: nil
            )
        }

        let lower = (promptTopic ?? "").lowercased()
        var title = "Email Address Extractor"
        var pattern = #"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})"#
        let flags = "gm"
        var summary = "Matches standard email addresses with capture group"
        var sampleText = "Send notes to team@example.com or studio@example.org before 18:00."
        var tokenPairs: [(String, String)] = [
            ("[A-Za-z0-9._%+-]+", "Local mailbox username"),
            ("@", "Literal @ separator"),
            ("[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", "Domain name and TLD")
        ]

        if lower.contains("phone") || lower.contains("전화") || lower.contains("연락처") || lower.contains("휴대폰") {
            title = "Korean & Global Phone Number"
            pattern = #"(?:\+?82[-\s]?|0)(?:10|11|16|17|18|19|2|[3-6]\d)[-\s]?\d{3,4}[-\s]?\d{4}"#
            summary = "Matches Korean mobile & landline numbers with optional +82 country code"
            sampleText = "Sample: 010-0000-0001 / Office 02-000-0002 / Global +82 10-0000-0003"
            tokenPairs = [
                ("(?:\\+?82[-\\s]?|0)", "Optional +82 prefix or leading 0"),
                ("(?:10|2|[3-6]\\d)", "Mobile or regional area code"),
                ("\\d{3,4}[-\\s]?\\d{4}", "Subscriber digits with dash or space")
            ]
        } else if lower.contains("url") || lower.contains("link") || lower.contains("링크") || lower.contains("주소") {
            title = "HTTPS URL & Path Matcher"
            pattern = #"https?://[A-Za-z0-9.-]+(?:\:[0-9]+)?(?:/[^\s"'<>]*)?"#
            summary = "Extracts HTTP/HTTPS URLs including optional port and path"
            sampleText = "Docs: https://developer.apple.com/documentation/swiftui and https://api.example.com/v1/jobs"
            tokenPairs = [
                ("https?://", "HTTP or HTTPS scheme"),
                ("[A-Za-z0-9.-]+", "Hostname or domain"),
                ("(?:/[^\\s\"'<>]*)?", "Optional path and query string")
            ]
        } else if lower.contains("date") || lower.contains("날짜") || lower.contains("iso") {
            title = "ISO 8601 Date Matcher"
            pattern = #"(\d{4})[-/.](0[1-9]|1[0-2])[-/.](0[1-9]|[12]\d|3[01])"#
            summary = "Captures Year, Month, and Day across -, /, or . separators"
            sampleText = "Milestones: 2026-12-07, 2027/01/15, and archive 2026.11.30."
            tokenPairs = [
                ("(\\d{4})", "4-digit year capture group"),
                ("(0[1-9]|1[0-2])", "Zero-padded month 01-12"),
                ("(0[1-9]|[12]\\d|3[01])", "Valid day 01-31")
            ]
        } else if lower.contains("hex") || lower.contains("color") || lower.contains("색상") {
            title = "HEX Color Code Matcher"
            pattern = #"#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})\b"#
            summary = "Matches 3-digit and 6-digit CSS/SwiftUI HEX color tokens"
            sampleText = "Liquid Glass tokens: #38BDF8, #818CF8, #F472B6 and shorthand #FFF."
            tokenPairs = [
                ("#", "Leading hash marker"),
                ("[0-9A-Fa-f]{6}|[0-9A-Fa-f]{3}", "6-digit or 3-digit hex channels"),
                ("\\b", "Word boundary guard")
            ]
        } else if let aiSpec = await synthesizeRegexWithAI(promptTopic: promptTopic) {
            title = aiSpec.title
            pattern = aiSpec.pattern
            summary = aiSpec.summary
            sampleText = aiSpec.sampleText
        }

        if let attachedTextFile = files.first,
           let content = try? String(contentsOf: attachedTextFile, encoding: .utf8), !content.isEmpty {
            sampleText = String(content.prefix(700))
        }

        let payload: [String: Any] = [
            "format": "studio-regex-lab-v1",
            "title": title,
            "pattern": pattern,
            "flags": flags,
            "summary": summary,
            "sampleText": sampleText,
            "tokens": tokenPairs.map { ["token": $0.0, "meaning": $0.1] }
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioRegex"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "regex.json")
        try jsonData.write(to: outURL, options: .atomic)

        let matchCount = evaluateRegexMatches(pattern: pattern, flags: flags, in: sampleText).count
        return StudioLuminaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).regex.json"),
            summaryText: String(localized: "Regex Lab · \(title) · \(matchCount) live matches verified"),
            companionText: nil
        )
    }

    private static func synthesizeRegexWithAI(
        promptTopic: String?
    ) async -> (title: String, pattern: String, summary: String, sampleText: String)? {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability,
           let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Build a valid ICU/NSRegularExpression pattern for the user's request.
                    Respond with ONLY 4 lines:
                    TITLE: short title
                    PATTERN: raw regex without surrounding slashes
                    SUMMARY: concise one-line explanation
                    SAMPLE: one short realistic test string that matches the pattern twice
                    """
                )
                let reply = try await session.respond(to: String(topic.prefix(300)))
                var title = "Custom Regex"
                var pattern = ""
                var summary = "AI-synthesized regular expression"
                var sample = ""
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("TITLE:") { title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                    else if line.hasPrefix("PATTERN:") { pattern = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
                    else if line.hasPrefix("SUMMARY:") { summary = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
                    else if line.hasPrefix("SAMPLE:") { sample = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
                }
                if !pattern.isEmpty, (try? NSRegularExpression(pattern: pattern)) != nil {
                    return (title, pattern, summary, sample.isEmpty ? topic : sample)
                }
            } catch {
                // Fall back to default regex
            }
        }
        #endif
        return nil
    }

    // MARK: - 4. Chrono / Cron Schedule Visualizer (.cron.json)

    private static func matchesCronField(_ expr: String, value: Int, minVal: Int, maxVal: Int) -> Bool {
        let trimmed = expr.trimmingCharacters(in: .whitespaces)
        if trimmed == "*" { return true }
        for part in trimmed.split(separator: ",") {
            let s = String(part)
            if s.hasPrefix("*/"), let step = Int(s.dropFirst(2)), step > 0 {
                if (value - minVal) % step == 0 { return true }
            } else if let slash = s.firstIndex(of: "/") {
                let rangePart = String(s[..<slash])
                let step = Int(s[s.index(after: slash)...]) ?? 1
                if step > 0, let dash = rangePart.firstIndex(of: "-"),
                   let lo = Int(rangePart[..<dash]), let hi = Int(rangePart[rangePart.index(after: dash)...]) {
                    if value >= lo && value <= hi && (value - lo) % step == 0 { return true }
                }
            } else if let dash = s.firstIndex(of: "-"),
                      let lo = Int(s[..<dash]), let hi = Int(s[s.index(after: dash)...]) {
                if value >= lo && value <= hi { return true }
            } else if let exact = Int(s) {
                let normalized = (maxVal == 6 && exact == 7) ? 0 : exact
                if value == normalized { return true }
            }
        }
        return false
    }

    /// Computes exact upcoming execution dates on-device using Foundation.Calendar.
    static func computeNextRunDates(expression: String, count: Int = 6, from startDate: Date = .now) -> [Date] {
        let parts = expression.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5 else { return [] }
        let cal = Calendar.current
        var cursor = cal.date(byAdding: .minute, value: 1, to: startDate) ?? startDate
        let comps0 = cal.dateComponents([.year, .month, .day, .hour, .minute], from: cursor)
        cursor = cal.date(from: comps0) ?? cursor

        var results: [Date] = []
        let maxIterations = 60 * 24 * 62
        var steps = 0

        while results.count < count && steps < maxIterations {
            let c = cal.dateComponents([.month, .day, .weekday, .hour, .minute], from: cursor)
            let month = c.month ?? 1
            let day = c.day ?? 1
            let cronDow = ((c.weekday ?? 1) - 1)
            let hour = c.hour ?? 0
            let minute = c.minute ?? 0

            if !matchesCronField(parts[3], value: month, minVal: 1, maxVal: 12) {
                cursor = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: cursor)) ?? cursor
                steps += 1440
                continue
            }
            if !matchesCronField(parts[2], value: day, minVal: 1, maxVal: 31) ||
                !matchesCronField(parts[4], value: cronDow, minVal: 0, maxVal: 6) {
                cursor = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: cursor)) ?? cursor
                steps += 1440
                continue
            }
            if !matchesCronField(parts[1], value: hour, minVal: 0, maxVal: 23) {
                cursor = cal.date(byAdding: .minute, value: 60 - minute, to: cursor) ?? cursor
                steps += (60 - minute)
                continue
            }
            if matchesCronField(parts[0], value: minute, minVal: 0, maxVal: 59) {
                results.append(cursor)
            }
            cursor = cal.date(byAdding: .minute, value: 1, to: cursor) ?? cursor
            steps += 1
        }
        return results
    }

    private static func explainCronField(_ expr: String, unit: String) -> String {
        if expr == "*" { return "Every \(unit)" }
        if expr.hasPrefix("*/") { return "Every \(expr.dropFirst(2)) \(unit)s" }
        if expr.contains("-") { return "Range \(expr)" }
        if expr.contains(",") { return "At \(expr)" }
        return "At \(unit) \(expr)"
    }

    static func parseCronSchedule(from data: Data) -> StudioCronScheduleDocument? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let expr = root["expression"] as? String else {
            return nil
        }
        let parts = expr.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 5 else { return nil }
        let title = (root["title"] as? String) ?? "Cron Schedule"
        let human = (root["humanSummary"] as? String) ?? "Scheduled recurring job (\(expr))"
        let tz = (root["timezone"] as? String) ?? TimeZone.current.identifier
        let labels = ["Minute", "Hour", "Day", "Month", "Weekday"]
        let units = ["minute", "hour", "day", "month", "weekday"]
        let fields = (0..<5).map { idx in
            StudioCronFieldBreakdown(
                id: idx,
                label: labels[idx],
                expression: parts[idx],
                explanation: explainCronField(parts[idx], unit: units[idx])
            )
        }
        let gh = """
        on:
          schedule:
            - cron: '\(expr)'
        """
        return StudioCronScheduleDocument(
            title: title,
            expression: expr,
            humanSummary: human,
            timezoneID: tz,
            fields: fields,
            githubActionsSnippet: gh
        )
    }

    static func createOrInspectCronSchedule(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioLuminaEngineResult {
        if let existing = files.first(where: { $0.lastPathComponent.lowercased().hasSuffix(".cron.json") }),
           let data = try? Data(contentsOf: existing),
           let doc = parseCronSchedule(from: data) {
            return StudioLuminaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Cron `\(doc.expression)` · \(doc.humanSummary)"),
                companionText: nil
            )
        }

        let lower = (promptTopic ?? "").lowercased()
        var title = "Weekday Morning Automation"
        var expr = "30 9 * * 1-5"
        var human = "Every weekday (Mon–Fri) at 09:30"

        if let rx = try? NSRegularExpression(pattern: #"\b([0-9*/,-]+\s+[0-9*/,-]+\s+[0-9*/,-]+\s+[0-9*/,-]+\s+[0-9*/,-]+)\b"#),
           let topic = promptTopic,
           let m = rx.firstMatch(in: topic, range: NSRange(location: 0, length: (topic as NSString).length)),
           let r = Range(m.range(at: 1), in: topic) {
            expr = String(topic[r])
            title = "Custom Cron Schedule"
            human = "Custom 5-field cron schedule"
        } else if lower.contains("every 15") || lower.contains("15분") {
            title = "15-Minute Heartbeat"
            expr = "*/15 * * * *"
            human = "Every 15 minutes, 24/7"
        } else if lower.contains("every 5") || lower.contains("5분") {
            title = "5-Minute Health Check"
            expr = "*/5 * * * *"
            human = "Every 5 minutes, 24/7"
        } else if lower.contains("midnight") || lower.contains("자정") || lower.contains("매일 밤") || lower.contains("백업") {
            title = "Nightly Backup"
            expr = "0 0 * * *"
            human = "Every day at 00:00 (midnight)"
        } else if lower.contains("월수금") || lower.contains("mon,wed,fri") {
            title = "Mon / Wed / Fri Routine"
            expr = "0 9 * * 1,3,5"
            human = "Every Monday, Wednesday & Friday at 09:00"
        } else if let aiCron = await synthesizeCronWithAI(promptTopic: promptTopic) {
            title = aiCron.title
            expr = aiCron.expression
            human = aiCron.humanSummary
        }

        let payload: [String: Any] = [
            "format": "studio-cron-schedule-v1",
            "title": title,
            "expression": expr,
            "humanSummary": human,
            "timezone": TimeZone.current.identifier
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioSchedule"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "cron.json")
        try jsonData.write(to: outURL, options: .atomic)

        return StudioLuminaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).cron.json"),
            summaryText: String(localized: "Cron `\(expr)` · \(human)"),
            companionText: nil
        )
    }

    private static func synthesizeCronWithAI(promptTopic: String?) async -> (title: String, expression: String, humanSummary: String)? {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability,
           let topic = promptTopic?.trimmingCharacters(in: .whitespacesAndNewlines), !topic.isEmpty {
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: """
                    Convert the user's schedule request into a standard 5-field UNIX cron expression (min hour day month weekday).
                    Return ONLY 3 lines:
                    TITLE: short schedule name
                    CRON: 5 space-separated fields
                    SUMMARY: clear one-line human description
                    """
                )
                let reply = try await session.respond(to: String(topic.prefix(240)))
                var title = "Scheduled Job"
                var cron = ""
                var summary = ""
                for line in reply.content.components(separatedBy: .newlines) {
                    if line.hasPrefix("TITLE:") { title = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
                    else if line.hasPrefix("CRON:") { cron = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
                    else if line.hasPrefix("SUMMARY:") { summary = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
                }
                if cron.split(whereSeparator: \.isWhitespace).count == 5 {
                    return (title, cron, summary.isEmpty ? cron : summary)
                }
            } catch {
                // Fall back to default cron
            }
        }
        #endif
        return nil
    }

    // MARK: - 5. Protocol Buffers & gRPC Schema Studio (.proto)

    static func parseProtobufSchema(from text: String) -> StudioProtobufDocument {
        var syntax = "proto3"
        var pkg: String?
        if let rx = try? NSRegularExpression(pattern: #"syntax\s*=\s*"([^"]+)""#),
           let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           let r = Range(m.range(at: 1), in: text) {
            syntax = String(text[r])
        }
        if let rx = try? NSRegularExpression(pattern: #"package\s+([A-Za-z0-9_.]+)\s*;"#),
           let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
           let r = Range(m.range(at: 1), in: text) {
            pkg = String(text[r])
        }

        var blocks: [StudioProtoBlock] = []
        let blockPattern = #"(message|enum|service)\s+([A-Za-z_][A-Za-z0-9_]*)\s*\{([^}]*)\}"#
        if let rx = try? NSRegularExpression(pattern: blockPattern) {
            let ns = text as NSString
            for m in rx.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard let kindR = Range(m.range(at: 1), in: text),
                      let nameR = Range(m.range(at: 2), in: text),
                      let bodyR = Range(m.range(at: 3), in: text) else { continue }
                let kind = String(text[kindR])
                let name = String(text[nameR])
                let body = String(text[bodyR])

                if kind == "message" {
                    var fields: [StudioProtoField] = []
                    let fPat = #"(?:(repeated|optional)\s+)?([A-Za-z0-9_.<>]+)\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(\d+)"#
                    if let fRx = try? NSRegularExpression(pattern: fPat) {
                        let bns = body as NSString
                        for fm in fRx.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
                            let lbl = fm.range(at: 1).location != NSNotFound ? bns.substring(with: fm.range(at: 1)) : ""
                            let typeName = bns.substring(with: fm.range(at: 2))
                            let fieldName = bns.substring(with: fm.range(at: 3))
                            let tag = Int(bns.substring(with: fm.range(at: 4))) ?? (fields.count + 1)
                            fields.append(StudioProtoField(id: "\(name).\(fieldName).\(tag)", tag: tag, label: lbl, typeName: typeName, name: fieldName))
                        }
                    }
                    blocks.append(StudioProtoBlock(id: "msg_\(name)", kind: "message", name: name, fields: fields, enumValues: [], rpcs: []))
                } else if kind == "enum" {
                    var vals: [StudioProtoEnumValue] = []
                    let ePat = #"([A-Z0-9_]+)\s*=\s*(\d+)"#
                    if let eRx = try? NSRegularExpression(pattern: ePat) {
                        let bns = body as NSString
                        for em in eRx.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
                            let en = bns.substring(with: em.range(at: 1))
                            let num = Int(bns.substring(with: em.range(at: 2))) ?? 0
                            vals.append(StudioProtoEnumValue(id: "\(name).\(en)", name: en, number: num))
                        }
                    }
                    blocks.append(StudioProtoBlock(id: "enum_\(name)", kind: "enum", name: name, fields: [], enumValues: vals, rpcs: []))
                } else if kind == "service" {
                    var rpcs: [StudioProtoRPC] = []
                    let rPat = #"rpc\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(\s*(stream\s+)?([A-Za-z0-9_.]+)\s*\)\s*returns\s*\(\s*(stream\s+)?([A-Za-z0-9_.]+)\s*\)"#
                    if let rRx = try? NSRegularExpression(pattern: rPat) {
                        let bns = body as NSString
                        for rm in rRx.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
                            let rName = bns.substring(with: rm.range(at: 1))
                            let cStream = rm.range(at: 2).location != NSNotFound
                            let reqT = bns.substring(with: rm.range(at: 3))
                            let sStream = rm.range(at: 4).location != NSNotFound
                            let resT = bns.substring(with: rm.range(at: 5))
                            rpcs.append(StudioProtoRPC(id: "\(name).\(rName)", name: rName, requestType: reqT, responseType: resT, clientStreaming: cStream, serverStreaming: sStream))
                        }
                    }
                    blocks.append(StudioProtoBlock(id: "svc_\(name)", kind: "service", name: name, fields: [], enumValues: [], rpcs: rpcs))
                }
            }
        }

        return StudioProtobufDocument(syntax: syntax, packageName: pkg, blocks: blocks, rawSource: text)
    }

    static func generateSwiftProtobufSnippet(for block: StudioProtoBlock) -> String {
        if block.kind == "enum" {
            let cases = block.enumValues.map { "    case \($0.name.lowercased()) // = \($0.number)" }.joined(separator: "\n")
            return "enum \(block.name): Int, Codable, Sendable {\n\(cases)\n}"
        }
        if block.kind == "service" {
            let funcs = block.rpcs.map { "    func \($0.name.prefix(1).lowercased() + $0.name.dropFirst())(_ request: \($0.requestType)) async throws -> \($0.responseType)" }.joined(separator: "\n")
            return "protocol \(block.name)Client: Sendable {\n\(funcs)\n}"
        }
        let props = block.fields.map { field -> String in
            let swiftType: String = switch field.typeName {
            case "int32", "sint32", "uint32": "Int32"
            case "int64", "sint64", "uint64": "Int64"
            case "double": "Double"
            case "float": "Float"
            case "bool": "Bool"
            case "bytes": "Data"
            case "string": "String"
            default: field.typeName
            }
            let wrapped = field.label == "repeated" ? "[\(swiftType)]" : (field.label == "optional" ? "\(swiftType)?" : swiftType)
            return "    var \(field.name): \(wrapped) // tag #\(field.tag)"
        }.joined(separator: "\n")
        return "struct \(block.name): Codable, Sendable {\n\(props)\n}"
    }

    static func createOrInspectProtobufSchema(
        _ files: [URL],
        promptTopic: String?
    ) async throws -> StudioLuminaEngineResult {
        if let existing = files.first(where: { $0.pathExtension.lowercased() == "proto" }),
           let raw = try? String(contentsOf: existing, encoding: .utf8), !raw.isEmpty {
            let doc = parseProtobufSchema(from: raw)
            return StudioLuminaEngineResult(
                output: makeOutputFile(url: existing, displayFilename: existing.lastPathComponent),
                summaryText: String(localized: "Protobuf (\(doc.syntax)) · \(doc.blocks.count) definitions"),
                companionText: nil
            )
        }

        var protoSource = ""
        if let jsonURL = files.first(where: { $0.pathExtension.lowercased() == "json" }),
           let data = try? Data(contentsOf: jsonURL),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            let rootName = jsonURL.deletingPathExtension().lastPathComponent
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .map(\.capitalized)
                .joined()
            let safeRoot = rootName.isEmpty ? "Payload" : rootName
            if let dict = obj as? [String: Any] {
                protoSource = inferProto3FromJSON(dict, messageName: safeRoot)
            } else if let arr = obj as? [[String: Any]], let first = arr.first {
                protoSource = inferProto3FromJSON(first, messageName: safeRoot)
            }
        }

        if protoSource.isEmpty {
            protoSource = await synthesizeProto3WithAI(files: files, promptTopic: promptTopic)
        }

        let baseName = files.first?.deletingPathExtension().lastPathComponent ?? "StudioService"
        let outURL = makeTempOutputURL(baseName: baseName, ext: "proto")
        try protoSource.write(to: outURL, atomically: true, encoding: .utf8)
        let parsed = parseProtobufSchema(from: protoSource)

        return StudioLuminaEngineResult(
            output: makeOutputFile(url: outURL, displayFilename: "\(baseName).proto"),
            summaryText: String(localized: "Protobuf proto3 · \(max(1, parsed.blocks.count)) messages & RPCs"),
            companionText: nil
        )
    }

    private static func inferProto3FromJSON(_ dict: [String: Any], messageName: String) -> String {
        var lines: [String] = []
        for (idx, key) in dict.keys.sorted().enumerated() {
            let val = dict[key]!
            let snake = key.replacingOccurrences(of: "-", with: "_")
            let pType: String
            if val is Bool { pType = "bool" }
            else if val is Int { pType = "int64" }
            else if val is Double { pType = "double" }
            else if val is [Any] { pType = "repeated string" }
            else { pType = "string" }
            lines.append("  \(pType) \(snake) = \(idx + 1);")
        }
        return """
        syntax = "proto3";
        package studio.v1;

        message \(messageName) {
        \(lines.joined(separator: "\n"))
        }

        message Get\(messageName)Request {
          string id = 1;
        }

        service \(messageName)Service {
          rpc Get\(messageName) (Get\(messageName)Request) returns (\(messageName));
          rpc Stream\(messageName)s (Get\(messageName)Request) returns (stream \(messageName));
        }
        """
    }

    private static func synthesizeProto3WithAI(files: [URL], promptTopic: String?) async -> String {
        #if canImport(FoundationModels)
        if case .available = SystemLanguageModel.default.availability {
            var context = promptTopic ?? "Real-time collaborative media studio gRPC service"
            if let first = files.first, let raw = try? String(contentsOf: first, encoding: .utf8), !raw.isEmpty {
                context = String(raw.prefix(1400))
            }
            do {
                let session = StudioOnDeviceModelProvider.makePermissiveLocalSession(
                    instructions: "Generate a clean, valid proto3 Protocol Buffers schema (.proto) with 1 enum, 2-3 messages, and 1 gRPC service with at least one streaming RPC. Return raw .proto text only without markdown fences."
                )
                let reply = try await session.respond(to: context)
                let cleaned = reply.content
                    .replacingOccurrences(of: "```protobuf", with: "")
                    .replacingOccurrences(of: "```proto", with: "")
                    .replacingOccurrences(of: "```", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.contains("message ") && cleaned.contains("{") {
                    return cleaned
                }
            } catch {
                // Fall back to clean template
            }
        }
        #endif

        return """
        syntax = "proto3";
        package studio.lumina.v1;

        enum JobState {
          JOB_STATE_UNSPECIFIED = 0;
          JOB_STATE_QUEUED = 1;
          JOB_STATE_RUNNING = 2;
          JOB_STATE_COMPLETED = 3;
        }

        message TransformRequest {
          string asset_id = 1;
          string natural_prompt = 2;
          repeated string target_formats = 3;
        }

        message TransformEvent {
          string job_id = 1;
          JobState state = 2;
          double progress = 3;
          string output_uri = 4;
        }

        service StudioTransformService {
          rpc RunTransform (TransformRequest) returns (TransformEvent);
          rpc WatchTransform (TransformRequest) returns (stream TransformEvent);
        }
        """
    }
}
