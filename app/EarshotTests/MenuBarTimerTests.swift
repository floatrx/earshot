import XCTest
@testable import earshot

@MainActor
final class MenuBarTimerTests: XCTestCase {
    func testDigitsHaveEqualWidthSoTheStatusItemDoesNotJitter() {
        let widths = ["1:11", "4:08", "0:00", "7:59"].map { MenuBarTimer.image($0).size.width }
        XCTAssertEqual(Set(widths).count, 1, "widths: \(widths)")
    }

    func testImageFollowsTheMenuBarTint() {
        XCTAssertTrue(MenuBarTimer.image("0:01").isTemplate)
    }
}
