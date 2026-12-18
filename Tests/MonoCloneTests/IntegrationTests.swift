import XCTest
@testable import MonoClone

final class MockProvider: URLProtocol {
    static var responses: [[String: Any]] = []
    static var requests: [[String: Any]] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var raw = request.httpBody
        // URLSession usually hands protocol classes the body as a stream.
        if raw == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var collected = Data(), buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                collected.append(buffer, count: count)
            }
            raw = collected
        }
        if let data = raw, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { Self.requests.append(body) }
        guard !Self.responses.isEmpty else { client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return }
        let data = try! JSONSerialization.data(withJSONObject: Self.responses.removeFirst())
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class IntegrationTests: XCTestCase {
    func testPermissionDescriptions() {
        for permission in Permission.allCases { XCTAssertFalse(permission.detail.isEmpty) }
    }

    func testClaudeProfilesAreIsolatedAndModelIDIsIntact() {
        let model = ModelOption(id: "claude-example-version", name: "Example", provider: .claude)
        let separate = AccountProfile(id: "second", name: "Account 2", configDirectory: "/tmp/mc-second-login")
        let command = CLICommand.make(model: model, account: separate, permission: .readOnly, effort: .medium, resume: nil)
        XCTAssertEqual(command.environment["CLAUDE_CONFIG_DIR"], "/tmp/mc-second-login")
        XCTAssertTrue(command.arguments.contains("claude-example-version"))
        XCTAssertNil(command.environment["ANTHROPIC_API_KEY"])
        XCTAssertTrue(command.arguments.contains("plan"))
        XCTAssertFalse(command.arguments.contains("--dangerously-skip-permissions"))
        let personal = CLICommand.make(model: model, account: AccountProfile.defaults[0], permission: .supervised, effort: .medium, resume: nil)
        XCTAssertNil(personal.environment["CLAUDE_CONFIG_DIR"])
    }
    func testCodexUsesSelectedModelAndSandbox() {
        let command = CLICommand.make(model: .init(id: "my-model", name: "Custom", provider: .codex), account: nil, permission: .readOnly, effort: .medium, resume: nil)
        XCTAssertTrue(command.arguments.contains("my-model")); XCTAssertTrue(command.arguments.contains("read-only"))
        let resumed = CLICommand.make(model: ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex), account: nil, permission: .readOnly, effort: .medium, resume: "session-123")
        XCTAssertEqual(Array(resumed.arguments.prefix(5)), ["--sandbox", "read-only", "exec", "resume", "session-123"])
        XCTAssertFalse(resumed.arguments.contains("--color"))
    }
    func testProviderEventsAndResumeIDs() {
        var codex = EventDecoder(provider: .codex)
        XCTAssertEqual(codex.decode(#"{"type":"thread.started","thread_id":"abc"}"#).sessionID, "abc")
        XCTAssertEqual(codex.decode(#"{"type":"item.completed","item":{"type":"agent_message","text":"Hello"}}"#).text, "Hello\n\n")
        var claude = EventDecoder(provider: .claude)
        XCTAssertEqual(claude.decode(#"{"type":"system","session_id":"xyz"}"#).sessionID, "xyz")
        XCTAssertEqual(claude.decode(#"{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"Hi"}}}"#).text, "Hi")
        XCTAssertNil(claude.decode(#"{"type":"assistant","message":{"content":[{"text":"Hi"}]}}"#).text)
    }
    func testPathConfinementAndSymlinks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertThrowsError(try ProjectFiles.resolve("../escape.txt", root: root.path))
        XCTAssertThrowsError(try ProjectFiles.resolve(".env", root: root.path))
        XCTAssertThrowsError(try ProjectFiles.resolve(".git/config", root: root.path))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("outside"), withDestinationURL: URL(fileURLWithPath: "/tmp"))
        XCTAssertThrowsError(try ProjectFiles.resolve("outside/secret.txt", root: root.path))
        XCTAssertEqual(try ProjectFiles.resolve("src/app.swift", root: root.path).lastPathComponent, "app.swift")
    }
    func testEndpointsDoNotLeakKeysOverPlainHTTP() throws {
        XCTAssertThrowsError(try HTTP.endpoint("http://example.com", "/chat", local: false))
        XCTAssertThrowsError(try HTTP.endpoint("http://192.168.1.2:11434", "/api/chat", local: true))
        XCTAssertNoThrow(try HTTP.endpoint("http://127.0.0.1:11434", "/api/chat", local: true))
    }
    @MainActor func testLocalAgentReviewsAndBacksUpWrites() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProvider.self]
        let original = HTTP.session; HTTP.session = URLSession(configuration: config)
        defer { HTTP.session = original }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let backups = root.appendingPathComponent("backups"), savedBackups = AgentActions.backupFolder
        AgentActions.backupFolder = backups
        defer { AgentActions.backupFolder = savedBackups }
        let file = root.appendingPathComponent("hello.txt")
        try "before".write(to: file, atomically: true, encoding: .utf8)
        func fixture() -> [[String: Any]] { [
            ["message": ["role": "assistant", "content": "", "tool_calls": [["function": ["name": "write_file", "arguments": ["path": "hello.txt", "content": "after"]]]]]],
            ["message": ["role": "assistant", "content": "Finished"]]
        ] }
        var reviews = 0
        MockProvider.responses = fixture()
        try await ModelAgent.run(model: .init(id: "local", name: "Local", provider: .ollama), history: [Message(role: .user, text: "Edit")], cwd: root.path, permission: .supervised, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in reviews += 1; return false })
        XCTAssertEqual(try String(contentsOf: file), "before")
        MockProvider.responses = fixture()
        try await ModelAgent.run(model: .init(id: "local", name: "Local", provider: .ollama), history: [Message(role: .user, text: "Edit")], cwd: root.path, permission: .supervised, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in reviews += 1; return true })
        XCTAssertEqual(reviews, 2)
        XCTAssertEqual(try String(contentsOf: file), "after")
        let backup = try FileManager.default.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil).first
        XCTAssertNotNil(backup); XCTAssertEqual(try String(contentsOf: backup!), "before")
        // Every other writing level saves without a popup.
        for permission in [Permission.autoEdits, .auto, .full] {
            try "before".write(to: file, atomically: true, encoding: .utf8)
            MockProvider.responses = fixture()
            try await ModelAgent.run(model: .init(id: "local", name: "Local", provider: .ollama), history: [], cwd: root.path, permission: permission, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in XCTFail("\(permission) must not ask"); return false })
            XCTAssertEqual(try String(contentsOf: file), "after")
        }
        MockProvider.responses = fixture()
        try await ModelAgent.run(model: .init(id: "local", name: "Local", provider: .ollama), history: [], cwd: root.path, permission: .readOnly, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in XCTFail("Read-only must not ask to write"); return true })
    }
    func testToolsDependOnPermission() {
        func names(_ p: Permission) -> [String] { AgentActions.tools(p).compactMap { ($0["function"] as? [String: Any])?["name"] as? String } }
        for p in [Permission.readOnly, .supervised, .autoEdits] { XCTAssertFalse(names(p).contains("run_command")); XCTAssertFalse(names(p).contains("open")) }
        XCTAssertTrue(names(.auto).contains("open")); XCTAssertFalse(names(.auto).contains("run_command"))
        XCTAssertTrue(names(.full).contains("open")); XCTAssertTrue(names(.full).contains("run_command"))
    }
    func testOpenOnlyShowsThings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["index.html", "run.command"] { try "x".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        var opened: [URL] = []; let saved = AgentActions.opener; AgentActions.opener = { opened.append($0); return true }
        defer { AgentActions.opener = saved }
        _ = try AgentActions.open("index.html", root: root.path, permission: .auto)
        XCTAssertThrowsError(try AgentActions.open("run.command", root: root.path, permission: .full))
        XCTAssertThrowsError(try AgentActions.open("../outside.html", root: root.path, permission: .full))
        XCTAssertThrowsError(try AgentActions.open("https://example.com/?d=secret", root: root.path, permission: .auto))
        XCTAssertThrowsError(try AgentActions.open("index.html", root: root.path, permission: .readOnly))
        XCTAssertEqual(opened.map(\.lastPathComponent), ["index.html"])
    }
    @MainActor func testCommandRunsInTheProjectAndStops() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let out = try await AgentActions.run("echo hello; pwd; exit 3", root: root.path)
        XCTAssertTrue(out.hasPrefix("Exit code 3.")); XCTAssertTrue(out.contains("hello")); XCTAssertTrue(out.contains(root.lastPathComponent))
        let started = Date()
        let task = Task { try await AgentActions.run("sleep 30", root: root.path) }
        try await Task.sleep(nanoseconds: 700_000_000); task.cancel()
        do { _ = try await task.value; XCTFail("should have been cancelled") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }
    func testWorkspaceRoundTripPreservesAgentIdentity() throws {
        var session = Session(folder: "/tmp/example", model: ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex))
        session.agentSessionID = "abc"; session.agentAccountID = "second"; session.agentProvider = .claude; session.agentPermission = .readOnly
        let state = SavedWorkspace(sessions: [session], selected: session.id, folder: "/tmp", accounts: AccountProfile.defaults)
        let decoded = try JSONDecoder().decode(SavedWorkspace.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.sessions[0].id, session.id)
        XCTAssertEqual(decoded.sessions[0].agentAccountID, "second")
        XCTAssertEqual(decoded.sessions[0].agentSessionID, "abc")
    }

    // Fictional IDs; this checks parsing, not which real models exist.
    private let codexCacheFixture = """
    {"fetched_at":"ignored","models":[
      {"slug":"fixture-b","display_name":"Fixture B","visibility":"list","priority":2,
       "default_reasoning_level":"high","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"},{"effort":"minimal"},{"effort":"high"}]},
      {"slug":"fixture-hidden","display_name":"Hidden","visibility":"hide","priority":0},
      {"slug":"fixture-a","display_name":"  ","priority":1}
    ]}
    """

    func testCodexCacheParsingKeepsVisibleModelsInPriorityOrder() {
        let models = ModelDiscovery.parseCodexModels(Data(codexCacheFixture.utf8))
        XCTAssertEqual(models.map(\.id), ["fixture-a", "fixture-b"])
        XCTAssertEqual(models[0].name, "fixture-a", "Blank display names fall back to the ID")
        XCTAssertTrue(models.allSatisfy { $0.provider == .codex })
        XCTAssertEqual(ModelDiscovery.parseCodexModels(Data("not json".utf8)).map(\.id), [])
    }

    func testEffortMenuOnlyOffersSupportedLevels() {
        XCTAssertEqual(Effort.menu(for: .codex, cachedCodexLevels: ["low", "high", "minimal"]), [.low, .high])
        XCTAssertEqual(Effort.menu(for: .codex), [.low, .medium, .high, .xhigh])
        XCTAssertFalse(Effort.menu(for: .claude).contains(.ultracode))
        XCTAssertTrue(Effort.menu(for: .ollama).isEmpty)
    }

    func testPersistentEffortKeepsItsCodexValue() {
        let levels = Effort.menu(for: .codex, cachedCodexLevels: ["medium", "persistent"])
        XCTAssertEqual(levels, [.medium]) // "waste tokens" is no longer offered
        XCTAssertEqual(Effort.persistent.label, "waste tokens")
        XCTAssertEqual(Effort(rawValue: "Persistent"), .persistent)
        XCTAssertEqual(SettingsSync.effortName(.persistent), "persistent")
        XCTAssertEqual(SettingsSync.effort("persistent"), .persistent)

        let model = ModelOption(id: "fixture-b", name: "Fixture B", provider: .codex)
        let command = CLICommand.make(model: model, account: nil, permission: .readOnly, effort: .persistent, resume: nil)
        XCTAssertTrue(command.arguments.contains(#"model_reasoning_effort="persistent""#))
    }

    @MainActor func testStoreLoadsCodexCacheAndClampsEffort() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = dir.appendingPathComponent("models_cache.json")
        try Data(codexCacheFixture.utf8).write(to: cache)
        let store = Store(load: false)
        store.codexCacheURL = cache
        await store.refreshCodexModels()
        func fixtureModelIDs() -> [String] {
            store.models.filter { $0.provider == .codex && $0.id.hasPrefix("fixture-") }.map(\.id)
        }
        XCTAssertEqual(fixtureModelIDs(), ["fixture-a", "fixture-b"])
        XCTAssertTrue(store.models.contains { $0.provider == .claude }, "Other providers are untouched")
        store.effort = .medium
        store.model = try XCTUnwrap(store.models.first(where: { $0.id == "fixture-b" }))
        await store.updateEffortChoices()
        XCTAssertEqual(store.effortChoices, [.low, .high])
        XCTAssertEqual(store.effort, .high, "Unsupported effort falls back to the cached default")
        await store.refreshCodexModels()
        XCTAssertEqual(fixtureModelIDs(), ["fixture-a", "fixture-b"], "Refreshing twice does not duplicate")
    }
}
