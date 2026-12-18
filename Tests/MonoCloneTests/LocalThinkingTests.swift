import XCTest
@testable import MonoClone

final class LocalThinkingTests: XCTestCase {
    func testHowEachModelIsSwitched() {
        XCTAssertEqual(LocalThinking.style("qwen3:4b"), .fixed)
        XCTAssertEqual(LocalThinking.style("berry-qwen3-8b-abliterated:latest"), .words)
        for id in ["gemma4:e4b-it-qat", "pocket-qwen3.5-4b-abl:latest", "twil:8b", "qwen3-coder:30b", "pc::qwen3.6:35b-a3b"] { XCTAssertEqual(LocalThinking.style(id), .parameter, id) }
        var body: [String: Any] = ["messages": [["role": "system", "content": "s"], ["role": "user", "content": "hi"]]]
        LocalThinking.off(&body, model: "berry-qwen3-8b-abliterated:latest")
        XCTAssertNil(body["think"]); XCTAssertEqual((body["messages"] as? [[String: String]])?.last?["content"], "hi /no_think")
        LocalThinking.off(&body, model: "twil:8b"); XCTAssertEqual(body["think"] as? Bool, false)
    }
    func testThinkTagsNeverReachTheAnswer() {
        func run(_ pieces: [String]) -> (String, String) {
            var s = ThinkSplitter(), a = "", t = ""
            for p in pieces { let r = s.feed(p); a += r.answer; t += r.thinking }
            return (a, t)
        }
        XCTAssertEqual(run(["<th", "ink>", "\n\n", "</thi", "nk>\n\n", "51."]).0, "51.")
        XCTAssertEqual(run(["<think>\n\n</think>\n\n1. one"]).1, "", "an empty thought is not shown")
        XCTAssertEqual(run(["<think>", "let me ", "see</", "think>", "yes"]).0, "yes")
        XCTAssertEqual(run(["<think>", "let me ", "see</", "think>", "yes"]).1, "let me see")
        XCTAssertEqual(run(["Use the <think> tag."]).0, "Use the <think> tag.")
        XCTAssertEqual(run(["<b>", "x"]).0, "<b>x")
    }
    @MainActor func testIncognitoSwitchesModelAndBack() {
        let store = Store(load: false)
        let mine = ModelOption(id: "berry-qwen3-8b-abliterated:latest", name: "berry-qwen3-8b-abliterated", provider: .ollama)
        store.models.append(mine)
        store.newSession()
        let before = store.model
        store.toggleIncognito()
        XCTAssertEqual(store.model, mine); XCTAssertEqual(store.current?.model, mine)
        store.toggleIncognito()
        XCTAssertEqual(store.model, before); XCTAssertEqual(store.current?.model, before)
        store.toggleIncognito(); store.newSession()
        XCTAssertEqual(store.model, before, "a new normal chat also goes back")
    }
    /// Real replies from the Mac's Ollama with thinking off: MC_QUIET_TEST=1
    @MainActor func testRealRepliesWithThinkingOff() async throws {
        guard ProcessInfo.processInfo.environment["MC_QUIET_TEST"] != nil else { throw XCTSkip("set MC_QUIET_TEST=1") }
        UserDefaults.standard.set(false, forKey: LocalThinking.key)
        for id in ["berry-qwen3-8b-abliterated:latest", "gemma4:e4b-it-qat"] {
            var reply = "", thought = ""
            let start = Date()
            try await ModelAgent.run(model: ModelOption(id: id, name: id, provider: .ollama), history: [Message(role: .user, text: "What is 17 times 3? One sentence.")], cwd: NSTemporaryDirectory(),
                                     permission: .readOnly, ollamaURL: "http://127.0.0.1:11434", onChunk: { reply += $0 }, approve: { _, _ in false }, onThinking: { thought += $0 })
            print(id, String(format: "%.1fs", Date().timeIntervalSince(start)), "thinking", thought.count, "|", reply.trimmingCharacters(in: .whitespacesAndNewlines))
            XCTAssertFalse(reply.contains("<think>"), reply); XCTAssertFalse(reply.contains("</think>"), reply)
            XCTAssertTrue(reply.contains("51"), reply)
        }
    }
}
