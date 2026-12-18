import XCTest
@testable import MonoClone

final class JevRouterTests: XCTestCase {
    private func claude(_ id: String) -> ModelOption { .init(id: id, name: id, provider: .claude) }
    private func codex(_ id: String) -> ModelOption { .init(id: id, name: id, provider: .codex) }
    private func cloud(_ id: String) -> ModelOption { .init(id: id, name: id, provider: .openrouter) }
    private func local(_ id: String, _ gb: Int64, loaded: Bool = false) -> JevRouter.Local {
        .init(model: .init(id: id, name: id, provider: .ollama), bytes: gb * 1_000_000_000, loaded: loaded)
    }

    private var pool: JevRouter.Pool {
        .init(claude: [claude("claude-haiku-5-5"), claude("claude-sonnet-5-5"), claude("claude-opus-5-5")],
              codex: [codex("gpt-6.1-terra"), codex("gpt-6.2-sol"), codex("gpt-6.2-astra")],
              cloud: [cloud("cheap"), cloud("middle"), cloud("dear")],
              local: [local("small", 3), local("big", 12), local("tiny-abliterated", 2), local("huge-abliterated", 18)],
              claudeUsed: 20, codexUsed: 60)
    }
    private func answer(_ tier: JevRouter.Tier, _ difficulty: Double, uncensored: Double = 0) -> JevRouter.Answer {
        .init(tier: tier, difficulty: difficulty, uncensored: uncensored)
    }

    @MainActor func testStopWhileRoutingSendsNothing() async throws {
        // Only project leads route before launch. Cancel synchronously, before any usage read.
        let store = Store(load: false)
        store.addProject(name: "Fixture", folder: FileManager.default.temporaryDirectory.path)
        store.selected = store.sessions.first?.id
        let id = try XCTUnwrap(store.selected)
        store.send("hello", attachments: [])
        XCTAssertTrue(store.routing.contains(id))
        store.send("second", attachments: [])
        XCTAssertEqual(store.queued[id]?.map(\.text), ["second"])
        store.stop(id)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(store.routing.isEmpty)
        XCTAssertEqual(store.current?.messages.count, 0)
    }

    func testUsageIsTheTighterOfFiveHourAndWeek() {
        let now = Date()
        func window(_ percent: Double, _ ahead: TimeInterval = 3600) -> UsageWindow { .init(percent: percent, resetsAt: now.addingTimeInterval(ahead)) }
        XCTAssertEqual(JevRouter.used(window(10), window(80), now: now), 80)
        XCTAssertEqual(JevRouter.used(window(90), window(5), now: now), 90)
        // A window whose reset time has passed counts as empty.
        XCTAssertEqual(JevRouter.used(window(90, -1), window(5), now: now), 5)
        XCTAssertNil(JevRouter.used(nil, nil, now: now))
    }

    func testPaidPicksTheSubscriptionWithMoreRoomUnlessToldOtherwise() {
        XCTAssertEqual(JevRouter.paidProvider(claude: 20, codex: 60, preferMostUsed: false), .claude)
        XCTAssertEqual(JevRouter.paidProvider(claude: 70, codex: 60, preferMostUsed: false), .codex)
        XCTAssertEqual(JevRouter.paidProvider(claude: 20, codex: 60, preferMostUsed: true), .codex)
        // A full subscription is never picked, whichever way round the preference is.
        XCTAssertEqual(JevRouter.paidProvider(claude: 20, codex: 100, preferMostUsed: true), .claude)
        XCTAssertNil(JevRouter.paidProvider(claude: 100, codex: 99.5, preferMostUsed: false))
        // No reading counts as half used.
        XCTAssertEqual(JevRouter.paidProvider(claude: nil, codex: 60, preferMostUsed: false), .claude)
    }

