import Foundation

/// The app's neutral identifiers, and a one-time bridge from the identifiers older builds used,
/// so keys and settings saved by an older build keep working.
enum AppIdentity {
    static let bundleID = "app.monoclone.MonoClone"
    static let keychainService = bundleID
    /// Older builds stored keys and settings under this id. It is only ever read.
    static let legacyID = "com.jonathan.monoclone"

    /// Copies settings from the older preferences domain once; values already set here win.
    static func migrateDefaultsOnce(_ defaults: UserDefaults = .standard) {
        let marker = "identity.migrated.v1"
        guard !defaults.bool(forKey: marker) else { return }
        defer { defaults.set(true, forKey: marker) }
        guard Bundle.main.bundleIdentifier != legacyID,
              let old = defaults.persistentDomain(forName: legacyID) else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    }
}

/// Your own server details, read from a file kept outside the repository:
/// `~/.config/monoclone/server.env` (see `.env.example`). Nothing personal is built into the app.
enum LocalServerConfig {
    static var file: URL { URL(fileURLWithPath: NSHomeDirectory() + "/.config/monoclone/server.env") }

    /// KEY=value lines; blank lines and `#` comments are skipped, surrounding quotes are removed.
    static func parse(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let q = value.first, q == value.last, q == "\"" || q == "'" { value = String(value.dropFirst().dropLast()) }
            if !key.isEmpty { out[key] = value }
        }
        return out
    }

    static func values(_ url: URL? = nil) -> [String: String] {
        (try? String(contentsOf: url ?? file, encoding: .utf8)).map(parse) ?? [:]
    }

    static let placeholderURL = "http://your-server.local:8787"

    /// The server address used until one is typed into Settings.
    static func defaultURL(_ values: [String: String] = values()) -> String {
        if let url = values["MONOCLONE_SERVER_URL"], !url.isEmpty { return url }
        guard let host = values["MONOCLONE_SERVER_HOST"], !host.isEmpty else { return placeholderURL }
        return "http://\(host):\(values["MONOCLONE_SERVER_PORT"] ?? "8787")"
    }

    /// The server user's home folder, where project copies are kept.
    static func serverHome(_ values: [String: String] = values()) -> String {
        if let home = values["MONOCLONE_SERVER_HOME"], home.hasPrefix("/") { return home.hasSuffix("/") ? String(home.dropLast()) : home }
        if let user = values["MONOCLONE_SERVER_USER"], !user.isEmpty { return "/home/" + user }
        return "/home/user"
    }
}
