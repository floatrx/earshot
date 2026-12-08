import XCTest
@testable import earshot

@MainActor
final class AvatarsTests: XCTestCase {
    private struct Row: Decodable { let name: String; let index: Int }

    func testIndexMatchesSharedFixture() throws {
        let rows = try JSONDecoder().decode([Row].self, from: Data(contentsOf: pipelineFixtures.appendingPathComponent("avatar-index.json")))
        XCTAssertGreaterThan(rows.count, 5)
        for r in rows { XCTAssertEqual(Avatars.index(for: r.name), r.index, r.name) }
    }

    func testRosterOverrideWins() {
        let roster = [Person(name: "Остап", role: "TL", avatar: 70)]
        XCTAssertEqual(Avatars.face(for: "остап ", roster: roster), 70 % 64)
        XCTAssertEqual(Avatars.face(for: "Тарас", roster: roster), Avatars.index(for: "Тарас"))
    }

    func testCycleAvatarWrapsAndRemembers() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-face-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        try projects.cycleAvatar(for: "Остап", in: "Acme", current: 63)
        XCTAssertEqual(projects.project(named: "Acme")?.file?.people.first?.avatar, 0)
        try projects.cycleAvatar(for: "остап", in: "Acme", current: 0)
        XCTAssertEqual(projects.project(named: "Acme")?.file?.people.count, 1)
        XCTAssertEqual(projects.project(named: "Acme")?.file?.people.first?.avatar, 1)
    }

    func testEveryBundledFaceLoads() {
        Avatars.directory = pipelineFixtures.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("earshot/assets/avatars")
        for i in 0..<Avatars.count { XCTAssertNotNil(Avatars.image(i), "face \(i)") }
    }

    func testUnknownSpeakersAreLeftOutOfTheRow() throws {
        let file = try ContractIO.load(SpeakersFile.self, from: pipelineFixtures.appendingPathComponent("speakers.json"))
        let faces = MeetingStore.faces(file, roster: [])
        XCTAssertEqual(faces.map(\.name), ["Андрій", "Тарас"])
    }
}

@MainActor
final class SetAvatarTests: XCTestCase {
    func testPickThenResetToTheNameFace() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-pick-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        try projects.setAvatar(12, for: " Andrew", in: "Acme")
        XCTAssertEqual(Avatars.face(for: "andrew", roster: projects.project(named: "Acme")!.file!.people), 12)
        try projects.setAvatar(nil, for: "Andrew", in: "Acme")
        XCTAssertEqual(Avatars.face(for: "Andrew", roster: projects.project(named: "Acme")!.file!.people),
                       Avatars.index(for: "Andrew"))
    }
}