    func testDifficultyClimbsTheLadder() {
        XCTAssertEqual(JevRouter.pick(answer(.paid, 0), from: pool)?.model.id, "claude-haiku-5-5")
        XCTAssertEqual(JevRouter.pick(answer(.paid, 1.6), from: pool)?.model.id, "claude-sonnet-5-5")
        XCTAssertEqual(JevRouter.pick(answer(.paid, 3), from: pool)?.model.id, "claude-opus-5-5")
        XCTAssertEqual(JevRouter.pick(answer(.cloud, 0), from: pool)?.model.id, "cheap")
        XCTAssertEqual(JevRouter.pick(answer(.cloud, 3), from: pool)?.model.id, "dear")
        var busy = pool; busy.claudeUsed = 95
        XCTAssertEqual(JevRouter.pick(answer(.paid, 3), from: busy)?.model.id, "gpt-6.2-astra")
    }

    func testPaidFallsToTheOtherSubscriptionWhenOneHasNoModels() {
        var only = pool; only.claude = []
        XCTAssertEqual(JevRouter.pick(answer(.paid, 0), from: only)?.model.id, "gpt-6.1-terra")
    }

    func testLocalTierNeverPicksAModel() {
        XCTAssertNil(JevRouter.pick(answer(.local, 3), from: pool))
        XCTAssertNil(JevRouter.pick(answer(.local, 3, uncensored: 0.9), from: pool))
    }

    func testEmptyTierGivesNoPickInsteadOfMovingElsewhere() {
        var empty = pool; empty.cloud = []; empty.local = [local("small", 3)]
        XCTAssertNil(JevRouter.pick(answer(.cloud, 1), from: empty))
        XCTAssertNil(JevRouter.pick(answer(.local, 1, uncensored: 0.9), from: empty))
    }

    func testAbliteratedNames() {
        for name in ["huihui_ai/gemma-4-abliterated:26b", "pocket-qwen3.5-4b-abl:latest", "berry-qwen3-8b-abliterated:latest", "x-uncensored", "model-heretic:7b"] {
            XCTAssertTrue(JevRouter.isAbliterated(name), name)
        }
        for name in ["gemma4:12b", "qwen3:4b", "twil:8b", "table:ablative"] { XCTAssertFalse(JevRouter.isAbliterated(name), name) }
    }

    func testOnePerFamilyWeakestFirst() {
        let all = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-4-7"].map(claude)
        XCTAssertEqual(JevRouter.ladder(all, starred: []).map(\.id), ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"])
        XCTAssertEqual(JevRouter.ladder(all, starred: ["claude-opus-4-7"]).map(\.id), ["claude-opus-4-7"])
        let gpt = ["gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6.1-sol"].map(codex)
        XCTAssertEqual(JevRouter.ladder(gpt, starred: []).map(\.id), ["gpt-6.1-terra", "gpt-6.2-sol", "gpt-6.2-astra"])
    }

    func testRequestAsksThreeQuestionsAndTrimsText() throws {
        let body = JevRouter.requestBody(message: String(repeating: "a", count: 9000), previous: "earlier")
        XCTAssertEqual(body["model"] as? String, "jev-latest")
        let state = try XCTUnwrap(body["state"] as? [String: String])
        XCTAssertEqual(state["latest_message"]?.count, 4000)
        XCTAssertEqual(state["previous_message"], "earlier")
        let questions = try XCTUnwrap(body["questions"] as? [String: [String: Any]])
        XCTAssertEqual(Set(questions.keys), ["tier", "difficulty", "uncensored"])
    }

    func testParsesTheDocumentedAnswerShape() throws {
        let json = #"{"model":"jev-1.14.0","answers":{"tier":{"type":"choice","choice":"local","confidence":0.9},"difficulty":{"type":"score","score":1.4},"uncensored":{"type":"noul","noul":0.07}}}"#
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(JevRouter.parse(object), answer(.local, 1.4, uncensored: 0.07))
        XCTAssertNil(JevRouter.parse(["answers": ["tier": ["choice": "moon"]]]))
        XCTAssertNil(JevRouter.parse([:]))
    }
}
