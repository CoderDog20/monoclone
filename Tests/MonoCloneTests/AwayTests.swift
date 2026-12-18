import XCTest
@testable import MonoClone

final class AwayTests: XCTestCase {
    func testOnlyTunnelAddressesCanBePasted() {
        XCTAssertEqual(RemoteOllama.pasted(" https://a-b.trycloudflare.com/ \n")?.url, "https://a-b.trycloudflare.com")
        XCTAssertNil(RemoteOllama.pasted("https://a-b.trycloudflare.com")?.token)
        XCTAssertEqual(RemoteOllama.pasted("https://a-b.trycloudflare.com/#t=abc_-1")?.token, "abc_-1")
        for bad in ["http://a.trycloudflare.com", "https://evil.example", "https://trycloudflare.com.evil.example", "https://x@a.trycloudflare.com", "https://a.trycloudflare.com:444", "hello"] {
            XCTAssertNil(RemoteOllama.pasted(bad), bad)
        }
    }

    func testEachAddressGetsOnlyItsOwnToken() throws {
        let saved = (RemoteOllama.token, RemoteOllama.awayToken, UserDefaults.standard.string(forKey: "sync.url"), UserDefaults.standard.string(forKey: "away.url"))
        defer {
            RemoteOllama.token = saved.0; RemoteOllama.awayToken = saved.1; RemoteOllama.usingAway = false
            UserDefaults.standard.set(saved.2, forKey: "sync.url"); UserDefaults.standard.set(saved.3, forKey: "away.url")
        }
        RemoteOllama.token = { "home-token" }; RemoteOllama.awayToken = { "away-token" }
        UserDefaults.standard.set("http://10.0.0.1:8787/", forKey: "sync.url")
        UserDefaults.standard.set("https://some-words.trycloudflare.com", forKey: "away.url")
        func auth(_ url: String) throws -> String? {
            try HTTP.request(try HTTP.endpoint(url, "/api/tags", local: true)).value(forHTTPHeaderField: "Authorization")
        }
        XCTAssertEqual(RemoteOllama.base, "http://10.0.0.1:8787/ollama")
        XCTAssertEqual(try auth(RemoteOllama.base), "Bearer home-token")
        RemoteOllama.usingAway = true
        XCTAssertEqual(RemoteOllama.base, "https://some-words.trycloudflare.com/ollama")
        XCTAssertEqual(try auth(RemoteOllama.base), "Bearer away-token")
        // A request already aimed at home keeps the home token after the switch.
        XCTAssertEqual(try auth("http://10.0.0.1:8787/ollama"), "Bearer home-token")
        XCTAssertNil(try auth("https://other.trycloudflare.com/ollama"))
        // A plain-HTTP away address is never trusted with a token.
        UserDefaults.standard.set("http://evil.example", forKey: "away.url")
        XCTAssertThrowsError(try auth("http://evil.example/ollama"))
    }
    func testOnlyLocalChatsWithoutPicturesGoUpWhileAway() {
        func chat(_ provider: Provider, _ text: String) -> Session {
            var s = Session(id: UUID(), title: "t", project: "p", folder: "/tmp", model: ModelOption(id: "m", name: "m", provider: provider))
            s.messages = [Message(role: .user, text: text)]
            return s
        }
        XCTAssertTrue(Store.sendsWhileAway(chat(.ollama, "hi")))
        XCTAssertFalse(Store.sendsWhileAway(chat(.claude, "hi")))
        XCTAssertFalse(Store.sendsWhileAway(chat(.ollama, "![picture](mc-image:0123456789abcdef0123456789abcdef.png)")))
    }
}
