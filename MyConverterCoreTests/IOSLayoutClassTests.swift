import CoreFoundation
import Testing
@testable import MyConverterCore

@Suite("IOSLayoutClass")
struct IOSLayoutClassTests {
    @Test
    func compactLayoutUsesCompactSizeClass() {
        let layout = IOSLayoutClass.resolve(
            hasCompactWidth: true,
            availableWidth: 820
        )

        #expect(layout == .compact)
    }

    @Test
    func compactLayoutUsesNarrowWidthEvenWithoutCompactSizeClass() {
        let layout = IOSLayoutClass.resolve(
            hasCompactWidth: false,
            availableWidth: 390
        )

        #expect(layout == .compact)
    }

    @Test
    func regularLayoutRequiresWideRegularWidth() {
        let layout = IOSLayoutClass.resolve(
            hasCompactWidth: false,
            availableWidth: 900
        )

        #expect(layout == .regular)
    }
}
