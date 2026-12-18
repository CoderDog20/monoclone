import XCTest
@testable import MonoClone

final class LoopAndClockTests: XCTestCase {
    func testClockNoteGivesDateTimeAndZone() {
        let note = ModelAgent.clockNote(Date(timeIntervalSince1970: 1_796_748_480), zone: TimeZone(identifier: "America/Los_Angeles")!)
        XCTAssertTrue(note.contains("Tuesday, December 8, 2026"), note)
        XCTAssertTrue(note.contains("8:48 AM"), note)
        XCTAssertTrue(note.contains("PST"), note)
    }
    func testRepeatedLinesCountAsALoop() {
        let line = "I'll try to run `date` via a command tool. (Wait, I don't have it).\n\n"
        XCTAssertTrue(RepeatGuard.isLooping("Sure.\n" + String(repeating: line, count: 5)))
        // The same loop with two lines taking turns.
        let pair = "Let me try `list_files` or `search_files`.\n" + line
        XCTAssertTrue(RepeatGuard.isLooping(String(repeating: pair, count: 5)))
    }
    func testAPhraseRepeatedOnOneLineIsALoop() {
        XCTAssertTrue(RepeatGuard.isLooping("to enable advanced AI " + String(repeating: "or enough way more complexs AI ", count: 8)))
        XCTAssertTrue(RepeatGuard.isLooping(String(repeating: "or enough way ", count: 20)))
        XCTAssertFalse(RepeatGuard.isLooping(String(repeating: "or enough way ", count: 4)))
        XCTAssertFalse(RepeatGuard.isLooping(String(repeating: "-", count: 400)))
        XCTAssertFalse(RepeatGuard.isLooping(String(repeating: "0.0f, ", count: 100)))
    }
    func testNormalTextIsNotALoop() {
        let line = "This same sentence is long enough to count.\n"
        XCTAssertFalse(RepeatGuard.isLooping(String(repeating: line, count: 4)))
        XCTAssertFalse(RepeatGuard.isLooping(String(repeating: "    </div>\n", count: 30)))
        XCTAssertFalse(RepeatGuard.isLooping((1...40).map { "Item number \($0) in a long ordinary list.\n" }.joined()))
        XCTAssertFalse(RepeatGuard.isLooping(""))
    }
    @MainActor func testARunSendsTheClockAndCutsOffALoop() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProvider.self]
        let original = HTTP.session; HTTP.session = URLSession(configuration: config)
        defer { HTTP.session = original }
        let said = String(repeating: "I'll try to run the date command with a tool.\n", count: 6)
        MockProvider.requests = []
        MockProvider.responses = [["message": ["role": "assistant", "content": said], "done": false]]
        var shown = ""
        try await ModelAgent.run(model: .init(id: "local", name: "Local", provider: .ollama), history: [Message(role: .user, text: "what time is it")], cwd: NSTemporaryDirectory(), permission: .auto, ollamaURL: "http://127.0.0.1:11434", onChunk: { shown += $0 }, approve: { _, _ in false })
        XCTAssertTrue(shown.contains("kept repeating itself"), shown)
        let sent = (MockProvider.requests.last?["messages"] as? [[String: Any]])?.last?["content"] as? String ?? ""
        XCTAssertTrue(sent.hasPrefix("what time is it\n\n(Clock on the user's computer"), sent)
    }
    /// A local model only skips re-reading what is word for word the same as last time.
    @MainActor func testEarlierMessagesAreSentTheSameOnTheNextTurn() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProvider.self]
        let original = HTTP.session; HTTP.session = URLSession(configuration: config)
        defer { HTTP.session = original }
        func sent(_ history: [Message]) async throws -> [String] {
            MockProvider.requests = []
            MockProvider.responses = [["message": ["role": "assistant", "content": "ok"], "done": true]]
            try await ModelAgent.run(model: .init(id: "local", name: "Local", provider: .ollama), history: history, cwd: NSTemporaryDirectory(), permission: .auto, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in false }, web: false)
            return (MockProvider.requests.last?["messages"] as? [[String: Any]] ?? []).compactMap { $0["content"] as? String }
        }
        var first = Message(role: .user, text: "hi"); first.created = Date(timeIntervalSince1970: 1_796_748_480)
        var next = Message(role: .user, text: "and now?"); next.created = Date(timeIntervalSince1970: 1_796_749_000)
        let one = try await sent([first])
        let two = try await sent([first, Message(role: .agent, text: "ok"), next])
        XCTAssertEqual(Array(two.prefix(one.count)), one)
        XCTAssertNotEqual(two.last, one.last)
    }
}
