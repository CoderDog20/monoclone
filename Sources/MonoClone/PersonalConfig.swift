import Foundation

/// MonoClone 2.0: everything a user can personalise lives in small JSON files under
/// `~/Library/Application Support/MonoClone/personalization/`, one file per area
/// ("appearance", "providers", "menus", ...). Nothing personal is compiled into the app.
/// The Customize settings page exports and imports all of them as one bundle.
enum PersonalConfig {
    /// Every area registers its file name here so export/import and "reset all" cover it.
    static let areas = ["appearance", "providers", "menus", "labels", "behavior"]

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MonoClone/personalization", isDirectory: true)
    }

    static func url(_ name: String) -> URL { directory.appendingPathComponent(name + ".json") }

    /// The saved value, or `fallback` when the file is missing or unreadable.
    static func load<T: Decodable>(_ name: String, fallback: @autoclosure () -> T) -> T {
        guard let data = try? Data(contentsOf: url(name)), let value = try? JSONDecoder().decode(T.self, from: data) else { return fallback() }
        return value
    }

    static func save<T: Encodable>(_ value: T, as name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }

    static func reset(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }

    /// All saved areas as one JSON object: {"appearance": {...}, "menus": {...}}.
    static func exportBundle() -> Data? {
        var bundle: [String: Any] = ["monoclone": 2]
        for name in areas {
            if let data = try? Data(contentsOf: url(name)), let object = try? JSONSerialization.jsonObject(with: data) { bundle[name] = object }
        }
        return try? JSONSerialization.data(withJSONObject: bundle, options: [.prettyPrinted, .sortedKeys])
    }

    /// Writes each known area from a bundle made by `exportBundle`. Returns the area names it restored.
    @discardableResult
    static func importBundle(_ data: Data) -> [String] {
        guard let bundle = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        var restored: [String] = []
        for name in areas {
            guard let object = bundle[name], let part = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else { continue }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if (try? part.write(to: url(name), options: .atomic)) != nil { restored.append(name) }
        }
        return restored
    }

    /// Posted after an import or reset so live views reload their area.
    static let didChange = Notification.Name("MonoClonePersonalConfigDidChange")
}
