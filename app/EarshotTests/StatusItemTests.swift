import XCTest
@testable import earshot

final class StatusItemTests: XCTestCase {
    func testStatusIconState() {
        XCTAssertEqual(StatusIcon.symbol(recording: true, processing: true), "record.circle.fill")
        XCTAssertEqual(StatusIcon.symbol(recording: false, processing: true), MenuBarSymbols.processing)
        XCTAssertEqual(StatusIcon.symbol(recording: false, processing: false), "waveform")
    }
}
