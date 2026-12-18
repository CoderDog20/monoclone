import Foundation

/// Where a chat's replies are produced. A chat that was started on your server is always served there,
/// from every client; this Mac never launches an agent for it.
enum RunTarget: Equatable {
    case local, server
    static func of(_ session: Session) -> RunTarget { session.servedBy == "server" && session.incognito != true ? .server : .local }
}

/// The calls a server-served chat needs. Injected in tests; the live one talks to the sync server.
protocol RemoteTransport {
    func json(_ path: String, method: String, body: [String: Any]?) async throws -> [String: Any]
    /// Server-sent events of one reply. Returns when the server closes the stream.
    @MainActor func stream(_ path: String, body: [String: Any], onEvent: @escaping ([String: Any]) -> Void) async throws
}

struct RemoteFailure: LocalizedError {
    let reachable: Bool
    let text: String
    var errorDescription: String? { text }
}

enum RemoteRun {
    static let unreachableText = "This chat runs on your server, which could not be reached. Check Tailscale and try again."

    static let noPasswordText = "This chat runs on your server. Away from home, enter the away password in Settings > Connections, or connect to Tailscale or home Wi-Fi."
    static let passwordRejectedText = "The away password was not accepted."
    static let oldServerText = "Your server needs the latest server update for chats away from home."
    static let passwordHeader = "X-MonoClone-Password"

    /// Adds the token, and (only for the away address) the away password. Home and Tailscale requests never carry it.
    static func authorize(_ req: inout URLRequest, token: String, away: Bool, password: String?) {
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if away, let password, !password.isEmpty { req.setValue(password, forHTTPHeaderField: passwordHeader) }
    }

    /// What a non-200 answer means to the person. `body` is the (small) error reply.
    static func failure(status: Int, away: Bool, retryAfter: Int?, body: [String: Any]?) -> RemoteFailure {
        if status == 422 { return RemoteFailure(reachable: true, text: "Project folder unavailable. Try again shortly.") }
        if status == 409 { return RemoteFailure(reachable: true, text: "This chat is already running on your server.") }
        if away {
            if status == 429 {
                let minutes = max(1, Int((Double(retryAfter ?? body?["retryAfter"] as? Int ?? 900) / 60).rounded(.up)))
                return RemoteFailure(reachable: true, text: "Too many wrong tries. Try again in \(minutes) minute\(minutes == 1 ? "" : "s").")
            }
            if status == 401 { return RemoteFailure(reachable: true, text: body?["error"] as? String == "password" ? passwordRejectedText : "The server rejected the token.") }
            if status == 404 || status == 400 { return RemoteFailure(reachable: true, text: oldServerText) }
        }
        if status == 401 { return RemoteFailure(reachable: true, text: "The server rejected the token.") }
        return RemoteFailure(reachable: true, text: "Your server answered \(status).")
    }

    /// Same words the server and phone use for each permission.
    static func wire(_ p: Permission) -> String {
        switch p {
        case .readOnly: "readOnly"
        case .supervised: "supervised"
        case .autoEdits: "autoEdits"
        case .auto: "auto"
        case .full: "full"
        }
    }

    static func wire(_ e: Effort) -> String {
        [Effort.ultracode, .ultrathink].contains(e) ? "high" : e.rawValue.lowercased().replacingOccurrences(of: "extra high", with: "xhigh")
    }

    /// The /api/chat body. The folder and title are left out on purpose: they belong to the server's copy
    /// (a Mac path would replace the real working folder there).
    /// The composer's Plan mode puts this line in front of the words; the server needs the flag as well.
    static let planPrefix = "Plan only, do not edit files.\n"
    static func isPlan(_ text: String) -> Bool { text.hasPrefix(planPrefix) }

    nonisolated(unsafe) static var lastPlan: [UUID: Bool] = [:]
    /// Plan state of a turn. Persistent mode's automatic turns carry no prefix, so they keep the last real turn's state
    /// (a Plan chat never drifts into full access on its own).
    static func plan(for id: UUID, text: String) -> Bool {
        if text == Persistent.prompt { return lastPlan[id] ?? false }
        let on = isPlan(text); lastPlan[id] = on; return on
    }

    static func chatBody(session: Session, text: String, model: ModelOption, permission: Permission, effort: Effort, plan: Bool = false) -> [String: Any] {
        var body: [String: Any] = ["sessionId": SyncCodec.id(session.id), "prompt": text, "permission": wire(plan ? .readOnly : permission), "effort": wire(effort), "client": "mac", "canApprove": true,
            "model": ["id": RemoteOllama.plain(model.id), "name": RemoteOllama.plain(model.name), "provider": SyncCodec.slugs[model.provider] ?? "claude"]]
        if plan { body["planMode"] = true }
        if let project = session.projectID { body["projectId"] = project }
        return body
    }
}

