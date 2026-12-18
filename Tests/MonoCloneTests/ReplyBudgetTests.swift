import XCTest
@testable import MonoClone

final class ReplyBudgetTests: XCTestCase {
    func testTokensAreAboutAQuarterOfTheCharacters() {
        XCTAssertEqual(ReplyBudget.tokens(""), 0)
        XCTAssertEqual(ReplyBudget.tokens("abcd"), 1)
        XCTAssertEqual(ReplyBudget.tokens(String(repeating: "x", count: 400)), 100)
    }
    func testZeroMeansNoLimit() {
        let off = ReplyBudget()
        XCTAssertFalse(off.thinkingOver(String(repeating: "x", count: 100_000)))
        XCTAssertFalse(off.answerOver(String(repeating: "x", count: 100_000)))
        var on = ReplyBudget(thinking: 10, answer: 10)
        on.luck = 0.5
        XCTAssertFalse(on.thinkingOver(String(repeating: "x", count: 40)))   // at the limit: nothing happens
        XCTAssertTrue(on.thinkingOver(String(repeating: "x", count: 100)))   // far past it: the pressure beats the luck
        XCTAssertTrue(on.answerOver(String(repeating: "x", count: 100)))
    }
    func testPressureGrowsPastTheLimitWithNoFixedCutoff() {
        XCTAssertEqual(ReplyBudget.pressure(used: 1000, limit: 1000), 0)
        XCTAssertEqual(ReplyBudget.pressure(used: 5000, limit: 0), 0)
        XCTAssertEqual(ReplyBudget.pressure(used: 2000, limit: 1000), 2.0 / 3.0, accuracy: 1e-9)
        XCTAssertLessThan(ReplyBudget.pressure(used: 1100, limit: 1000), ReplyBudget.pressure(used: 1500, limit: 1000))
        var lucky = ReplyBudget(thinking: 1000, answer: 0); lucky.luck = 3
        XCTAssertFalse(lucky.thinkingOver(String(repeating: "x", count: 4 * 1500)))  // a little past it is forgiven when luck is high
        XCTAssertTrue(lucky.thinkingOver(String(repeating: "x", count: 4 * 3000)))   // but not for long
    }
    func testEveryTurnDrawsItsOwnLuck() {
        XCTAssertGreaterThan(Set((0..<20).map { _ in ReplyBudget().luck }).count, 15)
    }
    func testSettingsOverrideTheDefaults() {
        let defaults = UserDefaults(suiteName: "ReplyBudgetTests")!
        defaults.removePersistentDomain(forName: "ReplyBudgetTests")
        let fresh = ReplyBudget.current(defaults)
        XCTAssertEqual([fresh.thinking, fresh.answer], [ReplyBudget.defaultThinking, ReplyBudget.defaultAnswer])
        defaults.set(0, forKey: Pref.thinkBudget); defaults.set(300, forKey: Pref.answerLimit)
        let set = ReplyBudget.current(defaults)
        XCTAssertEqual([set.thinking, set.answer], [0, 300])
    }
    func testTheLimitsTravelWithTheSyncedOptionsButNotToOllama() {
        let defaults = UserDefaults(suiteName: "ReplyBudgetSync")!
        defaults.removePersistentDomain(forName: "ReplyBudgetSync")
        SettingsSync.apply(options: ["think_budget": 500, "answer_limit": 200, "temperature": 0.4], to: defaults)
        XCTAssertEqual(defaults.integer(forKey: Pref.thinkBudget), 500)
        XCTAssertEqual(defaults.integer(forKey: Pref.answerLimit), 200)
        XCTAssertEqual(SettingsSync.localOptions(defaults)["think_budget"], 500)
        XCTAssertEqual((defaults.dictionary(forKey: SettingsSync.extraOptionsKey) as? [String: Double])?["think_budget"], nil, "kept out of the options sent to Ollama")
    }

