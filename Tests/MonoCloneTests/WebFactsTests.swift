import XCTest
@testable import MonoClone

final class WebFactsTests: XCTestCase {
    func testSizeFromDescription() {
        let s = WebFacts.statedSize("It activates 8B parameters on input from a 552B-parameter backbone")
        XCTAssertEqual(s.total, "552B"); XCTAssertEqual(s.active, "8B")
        XCTAssertNil(WebFacts.statedSize("128K context").total)
    }
    func testFullDescriptionFromPage() {
        let page = #"x \"description\":\"A long model that does many things well.\" y"#
        XCTAssertEqual(WebFacts.fullDescription(page: page, short: "A long model that..."), "A long model that does many things well.")
    }
    func testOwnModelNamesAreNeverSentOut() {
        for name in ["twil:8b", "pocket-qwen3.5-4b-abl:latest", "berry-qwen3-8b-abliterated:latest", "abliterated-hermes:latest"] { XCTAssertNil(WebFacts.ollamaPage(name), name) }
        XCTAssertEqual(WebFacts.ollamaPage("gemma4:12b")?.absoluteString, "https://ollama.com/library/gemma4")
        XCTAssertEqual(WebFacts.ollamaPage("huihui_ai/gemma-4-abliterated:12b")?.absoluteString, "https://ollama.com/huihui_ai/gemma-4-abliterated")
    }
    func testEveryModelHasSomethingToRead() {
        for model in [ModelOption(id: "claude-opus-4-5", name: "x", provider: .claude), ModelOption(id: "gpt-9", name: "x", provider: .codex),
                      ModelOption(id: "a/b", name: "x", provider: .openrouter), ModelOption(id: "twil:8b", name: "x", provider: .ollama)] {
            XCTAssertFalse(WebFacts.fallback(model, ModelFacts()).isEmpty)
        }
    }
    /// Real lookups, only when asked for (needs the internet).
    @MainActor func testRealLookups() async throws {
        guard ProcessInfo.processInfo.environment["MC_WEB_TEST"] != nil else { throw XCTSkip("set MC_WEB_TEST to try the real web") }
        let store = Store(load: false)
        await store.refreshWebFacts()
        let cloud = store.catalogFacts.filter { $0.key.hasPrefix("openrouter:") }
        print("cloud models:", cloud.count, "with description:", cloud.values.filter { !($0.desc ?? "").isEmpty }.count, "with size:", cloud.values.filter { $0.params != nil }.count)
        let model = ModelOption(id: "deepseek/deepseek-v4.1-flash-1017", name: "x", provider: .openrouter)
        await store.modelDetails(model)
        let f = store.facts(model)
        print("deepseek:", f.desc?.count ?? 0, "characters; params", f.params ?? "-", "active", f.activeParams ?? "-", "quant", f.quant ?? "-")
        XCTAssertGreaterThan(f.desc?.count ?? 0, 600)
        for name in ["gemma4:12b", "qwen3:4b", "huihui_ai/gemma-4-abliterated:12b"] {
            let local = ModelOption(id: name, name: name, provider: .ollama)
            await store.modelDetails(local); print(name, "->", (store.facts(local).desc ?? "NONE").prefix(70))
        }
        let codex = ModelOption(id: "gpt-6.1-sol", name: "x", provider: .codex)
        await store.modelDetails(codex); print("codex ->", store.facts(codex).desc ?? "NONE")
    }
}
