import XCTest
import AppKit
@testable import MonoClone

final class SplitViewTests: XCTestCase {
    func testGridResizesUpToSix() {
        XCTAssertEqual((0...7).map { SplitLayout.rows($0) }, [[], [1], [2], [3], [2, 2], [3, 2], [3, 3], [3, 3]])
        XCTAssertEqual(SplitLayout.chunks(Array(1...5)), [[1, 2, 3], [4, 5]])
        XCTAssertEqual(SplitLayout.chunks(Array(1...9)).flatMap { $0 }.count, 6, "never more than six")
    }

    @MainActor private func store(_ count: Int) -> Store {
        let store = Store(load: false)
        store.sessions = (0..<count).map { Session(title: "chat \($0)", project: "p", folder: NSTemporaryDirectory(), model: ModelOption.fallback) }
        store.selected = store.sessions[0].id
        return store
    }

    @MainActor func testDraggingChatsInBuildsTheSplitAndFocusesTheNewest() {
        let s = store(3), ids = s.sessions.map(\.id)
        s.openInSplit(ids[1])
        XCTAssertEqual(s.livePanes, [ids[0], ids[1]])
        XCTAssertEqual(s.selected, ids[1])
        s.openInSplit(ids[2]); s.openInSplit(ids[2])
        XCTAssertEqual(s.livePanes, ids, "the same chat is not added twice")
    }

    @MainActor func testSixthPaneIsTheLastAndAFullSplitSwapsTheFocusedPane() {
        let s = store(8), ids = s.sessions.map(\.id)
        for id in ids[1...5] { s.openInSplit(id) }
        XCTAssertEqual(s.livePanes.count, 6)
        s.select(ids[2])
        s.openInSplit(ids[6])
        XCTAssertEqual(s.livePanes.count, 6)
        XCTAssertFalse(s.livePanes.contains(ids[2]))
        XCTAssertTrue(s.livePanes.contains(ids[6]))
        XCTAssertEqual(s.selected, ids[6])
    }

    @MainActor func testClosingDownToOneLeavesSplitView() {
        let s = store(3), ids = s.sessions.map(\.id)
        s.openInSplit(ids[1]); s.openInSplit(ids[2])
        s.closePane(ids[2])
        XCTAssertEqual(s.livePanes, [ids[0], ids[1]])
        s.closePane(ids[1])
        XCTAssertTrue(s.panes.isEmpty)
        XCTAssertEqual(s.selected, ids[0])
    }

    @MainActor func testPickingAChatInTheSidebarFillsTheFocusedPane() {
        let s = store(4), ids = s.sessions.map(\.id)
        s.openInSplit(ids[1])               // panes: 0, 1 (focus on 1)
        s.select(ids[3])
        XCTAssertEqual(s.livePanes, [ids[0], ids[3]])
        s.select(ids[0])                    // already shown: only moves focus
        XCTAssertEqual(s.livePanes, [ids[0], ids[3]])
        XCTAssertEqual(s.selected, ids[0])
    }

    @MainActor func testSplitNewAddsAFreshChatWithoutLosingTheOthers() {
        let s = store(2), ids = s.sessions.map(\.id)
        func write(_ id: UUID) { s.sessions[s.sessions.firstIndex { $0.id == id }!].messages = [Message(role: .user, text: "hi")] }
        write(ids[0])
        s.openInSplit(ids[1])
        s.splitNew()
        XCTAssertEqual(s.livePanes.count, 2, "the empty chat already in the split was reused, so nothing new to add")
        write(ids[1])
        s.splitNew()
        XCTAssertEqual(s.livePanes.count, 3)
        XCTAssertTrue(s.livePanes.starts(with: ids))
    }

    @MainActor func testClosingAChatRemovesItsPane() {
        let s = store(3), ids = s.sessions.map(\.id)
        s.openInSplit(ids[1]); s.openInSplit(ids[2])
        s.close(ids[2])
        XCTAssertFalse(s.livePanes.contains(ids[2]))
    }

    @MainActor func testADropCountsOnlyAfterADragFromTheSidebar() {
        let s = store(2)
        XCTAssertNil(s.takeDraggedSession())
        s.beginDrag(s.sessions[1].id)
        XCTAssertEqual(s.takeDraggedSession(), s.sessions[1].id)
        XCTAssertNil(s.takeDraggedSession(), "used once")
    }
}

final class ChatDragAndAskDockTests: XCTestCase {
    func testDropCountsOnlyPastTheSidebar() {
        XCTAssertFalse(ChatDrag.overChat(x: 120, sidebarWidth: 300, sidebarShown: true))
        XCTAssertFalse(ChatDrag.overChat(x: 305, sidebarWidth: 300, sidebarShown: true))
        XCTAssertTrue(ChatDrag.overChat(x: 500, sidebarWidth: 300, sidebarShown: true))
        XCTAssertTrue(ChatDrag.overChat(x: 40, sidebarWidth: 300, sidebarShown: false))
    }

    func testAskDockShowsOwnChatFirstThenHiddenChatsThenNoChat() {
        let a = UUID(), b = UUID(), hidden = UUID()
        func ask(_ id: UUID?) -> AskRequest { AskRequest(sessionID: id, title: "t", question: "q", options: [], onAnswer: { _ in }) }
        let asks = [ask(hidden), ask(b), ask(nil)]
        XCTAssertEqual(AskDockPick.pick(asks, for: b, visible: [a, b])?.id, asks[1].id)
        XCTAssertEqual(AskDockPick.pick(asks, for: a, visible: [a, b])?.id, asks[0].id)   // a hidden chat's question is not lost
        XCTAssertEqual(AskDockPick.pick([ask(b)], for: a, visible: [a, b])?.id, nil)     // another visible chat's question stays in its own box
        XCTAssertEqual(AskDockPick.pick([asks[2]], for: a, visible: [a])?.id, asks[2].id)
    }
}

final class SideQuestionAndProjectListTests: XCTestCase {
    func testBtwPromptKeepsQuestionAndOnlyRecentChat() {
        let history = (1...14).map { (who: "User", text: "message \($0)") }
        let prompt = Store.btwPrompt(question: "what is a mutex?", history: history)
        XCTAssertTrue(prompt.contains("Side question: what is a mutex?"))
        XCTAssertTrue(prompt.contains("message 14"))
        XCTAssertFalse(prompt.contains("message 4\n"), "only the last ten messages go along")
        XCTAssertTrue(prompt.contains("Do not use tools"))
    }

    func testProjectChatsAndSideChatsStayOutOfTheMainList() {
        var chat = Session(project: "p", folder: "/tmp", model: ModelOption.fallback)
        chat.messages = [Message(role: .user, text: "hi")]
        XCTAssertTrue(Sidebar.include(chat, "All sessions", folder: "/tmp"))
        var inProject = chat; inProject.projectID = "abc"
        XCTAssertFalse(Sidebar.include(inProject, "All sessions", folder: "/tmp"))
        var side = chat; side.side = true
        XCTAssertFalse(Sidebar.include(side, "All sessions", folder: "/tmp"))
    }
}
