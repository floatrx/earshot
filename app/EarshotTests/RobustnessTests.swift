import XCTest
@testable import earshot

@MainActor
final class RobustnessTests: XCTestCase {
    private var root: URL!
    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-robust-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func testAnUnreadablePeopleFileIsNeverWiped() throws {
        let file = root.appendingPathComponent("people.json")
        try "{ not json".write(to: file, atomically: true, encoding: .utf8)
        let people = PeopleStore(root: root)
        XCTAssertThrowsError(try people.setAvatar(3, for: "Тарас"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ not json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path + ".bak"))
    }

    func testAnUnreadableProjectFileIsNeverRebuilt() throws {
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        let file = root.appendingPathComponent("Acme/project.json")
        try "{ broken".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try projects.setLook(icon: "star", color: nil, for: "Acme"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "{ broken")
    }

    func testProjectNamesCannotHideOrEscape() throws {
        let projects = ProjectStore(root: root)
        XCTAssertEqual(try projects.create(name: "..Secret").lastPathComponent, "Secret")
        XCTAssertThrowsError(try projects.create(name: ".."))
    }

    func testAJobForADeletedCallIsNeverQueued() throws {
        let runner = PipelineRunner(settings: AppSettings(defaults: UserDefaults(suiteName: "earshot-test-\(UUID())")!))
        let gone = root.appendingPathComponent("Acme/2026-12-08 1915 Запис")
        runner.enqueue(gone)
        XCTAssertNil(runner.current)
        XCTAssertTrue(runner.queue.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))   // no ghost folder
    }
}
