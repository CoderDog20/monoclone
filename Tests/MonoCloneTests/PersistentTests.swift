import XCTest
@testable import MonoClone

final class PersistentTests: XCTestCase {
    private func d(enabled: Bool = true, status: Int32 = 0, incognito: Bool = false, side: Bool = false,
                   queued: Int = 0, ask: Bool = false, turns: Int = 0) -> Persistent.Decision {
        Persistent.shouldContinue(enabled: enabled, status: status, incognito: incognito, side: side, queuedCount: queued, askPending: ask, autoTurns: turns)
    }
    func testContinuesOnSuccess() { XCTAssertEqual(d(), .proceed) }
    func testOffDoesNothing() { XCTAssertEqual(d(enabled: false), .wait) }
    func testStopTurnsOff() { XCTAssertEqual(d(status: 130), .turnOff) }
    func testFailureWaits() { XCTAssertEqual(d(status: 1), .wait) }
    func testIncognitoAndSideTurnOff() { XCTAssertEqual(d(incognito: true), .turnOff); XCTAssertEqual(d(side: true), .turnOff) }
    func testQueuedAndAskPause() { XCTAssertEqual(d(queued: 1), .wait); XCTAssertEqual(d(ask: true), .wait) }
    func testCap() { XCTAssertEqual(d(turns: 49), .proceed); XCTAssertEqual(d(turns: 50), .capReached) }
    func testIdleReplyStopsKeepGoing() {
        XCTAssertTrue(Persistent.isIdleReply("Nothing remains. I'm idle and waiting."))
        XCTAssertTrue(Persistent.isIdleReply("Idle and waiting."))
        XCTAssertFalse(Persistent.isIdleReply("Fixed the menu, now running tests."))
    }
    func testFinishWord() {
        XCTAssertTrue(Persistent.isFinish(" Finish\n")); XCTAssertTrue(Persistent.isFinish("/FINISH"))
        XCTAssertFalse(Persistent.isFinish("finish it"))
        for w in ["done", "Done.", "I'm done", "im done thanks", "all done!", "that's all", "stop", "finished"] { XCTAssertTrue(Persistent.isFinish(w), w) }
        for w in ["done with the menu, now fix the toggle", "not done yet", "keep going"] { XCTAssertFalse(Persistent.isFinish(w), w) }
        XCTAssertTrue(Persistent.isIdleReply("Checked everything.\nI'm done"))
        XCTAssertFalse(Persistent.isIdleReply("I'm done with step 1, moving on to step 2."))
    }
    @MainActor func testLeadPersistenceFollowsProjectAndWaitsForWorkers() throws {
        let store = Store(load: false)
        let project = store.quickProject()
        let id = try XCTUnwrap(store.selected)
        defer { store.finishPersistent(id) }
        XCTAssertTrue(store.persistentOn)
        store.togglePersistent()
        XCTAssertFalse(store.persistentOn)
        XCTAssertEqual(store.current?.persistent, false)
        store.togglePersistent()
        XCTAssertTrue(store.persistentOn)
        store.workerTasks[id] = Task {}
        store.persistentContinue(id, status: 0)
        XCTAssertNil(Persistent.pending[id])
        store.workerTasks[id] = nil
        store.persistentContinue(id, status: 0)
        let pending = try XCTUnwrap(Persistent.pending[id])
        store.finishPersistent(id)
        XCTAssertTrue(pending.isCancelled)
        XCTAssertFalse(store.persistentOn)
        store.deleteProject(project.id)
        XCTAssertFalse(store.persistentOn)
        store.togglePersistent()
        XCTAssertTrue(store.persistentOn)
        store.togglePersistent()
        XCTAssertFalse(store.persistentOn)
    }

    func testSessionFlagIsBackwardCompatible() throws {
        var s = Session(project: "p", folder: "/tmp", model: ModelOption(id: "m", name: "m", provider: .ollama))
        s.persistent = true
        let back = try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.persistent, true)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Session(project: "p", folder: "/tmp", model: s.model))) as! [String: Any]
        json["persistent"] = nil
        XCTAssertNil(try JSONDecoder().decode(Session.self, from: JSONSerialization.data(withJSONObject: json)).persistent)
    }
}
