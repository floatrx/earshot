import XCTest
@testable import earshot

/// The pipeline's JSON fixtures, shared by both test suites.
let pipelineFixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("pipeline/tests/fixtures")

final class ContractsTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testDecodesPipelineFixtures() throws {
        let project = try ContractIO.load(ProjectFile.self, from: pipelineFixtures.appendingPathComponent("project.json"))
        XCTAssertEqual(project.name, "Acme")
        XCTAssertEqual(project.people.first?.role, "PM")

        let meeting = try ContractIO.load(MeetingFile.self, from: pipelineFixtures.appendingPathComponent("meeting.json"))
        XCTAssertEqual(meeting.mode, .call)
        XCTAssertEqual(meeting.trackStartOffsets["system"], 0.018)
        XCTAssertNotNil(meeting.endedAt)

        let imported = try ContractIO.load(MeetingFile.self,
                                           from: pipelineFixtures.appendingPathComponent("meeting-import.json"))
        XCTAssertEqual(imported.mode, .import)
        XCTAssertNil(imported.endedAt)
        XCTAssertNil(imported.tracks["mic"])

        let speakers = try ContractIO.load(SpeakersFile.self, from: pipelineFixtures.appendingPathComponent("speakers.json"))
        XCTAssertEqual(speakers.speakers.map(\.id), ["ME", "S1", "S2"])
        XCTAssertEqual(speakers.speakers.filter(\.isUnknown).map(\.id), ["S2"])
        XCTAssertEqual(speakers.speakers[1].samples.first?.text, "я скину макети до п'ятниці")

        let status = try ContractIO.load(StatusFile.self, from: pipelineFixtures.appendingPathComponent("status.json"))
        XCTAssertEqual(status.steps["transcribe"]?.state, .failed)
        XCTAssertEqual(status.steps["transcribe"]?.retryable, true)
    }

    func testRejectsUnknownVersion() throws {
        let url = root.appendingPathComponent("project.json")
        try Data(#"{"version":2,"name":"X","people":[],"lastBundleIds":[]}"#.utf8).write(to: url)
        XCTAssertThrowsError(try ContractIO.load(ProjectFile.self, from: url))
    }

    @MainActor
    func testFolderNameCollisionAddsSuffix() throws {
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        let store = MeetingStore(root: root)
        let date = ISO8601DateFormatter().date(from: "2026-12-08T13:30:05Z")!
        let a = try store.createMeeting(project: "Acme", appName: "Zoom", bundleId: "us.zoom.xos",
                                        mode: .call, ownerName: "Андрій", at: date)
        let b = try store.createMeeting(project: "Acme", appName: "Zoom", bundleId: "us.zoom.xos",
                                        mode: .call, ownerName: "Андрій", at: date)
        XCTAssertEqual(b.lastPathComponent, a.lastPathComponent + " (2)")
        let meeting = try ContractIO.load(MeetingFile.self, from: a.appendingPathComponent("meeting.json"))
        XCTAssertEqual(meeting.tracks, ["mic": "mic.caf", "system": "system.caf"])
        XCTAssertEqual(store.meetings(in: "Acme").count, 2)
    }

    @MainActor
    func testAddPersonDeduplicatesByName() throws {
        let store = ProjectStore(root: root)
        try store.create(name: "Acme")
        try store.addPerson(Person(name: "Тарас", role: "PM"), to: "Acme")
        try store.addPerson(Person(name: "тарас", role: "TL"), to: "Acme")
        try store.addPerson(Person(name: "Оля", role: nil), to: "Acme")
        let file = try ContractIO.load(ProjectFile.self,
                                       from: root.appendingPathComponent("Acme/project.json"))
        XCTAssertEqual(file.people.map(\.name), ["Тарас", "Оля"])
        XCTAssertEqual(file.people.first?.role, "TL")   // a later role updates the person
        XCTAssertEqual(store.projects.map(\.name), ["Acme"])
    }

    func testKeychainRoundTrip() throws {
        let kc = Keychain(service: "net.floatrx.earshot.tests")
        let account = "roundtrip-\(UUID().uuidString)"
        defer { kc.delete(account) }
        XCTAssertNil(kc.read(account))
        try kc.save("sk-first", for: account)
        try kc.save("sk-second", for: account)
        XCTAssertEqual(kc.read(account), "sk-second")
        kc.delete(account)
        XCTAssertNil(kc.read(account))
    }

    func testSpeakerWithLittleTalkIsNotUnknown() {
        var s = Speaker(id: "S9", source: "system", name: nil, role: nil, confidence: 0.1, confirmed: false,
                        talkSeconds: 0.6)
        XCTAssertFalse(s.isUnknown)       // a diarization blip, not a participant (same rule as the pipeline)
        s.talkSeconds = 30
        XCTAssertTrue(s.isUnknown)
    }

    func testEnvFileKeyParsing() {
        let text = "# comment\nexport OPENAI_API_KEY=\"sk-test-1\"\nOTHER=1\n"
        XCTAssertEqual(EnvFile.value("OPENAI_API_KEY", in: text), "sk-test-1")
        XCTAssertNil(EnvFile.value("MISSING", in: text))
    }
}
