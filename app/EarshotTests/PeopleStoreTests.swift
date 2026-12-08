import XCTest
@testable import earshot

@MainActor
final class PeopleStoreTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-people-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    func testOneFaceAcrossProjectsAndAliases() throws {
        let people = PeopleStore(root: root)
        try people.save(Teammate(name: "Андрій", aliases: ["Andrew"]), replacing: nil)
        try people.setAvatar(9, for: "andrew")
        XCTAssertEqual(people.people.count, 1)
        XCTAssertEqual(people.face(for: "Андрій"), 9)
        // The directory beats an older per-project choice.
        XCTAssertEqual(people.face(for: "Andrew", roster: [Person(name: "Andrew", role: nil, avatar: 3)]), 9)
        XCTAssertEqual(PeopleStore.load(root: root).first?.avatar, 9)   // persisted for the pipeline
    }

    func testLearnFillsAnEmptyRoleOnly() throws {
        let people = PeopleStore(root: root)
        try people.learn(name: "Остап", role: "TL")
        try people.learn(name: "остап", role: "Клієнт")
        XCTAssertEqual(people.people.map(\.role), ["TL"])
    }

    func testMigrationCarriesProjectFacesAndAddsTheOwner() throws {
        let projects = ProjectStore(root: root)
        try projects.create(name: "Acme")
        try projects.setAvatar(6, for: "Andrew", in: "Acme")
        let people = PeopleStore(root: root)
        people.migrateIfNeeded(owner: "Andrew")
        XCTAssertEqual(people.people.map(\.name), ["Andrew"])
        XCTAssertEqual(people.face(for: "Andrew"), 6)
        try people.setAvatar(1, for: "Andrew")
        people.migrateIfNeeded(owner: "Andrew")                       // runs once: the file exists now
        XCTAssertEqual(people.face(for: "Andrew"), 1)
    }

    func testPythonCanReadWhatWeWrite() throws {
        try PeopleStore(root: root).save(Teammate(name: "Ірина", role: "Аналітик"), replacing: nil)
        let json = try String(contentsOf: root.appendingPathComponent("people.json"), encoding: .utf8)
        XCTAssertTrue(json.contains("\"aliases\" : ["), json)        // always written, never a missing key
        XCTAssertTrue(json.contains("\"version\" : 1"), json)
    }
}
