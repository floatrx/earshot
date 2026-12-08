import XCTest
@testable import earshot

@MainActor
final class MoveMeetingTests: XCTestCase {
    func testMoveRewritesProjectAndSuffixesAClash() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        let store = MeetingStore(root: root)
        let a = try store.createMeeting(project: "Inbox", appName: "Запис", bundleId: "", mode: .manual, ownerName: "Я")
        let moved = try store.move(a, toProject: "Acme")
        XCTAssertEqual(moved.deletingLastPathComponent().lastPathComponent, "Acme")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path))
        XCTAssertEqual(try ContractIO.load(MeetingFile.self, from: moved.appendingPathComponent("meeting.json")).project, "Acme")

        // Same folder name already in the target → « (2)».
        let b = root.appendingPathComponent("Inbox").appendingPathComponent(a.lastPathComponent)
        try FileManager.default.copyItem(at: moved, to: b)
        XCTAssertEqual(try store.move(b, toProject: "Acme").lastPathComponent, a.lastPathComponent + " (2)")

        // Moving into its own project is a no-op.
        XCTAssertEqual(try store.move(moved, toProject: "Acme"), moved)
    }

    func testProjectLookRoundTrips() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-look-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        try projects.setLook(icon: "brain", color: "teal", for: "Acme")
        XCTAssertEqual(projects.project(named: "Acme")?.file?.icon, "brain")
        XCTAssertEqual(projects.project(named: "Acme")?.file?.color, "teal")
    }
}
