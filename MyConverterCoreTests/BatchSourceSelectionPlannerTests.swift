import Foundation
import Testing
@testable import MyConverterCore

@Suite("BatchSourceSelectionPlanner")
struct BatchSourceSelectionPlannerTests {
    @Test
    func resolveReturnsNilWithoutPrimarySource() {
        let selection = BatchSourceSelectionPlanner.resolve(
            primarySourceURL: nil,
            queuedSourceURLs: [makeURL("queued.mp4")],
            completedSourceIDs: []
        )

        #expect(selection == nil)
    }

    @Test
    func resolveKeepsAllSourcesWhenNothingWasCompleted() {
        let first = makeURL("first.mp4")
        let second = makeURL("second.mp4")

        let selection = BatchSourceSelectionPlanner.resolve(
            primarySourceURL: first,
            queuedSourceURLs: [second],
            completedSourceIDs: []
        )

        #expect(
            selection == BatchSourceSelection(
                allSourceURLs: [first, second],
                sourceURLs: [first, second],
                shouldResumePartialBatch: false
            )
        )
    }

    @Test
    func resolveResumesOnlyRemainingSourcesWhenBatchIsPartiallyCompleted() {
        let first = makeURL("first.mp4")
        let second = makeURL("second.mp4")
        let third = makeURL("third.mp4")

        let selection = BatchSourceSelectionPlanner.resolve(
            primarySourceURL: first,
            queuedSourceURLs: [second, third],
            completedSourceIDs: [first.standardizedFileURL.path]
        )

        #expect(
            selection == BatchSourceSelection(
                allSourceURLs: [first, second, third],
                sourceURLs: [second, third],
                shouldResumePartialBatch: true
            )
        )
    }

    @Test
    func resolveRestartsEntireBatchWhenEverythingWasAlreadyCompleted() {
        let first = makeURL("first.mp4")
        let second = makeURL("second.mp4")

        let selection = BatchSourceSelectionPlanner.resolve(
            primarySourceURL: first,
            queuedSourceURLs: [second],
            completedSourceIDs: [
                first.standardizedFileURL.path,
                second.standardizedFileURL.path
            ]
        )

        #expect(
            selection == BatchSourceSelection(
                allSourceURLs: [first, second],
                sourceURLs: [first, second],
                shouldResumePartialBatch: false
            )
        )
    }

    @Test
    func resolveUsesInjectedSourceIdentifierForCompletedMatching() {
        let first = URL(fileURLWithPath: "/tmp/exports/../exports/first.mp4")
        let second = URL(fileURLWithPath: "/tmp/exports/second.mp4")

        let selection = BatchSourceSelectionPlanner.resolve(
            primarySourceURL: first,
            queuedSourceURLs: [second],
            completedSourceIDs: ["/tmp/exports/first.mp4"],
            sourceIdentifier: { $0.standardizedFileURL.path }
        )

        #expect(selection?.sourceURLs == [second])
        #expect(selection?.shouldResumePartialBatch == true)
    }

    private func makeURL(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/\(name)")
    }
}
