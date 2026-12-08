import XCTest
@testable import earshot

@MainActor
final class ArchiveTests: XCTestCase {
    func testArchiveHidesRestoreReturnsDeleteRemoves() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-archive-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        let store = MeetingStore(root: root)
        let call = try store.createMeeting(project: "Acme", appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я")

        let archived = try store.archive(call)
        XCTAssertTrue(store.isArchived(archived))
        XCTAssertTrue(store.meetings(in: "Acme").isEmpty)                 // gone from the project
        XCTAssertEqual(store.archived().map(\.title), [call.lastPathComponent])
        projects.reload()
        XCTAssertFalse(projects.projects.contains { $0.name.hasPrefix(".") })   // the archive is not a project
        XCTAssertTrue(PipelineRunner.unfinishedMeetings(root: root).isEmpty)

        let back = try store.restore(archived)
        XCTAssertEqual(back.deletingLastPathComponent().lastPathComponent, "Acme")
        XCTAssertTrue(store.archived().isEmpty)

        try store.deletePermanently(back)
        XCTAssertFalse(FileManager.default.fileExists(atPath: back.path))
        XCTAssertTrue(store.meetings(in: "Acme").isEmpty)
    }
}