    private func mock() -> URLSession {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProvider.self]
        return URLSession(configuration: config)
    }
    private func run(_ model: String) async throws -> String {
        var shown = ""
        try await ModelAgent.run(model: .init(id: model, name: model, provider: .ollama), history: [Message(role: .user, text: "explain tides")], cwd: NSTemporaryDirectory(), permission: .readOnly, ollamaURL: "http://127.0.0.1:11434", onChunk: { shown += $0 }, approve: { _, _ in false }, web: false)
        return shown
    }

    /// Thinking past the limit: a model that can switch thinking off is asked again with it off.
    @MainActor func testLongThinkingIsCutAndTheModelMustAnswer() async throws {
        let original = HTTP.session; HTTP.session = mock()
        UserDefaults.standard.set(20, forKey: Pref.thinkBudget); UserDefaults.standard.set(0, forKey: Pref.answerLimit)
        defer { HTTP.session = original; UserDefaults.standard.removeObject(forKey: Pref.thinkBudget); UserDefaults.standard.removeObject(forKey: Pref.answerLimit) }
        MockProvider.requests = []
        MockProvider.responses = [["message": ["role": "assistant", "content": "", "thinking": String(repeating: "hmm ", count: 100)], "done": false],
                                  ["message": ["role": "assistant", "content": "Tides come from the Moon."], "done": true]]
        let shown = try await run("twil:8b")
        XCTAssertEqual(MockProvider.requests.count, 2)
        XCTAssertEqual(MockProvider.requests.last?["think"] as? Bool, false)
        XCTAssertTrue(shown.contains("Tides come from the Moon."), shown)
    }

    /// A model that cannot stop thinking gets its thinking closed for it and continues from there.
    @MainActor func testAModelThatCannotStopThinkingIsForcedToAnswer() async throws {
        let original = HTTP.session; HTTP.session = mock()
        UserDefaults.standard.set(20, forKey: Pref.thinkBudget); UserDefaults.standard.set(0, forKey: Pref.answerLimit)
        defer { HTTP.session = original; UserDefaults.standard.removeObject(forKey: Pref.thinkBudget); UserDefaults.standard.removeObject(forKey: Pref.answerLimit) }
        MockProvider.requests = []
        MockProvider.responses = [["message": ["role": "assistant", "content": "", "thinking": String(repeating: "hmm ", count: 100)], "done": false],
                                  ["response": "Tides come from the Moon.", "done": true]]
        let shown = try await run("qwen3:4b")
        let raw = MockProvider.requests.last ?? [:]
        XCTAssertEqual(raw["raw"] as? Bool, true)
        let prompt = raw["prompt"] as? String ?? ""
        XCTAssertTrue(prompt.contains("hmm hmm") && prompt.contains("</think>\n\n") && prompt.contains("<|im_start|>user\nexplain tides"), prompt)
        XCTAssertTrue(shown.contains("Tides come from the Moon."), shown)
    }

    /// An answer past its limit is ended with a note.
    @MainActor func testALongAnswerIsCutWithANote() async throws {
        let original = HTTP.session; HTTP.session = mock()
        UserDefaults.standard.set(0, forKey: Pref.thinkBudget); UserDefaults.standard.set(25, forKey: Pref.answerLimit)
        defer { HTTP.session = original; UserDefaults.standard.removeObject(forKey: Pref.thinkBudget); UserDefaults.standard.removeObject(forKey: Pref.answerLimit) }
        MockProvider.requests = []
        MockProvider.responses = [["message": ["role": "assistant", "content": (1...40).map { "Sentence number \($0) says something new." }.joined(separator: " ")], "done": false]]
        let shown = try await run("twil:8b")
        XCTAssertTrue(shown.contains("Cut off: the reply ran well past the length limit"), shown)
        XCTAssertEqual(MockProvider.requests.count, 1)
        let system = (MockProvider.requests.first?["messages"] as? [[String: Any]])?.first?["content"] as? String ?? ""
        XCTAssertTrue(system.contains("under about 18 words"), "the model is told the limit up front")
    }
}
