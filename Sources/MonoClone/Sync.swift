import SwiftUI
import CryptoKit

/// Converts chats to and from the JSON the MonoClone server on your server stores.
enum SyncCodec {
    /// User turns are append-only. A timestamp or equal message count cannot prove ancestry.
    static func keepsUserTurns(_ local: Session, _ incoming: Session) -> Bool {
        var users = incoming.messages.lazy.filter { $0.role == .user }.makeIterator()
        for message in local.messages where message.role == .user {
            guard users.next()?.text == message.text else { return false }
        }
        return true
    }

    static let slugs: [Provider: String] = [.claude: "claude", .codex: "codex", .ollama: "ollama", .openrouter: "openrouter"]
    static func provider(_ slug: String) -> Provider? { slugs.first { $0.value == slug }?.key }
    static func ms(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1000) }
    static func id(_ uuid: UUID) -> String { uuid.uuidString.lowercased() }

    /// Hash the complete wire payload: equal-length edits and earlier message changes count too.
    static func signature(_ s: Session) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: encode(s, updated: 0), options: [.sortedKeys]) else { return "" }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func encode(_ s: Session, updated: Int) -> [String: Any] {
        // Agent session ids are not sent: a Claude or Codex thread id only exists on the machine that ran it.
        var out: [String: Any] = ["id": id(s.id), "title": s.title, "folder": s.folder, "created": ms(s.created), "updated": updated,
            "archived": s.archived == true,
            "model": ["id": RemoteOllama.plain(s.model.id), "name": RemoteOllama.plain(s.model.name), "provider": slugs[s.model.provider] ?? "claude"]]
        if let project = s.projectID { out["projectId"] = project }
        if let served = s.servedBy { out["servedBy"] = served }
        out["messages"] = s.messages.map { m -> [String: Any] in
            var d: [String: Any] = ["id": id(m.id), "role": m.role.rawValue, "text": m.text, "created": ms(m.created), "done": m.done]
            if let a = m.activities { d["activities"] = a.map { call -> [String: Any] in
                var c: [String: Any] = ["id": call.id, "title": call.title, "detail": call.detail, "status": call.status]
                if let at = call.at { c["at"] = at }
                return c
            } }
            if let prompt = m.systemPrompt { d["systemPrompt"] = prompt }
            if let stats = m.stats { d["stats"] = stats }
            if let capability = m.capability { d["capability"] = capability }
            if let effort = m.usageEffort { d["usageEffort"] = effort.rawValue }
            if let background = m.background { d["background"] = background }
            if let thinking = m.thinking { d["thinking"] = thinking }
            if let ask = m.ask { d["ask"] = ask.wire }
            return d
        }
        return out
    }

    static func decode(_ j: [String: Any], existing: Session?) -> Session? {
        guard let idText = j["id"] as? String, let uuid = UUID(uuidString: idText),
              let model = j["model"] as? [String: Any], let mid = model["id"] as? String,
              let slug = model["provider"] as? String, let prov = provider(slug) else { return nil }
        var folder = j["folder"] as? String ?? existing?.folder ?? NSHomeDirectory()
        // Chats synced before the server marked them: a folder that only exists on your server means your server serves it.
        let incoming = folder
        var servedBy = (j["servedBy"] as? String) ?? existing?.servedBy
        // A chat started on the phone in a mirrored project points at the copy on your server. Map it back to the real folder here.
        if folder.hasPrefix(ProjectMirror.serverRoot), let original = (folder as NSString).lastPathComponent.removingPercentEncoding, FileManager.default.fileExists(atPath: original) { folder = original }
        if servedBy == nil, folder == incoming, incoming.hasPrefix(ProjectMirror.serverRoot) || incoming.hasPrefix("/home/"), !FileManager.default.fileExists(atPath: incoming) { servedBy = "server" }
        // Server-only paths cannot be a Process working directory on macOS.
        if folder.hasPrefix("/home/"), !FileManager.default.fileExists(atPath: folder) {
            folder = existing.flatMap { FileManager.default.fileExists(atPath: $0.folder) ? $0.folder : nil } ?? NSHomeDirectory()
        }
        let messages = (j["messages"] as? [[String: Any]] ?? []).compactMap { d -> Message? in
            guard let role = Message.Role(rawValue: d["role"] as? String ?? ""), let text = d["text"] as? String else { return nil }
            var m = Message(id: UUID(uuidString: d["id"] as? String ?? "") ?? UUID(), role: role, text: text)
            m.done = d["done"] as? Bool ?? true
            m.created = Date(timeIntervalSince1970: ((d["created"] as? NSNumber)?.doubleValue ?? 0) / 1000)
            m.systemPrompt = d["systemPrompt"] as? String
            m.stats = d["stats"] as? String
            m.capability = d["capability"] as? String
            m.usageEffort = (d["usageEffort"] as? String).flatMap(Effort.init(rawValue:))
            m.background = d["background"] as? Int
            m.thinking = d["thinking"] as? String
            m.ask = AskQuestion(wire: d["ask"])
            // Which model wrote it is kept on this Mac only; the server does not carry it.
            let old = existing?.messages.first { $0.id == m.id }
            m.by = old?.by
            m.requestedPermission = old?.requestedPermission
            m.took = old?.took; m.fivePercent = old?.fivePercent
            m.activities = (d["activities"] as? [[String: Any]])?.compactMap { a in
                guard let aid = a["id"] as? String else { return nil }
                return AgentActivity(id: aid, title: a["title"] as? String ?? "", detail: a["detail"] as? String ?? "", status: a["status"] as? String ?? "completed", at: a["at"] as? Int)
            }
            // Attached files are paths on this Mac and are not sent, so keep the ones already here.
            m.attachments = existing?.messages.first { $0.id == m.id }?.attachments ?? []
            return m
        }
        var s = existing ?? Session(id: uuid, title: "", project: URL(fileURLWithPath: folder).lastPathComponent, folder: folder,
                                   model: ModelOption(id: mid, name: model["name"] as? String ?? mid, provider: prov))
        s.title = j["title"] as? String ?? s.title
        s.folder = folder
        // A local-model chat started on the phone ran on your server, so continue it there. A chat this Mac already has keeps its choice.
        var id = mid, name = model["name"] as? String ?? mid
        if prov == .ollama, existing == nil || existing.map({ RemoteOllama.plain($0.model.id) == mid && RemoteOllama.isRemote($0.model.id) }) == true {
            id = RemoteOllama.prefix + mid; name = mid
        }
        s.model = ModelOption(id: id, name: name, provider: prov)
        s.created = Date(timeIntervalSince1970: ((j["created"] as? NSNumber)?.doubleValue ?? 0) / 1000)
        s.messages = messages
        s.working = false
        s.archived = (j["archived"] as? Bool) == true ? true : nil
        s.projectID = j["projectId"] as? String
        s.servedBy = servedBy
        // The server's agent thread ids do not exist on this Mac, so the next message sends the chat as context instead.
        s.agentSessionID = nil; s.agentProvider = nil
        return s
    }
}

