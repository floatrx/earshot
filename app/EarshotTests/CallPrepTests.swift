import XCTest
@testable import earshot

@MainActor
final class CallPrepTests: XCTestCase {
    private let summary = """
    # Зустріч «Реліз» — вижимка

    ## Задачі

    ### 1. Сховати Apple Pay
    **Хто:** Ігор · **Звідки:** 01:20

    ### 2. Оновити сторінку статусу
    **Хто:** не призначено · обговорили, ніхто не взяв · **Звідки:** 03:22

    ## Відкриті питання

    - Хто оновлює сторінку **статусу**?
    - Чи потрібна окрема комунікація?

    ## Ризики
    - не питання
    """

    func testPrepFromTheLastProcessedCall() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-prep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try ProjectStore(root: root).create(name: "Test")
        let store = MeetingStore(root: root)
        let old = try store.createMeeting(project: "Test", appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я",
                                          at: Date(timeIntervalSinceNow: -3 * 86_400))
        try summary.write(to: old.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        // A newer call without a summary (still processing) is not «the last call».
        let fresh = try store.createMeeting(project: "Test", appName: "Meet", bundleId: "", mode: .call, ownerName: "Я")
        try NotesStore.setStatus(.doing, for: fresh)
        let task = try XCTUnwrap(store.load(old)?.tasks.first)
        try NotesStore.setTask(task, done: true, in: old)
        try NotesStore.add("чекаю дизайн", to: old)

        let prep = try XCTUnwrap(CallPrep.make(project: "Test", meetings: store))
        XCTAssertTrue(prep.lastCall.url.isSameFolder(old))
        XCTAssertEqual(prep.openTasks.map(\.title), ["Оновити сторінку статусу"])     // the done one is gone
        XCTAssertEqual(prep.questions, ["Хто оновлює сторінку статусу?", "Чи потрібна окрема комунікація?"])
        XCTAssertEqual(prep.latestNote, "чекаю дизайн")
        XCTAssertEqual(prep.todo, 1)
        XCTAssertEqual(prep.doing, 1)
        XCTAssertEqual(prep.age(), "3 дн тому")

        XCTAssertNil(CallPrep.make(project: "Test", meetings: store, excluding: old))   // nothing else is processed
        XCTAssertNil(CallPrep.make(project: ProjectStore.inbox, meetings: store))
    }
}
