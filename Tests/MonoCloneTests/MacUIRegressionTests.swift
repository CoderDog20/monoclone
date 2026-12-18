import XCTest
@testable import MonoClone

final class MacUIRegressionTests: XCTestCase {
    @MainActor func testFinishCommandCancelsPendingTurnOnlyInSelectedChat() throws {
        let store = Store(load: false)
        var session = Session(project: "test", folder: "/tmp", model: .fallback)
        session.persistent = true
        var other = session
        other.id = UUID()
        store.sessions = [session, other]
        store.selected = session.id
        store.persistentContinue(session.id, status: 0)
        let pending = try XCTUnwrap(Persistent.pending[session.id])
        let command = try XCTUnwrap(SlashCommands.matches("/finish", all: SlashCommands.app).first)
        XCTAssertTrue(Composer.handleFinish(command.name, store: store))
        XCTAssertTrue(pending.isCancelled)
        XCTAssertNil(Persistent.pending[session.id])
        XCTAssertFalse(store.persistentOn)
        XCTAssertTrue(store.persistentOn(other.id))
        XCTAssertTrue(store.current?.messages.isEmpty == true)
    }

    func testGreetingRequiresBlankOrdinaryChat() {
        XCTAssertTrue(HomeGreeting.visible(messages: 0, incognito: false, draft: ""))
        XCTAssertFalse(HomeGreeting.visible(messages: 0, incognito: false, draft: "hello"))
        XCTAssertFalse(HomeGreeting.visible(messages: 0, incognito: true, draft: ""))
        XCTAssertFalse(HomeGreeting.visible(messages: 1, incognito: false, draft: ""))
        XCTAssertFalse(HomeGreeting.visible(messages: 1, incognito: false, draft: "next"))
    }

    func testPanelBudgetPreservesChat() {
        for width in [240, 640, 760, 980, 1200, 1700] {
            for height in [200, 340, 500, 800] {
                for side in [true, false] {
                    let budget = ChatBudget(size: CGSize(width: width, height: height), sidebar: 560,
                                            right: true, terminal: true, side: side)
                    XCTAssertGreaterThanOrEqual(budget.chatWidth, min(360, CGFloat(width)))
                    XCTAssertGreaterThanOrEqual(CGFloat(height) - budget.bottomHeight, min(240, CGFloat(height)))
                }
            }
        }
    }

    func testCacheTracksEqualLengthEditsAndToolUpdates() {
        let cache = ReplyCache()
        var message = Message(role: .agent, text: "one")
        XCTAssertEqual(cache.parse(message).parts, [.words("one")])
        message.text = "two"
        XCTAssertEqual(cache.parse(message).visible, "two")
        message.activities = [AgentActivity(id: "a", title: "Task", detail: "", status: "running")]
        let running = cache.parse(message).parts
        message.activities?[0].status = "completed"
        XCTAssertNotEqual(cache.parse(message).parts, running)
        XCTAssertEqual(cache.parse(message).parts, ReplyPart.split("two", message.activities ?? []))
    }

    func testSearchFindsOlderMessagesAndExcludesSideChats() {
        var session = Session(project: "test", folder: "/tmp", model: .fallback)
        session.messages = [Message(role: .agent, text: "walnut")] + (0..<50).map { Message(role: .user, text: String($0)) }
        var side = session
        side.side = true
        let hits = SessionSearch.hits([side, session], query: "walnut")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.messageID, session.messages.first?.id)
    }
}
