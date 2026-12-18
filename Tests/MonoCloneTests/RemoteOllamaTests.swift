import XCTest
@testable import MonoClone

final class RemoteOllamaTests: XCTestCase {
    func testPrefixIsStrippedForTheServer() {
        XCTAssertEqual(RemoteOllama.plain("pc::gemma4:12b"), "gemma4:12b")
        XCTAssertEqual(RemoteOllama.plain("gemma4:12b"), "gemma4:12b")
        XCTAssertTrue(RemoteOllama.isRemote("pc::huihui_ai/x:12b"))
        XCTAssertFalse(RemoteOllama.isRemote("huihui_ai/x:12b"))
    }

    /// Plain HTTP is allowed only to this Mac and the sync server; the token goes only to the latter.
    func testTokenAndPlainHTTPAreLimitedToTheSyncServer() throws {
        let saved = RemoteOllama.token; defer { RemoteOllama.token = saved }
        RemoteOllama.token = { "test-token" }
        let mine = try HTTP.endpoint(RemoteOllama.base, "/api/tags", local: true)
        XCTAssertEqual(try HTTP.request(mine).value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        XCTAssertThrowsError(try HTTP.endpoint("http://example.com:8787/ollama", "/api/tags", local: true))
        let local = try HTTP.endpoint("http://127.0.0.1:11434", "/api/tags", local: true)
        XCTAssertNil(try HTTP.request(local).value(forHTTPHeaderField: "Authorization"))
    }

    /// Runs against a throwaway server when MC_PC_TEST holds its address and MC_PC_TOKEN its token.
    @MainActor func testAChatRunsThroughTheServer() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["MC_PC_TEST"], let token = env["MC_PC_TOKEN"] else { throw XCTSkip("no test server") }
        let savedToken = RemoteOllama.token, savedURL = UserDefaults.standard.string(forKey: "sync.url")
        defer { RemoteOllama.token = savedToken; UserDefaults.standard.set(savedURL, forKey: "sync.url") }
        RemoteOllama.token = { token }; UserDefaults.standard.set(server, forKey: "sync.url")
        let names = try await OllamaAPI.tags(RemoteOllama.base).map(\.name)
        XCTAssertEqual(names, ["slow:latest"])
        var text = ""
        try await ModelAgent.run(model: ModelOption(id: "pc::slow:latest", name: "slow", provider: .ollama),
            history: [Message(role: .user, text: "fast")], cwd: NSTemporaryDirectory(), permission: .readOnly,
            ollamaURL: "http://127.0.0.1:1", onChunk: { text += $0 }, approve: { _, _ in false })
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), "hi from pc")
    }
}

/// Codex models starred elsewhere are shown with the same style of name Codex uses.
final class CodexNameTests: XCTestCase {
    func testName() {
        XCTAssertEqual(Store.codexName("gpt-6.2-astra"), "GPT-6.2-Astra")
        XCTAssertEqual(Store.codexName("gpt-6.2-sol"), "GPT-6.2-Sol")
    }
}
