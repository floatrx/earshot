import Foundation

/// The numbers behind «Огляд проєкту», computed from the call folders (no pipeline involved).
struct ProjectStats: Equatable {
    struct Week: Equatable, Identifiable { let start: Date; var minutes: Double; var id: Date { start } }
    struct Regular: Equatable, Identifiable { let face: Face; let calls: Int; var id: String { face.name } }

    var calls = 0
    var minutes = 0.0
    var tasks = 0
    var monthUSD = 0.0
    var weeks: [Week] = []
    var regulars: [Regular] = []

    /// The last `weekCount` weeks (Monday-based), oldest first; zero weeks stay in, so gaps are visible.
    static func compute(_ refs: [MeetingRef], owner: String, now: Date = Date(), weekCount: Int = 12) -> ProjectStats {
        var s = ProjectStats()
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = .current
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)!.start
        let starts = (0..<weekCount).reversed().compactMap { cal.date(byAdding: .weekOfYear, value: -$0, to: thisWeek) }
        var perWeek = Dictionary(uniqueKeysWithValues: starts.map { ($0, 0.0) })
        var seen: [String: (face: Face, calls: Int)] = [:]
        let month = String(ISODate.string(now).prefix(7))
        let ownerKey = Avatars.key(owner)
        for ref in refs {
            guard let m = ref.meeting else { continue }
            s.calls += 1
            let start = ISODate.date(m.startedAt), end = m.endedAt.flatMap(ISODate.date)
            let mins = (start.flatMap { a in end.map { $0.timeIntervalSince(a) / 60 } } ?? 0)
            s.minutes += max(0, mins)
            if let start, let week = cal.dateInterval(of: .weekOfYear, for: start)?.start, perWeek[week] != nil {
                perWeek[week, default: 0] += max(0, mins)
            }
            for f in ref.faces where !f.isOwner && Avatars.key(f.name) != ownerKey {
                seen[Avatars.key(f.name), default: (f, 0)].calls += 1
            }
            s.tasks += taskCount(in: ref.url.appendingPathComponent("summary.md"))
            s.monthUSD += UsageSummary.of(UsageSummary.entries(in: ref.url).filter { $0.at.hasPrefix(month) }).totalUSD
        }
        s.weeks = starts.map { Week(start: $0, minutes: perWeek[$0] ?? 0) }
        s.regulars = seen.values.sorted { ($0.calls, $1.face.name) > ($1.calls, $0.face.name) }
            .prefix(8).map { Regular(face: $0.face, calls: $0.calls) }
        return s
    }

    /// `###` headings inside the summary's «## Задачі» section.
    static func taskCount(in summary: URL) -> Int {
        guard let text = try? String(contentsOf: summary, encoding: .utf8) else { return 0 }
        var inTasks = false, n = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("## ") { inTasks = line.hasPrefix("## Задачі") }
            else if inTasks, line.hasPrefix("### ") { n += 1 }
        }
        return n
    }
}
