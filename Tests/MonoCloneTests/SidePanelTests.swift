import XCTest
@testable import MonoClone

final class SidePanelTests: XCTestCase {
    var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("mc-side-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    func write(_ path: String, _ text: String) throws { try text.write(to: root.appendingPathComponent(path), atomically: true, encoding: .utf8) }

    func testChangesWithoutGit() throws {
        try write("src/a.txt", "one\ntwo\nthree"); try write("gone.txt", "bye"); try write("same.txt", "x"); try write(".env", "SECRET=1")
        let snap = try XCTUnwrap(FolderSnapshot.take(root.path))
        XCTAssertNil(snap.files[".env"]?.text, "secrets are never kept")
        XCTAssertEqual(snap.changes(), [])
        Thread.sleep(forTimeInterval: 0.05)
        try write("src/a.txt", "one\nTWO\nthree"); try write("new.txt", "hi"); try write("same.txt", "x"); try FileManager.default.removeItem(at: root.appendingPathComponent("gone.txt"))
        let changes = snap.changes()
        XCTAssertEqual(changes.map { $0.kind.rawValue + " " + $0.path }, ["D gone.txt", "A new.txt", "M src/a.txt"])
        XCTAssertEqual(snap.diff(changes[2]), " one\n-two\n+TWO\n three")
        XCTAssertEqual(snap.diff(changes[1]), "+hi")
        XCTAssertNil(FolderSnapshot.take(root.path, limit: 2), "too big to follow")
        XCTAssertNil(FolderSnapshot.take(NSHomeDirectory()))
    }
    @MainActor func testFileListDistinguishesMissingLimitedAndEmpty() throws {
        let missing = FilesTab.scan(root.appendingPathComponent("absent"), open: [], hidden: false, limit: 1)
        XCTAssertFalse(missing.errors.isEmpty)
        let empty = FilesTab.scan(root.appendingPathComponent("src"), open: [], hidden: false, limit: 1)
        XCTAssertTrue(empty.entries.isEmpty && empty.errors.isEmpty && !empty.limited)
        try write("zero.txt", "")
        XCTAssertTrue(FilesTab.scan(root, open: [], hidden: false, limit: 1).limited)
        XCTAssertEqual(FilePreview.preview(root.appendingPathComponent("zero.txt")), "Empty file (0 bytes).")
    }

    @MainActor func testFileListAndReportedEdits() throws {
        try write("src/a.txt", "a"); try write("z.txt", "z"); try write(".hidden", "h")
        XCTAssertEqual(FilesTab.list(root, open: [], hidden: false).map { $0.url.lastPathComponent }, ["src", "z.txt"])
        let src = FilesTab.list(root, open: [], hidden: false)[0].url.path
        XCTAssertEqual(FilesTab.list(root, open: [src], hidden: false).map(\.depth), [0, 1, 0])
        XCTAssertEqual(FilePreview.preview(root.appendingPathComponent("z.txt")), "z")
        var m = Message(role: .agent, text: "")
        m.activities = [AgentActivity(id: "1", title: "Edit file", detail: "src/a.txt", status: "completed"),
                        AgentActivity(id: "2", title: "Changed files", detail: "add /tmp/b.py", status: "completed"),
                        AgentActivity(id: "3", title: "Read file", detail: "c.txt", status: "completed")]
        XCTAssertEqual(FolderSnapshot.reported([m]), ["src/a.txt", "/tmp/b.py"])
    }
    @MainActor func testTeamRunsInOrderAndReportsInChat() async throws {
        let team = TeamStore(file: root.appendingPathComponent("team.json"))
        let store = Store(load: false); store.folder = root.path
        team.createDefault(ModelOption.fallback)
        var calls: [(String, Permission, String)] = []
        team.call = { member, prompt, permission in
            calls.append((member.name, permission, prompt))
            if member.role == .orchestrator { return (true, "plan: {\"tasks\":[{\"name\":\"Worker 1\",\"task\":\"build the page\"}]}") }
            return (true, member.name + " finished")
        }
        store.permission = .autoEdits
        team.goal = "make a page"; team.run(store)
        for _ in 0..<200 where team.running { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(calls.map(\.0), ["Orchestrator", "Worker 1", "Worker 2", "Checker"])
        XCTAssertEqual(calls.map(\.1), [.readOnly, .autoEdits, .autoEdits, .readOnly], "only workers may change files")
        XCTAssertTrue(calls[1].2.contains("build the page"))
        XCTAssertTrue(calls[2].2.contains("Worker 1 finished"), "later workers hear what was done")
        XCTAssertEqual(store.current?.working, false)
        XCTAssertTrue(store.current?.messages.last?.text.contains("**Checker**\n\nChecker finished") == true)
        XCTAssertEqual(team.progress.values.filter { $0.state == .done }.count, 4)
        XCTAssertEqual(TeamStore(file: root.appendingPathComponent("team.json")).members.count, 4)
    }
    /// A real team on a local model: MC_TEAM_TEST=<ollama model>
    @MainActor func testRealTeam() async throws {
        guard let name = ProcessInfo.processInfo.environment["MC_TEAM_TEST"] else { throw XCTSkip("set MC_TEAM_TEST=<model>") }
        let team = TeamStore(file: root.appendingPathComponent("team.json"))
        let store = Store(load: false); store.folder = root.path
        let model = ModelOption(id: name, name: name, provider: name.hasPrefix("gpt-") ? .codex : .ollama)
        team.members = [TeamMember(name: "Lead", role: .orchestrator, model: model, job: "Split the goal."),
                        TeamMember(name: "Worker 1", role: .worker, model: model, job: "Write the file."),
                        TeamMember(name: "Checker", role: .checker, model: model, job: "Check the file exists.")]
        store.permission = .autoEdits; store.effort = .low
        team.goal = "Create hello.txt containing the word hello."; team.run(store)
        for _ in 0..<600 where team.running { try await Task.sleep(nanoseconds: 1_000_000_000) }
        print(store.current?.messages.last?.text ?? "")
        XCTAssertFalse(team.running)
        XCTAssertTrue((try? String(contentsOf: root.appendingPathComponent("hello.txt"), encoding: .utf8))?.contains("hello") == true)
    }
}

final class WorkerPanelTests: XCTestCase {
    func testAutoOpenOncePerRunAndNotAfterUserClose() {
        var s = WorkerPanelState()
        XCTAssertTrue(s.shouldAutoOpen)
        s.opened = true
        XCTAssertFalse(s.shouldAutoOpen, "only once per run")
        var closed = WorkerPanelState(); closed.userClosed = true
        XCTAssertFalse(closed.shouldAutoOpen, "user closed it during this run")
    }
    @MainActor func testStoreOpensPanelAndRespectsClose() {
        let store = Store(load: false)
        store.showRight = false; store.workerPanel = WorkerPanelState()
        store.autoOpenWorkersPanel()
        XCTAssertFalse(store.showRight, "nothing running yet")
        var run = WorkerRun(brief: Brief(worker: .codex, name: "a", objective: "o", output: "", tools: "", boundaries: ""))
        run.state = .running
        store.workerRuns[UUID()] = [run]
        XCTAssertEqual(store.runningWorkerCount, 1)
        store.autoOpenWorkersPanel()
        XCTAssertTrue(store.showRight)
        store.showRight = false
        store.autoOpenWorkersPanel()
        XCTAssertFalse(store.showRight, "not reopened in the same run")
    }
}
