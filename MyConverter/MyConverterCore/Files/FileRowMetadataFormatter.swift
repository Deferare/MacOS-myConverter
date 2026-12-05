import Foundation

nonisolated enum FileRowMetadataFormatter {
    static func formatByteCount(_ byteCount: Int64) -> String {
        max(0, byteCount).formatted(.byteCount(style: .file))
    }

    static func formatSizeComparison(
        sourceBytes: Int64?,
        outputBytes: Int64?
    ) -> String? {
        guard let sourceBytes, sourceBytes >= 0 else {
            return outputBytes.map(formatByteCount)
        }

        let sourceText = formatByteCount(sourceBytes)
        guard let outputBytes, outputBytes >= 0 else {
            return sourceText
        }

        let outputText = formatByteCount(outputBytes)
        return "\(sourceText) → \(outputText)"
    }

    static func formatEstimatedSizeComparison(
        sourceBytes: Int64?,
        estimatedOutputBytes: Int64?
    ) -> String? {
        guard let sourceBytes, sourceBytes >= 0 else {
            return estimatedOutputBytes.flatMap { $0 > 0 ? "~\(formatByteCount($0))" : nil }
        }

        let sourceText = formatByteCount(sourceBytes)
        guard let estimatedOutputBytes, estimatedOutputBytes > 0 else {
            return sourceText
        }

        return "\(sourceText) → ~\(formatByteCount(estimatedOutputBytes))"
    }

    static func formatDuration(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 0.5, seconds <= 3_153_600_000 else { return nil }
        let totalSeconds = Int(seconds.rounded())
        return Duration.seconds(totalSeconds).formatted(
            .time(pattern: totalSeconds >= 3600 ? .hourMinuteSecond : .minuteSecond)
        )
    }

    static func formatDimensions(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        return "\(width)×\(height)"
    }

    static func formatRowSubtitle(
        sourceURL: URL,
        sourceMetadata: FileRowMetadataLoader.SourceMetadata?,
        completedOutputURL: URL?,
        resolvedOutputSizeBytes: Int64?,
        estimateConfig: OutputSizeEstimator.RowEstimateConfig?
    ) -> String? {
        if completedOutputURL != nil,
           let comparison = formatSizeComparison(
               sourceBytes: sourceMetadata?.sizeBytes,
               outputBytes: resolvedOutputSizeBytes
           ) {
            return comparison
        }

        let estimatedOutputSizeBytes: Int64? = if completedOutputURL == nil,
                                                  let estimateConfig,
                                                  let sourceMetadata {
            OutputSizeEstimator.estimateSingleFileBytes(
                url: sourceURL,
                metadata: sourceMetadata,
                config: estimateConfig
            )
        } else {
            nil
        }

        var parts = sourceMetadata?.detailParts ?? []
        if let sizeText = formatEstimatedSizeComparison(
            sourceBytes: sourceMetadata?.sizeBytes,
            estimatedOutputBytes: estimatedOutputSizeBytes
        ) {
            parts.append(sizeText)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
