import Foundation

/// One task from the summary's «Задачі» section (`### N. title` + `**Хто:** …`).
struct SummaryTask: Hashable, Identifiable {
    let number: Int
    let title: String
    let owner: String?
    /// «не призначено · обговорили, ніхто не взяв».
    let unassigned: Bool
    var id: String { key }
    /// Matching key for the done state: case and spacing do not matter.
    var key: String { Self.key(title) }

    static func key(_ title: String) -> String {
        title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// Parses the tasks out of `summary.md`; cached by file and modification date, so the 2 s poll stays cheap.
enum SummaryTasks {
    nonisolated(unsafe) private static var cache: [String: (Date, [SummaryTask])] = [:]
    private static let lock = NSLock()

    static func load(_ call: URL) -> [SummaryTask] {
        let file = call.appendingPathComponent("summary.md")
        guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        else { return [] }
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[file.path], hit.0 == date { return hit.1 }
        let tasks = parse((try? String(contentsOf: file, encoding: .utf8)) ?? "")
        cache[file.path] = (date, tasks)
        return tasks
    }

    static func parse(_ markdown: String) -> [SummaryTask] {
        var tasks: [SummaryTask] = []
        var inSection = false
        var pending: (Int, String)?
        func flush(owner: String?) {
            guard let (n, title) = pending else { return }
            let unassigned = owner.map { $0.lowercased().contains("не призначено") } ?? false
            tasks.append(SummaryTask(number: n, title: title, owner: unassigned ? nil : owner, unassigned: unassigned))
            pending = nil
        }
        for raw in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") {
                flush(owner: nil)
                inSection = line.dropFirst(3).trimmingCharacters(in: .whitespaces).hasPrefix("Задачі")
                continue
            }
            guard inSection else { continue }
            if line.hasPrefix("### ") {
                flush(owner: nil)
                let head = line.dropFirst(4)
                guard let dot = head.firstIndex(of: "."), let n = Int(head[..<dot].trimmingCharacters(in: .whitespaces))
                else { continue }
                let title = head[head.index(after: dot)...].trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { pending = (n, title) }
            } else if pending != nil, line.hasPrefix("**Хто:**") {
                let rest = line.dropFirst("**Хто:**".count)
                let owner = rest.components(separatedBy: "· **").first?.trimmingCharacters(in: .whitespaces)
                flush(owner: owner?.isEmpty == false ? owner : nil)
            }
        }
        flush(owner: nil)
        return tasks
    }
}
