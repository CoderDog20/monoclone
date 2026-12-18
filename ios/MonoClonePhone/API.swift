import Foundation
import Security

enum Keychain {
    static func read(_ account: String) -> String {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.monoclone.MonoClonePhone", kSecAttrAccount as String: account,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
        return String(data: d, encoding: .utf8) ?? ""
    }
    static func save(_ value: String, account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app.monoclone.MonoClonePhone", kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard !value.isEmpty else { return }
        var item = q; item[kSecValueData as String] = Data(value.utf8); item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }
}

struct APIError: LocalizedError {
    var errorDescription: String?
    var statusCode: Int? = nil
}

/// Thin client for the MonoClone server. The token lives only in the Keychain.
final class API {
    static let defaultBase = "http://your-server.local:8787"
    var base: String { UserDefaults.standard.string(forKey: "serverURL") ?? Self.defaultBase }
    var token: String { Keychain.read("token") }
    var configured: Bool { !token.isEmpty }

    private func make(_ path: String, _ method: String, _ body: Data?, timeout: TimeInterval) throws -> URLRequest {
        guard let url = URL(string: base.trimmingCharacters(in: .whitespaces) + path) else { throw APIError(errorDescription: "Bad server address.") }
        var r = URLRequest(url: url, timeoutInterval: timeout); r.httpMethod = method
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body { r.httpBody = body; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }
    @discardableResult func send(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 20) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(for: make(path, method, body, timeout: timeout))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw APIError(errorDescription: "The server rejected the token.") }
        if code == 409 { throw APIError(errorDescription: "running", statusCode: 409) }
        guard (200..<300).contains(code) else {
            // A refusal such as "Type what the picture should show." is worth showing as it is.
            let said = code == 400 || code == 413 ? (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String : nil
            throw APIError(errorDescription: said ?? "Server answered \(code).", statusCode: code)
        }
        return data
    }
    func get<T: Decodable>(_ path: String, as: T.Type = T.self, timeout: TimeInterval = 20) async throws -> T {
        try JSONDecoder().decode(T.self, from: await send(path, timeout: timeout))
    }
    func put<T: Encodable>(_ path: String, _ value: T) async throws -> [String: Any] {
        let data = try await send(path, method: "PUT", body: JSONEncoder().encode(value))
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }
    /// Uploads a picture so your server can show it to the model and the other devices.
    func putImage(_ name: String, _ data: Data) async throws {
        guard let url = URL(string: base.trimmingCharacters(in: .whitespaces) + "/api/images/file/" + name) else { throw APIError(errorDescription: "Bad server address.") }
        var r = URLRequest(url: url, timeoutInterval: 90); r.httpMethod = "PUT"
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, resp) = try await URLSession.shared.upload(for: r, from: data)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw APIError(errorDescription: code == 413 ? "That picture is too large." : "Upload failed (\(code)).") }
    }
    func ping(base: String, token: String) async -> Bool {
        guard let url = URL(string: base + "/api/ping") else { return false }
        var r = URLRequest(url: url, timeoutInterval: 8); r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        guard let (d, _) = try? await URLSession.shared.data(for: r), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return j["authed"] as? Bool == true
    }

    /// Server-sent events. Calls `onEvent` for every `data:` line until the stream ends.
    @MainActor func stream(_ path: String, method: String = "GET", body: Data? = nil, onEvent: ([String: Any]) -> Void) async throws {
        let (bytes, resp) = try await URLSession.shared.bytes(for: make(path, method, body, timeout: 60))
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 409 { throw APIError(errorDescription: "This chat is already running.") }
        guard code == 200 else { throw APIError(errorDescription: code == 401 ? "The server rejected the token." : "Server answered \(code).") }
        for try await line in bytes.lines where line.hasPrefix("data:") {
            if let d = line.dropFirst(5).data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { onEvent(j) }
        }
    }
}
