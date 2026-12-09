import XCTest
@testable import earshot

@MainActor
final class NotesTests: XCTestCase {
    private var root: URL!
    private var store: MeetingStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-notes-\(UUID().uuidString)")
        try ProjectStore(root: root).create(name: "Test")
        try ProjectStore(root: root).create(name: "Other")
        store = MeetingStore(root: root)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func call() throws -> URL {
        try store.createMeeting(project: "Test", appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я")
    }

    func testACallWithoutNotesIsTodo() throws {
        let dir = try call()
        let ref = store.load(dir)!
        XCTAssertNil(ref.notes)
        XCTAssertEqual(ref.callStatus, .todo)
        XCTAssertEqual(ref.commentCount, 0)
    }

    func testStatusChangeIsLoggedOnceAndSurvivesReload() throws {
        let dir = try call()
        try NotesStore.setStatus(.doing, for: dir)
        try NotesStore.setStatus(.doing, for: dir)   // same status: nothing new in the feed
        try NotesStore.setStatus(.done, for: dir)
        let notes = try XCTUnwrap(store.load(dir)?.notes)
        XCTAssertEqual(notes.status, .done)
        XCTAssertEqual(notes.entries.map(\.to), [.doing, .done])
        XCTAssertEqual(notes.entries.map(\.from), [.todo, .doing])
        XCTAssertEqual(notes.comments.count, 0)
    }

    func testCommentsAddEditDelete() throws {
        let dir = try call()
        XCTAssertNil(try NotesStore.add("   ", to: dir))                    // blank: not added
        let added = try XCTUnwrap(NotesStore.add(" Завести тікет ", to: dir))
        let id = try XCTUnwrap(added.entries.first?.id)
        XCTAssertEqual(added.entries.first?.text, "Завести тікет")
        try NotesStore.update(id, text: "Завести тікет до пт", in: dir)
        XCTAssertEqual(store.load(dir)?.notes?.comments.first?.text, "Завести тікет до пт")
        XCTAssertEqual(store.load(dir)?.commentCount, 1)
        try NotesStore.update(id, text: " ", in: dir)                       // blank edit deletes
        XCTAssertEqual(store.load(dir)?.commentCount, 0)
        try NotesStore.add("ще одна", to: dir)
        let second = try XCTUnwrap(store.load(dir)?.notes?.comments.first?.id)
        try NotesStore.delete(second, in: dir)
        XCTAssertEqual(store.load(dir)?.commentCount, 0)
    }

    func testStatusLinesCannotBeEditedAsComments() throws {
        let dir = try call()
        let notes = try NotesStore.setStatus(.doing, for: dir)
        try NotesStore.update(notes.entries[0].id, text: "hack", in: dir)
        XCTAssertNil(store.load(dir)?.notes?.entries.first?.text)
    }

    func testUnreadableFileIsBackedUpNotLost() throws {
        let dir = try call()
        try Data("{ broken".utf8).write(to: NotesStore.url(dir))
        try NotesStore.add("нова", to: dir)
        let backup = NotesStore.url(dir).appendingPathExtension("bak")
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{ broken")
        XCTAssertEqual(store.load(dir)?.commentCount, 1)
    }

    func testNotesTravelWithMoveArchiveRestore() throws {
        let dir = try call()
        try NotesStore.setStatus(.doing, for: dir)
        try NotesStore.add("контекст", to: dir)
        let moved = try store.move(dir, toProject: "Other")
        let archived = try store.archive(moved)
        let restored = try store.restore(archived)
        let ref = try XCTUnwrap(store.load(restored))
        XCTAssertEqual(ref.callStatus, .doing)
        XCTAssertEqual(ref.commentCount, 1)
    }
}
