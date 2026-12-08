import XCTest
@testable import earshot

final class TranscriptTests: XCTestCase {
    func testSplitsIntoTurnsWithMarkdown() {
        let text = "# Транскрипт — X\n\n**[00:12] Марта:** Почнемо.\n\n**[00:20] Ігор:** Платежі *ще* ні.\n"
        let turns = TranscriptDocument.turns(from: text)
        XCTAssertEqual(turns.count, 3)
        XCTAssertEqual(String(turns[1].text.characters), "[00:12] Марта: Почнемо.")
        XCTAssertTrue(turns[0].isHeading)
    }

    func testLargeTranscriptParsesFast() {
        let line = "**[12:34] Спікер B:** " + String(repeating: "слово ", count: 30)
        let text = Array(repeating: line, count: 2000).joined(separator: "\n\n")
        let start = Date()
        XCTAssertEqual(TranscriptDocument.turns(from: text).count, 2000)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }
}
