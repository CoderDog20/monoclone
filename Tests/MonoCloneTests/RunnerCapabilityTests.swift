import XCTest
@testable import MonoClone

final class RunnerCapabilityTests: XCTestCase {
    @MainActor func testCloudDefaultCanBeLowered() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: Pref.defaultPermission)
        defer { defaults.set(previous, forKey: Pref.defaultPermission) }
        defaults.removeObject(forKey: Pref.defaultPermission)
        let store = Store(load: false)
        store.adoptSyncedPermission(.auto)
        XCTAssertEqual(store.permission(for: .openrouter), .full)
        XCTAssertEqual(store.permission(for: .ollama), .auto)
        defaults.set(Permission.readOnly.rawValue, forKey: Pref.defaultPermission)
        XCTAssertEqual(store.permission(for: .openrouter), .readOnly)
        store.permission = .supervised
        XCTAssertEqual(store.permission(for: .openrouter), .supervised)
        store.resetPermissionOverride()
        XCTAssertEqual(store.permission(for: .openrouter), .readOnly)
        let tools = AgentActions.tools(.readOnly).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        XCTAssertEqual(Set(tools), Set(["read_file", "list_files", "search_files"]))
    }

    @MainActor func testWebRestrictionClearsAfterSearchTurnsOff() {
        let store = Store(load: false)
        let model = ModelOption(id: "test", name: "Fixture", provider: .openrouter)
        store.model = model
        store.permission = .full
        var chat = Session(folder: "/tmp", model: model)
        chat.messages = [Message(role: .agent, text: "OK", by: model, requestedPermission: .full,
                                 capability: RunnerCapability.webRestriction)]
        store.sessions = [chat]
        store.selected = chat.id
        XCTAssertEqual(store.capabilityLabel(web: true), RunnerCapability.webRestriction)
        XCTAssertNil(store.capabilityLabel(web: false))
        chat.messages[0].capability = "Chat only"
        store.sessions = [chat]
        XCTAssertEqual(store.capabilityLabel(web: false), "Chat only")
        XCTAssertEqual(SyncCodec.decode(SyncCodec.encode(chat, updated: 0), existing: chat)?.messages.first?.requestedPermission, .full)
    }

    func testManagedReadOnlyRolloutIsReported() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let rollouts = root.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: rollouts, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let context = """
        {"timestamp":"\(fmt.string(from: now))","type":"turn_context","payload":{"sandbox_policy":{"type":"read-only"},"permission_profile":{"type":"managed"}}}
        """
        try (context + "\n").write(to: rollouts.appendingPathComponent("rollout-thread.jsonl"), atomically: true, encoding: .utf8)
        let monitor = CompactionMonitor(since: now, codexHome: root.path)
        XCTAssertTrue(monitor.poll(thread: "thread", force: true).isEmpty)
        XCTAssertTrue(monitor.takeCapability()?.hasPrefix("Read-only · managed Codex host") == true)
        XCTAssertNil(monitor.takeCapability())
        let result = """
        {"timestamp":"\(fmt.string(from: now))","type":"response_item","payload":{"type":"custom_tool_call_output","output":[{"type":"input_text","text":"exec_command failed: CreateProcess { message: Rejected(approval request failed) }"}]}}
        """
        try (context + "\n" + result + "\n").write(to: rollouts.appendingPathComponent("rollout-thread.jsonl"), atomically: false, encoding: .utf8)
        _ = monitor.poll(thread: "thread", force: true)
        let notice = try XCTUnwrap(monitor.takeCapability())
        XCTAssertTrue(notice.hasPrefix("Read-only"))
        XCTAssertTrue(notice.contains("Approval request failed"))
    }

    func testOnlyRunnerDiagnosticsReportApprovalFailure() {
        XCTAssertNotNil(RunnerCapability.diagnostic(#"{"type":"error","message":"approval request failed"}"#))
        XCTAssertNil(RunnerCapability.diagnostic(#"{"type":"item.completed","item":{"type":"agent_message","text":"approval request failed"}}"#))
    }

    func testOpenRouterFallbackRequiresAnEndpointOrToolError() {
        XCTAssertTrue(ModelAgent.cloudToolRejection("OpenRouter: No endpoints found that support tool use (HTTP 404)"))
        XCTAssertFalse(ModelAgent.cloudToolRejection("No endpoints found matching your data policy"))
        XCTAssertFalse(ModelAgent.cloudToolRejection("Insufficient credits"))
    }
}
