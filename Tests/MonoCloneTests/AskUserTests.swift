import XCTest
@testable import MonoClone

final class AskUserTests: XCTestCase {
    func testQuestionBlockIsParsedAndRemoved() throws {
        let text = "I can do either.\n\n<ask>{\"question\":\"Which color?\",\"options\":[\"Red\",\"Blue\"]}</ask>"
        let found = AskUser.extract(text)
        XCTAssertEqual(found.clean, "I can do either.")
        XCTAssertEqual(found.ask, AskQuestion(question: "Which color?", options: ["Red", "Blue"]))
    }

    func testNoBlockLeavesTheTextAlone() {
        let found = AskUser.extract("Plain answer with <b>html</b> and a < sign.")
        XCTAssertNil(found.ask)
        XCTAssertEqual(found.clean, "Plain answer with <b>html</b> and a < sign.")
    }

    func testLastBlockWinsAndOptionsAreCleaned() {
        let text = "<ask>{\"question\":\"old?\",\"options\":[\"a\"]}</ask> middle <ask>```json\n{\"question\":\"Deploy now?\",\"options\":[\" Yes \",\"\",{\"label\":\"No\"},\"Later\"]}\n```</ask>"
        let found = AskUser.extract(text)
        XCTAssertEqual(found.ask?.question, "Deploy now?")
        XCTAssertEqual(found.ask?.options, ["Yes", "No", "Later"])
        XCTAssertEqual(found.clean, "middle")
    }

    func testPlainTextBlockBecomesAFreeAnswerQuestion() {
        let found = AskUser.extract("<ask>What should the file be called?</ask>")
        XCTAssertEqual(found.ask, AskQuestion(question: "What should the file be called?", options: []))
    }

    func testStreamingHidesAHalfWrittenBlockAndTag() {
        XCTAssertEqual(AskUser.strip("Thinking it over <ask>{\"question\":\"Wh"), "Thinking it over")
        XCTAssertEqual(AskUser.strip("Thinking it over <as"), "Thinking it over")
        XCTAssertEqual(AskUser.strip("a < b is true"), "a < b is true")
    }

    func testStrippingKeepsToolCallPlacesValid() {
        // The block is last, so the words before it keep their offsets.
        let words = "Before the call.\n\nAfter the call."
        let withAsk = words + "\n\n<ask>{\"question\":\"ok?\",\"options\":[\"Yes\"]}</ask>"
        let call = AgentActivity(id: "1", title: "Bash", detail: "ls", status: "completed", at: "Before the call.\n\n".unicodeScalars.count)
        XCTAssertEqual(ReplyPart.split(AskUser.strip(withAsk), [call]), ReplyPart.split(words, [call]))
    }

    func testEveryProviderGetsTheInstruction() {
        XCTAssertTrue(AskUser.instruction.contains("<ask>"))
        XCTAssertTrue(AskUser.instruction.lowercased().contains("sub-agent"))
    }

    @MainActor func testFinishedReplyBecomesAPopupAndTheAnswerGoesBackToThatChat() {
        let store = Store(load: false)
        var session = Session(title: "t", project: "p", folder: NSTemporaryDirectory(), model: ModelOption.fallback)
        session.messages = [Message(role: .user, text: "go"), Message(role: .agent, text: "Choose.\n<ask>{\"question\":\"Which?\",\"options\":[\"A\",\"B\"]}</ask>")]
        store.sessions = [session]
        store.captureAsk(session.id)
        XCTAssertEqual(store.sessions[0].messages[1].text, "Choose.")
        XCTAssertEqual(store.sessions[0].messages[1].ask?.options, ["A", "B"])
        // The question is kept with the reply, so the box offers it on this Mac and on every other device.
        let offered = store.askFor(session.id)
        XCTAssertEqual(offered?.question, "Which?")
        XCTAssertEqual(offered?.id, store.sessions[0].messages[1].id)
        store.answerAsk(offered!.id, nil)   // skipping sends nothing and closes it everywhere
        XCTAssertNil(store.askFor(session.id))
        XCTAssertEqual(store.sessions[0].messages[1].ask?.closed, true)
        XCTAssertEqual(store.sessions[0].messages.count, 2)
    }

    func testQuestionsTravelWithTheChat() {
        var session = Session(title: "t", project: "p", folder: NSTemporaryDirectory(), model: ModelOption.fallback)
        var reply = Message(role: .agent, text: "Choose.")
        reply.ask = AskQuestion(question: "Which?", options: ["A", "B"])
        session.messages = [Message(role: .user, text: "go"), reply]
        let wire = SyncCodec.encode(session, updated: 1)
        let back = SyncCodec.decode(wire, existing: nil)
        XCTAssertEqual(back?.messages.last?.ask, AskQuestion(question: "Which?", options: ["A", "B"]))
        // A question skipped on the phone stays skipped here.
        var phone = wire; var msgs = phone["messages"] as! [[String: Any]]
        msgs[1]["ask"] = ["question": "Which?", "options": ["A", "B"], "closed": true]; phone["messages"] = msgs
        XCTAssertNil(Store.openAsk(SyncCodec.decode(phone, existing: nil)!))
        XCTAssertNotNil(Store.openAsk(back!))
    }
}
