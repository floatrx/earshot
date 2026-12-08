import XCTest
@testable import earshot

final class PipelineRunnerTests: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-runner-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    func testRetryDelays() {
        XCTAssertEqual((0..<6).map(PipelineRunner.retryDelay(attempt:)), [60, 300, 900, 3600, 3600, 3600])
    }

    /// Writes a meeting folder; `steps` nil means no status.json yet.
    private func meeting(_ name: String, ended: Bool = true, steps: [String: StepState]? = nil,
                         caf: Bool = false) throws -> URL {
        let dir = root.appendingPathComponent("P/\(name)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let m = MeetingFile(project: "P", appName: "Zoom", bundleId: "us.zoom.xos", mode: .call,
                            startedAt: "2026-12-08T14:30:05+01:00", endedAt: ended ? "2026-12-08T15:00:00+01:00" : nil,
                            tracks: ["mic": "mic.caf", "system": "system.caf"],
                            trackStartOffsets: ["mic": 0, "system": 0], ownerName: "Я")
        try ContractIO.save(m, to: dir.appendingPathComponent("meeting.json"))
        if let steps {
            let all = Dictionary(uniqueKeysWithValues: StatusFile.steps.map { ($0, StepStatus(state: steps[$0] ?? .done)) })
            try ContractIO.save(StatusFile(steps: all), to: dir.appendingPathComponent("status.json"))
        }
        if caf { try Data([0]).write(to: dir.appendingPathComponent("system.caf")) }
        return dir
    }

    func testResumeFindsUnfinishedMeetings() throws {
        _ = try meeting("done", steps: [:])
        let partial = try meeting("partial", steps: ["clean": .failed, "summary": .pending])
        let neverStarted = try meeting("never started")
        _ = try meeting("recording now", ended: false, caf: true)
        let found = PipelineRunner.unfinishedMeetings(root: root).map(\.lastPathComponent).sorted()
        XCTAssertEqual(found, [neverStarted.lastPathComponent, partial.lastPathComponent].sorted())
    }

    @MainActor
    func testInterruptedRecordingDetected() throws {
        let interrupted = try meeting("crashed", ended: false, caf: true)
        let noFiles = try meeting("crashed before audio", ended: false)
        let finished = try meeting("finished", caf: true)
        let store = MeetingStore(root: root)
        XCTAssertEqual(store.load(interrupted)?.isInterrupted, true)
        XCTAssertEqual(store.load(noFiles)?.isInterrupted, false)
        XCTAssertEqual(store.load(finished)?.isInterrupted, false)
    }

    func testTrackOffsetsFromHostTimes() {
        let offsets = RecordingSession.offsets(firstHostSeconds: ["mic": 100.008, "system": 100.0])
        XCTAssertEqual(offsets["system"], 0)
        XCTAssertEqual(offsets["mic"]!, 0.008, accuracy: 1e-9)
        XCTAssertEqual(RecordingSession.offsets(firstHostSeconds: ["mic": 5, "system": 0]), ["mic": 0, "system": 0])
    }
}
