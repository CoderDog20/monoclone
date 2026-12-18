import XCTest
@testable import MonoClone

/// Cloud (OpenRouter) requests: cache marks and the history limit that keep the cost per message down.
final class CloudCostTests: XCTestCase {
    func testMarksOnlyModelsThatNeedThem() {
        XCTAssertTrue(CloudCost.shouldMark("qwen/qwen4-max"))
        XCTAssertTrue(CloudCost.shouldMark("anthropic/claude-sonnet-5-5"))
        XCTAssertFalse(CloudCost.shouldMark("openai/gpt-5.6"))
        XCTAssertFalse(CloudCost.shouldMark("deepseek/deepseek-v4"))
    }

    func testMarksSystemAndNewestMessageOnly() {
        let messages: [[String: Any]] = [
            ["role": "system", "content": "rules"],
            ["role": "user", "content": "find X"],
            ["role": "assistant", "content": "", "tool_calls": [["id": "1"]]],
            ["role": "tool", "content": "results", "tool_call_id": "1"]
        ]
        let out = CloudCost.marked(messages)
        func isMarked(_ i: Int) -> Bool { ((out[i]["content"] as? [[String: Any]])?.first?["cache_control"]) != nil }
        XCTAssertTrue(isMarked(0))
        XCTAssertFalse(isMarked(1))
        XCTAssertEqual(out[2]["content"] as? String, "")   // assistant tool call left alone
        XCTAssertTrue(isMarked(3))
        XCTAssertEqual((out[3]["content"] as? [[String: Any]])?.first?["text"] as? String, "results")
        XCTAssertEqual(out[3]["tool_call_id"] as? String, "1")
    }

    func testHistoryKeepsNewestWithinBudgetAndStartsWithUser() {
        let long = String(repeating: "a", count: 50)
        let history = [Message(role: .user, text: long), Message(role: .agent, text: long),
                       Message(role: .user, text: long), Message(role: .agent, text: long), Message(role: .user, text: "now")]
        let kept = CloudCost.recent(history, budget: 120)
        XCTAssertEqual(kept.first?.role, .user)
        XCTAssertEqual(kept.last?.text, "now")
        XCTAssertEqual(kept.count, 3)   // "now" plus the two before it fit the budget
    }

    func testHistoryAlwaysKeepsNewestEvenIfHuge() {
        let kept = CloudCost.recent([Message(role: .user, text: String(repeating: "b", count: 500))], budget: 10)
        XCTAssertEqual(kept.count, 1)
    }

    func testShortChatsAreSentWhole() {
        let history = [Message(role: .user, text: "hi"), Message(role: .agent, text: "hello"), Message(role: .user, text: "again")]
        XCTAssertEqual(CloudCost.recent(history).count, 3)
    }
}
