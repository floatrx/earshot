import Foundation
import Observation

/// Runs `earshot-process` for one meeting at a time (FIFO), retries exit 75 with back-off.
@MainActor @Observable
final class PipelineRunner {
    static let exitRetry: Int32 = 75
    /// A job marker: rename speakers in the written texts and re-render (`--relabel`), no API call.
    nonisolated static let relabel = "relabel"

    struct Job: Equatable { let dir: URL; let from: String? }

    private(set) var queue: [Job] = []
    private(set) var current: URL?
    private(set) var currentStep: String?
    private(set) var lastFailure: (dir: URL, message: String)?
    private var attempts: [URL: Int] = [:]
    private var running = false
    private let settings: AppSettings

    init(settings: AppSettings) { self.settings = settings }

    nonisolated static func retryDelay(attempt: Int) -> TimeInterval {
        [60, 300, 900, 3600][min(max(attempt, 0), 3)]
    }

    /// Meetings whose recording ended but whose pipeline has not finished (or never started).
    nonisolated static func unfinishedMeetings(root: URL) -> [URL] {
        let fm = FileManager.default
        let projects = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return projects.flatMap { p -> [URL] in
            let dirs = (try? fm.contentsOfDirectory(at: p, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            return dirs.filter { d in
                guard let m = try? ContractIO.load(MeetingFile.self, from: d.appendingPathComponent("meeting.json")),
                      m.endedAt != nil else { return false }
                guard let st = try? ContractIO.load(StatusFile.self, from: d.appendingPathComponent("status.json"))
                else { return true }
                return !st.isDone
            }
        }
    }

    /// Calls waiting for a retry after a network error (1–60 min).
    private(set) var pendingRetries: Set<URL> = []

    /// Drops a call from the queue and its pending retry (it was archived, moved or deleted).
    func forget(_ dir: URL) {
        queue.removeAll { $0.dir == dir }
        pendingRetries.remove(dir)
        attempts[dir] = nil
    }

    func enqueue(_ dir: URL, from step: String? = nil) {
        // A demo launch never processes anything: no API calls, no Telegram (a demo recording once was sent).
        guard !AppModel.launchFlags.demo else { return }
        // A folder without meeting.json is gone (deleted or moved): never recreate it as a ghost.
        guard current != dir, !queue.contains(where: { $0.dir == dir }),
              FileManager.default.fileExists(atPath: dir.appendingPathComponent("meeting.json").path) else { return }
        queue.append(Job(dir: dir, from: step))
        pump()
    }

    func resumeUnfinished() {
        PipelineRunner.unfinishedMeetings(root: settings.meetingsRoot).forEach { enqueue($0) }
    }

    private func pump() {
        guard !running, !queue.isEmpty else { return }
        running = true
        let job = queue.removeFirst()
        Task { await self.run(job) }
    }

    private func run(_ job: Job) async {
        current = job.dir
        currentStep = nil
        let poll = Task { [weak self] in
            while !Task.isCancelled {
                let st = try? ContractIO.load(StatusFile.self, from: job.dir.appendingPathComponent("status.json"))
                let label = st.flatMap { s in s.firstPending.map { StepNames.label($0, progress: s.steps[$0]?.progress) } }
                await MainActor.run { self?.currentStep = label }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        let code = await launch(job)
        poll.cancel()
        current = nil
        currentStep = nil
        running = false

        switch code {
        case 0:
            attempts[job.dir] = nil
        case Self.exitRetry:
            let attempt = attempts[job.dir, default: 0]
            attempts[job.dir] = attempt + 1
            let delay = Self.retryDelay(attempt: attempt)
            lastFailure = (job.dir, "Мережа недоступна, повтор через \(Int(delay / 60)) хв")
            pendingRetries.insert(job.dir)
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                // Cancelled by forget(): the call was archived, moved or deleted while waiting.
                guard let self, self.pendingRetries.remove(job.dir) != nil else { return }
                self.enqueue(job.dir)
            }
        default:
            let st = try? ContractIO.load(StatusFile.self, from: job.dir.appendingPathComponent("status.json"))
            lastFailure = (job.dir, st?.failed.map { "Помилка на кроці \($0.step)" } ?? "Помилка обробки (код \(code))")
        }
        pump()
    }

    private func launch(_ job: Job) async -> Int32 {
        guard let uv = DependencyCheck.find("uv") else { return 1 }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: uv)
        var args = ["run", "--project", settings.pipelineDir.path]
        if settings.pipelineIsBundled { args.append("--frozen") }  // never rewrite uv.lock inside the bundle
        args += ["earshot-process", job.dir.path]
        if job.from == Self.relabel {
            args.append("--relabel")
        } else if let from = job.from {
            args += ["--from", from]
        }
        p.arguments = args
        p.environment = settings.pipelineEnvironment()
        p.currentDirectoryURL = job.dir
        let log = job.dir.appendingPathComponent("work/pipeline.log")
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: log) {
            p.standardOutput = handle
            p.standardError = handle
        }
        return await withCheckedContinuation { cont in
            p.terminationHandler = { cont.resume(returning: $0.terminationStatus) }
            do { try p.run() } catch { p.terminationHandler = nil; cont.resume(returning: 1) }
        }
    }
}
