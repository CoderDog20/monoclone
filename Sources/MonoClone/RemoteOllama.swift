import Foundation

/// Models that run on your server. The Mac talks to that computer's Ollama through the MonoClone
/// server (same address and token as sync), so file tools and approvals still happen here on the Mac.
enum RemoteOllama {
    /// Marks a model id as running on your server, so it is not confused with the Mac's copy of the same name.
    static let prefix = "pc::"
    static func isRemote(_ id: String) -> Bool { id.hasPrefix(prefix) }
    static func plain(_ id: String) -> String { isRemote(id) ? String(id.dropFirst(prefix.count)) : id }

    static var home: String { trimmed(UserDefaults.standard.string(forKey: "sync.url") ?? Store.syncDefaultURL) }
    /// The Cloudflare address, learned from the server while at home. Empty until the tunnel has been on once.
    static var away: String { trimmed(UserDefaults.standard.string(forKey: "away.url") ?? "") }
    /// True while home does not answer and the Cloudflare address does the work.
    static var usingAway = false
    static var server: String { usingAway && !away.isEmpty ? away : home }
    static var base: String { server + "/ollama" }
    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n")) }
    /// Replaced only by tests.
    static var token: () -> String? = { KeyVault.read("sync-token") }
    static var awayToken: () -> String? = { KeyVault.read("away-token") }
    /// The extra password for Claude and Codex chats through the tunnel. Keychain only, never UserDefaults or a log.
    static var awayPassword: () -> String? = { KeyVault.read("away-password") }
    static var awayPasswordSaved: Bool { !(awayPassword() ?? "").isEmpty }
    private static func isAway(_ url: URL) -> Bool { !away.isEmpty && away.hasPrefix("https://") && url.absoluteString.hasPrefix(away + "/ollama/") }
    static func owns(_ url: URL) -> Bool { url.absoluteString.hasPrefix(home + "/ollama/") || isAway(url) }
    /// Each address gets only its own token: the home token never goes through Cloudflare.
    static func token(for url: URL) -> String? { isAway(url) ? awayToken() : token() }

    /// Reads an address pasted from the email (or a full link with #t=token). Only Cloudflare tunnel addresses are
    /// accepted, because the away token is sent to whatever is saved here.
    static func pasted(_ text: String) -> (url: String, token: String?)? {
        guard let parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), parts.scheme == "https",
              parts.user == nil, parts.password == nil, parts.port == nil, let host = parts.host?.lowercased(), host.hasSuffix(".trycloudflare.com") else { return nil }
        let key = parts.fragment.flatMap { $0.hasPrefix("t=") ? String($0.dropFirst(2)) : nil }
        return ("https://" + host, key?.isEmpty == false ? key : nil)
    }

    /// At home: remember where the tunnel is. Away: switch to it. Returns without changes when neither applies.
    static func choose() async {
        func get(_ path: String, token: String?) async -> [String: Any]? {
            guard let url = URL(string: home + path) else { return nil }
            // With a Cloudflare address to fall back on, do not keep you waiting for home.
            var request = URLRequest(url: url, timeoutInterval: away.isEmpty ? 6 : 2.5)
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard await get("/api/ping", token: nil) != nil else { usingAway = !away.isEmpty; return }
        usingAway = false
        guard let found = await get("/api/away", token: token()), let url = found["url"] as? String, let key = found["token"] as? String,
              url.hasPrefix("https://"), !key.isEmpty else { return }
        if key != awayToken() { try? KeyVault.save(key, account: "away-token") }
        UserDefaults.standard.set(url, forKey: "away.url")
    }
}