/// The real transport: the sync server's address and token (home or away), as `Store.request` uses.
struct LiveRemoteTransport: RemoteTransport {
    let store: Store
    func json(_ path: String, method: String, body: [String: Any]?) async throws -> [String: Any] {
        guard await store.syncConfigured else { throw RemoteFailure(reachable: false, text: RemoteRun.unreachableText) }
        let away = await MainActor.run { RemoteOllama.usingAway && !RemoteOllama.away.isEmpty }
        guard away else {
            do { return try await store.request(path, method: method, body: body) }
            catch let e as URLError { throw RemoteFailure(reachable: false, text: e.localizedDescription) }
        }
        let (target, token, password) = await MainActor.run { (RemoteOllama.away, RemoteOllama.awayToken(), RemoteOllama.awayPassword()) }
        guard let token, let url = URL(string: target + path) else { throw RemoteFailure(reachable: false, text: RemoteRun.unreachableText) }
        guard let password, !password.isEmpty else { throw RemoteFailure(reachable: true, text: RemoteRun.noPasswordText) }
        var req = URLRequest(url: url, timeoutInterval: 20); req.httpMethod = method
        RemoteRun.authorize(&req, token: token, away: true, password: password)
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body); req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) } catch { throw RemoteFailure(reachable: false, text: RemoteRun.unreachableText) }
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard code == 200 else { throw RemoteRun.failure(status: code, away: true, retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) }, body: parsed) }
        return parsed ?? [:]
    }
    @MainActor func stream(_ path: String, body: [String: Any], onEvent: @escaping ([String: Any]) -> Void) async throws {
        let (syncOK, away, address) = await MainActor.run { (store.syncConfigured, RemoteOllama.usingAway && !RemoteOllama.away.isEmpty, store.syncURL) }
        let password = away ? await MainActor.run { RemoteOllama.awayPassword() } : nil
        guard syncOK, let token = away ? RemoteOllama.awayToken() : KeyVault.read("sync-token"),
              let url = URL(string: (away ? RemoteOllama.away : address) + path) else { throw RemoteFailure(reachable: false, text: RemoteRun.unreachableText) }
        if away, (password ?? "").isEmpty { throw RemoteFailure(reachable: true, text: RemoteRun.noPasswordText) }
        var req = URLRequest(url: url, timeoutInterval: 900); req.httpMethod = "POST"
        RemoteRun.authorize(&req, token: token, away: away, password: password)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await URLSession.shared.bytes(for: req) }
        catch { throw RemoteFailure(reachable: false, text: RemoteRun.unreachableText) }
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        guard code == 200 else {
            var raw = Data()
            for try await byte in bytes { raw.append(byte); if raw.count > 2048 { break } }
            throw RemoteRun.failure(status: code, away: away, retryAfter: http?.value(forHTTPHeaderField: "Retry-After").flatMap { Int($0) },
                                    body: try? JSONSerialization.jsonObject(with: raw) as? [String: Any])
        }
        for try await line in bytes.lines where line.hasPrefix("data:") {
            if let d = line.dropFirst(5).data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { onEvent(j) }
        }
    }
}

extension Store {
    var remote: RemoteTransport { remoteTransport ?? LiveRemoteTransport(store: self) }

    /// Starts a reply for a chat your server serves. Nothing here can launch a CLI, a Process or a local model.
    func sendRemote(_ t: String, attachments: [URL], at i: Int) {
        let id = sessions[i].id
        let model = id == selected ? self.model : sessions[i].model
        let permission = effectivePermission(sessions[i], provider: model.provider)
        let accountID = id == selected ? self.accountID : (sessions[i].accountID ?? "existing")
        sessions[i].model = model
        sessions[i].messages.append(Message(role: .user, text: t, attachments: attachments))
        sessions[i].messages.append(Message(role: .agent, text: "", done: false, by: model, requestedPermission: permission))
        sessions[i].working = true
        runningWith[id] = RunningWith(model: model, permission: permission, account: accountID)
        let body = RemoteRun.chatBody(session: sessions[i], text: t, model: model, permission: permission, effort: effort, plan: RemoteRun.plan(for: id, text: t))
        persist()
        remoteTasks[id] = Task { @MainActor [weak self] in await self?.runRemote(id, body: body, startedAt: Date()) }
    }

