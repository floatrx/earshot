import XCTest
@testable import earshot

@MainActor
final class SummaryTasksTests: XCTestCase {
    private let summary = """
    # Зустріч «Реліз» — вижимка

    ## TL;DR
    1. Щось.

    ## Задачі

    ### 1. Сховати Apple Pay за фіча-флагом
    **Хто:** Ігор · **Звідки:** 01:20, 01:41
    **Контекст:** подвійні списання.

    ### 2. Оновити сторінку статусу
    **Хто:** не призначено · обговорили, ніхто не взяв · **Звідки:** 03:22

    ### 3. Без рядка «Хто»

    ## Обговорені теми

    ### 1. Тема (00:00–01:00)
    **Хто:** не задача
    """

    func testParseTakesOnlyTheTasksSection() {
        let tasks = SummaryTasks.parse(summary)
        XCTAssertEqual(tasks.map(\.title), ["Сховати Apple Pay за фіча-флагом", "Оновити сторінку статусу", "Без рядка «Хто»"])
        XCTAssertEqual(tasks.map(\.owner), ["Ігор", nil, nil])
        XCTAssertEqual(tasks.map(\.unassigned), [false, true, false])
        XCTAssertTrue(SummaryTasks.parse("## Задачі\n\nЗадач не обговорювали.\n").isEmpty)
    }

    func testCheckingTasksDrivesProgressAndFeed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-tasks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try ProjectStore(root: root).create(name: "Test")
        let store = MeetingStore(root: root)
        let dir = try store.createMeeting(project: "Test", appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я")
        try summary.write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        let tasks = try XCTUnwrap(store.load(dir)?.tasks)
        XCTAssertEqual(store.load(dir)?.taskProgress?.done, 0)

        try NotesStore.setTask(tasks[0], done: true, in: dir)
        try NotesStore.setTask(tasks[0], done: true, in: dir)          // twice: one entry
        XCTAssertEqual(store.load(dir)?.taskProgress?.done, 1)
        XCTAssertEqual(store.load(dir)?.notes?.entries.filter(\.isTaskChange).count, 1)
        XCTAssertEqual(store.load(dir)?.commentCount, 0)                 // task lines are not comments

        for t in tasks.dropFirst() { try NotesStore.setTask(t, done: true, in: dir) }
        XCTAssertTrue(store.load(dir)?.allTasksDone ?? false)
        try NotesStore.setTask(tasks[1], done: false, in: dir)
        XCTAssertFalse(store.load(dir)?.allTasksDone ?? true)
        XCTAssertEqual(store.load(dir)?.notes?.entries.last?.done, false)
    }
}
