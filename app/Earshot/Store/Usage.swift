import Foundation

/// One paid API call, from a meeting's `work/usage.json` (written by `pipeline/earshot/usage.py`).
struct UsageEntry: Decodable, Hashable {
    var at: String
    var kind: String          // "transcribe" | "llm"
    var provider: String
    var model: String
    var seconds: Double?
    var input_tokens: Int?
    var output_tokens: Int?
    var usd: Double?
}

/// What calls cost, estimated locally: OpenAI has no balance endpoint, and its usage API needs an Admin key.
struct UsageSummary: Equatable {
    var transcribeMinutes = 0.0
    var transcribeUSD = 0.0
    var llmUSD = 0.0
    var llmTokens = 0
    var subscriptionCalls = 0
    var totalUSD: Double { transcribeUSD + llmUSD }

    static func entries(in meeting: URL) -> [UsageEntry] {
        let url = meeting.appendingPathComponent("work/usage.json")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([UsageEntry].self, from: data)) ?? []
    }

    static func of(_ entries: [UsageEntry]) -> UsageSummary {
        var s = UsageSummary()
        for e in entries {
            if e.kind == "transcribe" {
                s.transcribeMinutes += (e.seconds ?? 0) / 60
                s.transcribeUSD += e.usd ?? 0
            } else if e.provider == "claude-cli" {
                s.subscriptionCalls += 1
            } else {
                s.llmUSD += e.usd ?? 0
                s.llmTokens += (e.input_tokens ?? 0) + (e.output_tokens ?? 0)
            }
        }
        return s
    }

    /// Every meeting under the root, entries dated in the month of `now`.
    static func month(root: URL, now: Date = Date()) -> UsageSummary {
        let fm = FileManager.default
        let prefix = String(ISODate.string(now).prefix(7))   // "2026-12"
        let meetings = ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [])
            .flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        return of(meetings.flatMap(entries).filter { $0.at.hasPrefix(prefix) })
    }
}

enum Money {
    static func usd(_ v: Double) -> String { v < 0.01 && v > 0 ? "< $0.01" : String(format: "$%.2f", v) }
}