struct SyncMark: Codable { var sig: String; var updated: Int }

extension Store {
    static var syncDefaultURL: String { LocalServerConfig.defaultURL() }
    var syncURL: String { (UserDefaults.standard.string(forKey: "sync.url") ?? Self.syncDefaultURL).trimmingCharacters(in: .whitespacesAndNewlines) }
    var syncConfigured: Bool { syncAllowed && !(KeyVault.read("sync-token") ?? "").isEmpty }

    private func marksLoad() -> [String: SyncMark] {
        var marks = (UserDefaults.standard.data(forKey: "sync.marks")).flatMap { try? JSONDecoder().decode([String: SyncMark].self, from: $0) } ?? [:]
        // Upgrade unchanged legacy marks without treating every old chat as a new local edit.
        for session in sessions {
            let id = SyncCodec.id(session.id)
            guard let mark = marks[id], mark.sig.contains("|") else { continue }
            let last = session.messages.last
            let legacy = "\(session.title)|\(session.archived == true)|\(session.messages.count)|\(last?.text.count ?? 0)|\(last?.done ?? true)|\(last?.activities?.count ?? 0)|\(session.folder)|\(session.model.provider.rawValue)|\(session.model.id)"
            if mark.sig == legacy { marks[id] = SyncMark(sig: SyncCodec.signature(session), updated: mark.updated) }
        }
        return marks
    }
    private func marksSave(_ marks: [String: SyncMark]) {
        if let data = try? JSONEncoder().encode(marks) { UserDefaults.standard.set(data, forKey: "sync.marks") }
    }

