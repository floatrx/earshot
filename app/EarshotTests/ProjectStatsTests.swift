import XCTest
@testable import earshot

final class ProjectStatsTests: XCTestCase {
    private func ref(_ start: String, minutes: Int, faces: [Face], summary: String? = nil) throws -> MeetingRef {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-stats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let summary { try summary.write(to: dir.appendingPathComponent("summary.md"), atomically: true, encoding: .utf8) }
        let s = ISODate.date(start)!
        var m = MeetingFile(project: "Acme", appName: "Zoom", bundleId: "", mode: .call, startedAt: start,
                            endedAt: ISODate.string(s.addingTimeInterval(Double(minutes) * 60)),
                            tracks: ["system": "system.caf"], trackStartOffsets: [:], ownerName: "Андрій")
        m.topic = nil
        return MeetingRef(url: dir, meeting: m, faces: faces)
    }

    func testCountsWeeksRegularsAndTasks() throws {
        let me = Face(name: "Андрій", index: 1, isOwner: true), marta = Face(name: "Марта", index: 2), igor = Face(name: "Ігор", index: 3)
        let tasks = "## TL;DR\n\n1. x\n\n## Задачі\n\n### 1. Перше\n\n### 2. Друге\n\n## Обговорені теми\n\n### 1. Тема\n"
        let refs = [try ref("2026-12-07T10:00:00+02:00", minutes: 30, faces: [me, marta, igor], summary: tasks),
                    try ref("2026-12-08T10:00:00+02:00", minutes: 15, faces: [me, marta]),
                    try ref("2026-11-02T10:00:00+02:00", minutes: 60, faces: [me, igor])]
        let s = ProjectStats.compute(refs, owner: "Andrew", now: ISODate.date("2026-12-09T12:00:00+02:00")!)
        XCTAssertEqual(s.calls, 3)
        XCTAssertEqual(s.minutes, 105, accuracy: 0.1)
        XCTAssertEqual(s.tasks, 2)                                   // only «## Задачі» headings
        XCTAssertEqual(s.weeks.count, 12)
        XCTAssertEqual(s.weeks.last?.minutes ?? 0, 45, accuracy: 0.1)  // this week: Dec 7 + Dec 8
        XCTAssertEqual(s.regulars.map(\.face.name), ["Ігор", "Марта"])   // the owner is never listed
        XCTAssertEqual(s.regulars.map(\.calls), [2, 2])
    }
}
