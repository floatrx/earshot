import XCTest
@testable import earshot

@MainActor
final class ExportImportTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private var other: URL!
    private let fm = FileManager.default

    override func setUp() async throws {
        base = fm.temporaryDirectory.appendingPathComponent("earshot-transfer-\(UUID().uuidString)")
        root = base.appendingPathComponent("Meetings")
        other = base.appendingPathComponent("Other")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        let projects = ProjectStore(root: root)
        try projects.create(name: "Alpha")
        try projects.setLook(icon: "star", color: "blue", for: "Alpha")
        try projects.addPerson(Person(name: "Марта", role: "PM"), to: "Alpha")
        try ContractIO.save(PeopleFile(people: [Teammate(name: "Марта", avatar: 3), Teammate(name: "Ігор", avatar: 5)]),
                            to: root.appendingPathComponent("people.json"))
    }

    override func tearDown() async throws {
        try? fm.removeItem(at: base)
    }

    /// A processed call: audio, transcript, summary, a speaker, notes, a call chat and pipeline leftovers.
    @discardableResult
    private func call(_ project: String, minute: Int, done: Bool = true, root: URL? = nil) throws -> URL {
        let store = MeetingStore(root: root ?? self.root)
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 10, minute: minute))!
        let dir = try store.createMeeting(project: project, appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я",
                                          at: date)
        try store.update(dir) { $0.endedAt = ISODate.string(date.addingTimeInterval(600)) }
        let state: StepState = done ? .done : .pending
        let steps = Dictionary(uniqueKeysWithValues: StatusFile.steps.map { ($0, StepStatus(state: state)) })
        try ContractIO.save(StatusFile(steps: steps), to: dir.appendingPathComponent("status.json"))
        try Data("audio".utf8).write(to: dir.appendingPathComponent("system.m4a"))
        try Data("raw".utf8).write(to: dir.appendingPathComponent("system.caf"))
        try Data("pdf".utf8).write(to: dir.appendingPathComponent("summary.pdf"))
        try "# Вижимка".write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8)
        try ContractIO.save(SpeakersFile(speakers: [Speaker(id: "S1", source: "system", name: "Марта", role: nil, confidence: 1, confirmed: true, talkSeconds: 10)]),
                            to: dir.appendingPathComponent("speakers.json"))
        let work = dir.appendingPathComponent("work/chunks")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: work.appendingPathComponent("c0.m4a"))
        try Data("[]".utf8).write(to: dir.appendingPathComponent("work/segments.json"))
        try Data("[]".utf8).write(to: dir.appendingPathComponent("work/chat.json"))
        try NotesStore.add("моя замітка", to: dir)
        return dir
    }

    private func export(_ scope: ExportScope, includePrivate: Bool = true, busy: @escaping (URL) -> Bool = { _ in false })
        throws -> URL {
        let plan = ExportImport.plan(scope, root: root, busy: busy)
        let zip = base.appendingPathComponent("out-\(UUID().uuidString).zip")
        try ExportImport.export(plan, scope: scope, root: root, includePrivate: includePrivate, to: zip)
        return zip
    }

    private func entries(_ zip: URL) throws -> [String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        p.arguments = ["-1", zip.path]
        let out = Pipe()
        p.standardOutput = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func testRoundTripIntoAnEmptyRoot() throws {
        let dir = try call("Alpha", minute: 0)
        let archived = try MeetingStore(root: root).archive(try call("Alpha", minute: 30))
        try call(ProjectStore.inbox, minute: 15)
        let zip = try export(.all)

        let names = try entries(zip)
        XCTAssertTrue(names.contains(ExportManifest.fileName))
        XCTAssertFalse(names.contains { $0.hasSuffix(".caf") || $0.hasSuffix(".pdf") || $0.contains("work/chunks") })

        let plan = try ExportImport.inspect(zip, root: other)
        XCTAssertEqual(plan.toImport.count, 3)
        XCTAssertEqual(plan.newProjects, ["Alpha"])
        let report = try ExportImport.apply(plan, root: other)
        XCTAssertEqual(report.imported, 3)

        let imported = MeetingStore(root: other)
        let ref = try XCTUnwrap(imported.meetings(in: "Alpha").first)
        XCTAssertEqual(ref.url.lastPathComponent, dir.lastPathComponent)
        XCTAssertEqual(ref.commentCount, 1)
        XCTAssertEqual(ref.faces.map(\.name), ["Марта"])
        XCTAssertEqual(imported.archived().map(\.url.lastPathComponent), [archived.lastPathComponent])
        XCTAssertEqual(imported.meetings(in: ProjectStore.inbox).count, 1)
        let project = try ContractIO.load(ProjectFile.self, from: other.appendingPathComponent("Alpha/project.json"))
        XCTAssertEqual(project.icon, "star")
        XCTAssertEqual(project.people.map(\.name), ["Марта"])
        // Only the people of the exported calls travel.
        XCTAssertEqual(PeopleStore.load(root: other).map(\.name), ["Марта"])
        XCTAssertFalse(fm.fileExists(atPath: plan.folder.path))   // temp folder cleaned
        XCTAssertTrue(PipelineRunner.unfinishedMeetings(root: other).isEmpty)   // nothing gets processed
    }

    func testSecondImportSkipsEverything() throws {
        try call("Alpha", minute: 0)
        let zip = try export(.project("Alpha"))
        let plan = try ExportImport.inspect(zip, root: root)
        XCTAssertEqual(plan.toImport.count, 0)
        XCTAssertEqual(plan.skipped.map(\.skip), ["вже є"])
        plan.discard()
    }

    func testWithoutPrivateFiles() throws {
        try call("Alpha", minute: 0)
        try Data("[]".utf8).write(to: root.appendingPathComponent("Alpha/chat.json"))
        let names = try entries(try export(.project("Alpha"), includePrivate: false))
        XCTAssertFalse(names.contains { $0.hasSuffix("notes.json") || $0.hasSuffix("chat.json") })
        let withPrivate = try entries(try export(.project("Alpha")))
        XCTAssertTrue(withPrivate.contains { $0.hasSuffix("notes.json") })
        XCTAssertTrue(withPrivate.contains("Alpha/chat.json"))
        XCTAssertTrue(withPrivate.contains { $0.hasSuffix("work/chat.json") })
    }

    func testUnfinishedAndBusyCallsStayOut() throws {
        let busy = try call("Alpha", minute: 0)
        try call("Alpha", minute: 10, done: false)
        try call("Alpha", minute: 20)
        let plan = ExportImport.plan(.project("Alpha"), root: root) { $0.isSameFolder(busy) }
        XCTAssertEqual(plan.calls.count, 1)
        XCTAssertEqual(Set(plan.skipped.map(\.reason)), ["пишеться або обробляється", "ще не оброблений"])
    }

    func testOneCallExportCarriesNoProjectChat() throws {
        let dir = try call("Alpha", minute: 0)
        try Data("[]".utf8).write(to: root.appendingPathComponent("Alpha/chat.json"))
        let names = try entries(try export(.call(dir)))
        XCTAssertTrue(names.contains("Alpha/project.json"))
        XCTAssertFalse(names.contains("Alpha/chat.json"))
    }

    func testMergeKeepsLocalProjectAndPeople() throws {
        try call("Alpha", minute: 0)
        let zip = try export(.all)
        // The other Mac already has «Alpha» with its own look and Марта with another face.
        let local = ProjectStore(root: other)
        try local.create(name: "Alpha")
        try local.setLook(icon: "flame", color: "red", for: "Alpha")
        try ContractIO.save(PeopleFile(people: [Teammate(name: "Марта", avatar: 9)]), to: other.appendingPathComponent("people.json"))

        let plan = try ExportImport.inspect(zip, root: other)
        XCTAssertTrue(plan.newProjects.isEmpty)
        _ = try ExportImport.apply(plan, root: other)
        let project = try ContractIO.load(ProjectFile.self, from: other.appendingPathComponent("Alpha/project.json"))
        XCTAssertEqual(project.icon, "flame")                    // local look wins
        XCTAssertEqual(project.people.map(\.name), ["Марта"])    // missing people are added
        XCTAssertEqual(PeopleStore.load(root: other).map(\.avatar), [9])
    }

    func testRejectsPathTraversal() throws {
        let stage = base.appendingPathComponent("evil/inner")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: base.appendingPathComponent("evil/x.txt"))
        let zip = base.appendingPathComponent("evil.zip")
        // `zip` stores the `../` the way it was given.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = stage
        p.arguments = ["-q", zip.path, "../x.txt"]
        try p.run()
        p.waitUntilExit()
        XCTAssertThrowsError(try ExportImport.inspect(zip, root: other)) { error in
            XCTAssertTrue(error.localizedDescription.contains("небезпечний шлях"))
        }
    }

    func testRejectsSymlinks() throws {
        let stage = base.appendingPathComponent("links")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: stage.appendingPathComponent("passwd"), withDestinationURL: URL(fileURLWithPath: "/etc/passwd"))
        let zip = base.appendingPathComponent("links.zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = stage
        p.arguments = ["-q", "-y", zip.path, "passwd"]
        try p.run()
        p.waitUntilExit()
        XCTAssertThrowsError(try ExportImport.inspect(zip, root: other)) { error in
            XCTAssertTrue(error.localizedDescription.contains("symlink"))
        }
        XCTAssertFalse(fm.fileExists(atPath: other.appendingPathComponent("passwd").path))
    }

    func testRejectsAZipWithoutManifest() throws {
        let stage = base.appendingPathComponent("plain")
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: stage.appendingPathComponent("a.txt"))
        let zip = base.appendingPathComponent("plain.zip")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = stage
        p.arguments = ["-q", zip.path, "a.txt"]
        try p.run()
        p.waitUntilExit()
        XCTAssertThrowsError(try ExportImport.inspect(zip, root: other))
    }
}
