import XCTest
@testable import MonoClone

final class ProjectTests: XCTestCase {
    private func store() -> Store { Store(load: false) }
    private func session(_ store: Store, _ title: String) -> UUID {
        let s = Session(title: title, project: "x", folder: "/tmp", model: .fallback)
        store.sessions.append(s); return s.id
    }

    func testMergeKeepsTheNewestCopyAndNeverDropsAProject() {
        var a = Project(id: "a", name: "Old"); a.updated = 1; a.created = 1
        var b = Project(id: "b", name: "Mine"); b.updated = 5; b.created = 2
        var aNew = a; aNew.name = "New"; aNew.updated = 9
        var bStale = b; bStale.deleted = true; bStale.updated = 3
        var c = Project(id: "c", name: "Other"); c.updated = 1; c.created = 3
        let merged = ProjectSync.merge([a, b], [aNew, bStale, c])
        XCTAssertEqual(merged.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(merged[0].name, "New")
        XCTAssertFalse(merged[1].isDeleted, "the older delete marker loses to the newer edit")
    }

    func testWireFormatRoundTrips() {
        var p = Project(id: "p", name: "MonoClone", instructions: "Use Swift.")
        p.deleted = true
        let back = ProjectSync.parse([ProjectSync.wire(p)])
        XCTAssertEqual(back, [p])
    }

    func testNewProjectComesWithItsOwnLeadChat() {
        let store = store()
        let p = store.addProject(name: "  Work  ", folder: "/tmp/work", instructions: "Run the tests.")
        XCTAssertEqual(p.name, "Work")
        XCTAssertEqual(store.sessions.count, 1)
        let lead = store.sessions[0]
        XCTAssertEqual(lead.projectID, p.id)
        XCTAssertEqual(lead.folder, "/tmp/work")
        XCTAssertEqual(p.leadChat, SyncCodec.id(lead.id))
        XCTAssertEqual(store.leadProject(of: lead)?.id, p.id)
        store.sessions.removeAll()
        store.openProject(p.id)
        XCTAssertEqual(store.sessions.count, 1, "a lost lead chat is made again")
        XCTAssertEqual(store.current?.projectID, p.id)
    }

    func testPlusMakesAProjectChatAtOnceWithoutPopup() {
        let store = store()
        store.folder = "/tmp/quick"
        let a = store.quickProject(), b = store.quickProject()
        XCTAssertEqual(a.name, "Project 1"); XCTAssertEqual(b.name, "Project 2")
        XCTAssertEqual(store.sessions.count, 2)
        XCTAssertEqual(store.current?.projectID, b.id, "the new project chat is open")
        let lead = store.current!
        XCTAssertEqual(lead.folder, "/tmp/quick")
        XCTAssertTrue(store.isLeadChat(lead))
        XCTAssertTrue(store.routesLead(lead))
        let plain = Session(title: "x", project: "x", folder: "/tmp", model: .fallback)
        XCTAssertFalse(store.isLeadChat(plain))
        XCTAssertFalse(store.isLeadChat(nil))
    }

    func testNewProjectFileMakesProjectsOnceThenIsRenamed() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("new-projects.json")
        try #"[{"name":"Demo","folder":"/tmp/demo","notes":"Be brief."}]"#.write(to: file, atomically: true, encoding: .utf8)
        let store = Store(load: false, stateFile: dir.appendingPathComponent("workspace.json"))
        store.applyNewProjectFile()
        XCTAssertEqual(store.liveProjects.map(\.name), ["Demo"])
        XCTAssertEqual(store.liveProjects[0].instructions, "Be brief.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("new-projects.applied.json").path))
        store.applyNewProjectFile()
        XCTAssertEqual(store.liveProjects.count, 1)
    }

    func testOnlyTheLeadChatGetsTheLeadPromptAndNotIncognito() {
        let store = store()
        let p = store.addProject(name: "MonoClone", folder: "/tmp/m", instructions: "Use Swift.")
        var lead = store.sessions[0]
        let note = store.projectNote(for: lead)
        XCTAssertTrue(note.contains("MonoClone") && note.contains("Use Swift.") && note.contains("```delegate"))
        var other = Session(title: "t", project: "x", folder: "/tmp", model: .fallback)
        other.projectID = p.id
        XCTAssertEqual(store.projectNote(for: other), "", "only the lead chat is the lead")
        lead.incognito = true
        XCTAssertEqual(store.projectNote(for: lead), "")
    }

    func testRemovingAProjectKeepsItsChat() {
        let store = store()
        let p = store.addProject(name: "P", folder: "/tmp")
        store.deleteProject(p.id)
        XCTAssertEqual(store.sessions.count, 1)
        XCTAssertNil(store.sessions[0].projectID)
        XCTAssertTrue(store.liveProjects.isEmpty)
        XCTAssertEqual(store.projects.count, 1, "kept as a marker so other devices delete it too")
    }

    func testOldFolderProjectsAreRetiredAndTheirChatsKept() {
        let store = store()
        let id = session(store, "one")
        let old = Project(id: "old", name: "Old folder")
        store.projects = [old]
        store.sessions[0].projectID = "old"
        var keep = Project(id: "keep", name: "New style"); keep.leadChat = "abc"; keep.folder = "/tmp"
        store.projects.append(keep)
        store.retireFolderProjects()
        XCTAssertEqual(store.liveProjects.map(\.id), ["keep"])
        XCTAssertNil(store.sessions[0].projectID)
        XCTAssertEqual(store.sessions.count, 1)
    }

    func testStartingANormalChatNeverReusesAnEmptyLeadChat() {
        let store = store()
        let p = store.addProject(name: "P", folder: "/tmp/p")
        store.newSession()
        XCTAssertNil(store.current?.projectID)
        XCTAssertEqual(store.sessions.count, 2)
        XCTAssertEqual(store.sessions.filter { $0.projectID == p.id }.count, 1)
    }

    func testLeadRepliesAreReadIntoBriefs() {
        let reply = """
        I'll split it.
        ```delegate
        {"worker": "codex", "name": "Review", "objective": "Review the diff", "output": "list of problems", "boundaries": "do not edit"}
        ```
        ```delegate
        {"objective": "Build the page"}
        ```
        ```delegate
        not json
        ```
        ```delegate
        {"worker": "no-such-worker", "objective": ""}
        ```
        """
        let briefs = Orchestrator.parse(reply)
        XCTAssertEqual(briefs.count, 2)
        XCTAssertEqual(briefs[0].worker, .codex)
        XCTAssertEqual(briefs[0].name, "Review")
        XCTAssertTrue(briefs[0].text.contains("Objective: Review the diff") && briefs[0].text.contains("Boundaries"))
        XCTAssertEqual(briefs[1].worker, WorkerKind(id: "existing"), "no worker named means the first Claude account")
        XCTAssertEqual(briefs[1].name, "Worker 2")
        XCTAssertTrue(Orchestrator.parse("no blocks here").isEmpty)
    }

    func testNoMoreThanFourWorkersPerTurn() {
        let block = "```delegate\n{\"objective\": \"x\"}\n```\n"
        XCTAssertEqual(Orchestrator.parse(String(repeating: block, count: 9)).count, Orchestrator.maxPerTurn)
    }

    func testWorkerReportsGoBackToTheLead() {
        var run = WorkerRun(brief: Brief(worker: .codex, name: "Review", objective: "o", output: "", tools: "", boundaries: ""))
        run.state = .done; run.output = "Found one bug."
        let text = Orchestrator.report([run], round: 2)
        XCTAssertTrue(text.contains("round 2 of 3") && text.contains("Review (Codex) · Done") && text.contains("Found one bug."))
        XCTAssertFalse(Orchestrator.workerPrompt(run.brief, project: Project(name: "P")).contains("```delegate"), "workers are not told how to delegate")
    }

    func testProjectIdTravelsWithTheChatToTheServer() {
        var s = Session(title: "t", project: "x", folder: "/tmp", model: .fallback)
        XCTAssertNil(SyncCodec.encode(s, updated: 1)["projectId"])
        s.projectID = "p1"
        let wire = SyncCodec.encode(s, updated: 1)
        XCTAssertEqual(wire["projectId"] as? String, "p1")
        XCTAssertEqual(SyncCodec.decode(wire, existing: nil)?.projectID, "p1")
        XCTAssertNotEqual(SyncCodec.signature(s), { var t = s; t.projectID = nil; return SyncCodec.signature(t) }(), "moving a chat counts as a change to upload")
    }

    func testSearchFindsWordsSaidInsideAChatAndShowsWhereTheyAre() {
        var plain = Session(title: "Wallpaper", project: "x", folder: "/tmp", model: .fallback)
        plain.messages = [Message(role: .user, text: "make it fit my phone"), Message(role: .agent, text: "Done, the pizza city is centered.")]
        var other = Session(title: "Chess", project: "x", folder: "/tmp/games", model: .fallback)
        other.messages = [Message(role: .user, text: "export my games")]
        let all = [plain, other]
        // A title still wins, and shows no snippet.
        XCTAssertEqual(SessionSearch.hits(all, query: "chess").map(\.session.title), ["Chess"])
        XCTAssertNil(SessionSearch.hits(all, query: "chess").first?.snippet)
        // A phrase from a message finds its chat, with the words around it.
        let hit = SessionSearch.hits(all, query: "fit my PHONE").first
        XCTAssertEqual(hit?.session.title, "Wallpaper")
        XCTAssertEqual(hit?.speaker, "You")
        XCTAssertTrue(hit?.snippet?.contains("fit my phone") == true)
        // Words need not be next to each other, and the model's side is searched too.
        XCTAssertEqual(SessionSearch.hits(all, query: "pizza centered").first?.speaker, "Reply")
        XCTAssertTrue(SessionSearch.hits(all, query: "zebra").isEmpty)
        XCTAssertEqual(SessionSearch.hits(all, query: "").count, 2)
    }

    func testFiveHourUseIsTheRiseInTheReading() {
        let reset = Date().addingTimeInterval(3600)
        let before = UsageWindow(percent: 40, resetsAt: reset)
        XCTAssertEqual(Store.fiveHourUsed(before: before, after: UsageWindow(percent: 43.5, resetsAt: reset)), 3.5, accuracy: 0.001)
        // A new window starts from zero, so the new reading is all use.
        XCTAssertEqual(Store.fiveHourUsed(before: before, after: UsageWindow(percent: 2, resetsAt: reset.addingTimeInterval(18000))), 2, accuracy: 0.001)
        XCTAssertEqual(Store.fiveHourUsed(before: nil, after: UsageWindow(percent: 5, resetsAt: reset)), 5, accuracy: 0.001)
    }
}
