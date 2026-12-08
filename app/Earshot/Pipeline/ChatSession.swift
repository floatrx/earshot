import Foundation
import Observation

/// One turn of `work/chat.json` (a call) or `<project>/chat.json` (a project), written by `earshot-ask`.
struct ChatTurn: Codable, Hashable, Identifiable {
    var role: String          // "user" | "assistant"
    var text: String
    var at: String?
    var provider: String?
    var id: String { (at ?? "") + role + String(text.prefix(24)) }
}

enum ChatProvider: String, CaseIterable, Identifiable {
    case claude, codex
    var id: String { rawValue }
    var title: String { self == .claude ? "Claude" : "Codex" }
}

enum ChatScope: String, CaseIterable, Identifiable {
    case call, project
    var id: String { rawValue }
}

/// Runs `earshot-ask` for one scope and streams its stdout into `streaming`; the saved file is the truth.
@MainActor @Observable
final class ChatSession {
    let file: URL
    private let target: [String]        // --meeting <dir> | --project <dir>
    private(set) var turns: [ChatTurn] = []
    private(set) var pending: String?   // the question being answered
    private(set) var streaming = ""
    private(set) var running = false
    var error: String?
    private var process: Process?
    private var generation = 0

    init(scope: ChatScope, meeting: URL) {
        if scope == .call {
            file = meeting.appendingPathComponent("work/chat.json")
            target = ["--meeting", meeting.path]
        } else {
            let project = meeting.deletingLastPathComponent()
            file = project.appendingPathComponent("chat.json")
            target = ["--project", project.path]
        }
        reload()
    }

    func reload() {
        turns = (try? JSONDecoder().decode([ChatTurn].self, from: Data(contentsOf: file))) ?? []
    }

    func send(_ question: String, provider: ChatProvider, settings: AppSettings) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !running, let uv = DependencyCheck.find("uv") else {
            if DependencyCheck.find("uv") == nil { error = "Не знайдено uv: brew install uv" }
            return
        }
        error = nil
        pending = q
        streaming = ""
        running = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: uv)
        var args = ["run", "--project", settings.pipelineDir.path]
        if settings.pipelineIsBundled { args.append("--frozen") }
        p.arguments = args + ["earshot-ask"] + target + ["--provider", provider.rawValue]
        p.environment = settings.pipelineEnvironment()
        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors
        generation += 1
        let run = generation
        let decoder = UTF8Stream()
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = decoder.feed(h.availableData)   // whole characters only: Cyrillic never splits
            guard !chunk.isEmpty else { return }
            Task { @MainActor in
                guard let self, self.generation == run, self.running else { return }   // late chunks of a finished run
                self.streaming += chunk
            }
        }
        // Drained as it comes (capped), so a chatty child never blocks on a full stderr pipe.
        let stderrTail = TailBuffer(limit: 8_192)
        errors.fileHandleForReading.readabilityHandler = { h in stderrTail.append(h.availableData) }
        p.terminationHandler = { [weak self] proc in
            output.fileHandleForReading.readabilityHandler = nil
            errors.fileHandleForReading.readabilityHandler = nil
            let status = proc.terminationStatus
            let err = stderrTail.text
            Task { @MainActor in self?.finished(status: status, stderr: err, run: run) }
        }
        do {
            try p.run()
            process = p
            // An early exit closes the pipe: a throwing write reports it instead of killing the app with EPIPE.
            try? input.fileHandleForWriting.write(contentsOf: Data(q.utf8))
            try? input.fileHandleForWriting.close()
        } catch {
            running = false
            pending = nil
            self.error = "Не вдалося запустити earshot-ask."
        }
    }

    func stop() { process?.terminate() }

    func clear() {
        try? FileManager.default.removeItem(at: file)
        reload()
    }

    private func finished(status: Int32, stderr: String, run: Int) {
        guard run == generation else { return }
        running = false
        process = nil
        reload()
        if status != 0 {
            let message = stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            error = status == 15 ? nil : (message.isEmpty ? "Відповідь не вдалася (код \(status))." : message)
        }
        pending = nil
        streaming = ""
    }
}

/// Decodes a byte stream into whole UTF-8 characters, keeping an incomplete trailing sequence for the next chunk.
final class UTF8Stream: @unchecked Sendable {
    private var pending = Data()
    private let lock = NSLock()

    func feed(_ data: Data) -> String {
        lock.withLock {
            pending.append(data)
            var cut = pending.count
            // Step back over continuation bytes (10xxxxxx) to the lead byte of a possibly unfinished character.
            var i = pending.count - 1, back = 0
            while i >= 0, back < 4, pending[pending.startIndex + i] & 0xC0 == 0x80 { i -= 1; back += 1 }
            if i >= 0 {
                let lead = pending[pending.startIndex + i]
                let need = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1
                if need > back + 1 { cut = i }
            }
            let text = String(decoding: pending.prefix(cut), as: UTF8.self)
            pending = Data(pending.suffix(from: pending.startIndex + cut))
            return text
        }
    }
}

/// The last `limit` bytes of a stream, thread-safe.
final class TailBuffer: @unchecked Sendable {
    private var data = Data()
    private let limit: Int
    private let lock = NSLock()
    init(limit: Int) { self.limit = limit }
    func append(_ d: Data) { lock.withLock { data.append(d); if data.count > limit { data = data.suffix(limit) } } }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
