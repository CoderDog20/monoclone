import XCTest
@testable import MonoClone

final class WebToolsTests: XCTestCase {
    let feed = """
    <?xml version="1.0" encoding="utf-8" ?><rss version="2.0"><channel><title>Bing: swift</title><link>https://www.bing.com/</link>
    <item><title>Swift &amp; more</title><link>https://www.swift.org/</link><description>A language.</description></item>
    <item><title>Second</title><link>https://example.com/two</link><description>Other.</description></item></channel></rss>
    """
    func testReadsSearchResults() {
        let found = WebTools.parse(Data(feed.utf8))
        XCTAssertEqual(found.map(\.link), ["https://www.swift.org/", "https://example.com/two"])
        XCTAssertEqual(found.first?.title, "Swift & more")
        XCTAssertEqual(found.first?.summary, "A language.")
    }
    func testPageTextDropsCodeAndTags() {
        let text = WebTools.text(fromHTML: "<html><head><style>a{}</style><script>var x = 1;</script></head><body><h1>Title</h1><p>One &amp; two</p></body></html>")
        XCTAssertEqual(text, "Title\nOne & two")
    }
    func testOnlyPublicWebAddresses() {
        for bad in ["file:///etc/passwd", "http://localhost:11434/api/tags", "http://127.0.0.1/", "http://192.168.1.50/", "http://10.0.0.1/",
                    "http://100.64.0.1:8787/", "http://[::1]/", "http://my-server.local/", "https://user:pw@example.com/", "ftp://example.com/"] {
            XCTAssertFalse(WebTools.isPublic(URL(string: bad)!), bad)
        }
        XCTAssertTrue(WebTools.isPublic(URL(string: "https://93.184.215.14/")!))
    }
    func testOnlyLinksFromYouOrTheSearchCanBeRead() {
        var allowed = WebTools(userText: ["look at https://example.com/page, please"])
        XCTAssertTrue(allowed.mayRead("https://example.com/page"))
        // A page cannot talk the model into building its own address (which could carry your files out).
        XCTAssertFalse(allowed.mayRead("https://example.com/page?secret=abc"))
        allowed.remember(["https://www.swift.org/"])
        XCTAssertTrue(allowed.mayRead("https://www.swift.org/"))
    }
    func testNoCommandsOrOpeningWhileSearching() {
        for p in [Permission.auto, .full] { XCTAssertEqual(WebTools.limited(p, web: true), .autoEdits); XCTAssertEqual(WebTools.limited(p, web: false), p) }
        for p in [Permission.readOnly, .supervised, .autoEdits] { XCTAssertEqual(WebTools.limited(p, web: true), p) }
    }
    @MainActor func testSearchToolsAreOffUnlessTurnedOn() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProvider.self]
        let original = HTTP.session; HTTP.session = URLSession(configuration: config)
        defer { HTTP.session = original }
        func names(web: Bool?) async throws -> [String] {
            MockProvider.requests = []
            MockProvider.responses = [["message": ["role": "assistant", "content": "ok"], "done": true]]
            let model = ModelOption(id: "local", name: "Local", provider: .ollama), history = [Message(role: .user, text: "hi")]
            if let web { try await ModelAgent.run(model: model, history: history, cwd: NSTemporaryDirectory(), permission: .full, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in false }, web: web) }
            else { try await ModelAgent.run(model: model, history: history, cwd: NSTemporaryDirectory(), permission: .full, ollamaURL: "http://127.0.0.1:11434", onChunk: { _ in }, approve: { _, _ in false }) }
            return (MockProvider.requests.last?["tools"] as? [[String: Any]] ?? []).compactMap { ($0["function"] as? [String: Any])?["name"] as? String }
        }
        UserDefaults.standard.removeObject(forKey: WebTools.key)
        let usual = try await names(web: nil)
        XCTAssertFalse(usual.contains("web_search")); XCTAssertTrue(usual.contains("run_command"))
        let on = try await names(web: true)
        XCTAssertTrue(on.contains("web_search")); XCTAssertTrue(on.contains("read_page"))
        XCTAssertFalse(on.contains("run_command")); XCTAssertFalse(on.contains("open"))
    }
    /// A real search over the internet; only when asked: MONOCLONE_LIVE_WEB=1 swift test --filter WebToolsTests
    func testLiveSearchAndRead() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["MONOCLONE_LIVE_WEB"] == "1")
        var web = WebTools(userText: ["https://example.com/"])
        let results = try await web.search("swift programming language")
        XCTAssertTrue(results.contains("swift.org"), results)
        let page = try await web.read("https://example.com/")
        XCTAssertTrue(page.contains("Example Domain"), page)
    }
}
