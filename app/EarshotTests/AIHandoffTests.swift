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

    func testNotesAndStatusGoIntoThePrompt() {
        var r = ref()
        r.notes = NotesFile(status: .doing, entries: [
            NoteEntry(at: "2026-12-09T10:14:00+02:00", from: .todo, to: .doing),
            NoteEntry(at: "2026-12-09T12:02:00+02:00", text: "чекаю дизайн"),
        ])
        let text = AIHandoff.text(for: r, people: [])
        XCTAssertTrue(text.contains("Статус: В роботі."), text)
        XCTAssertTrue(text.contains("Мої замітки:\n- 2026-12-09 12:02: чекаю дизайн"), text)
        XCTAssertFalse(text.contains("TODO →"))                               // status lines are not notes
        XCTAssertFalse(AIHandoff.text(for: r, people: [], kind: .pathsOnly).contains("замітки"))
    }

    func testNotesFileIsReferencedWhenThereAreComments() {
        var r = ref()
        let path = "/Users/x/Meetings/Acme/2026-12-08 1915 Запис/notes.json"
        XCTAssertFalse(AIHandoff.text(for: r, people: []).contains("notes.json"))          // no notes: no reference
        r.notes = NotesFile(status: .doing, entries: [NoteEntry(at: "2026-12-09T10:14:00+02:00", from: .todo, to: .doing)])
        XCTAssertFalse(AIHandoff.text(for: r, people: []).contains("notes.json"))          // only a status line
        r.notes?.entries.append(NoteEntry(at: "2026-12-09T12:02:00+02:00", text: "чекаю дизайн"))
        XCTAssertTrue(AIHandoff.text(for: r, people: []).contains("Мої коментарі до дзвінка: `\(path)`"))
        XCTAssertTrue(AIHandoff.text(for: r, people: [], kind: .summaryOnly).contains("`\(path)`"))
        XCTAssertEqual(AIHandoff.text(for: r, people: [], kind: .pathsOnly).split(separator: "\n").last.map(String.init),
                       "`\(path)`")
    }
}
