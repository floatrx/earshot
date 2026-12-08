import XCTest
@testable import earshot

final class AIHandoffTests: XCTestCase {
    private func ref(note: String? = nil) -> MeetingRef {
        var m = MeetingFile(project: "Acme", appName: "Запис", bundleId: "", mode: .manual,
                            startedAt: "2026-12-08T19:15:34+02:00", endedAt: "2026-12-08T19:26:09+02:00",
                            tracks: ["system": "system.caf"], trackStartOffsets: [:], ownerName: "Andrew")
        m.topic = "Паттерн аналітики"
        m.description = note
        return MeetingRef(url: URL(fileURLWithPath: "/Users/x/Meetings/Acme/2026-12-08 1915 Запис"), meeting: m)
    }

    func testFullPromptCarriesBothPathsInBackticks() {
        let text = AIHandoff.text(for: ref(note: "синк з TL"), people: ["Andrew", "Остап (TL)"])
        XCTAssertTrue(text.hasPrefix("Візьми як референс до задачі дзвінок «Паттерн аналітики» (Acme, 2026-12-08, учасники: Andrew, Остап (TL))."), text)
        XCTAssertTrue(text.contains("Мій опис дзвінка: синк з TL"))
        XCTAssertTrue(text.contains("Вижимка: `/Users/x/Meetings/Acme/2026-12-08 1915 Запис/summary.md`"))
        XCTAssertTrue(text.contains("Повна розмова: `/Users/x/Meetings/Acme/2026-12-08 1915 Запис/transcript-clean.md`"))
        XCTAssertTrue(text.hasSuffix("Задачі — у розділі «Задачі» вижимки; візьми ту, яку я назву."))
    }

    func testSummaryOnlyAndPathsOnly() {
        let s = AIHandoff.text(for: ref(), people: [], kind: .summaryOnly)
        XCTAssertFalse(s.contains("transcript-clean.md"))
        XCTAssertFalse(s.contains("Мій опис"))
        XCTAssertFalse(s.contains("учасники"))
        XCTAssertEqual(AIHandoff.text(for: ref(), people: [], kind: .pathsOnly).split(separator: "\n").count, 2)
    }
}
