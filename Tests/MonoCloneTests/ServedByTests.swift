import XCTest
@testable import MonoClone

private final class FakeTransport: RemoteTransport {
    var calls: [(path: String, method: String, body: [String: Any]?)] = []
    var events: [[String: Any]] = [["t": "text", "v": "hi"], ["t": "done", "code": 0]]
    var streamError: Error?
    var duringStream: (@MainActor () -> Void)?
    var serverReply: ((String) -> [String: Any])?
    func json(_ path: String, method: String, body: [String: Any]?) async throws -> [String: Any] {
        calls.append((path, method, body))
        if path.hasPrefix("/api/sessions/"), let serverReply { return serverReply(path) }
        return [:]
    }
    @MainActor func stream(_ path: String, body: [String: Any], onEvent: @escaping ([String: Any]) -> Void) async throws {
        calls.append((path, "POST", body))
        if let streamError { throw streamError }
        events.forEach(onEvent)
        if let duringStream {
            try await Task.sleep(for: .milliseconds(180))
            duringStream()
        }
    }
}

final class ServedByTests: XCTestCase {
    private func wire(_ id: UUID, folder: String, extra: [String: Any] = [:], reply: String = "ok") -> [String: Any] {
        ["id": id.uuidString, "folder": folder, "model": ["id": "sonnet", "provider": "claude"],
         "messages": [["id": UUID().uuidString, "role": "user", "text": "hello", "done": true], ["id": UUID().uuidString, "role": "agent", "text": reply, "done": true]]].merging(extra) { $1 }
    }

    func testEncodeDecodeKeepsServedBy() throws {
        var s = Session(folder: NSTemporaryDirectory(), model: ModelOption(id: "sonnet", name: "Sonnet", provider: .claude))
        XCTAssertNil(SyncCodec.encode(s, updated: 1)["servedBy"])
        s.servedBy = "server"
        XCTAssertEqual(SyncCodec.encode(s, updated: 1)["servedBy"] as? String, "server")
        let back = try XCTUnwrap(SyncCodec.decode(SyncCodec.encode(s, updated: 1), existing: nil))
        XCTAssertEqual(back.servedBy, "server")
        // A server copy without the field keeps what this Mac already knows.
        var json = wire(s.id, folder: NSTemporaryDirectory()); json["folder"] = nil
        XCTAssertEqual(SyncCodec.decode(json, existing: s)?.servedBy, "server")
        XCTAssertNil(SyncCodec.decode(wire(UUID(), folder: NSTemporaryDirectory()), existing: nil)?.servedBy)
    }

