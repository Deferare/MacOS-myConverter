import Foundation
import Testing
@testable import MyConverterCore

@Suite("MyConverterCore")
struct MyConverterCoreTests {
    @Test
    func outputDestinationHandleStandardizesURL() {
        let rawURL = URL(filePath: "/tmp/../tmp/example", directoryHint: .notDirectory)
        let handle = OutputDestinationHandle(url: rawURL)

        #expect(handle.kind == .folder)
        #expect(handle.url == rawURL.standardizedFileURL)
        #expect(handle.bookmarkData == nil)
    }

    @Test
    func unavailableFFmpegErrorDescriptionPreservesMessage() {
        let error = FFmpegRuntimeError.unavailable("bridge unavailable")
        #expect(error.errorDescription == "bridge unavailable")
    }

    @Test
    func inProcessRuntimeProviderDefaultsToUnavailableBridge() {
        #expect(InProcessFFmpegRuntime.makeIfAvailable() == nil)
    }
}