    /// Puts a downloaded chat in place, unless that chat changed here meanwhile (`signature` is how it looked
    /// before the download; nil when this Mac did not have it).
    @MainActor func adopt(_ session: Session, ifStill signature: String?) -> Bool {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else {
            if signature != nil { return false }
            sessions.append(session); return true
        }
        guard !sessions[index].working, let signature, SyncCodec.signature(sessions[index]) == signature else { return false }
        guard SyncCodec.keepsUserTurns(sessions[index], session) else { return false }
        sessions[index] = session
        return true
    }

    /// Away from home only local-model chats without pictures go up (pictures would be left behind).
    static func sendsWhileAway(_ s: Session) -> Bool { s.model.provider == .ollama && !s.messages.contains { !ChatImages.names(in: $0.text).isEmpty } }

    func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, privateServer: String? = nil) async throws -> [String: Any] {
        // Each address gets only its own token.
        let away = RemoteOllama.usingAway && !RemoteOllama.away.isEmpty
        let destination = away ? RemoteOllama.away : syncURL
        if let privateServer, away || destination != privateServer {
            throw ConnectionError.message("Reconnect to the approved private server to share totals.")
        }
        guard let token = away ? RemoteOllama.awayToken() : KeyVault.read("sync-token"), let url = URL(string: destination + path) else { throw ConnectionError.message("Sync is not set up.") }
        var req = URLRequest(url: url, timeoutInterval: 20); req.httpMethod = method
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw ConnectionError.message("The server rejected the token.") }
        if code == 409 { return ["running": true] }
        guard code == 200 else { throw ConnectionError.message("Server answered \(code).") }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Claude and Codex CLI tokens counted on the server itself (chats started on the phone or web, and plain terminal use).
    /// Read-only. Needs a server new enough to send `hostDaily`; older servers simply give nothing.
    func serverUsage() async -> [HistoryRecord] {
        guard syncConfigured, let reply = try? await request("/api/usage/history?days=366"),
              let rows = reply["hostDaily"] as? [[String: Any]] else { return [] }
        let day = DateFormatter(); day.dateFormat = "yyyy-MM-dd"; day.timeZone = .current
        return rows.compactMap { row in
            guard let text = row["date"] as? String, let date = day.date(from: text),
                  let name = row["provider"] as? String, let provider = name == "claude" ? Provider.claude : name == "codex" ? .codex : nil,
                  let input = (row["input"] as? NSNumber)?.intValue, let output = (row["output"] as? NSNumber)?.intValue else { return nil }
            let cached = (row["cached"] as? NSNumber)?.intValue ?? 0
            return HistoryRecord(date: date.addingTimeInterval(12 * 3600), provider: provider, account: "Server · \(provider.rawValue)",
                                 model: row["model"] as? String ?? "Unknown", effort: "Unknown", mode: "Unknown", client: "Server (chats and CLI)",
                                 tokens: HistoryTokens(input: input, output: output, cached: cached))
        }
    }

    /// Confirmed or opted-in upload of Mac Claude/Codex daily totals. Uses only the configured full server
    /// address and token; never the away route. Returns the server's snapshot timestamp.
    func shareMacUsage(rows: [[String: Any]], server: String) async throws -> String {
        guard syncConfigured, !(RemoteOllama.usingAway && !RemoteOllama.away.isEmpty) else {
            throw ConnectionError.message("Sharing needs the full private server connection, not the away route.")
        }
        let reply = try await request("/api/usage/history/mac", method: "PUT", body: ["rows": rows], privateServer: server)
        guard let updated = reply["updated"] as? String, !updated.isEmpty else {
            throw ConnectionError.message("The server did not confirm the snapshot.")
        }
        return updated
    }

    /// Two-way sync with the MonoClone server. Last writer wins per chat; chats running on either side are skipped.
    @MainActor func syncNow() async {
        guard canSaveState, syncConfigured, !syncBusy else { return }
        syncBusy = true; defer { syncBusy = false }
        var pulled = 0, pushed = 0, conflicts = 0
        do {
            // The away token syncs transcripts and pictures, with no project settings or deletes.
            // Older servers retain their local-model-only behavior until upgraded.
            let away = RemoteOllama.usingAway && !RemoteOllama.away.isEmpty
            var canSend = true
            var fullAwaySync = false
            if away {
                let version = (try await request("/api/ping")["sync"] as? NSNumber)?.intValue ?? 0
                canSend = version > 0; fullAwaySync = version >= 2
            }
            else { try await syncPrefs() }
            var marks = marksLoad()
            let sinceKey = away ? "sync.awaySince" : "sync.since"
            let since = away || UserDefaults.standard.bool(forKey: "sync.continuationRepair") ? UserDefaults.standard.integer(forKey: sinceKey) : 0
            var deferredUpdate: Int?
            func deferChat(_ updated: Int) { deferredUpdate = min(deferredUpdate ?? updated, updated) }
            // Reconcile the complete metadata list so skipped/conflicting and newly exposed chats retry.
            let list = try await request("/api/sessions?since=0")
            for meta in list["sessions"] as? [[String: Any]] ?? [] {
                guard let id = meta["id"] as? String, let uuid = UUID(uuidString: id) else { continue }
                let updated = (meta["updated"] as? NSNumber)?.intValue ?? 0
                let index = sessions.firstIndex { $0.id == uuid }
                if meta["deleted"] as? Bool == true {
                    if let index, marks[id] != nil, !sessions[index].working { sessions.remove(at: index); pulled += 1 }
                    marks[id] = nil; continue
                }
                if let mark = marks[id], mark.updated >= updated { continue }
                if let index, sessions[index].working { deferChat(updated); continue }
                // A chat your server serves is never edited here, so the server copy always wins.
                if let index, RunTarget.of(sessions[index]) == .local, let mark = marks[id], SyncCodec.signature(sessions[index]) != mark.sig { continue } // local edit wins
                if meta["working"] as? Bool == true { deferChat(updated); continue }
                let existing = index.map { sessions[$0] }
                let full = try await request("/api/sessions/" + id)
                guard let session = SyncCodec.decode(full, existing: existing) else { continue }
                // The list may have changed during the wait, so the chat is found again by id, not by position.
                if let existing, !SyncCodec.keepsUserTurns(existing, session) { conflicts += 1; deferChat(updated); continue }
                guard adopt(session, ifStill: existing.map(SyncCodec.signature)) else { deferChat(updated); continue }
                if selected == session.id { model = session.model; accountID = session.accountID ?? "existing" }
                marks[id] = SyncMark(sig: SyncCodec.signature(session), updated: updated); pulled += 1
            }
            // Hashing every chat's full text is slow, so it happens off the main thread.
            let candidates = sessions.filter { $0.incognito != true && !$0.messages.isEmpty && !$0.working && RunTarget.of($0) == .local }
            let signatures = await Task.detached(priority: .utility) { candidates.map { SyncCodec.signature($0) } }.value
            for (s, sig) in zip(candidates, signatures) {
                let id = SyncCodec.id(s.id)
                if marks[id]?.sig == sig { continue }
                if away && (!canSend || (!fullAwaySync && !Self.sendsWhileAway(s))) { continue }
                try await pushPictures(s)
                let stamp = SyncCodec.ms(Date())
                let result = try await request("/api/sessions/" + id, method: "PUT", body: SyncCodec.encode(s, updated: stamp))
                if result["running"] != nil || result["kept"] as? String == "refused" { continue }
                if result["kept"] as? String == "server" || result["transcript"] as? String == "server" { marks[id] = nil; continue } // pulled on the next round
                marks[id] = SyncMark(sig: sig, updated: stamp); pushed += 1
            }
            let present = Set(sessions.map { SyncCodec.id($0.id) })
            for id in marks.keys where !away && !present.contains(id) {
                _ = try await request("/api/sessions/" + id, method: "DELETE"); marks[id] = nil
            }
            marksSave(marks)
            if !away { UserDefaults.standard.set(true, forKey: "sync.continuationRepair") }
            let next = max(since, ((list["now"] as? NSNumber)?.intValue ?? since) - 5000)
            UserDefaults.standard.set(deferredUpdate.map { min(next, max(0, $0 - 1)) } ?? next, forKey: sinceKey)
            if pulled > 0 { sessions.sort { $0.created > $1.created } }
            if pulled > 0 || pushed > 0 { persist() }
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            var status = "Synced at \(f.string(from: Date())). Sent \(pushed), received \(pulled)."
            if away { status += fullAwaySync ? " Away: all chats and pictures." : canSend ? " Away: local-model chats only until server update." : " Away: receiving only until your server is updated." }
            if conflicts > 0 { status = "Sync paused for \(conflicts) conflicting chats. Local messages were kept." }
            // This runs every few seconds; writing the same words again would redraw the window each time.
            if status != syncStatus { syncStatus = status }
        } catch {
            syncStatus = "Sync failed: " + error.localizedDescription
        }
    }

    // MARK: preferences (favorites, ticked models, system prompts)

    private func slug(_ provider: Provider) -> String { SyncCodec.slugs[provider] ?? "claude" }
    /// "Claude Code|opus" becomes "claude:opus" (the server and phone format).
    private func serverKey(_ macKey: String) -> String? {
        let parts = macKey.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2, let provider = Provider(rawValue: parts[0]) else { return nil }
        return slug(provider) + ":" + parts[1]
    }
    private func macKey(_ serverKey: String) -> String? {
        let parts = serverKey.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let provider = SyncCodec.provider(parts[0]) else { return nil }
        return provider.rawValue + "|" + parts[1]
    }

    /// Ticks and stars are merged, so a change made on either device survives: start from the server's list,
    /// then add what this Mac added and remove what this Mac removed since the last sync.
    /// With no earlier sync both lists are kept.
    static func mergeKeys(base: [String]?, local: Set<String>, server: Set<String>) -> Set<String> {
        let base = Set(base ?? [])
        return server.union(local.subtracting(base)).subtracting(base.subtracting(local))
    }

    /// Stars are saved here by model id only; this finds each one's provider, including models this Mac does not have.
    private func favoriteKeys(known: Set<String>) -> Set<String> {
        var out = Set<String>()
        for id in favorites {
            let local = models.filter { $0.id == id }.map { slug($0.provider) + ":" + $0.id }
            out.formUnion(local.isEmpty ? known.filter { $0.split(separator: ":", maxSplits: 1).last.map(String.init) == id } : Set(local))
        }
        return out
    }

    @MainActor private func syncPrefs() async throws {
        // The quick loop and the full sync must not merge at the same time.
        guard !prefsBusy else { return }
        prefsBusy = true; defer { prefsBusy = false }
        let defaults = UserDefaults.standard
        let server = try await request("/api/prefs")
        let serverEnabled = Set(server["enabled"] as? [String] ?? []), serverFavs = Set(server["favorites"] as? [String] ?? [])
        let baseEnabled = defaults.stringArray(forKey: "sync.baseEnabled"), baseFavs = defaults.stringArray(forKey: "sync.baseFavorites")
        let localEnabled = Set((enabledKeys ?? []).compactMap(serverKey))
        let localFavs = favoriteKeys(known: serverFavs.union(baseFavs ?? []))
        // A Mac that has never ticked anything (nil) takes the server's ticks.
        let enabled = enabledKeys == nil ? serverEnabled : Self.mergeKeys(base: baseEnabled, local: localEnabled, server: serverEnabled)
        let favs = Self.mergeKeys(base: baseFavs, local: localFavs, server: serverFavs)

        func prompts() -> [String: String] {
            ["subscription": defaults.string(forKey: Pref.systemSubscription) ?? "",
             "local": defaults.string(forKey: Pref.systemLocal) ?? "",
             "cloud": defaults.string(forKey: Pref.systemSubscription) ?? ""]
        }
        let serverPrompts = server["prompts"] as? [String: String] ?? [:]
        let promptsChangedHere = (defaults.dictionary(forKey: "sync.basePrompts") as? [String: String]).map { $0 != prompts() } ?? !prompts().values.allSatisfy(\.isEmpty)
        if !promptsChangedHere, !serverPrompts.isEmpty {
            defaults.set(serverPrompts["subscription"] ?? "", forKey: Pref.systemSubscription)
            defaults.set(serverPrompts["local"] ?? "", forKey: Pref.systemLocal)
            defaults.set(serverPrompts["cloud"] ?? "", forKey: Pref.systemCloud)
        }

        if !enabled.isEmpty { let keys = Set(enabled.compactMap(macKey)); if keys != enabledKeys { enabledKeys = keys } }
        let ids = Set(favs.compactMap { $0.split(separator: ":", maxSplits: 1).last.map(String.init) })
        if ids != favorites { favorites = ids }

        let settings = mergeSettings(server: server["settings"] as? [String: Any] ?? [:])
        let listsChanged = enabled != serverEnabled || favs != serverFavs || (promptsChangedHere && prompts() != serverPrompts)
        // Projects: the newer copy of each one wins, on every device.
        let serverProjects = ProjectSync.parse(server["projects"] as? [[String: Any]] ?? [])
        let mergedProjects = ProjectSync.merge(projects, serverProjects)
        if mergedProjects != projects { projects = mergedProjects; persist() }
        let projectsChanged = ProjectSync.merge([], serverProjects) != mergedProjects
        if listsChanged || projectsChanged || !settings.push.isEmpty {
            // Folders stay as set on the server: they are paths on the PC.
            var body: [String: Any] = listsChanged ? ["enabled": enabled.sorted(), "favorites": favs.sorted(), "prompts": prompts()] : [:]
            if projectsChanged { body["projects"] = mergedProjects.map(ProjectSync.wire) }
            if !settings.push.isEmpty { body["settings"] = settings.push }
            _ = try await request("/api/prefs", method: "PUT", body: body)
        }
        defaults.set(settings.base, forKey: SettingsSync.baseKey)
        defaults.set(enabled.sorted(), forKey: "sync.baseEnabled")
        defaults.set(favs.sorted(), forKey: "sync.baseFavorites")
        defaults.set(prompts(), forKey: "sync.basePrompts")
    }

    /// Sends a chat's pictures to your server so the phone can show them. Each goes once.
    @MainActor private func pushPictures(_ session: Session) async throws {
        let away = RemoteOllama.usingAway && !RemoteOllama.away.isEmpty
        var sent = Set(UserDefaults.standard.stringArray(forKey: "sync.pictures") ?? [])
        for name in session.messages.flatMap({ ChatImages.names(in: $0.text) }) where !sent.contains(name) {
            guard let data = try? Data(contentsOf: ChatImages.folder.appendingPathComponent(name)),
                  let token = away ? RemoteOllama.awayToken() : KeyVault.read("sync-token"), let url = URL(string: (away ? RemoteOllama.away : syncURL) + "/api/images/file/" + name) else { continue }
            var request = URLRequest(url: url, timeoutInterval: 60); request.httpMethod = "PUT"; request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            let (_, response) = try await URLSession.shared.upload(for: request, from: data)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ConnectionError.message("Picture upload failed. Sync will retry.") }
            sent.insert(name)
            UserDefaults.standard.set(Array(sent), forKey: "sync.pictures")
        }
        UserDefaults.standard.set(Array(sent), forKey: "sync.pictures")
    }
    /// Gets a picture that was made on the other device.
    @MainActor func fetchPicture(_ name: String) async {
        guard ChatImages.isName(name), let data = try? await serverData("/api/images/file/" + name) else { return }
        try? FileManager.default.createDirectory(at: ChatImages.folder, withIntermediateDirectories: true)
        try? data.write(to: ChatImages.folder.appendingPathComponent(name), options: .atomic)
    }

    func serverJSON(_ path: String) async throws -> [String: Any] { try await request(path) }
    /// Raw bytes from the server for chat images.
    private func serverData(_ path: String) async throws -> Data {
        let away = RemoteOllama.usingAway && !RemoteOllama.away.isEmpty
        guard let token = away ? RemoteOllama.awayToken() : KeyVault.read("sync-token"), let url = URL(string: (away ? RemoteOllama.away : syncURL) + path) else { throw ConnectionError.message("Sync is not set up.") }
        var req = URLRequest(url: url, timeoutInterval: 70); req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ConnectionError.message("Server did not answer.") }
        return data
    }
    /// Reads your server's model list: Codex models this Mac's cached list does not have yet,
    /// and which models read images or think.
    /// Sends the readings of Claude logins your server cannot read itself (every account except this Mac's existing sign-in,
    /// which your server tracks on its own) so the phone can show them. Only sends when something changed.
    @MainActor func pushAccountUsage() async {
        guard canSaveState, syncConfigured, !RemoteOllama.usingAway else { return }
        var rows: [[String: Any]] = []
        for account in accounts where account.id != "existing" {
            var row: [String: Any] = ["id": account.id, "label": store_label(account)]
            for (key, name) in [("5h", "5h"), ("week", "week")] {
                if let w = usage[UsageKey.claude(account.id, name)] { row[key] = ["percent": w.percent, "resetsAt": Int(w.resetsAt.timeIntervalSince1970 * 1000)] }
            }
            if row["5h"] != nil || row["week"] != nil { rows.append(row) }
        }
        let signature = (try? JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
        guard signature != lastAccountUsageSent, !rows.isEmpty else { return }
        if (try? await request("/api/usage/accounts", method: "PUT", body: ["accounts": rows])) != nil { lastAccountUsageSent = signature }
    }
    private func store_label(_ account: AccountProfile) -> String { account.name.components(separatedBy: " · ").first ?? account.name }

    /// Live prices of the saved cloud models and the prepaid balance, checked by your server (scripts/price_refresh.py).
    @MainActor func refreshPriceStatus() async {
        guard syncConfigured, let status = try? await request("/api/prices") else { return }
        var changed = false
        for (id, entry) in status["prices"] as? [String: [String: Any]] ?? [:] {
            guard let i = (entry["in"] as? NSNumber)?.doubleValue, let o = (entry["out"] as? NSNumber)?.doubleValue else { continue }
            let new = ModelPrice(input: i, output: o)
            if prices[id] != new { prices[id] = new; changed = true }
        }
        if changed { saveCloudCatalog() }
        // This Mac reads its own balance when it has a key; otherwise it shows the one your server read.
        if KeyVault.read("openrouter") == nil, let c = status["credits"] as? [String: Any],
           let left = (c["left"] as? NSNumber)?.doubleValue, let total = (c["total"] as? NSNumber)?.doubleValue { credits = (left, total) }
    }

    @MainActor @discardableResult func addServerCodexModels() async -> Bool {
        guard syncConfigured, let catalog = try? await request("/api/models") else { return false }
        let found = ModelFacts.parse(catalog: catalog)
        // your server adds speeds and fit figures on top of what the web said.
        if !found.isEmpty {
            var merged = found
            for (key, f) in catalogFacts where merged[key] == nil { merged[key] = f }
            for (key, f) in catalogFacts where (merged[key]?.desc?.count ?? 0) < (f.desc?.count ?? 0) { merged[key]?.desc = f.desc }
            catalogFacts = merged; saveFacts()
        }
        var tags: [String: String] = [:]
        for (slug, provider) in [("claude", Provider.claude), ("codex", .codex), ("openrouter", .openrouter)] {
            for m in catalog[slug] as? [[String: Any]] ?? [] {
                guard let id = m["id"] as? String else { continue }
                let value = (m["vision"] as? Bool == true ? "v" : "") + (m["thinking"] as? Bool == true ? "t" : "")
                if !value.isEmpty { tags[provider.rawValue + "|" + id] = value }
            }
        }
        if !tags.isEmpty { modelTags = tags; UserDefaults.standard.set(tags, forKey: "model.tags") }
        serverCodexModels = (catalog["codex"] as? [[String: Any]] ?? []).compactMap { m in
            guard let id = m["id"] as? String, id != "default" else { return nil }
            return ModelOption(id: id, name: m["name"] as? String ?? id, provider: .codex)
        }
        // Remembered, so they are still listed when your server cannot be reached.
        UserDefaults.standard.set(serverCodexModels.map { [$0.id, $0.name] }, forKey: "server.codex")
        mergeServerCodexModels()
        return true
    }
    /// Adds Codex models this Mac's own cached list is missing: those your server reported, and any you
    /// starred on another device.
    func mergeServerCodexModels() {
        if serverCodexModels.isEmpty {
            serverCodexModels = (UserDefaults.standard.array(forKey: "server.codex") as? [[String]] ?? [])
                .compactMap { $0.count == 2 && $0[0] != "default" ? ModelOption(id: $0[0], name: $0[1], provider: .codex) : nil }
        }
        var have = Set(models.filter { $0.provider == .codex }.map(\.id))
        let starred = favorites.filter { $0.hasPrefix("gpt-") }.sorted(by: >).map { ModelOption(id: $0, name: Self.codexName($0), provider: .codex) }
        let extra = (serverCodexModels + starred).filter { have.insert($0.id).inserted }
        if !extra.isEmpty {
            // Ahead of the cached ones, so the newest are near the top.
            let at = models.firstIndex { $0.provider == .codex } ?? 0
            models.insert(contentsOf: extra, at: at)
        }
    }
    /// "gpt-6.2-astra" becomes "GPT-6.2-Astra", matching how Codex writes names.
    static func codexName(_ id: String) -> String {
        id.split(separator: "-").enumerated().map { i, part in i == 0 ? part.uppercased() : part.first?.isNumber == true ? String(part) : part.capitalized }.joined(separator: "-")
    }

    /// System prompts, stars and ticked models move within a few seconds, not with the slower chat sync.
    @MainActor func syncPrefsSoon() async {
        guard canSaveState, syncConfigured, !RemoteOllama.usingAway else { return }
        try? await syncPrefs()
    }

    func startSyncLoop() {
        // your server's models first, before anything that might wait on an unreachable address.
        Task { @MainActor [weak self] in
            self?.showSavedPCModels()
            await self?.refreshPCModels()
        }
        Task { @MainActor [weak self] in
            while self != nil {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await self?.syncPrefsSoon()
            }
        }
        Task { @MainActor [weak self] in
            while self != nil {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                await self?.pushAccountUsage()
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self?.mergeServerCodexModels()
            Task { @MainActor [weak self] in await self?.refreshWebFacts() }
            var haveServerList = false
            while let self {
                if !haveServerList { haveServerList = await self.addServerCodexModels() }
                await self.refreshPCModels()
                await self.refreshPriceStatus()
                await self.mirrorDue()
                try? await Task.sleep(nanoseconds: 45_000_000_000)
            }
        }
        // Chats move within a few seconds, on their own so a slow project copy never holds them up.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            while let self {
                await self.syncNow()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
}

/// Settings control for the server address and token. The token goes to the Keychain only.
struct SyncControls: View {
    @EnvironmentObject var store: Store
    @State private var url = UserDefaults.standard.string(forKey: "sync.url") ?? Store.syncDefaultURL
    @State private var token = ""
    @AppStorage("mirror.enabled") private var mirrorOn = true
    @State private var awayText = ""
    @State private var awayNote = ""
    @State private var awayPassword = ""
    @State private var awayPasswordSaved = RemoteOllama.awayPasswordSaved
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextField(LocalServerConfig.placeholderURL, text: $url).textFieldStyle(.roundedBorder).frame(maxWidth: 230)
            SecureField(store.syncConfigured ? "Token saved (paste to replace)" : "Paste the server token", text: $token).textFieldStyle(.roundedBorder).frame(maxWidth: 230)
            Toggle("Copy project folders to your server", isOn: $mirrorOn).font(.system(size: 11))
            HStack {
                if store.syncConfigured { Button("Forget token") { try? KeyVault.save("", account: "sync-token"); store.syncStatus = "Token removed." } }
                Button("Save and sync") {
                    UserDefaults.standard.set(url, forKey: "sync.url")
                    let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { try? KeyVault.save(t, account: "sync-token"); token = "" }
                    Task { await store.syncNow() }
                }
            }
            HStack(spacing: 6) {
                TextField("Away address (from the email)", text: $awayText).textFieldStyle(.roundedBorder).frame(maxWidth: 182)
                Button("Use") {
                    guard let found = RemoteOllama.pasted(awayText) else { awayNote = "Paste the https address ending in trycloudflare.com."; return }
                    UserDefaults.standard.set(found.url, forKey: "away.url")
                    if let key = found.token { try? KeyVault.save(key, account: "away-token") }
                    awayText = ""
                    if RemoteOllama.awayToken()?.isEmpty != false { awayNote = "Saved. Paste the full link once so the token is saved too."; return }
                    awayNote = "Saved. Checking your server."
                    Task { await store.refreshPCModels(); awayNote = store.pcStatus.isEmpty ? "Connected at home." : store.pcStatus }
                }
            }
            HStack(spacing: 6) {
                SecureField(awayPasswordSaved ? "Saved" : "Away password", text: $awayPassword).textFieldStyle(.roundedBorder).frame(maxWidth: 140)
                Button("Save") {
                    let value = awayPassword.trimmingCharacters(in: .newlines)
                    guard !value.isEmpty else { return }
                    do { try KeyVault.save(value, account: "away-password"); awayPassword = ""; awayPasswordSaved = true; awayNote = "Away password saved in the Keychain." }
                    catch { awayNote = "Keychain could not save it." }
                }.disabled(awayPassword.isEmpty)
                if awayPasswordSaved { Button("Clear") { try? KeyVault.save("", account: "away-password"); awayPasswordSaved = false; awayNote = "Away password cleared." } }
            }
            if !awayNote.isEmpty { Text(awayNote).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 230, alignment: .trailing) }
        }.controlSize(.small)
    }
}
