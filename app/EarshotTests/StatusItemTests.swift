import XCTest
@testable import earshot

final class StatusItemTests: XCTestCase {
    func testStatusIconState() {
        XCTAssertEqual(StatusIcon.symbol(recording: true, processing: true), "record.circle.fill")
        XCTAssertEqual(StatusIcon.symbol(recording: false, processing: true), MenuBarSymbols.processing)
        XCTAssertEqual(StatusIcon.symbol(recording: false, processing: false), "waveform")
    }
}

final class DockIconTests: XCTestCase {
    func testDockIconFollowsTheSetting() {
        XCTAssertTrue(DockIcon.whileWindowOpen.showsIcon(windowVisible: true))
        XCTAssertFalse(DockIcon.whileWindowOpen.showsIcon(windowVisible: false))
        XCTAssertTrue(DockIcon.always.showsIcon(windowVisible: false))
        XCTAssertFalse(DockIcon.never.showsIcon(windowVisible: true))
    }
}
