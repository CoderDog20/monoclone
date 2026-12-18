import XCTest
@testable import MonoClone

/// Claude Code subagents reach the Agents tab, and Stop comes back once Claude works again after answering.
final class SubagentEventTests: XCTestCase {
    private func line(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private let toolUse: [String: Any] = ["type": "assistant", "message": ["content": [[
        "type": "tool_use", "id": "toolu_1", "name": "Agent",
        "input": ["description": "probe hi", "prompt": "reply hi", "subagent_type": "general-purpose", "run_in_background": true]]]]]

    func testBackgroundSubagentStaysRunningUntilItsNotification() {
        var decoder = EventDecoder(provider: .claude)
        XCTAssertEqual(decoder.decode(line(toolUse)).activity?.status, "running")
        _ = decoder.decode(line(["type": "system", "subtype": "task_started", "task_id": "t1", "tool_use_id": "toolu_1",
                                 "description": "probe hi", "is_backgrounded": true, "task_type": "local_agent"]))
        // The launch result is not the end of a background agent.
        let launched = decoder.decode(line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "toolu_1", "content": "launched"]]]]))
        XCTAssertTrue(launched.activities.isEmpty)
        let done = decoder.decode(line(["type": "system", "subtype": "task_notification", "task_id": "t1", "tool_use_id": "toolu_1",
                                        "status": "completed", "summary": "hi"]))
        XCTAssertEqual(done.activity?.id, "toolu_1")
        XCTAssertEqual(done.activity?.status, "completed")
        XCTAssertEqual(CLISubagents.parts(done.activity!).title, "probe hi")
        XCTAssertEqual(CLISubagents.parts(done.activity!).report, "hi")
    }

    func testTaskUpdatedFindsTheCallByTaskID() {
        var decoder = EventDecoder(provider: .claude)
        _ = decoder.decode(line(toolUse))
        _ = decoder.decode(line(["type": "system", "subtype": "task_started", "task_id": "t1", "tool_use_id": "toolu_1", "is_backgrounded": true]))
        let failed = decoder.decode(line(["type": "system", "subtype": "task_updated", "task_id": "t1", "patch": ["status": "failed"]]))
        XCTAssertEqual(failed.activity?.id, "toolu_1")
        XCTAssertEqual(failed.activity?.status, "failed")
    }

    func testForegroundSubagentEndsWithItsToolResult() {
        var decoder = EventDecoder(provider: .claude)
        var foreground = toolUse
        foreground["message"] = ["content": [["type": "tool_use", "id": "toolu_2", "name": "Agent", "input": ["description": "inline"]]]]
        _ = decoder.decode(line(foreground))
        let result = decoder.decode(line(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "toolu_2", "content": "ok"]]]]))
        XCTAssertEqual(result.activities.first?.status, "completed")
    }

    /// After answering with background tasks still running, Claude working again (thinking, no text yet)
    /// clears the "still running" count so the composer shows Stop.
    func testWorkingAgainAfterAnswerClearsBackgroundCount() {
        var decoder = EventDecoder(provider: .claude)
        _ = decoder.decode(line(["type": "system", "subtype": "background_tasks_changed", "tasks": [["task_id": "t1"]]]))
        XCTAssertEqual(decoder.decode(line(["type": "result", "result": "asked"])).background, 1)
        let thinking = decoder.decode(line(["type": "stream_event", "event": ["type": "content_block_delta", "delta": ["type": "thinking_delta", "thinking": "hmm"]]]))
        XCTAssertEqual(thinking.background, 0)
        XCTAssertEqual(thinking.thinking, "hmm")
        // While it answers, task changes do not count as "still running after the answer".
        XCTAssertEqual(decoder.decode(line(["type": "system", "subtype": "background_tasks_changed", "tasks": [["task_id": "t1"]]])).background, 0)
        XCTAssertEqual(decoder.decode(line(["type": "result", "result": "done"])).background, 1)
    }

    func testStatusRequestingAlsoCountsAsWorkingAgain() {
        var decoder = EventDecoder(provider: .claude)
        _ = decoder.decode(line(["type": "system", "subtype": "background_tasks_changed", "tasks": [["task_id": "t1"]]]))
        _ = decoder.decode(line(["type": "result", "result": "asked"]))
        XCTAssertEqual(decoder.decode(line(["type": "system", "subtype": "status", "status": "requesting"])).background, 0)
    }

    func testComposerShowsStopWhileWorkingWithEmptyBox() {
        XCTAssertEqual(Composer.sendMode(working: true, canSend: false, waitingOnCommands: false), .stop)
    }
}