    /// Hands a message to the reply running on your server, like the phone does. When it cannot be read in place it waits its turn in the queue.
    func offerRemoteFollowUp(_ id: UUID, model: ModelOption, permission: Permission) {
        guard let item = queued[id]?.first, item.handed == nil, item.attachments.isEmpty,
              !item.text.hasPrefix("/") else { return }
        let text = item.text
        let plan = RemoteRun.isPlan(text)
        let body: [String: Any] = ["sessionId": SyncCodec.id(id), "text": text, "permission": RemoteRun.wire(plan ? .readOnly : permission), "planMode": plan,
            "model": ["id": RemoteOllama.plain(model.id), "name": RemoteOllama.plain(model.name), "provider": SyncCodec.slugs[model.provider] ?? "claude"]]
        let transport = remote
        queued[id]?[0].handed = text
        Task { @MainActor [weak self] in
            let response = try? await transport.json("/api/steer", method: "POST", body: body)
            guard response?["ok"] as? Bool != true, let self,
                  let index = self.queued[id]?.firstIndex(where: { $0.id == item.id }) else { return }
            self.queued[id]?[index].handed = nil
        }
    }

    /// Stop on a chat your server serves: the server cancels the reply and its workers.
    func stopRemote(_ id: UUID) {
        let body: [String: Any] = ["sessionId": SyncCodec.id(id)], transport = remote
        Task {
            _ = try? await transport.json("/api/stop", method: "POST", body: body)
            if self.isLeadChat(self.sessions.first { $0.id == id } ?? Session(folder: "", model: self.model)) { _ = try? await transport.json("/api/workers/stop", method: "POST", body: body) }
        }
    }

    /// Takes the server's copy of the chat while the reply runs, through the same decode as sync.
    @MainActor func pullRemote(_ id: UUID, _ transport: RemoteTransport, final: Bool = false) async {
        guard let full = try? await transport.json("/api/sessions/" + SyncCodec.id(id), method: "GET", body: nil),
              !Task.isCancelled,
              let index = sessions.firstIndex(where: { $0.id == id }),
              var fresh = SyncCodec.decode(full, existing: sessions[index]) else { return }
        // The server may not have written the new messages yet; never swap in an older copy.
        guard fresh.messages.count >= sessions[index].messages.count else { return }
        let current = sessions[index]
        guard SyncCodec.keepsUserTurns(current, fresh) else { return }
        if !final, fresh.messages.count == current.messages.count,
           let last = current.messages.last, last.role == .agent, let i = fresh.messages.indices.last {
            // A snapshot can lag SSE by a disk flush. Keep the longer prefix.
            if last.text.hasPrefix(fresh.messages[i].text) { fresh.messages[i].text = last.text }
            if let thought = last.thinking, thought.hasPrefix(fresh.messages[i].thinking ?? "") {
                fresh.messages[i].thinking = thought
            }
        }
        fresh.working = current.working
        sessions[index] = fresh
    }

