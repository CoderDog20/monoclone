import XCTest
@testable import MonoClone

final class LiveTextTests: XCTestCase {
    @MainActor func testManyPiecesBecomeFewScreenUpdatesWithNothingLost() async throws {
        var shown: [String] = []
        let live = LiveText { text, _ in shown.append(text) }
        for i in 0..<50 { live.add("\(i) ") }
        XCTAssertTrue(shown.isEmpty, "nothing is drawn for every piece")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(shown.count, 1)
        live.add("end"); live.flush()
        XCTAssertEqual(shown.joined(), (0..<50).map { "\($0) " }.joined() + "end")
        live.flush()
        XCTAssertEqual(shown.count, 2, "an empty flush draws nothing")
    }
    @MainActor func testThinkingIsKeptApart() {
        var text = "", thinking = ""
        let live = LiveText { text += $0; thinking += $1 }
        live.add(thinking: "hmm"); live.add("yes"); live.flush()
        XCTAssertEqual(text, "yes"); XCTAssertEqual(thinking, "hmm")
    }
    func testLongerRepliesRedrawLessOften() {
        XCTAssertEqual(LiveText.pause(forLength: 100), 0.1, accuracy: 0.001)
        XCTAssertGreaterThan(LiveText.pause(forLength: 12_000), 0.25)
        XCTAssertLessThanOrEqual(LiveText.pause(forLength: 1_000_000), 0.5)
    }
    func testSummaryShowsBothSpeeds() {
        var stats = OllamaStats()
        stats.promptTokens = 10; stats.outputTokens = 100; stats.evalSeconds = 4
        XCTAssertFalse(stats.summary.contains("reached here"))
        stats.arrivedPieces = 61; stats.arrivedSeconds = 10
        XCTAssertTrue(stats.summary.contains("25.0 tok/s"), stats.summary)
        XCTAssertTrue(stats.summary.contains("6.0/s reached here"), stats.summary)
    }
    func testSummaryShowsWhereTheWaitWent() {
        var stats = OllamaStats()
        stats.firstWordSeconds = 8.04; stats.promptSeconds = 6.5
        XCTAssertTrue(stats.summary.contains("first word 8.0s (reading 6.5s)"), stats.summary)
        var line = OllamaChatAccumulator()
        line.consume(#"{"done":true,"prompt_eval_count":600,"prompt_eval_duration":6500000000}"#)
        XCTAssertEqual(line.stats?.promptSeconds ?? 0, 6.5, accuracy: 0.001)
    }
}
