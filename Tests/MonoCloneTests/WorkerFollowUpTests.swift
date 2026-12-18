import XCTest
@testable import MonoClone

@MainActor final class WorkerFollowUpTests: XCTestCase {
    override func tearDown() { Orchestrator.testCall = nil; super.tearDown() }

    private func setup() -> (Store, UUID, UUID) {
        let store = Store(load: false)
        let p = store.addProject(name: "P", folder: "/tmp")
        let lead = store.sessions.first { SyncCodec.id($0.id) == p.leadChat }!.id
        var run = WorkerRun(brief: Brief(worker: WorkerKind(id: "existing"), name: "A", objective: "o", output: "", tools: "", boundaries: ""))
        run.state = .done; run.output = "Built it."
        store.workerRuns[lead] = [run]
        return (store, lead, run.id)
    }

    func testPromptResumesOrCarriesTheEarlierReport() {
        var run = WorkerRun(brief: Brief(worker: .codex, name: "A", objective: "o", output: "", tools: "", boundaries: ""))
        run.output = "Earlier report."
        XCTAssertEqual(Orchestrator.followUpPrompt(run, question: "why?", resumed: true, project: Project(name: "P")), "why?")
        let cold = Orchestrator.followUpPrompt(run, question: "why?", resumed: false, project: Project(name: "P"))
        XCTAssertTrue(cold.contains("Earlier report.") && cold.contains("why?") && cold.contains("Objective: o"))
    }

    func testFollowUpOnFinishedWorkerResumesSessionAndShowsReply() async {
        let (store, lead, id) = setup()
        store.workerRuns[lead]![0].sessionID = "sess-1"
        var seen: (String, String?)?
        Orchestrator.testCall = { prompt, resume in seen = (prompt, resume); return (0, "Because of X.", "sess-1") }
        await store.followUp(lead, run: id, text: "  why?  ")?.value
        XCTAssertEqual(seen?.0, "why?"); XCTAssertEqual(seen?.1, "sess-1")
        let run = store.workerRuns[lead]![0]
        XCTAssertEqual(run.state, .done)
        XCTAssertTrue(run.output.contains("Built it.") && run.output.contains("**You:** why?") && run.output.hasSuffix("Because of X."))
    }

    func testFollowUpWithoutSessionRunsANewBriefWithTheReport() async {
        let (store, lead, id) = setup()
        var seen: (String, String?)?
        Orchestrator.testCall = { prompt, resume in seen = (prompt, resume); return (0, "ok", nil) }
        await store.followUp(lead, run: id, text: "again")?.value
        XCTAssertNil(seen?.1)
        XCTAssertTrue(seen?.0.contains("Built it.") == true && seen?.0.contains("again") == true)
    }

    func testMessageToRunningWorkerWaitsThenIsSent() async {
        let (store, lead, id) = setup()
        store.workerRuns[lead]![0].state = .running
        XCTAssertNil(store.followUp(lead, run: id, text: "later"))
        XCTAssertEqual(store.workerRuns[lead]![0].queued, ["later"])
        var prompts: [String] = []
        Orchestrator.testCall = { prompt, _ in prompts.append(prompt); return (0, "reply\(prompts.count)", "s") }
        let project = store.projects[0]
        // The worker finishes its own turn; the queued message follows.
        await store.testRunWorker(id, lead: lead, project: project)
        XCTAssertEqual(prompts.count, 2)
        XCTAssertTrue(prompts[1].contains("later") || prompts[1] == "later")
        XCTAssertTrue(store.workerRuns[lead]![0].queued.isEmpty)
        XCTAssertTrue(store.workerRuns[lead]![0].output.contains("**You:** later"))
    }

    func testEmptyMessageIsIgnored() {
        let (store, lead, id) = setup()
        XCTAssertNil(store.followUp(lead, run: id, text: "   "))
        XCTAssertEqual(store.workerRuns[lead]![0].state, .done)
    }
}

final class ChatAppearanceTests: XCTestCase {
    func testChoices() {
        XCTAssertLessThan(ChatAppearance.textSize("S"), ChatAppearance.textSize("M"))
        XCTAssertGreaterThan(ChatAppearance.textSize("L"), ChatAppearance.textSize("M"))
        XCTAssertEqual(ChatAppearance.textSize("bogus"), 14)
        XCTAssertLessThan(ChatAppearance.maxWidth("narrow"), ChatAppearance.maxWidth("wide"))
    }
}
