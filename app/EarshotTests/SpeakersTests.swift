import XCTest
@testable import earshot

@MainActor
final class SpeakersTests: XCTestCase {
    var root: URL!
    var projects: ProjectStore!
    var store: MeetingStore!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-speakers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        store = MeetingStore(root: root)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func meeting() throws -> URL {
        let dir = try store.createMeeting(project: "Acme", appName: "Zoom", bundleId: "us.zoom.xos", mode: .call,
                                          ownerName: "Андрій")
        try FileManager.default.copyItem(at: pipelineFixtures.appendingPathComponent("speakers.json"),
                                         to: dir.appendingPathComponent("speakers.json"))
        return dir
    }

    func testConfirmWritesSpeakersAndRoster() throws {
        let dir = try meeting()
        var enqueued: [(URL, String?)] = []
        try store.confirmSpeakers(in: dir, [SpeakerChoice(id: "S2", name: "Оля", role: "Дизайнер")],
                                  projects: projects) { enqueued.append(($0, $1)) }
        let file = try ContractIO.load(SpeakersFile.self, from: dir.appendingPathComponent("speakers.json"))
        let s2 = file.speakers.first { $0.id == "S2" }!
        XCTAssertEqual(s2.name, "Оля")
        XCTAssertEqual(s2.role, "Дизайнер")
        XCTAssertTrue(s2.confirmed)
        XCTAssertFalse(s2.isUnknown)
        XCTAssertEqual(file.speakers.first { $0.id == "S1" }?.confirmed, false)   // untouched
        let roster = try ContractIO.load(ProjectFile.self, from: root.appendingPathComponent("Acme/project.json"))
        XCTAssertTrue(roster.people.contains(Person(name: "Оля", role: "Дизайнер")))
    }

    func testNewPersonAddedOnceAcrossMeetings() throws {
        for _ in 0..<2 {
            let dir = try meeting()
            try store.confirmSpeakers(in: dir, [SpeakerChoice(id: "S2", name: "Оля", role: nil)],
                                      projects: projects) { _, _ in }
        }
        let roster = try ContractIO.load(ProjectFile.self, from: root.appendingPathComponent("Acme/project.json"))
        XCTAssertEqual(roster.people.filter { $0.name == "Оля" }.count, 1)
    }

    func testConfirmEnqueuesFromClean() throws {
        let dir = try meeting()
        var enqueued: [(URL, String?)] = []
        try store.confirmSpeakers(in: dir, [SpeakerChoice(id: "S1", name: "Тарас", role: "PM")],
                                  projects: projects) { enqueued.append(($0, $1)) }
        XCTAssertEqual(enqueued.count, 1)
        XCTAssertEqual(enqueued.first?.0, dir)
        XCTAssertEqual(enqueued.first?.1, "clean")
    }

    func testSpeakersEncodeNullsForThePipeline() throws {
        let dir = try meeting()
        try store.confirmSpeakers(in: dir, [SpeakerChoice(id: "S1", name: "Тарас", role: nil)],
                                  projects: projects) { _, _ in }
        let json = try String(contentsOf: dir.appendingPathComponent("speakers.json"), encoding: .utf8)
        XCTAssertTrue(json.contains("\"role\" : null"), json)    // the pipeline's strict loader needs every key
    }
}
