import XCTest
@testable import earshot

@MainActor
final class ProjectRenameTests: XCTestCase {
    private var root: URL!
    private var projects: ProjectStore!
    private var meetings: MeetingStore!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-rename-project-\(UUID().uuidString)")
        projects = ProjectStore(root: root)
        try projects.create(name: "Test")
        try projects.create(name: "Other")
        meetings = MeetingStore(root: root)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func call(in project: String) throws -> URL {
        try meetings.createMeeting(project: project, appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я")
    }

    func testRenameMovesFolderAndRetagsEveryFile() throws {
        let dir = try call(in: "Test")
        try NotesStore.add("контекст", to: dir)
        try projects.setLook(icon: "star", color: "blue", for: "Test")

        XCTAssertEqual(try projects.rename("Test", to: "  Alpha "), "Alpha")

        XCTAssertNil(projects.project(named: "Test"))
        let p = try XCTUnwrap(projects.project(named: "Alpha"))
        XCTAssertEqual(p.file?.name, "Alpha")
        XCTAssertEqual(p.file?.icon, "star")                                  // the look survives
        let ref = try XCTUnwrap(meetings.meetings(in: "Alpha").first)
        XCTAssertEqual(ref.meeting?.project, "Alpha")
        XCTAssertEqual(ref.commentCount, 1)                                    // notes travel with the folder
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Test").path))
    }

    func testArchivedCallsFollowAndRestoreIntoTheNewName() throws {
        let archived = try meetings.archive(try call(in: "Test"))
        try projects.rename("Test", to: "Alpha")
        let moved = try XCTUnwrap(meetings.archived().first)
        XCTAssertEqual(moved.meeting?.project, "Alpha")
        XCTAssertNotEqual(moved.url, archived)
        let restored = try meetings.restore(moved.url)
        XCTAssertEqual(restored.deletingLastPathComponent().lastPathComponent, "Alpha")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Test").path))
    }

    func testCaseOnlyRename() throws {
        _ = try call(in: "Test")
        XCTAssertEqual(try projects.rename("Test", to: "TEST"), "TEST")
        XCTAssertEqual(meetings.meetings(in: "TEST").first?.meeting?.project, "TEST")
        XCTAssertEqual(projects.projects.map(\.name).filter { $0.lowercased() == "test" }, ["TEST"])
    }

    func testRefusals() throws {
        XCTAssertThrowsError(try projects.rename("Test", to: "other"))      // clash, any case
        XCTAssertThrowsError(try projects.rename("Test", to: " .. "))       // nothing usable left
        XCTAssertThrowsError(try projects.rename("Test", to: "Inbox"))
        XCTAssertThrowsError(try projects.rename(ProjectStore.inbox, to: "Main"))
        XCTAssertEqual(try projects.rename("Test", to: "Test"), "Test")      // no-op
        XCTAssertNotNil(projects.project(named: "Test"))
    }
}
