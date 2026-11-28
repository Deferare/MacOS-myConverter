#if os(macOS)
import Foundation

extension ProcessCommandRunner {
    nonisolated static func runCommandSync(
        path: String,
        arguments: [String]
    ) -> (terminationStatus: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        let readHandle = outputPipe.fileHandleForReading
        let writeHandle = outputPipe.fileHandleForWriting
        defer {
            try? readHandle.close()
            try? writeHandle.close()
        }

        do {
            try process.run()
            try? writeHandle.close()
            let outputData = (try? readHandle.readToEnd()) ?? Data()
            process.waitUntilExit()
            let output = String(decoding: outputData, as: UTF8.self)
            return (process.terminationStatus, output)
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
#endif