    func testLegacyChatWithServerOnlyFolderIsServerServed() throws {
        let legacy = try XCTUnwrap(SyncCodec.decode(wire(UUID(), folder: "/home/user/proj-that-is-not-here"), existing: nil))
        XCTAssertEqual(legacy.servedBy, "server")
        XCTAssertEqual(legacy.folder, NSHomeDirectory(), "never a nonexistent working directory")
        let mirror = try XCTUnwrap(SyncCodec.decode(wire(UUID(), folder: ProjectMirror.serverRoot + "nothing-like-this-xyz"), existing: nil))
        XCTAssertEqual(mirror.servedBy, "server")
        XCTAssertNil(try XCTUnwrap(SyncCodec.decode(wire(UUID(), folder: NSTemporaryDirectory()), existing: nil)).servedBy)
        // A mirrored project whose real folder exists here stays a Mac chat, as before.
        let real = FileManager.default.temporaryDirectory.appendingPathComponent("served-by-real-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: real) }
        let mapped = try XCTUnwrap(SyncCodec.decode(wire(UUID(), folder: ProjectMirror.serverRoot + (real.path.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")), existing: nil))
        XCTAssertNil(mapped.servedBy)
    }

    func testRunTarget() {
        var s = Session(folder: "/tmp", model: ModelOption(id: "sonnet", name: "Sonnet", provider: .claude))
        XCTAssertEqual(RunTarget.of(s), .local)
        s.servedBy = "server"; XCTAssertEqual(RunTarget.of(s), .server)
        s.incognito = true; XCTAssertEqual(RunTarget.of(s), .local, "incognito never leaves this Mac")
    }

    func testChatBodyLeavesFolderAndTitleToTheServer() {
        var s = Session(folder: "/Users/x/proj", model: ModelOption(id: "sonnet", name: "Sonnet", provider: .claude))
        s.projectID = "p1"
        let body = RemoteRun.chatBody(session: s, text: "go", model: s.model, permission: .autoEdits, effort: .xhigh)
        XCTAssertNil(body["folder"]); XCTAssertNil(body["title"])
        XCTAssertEqual(body["permission"] as? String, "autoEdits"); XCTAssertEqual(body["effort"] as? String, "xhigh")
        XCTAssertEqual(body["projectId"] as? String, "p1"); XCTAssertEqual(body["prompt"] as? String, "go")
        XCTAssertEqual(body["sessionId"] as? String, SyncCodec.id(s.id))
    }

    func testPlanModeSendsPlanFlagAndReadOnlyForLeadAndPlainChats() {
        var s = Session(folder: "/tmp", model: ModelOption(id: "sonnet", name: "Sonnet", provider: .claude))
        for lead in [false, true] {
            s.projectID = lead ? "p1" : nil
            let on = RemoteRun.chatBody(session: s, text: RemoteRun.planPrefix + "x", model: s.model, permission: .full, effort: .medium, plan: RemoteRun.isPlan(RemoteRun.planPrefix + "x"))
            XCTAssertEqual(on["planMode"] as? Bool, true); XCTAssertEqual(on["permission"] as? String, "readOnly", "plan never sends full access")
            let off = RemoteRun.chatBody(session: s, text: "x", model: s.model, permission: .full, effort: .medium, plan: RemoteRun.isPlan("x"))
            XCTAssertNil(off["planMode"]); XCTAssertEqual(off["permission"] as? String, "full")
        }
    }

    @MainActor func testPlanSteerCarriesPlanMode() async throws {
        let fake = FakeTransport()
        let (store, id, _) = serverStore(fake: fake)
        store.mutate(id) { $0.working = true }
        store.send(RemoteRun.planPrefix + "more", attachments: [], to: id)
        try await Task.sleep(nanoseconds: 100_000_000)
        let steer = try XCTUnwrap(fake.calls.first { $0.path == "/api/steer" }?.body)
        XCTAssertEqual(steer["planMode"] as? Bool, true); XCTAssertEqual(steer["permission"] as? String, "readOnly")
    }

    @MainActor private func serverStore(lead: Bool = false, fake: FakeTransport) -> (Store, UUID, () -> Bool) {
        let store = Store(load: false)
        var launched = false
        store.makeRunner = { launched = true; return Runner() }
        store.remoteTransport = fake
        store.remotePollNanos = 20_000_000
        if lead { _ = store.quickProject() } else { store.newSession() }
        let id = store.selected!
        store.mutate(id) { $0.servedBy = "server"; $0.folder = NSHomeDirectory() }
        return (store, id, { launched })
    }
    @MainActor private func waitUntilIdle(_ store: Store, _ id: UUID) async {
        for _ in 0..<200 where store.sessions.first(where: { $0.id == id })?.working != false || store.remoteTasks[id] != nil { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    @MainActor func testStreamBeforeFirstPollAndWithoutFinalSnapshot() async {
        let fake = FakeTransport()
        let (store, id, _) = serverStore(fake: fake)
        store.remotePollNanos = 5_000_000_000
        fake.events = [["t": "think", "v": "reasoning"]] + (0..<1000).map { _ in ["t": "text", "v": "a"] } + [["t": "done", "code": 0]]
        fake.duringStream = { [weak store] in
            let last = store?.sessions.first { $0.id == id }?.messages.last
            XCTAssertEqual(last?.text.count, 1000)
            XCTAssertEqual(last?.thinking, "reasoning")
        }
        store.send("hello", attachments: [], to: id)
        await waitUntilIdle(store, id)
        XCTAssertEqual(store.sessions.first { $0.id == id }?.messages.last?.text.count, 1000)
    }

    @MainActor func testRejectedTurnPreservesNewTyping() async {
        let fake = FakeTransport()
        fake.streamError = RemoteFailure(reachable: true, text: "busy")
        let (store, id, _) = serverStore(fake: fake)
        store.send("first", attachments: [], to: id)
        store.setDraft("second", for: id)
        await waitUntilIdle(store, id)
        XCTAssertEqual(store.drafts[id], "first\n\nsecond")
        XCTAssertFalse(store.sessions.first { $0.id == id }!.messages.contains { $0.role == .user })
    }

    @MainActor func testStalePollCannotReplaceDifferentPromptOrShrinkOutput() async {
        let fake = FakeTransport()
        let (store, id, _) = serverStore(fake: fake)
        store.mutate(id) { $0.messages = [Message(role: .user, text: "hello"), Message(role: .agent, text: "longer")] }
        fake.serverReply = { _ in self.wire(id, folder: "/tmp", reply: "long") }
        await store.pullRemote(id, fake)
        XCTAssertEqual(store.sessions.first { $0.id == id }?.messages.last?.text, "longer")
        store.mutate(id) { $0.messages[0].text = "different" }
        await store.pullRemote(id, fake, final: true)
        XCTAssertEqual(store.sessions.first { $0.id == id }?.messages.first?.text, "different")
    }

    @MainActor func testCancelledPollCannotOverwriteNewerReply() async {
        let fake = FakeTransport()
        let (store, id, _) = serverStore(fake: fake)
        fake.serverReply = { _ in self.wire(id, folder: "/tmp", reply: "stale") }
        let poll = Task { @MainActor in await store.pullRemote(id, fake) }
        poll.cancel()
        await poll.value
        XCTAssertFalse(store.sessions.first { $0.id == id }?.messages.last?.text == "stale")
    }

    @MainActor func testInterruptedStreamResumesFromServerWithoutResending() async {
        let fake = FakeTransport()
        fake.events = [["t": "text", "v": "partial"]]
        let (store, id, _) = serverStore(fake: fake)
        fake.serverReply = { _ in
            self.wire(id, folder: "/tmp", extra: ["working": false, "servedBy": "server"], reply: "recovered")
        }
        store.send("hello", attachments: [], to: id)
        await waitUntilIdle(store, id)
        XCTAssertEqual(store.sessions.first { $0.id == id }?.messages.last?.text, "recovered")
        XCTAssertEqual(fake.calls.filter { $0.path == "/api/chat" }.count, 1)
        XCTAssertNil(store.remoteTasks[id])
    }

    @MainActor func testServerChatNeverReachesTheLocalLauncher() async throws {
        let fake = FakeTransport()
        fake.serverReply = { _ in [:] }
        let (store, id, launched) = serverStore(fake: fake)
        fake.serverReply = { _ in
            var j = self.wire(id, folder: "/home/user/x", extra: ["servedBy": "server", "working": false], reply: "From your server")
            j["title"] = "T"; return j
        }
        store.send("hello", attachments: [], to: id)
        await waitUntilIdle(store, id)
        XCTAssertFalse(launched(), "no CLI or local agent")
        XCTAssertEqual(fake.calls.first?.path, "/api/chat")
        XCTAssertEqual(fake.calls.first?.body?["prompt"] as? String, "hello")
        let s = try XCTUnwrap(store.sessions.first { $0.id == id })
        XCTAssertFalse(s.working); XCTAssertEqual(s.messages.last?.text, "From your server"); XCTAssertEqual(s.messages.last?.done, true)
        XCTAssertEqual(s.servedBy, "server"); XCTAssertNotEqual(s.folder, "/home/user/x")
    }

    @MainActor func testServerLeadSkipsLocalRoutingAndWorkers() async throws {
        let fake = FakeTransport()
        let (store, id, launched) = serverStore(lead: true, fake: fake)
        defer { store.finishPersistent(id) }
        fake.serverReply = { _ in self.wire(id, folder: "/home/user/x", extra: ["servedBy": "server"], reply: "```worker\nclaude: do it\n```") }
        XCTAssertTrue(store.isLeadChat(store.sessions.first { $0.id == id }))
        store.send("start", attachments: [], to: id)
        XCTAssertTrue(store.routing.isEmpty, "no local subscription routing")
        await waitUntilIdle(store, id)
        XCTAssertFalse(launched())
        XCTAssertNil(store.workerTasks[id]); XCTAssertNil(store.workerRuns[id]); XCTAssertTrue(store.routing.isEmpty)
        store.delegateIfAsked(id)
        XCTAssertNil(store.workerTasks[id], "the server runs a lead's workers")
    }

    @MainActor func testUnreachableServerSaysSoAndDoesNotRunLocally() async throws {
        let fake = FakeTransport()
        fake.streamError = RemoteFailure(reachable: false, text: RemoteRun.unreachableText)
        let (store, id, launched) = serverStore(fake: fake)
        store.send("hello", attachments: [], to: id)
        await waitUntilIdle(store, id)
        XCTAssertFalse(launched())
        let s = try XCTUnwrap(store.sessions.first { $0.id == id })
        XCTAssertFalse(s.working)
        XCTAssertEqual(s.messages.filter { $0.role == .agent }.count, 1)
        XCTAssertEqual(s.messages.last?.text, "This chat runs on your server, which could not be reached. Check Tailscale and try again.")
        XCTAssertEqual(s.messages.last?.done, true)
        XCTAssertFalse(s.messages.contains { $0.role == .user && $0.text == "hello" }, "an undelivered message is not left looking sent")
        XCTAssertEqual(store.drafts[id], "hello", "and it goes back to the box")
    }

    @MainActor func testStopCallsTheServer() async throws {
        let fake = FakeTransport()
        let (store, id, _) = serverStore(fake: fake)
        store.stop(id)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(fake.calls.contains { $0.path == "/api/stop" && $0.body?["sessionId"] as? String == SyncCodec.id(id) })
    }

    @MainActor func testSecondMessageWhileRunningIsQueuedAndOfferedToTheServer() async throws {
        let fake = FakeTransport()
        let (store, id, launched) = serverStore(fake: fake)
        store.mutate(id) { $0.working = true }
        store.send("and this", attachments: [], to: id)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.queued[id]?.map(\.text), ["and this"])
        XCTAssertTrue(fake.calls.contains { $0.path == "/api/steer" })
        XCTAssertFalse(launched())
    }

    func testPersistentTurnsKeepThePlanState() {
        let id = UUID()
        XCTAssertTrue(RemoteRun.plan(for: id, text: RemoteRun.planPrefix + "work"))
        XCTAssertTrue(RemoteRun.plan(for: id, text: Persistent.prompt), "automatic turn stays in Plan")
        XCTAssertFalse(RemoteRun.plan(for: id, text: "now edit"))
        XCTAssertFalse(RemoteRun.plan(for: id, text: Persistent.prompt))
        XCTAssertFalse(RemoteRun.plan(for: UUID(), text: Persistent.prompt))
    }
}
