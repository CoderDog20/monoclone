import XCTest
@testable import MonoClone

final class SteerTests: XCTestCase {
    func testInputLineAndReplayAreUnderstood() throws {
        let line = String(decoding: Runner.inputLine("hi \"there\"\nnext"), as: UTF8.self)
        XCTAssertEqual(line.filter { $0 == "\n" }.count, 1, "one message per line")
        var decoder = EventDecoder(provider: .claude)
        let echo = #"{"type":"user","isReplay":true,"message":{"role":"user","content":[{"type":"text","text":"also this"}]}}"#
        XCTAssertEqual(decoder.decode(echo).delivered, "also this")
        XCTAssertTrue(decoder.decode(#"{"type":"result","result":"ok"}"#).finished)
    }

    /// Opt in with MONOCLONE_LIVE=1: uses the signed-in Claude CLI (Haiku).
    func testLiveQueuedMessageJoinsTheRunningReply() throws {
        guard ProcessInfo.processInfo.environment["MONOCLONE_LIVE"] != nil else { throw XCTSkip("live CLI test") }
        let runner = Runner(), done = expectation(description: "done")
        var events: [String] = [], reply = ""
        runner.run(model: ModelOption(id: "haiku", name: "Haiku", provider: .claude), account: nil,
                   prompt: "Run this Bash command: sleep 7 . After it returns run: sleep 1 . Then reply with the single word finished.",
                   history: [], cwd: NSTemporaryDirectory(), permission: .auto, effort: .low, resume: nil, ollamaURL: "", incognito: true,
                   onChunk: { reply += $0 }, onSession: { _ in }, approve: { _, _ in false },
                   onActivity: { a in
                       if a.status == "running", !events.contains("tool") { events.append("tool"); DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { XCTAssertTrue(runner.steer("Also add the word BANANA to your final reply.")) } }
                       if a.status == "completed" { events.append("toolDone") }
                   },
                   onDelivered: { _ in events.append("delivered") },
                   onDone: { status in XCTAssertEqual(status, 0); done.fulfill() })
        wait(for: [done], timeout: 120)
        print("LIVE", events, reply)
        XCTAssertTrue(reply.contains("BANANA"), reply)
        let delivered = try XCTUnwrap(events.firstIndex(of: "delivered")), firstDone = try XCTUnwrap(events.firstIndex(of: "toolDone"))
        XCTAssertGreaterThan(delivered, firstDone, "read after the tool call")
        XCTAssertLessThan(delivered, events.lastIndex(of: "toolDone")!, "and before the next one finished")
        XCTAssertFalse(runner.steer("too late"))
    }
}
