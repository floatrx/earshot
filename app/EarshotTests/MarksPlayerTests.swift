import XCTest
@testable import earshot

@MainActor
final class MarksPlayerTests: XCTestCase {
    func testMarksRoundTripAndOldFilesStillDecode() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-marks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try ProjectStore(root: dir).create(name: "Test")
        let store = MeetingStore(root: dir)
        let call = try store.createMeeting(project: "Test", appName: "Zoom", bundleId: "", mode: .call, ownerName: "Я")
        XCTAssertNil(store.load(call)?.meeting?.marks)                         // a file without marks decodes
        try store.update(call) { $0.marks = [12.5, 215] }
        XCTAssertEqual(store.load(call)?.meeting?.marks, [12.5, 215])
    }

    func testMarkLandsOnTheTurnThatCoversIt() {
        let turns = TranscriptDocument.turns(from: "# Транскрипт\n**[00:10] А:** раз\n**[01:00] Б:** два\n**[02:30] А:** три\n")
        let ids = TranscriptDocument.turnIDs(for: [65, 200, 5], in: turns)
        XCTAssertEqual(ids, [2, 3])   // 65 s → «два» (01:00), 200 s → «три» (02:30), 5 s → before any turn
    }

    func testTracksNeedEncodedAudio() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-tracks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let m = MeetingFile(project: "T", appName: "Zoom", bundleId: "", mode: .call, startedAt: "2026-12-09T10:00:00+02:00",
                            endedAt: nil, tracks: ["mic": "mic.caf", "system": "system.caf"],
                            trackStartOffsets: ["mic": 0, "system": 0.4], ownerName: "Я")
        XCTAssertTrue(CallPlayer.tracks(in: dir, meeting: m).isEmpty)         // still CAF: nothing to play
        FileManager.default.createFile(atPath: dir.appendingPathComponent("system.m4a").path, contents: Data())
        let tracks = CallPlayer.tracks(in: dir, meeting: m)
        XCTAssertEqual(tracks.map(\.url.lastPathComponent), ["system.m4a"])
        XCTAssertEqual(tracks.first?.offset, 0.4)
    }
}
