import XCTest
@testable import earshot

final class UsageTests: XCTestCase {
    func testMonthSumsOnlyThisMonthAndSplitsKinds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-usage-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let work = root.appendingPathComponent("Acme/2026-12-08 1915 Запис/work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let json = """
        [{"at":"2026-12-08T19:27:00+02:00","kind":"transcribe","provider":"openai","model":"gpt-4o-transcribe-diarize","seconds":600,"usd":0.06},
         {"at":"2026-12-08T19:30:00+02:00","kind":"llm","provider":"openai","model":"gpt-4.1","input_tokens":1000,"output_tokens":500,"usd":0.006},
         {"at":"2026-12-08T19:31:00+02:00","kind":"llm","provider":"claude-cli","model":"opus","input_tokens":0,"output_tokens":0,"usd":0},
         {"at":"2026-11-30T10:00:00+02:00","kind":"transcribe","provider":"openai","model":"m","seconds":60,"usd":0.006}]
        """
        try json.write(to: work.appendingPathComponent("usage.json"), atomically: true, encoding: .utf8)
        let now = ISODate.date("2026-12-09T10:00:00+02:00")!
        let s = UsageSummary.month(root: root, now: now)
        XCTAssertEqual(s.transcribeMinutes, 10, accuracy: 0.01)
        XCTAssertEqual(s.totalUSD, 0.066, accuracy: 0.0001)
        XCTAssertEqual(s.llmTokens, 1500)
        XCTAssertEqual(s.subscriptionCalls, 1)
        XCTAssertEqual(Money.usd(0.004), "< $0.01")
        XCTAssertEqual(Money.usd(0.066), "$0.07")
    }
}
