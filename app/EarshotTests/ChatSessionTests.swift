import XCTest
@testable import earshot

@MainActor
final class ChatSessionTests: XCTestCase {
    func testScopesPointAtTheirChatFilesAndReadHistory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("earshot-chat-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let call = root.appendingPathComponent("Acme/2026-12-08 1915 Запис")
        try FileManager.default.createDirectory(at: call.appendingPathComponent("work"), withIntermediateDirectories: true)
        try #"[{"role":"user","text":"Коли?","at":"2026-12-08T20:00:00+02:00"},{"role":"assistant","text":"У пʼятницю","provider":"claude"}]"#
            .write(to: call.appendingPathComponent("work/chat.json"), atomically: true, encoding: .utf8)
        let c = ChatSession(scope: .call, meeting: call)
        XCTAssertEqual(c.turns.map(\.role), ["user", "assistant"])
        let p = ChatSession(scope: .project, meeting: call)
        XCTAssertEqual(p.file.path, root.appendingPathComponent("Acme/chat.json").path)
        XCTAssertTrue(p.turns.isEmpty)
        c.clear()
        XCTAssertTrue(c.turns.isEmpty)
    }
}

final class UTF8StreamTests: XCTestCase {
    func testCyrillicSplitAcrossChunksStaysWhole() {
        let bytes = Array("Привіт, світ".utf8)
        let s = UTF8Stream()
        var out = ""
        for b in bytes { out += s.feed(Data([b])) }   // one byte at a time: every character is split
        XCTAssertEqual(out, "Привіт, світ")
        XCTAssertFalse(out.contains("\u{FFFD}"))
    }

    func testTailBufferKeepsTheEnd() {
        let t = TailBuffer(limit: 5)
        t.append(Data("hello world".utf8))
        XCTAssertEqual(t.text, "world")
    }
}