    @MainActor func runRemote(_ id: UUID, body: [String: Any], startedAt: Date) async {
        let transport = remote
        var complete = false, code = 0, heard = false, failure: RemoteFailure?
        var streamed = "", thoughts = ""
        let initialCount = sessions.first { $0.id == id }?.messages.count
        let live = LiveText(floor: 0.06) { [weak self] text, thinking in
            streamed += text
            thoughts += thinking
            self?.mutate(id) { session in
                guard session.messages.count == initialCount, let i = session.messages.indices.last,
                      session.messages[i].role == .agent else { return }
                // A poll might already contain some of this batch.
                if streamed.hasPrefix(session.messages[i].text) { session.messages[i].text = streamed }
                if !thoughts.isEmpty, thoughts.hasPrefix(session.messages[i].thinking ?? "") {
                    session.messages[i].thinking = thoughts
                }
            }
        }
        var split = false
        let poller = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: self?.remotePollNanos ?? 1_000_000_000)
                if Task.isCancelled { return }
                await self?.pullRemote(id, transport)
            }
        }
        do {
            try await transport.stream("/api/chat", body: body) { [weak self] ev in
                heard = true
                switch ev["t"] as? String ?? "" {
                case "text" where !split: if let piece = ev["v"] as? String { live.add(piece) }
                case "think" where !split: if let piece = ev["v"] as? String { live.add(thinking: piece) }
                case "replace" where !split:
                    live.flush()
                    if let replacement = ev["v"] as? String {
                        streamed = replacement
                        self?.mutate(id) { session in
                            if session.messages.count == initialCount, let i = session.messages.indices.last, session.messages[i].role == .agent {
                                session.messages[i].text = replacement
                            }
                        }
                    }
                case "approve":
                    if let key = ev["id"] as? String, let path = ev["path"] as? String, let content = ev["content"] as? String {
                        self?.remoteApprovals[id] = RemoteApproval(id: key, title: ev["title"] as? String, path: path, content: content)
                    }
                case "approved":
                    if self?.remoteApprovals[id]?.id == ev["id"] as? String { self?.remoteApprovals[id] = nil }
                case "done": complete = true; code = ev["code"] as? Int ?? 0
                case "delivered":
                    live.flush(); split = true
                    // A queued message was read by the running reply; the next poll shows it in the chat.
                    if let self, let words = ev["v"] as? String,
                       self.queued[id]?.first?.handed == words {
                        self.queued[id]?.removeFirst()
                        if let running = self.runningWith[id] {
                            self.offerRemoteFollowUp(id, model: running.model, permission: running.permission)
                        }
                    }
                default: break
                }
            }
        } catch let e as RemoteFailure { failure = e } catch { failure = RemoteFailure(reachable: false, text: error.localizedDescription) }
        live.flush()
        // The stream may drop while the job goes on there (a sleeping Mac, Wi-Fi). Keep following the chat until the server says it ended.
        if !complete, failure?.reachable != true, heard {
            var misses = 0
            while misses < 6, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4 * (remotePollNanos))
                guard !Task.isCancelled else { break }
                guard let full = try? await transport.json("/api/sessions/" + SyncCodec.id(id), method: "GET", body: nil) else { misses += 1; continue }
                misses = 0
                if full["working"] as? Bool != true { complete = true; break }
            }
            if !complete { failure = RemoteFailure(reachable: false, text: RemoteRun.unreachableText) }
        }
        poller.cancel()
        if complete { await pullRemote(id, transport, final: true) }
        // No acknowledgement arrived. Delivery is uncertain until sync reconciles the chat.
        let unsent = !complete && !heard ? (body["prompt"] as? String) : nil
        finishRemote(id, status: complete ? Int32(code) : 1, note: complete ? nil : (failure?.reachable == false ? RemoteRun.unreachableText : failure?.text), startedAt: startedAt, unsent: unsent)
    }

    @MainActor func answerRemoteApproval(_ chat: UUID, approved: Bool) async {
        guard let review = remoteApprovals[chat], !review.sending else { return }
        remoteApprovals[chat]?.sending = true
        remoteApprovals[chat]?.failed = false
        do {
            _ = try await remote.json("/api/desktop/approve", method: "POST", body: ["id": review.id, "ok": approved])
            if remoteApprovals[chat]?.id == review.id { remoteApprovals[chat] = nil }
        } catch {
            if remoteApprovals[chat]?.id == review.id {
                remoteApprovals[chat]?.sending = false
                remoteApprovals[chat]?.failed = true
            }
        }
    }

    /// The reply ended (or could not run). Mirrors the local end-of-reply steps that apply to a chat served elsewhere.
    @MainActor func finishRemote(_ id: UUID, status: Int32, note: String?, startedAt: Date, unsent: String? = nil) {
        remoteTasks[id] = nil
        remoteApprovals[id] = nil
        runningWith[id] = nil
        // The next sync uses the server copy. Remove the optimistic pair and
        // return it to the box so it is not lost or shown as sent.
        if let unsent {
            mutate(id) {
                let n = $0.messages.count
                if n >= 2, $0.messages[n - 1].role == .agent, $0.messages[n - 1].text.isEmpty, $0.messages[n - 2].role == .user, $0.messages[n - 2].text == unsent {
                    $0.messages.removeLast(2)
                }
            }
            let recovered = unsent.hasPrefix(RemoteRun.planPrefix) ? String(unsent.dropFirst(RemoteRun.planPrefix.count)) : unsent
            let typed = drafts[id] ?? ""
            if typed != recovered { setDraft(typed.isEmpty ? recovered : recovered + "\n\n" + typed, for: id) }
        }
        mutate(id) {
            if let note {
                // An empty placeholder becomes the explanation; anything already there stays.
                let last = $0.messages.count - 1
                if last >= 0, $0.messages[last].role == .agent, $0.messages[last].text.isEmpty { $0.messages[last].text = note }
                else { $0.messages.append(Message(role: .agent, text: note)) }
            }
            if let last = $0.messages.indices.last, $0.messages[last].role == .agent {
                $0.messages[last].done = true
                if $0.messages[last].took == nil { $0.messages[last].took = Date().timeIntervalSince(startedAt) }
                $0.messages[last].background = nil
            }
            $0.working = false
        }
        if let session = sessions.first(where: { $0.id == id }) { Notifier.turnFinished(title: session.title, failed: status != 0) }
        persist()
        if var waiting = queued[id], !waiting.isEmpty {
            if status == 0 {
                let next = waiting.removeFirst()
                queued[id] = waiting.map { QueuedMessage(text: $0.text, attachments: $0.attachments) }
                send(next.text, attachments: next.attachments, to: id)
            } else {
                queued[id] = waiting.map { QueuedMessage(text: $0.text, attachments: $0.attachments) }
            }
        }
        persistentContinue(id, status: status)
    }
}

struct RemoteApproval: Identifiable {
    let id: String
    let title: String?
    let path: String
    let content: String
    var sending = false
    var failed = false
}
