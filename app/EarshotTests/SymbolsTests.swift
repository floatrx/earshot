import AppKit
import XCTest
@testable import earshot

final class SymbolsTests: XCTestCase {
    /// `waveform.badge.ellipsis` does not exist and left an empty grey item in the menu bar while processing.
    func testEverySymbolWeShowExists() {
        let names = [MenuBarSymbols.idle, MenuBarSymbols.processing, MenuBarSymbols.recording] + ProjectLook.icons
        for name in names {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }
}
