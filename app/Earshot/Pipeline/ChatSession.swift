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
        output.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = String(decoding: h.availableData, as: UTF8.self)
            guard !chunk.isEmpty else { return }
            Task { @MainActor in self?.streaming += chunk }
        }
        p.terminationHandler = { [weak self] proc in
            output.fileHandleForReading.readabilityHandler = nil
            let err = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let status = proc.terminationStatus
            Task { @MainActor in self?.finished(status: status, stderr: err) }
        }
        do {
            try p.run()
            process = p
            input.fileHandleForWriting.write(Data(q.utf8))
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

    private func finished(status: Int32, stderr: String) {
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
