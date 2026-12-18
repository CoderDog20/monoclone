import XCTest
@testable import MonoClone

/// Tool calls must show where they happened in a reply, not all above it.
final class ReplyOrderTests: XCTestCase {
    private func call(_ id: String, at: Int?) -> AgentActivity {
        AgentActivity(id: id, title: "Bash", detail: "ls", status: "completed", at: at)
    }

    func testCallsSitBetweenTheWordsAroundThem() {
        let text = "Call 1.\n\nCall 2.\n\nDone."
        let parts = ReplyPart.split(text, [call("a", at: 7), call("b", at: 16)])
        XCTAssertEqual(parts, [.words("Call 1."), .tools([call("a", at: 7)]), .words("Call 2."), .tools([call("b", at: 16)]), .words("Done.")])
    }

    func testCallsWithNothingBetweenThemStayTogether() {
        let parts = ReplyPart.split("Hi", [call("a", at: 0), call("b", at: 0)])
        XCTAssertEqual(parts, [.tools([call("a", at: 0), call("b", at: 0)]), .words("Hi")])
    }

    func testOldChatsWithoutPositionsKeepCallsOnTop() {
        XCTAssertEqual(ReplyPart.split("Answer", [call("a", at: nil)]), [.tools([call("a", at: nil)]), .words("Answer")])
    }

    func testAPositionPastTheEndOrMidLineIsMadeSafe() {
        XCTAssertEqual(ReplyPart.split("One line\nTwo", [call("a", at: 3)]), [.words("One line"), .tools([call("a", at: 3)]), .words("Two")])
        XCTAssertEqual(ReplyPart.split("Hi", [call("a", at: 99)]), [.words("Hi"), .tools([call("a", at: 99)])])
    }

    func testPositionSurvivesSync() throws {
        var reply = Message(role: .agent, text: "Hello")
        reply.activities = [call("a", at: 5)]
        var session = Session(folder: NSHomeDirectory(), model: ModelOption.fallback)
        session.messages = [reply]
        let back = SyncCodec.decode(SyncCodec.encode(session, updated: 1), existing: nil)
        XCTAssertEqual(back?.messages.first?.activities?.first?.at, 5)
    }

    func testACallThatFinishesAfterAQueuedMessageStaysWhereItBegan() {
        var session = Session(folder: NSHomeDirectory(), model: ModelOption.fallback)
        session.messages = [Message(role: .agent, text: "Before.", done: false)]
        session.record(AgentActivity(id: "a", title: "Bash", detail: "ls", status: "running"))
        session.messages += [Message(role: .user, text: "hi"), Message(role: .agent, text: "", done: false)]
        session.record(AgentActivity(id: "a", title: "Bash", detail: "ls", status: "completed"))
        XCTAssertEqual(session.messages[0].activities, [call("a", at: 7)])
        XCTAssertNil(session.messages[2].activities)
    }
}
