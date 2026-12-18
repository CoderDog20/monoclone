import XCTest
@testable import MonoClone

/// Offline checks for the Ollama client. Fixtures follow the documented API shapes with
/// fictional model names; no server is contacted.
final class OllamaTests: XCTestCase {
    func testTagsParsingReadsMetadataAndSortsByName() throws {
        let json: [String: Any] = ["models": [
            ["name": "zeta:7b", "size": 4_000_000_000, "modified_at": "2026-12-01T10:00:00.123456789-08:00",
             "details": ["family": "llama", "parameter_size": "7B", "quantization_level": "Q4_K_M", "format": "gguf"]],
            ["name": "alpha:1b", "size": 800_000_000, "details": ["parameter_size": "", "quantization_level": "Q8_0"]],
            ["details": [:]] // no name: skipped
        ]]
        let models = OllamaAPI.parseTags(json)
        XCTAssertEqual(models.map(\.name), ["alpha:1b", "zeta:7b"])
        XCTAssertNil(models[0].parameterSize, "Blank parameter size is treated as unknown")
        XCTAssertEqual(models[1].parameterSize, "7B")
        XCTAssertEqual(models[1].quantization, "Q4_K_M")
        XCTAssertEqual(models[1].family, "llama")
        XCTAssertEqual(models[1].sizeBytes, 4_000_000_000)
        XCTAssertNotNil(models[1].modifiedAt, "Nanosecond timestamps still parse")
    }

    func testShowParsingFindsContextLengthAndCapabilities() {
        let json: [String: Any] = [
            "model_info": ["general.architecture": "qwen3", "qwen3.context_length": 40960],
            "capabilities": ["completion", "tools", "thinking"]
        ]
        let parsed = OllamaAPI.parseShow(json)
        XCTAssertEqual(parsed.contextLength, 40960)
        XCTAssertEqual(parsed.capabilities, ["completion", "tools", "thinking"])
        XCTAssertNil(OllamaAPI.parseShow([:]).contextLength)
    }

    func testRunningModelsParsing() {
        let json: [String: Any] = ["models": [["name": "alpha:1b", "size_vram": 1_200_000_000, "expires_at": "2026-12-05T21:00:00Z"]]]
        let running = OllamaAPI.parsePS(json)
        XCTAssertEqual(running["alpha:1b"]?.vram, 1_200_000_000)
        XCTAssertNotNil(running["alpha:1b"]?.expires)
    }

    func testPullProgressLines() {
        let step = OllamaPullProgress.parse(#"{"status":"pulling abc","digest":"sha256:abc","total":200,"completed":50}"#)
        XCTAssertEqual(step?.fraction ?? -1, 0.25, accuracy: 0.0001)
        XCTAssertNil(OllamaPullProgress.parse(#"{"status":"pulling manifest"}"#)?.fraction)
        XCTAssertEqual(OllamaPullProgress.parse(#"{"status":"success"}"#)?.finished, true)
        XCTAssertEqual(OllamaPullProgress.parse(#"{"error":"pull model manifest: file does not exist"}"#)?.error, "pull model manifest: file does not exist")
        XCTAssertNil(OllamaPullProgress.parse("not json"))
    }

    func testChatStreamAccumulatesTextToolsAndStats() {
        var chat = OllamaChatAccumulator()
        XCTAssertEqual(chat.consume(#"{"message":{"role":"assistant","content":"Hel"},"done":false}"#), "Hel")
        XCTAssertEqual(chat.consume(#"{"message":{"role":"assistant","content":"lo","thinking":"hmm"},"done":false}"#), "lo")
        XCTAssertEqual(chat.consume(#"{"message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"read_file","arguments":{"path":"a.txt"}}}]},"done":false}"#), "")
        chat.consume(#"{"message":{"role":"assistant","content":""},"done":true,"prompt_eval_count":12,"eval_count":40,"eval_duration":2000000000,"load_duration":1500000000}"#)
        XCTAssertEqual(chat.content, "Hello")
        XCTAssertEqual(chat.thinking, "hmm")
        XCTAssertEqual(chat.toolCalls.count, 1)
        XCTAssertTrue(chat.done)
        XCTAssertEqual(chat.stats?.tokensPerSecond ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(chat.stats?.summary, "12 in · 40 out · 20.0 tok/s · loaded in 1.5s")
        XCTAssertEqual((chat.message["tool_calls"] as? [[String: Any]])?.count, 1)
        var failed = OllamaChatAccumulator()
        failed.consume(#"{"error":"model requires more system memory"}"#)
        XCTAssertEqual(failed.error, "model requires more system memory")
    }

    func testKeepAliveValues() {
        XCTAssertEqual(OllamaAPI.keepAliveValue("-1") as? Int, -1)
        XCTAssertEqual(OllamaAPI.keepAliveValue("30m") as? String, "30m")
    }

    func testDetailLineUsesOnlyReportedFacts() {
        var info = OllamaModelInfo(name: "alpha:1b")
        info.parameterSize = "1B"; info.quantization = "Q8_0"; info.sizeBytes = 1_000_000_000; info.contextLength = 131072
        let line = ConnectionSettings.ollamaDetail(info)
        XCTAssertTrue(line.hasPrefix("1B · Q8_0 · "))
        XCTAssertTrue(line.contains("128K max context"))
        XCTAssertFalse(line.contains("GPU memory"), "Not loaded, so no memory figure")
    }

    /// The local agent streams /api/chat and reports Ollama's token stats.
    @MainActor func testLocalAgentStreamsAndReportsStats() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProvider.self]
        let original = HTTP.session; HTTP.session = URLSession(configuration: config)
        defer { HTTP.session = original }
        MockProvider.requests = []
        MockProvider.responses = [["message": ["role": "assistant", "content": "Done"], "done": true, "prompt_eval_count": 5, "eval_count": 10, "eval_duration": 1_000_000_000]]
        var text = "", stats = ""
        try await ModelAgent.run(model: .init(id: "alpha:1b", name: "alpha:1b", provider: .ollama), history: [Message(role: .user, text: "Hi")],
                                 cwd: FileManager.default.temporaryDirectory.path, permission: .readOnly, ollamaURL: "http://127.0.0.1:11434",
                                 onChunk: { text += $0 }, approve: { _, _ in false }, onStats: { stats = $0 })
        XCTAssertEqual(text, "Done\n\n")
        XCTAssertEqual(stats, "alpha:1b · 5 in · 10 out · 10.0 tok/s")
        XCTAssertEqual(MockProvider.requests.last?["stream"] as? Bool, true)
        XCTAssertNotNil(MockProvider.requests.last?["keep_alive"])
    }
}
