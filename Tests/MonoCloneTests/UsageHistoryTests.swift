import XCTest
@testable import MonoClone

final class UsageHistoryTests: XCTestCase {
    func testImportsClaudeFinalCountsAndCodexDeltasAcrossArchives() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        func log(_ path: String, _ contents: String) throws {
            let file = home.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }

        try log(".claude/projects/a/log.jsonl", """
        {"type":"user","permissionMode":"plan"}
        {"type":"assistant","timestamp":"2026-12-01T22:00:00Z","effort":"high","message":{"id":"a","model":"claude-opus","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":1}}}
        {"type":"assistant","timestamp":"2026-12-01T22:00:01Z","effort":"high","message":{"id":"a","model":"claude-opus","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":7}}}
        {"type":"assistant","message":{"usage":
        """)
        try log("second/projects/a/log.jsonl", """
        {"type":"assistant","timestamp":"2026-12-01T22:00:00Z","message":{"id":"b","model":"claude-sonnet","usage":{"input_tokens":6,"output_tokens":4}}}
        """)
        let codex = """
        {"type":"session_meta","payload":{"id":"example","creator_account_id":"recorded","originator":"codex-tui"}}
        {"type":"turn_context","payload":{"model":"example","effort":"high","collaboration_mode":{"mode":"plan"}}}
        {"type":"event_msg","ordinal":3,"timestamp":"2026-12-01T22:00:01Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"output_tokens":10,"cached_input_tokens":40,"reasoning_output_tokens":5,"total_tokens":110}}}}
        {"type":"event_msg","ordinal":4,"timestamp":"2026-12-01T22:00:02Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100,"output_tokens":10,"cached_input_tokens":40,"total_tokens":110}}}}
        {"type":"turn_context","payload":{"model":"new-model","effort":"low","collaboration_mode":{"mode":"default"}}}
        {"type":"event_msg","ordinal":6,"timestamp":"2026-12-02T22:00:00Z","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":220,"output_tokens":15,"cached_input_tokens":100,"total_tokens":235}}}}
        """
        try log(".codex/sessions/2026/example.jsonl", codex)
        try log(".codex/archived_sessions/example.jsonl", codex)
        try log(".codex/auth.json", #"{"tokens":{"account_id":"recorded"}}"#)
        let profiles = [AccountProfile(id: "one", name: "Primary"), AccountProfile(id: "two", name: "Second", configDirectory: home.appendingPathComponent("second").path)]
        let usage = UsageHistoryReader().read(accounts: profiles, sessions: [], home: home)
        XCTAssertEqual(usage.records.count, 4)
        XCTAssertEqual(usage.tokens, HistoryTokens(input: 286, output: 26, cached: 130))
        XCTAssertEqual(usage.records.first(where: { $0.provider == .codex && $0.mode == "Plan" })?.tokens.total, 110)
        XCTAssertEqual(usage.records.first(where: { $0.provider == .claude && $0.mode == "Plan" })?.tokens.total, 67)
        XCTAssertEqual(usage.records.first(where: { $0.model == "new-model" })?.tokens.total, 125)
        XCTAssertEqual(usage.breakdown(\.account).first?.label, "Codex · current login")
        XCTAssertEqual(usage.breakdown(\.account).last?.label, "Second")
    }

    func testHistoricalReplyStatsIdentifyProviderAndPartialCounts() throws {
        let session = Session(folder: "/tmp", model: .fallback)
        let cloud = Message(role: .agent, text: "", stats: "vendor/model · 42 in · 13 out · $0", usageEffort: .high)
        let cloudUsage = try XCTUnwrap(UsageHistoryReader.savedUsage(cloud, in: session))
        XCTAssertEqual(cloudUsage.provider, .openrouter)
        XCTAssertEqual(cloudUsage.tokens.total, 55)
        XCTAssertEqual(cloudUsage.effort, "High")
        XCTAssertEqual(cloudUsage.mode, "Chat")

        let oldLocal = Message(role: .agent, text: "", stats: "20 tokens · 8.2 tok/s")
        let oldUsage = try XCTUnwrap(UsageHistoryReader.savedUsage(oldLocal, in: session))
        XCTAssertEqual(oldUsage.provider, .ollama)
        XCTAssertEqual(oldUsage.tokens.output, 20)
        XCTAssertTrue(oldUsage.outputOnly)
    }

    func testSummaryStreakAndAverages() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let d0 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        func day(_ n: Int, _ t: Int) -> UsageHistory.Day {
            UsageHistory.Day(date: cal.date(byAdding: .day, value: n, to: d0)!, sources: [.claude: HistoryTokens(input: t, output: 0, cached: 0)])
        }
        let days = [day(0, 100), day(1, 100), day(2, 100), day(4, 100), day(5, 100), day(9, 400)]
        let s = UsageHistory.summary(days: days, first: d0, last: cal.date(byAdding: .day, value: 9, to: d0)!, calendar: cal)
        XCTAssertEqual(s, UsageHistory.Summary(longestStreak: 3, averagePerDay: 90, averagePerWeek: 630, total: 900))
        XCTAssertEqual(UsageHistory.heatLevel(0, max: 400), 0)
        XCTAssertEqual(UsageHistory.heatLevel(1, max: 400), 1)
        XCTAssertEqual(UsageHistory.heatLevel(400, max: 400), 4)
    }
}
