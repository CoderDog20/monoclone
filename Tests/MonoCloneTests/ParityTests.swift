import XCTest
@testable import MonoClone

final class ParityTests: XCTestCase {
    func testSearchAndEdit() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "one\nlet total = 1\n".write(to: root.appendingPathComponent("src/a.swift"), atomically: true, encoding: .utf8)
        try "TOTAL=secret".write(to: root.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        XCTAssertEqual(ProjectSearch.search("total", root: root), "src/a.swift:2: let total = 1")
        XCTAssertEqual(try ProjectSearch.edit("a b a", old: "b", new: "c"), "a c a")
        XCTAssertThrowsError(try ProjectSearch.edit("a b a", old: "a", new: "c"))
        XCTAssertThrowsError(try ProjectSearch.edit("a", old: "z", new: "c"))
    }
    func testFactsAndOrder() {
        let facts = ModelFacts.parse(catalog: ["openrouter": [["id": "x/a-30b-a3b", "name": "A", "ctx": 128000, "quant": "fp8", "vision": true]]])
        XCTAssertEqual(facts["openrouter:x/a-30b-a3b"]?.size("x/a-30b-a3b"), "30B · 3B active")
        let models = [ModelOption(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", provider: .claude), ModelOption(id: "claude-opus-5-5", name: "Claude Opus 5.5", provider: .claude)]
        XCTAssertEqual(ModelOrg.sorted(models, .smart) { _ in ModelFacts() }.map(\.id), ["claude-opus-5-5", "claude-haiku-5-5"])
    }
    func testLinksAndThinking() {
        XCTAssertEqual(LinkButtons.links("see https://a.example/x and https://a.example/x.").map(\.absoluteString), ["https://a.example/x"])
        var decoder = EventDecoder(provider: .claude)
        XCTAssertEqual(decoder.decode(#"{"type":"stream_event","event":{"delta":{"type":"thinking_delta","thinking":"hm"}}}"#).thinking, "hm")
    }
}

final class KindTabTests: XCTestCase {
    func testOneModelUnderSeveralKinds() {
        let data = Data(#"{"data":[{"id":"g/flash-image","architecture":{"input_modalities":["text","image","audio"],"output_modalities":["image","text"]},"supported_parameters":["reasoning"]}]}"#.utf8)
        let f = WebFacts.cloudFacts(from: data)["openrouter:g/flash-image"]!
        XCTAssertEqual(f.kinds("g/flash-image"), ["Thinking", "Sees images", "Makes images", "Hears audio"])
        let model = ModelOption(id: "g/flash-image", name: "Flash Image", provider: .openrouter)
        XCTAssertTrue(ModelOrg.belongs(model, f, .kind, "Thinking")); XCTAssertTrue(ModelOrg.belongs(model, f, .kind, "Makes images"))
        XCTAssertFalse(ModelOrg.belongs(model, f, .kind, "MoE"))
        XCTAssertEqual(ModelGroup.saved("Kind (MoE or dense)"), .kind)
    }
}

final class CodexDefaultTests: XCTestCase {
    @MainActor func testOldDefaultMovesToNewestModel() {
        let store = Store(load: false)
        let old = ModelOption(id: "default", name: "Codex", provider: .codex), newest = ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex)
        XCTAssertFalse(store.models.contains { $0.id == "default" })
        store.models.insert(newest, at: 0); store.model = old
        store.sessions = [Session(folder: "/tmp", model: old)]
        store.retireCodexDefault()
        XCTAssertEqual(store.model, newest); XCTAssertEqual(store.sessions[0].model, newest)
    }
}

final class LiveThinkingTests: XCTestCase {
    /// Uses the Mac's own Ollama, so it only runs when asked: MC_THINK_TEST=qwen3:4b
    @MainActor func testThinkingArrivesBeforeTheAnswer() async throws {
        guard let model = ProcessInfo.processInfo.environment["MC_THINK_TEST"] else { throw XCTSkip("set MC_THINK_TEST=<local model>") }
        let start = Date(); var firstThought: TimeInterval?, thought = "", pieces = 0
        let body: [String: Any] = ["model": model, "messages": [["role": "user", "content": "are you a smart model"]], "options": ["num_ctx": 8192, "num_predict": 160]]
        let result = try await OllamaAPI.chat("http://127.0.0.1:11434", body: body, onText: { _ in }, onThinking: { t in
            firstThought = firstThought ?? Date().timeIntervalSince(start); thought += t; pieces += 1
        })
        let total = Date().timeIntervalSince(start)
        print("first thinking after \(firstThought ?? -1)s of \(total)s, \(pieces) pieces")
        XCTAssertGreaterThan(pieces, 20, "thinking must arrive in pieces, not all at the end")
        XCTAssertLessThan(try XCTUnwrap(firstThought), total / 2)
        XCTAssertEqual(thought, result.thinking, "nothing lost or repeated")
    }
}

final class IncognitoToggleTests: XCTestCase {
    @MainActor func testTogglesOffAndOn() {
        let store = Store(load: false)
        store.newSession()
        store.toggleIncognito()
        XCTAssertEqual(store.current?.incognito, true)
        store.toggleIncognito()
        XCTAssertNotEqual(store.current?.incognito, true)
        XCTAssertFalse(store.sessions.contains { $0.incognito == true }, "an unused incognito session is dropped")
        store.toggleIncognito()
        let secret = store.current!.id
        store.sessions[store.sessions.firstIndex { $0.id == secret }!].messages = [Message(role: .user, text: "hi")]
        store.toggleIncognito()
        XCTAssertNotEqual(store.current?.incognito, true)
        XCTAssertTrue(store.sessions.contains { $0.id == secret }, "a used one stays in the list")
    }
}
