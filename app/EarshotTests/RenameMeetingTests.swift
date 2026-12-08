import XCTest
@testable import earshot

@MainActor
final class RenameMeetingTests: XCTestCase {
    func testTitleWinsOverTopicAndBlankRestoresTheTopic() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-rename-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try ProjectStore(root: root).create(name: "Test")
        let store = MeetingStore(root: root)
        let dir = try store.createMeeting(project: "Test", appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я")
        try store.update(dir) { $0.topic = "Паттерн аналітики" }
        func ref() -> MeetingRef { store.meetings(in: "Test").first { $0.title == dir.lastPathComponent }! }

        XCTAssertEqual(ref().subtitle, "Паттерн аналітики")
        try store.rename(dir, title: "  Синк з TL ", description: "про звіти")
        XCTAssertEqual(ref().subtitle, "Синк з TL")
        XCTAssertEqual(ref().meeting?.description, "про звіти")
        try store.rename(dir, title: " ", description: "")
        XCTAssertEqual(ref().subtitle, "Паттерн аналітики")
        XCTAssertNil(ref().meeting?.description)
        XCTAssertEqual(ref().meeting?.topic, "Паттерн аналітики")   // the pipeline's field is untouched
    }
}
