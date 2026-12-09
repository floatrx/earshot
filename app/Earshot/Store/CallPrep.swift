import Foundation

/// What to know before a call in a project: the last processed call's open tasks and questions, my latest note
/// on it, and the board. Local only: no network, no LLM.
struct CallPrep: Equatable {
    let project: String
    let lastCall: MeetingRef
    let openTasks: [SummaryTask]
    let questions: [String]
    let latestNote: String?
    let todo: Int
    let doing: Int

    var lastTitle: String { lastCall.subtitle ?? lastCall.title }
    var isEmpty: Bool { openTasks.isEmpty && questions.isEmpty && latestNote == nil && todo + doing == 0 }

    /// Days since the last call: «сьогодні», «вчора», «5 дн тому».
    func age(now: Date = Date()) -> String {
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: lastCall.startedAt),
                                                   to: Calendar.current.startOfDay(for: now)).day ?? 0
        return days <= 0 ? "сьогодні" : days == 1 ? "вчора" : "\(days) дн тому"
    }

    /// The prep for a project, or nil for Inbox or a project without a processed call.
    /// `excluding` is the call being recorded right now: its own (empty) folder is not «the last call».
    @MainActor
    static func make(project: String, meetings: MeetingStore, excluding: URL? = nil) -> CallPrep? {
        guard project != ProjectStore.inbox else { return nil }
        let calls = meetings.meetings(in: project).filter { !$0.url.isSameFolder(excluding) }
        guard let last = calls.first(where: {
            FileManager.default.fileExists(atPath: $0.url.appendingPathComponent("summary.md").path)
        }) else { return nil }
        let summary = (try? String(contentsOf: last.url.appendingPathComponent("summary.md"), encoding: .utf8)) ?? ""
        return CallPrep(
            project: project,
            lastCall: last,
            openTasks: last.tasks.filter { !(last.notes?.isDone($0) ?? false) },
            questions: openQuestions(summary),
            latestNote: last.notes?.comments.last?.text,
            todo: calls.filter { $0.callStatus == .todo }.count,
            doing: calls.filter { $0.callStatus == .doing }.count)
    }

    /// The bullets of «## Відкриті питання».
    static func openQuestions(_ markdown: String) -> [String] {
        var inSection = false
        var out: [String] = []
        for raw in markdown.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("## ") { inSection = line.dropFirst(3).hasPrefix("Відкриті питання"); continue }
            if inSection, line.hasPrefix("- ") || line.hasPrefix("* ") {
                out.append(String(line.dropFirst(2)).replacingOccurrences(of: "**", with: ""))
            }
        }
        return out
    }

    /// The question «✨ Коротко від AI» sends to the project chat.
    static let aiQuestion = """
    Я зараз іду на дзвінок по цьому проєкту. Дай коротку підготовку (до 8 пунктів): що відкрито й на кому, \
    що вирішили останнім часом, що зависло і про що варто спитати. Спирайся на останні дзвінки, з датами.
    """
}
