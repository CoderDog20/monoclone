import XCTest
@testable import MonoClone

final class AwayPasswordTests: XCTestCase {
    private func randomPassword() -> String { "pw-" + UUID().uuidString + UUID().uuidString }

    func testPasswordHeaderGoesOnlyToTheAwayAddress() throws {
        let pw = randomPassword()
        var away = URLRequest(url: try XCTUnwrap(URL(string: "https://x.trycloudflare.com/api/chat")))
        RemoteRun.authorize(&away, token: "away-token", away: true, password: pw)
        XCTAssertEqual(away.value(forHTTPHeaderField: "X-MonoClone-Password"), pw)
        XCTAssertEqual(away.value(forHTTPHeaderField: "Authorization"), "Bearer away-token")
        var home = URLRequest(url: try XCTUnwrap(URL(string: "http://10.0.0.1:8787/api/chat")))
        RemoteRun.authorize(&home, token: "home-token", away: false, password: pw)
        XCTAssertNil(home.value(forHTTPHeaderField: "X-MonoClone-Password"))
        XCTAssertEqual(home.value(forHTTPHeaderField: "Authorization"), "Bearer home-token")
        var none = URLRequest(url: away.url!)
        RemoteRun.authorize(&none, token: "t", away: true, password: "")
        XCTAssertNil(none.value(forHTTPHeaderField: "X-MonoClone-Password"))
    }

    func testFailureMessages() {
        func text(_ status: Int, away: Bool = true, retry: Int? = nil, body: [String: Any]? = nil) -> String {
            RemoteRun.failure(status: status, away: away, retryAfter: retry, body: body).text
        }
        XCTAssertEqual(text(401, body: ["error": "password"]), "The away password was not accepted.")
        XCTAssertEqual(text(401, body: ["error": "unauthorized"]), "The server rejected the token.")
        XCTAssertEqual(text(429, retry: 840), "Too many wrong tries. Try again in 14 minutes.")
        XCTAssertEqual(text(429, retry: 30), "Too many wrong tries. Try again in 1 minute.")
        XCTAssertEqual(text(404), "Your server needs the latest server update for chats away from home.")
        XCTAssertEqual(text(400), "Your server needs the latest server update for chats away from home.")
        XCTAssertEqual(text(404, away: false), "Your server answered 404.")
        XCTAssertEqual(text(409), "This chat is already running on your server.")
        XCTAssertEqual(RemoteRun.noPasswordText, "This chat runs on your server. Away from home, enter the away password in Settings > Connections, or connect to Tailscale or home Wi-Fi.")
        XCTAssertTrue(RemoteRun.failure(status: 401, away: true, retryAfter: nil, body: nil).reachable)
    }

    func testPasswordIsNeverStoredInDefaultsOrMessages() throws {
        let pw = randomPassword()
        let saved = RemoteOllama.awayPassword
        defer { RemoteOllama.awayPassword = saved }
        RemoteOllama.awayPassword = { pw }
        XCTAssertTrue(RemoteOllama.awayPasswordSaved)
        var req = URLRequest(url: URL(string: "https://x.trycloudflare.com/api/chat")!)
        RemoteRun.authorize(&req, token: "t", away: true, password: RemoteOllama.awayPassword())
        let defaults = UserDefaults.standard.dictionaryRepresentation().map { "\($0.key)=\($0.value)" }.joined()
        XCTAssertFalse(defaults.contains(pw))
        for status in [400, 401, 404, 409, 429, 500] {
            let f = RemoteRun.failure(status: status, away: true, retryAfter: 60, body: ["error": "password"])
            XCTAssertFalse(f.text.contains(pw)); XCTAssertFalse(String(describing: f).contains(pw))
        }
        // Tests never touch the real Keychain item.
        RemoteOllama.awayPassword = { nil }
        XCTAssertFalse(RemoteOllama.awayPasswordSaved)
    }
}
