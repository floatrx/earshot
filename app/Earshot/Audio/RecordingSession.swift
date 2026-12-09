import AVFoundation
import Foundation
import Observation

/// One recording: the mic and the system (or call-app) tap, written to the meeting folder.
@MainActor @Observable
final class RecordingSession {
    struct Active {
        let dir: URL
        let project: String
        let bundleId: String
        let startedAt: Date
    }

    private(set) var active: Active?
    private(set) var micLevel: Float = 0
    private(set) var systemLevel: Float = 0
    private(set) var elapsed: TimeInterval = 0
    /// Moments the owner bookmarked (⌃⌥B), seconds from the start; also written to `meeting.json.marks`.
    private(set) var marks: [Double] = []
    /// The last 30 s of levels (one sample per 0.1 s tick), oldest first, for the live wave.
    private(set) var micHistory: [Float] = []
    private(set) var systemHistory: [Float] = []
    static let historyLength = 300
    var lastError: String?

    private var mic: MicRecorder?
    private var tap: ProcessTap?
    private var writers: [String: TrackWriter] = [:]
    private var ticker: Timer?
    /// ⌃⌥B, registered only while recording.
    private var markKey: GlobalHotKey?
    private var starting = false

    var isRecording: Bool { active != nil }

    /// Seconds from the earliest first buffer, per track. A track with no buffer gets 0.
    nonisolated static func offsets(firstHostSeconds: [String: Double]) -> [String: Double] {
        let start = firstHostSeconds.values.filter { $0 > 0 }.min() ?? 0
        return firstHostSeconds.mapValues { $0 > 0 ? $0 - start : 0 }
    }

    func start(project: String, appName: String, bundleId: String, mode: MeetingMode,
               target: ProcessTap.Target, model: AppModel) async {
        // `starting` closes the gap while the permission prompt is up: a second start (toolbar + call prompt)
        // must not make a second session.
        guard active == nil, !starting else { return }
        starting = true
        defer { starting = false }
        lastError = nil
        guard await MicRecorder.requestAccess() else {
            lastError = "Немає доступу до мікрофона: Системні параметри → Приватність → Мікрофон."
            return
        }
        var dir: URL?
        do {
            dir = try model.meetings.createMeeting(project: project, appName: appName, bundleId: bundleId,
                                                    mode: mode, ownerName: model.settings.ownerName)
            guard let dir else { return }
            // Owned by self from the moment they exist, so cleanup() releases whatever was started before a failure.
            let mic = MicRecorder()
            self.mic = mic
            let micWriter = try TrackWriter(url: dir.appendingPathComponent("mic.caf"), sampleRate: mic.sampleRate)
            writers["mic"] = micWriter
            let tap = ProcessTap()
            self.tap = tap
            let format = try tap.prepare(target)
            let sysWriter = try TrackWriter(url: dir.appendingPathComponent("system.caf"), sampleRate: format.sampleRate)
            writers["system"] = sysWriter
            try mic.start(writer: micWriter)
            try tap.start(format: format, writer: sysWriter)
            active = Active(dir: dir, project: project, bundleId: bundleId, startedAt: Date())
            try? model.projects.rememberBundleId(bundleId, for: project)
            markKey = GlobalHotKey.mark { [weak model] in model?.addMark() }
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } catch {
            cleanup()
            // Nothing was recorded: no half-made folder that would show up as an «interrupted» call.
            if let dir { try? FileManager.default.removeItem(at: dir) }
            lastError = "Не вдалося почати запис: \(error.localizedDescription)"
        }
    }

    private func tick() {
        guard let active else { return }
        elapsed = Date().timeIntervalSince(active.startedAt)
        micLevel = writers["mic"]?.level ?? 0
        systemLevel = writers["system"]?.level ?? 0
        micHistory.append(micLevel)
        systemHistory.append(systemLevel)
        if micHistory.count > Self.historyLength { micHistory.removeFirst(micHistory.count - Self.historyLength) }
        if systemHistory.count > Self.historyLength { systemHistory.removeFirst(systemHistory.count - Self.historyLength) }
    }

    /// Bookmarks the current second as important. Saved at once, so a crash keeps it.
    func addMark(model: AppModel) {
        guard let active else { return }
        let t = (Date().timeIntervalSince(active.startedAt) * 10).rounded() / 10
        guard marks.last.map({ t - $0 >= 2 }) ?? true else { return }   // a double press is one mark
        marks.append(t)
        let all = marks
        try? model.meetings.update(active.dir) { $0.marks = all }
    }

    /// Stops both tracks, writes `endedAt` and the track offsets, and returns the meeting folder.
    @discardableResult
    func stop(model: AppModel) -> URL? {
        guard let active else { return nil }
        let hosts = writers.mapValues { HostTime.seconds($0.firstHostTime) }
        for (name, w) in writers where w.gapSeconds > 0 {
            NSLog("earshot: %@ track had IO stalls, padded %.1f s of silence", name, w.gapSeconds)
        }
        cleanup()
        let offsets = Self.offsets(firstHostSeconds: hosts)
        try? model.meetings.update(active.dir) { m in
            m.endedAt = ISODate.string()
            m.trackStartOffsets = offsets
        }
        self.active = nil
        return active.dir
    }

    private func cleanup() {
        ticker?.invalidate()
        ticker = nil
        markKey?.unregister()
        markKey = nil
        mic?.stop()
        tap?.stop()
        writers.values.forEach { $0.close() }
        mic = nil
        tap = nil
        writers = [:]
        micLevel = 0
        systemLevel = 0
        micHistory = []
        systemHistory = []
        elapsed = 0
        marks = []
    }
}
