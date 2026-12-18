import XCTest
@testable import MonoClone

final class PromptDeliveryTests: XCTestCase {
    func testCodexInstructionsUseASeparateChannelOnNewAndResumedThreads() throws {
        let instruction = #"Read silently. Quoted: "hello""#
        for resume in [nil, "thread-id"] {
            let command = CLICommand.make(model: ModelOption(id: "default", name: "Codex", provider: .codex), account: nil, permission: .readOnly, effort: .low, resume: resume, systemPrompt: instruction)
            let setting = try XCTUnwrap(command.arguments.first { $0.hasPrefix("developer_instructions=") })
            let value = String(setting.dropFirst("developer_instructions=".count))
            XCTAssertEqual(try JSONDecoder().decode(String.self, from: Data(value.utf8)), instruction)
            XCTAssertEqual(command.arguments.filter { $0.hasPrefix("developer_instructions=") }.count, 1)
        }
    }

    func testPromptSnapshotSurvivesSyncWithoutChangingUserText() throws {
        var session = Session(project: "tmp", folder: "/tmp", model: .fallback)
        var message = Message(role: .user, text: "/context")
        message.systemPrompt = "Read silently"
        session.messages = [message]
        let decoded = try XCTUnwrap(SyncCodec.decode(SyncCodec.encode(session, updated: 1), existing: nil))
        XCTAssertEqual(decoded.messages[0].text, "/context")
        XCTAssertEqual(decoded.messages[0].systemPrompt, "Read silently")
    }

    func testCompactionIsPersistentAndNotDuplicatedByPolling() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = folder.appendingPathComponent(".codex/sessions/2026")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = sessions.appendingPathComponent("rollout-test-thread.jsonl")
        let event = "{\"type\":\"compacted\",\"timestamp\":\"2026-12-09T12:00:00.000Z\",\"payload\":{}}\n"
        try Data(event.utf8).write(to: file)
        let monitor = CompactionMonitor(since: Date(timeIntervalSince1970: 0), home: folder)
        XCTAssertEqual(monitor.poll(thread: "test-thread", force: true).first?.title, "Context compacted")
        XCTAssertTrue(monitor.poll(thread: "test-thread", force: true).isEmpty)
        var decoder = EventDecoder(provider: .claude)
        XCTAssertEqual(decoder.decode(#"{"type":"system","subtype":"compact_boundary"}"#).activity?.title, "Context compacted")
    }

    func testQuietStartMigrationIsIdempotent() {
        let suite = "MonoClone.PromptDelivery." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1, forKey: PromptPolicy.versionKey)
        defaults.set("Custom rule", forKey: Pref.systemSubscription)
        PromptPolicy.migrate(defaults)
        let first = defaults.string(forKey: Pref.systemSubscription)!
        PromptPolicy.migrate(defaults)
        XCTAssertEqual(first, defaults.string(forKey: Pref.systemSubscription))
        XCTAssertTrue(first.contains(PromptPolicy.quietStart))
        XCTAssertTrue(first.contains("Custom rule"))
    }
}
