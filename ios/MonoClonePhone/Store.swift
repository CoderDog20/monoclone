import SwiftUI

private struct SavedState: Codable {
    var chats: [String: Chat]; var dirty: [String]; var since: Int; var selected: String?
    var model: ModelRef; var effort: String; var perm: String?; var folder: String
    var prefs: Prefs; var catalog: Catalog; var usage: Usage
}

@MainActor final class Store: ObservableObject {
    let api = API()
    @Published var chats: [String: Chat] = [:]
    @Published var incognito: [String: Chat] = [:]
    private var history = ChatHistory()
    private func recorded(_ id: String) -> Bool {
        guard let c = chats[id] else { return false }
        return !c.archived && !c.incognito && !c.messages.isEmpty
    }
    @Published var selected: String? {
        didSet {
            guard !navigating else { return }
            if let oldValue, recorded(oldValue) { history.visit(oldValue) }
            if let selected, recorded(selected) { history.visit(selected) }
        }
    }
    func historyTarget(_ step: Int) -> Int? {
        guard let selected, recorded(selected) else { return nil }
        var snapshot = history
        snapshot.visit(selected)
        return snapshot.target(step, eligible: recorded)
    }
    func navigate(_ step: Int) {
        guard let selected, let position = historyTarget(step) else { return }
        history.visit(selected)
        let id = history.move(to: position)
        navigating = true
        defer { navigating = false }
        open(id)
    }
    private var navigating = false
    @Published var prefs = Prefs()
    @Published var catalog = Catalog()
    @Published var usage: Usage = [:]
    @Published var accountUsage: [AccountUsage] = []
    @Published var online = false
    @Published var running: Set<String> = []
    /// OpenRouter prepaid balance, read on your server.
    @Published var credits: Credits?
    /// Messages typed while a reply is still running. They are sent one by one when it ends.
    @Published var queue: [String: [String]] = [:]
    /// Live note from the server while a reply is running, such as a local model loading into memory.
    @Published var statusNote: [String: String] = [:]
    struct WriteApproval: Identifiable, Equatable {
        let id: String
        let path: String
        let content: String
        let title: String?
        var sending = false
        var failed = false
    }
    @Published var writeApprovals: [String: WriteApproval] = [:]
    @Published var toast = ""
    /// Persistent mode (same rules as the Mac): chats that keep going on their own until the user finishes them.
    static let persistentPrompt = "Keep going on the original request. Check your work, continue with the next unfinished step, and only if nothing remains, reply with just \"I'm done\" so persistent mode stops. Do not stop to ask for permission unless a decision is truly needed."
    static let persistentCap = 50
    @Published var persistentChats: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "chat.persistent") ?? [])
    var autoTurns: [String: Int] = [:]
    var persistentPending: [String: Task<Void, Never>] = [:]
    @Published var authed = false
    /// Why the phone is signed out, shown above the sign-in fields.
    @Published var signedOutReason: String?
    /// Set when a search hit is opened; the chat scrolls to that message once.
    @Published var scrollTarget: String?
    @Published var usageRefreshing = false
    @Published var usageStatus = ""
    /// First load and refreshes of the catalog, so a failure is not mistaken for an empty list.
    @Published var catalogLoading = false
    @Published var catalogFailed = false
    @Published var modelLookupFailed = false
    @Published private(set) var syncing = false
    @Published private var dirty: Set<String> = []
    @Published var prefsPending = UserDefaults.standard.bool(forKey: "prefs.dirty")
    /// Connected and nothing waiting, connected and working, connected with changes not yet uploaded, or offline.
    var syncStatus: String {
        guard online else { return "Offline" }
        if syncing || catalogLoading { return "Syncing" }
        if catalogFailed { return "Models not loaded" }
        if !dirty.isEmpty || prefsPending { return "Pending" }
        return "Synced"
    }
    @Published var model: ModelRef = .sonnet
    @Published var effort = "medium"
    @Published private var permissionOverride: Perm?
    @Published private var syncedPermission: Perm?
    var perm: Perm {
        get { permission(for: model) }
        set { permissionOverride = newValue }
    }
    /// Per lead chat: permission chosen by the user (new leads default to full) and leads whose persistent mode is switched off.
    @Published var leadPerms: [String: String] = (UserDefaults.standard.dictionary(forKey: "lead.perm") as? [String: String]) ?? [:]
    @Published var leadPersistentOff: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "lead.persistentOff") ?? [])
    func leadPerm(_ id: String) -> Perm { leadPerms[id].flatMap(Perm.init(rawValue:)) ?? .full }
    func setLeadPerm(_ id: String, _ p: Perm) { leadPerms[id] = p.rawValue; UserDefaults.standard.set(leadPerms, forKey: "lead.perm") }
    /// The permission shown in the menu for the open chat.
    var shownPerm: Perm { if let id = selected, isLeadChat(chat(id)) { return leadPerm(id) }; return perm }
    func choosePerm(_ p: Perm) { if let id = selected, isLeadChat(chat(id)) { setLeadPerm(id, p) } else { perm = p } }
    private func permission(for model: ModelRef) -> Perm {
        permissionOverride ?? (model.provider == .openrouter ? .full : syncedPermission ?? .auto)
    }
    @Published var folder = ""
    /// Worker agents per lead chat, read from the server's session JSON, and when each finished (first seen not running).
    @Published var workers: [String: [Worker]] = [:]
    var workerEnded: [String: Date] = [:]
    /// Lead chats whose worker list could not be refreshed on the last try.
    @Published var workersStale: Set<String> = []
    @Published var slash: [SlashItem] = []
    /// Project folders copied from the Mac to your server.
    @Published var mirrors: [MirrorFolder] = []
    /// Tokens per second of the local model's reply, per chat: live estimate while streaming, Ollama's own figure at the end.
    @Published var tps: [String: Double] = [:]
    private var tpsClock: [String: (start: Date, count: Int, shown: Date)] = [:]
    private func noteChunk(_ id: String) {
        let now = Date()
        var c = tpsClock[id] ?? (start: now, count: 0, shown: .distantPast)
        c.count += 1
        let elapsed = now.timeIntervalSince(c.start)
        if elapsed >= 0.4, now.timeIntervalSince(c.shown) >= 0.25 { tps[id] = Double(c.count - 1) / elapsed; c.shown = now }
        tpsClock[id] = c
    }
    private func noteStats(_ id: String, _ stats: String) {
        if let r = stats.range(of: #"(\d+(?:\.\d+)?) tok/s"#, options: .regularExpression), let v = Double(stats[r].replacingOccurrences(of: " tok/s", with: "")) { tps[id] = v }
    }
    private var since = 0
    private var prefsPushing = false
    private var manuallyPickedModel = false
    /// The open reply streams, and the ones being dropped on purpose so they reconnect.
    private var notificationBackgroundTask: UIBackgroundTaskIdentifier = .invalid

    func keepRepliesConnectedInBackground() {
        guard !running.isEmpty, notificationBackgroundTask == .invalid,
              UserDefaults.standard.bool(forKey: ReplyNotifications.key) else { return }
        notificationBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "MonoClone reply") {
            Task { @MainActor in self.endReplyBackgroundTask() }
        }
    }

    func endReplyBackgroundTask() {
        guard notificationBackgroundTask != .invalid else { return }
        let task = notificationBackgroundTask
        notificationBackgroundTask = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }

    private var streams: [String: Task<Void, Error>] = [:]
    private var restarting: Set<String> = []
    /// Goes up when you press Stop, so the connection that was open before then stops touching the chat.
    private var stops: [String: Int] = [:]

    private var stateURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }

    init() {
        authed = api.configured
        if let data = try? Data(contentsOf: stateURL), let s = try? JSONDecoder().decode(SavedState.self, from: data) {
            chats = s.chats; dirty = Set(s.dirty); since = s.since; selected = s.selected; model = s.model; effort = s.effort
            permissionOverride = s.perm.flatMap(Perm.init(rawValue:)); folder = s.folder; prefs = s.prefs; catalog = s.catalog; usage = s.usage
        }
    }

    func persist() {
        let kept = chats.filter { !$0.value.messages.isEmpty }
        let s = SavedState(chats: kept, dirty: Array(dirty.filter { chats[$0] == nil || kept[$0] != nil }), since: since, selected: kept[selected ?? ""] != nil ? selected : nil, model: model, effort: effort, perm: permissionOverride?.rawValue, folder: folder, prefs: prefs, catalog: catalog, usage: usage)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateURL, options: [.atomic, .completeFileProtectionUnlessOpen]) }
    }
    private var toastEvent = 0
    /// Each message has its own timer, so repeating the same words restarts the display instead of cutting it short.
    func say(_ t: String) { toastEvent += 1; let event = toastEvent; toast = t; Task { try? await Task.sleep(nanoseconds: 2_400_000_000); if toastEvent == event { toast = "" } } }

    // MARK: access
    func chat(_ id: String) -> Chat? { chats[id] ?? incognito[id] }
    var current: Chat? { selected.flatMap(chat) }
    var visible: [Chat] { (Array(chats.values) + Array(incognito.values)).filter { !$0.archived && !$0.messages.isEmpty }.sorted { $0.updated > $1.updated } }
    var levels: [String] {
        let supported = catalog.codex.first(where: { $0.id == model.id })?.reasoningEfforts
        return EffortName.levels(for: model.provider, codex: (supported ?? catalog.codexLevels).filter { $0 != "persistent" })
    }
    func isEnabled(_ m: ModelRef) -> Bool { m.provider == .claude || m.provider == .codex || prefs.enabled.contains(m.key) }
    /// Cloud models added by id that the server's catalog does not list.
    var customCloud: [ModelRef] {
        let known = Set(catalog.openrouter.map(\.key))
        return prefs.enabled.filter { $0.hasPrefix("openrouter:") && !known.contains($0) }.map { let id = String($0.dropFirst(11)); return ModelRef(id: id, name: id, provider: .openrouter) }
    }
    func isFav(_ m: ModelRef) -> Bool { prefs.favorites.contains(m.key) }

    func mutate(_ id: String, touch: Bool = false, _ body: (inout Chat) -> Void) {
        if var c = chats[id] { body(&c); if touch { c.updated = now(); dirty.insert(id) }; chats[id] = c }
        else if var c = incognito[id] { body(&c); incognito[id] = c }
    }
    private func now() -> Int { Int(Date().timeIntervalSince1970 * 1000) }

    // MARK: sign-in and metadata
    func connect(url: String, token: String) async -> Bool {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard await api.ping(base: u, token: t) else { return false }
        UserDefaults.standard.set(u, forKey: "serverURL"); Keychain.save(t, account: "token")
        authed = true; signedOutReason = nil; await loadMeta(); await sync(); return true
    }
    /// A new address is only kept after the saved token works there, so a typo cannot replace a working one.
    func changeAddress(_ url: String) async -> String {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let parsed = URL(string: u), parsed.host != nil, ["http", "https"].contains(parsed.scheme ?? "") else { return "That address is not valid. Use http://host:port." }
        guard api.configured else { return "Paste a token to connect." }
        guard await api.ping(base: u, token: api.token) else { return "Not saved. That address was unreachable or the saved token was rejected there. The old address is kept." }
        UserDefaults.standard.set(u, forKey: "serverURL"); await loadMeta()
        return "Address saved and reachable."
    }
    func signOut() { Keychain.save("", account: "token"); authed = false; online = false; signedOutReason = nil }

    /// System prompts, stars and ticks changed on another device, checked every few seconds while the app is open.
    func refreshPrefs() async {
        guard authed else { return }
        // A change made while your server was out of reach goes up before anything comes down.
        if UserDefaults.standard.bool(forKey: "prefs.dirty") { await pushPrefs(); if UserDefaults.standard.bool(forKey: "prefs.dirty") { return } }
        guard let data = try? await api.send("/api/prefs", timeout: 8), let p = try? JSONDecoder().decode(Prefs.self, from: data) else { return }
        if p != prefs { prefs = p }
        await syncSettings((try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["settings"] as? [String: Any] ?? [:])
    }

    // MARK: settings shared with the Mac (model, effort, permission, thinking, local settings)
    private func settingValue(_ name: String) -> Any? {
        let d = UserDefaults.standard
        switch name {
        case "model": return ["provider": model.provider.rawValue, "id": model.id, "name": model.name]
        case "effort": return effort
        case "permission": return permissionOverride?.rawValue
        case "think": return d.object(forKey: "ollama.think") == nil ? nil : d.bool(forKey: "ollama.think")
        case "options": return d.data(forKey: LocalOptions.key).map { LocalOptions.decode($0) }
        default: return nil
        }
    }
    private func applySetting(_ name: String, _ value: Any) {
        let d = UserDefaults.standard
        switch name {
        case "model":
            guard let found = value as? [String: String], let id = found["id"], let provider = found["provider"].flatMap(Prov.init) else { return }
            if let known = catalog.all.first(where: { $0.provider == provider && $0.id == id }) { model = known }
            // A local model only the Mac has cannot run from here.
            else if provider != .ollama { model = ModelRef(id: id, name: found["name"] ?? id, provider: provider) }
        case "effort": if let v = value as? String { effort = v }
        // Full access is never switched on from another device; choose it here.
        case "permission": if let v = (value as? String).flatMap(Perm.init), v != .full { syncedPermission = v }
        case "think": if let v = value as? Bool { d.set(v, forKey: "ollama.think") }
        case "options": if let v = value as? [String: NSNumber] { d.set(LocalOptions.encode(v.mapValues(\.doubleValue)), forKey: LocalOptions.key) }
        default: break
        }
    }
    /// Each setting is merged on its own against what both sides last agreed on (same rule as SettingsSync on the Mac).
    private func syncSettings(_ server: [String: Any]) async {
        func text(_ v: Any) -> String? { (try? JSONSerialization.data(withJSONObject: [v], options: .sortedKeys)).flatMap { String(data: $0, encoding: .utf8) } }
        var base = (UserDefaults.standard.dictionary(forKey: "sync.baseSettings") as? [String: String]) ?? [:]
        var push: [String: Any] = [:], changed = false
        for name in ["model", "effort", "permission", "think", "options"] {
            let local = settingValue(name).flatMap(text), theirs = server[name].flatMap(text)
            // A fresh install takes what is already saved; otherwise a change made here wins.
            let changedHere = (name == "model" && manuallyPickedModel) || theirs == nil || (base[name] != nil && local != nil && local != base[name])
            if changedHere { if local != theirs, let v = settingValue(name) { push[name] = v } }
            else if theirs != nil && theirs != local, let v = server[name] { applySetting(name, v); changed = true }
            if let now = settingValue(name).flatMap(text) { base[name] = now }
        }
        if !push.isEmpty {
            guard let body = try? JSONSerialization.data(withJSONObject: ["settings": push]),
                  (try? await api.send("/api/prefs", method: "PUT", body: body, timeout: 8)) != nil else { return }  // try again next round
        }
        manuallyPickedModel = false
        UserDefaults.standard.set(base, forKey: "sync.baseSettings")
        if changed { persist() }
    }

    func loadMeta() async {
        guard authed else { return }
        catalogLoading = true; defer { catalogLoading = false }
        // Changes made offline go up first, then anything still waiting is kept on top of the server copy.
        if UserDefaults.standard.bool(forKey: "prefs.dirty") { await pushPrefs() }
        var gotPrefs = false
        if let p: Prefs = try? await api.get("/api/prefs") {
            gotPrefs = true
            prefs = mergedPrefs(server: p); if folder.isEmpty { folder = prefs.folders.first ?? "" }
        }
        if var c: Catalog = try? await api.get("/api/models", timeout: 40) {
            c.codex.removeAll { $0.id == "default" }
            catalog = c; online = true; catalogFailed = false
            retireCodexDefault()
        } else {
            // Cached rows stay on screen; the pickers say they may be out of date and offer Retry.
            catalogFailed = true
            if !gotPrefs { online = false }
        }
        if let u: Usage = try? await api.get("/api/usage") { usage = u }
        if let f: FolderList = try? await api.get("/api/folders") { mirrors = f.mirrors }
        let q = folder.isEmpty ? "" : "?folder=" + (folder.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
        if let s: [SlashItem] = try? await api.get("/api/slash" + q) { slash = s }
        persist()
    }

    /// The server copy, except for fields still waiting to be uploaded from this phone.
    private func mergedPrefs(server: Prefs) -> Prefs {
        let waiting = Set(UserDefaults.standard.stringArray(forKey: "prefs.dirtyFields") ?? [])
        guard UserDefaults.standard.bool(forKey: "prefs.dirty"), !waiting.isEmpty else { return server }
        var out = server
        if waiting.contains("folders") { out.folders = prefs.folders }
        if waiting.contains("prompts") { out.prompts = prefs.prompts }
        if waiting.contains("enabled") { out.enabled = prefs.enabled }
        if waiting.contains("favorites") { out.favorites = prefs.favorites }
        if waiting.contains("projects") { out.projects = prefs.projects }
        return out
    }

    /// "Codex default" is no longer offered. Chats and the picker that used it move to the newest GPT model.
    private func retireCodexDefault() {
        guard let newest = catalog.codex.first else { return }
        if model.provider == .codex && model.id == "default" { model = newest }
        for (id, c) in chats where c.model.provider == .codex && c.model.id == "default" { mutate(id) { $0.model = newest } }
    }

    /// Snapshot comparison protects edits made while a sync request is suspended.
    private static func sameSyncChat(_ lhs: Chat?, _ rhs: Chat?) -> Bool {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(lhs)) == (try? encoder.encode(rhs))
    }

    // MARK: sync (newest save wins per chat)
    func sync() async {
        guard authed, !syncing else { return }
        syncing = true; defer { syncing = false }
        do {
            let list: MetaList = try await api.get("/api/sessions?since=0", timeout: 10)
            if !online { online = true }
            var changed = !dirty.isEmpty
            for m in list.sessions {
                if m.deleted == true { if chats[m.id] != nil { changed = true; chats[m.id] = nil; dirty.remove(m.id); if selected == m.id { selected = nil } }; continue }
                if running.contains(m.id) || dirty.contains(m.id) { continue }
                if m.working == true {
                    if let full: Chat = try? await api.get("/api/sessions/" + m.id), full.working,
                       !running.contains(m.id), !dirty.contains(m.id) {
                        chats[m.id] = full; changed = true
                        if selected == m.id { Task { await consume(m.id, path: "/api/jobs/\(m.id)/stream?from=0", resetReply: true) } }
                    }
                    continue
                }
                let before = chats[m.id]
                if (before?.updated ?? -1) < m.updated, let full: Chat = try? await api.get("/api/sessions/" + m.id),
                   !running.contains(m.id), !dirty.contains(m.id), Self.sameSyncChat(chats[m.id], before) {
                    chats[m.id] = full; changed = true
                }
            }
            since = max(since, list.now - 5000)
            for id in dirty where !running.contains(id) {
                if chats[id]?.messages.isEmpty == true { dirty.remove(id); continue }
                if let c = chats[id] {
                    let r = try await api.put("/api/sessions/" + id, c)
                    guard !running.contains(id), Self.sameSyncChat(chats[id], c) else { continue }
                    if r["kept"] as? String == "server" {
                        let full: Chat = try await api.get("/api/sessions/" + id)
                        guard !running.contains(id), Self.sameSyncChat(chats[id], c) else { continue }
                        chats[id] = full
                    } else if let kept = r["kept"] as? String, kept != "client" { continue }
                } else {
                    try await api.send("/api/sessions/" + id, method: "DELETE")
                    guard chats[id] == nil else { continue }
                }
                dirty.remove(id)
            }
            // This runs every few seconds, so only write to storage when something moved.
            if changed { persist() }
        } catch {
            if (error as? APIError)?.errorDescription == "The server rejected the token." { authed = false; signedOutReason = "The server rejected this phone's token. It may have been reset. Paste a current token to continue. Your chats are still on this phone." }
            online = false
        }
    }

    // MARK: chats
    /// Incognito uses the abliterated Qwen3 8B when your server has it (same as the Mac); leaving incognito brings the old model back.
    private var beforeIncognito: ModelRef?
    private func incognitoModel(_ inc: Bool) {
        let leaving = current?.incognito == true
        if inc, let m = catalog.ollama.first(where: { let n = $0.id.lowercased(); return n.contains("qwen3") && n.contains("8b") && n.contains("ablit") }) {
            if !leaving { beforeIncognito = model }
            model = m
        } else if !inc, leaving, let back = beforeIncognito { model = back; beforeIncognito = nil }
    }
    @discardableResult func newChat(incognito inc: Bool = false) -> String {
        incognitoModel(inc)
        if let blank = (Array(chats.values) + Array(incognito.values)).first(where: { $0.messages.isEmpty && $0.incognito == inc && !leadChatIDs.contains($0.id) }) {
            mutate(blank.id) { $0.model = model; $0.folder = folder }; selected = blank.id; return blank.id
        }
        var c = Chat(); c.model = model; c.folder = folder; c.incognito = inc
        if inc { incognito[c.id] = c } else { chats[c.id] = c }
        selected = c.id; persist(); return c.id
    }
    func open(_ id: String) {
        selected = id
        if let c = chat(id), !c.messages.isEmpty { model = c.model; if !levels.contains(effort) { effort = levels.contains("medium") ? "medium" : (levels.first ?? "medium") } }
        for (k, c) in chats where c.messages.isEmpty && k != id && !leadChatIDs.contains(k) { chats[k] = nil; dirty.remove(k) }
        for (k, c) in incognito where c.messages.isEmpty && k != id { incognito[k] = nil }
        persist()
    }
    func rename(_ id: String, _ t: String) { mutate(id, touch: true) { $0.title = t }; persist(); Task { await sync() } }
    var archived: [Chat] { chats.values.filter { $0.archived && !$0.messages.isEmpty }.sorted { $0.updated > $1.updated } }
    func unarchive(_ id: String) { mutate(id, touch: true) { $0.archived = false }; persist(); Task { await sync() } }
    func archive(_ id: String) { mutate(id, touch: true) { $0.archived = true }; if selected == id { selected = nil }; persist(); Task { await sync() } }
    func delete(_ id: String) {
        finishPersistent(id, quiet: true)
        if incognito[id] != nil { incognito[id] = nil } else { chats[id] = nil; dirty.insert(id) }
        if selected == id { selected = nil }; persist(); Task { await sync() }
    }
    func pick(_ m: ModelRef) {
        manuallyPickedModel = true
        model = m
        if let id = selected { mutate(id, touch: true) { $0.model = m } }
        if !levels.contains(effort) { effort = levels.contains("medium") ? "medium" : (levels.first ?? "medium") }
        persist()
    }

    // MARK: running agents
    private var planning: Bool { catalog.planMode && UserDefaults.standard.bool(forKey: "chat.planMode") }
    private func requestPermission(for model: ModelRef, chat: String? = nil) -> Perm {
        if planning { return .readOnly }
        if let chat, isLeadChat(self.chat(chat)) { return leadPerm(chat) }
        return permission(for: model)
    }

    /// False when nothing was sent (empty text or signed out), so the caller keeps the text in the box.
    @discardableResult
    func send(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        guard authed else { say("Sign in under Settings to send"); return false }
        let id = selected.flatMap { chat($0) != nil ? $0 : nil } ?? newChat()
        let word = t.lowercased()
        if Persistent.isFinish(word), persistentOn(id) { finishPersistent(id); return true }
        persistentPending[id]?.cancel(); persistentPending[id] = nil
        if running.contains(id) {
            queue[id, default: []].append(t)
            // Offer it to the running reply, which reads it after its current tool call. If it cannot, it waits its turn.
            if queue[id]?.count == 1, let m = try? JSONEncoder().encode(model), let o = try? JSONSerialization.jsonObject(with: m),
               let body = try? JSONSerialization.data(withJSONObject: ["sessionId": id, "text": t, "model": o, "permission": requestPermission(for: model, chat: id).rawValue]) {
                Task { _ = try? await api.send("/api/steer", method: "POST", body: body, timeout: 8) }
            }
            return true
        }
        start(id, t)
        return true
    }
    /// Takes a waiting message back. The server is told to drop it too; if the agent already read it, it comes back into the list.
    /// An older server has no such call (404), and then the message is only removed here, as before.
    func unqueue(_ id: String, _ i: Int) {
        guard let words = queue[id], words.indices.contains(i) else { return }
        let text = words[i]
        queue[id]?.remove(at: i)
        guard let body = try? JSONSerialization.data(withJSONObject: ["sessionId": id, "text": text]) else { return }
        Task {
            guard let data = try? await api.send("/api/steer/cancel", method: "POST", body: body, timeout: 8),
                  let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any], answer["ok"] as? Bool == false else { return }
            // Already inside the running reply: it cannot be taken back, so it stays listed until it shows up in the chat.
            if running.contains(id) { queue[id, default: []].insert(text, at: min(i, queue[id]?.count ?? 0)); say("The agent already read that message.") }
        }
    }

    private func start(_ id: String, _ t: String) {
        if model.provider == .ollama { tps[id] = nil; tpsClock[id] = nil }
        mutate(id, touch: true) { c in
            c.model = model; if c.folder.isEmpty { c.folder = folder }
            c.messages.append(Msg(role: "user", text: t)); c.messages.append(Msg(role: "agent", text: "", done: false))
            if c.messages.count == 2, !isLeadChat(c) { c.title = Self.title(from: t) }
        }
        guard let c = chat(id) else { return }
        let lead = isLeadChat(c)
        var body: [String: Any] = ["sessionId": id, "prompt": t, "folder": c.folder, "title": c.title, "effort": effort, "permission": requestPermission(for: c.model, chat: id).rawValue, "planMode": planning, "canApprove": true, "incognito": c.incognito, "think": thinkRequest(for: c.model),
            "client": "phone", "projectId": c.projectId.map { $0 as Any } ?? NSNull()]
        if catalog.webSearch, !lead, let enabled = UserDefaults.standard.object(forKey: "chat.webSearch") as? Bool {
            body["webSearch"] = enabled
        }
        if lead { body["autoroute"] = true }  // project lead chats are routed on the server
        if c.model.provider == .ollama { let o = LocalOptions.request(); if !o.isEmpty { body["options"] = o } }
        if let m = try? JSONEncoder().encode(c.model), let o = try? JSONSerialization.jsonObject(with: m) { body["model"] = o }
        if c.incognito, let s = try? JSONEncoder().encode(Chat.trimmed(c)), let o = try? JSONSerialization.jsonObject(with: s) { body["session"] = o }
        let data = try? JSONSerialization.data(withJSONObject: body)
        persist()
        Task { await consume(id, path: "/api/chat", method: "POST", body: data, resetReply: false) }
    }

    func keepGoing(_ id: String) {
        guard authed, !running.contains(id), let c = chats[id], !c.working,
              let last = c.messages.last, last.done, let next = last.continuation,
              let body = try? JSONSerialization.data(withJSONObject: [
                "sessionId": id, "continueReply": last.id, "effort": effort, "permission": requestPermission(for: c.model, chat: id).rawValue, "planMode": planning, "canApprove": true
              ]) else { return }
        // Show the model that will answer right away, not the one that ran out.
        if let routed = next.model { mutate(id) { $0.model = routed } }
        Task { await consume(id, path: "/api/chat", method: "POST", body: body, resetReply: false) }
    }

    /// Called when the app comes back to the front. iOS freezes the app while it is away, so an open
    /// stream may be dead without saying so, and a chat can be left waiting with nothing connected.
    /// Picks a dropped reply back up on request, from the interrupted row's Reconnect button.
    func reconnect(_ id: String) {
        guard !running.contains(id) else { return }
        Task { await consume(id, path: "/api/jobs/\(id)/stream?from=0", resetReply: true) }
    }

    func resume() {
        for (id, task) in streams { restarting.insert(id); task.cancel() }
        for c in Array(chats.values) + Array(incognito.values) where !running.contains(c.id) {
            if c.working || c.messages.last.map({ !$0.isUser && !$0.done }) == true {
                Task { await consume(c.id, path: "/api/jobs/\(c.id)/stream?from=0", resetReply: true) }
            }
        }
    }

    /// `resetReply` is for reconnecting: the server replays the reply from the start, so the local
    /// copy is cleared, but only once something actually arrives.
    func consume(_ id: String, path: String, method: String = "GET", body: Data? = nil, resetReply: Bool, attempt: Int = 0) async {
        guard !running.contains(id) else { return }
        running.insert(id)
        keepRepliesConnectedInBackground()
        let round = stops[id, default: 0]
        var needsReset = resetReply, lost = false, gone = false, heard = false, complete = false, failed = false
        let task = Task { [api] in
            try await api.stream(path, method: method, body: body) { event in
                guard self.stops[id, default: 0] == round else { return }
                heard = true
                if event["t"] as? String == "done" { complete = true; failed = (event["code"] as? Int ?? 0) != 0 }
                if needsReset { needsReset = false; self.clearReply(id) }
                self.handle(event, id)
            }
        }
        streams[id] = task
        do {
            try await task.value
            // The connection closed without the server saying the reply is over: it is not finished.
            if !complete { lost = true; heard = false }
        }
        catch where stops[id, default: 0] == round {
            let text = (error as? APIError)?.errorDescription ?? ""
            if resetReply && text.contains("404") { gone = true }
            else if text.hasPrefix("Server answered") || text.hasPrefix("This chat") || text.contains("token") {
                mutate(id) { c in if let i = c.messages.indices.last, !c.messages[i].isUser, c.messages[i].text.isEmpty { c.messages[i].text = text } }
            } else { lost = true }
        }
        catch {}
        if stops[id, default: 0] != round { return }  // stop() already tidied up
        streams[id] = nil; running.remove(id); statusNote[id] = nil
        defer { if running.isEmpty { endReplyBackgroundTask() } }
        let dropped = restarting.remove(id) != nil
        if dropped || (lost && (heard || attempt < 6)) {
            if !dropped {
                running.insert(id)  // keeps the Stop button there while waiting to reconnect
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if stops[id, default: 0] != round { return }
                running.remove(id)
            }
            await consume(id, path: "/api/jobs/\(id)/stream?from=0", resetReply: true, attempt: dropped || heard ? 0 : attempt + 1); return
        }
        // Could not reconnect: leave the reply open so the next return to the app tries again.
        if lost { persist(); say("Lost the connection to the reply. It reconnects when you reopen the app."); return }
        writeApprovals[id] = nil
        mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].done = true }; c.working = false }
        if incognito[id] == nil {
            if var full: Chat = try? await api.get("/api/sessions/" + id) {
                // Same row identity as the one on screen, so the words still fading in are not cut off.
                if let shown = chats[id]?.messages.last, let i = full.messages.indices.last, !shown.isUser, !full.messages[i].isUser, full.messages[i].continuation == nil { full.messages[i].id = shown.id }
                chats[id] = full; dirty.remove(id)
            }
            if complete, let chat = chats[id] { await ReplyNotifications.post(for: chat, failed: failed) }
            if let u: Usage = try? await api.get("/api/usage") { usage = u }
        } else if gone { say("The server no longer has that reply.") }
        persist()
        // The server renames the chat a few seconds after a reply; fetch that without waiting for a restart.
        if incognito[id] == nil { Task { for wait: UInt64 in [8, 30] { try? await Task.sleep(nanoseconds: wait * 1_000_000_000); await sync() } } }
        if chat(id)?.messages.last?.continuation == nil, !running.contains(id), var next = queue[id], !next.isEmpty { let t = next.removeFirst(); queue[id] = next; start(id, t) }
        else if !running.contains(id) { persistentContinue(id, ok: complete && !failed) }
    }

    private func clearReply(_ id: String) {
        mutate(id) { c in
            if let i = c.messages.indices.last, !c.messages[i].isUser { c.messages[i].text = ""; c.messages[i].thinking = nil; c.messages[i].activities = []; c.messages[i].done = false }
            else { c.messages.append(Msg(role: "agent", text: "", done: false)) }
        }
    }

    func answerWriteApproval(_ chat: String, approved: Bool) async {
        guard let review = writeApprovals[chat], !review.sending else { return }
        writeApprovals[chat]?.sending = true; writeApprovals[chat]?.failed = false
        do {
            let body = try JSONSerialization.data(withJSONObject: ["id": review.id, "ok": approved])
            _ = try await api.send("/api/desktop/approve", method: "POST", body: body)
            if writeApprovals[chat]?.id == review.id { writeApprovals[chat] = nil }
        } catch let error as APIError where error.statusCode == 409 {
            if writeApprovals[chat]?.id == review.id { writeApprovals[chat] = nil }
            say("This approval has already been answered or expired.")
        } catch {
            if writeApprovals[chat]?.id == review.id { writeApprovals[chat]?.sending = false; writeApprovals[chat]?.failed = true }
            say("Approval could not be sent. Try again.")
        }
    }

    private func handle(_ ev: [String: Any], _ id: String) {
        switch ev["t"] as? String ?? "" {
        case "approve":
            if let approval = ev["id"] as? String, let path = ev["path"] as? String, let content = ev["content"] as? String {
                writeApprovals[id] = WriteApproval(id: approval, path: path, content: content, title: ev["title"] as? String)
            }
        case "approved":
            if let approval = ev["id"] as? String, writeApprovals[id]?.id == approval { writeApprovals[id] = nil }
        case "text": if let v = ev["v"] as? String { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].text += v } }; if chat(id)?.model.provider == .ollama { noteChunk(id) } }
        case "prompt": if let v = ev["v"] as? String { mutate(id) { c in if let i = c.messages.lastIndex(where: { $0.isUser }) { c.messages[i].systemPrompt = v } } }
        case "background": if let n = ev["v"] as? Int { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].background = n == 0 ? nil : n } } }
        case "delivered":
            if let words = ev["v"] as? String {
                if let i = queue[id]?.firstIndex(of: words) { queue[id]?.remove(at: i) }
                mutate(id) { c in
                    let n = c.messages.count
                    // After a reconnect the split is already here: start that reply again instead of adding another.
                    if n >= 2, c.messages[n - 2].isUser, c.messages[n - 2].text == words { c.messages[n - 1].text = ""; c.messages[n - 1].activities = []; c.messages[n - 1].thinking = nil }
                    else {
                        if n >= 1 { c.messages[n - 1].done = true }
                        c.messages.append(Msg(role: "user", text: words)); c.messages.append(Msg(role: "agent", text: "", done: false))
                    }
                }
            }
        case "replace": if let v = ev["v"] as? String { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].text = v } } }
        case "act":
            if let a = ev["a"] as? [String: Any], let aid = a["id"] as? String {
                let act = Activity(id: aid, title: a["title"] as? String ?? "", detail: a["detail"] as? String ?? "", status: a["status"] as? String ?? "running", at: a["at"] as? Int)
                mutate(id) { c in
                    guard let i = c.messages.indices.last else { return }
                    if let k = c.messages[i].activities.firstIndex(where: { $0.id == aid }) { c.messages[i].activities[k] = act } else { c.messages[i].activities.append(act) }
                }
            }
        case "think": if let v = ev["v"] as? String { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].thinking = (c.messages[i].thinking ?? "") + v } } }
        case "ask":
            if let v = ev["v"], let data = try? JSONSerialization.data(withJSONObject: v), let q = try? JSONDecoder().decode(AskQ.self, from: data) {
                mutate(id) { c in if let i = c.messages.indices.last, !c.messages[i].isUser { c.messages[i].ask = q } }
            }
        case "credits": if let v = ev["v"] as? [String: Any], let l = (v["left"] as? NSNumber)?.doubleValue, let t = (v["total"] as? NSNumber)?.doubleValue { credits = Credits(left: l, total: t, used: t - l) }
        case "route":
            if let note = ev["v"] as? String { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].route = note } } }
            if let value = ev["model"], let data = try? JSONSerialization.data(withJSONObject: value), let routed = try? JSONDecoder().decode(ModelRef.self, from: data) {
                mutate(id) { $0.model = routed }
                // Keep the manual picker choice for the next message, even when the server routes this reply.
            }
        case "status": statusNote[id] = (ev["v"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        case "capability": if let v = ev["v"] as? String { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].capability = v } } }
        case "stats": if let v = ev["v"] as? String { mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].stats = v } }; noteStats(id, v) }
        case "usage":
            if let p = ev["provider"] as? String, let v = ev["v"] as? [String: Any] {
                var wins: [String: UsageWin] = [:]
                for (k, x) in v { if let d = x as? [String: Any], let pc = (d["percent"] as? NSNumber)?.doubleValue, let r = (d["resetsAt"] as? NSNumber)?.intValue { wins[k] = UsageWin(percent: pc, resetsAt: r) } }
                if !wins.isEmpty { usage[p] = wins }
            }
        case "done": mutate(id) { c in if let i = c.messages.indices.last { c.messages[i].done = true } }
        default: break
        }
    }

    /// A project lead is always persistent; any other chat only after the user turns it on.
    func persistentOn(_ id: String?) -> Bool {
        guard let id else { return false }
        return isLeadChat(chat(id)) ? !leadPersistentOff.contains(id) : persistentChats.contains(id)
    }
    private func savePersistent() { UserDefaults.standard.set(Array(persistentChats), forKey: "chat.persistent") }

    func togglePersistent() {
        let id = selected.flatMap { chat($0) != nil ? $0 : nil } ?? newChat()
        if isLeadChat(chat(id)) {
            if leadPersistentOff.contains(id) { leadPersistentOff.remove(id); autoTurns[id] = 0; say("Persistent mode on") }
            else { finishPersistent(id) }
            UserDefaults.standard.set(Array(leadPersistentOff), forKey: "lead.persistentOff"); return
        }
        if persistentChats.contains(id) { finishPersistent(id); return }
        if chat(id)?.incognito == true { say("Persistent mode is not available in incognito."); return }
        autoTurns[id] = 0
        persistentChats.insert(id); savePersistent()
        say("Persistent mode on")
    }

    /// Ends persistent mode for a chat. `quiet` skips the toast (used when the chat is deleted).
    func finishPersistent(_ id: String, quiet: Bool = false) {
        persistentPending[id]?.cancel(); persistentPending[id] = nil
        autoTurns[id] = nil
        if isLeadChat(chat(id)) {
            guard !leadPersistentOff.contains(id) else { return }
            leadPersistentOff.insert(id); UserDefaults.standard.set(Array(leadPersistentOff), forKey: "lead.persistentOff")
            if !quiet { say("Persistent mode off") }
            return
        }
        guard persistentChats.remove(id) != nil else { return }
        savePersistent()
        if !quiet { say("Persistent mode off") }
    }

    /// Called when a reply ends and nothing queued took its place. Waits 2 seconds, then sends the follow-up.
    private func persistentContinue(_ id: String, ok: Bool) {
        guard persistentOn(id), let c = chat(id) else { return }
        if c.incognito { finishPersistent(id); return }
        guard ok, c.messages.last?.continuation == nil, openAsk(id) == nil, (queue[id] ?? []).isEmpty else { return }
        if let last = c.messages.last, last.role == "agent",
           last.text.range(of: #"(?m)idle and waiting|nothing (else )?(remains|is left|left to do)|^\W*i['’]m done\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            autoTurns[id] = nil; return   // the agent said it is done: wait for the user
        }
        let n = autoTurns[id] ?? 0
        if n >= Self.persistentCap {
            if n == Self.persistentCap {
                autoTurns[id] = n + 1
                let lead = isLeadChat(c)
                if !lead { finishPersistent(id, quiet: true) }
                mutate(id) { $0.messages.append(Msg(role: "agent", text: "Persistent mode turned off after \(Self.persistentCap) automatic turns.", done: true)) }
                persist(); say("Persistent mode off")
            }
            return
        }
        persistentPending[id]?.cancel()
        persistentPending[id] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.persistentPending[id] = nil
            // The user, a queued message or a question takes priority.
            guard self.persistentOn(id), self.authed, !self.running.contains(id), self.chat(id)?.working != true,
                  (self.queue[id] ?? []).isEmpty, self.openAsk(id) == nil else { return }
            self.autoTurns[id, default: 0] += 1
            self.start(id, Self.persistentPrompt)
        }
    }

    /// Ends the reply on screen at once, whatever the connection is doing, then tells your server.
    func stop() {
        guard let id = selected else { return }
        stops[id, default: 0] += 1
        if persistentChats.contains(id) { finishPersistent(id) } else { persistentPending[id]?.cancel(); persistentPending[id] = nil }
        streams[id]?.cancel(); streams[id] = nil; restarting.remove(id)
        running.remove(id); statusNote[id] = nil; writeApprovals[id] = nil
        if running.isEmpty { endReplyBackgroundTask() }
        mutate(id) { c in
            if let i = c.messages.indices.last, !c.messages[i].isUser, !c.messages[i].done {
                c.messages[i].text += c.messages[i].text.isEmpty ? "Stopped." : "\nStopped."
                c.messages[i].done = true
                for k in c.messages[i].activities.indices where c.messages[i].activities[k].status == "running" { c.messages[i].activities[k].status = "interrupted" }
            }
            c.working = false
        }
        persist()
        let body = try? JSONSerialization.data(withJSONObject: ["sessionId": id])
        Task {
            var told = false
            for _ in 0..<3 where !told {
                told = (try? await api.send("/api/stop", method: "POST", body: body, timeout: 6)) != nil
                if !told { try? await Task.sleep(nanoseconds: 2_000_000_000) }
            }
            guard told else { say("Stopped here, but your server could not be reached."); return }
            // A queued message goes once the server has really finished the old reply.
            if !running.contains(id), var next = queue[id], !next.isEmpty { let t = next.removeFirst(); queue[id] = next; start(id, t) }
        }
    }
    func reloadUsage() async {
        if let u: Usage = try? await api.get("/api/usage") { usage = u }
        if let a: AccountUsageList = try? await api.get("/api/usage/accounts") { accountUsage = a.accounts }
        if let c: Credits = try? await api.get("/api/credits") { credits = c }
    }
    /// One check for every account: a single status line, and a clear message when it fails.
    func refreshUsageAll() async {
        guard !usageRefreshing else { return }
        usageRefreshing = true; usageStatus = "Rechecking usage…"
        var ok = true
        for which in ["claude", "codex"] {
            if let u: Usage = try? await api.get("/api/usage?refresh=" + which, timeout: 70) { usage = u } else { ok = false }
        }
        await reloadUsage(); persist()
        usageRefreshing = false
        usageStatus = ok ? "Usage updated." : "Could not refresh. Showing the last known values."
    }

    // MARK: /btw (a side question that stays out of the chat, same as the Mac)
    struct Btw { var question: String; var from: String?; var id: String; var answer = ""; var done = false }
    @Published var btw: Btw?
    private var btwTask: Task<Void, Never>?
    static func btwPrompt(_ question: String, _ history: [Msg]) -> String {
        let recent = history.filter { !$0.text.isEmpty }.suffix(10).map { ($0.isUser ? "User: " : "Assistant: ") + String($0.text.prefix(1200)) }.joined(separator: "\n\n")
        return "This is a quick side question, asked while another chat goes on. Answer it briefly from what you know and from the chat below. Do not use tools, run commands or change any files.\n\nRecent chat:\n" + (recent.isEmpty ? "(empty)" : recent) + "\n\nSide question: " + question
    }
    /// Asks the current chat's model in a throwaway incognito chat. Nothing is added to the chat you are in.
    func startBtw(_ question: String) {
        endBtw()
        let from = current, m = from?.model ?? model
        var side = Chat(); side.title = "btw"; side.folder = from?.folder ?? folder; side.model = m; side.incognito = true
        btw = Btw(question: question, from: from?.id, id: side.id)
        var body: [String: Any] = ["sessionId": side.id, "prompt": Self.btwPrompt(question, from?.messages ?? []), "folder": side.folder, "title": "btw", "effort": effort,
                                   "permission": Perm.readOnly.rawValue, "incognito": true, "think": thinkRequest(for: m)]
        if let d = try? JSONEncoder().encode(m), let o = try? JSONSerialization.jsonObject(with: d) { body["model"] = o }
        if let d = try? JSONEncoder().encode(side), let o = try? JSONSerialization.jsonObject(with: d) { body["session"] = o }
        let data = try? JSONSerialization.data(withJSONObject: body), id = side.id
        btwTask = Task { [api] in
            do {
                try await api.stream("/api/chat", method: "POST", body: data) { ev in
                    guard self.btw?.id == id else { return }
                    if ev["t"] as? String == "text", let v = ev["v"] as? String { self.btw?.answer += v }
                    if ev["t"] as? String == "replace", let v = ev["v"] as? String { self.btw?.answer = v }
                }
            } catch { if self.btw?.id == id, self.btw?.answer.isEmpty == true, !Task.isCancelled { self.btw?.answer = (error as? APIError)?.errorDescription ?? "Could not reach your server." } }
            if self.btw?.id == id { self.btw?.done = true }
        }
    }
    /// Closes the side answer and throws it away.
    func endBtw() {
        guard let b = btw else { return }
        btw = nil; btwTask?.cancel(); btwTask = nil
        if !b.done, let body = try? JSONSerialization.data(withJSONObject: ["sessionId": b.id]) { Task { _ = try? await api.send("/api/stop", method: "POST", body: body, timeout: 6) } }
    }

    // MARK: questions from the model
    /// The question still waiting in a chat: its newest message is a finished reply that ends with one nobody skipped.
    func openAsk(_ id: String?) -> (msg: Msg, ask: AskQ)? {
        guard let id, let c = chat(id), !running.contains(id), !c.working, let last = c.messages.last, !last.isUser, last.done, let q = last.ask, q.closed != true else { return nil }
        return (last, q)
    }
    /// The answer goes back as the next message; skipping closes the question on every device.
    func answerAsk(_ id: String, _ answer: String?) {
        if let answer, !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { selected = id; send(answer); return }
        mutate(id, touch: true) { c in if let i = c.messages.indices.last { c.messages[i].ask?.closed = true } }
        persist(); Task { await sync() }
    }

    // MARK: thinking for local models
    /// What the model accepts: [false, true], levels such as ["low", "medium", "high"], or one fixed value.
    func thinkValues(_ m: ModelRef) -> [ThinkValue] {
        guard m.provider == .ollama else { return [] }
        return (catalog.ollama.first { $0.id == m.id } ?? m).thinkingValues ?? [.on(false), .on(true)]
    }
    /// The value sent with a message: the on/off switch, or the level chosen for this model.
    func thinkRequest(for m: ModelRef) -> Any {
        let values = thinkValues(m)
        if values.count == 1, case .on(let b) = values[0] { return b }
        if values.contains(where: { if case .level = $0 { return true }; return false }) {
            let saved = UserDefaults.standard.string(forKey: "ollama.thinkLevel." + m.id)
            if let saved, values.contains(.level(saved)) { return saved }
            if case .level(let first) = values.first(where: { if case .level = $0 { return true }; return false }) ?? .level("") { return first }
        }
        return UserDefaults.standard.bool(forKey: "ollama.think")
    }

    // MARK: prefs
    func savePrefs(_ fields: Set<String> = ["folders", "prompts"]) {
        let old = Set(UserDefaults.standard.stringArray(forKey: "prefs.dirtyFields") ?? [])
        UserDefaults.standard.set(Array(old.union(fields)), forKey: "prefs.dirtyFields")
        persist(); UserDefaults.standard.set(true, forKey: "prefs.dirty"); prefsPending = true; Task { await pushPrefs() }
    }
    private func pushPrefs() async {
        guard !prefsPushing else { return }
        prefsPushing = true; defer { prefsPushing = false }
        let defaults = UserDefaults.standard
        let fields = Set(defaults.stringArray(forKey: "prefs.dirtyFields") ?? [])
        guard !fields.isEmpty else {
            // Keep legacy unsent data for review while taking current server prompts.
            defaults.set(try? JSONEncoder().encode(prefs), forKey: "prefs.legacyUnsentBackup")
            defaults.set(false, forKey: "prefs.dirty"); prefsPending = false; return
        }
        guard let encoded = try? JSONEncoder().encode(prefs), let all = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any],
              let body = try? JSONSerialization.data(withJSONObject: all.filter { fields.contains($0.key) }) else { return }
        if (try? await api.send("/api/prefs", method: "PUT", body: body)) != nil {
            guard let currentData = try? JSONEncoder().encode(prefs), let current = try? JSONSerialization.jsonObject(with: currentData) as? [String: Any] else { return }
            var remaining = Set(defaults.stringArray(forKey: "prefs.dirtyFields") ?? [])
            for field in fields where NSDictionary(dictionary: [field: all[field] ?? NSNull()]).isEqual(to: [field: current[field] ?? NSNull()]) { remaining.remove(field) }
            defaults.set(Array(remaining), forKey: "prefs.dirtyFields"); defaults.set(!remaining.isEmpty, forKey: "prefs.dirty"); prefsPending = !remaining.isEmpty
            if !remaining.isEmpty { Task { await self.pushPrefs() } }
        }
    }
    func toggleFav(_ m: ModelRef) { if let i = prefs.favorites.firstIndex(of: m.key) { prefs.favorites.remove(at: i) } else { prefs.favorites.append(m.key) }; savePrefs(["favorites"]) }
    func toggleEnabled(_ m: ModelRef) { if let i = prefs.enabled.firstIndex(of: m.key) { prefs.enabled.remove(at: i) } else { prefs.enabled.append(m.key) }; savePrefs(["enabled"]) }
}

extension Chat {
    /// Incognito chats are sent whole (the server never stores them); the new turn is added server side.
    static func trimmed(_ c: Chat) -> Chat { var x = c; x.messages = Array(c.messages.dropLast(2)); return x }
}

enum Persistent {
    /// True when the text is a plain word or short phrase that ends persistent mode (finish, done, I'm done, stop...).
    static func isFinish(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).range(of: #"^\W*(/?finish(ed)?|((i['’]?m|i am|im|we['’]?re)\s+)?(all\s+)?done|that['’]?s all|stop|enough)(\s*(thanks|thank you|now|for now|here))?\W*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
