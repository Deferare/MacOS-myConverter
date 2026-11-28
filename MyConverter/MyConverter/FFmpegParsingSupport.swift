import Foundation

enum FFmpegParsingSupport {
    nonisolated static func runCommandOutput(
        runtime: any FFmpegRuntime,
        arguments: [String],
        makeError: (Int32, String) -> Error
    ) throws -> String {
        let result = FFmpegCommandCache.run(runtime: runtime, arguments: arguments)
        guard result.terminationStatus == 0 else {
            throw makeError(result.terminationStatus, result.output)
        }
        return result.output
    }

    nonisolated static func parseEncoders(
        from output: String,
        mediaFlag: Character
    ) -> Set<String> {
        var encoders = Set<String>()
        var hasPassedSeparator = false
        let lines = output.split(separator: "\n")
        let containsSeparator = lines.contains {
            let trimmed = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.count >= 6 && trimmed.allSatisfy({ $0 == "-" })
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if containsSeparator && !hasPassedSeparator {
                if trimmed.count >= 6 && trimmed.allSatisfy({ $0 == "-" }) {
                    hasPassedSeparator = true
                }
                continue
            }

            let parts = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard parts.count >= 2 else { continue }

            let flags = String(parts[0])
            guard flags.count >= 6, flags.first == mediaFlag else { continue }
            let name = String(parts[1])
            guard name != "=" else { continue }
            encoders.insert(name)
        }

        return encoders
    }
}
