#if os(iOS) && MYCONVERTER_IOS_FFMPEG_BRIDGE
import Foundation

extension EmbeddedFFmpegBridge {
    nonisolated static let maximumRetainedOutputBytes = 262_144
    nonisolated static let maximumLineBufferBytes = 65_536

    nonisolated static func appendBounded(
        _ buffer: inout Data,
        chunk: Data,
        maximumBytes: Int
    ) {
        guard maximumBytes > 0 else {
            buffer.removeAll(keepingCapacity: true)
            return
        }

        if chunk.count >= maximumBytes {
            buffer = Data(chunk.suffix(maximumBytes))
            return
        }

        buffer.append(chunk)
        let overflow = buffer.count - maximumBytes
        if overflow > 0 {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + overflow))
        }
    }

    nonisolated static func consumeCompleteLines(from buffer: inout Data) -> [String] {
        var lines: [String] = []
        let newline: UInt8 = 0x0A
        var lineStart = buffer.startIndex

        while let newlineIndex = buffer[lineStart...].firstIndex(of: newline) {
            let lineData = buffer[lineStart..<newlineIndex]
            let text = String(decoding: lineData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                lines.append(text)
            }
            lineStart = buffer.index(after: newlineIndex)
        }

        if lineStart > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex..<lineStart)
        }

        return lines
    }
}
#endif
