import XCTest
@testable import earshot

final class MeetingChipTests: XCTestCase {
    private func ref(ended: Bool = true, steps: [String: StepState]? = nil, unknown: Int = 0) -> MeetingRef {
        let m = MeetingFile(project: "P", appName: "Zoom", bundleId: "", mode: .call, startedAt: "2026-12-08T14:30:05+01:00",
                            endedAt: ended ? "2026-12-08T15:00:00+01:00" : nil, tracks: ["system": "system.caf"],
                            trackStartOffsets: ["system": 0], ownerName: "Я")
        let st = steps.map { s in
            StatusFile(steps: Dictionary(uniqueKeysWithValues: StatusFile.steps.map { ($0, StepStatus(state: s[$0] ?? .done)) }),
                       unknownSpeakers: unknown)
        }
        return MeetingRef(url: URL(fileURLWithPath: "/tmp/none-\(UUID())"), meeting: m, status: st)
    }

    func testChips() {
        XCTAssertEqual(ref(ended: false).chip(recordingDir: nil), .interruptedOrRecording)
        XCTAssertEqual(ref().chip(recordingDir: nil), .queued)
        XCTAssertEqual(ref(steps: ["clean": .running, "summary": .pending]).chip(recordingDir: nil), .processing("Імена й чистка"))
        XCTAssertEqual(ref(steps: ["render": .failed]).chip(recordingDir: nil), .failed("render"))
        XCTAssertEqual(ref(steps: [:], unknown: 2).chip(recordingDir: nil), .unknownSpeakers(2))
        XCTAssertEqual(ref(steps: [:]).chip(recordingDir: nil), .done)
        XCTAssertEqual(MeetingChip.processing("Вижимка").title, "Обробка: Вижимка")
        XCTAssertEqual(MeetingChip.unknownSpeakers(2).title, "⚠️ 2 невідомих")
    }

    func testTranscribeChipShowsTheChunkInFlight() {
        XCTAssertEqual(StepNames.label("transcribe", progress: StepProgress(done: 0, total: 2)), "Розпізнавання 1/2")
        XCTAssertEqual(StepNames.label("transcribe", progress: StepProgress(done: 1, total: 2)), "Розпізнавання 2/2")
        XCTAssertEqual(StepNames.label("transcribe", progress: StepProgress(done: 2, total: 2)), "Розпізнавання 2/2")
        XCTAssertEqual(StepNames.label("transcribe"), "Розпізнавання")
        XCTAssertEqual(StepNames.label("mystery"), "mystery")
    }
}

extension MeetingChipTests {
    func testRecordingChipIgnoresTrailingSlashAndPrivatePrefix() {
        let listed = URL(fileURLWithPath: "/private/tmp/earshot-x/P/2026-12-09 2244 Zoom/", isDirectory: true)
        let created = URL(fileURLWithPath: "/tmp/earshot-x/P/2026-12-09 2244 Zoom")
        XCTAssertTrue(listed.isSameFolder(created))
        XCTAssertEqual(MeetingRef(url: listed, meeting: nil).chip(recordingDir: created), .recording)
        XCTAssertFalse(listed.isSameFolder(URL(fileURLWithPath: "/tmp/earshot-x/P/other")))
    }
}
