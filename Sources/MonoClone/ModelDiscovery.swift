import Foundation

/// Discovers models from metadata already cached by the installed Codex CLI.
/// This never opens auth.json or config.toml and never starts a provider request.
enum ModelDiscovery {
    static func codexModels(cacheURL: URL? = nil) async -> [ModelOption] {
        let records = await cachedCodexRecords(at: cacheURL)
        return modelOptions(from: records)
    }

    /// Empty means the cache does not describe this model's supported efforts.
    /// Strings are retained verbatim because Codex may add levels before this app updates.
    static func codexReasoningEfforts(for modelID: String, cacheURL: URL? = nil) async -> [String] {
        let records = await cachedCodexRecords(at: cacheURL)
        guard let model = records.first(where: { $0.identifier == modelID && $0.isVisible }) else { return [] }
        var seen = Set<String>()
        return (model.supportedReasoningLevels ?? []).compactMap { level in
            guard let effort = level.effort?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !effort.isEmpty, seen.insert(effort).inserted else { return nil }
            return effort
        }
    }

    static func codexDefaultReasoningEffort(for modelID: String, cacheURL: URL? = nil) async -> String? {
        let records = await cachedCodexRecords(at: cacheURL)
        return records.first(where: { $0.identifier == modelID && $0.isVisible })?.defaultReasoningLevel
    }

    /// Pure parser used by cache readers and offline validation.
    static func parseCodexModels(_ data: Data) -> [ModelOption] {
        guard let cache = try? JSONDecoder().decode(CachedCodexCatalog.self, from: data) else { return [] }
        return modelOptions(from: cache.models)
    }

    private static func modelOptions(from records: [CachedCodexModel]) -> [ModelOption] {
        var result: [ModelOption] = [], seen = Set<String>()
        let visible = records.enumerated().filter { $0.element.isVisible }
            .sorted { lhs, rhs in
                let left = lhs.element.priority ?? Int.max
                let right = rhs.element.priority ?? Int.max
                return left == right ? lhs.offset < rhs.offset : left < right
            }
        for entry in visible {
            let record = entry.element
            guard let identifier = record.identifier, !identifier.isEmpty,
                  seen.insert(identifier).inserted else { continue }
            let name = record.displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = name.flatMap { $0.isEmpty ? nil : $0 } ?? identifier
            result.append(ModelOption(id: identifier, name: displayName, provider: .codex))
        }
        return result
    }

    private static func cachedCodexRecords(at override: URL?) async -> [CachedCodexModel] {
        let url = override ?? defaultCacheURL
        return await Task.detached(priority: .utility) {
            // Read only the known model metadata file, and fail quietly if it is absent,
            // oversized, partially written or uses a newer incompatible format.
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize, size > 0, size < 8_000_000,
                  let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let cache = try? JSONDecoder().decode(CachedCodexCatalog.self, from: data) else { return [] }
            return cache.models
        }.value
    }

    private static var defaultCacheURL: URL {
        let configured = ProcessInfo.processInfo.environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let directory: URL
        if let configured, !configured.isEmpty {
            directory = URL(fileURLWithPath: (configured as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        }
        return directory.appendingPathComponent("models_cache.json", isDirectory: false)
    }
}

// Decode only model-selection metadata. Account identity and other cache fields are ignored.
private struct CachedCodexCatalog: Decodable, Sendable {
    let models: [CachedCodexModel]
}

private struct CachedCodexModel: Decodable, Sendable {
    let slug: String?
    let id: String?
    let displayName: String?
    let visibility: String?
    let priority: Int?
    let defaultReasoningLevel: String?
    let supportedReasoningLevels: [CachedReasoningLevel]?

    var identifier: String? {
        (slug ?? id)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var isVisible: Bool { visibility != "hide" && visibility != "hidden" }

    enum CodingKeys: String, CodingKey {
        case slug, id, visibility, priority
        case displayName = "display_name"
        case defaultReasoningLevel = "default_reasoning_level"
        case supportedReasoningLevels = "supported_reasoning_levels"
    }
}

private struct CachedReasoningLevel: Decodable, Sendable {
    let effort: String?
}
