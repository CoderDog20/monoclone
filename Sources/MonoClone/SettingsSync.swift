import Foundation

/// The choices that follow you between this Mac and the phone: model, effort, permission, thinking,
/// local model settings. Each is merged on its own against what both sides last agreed on.
/// Values travel in the server's spelling and are compared as JSON text.
enum SettingsSync {
    static let baseKey = "sync.baseSettings"
    /// Local model settings the Mac has no control for but still sends to the model.
    static let extraOptionsKey = "sync.localOptions"
    static let names = ["model", "effort", "permission", "think", "options"]

    /// What to do with one setting. `push` goes to the server, `adopt` is applied here.
    static func settle(base: String?, local: String?, server: String?) -> (push: String?, adopt: String?) {
        // The server has no value yet (or is older and dropped it): offer ours.
        guard let server else { return (local, nil) }
        guard let base else { return (nil, server) }
        if let local, local != base { return (local == server ? nil : local, nil) }
        if server != local { return (nil, server) }
        return (nil, nil)
    }

    static func text(_ value: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: .sortedKeys) else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func value(_ text: String) -> Any? { ((try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any])?.first }

    static func effortName(_ effort: Effort) -> String { effort == .xhigh ? "xhigh" : effort.rawValue.lowercased() }
    static func effort(_ name: String) -> Effort? { Effort.allCases.first { effortName($0) == name } }
    static func permission(_ name: String) -> Permission? { Permission.allCases.first { String(describing: $0) == name } }

    static func localOptions(_ defaults: UserDefaults = .standard) -> [String: Double] {
        var out = (defaults.dictionary(forKey: extraOptionsKey) as? [String: Double]) ?? [:]
        if let context = defaults.object(forKey: Pref.ollamaContext) as? Int { out["num_ctx"] = Double(context) }
        if let penalty = defaults.object(forKey: Pref.ollamaRepeatPenalty) as? Double { out["repeat_penalty"] = penalty }
        if let think = defaults.object(forKey: Pref.thinkBudget) as? Int { out["think_budget"] = Double(think) }
        if let answer = defaults.object(forKey: Pref.answerLimit) as? Int { out["answer_limit"] = Double(answer) }
        return out
    }

    static func apply(options: [String: Double], to defaults: UserDefaults = .standard) {
        var extra = options
        // A phone can ask for more context than this Mac's memory takes.
        if let context = extra.removeValue(forKey: "num_ctx") { defaults.set(min(Int(context), 32768), forKey: Pref.ollamaContext) }
        else { defaults.removeObject(forKey: Pref.ollamaContext) }
        if let penalty = extra.removeValue(forKey: "repeat_penalty") { defaults.set(penalty, forKey: Pref.ollamaRepeatPenalty) }
        else { defaults.removeObject(forKey: Pref.ollamaRepeatPenalty) }
        if let think = extra.removeValue(forKey: "think_budget") { defaults.set(Int(think), forKey: Pref.thinkBudget) }
        else { defaults.removeObject(forKey: Pref.thinkBudget) }
        if let answer = extra.removeValue(forKey: "answer_limit") { defaults.set(Int(answer), forKey: Pref.answerLimit) }
        else { defaults.removeObject(forKey: Pref.answerLimit) }
        defaults.set(extra, forKey: extraOptionsKey)
    }
}

extension Store {
    @MainActor func settingValue(_ name: String) -> Any? {
        let defaults = UserDefaults.standard
        switch name {
        case "model":
            // The default model (Sonnet 5.5) is a real choice too. Returning nil for it made a pick of Sonnet
            // look like "no value", so the next sync adopted the old GPT value from the server.
            return ["provider": SyncCodec.slugs[model.provider] ?? "claude", "id": RemoteOllama.plain(model.id), "name": RemoteOllama.plain(model.name)]
        case "effort": return SettingsSync.effortName(effort)
        case "permission": return String(describing: permission)
        case "think": return defaults.object(forKey: LocalThinking.key) == nil ? nil : defaults.bool(forKey: LocalThinking.key)
        case "options": let found = SettingsSync.localOptions(); return found.isEmpty && defaults.object(forKey: SettingsSync.extraOptionsKey) == nil ? nil : found
        default: return nil
        }
    }

    @MainActor func applySetting(_ name: String, _ value: Any) {
        let defaults = UserDefaults.standard
        switch name {
        case "model":
            guard let found = value as? [String: String], let slug = found["provider"], let provider = SyncCodec.provider(slug), let id = found["id"] else { return }
            if model.provider == provider && RemoteOllama.plain(model.id) == id { return }
            // The phone runs local models on your server, so take that copy when this Mac lists both.
            let matches = models.filter { $0.provider == provider && RemoteOllama.plain($0.id) == id }
            if let pick = matches.first(where: { RemoteOllama.isRemote($0.id) }) ?? matches.first { model = pick }
        case "effort": if let found = (value as? String).flatMap(SettingsSync.effort) { effort = found }
        case "permission":
            // Full access is never switched on from another device; choose it here.
            if let found = (value as? String).flatMap(SettingsSync.permission), found != .full { adoptSyncedPermission(found) }
        case "think": if let on = value as? Bool { defaults.set(on, forKey: LocalThinking.key) }
        case "options": if let found = value as? [String: NSNumber] { SettingsSync.apply(options: found.mapValues(\.doubleValue)) }
        default: break
        }
    }

    /// Returns the settings to send, after applying the ones that changed elsewhere.
    @MainActor func mergeSettings(server: [String: Any]) -> (push: [String: Any], base: [String: String]) {
        var base = (UserDefaults.standard.dictionary(forKey: SettingsSync.baseKey) as? [String: String]) ?? [:]
        var push: [String: Any] = [:]
        // Right after launch the Mac holds its start-up defaults, not a choice you made, so they must not win.
        let starting = !settingsSettled
        settingsSettled = true
        for name in SettingsSync.names {
            if name == "permission", model.provider == .openrouter || explicitPermission == .full { continue }
            let local = settingValue(name).flatMap(SettingsSync.text)
            if starting, name == "model", modelPickedBeforeSettingsSync {
                if let value = settingValue(name) { push[name] = value }
                base[name] = local
                continue
            }
            if starting, base[name] != nil, server[name] != nil { base[name] = local }
            let action = SettingsSync.settle(base: base[name], local: local, server: server[name].flatMap(SettingsSync.text))
            if let text = action.push, let value = SettingsSync.value(text) { push[name] = value }
            if let text = action.adopt, let value = SettingsSync.value(text) { applySetting(name, value) }
            // What this Mac holds now, so only a later change made here is sent.
            if let now = settingValue(name).flatMap(SettingsSync.text) { base[name] = now }
        }
        return (push, base)
    }
}
