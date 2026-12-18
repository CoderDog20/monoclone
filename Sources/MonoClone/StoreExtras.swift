import SwiftUI

/// Split view, project lead routing and question popups. The state lives in `Store`; the behavior is here.
extension Store {
    // MARK: Split view (several chats side by side)

    /// Chats shown side by side, in order, without any that no longer exist. Fewer than two means no split.
    var livePanes: [UUID] { panes.filter { id in sessions.contains { $0.id == id } } }

    /// Drag a chat in (or use "Open side by side"). Up to six; when full, the new chat takes the focused pane.
    func openInSplit(_ id: UUID) {
        guard sessions.contains(where: { $0.id == id }) else { return }
        var list = livePanes
        if list.isEmpty {
            guard let current = selected, current != id, sessions.contains(where: { $0.id == current }) else { select(id); return }
            list = [current, id]
        } else if !list.contains(id) {
            if list.count >= SplitLayout.maxPanes {
                list[selected.flatMap { list.firstIndex(of: $0) } ?? list.count - 1] = id
            } else { list.append(id) }
        }
        panes = list
        select(id)
    }

    /// Takes a chat out of the split. The last two panes going down to one leaves split view.
    func closePane(_ id: UUID) {
        let list = livePanes
        guard let at = list.firstIndex(of: id) else { return }
        var rest = list; rest.remove(at: at)
        if rest.count <= 1 {
            panes = []
            if let only = rest.first { select(only) }
            return
        }
        panes = rest
        if selected == id { select(rest[min(at, rest.count - 1)]) }
    }

    /// The + in the top bar: a fresh chat as one more pane.
    func splitNew() {
        var keep = livePanes
        if keep.isEmpty, let current = selected { keep = [current] }
        panes = []   // so the new chat is added, not swapped in for the focused one
        newSession()
        if let fresh = selected, !keep.contains(fresh) {
            if keep.count >= SplitLayout.maxPanes { keep[keep.count - 1] = fresh } else { keep.append(fresh) }
        }
        panes = keep.count >= 2 ? keep : []
    }

    /// Called whenever `selected` changes: in a split, a chat chosen from the sidebar takes the focused pane's place.
    func paneFollowSelection(from old: UUID?) {
        guard panes.count >= 2, let new = selected, !panes.contains(new) else { return }
        if let old, let at = panes.firstIndex(of: old) { panes[at] = new } else { panes[0] = new }
    }

    /// A chat being dragged out of the sidebar. A drop only counts shortly after the drag began.
    func beginDrag(_ id: UUID) { draggingSession = (id, Date()) }
    func takeDraggedSession() -> UUID? {
        defer { draggingSession = nil }
        guard let drag = draggingSession, Date().timeIntervalSince(drag.at) < 120 else { return nil }
        return drag.id
    }

    // MARK: /btw (a side question that stays out of the chat)

    /// What a side question is sent with: the recent chat, then the question. Pure, so it can be tested.
    static func btwPrompt(question: String, history: [(who: String, text: String)]) -> String {
        let recent = history.suffix(10).map { "\($0.who): " + String($0.text.prefix(1200)) }.joined(separator: "\n\n")
        return """
        This is a quick side question, asked while another chat goes on. Answer it briefly from what you know and from the chat below. \
        Do not use tools, run commands or change any files.

        Recent chat:
        \(recent.isEmpty ? "(empty)" : recent)

        Side question: \(question)
        """
    }

    /// Asks the current chat's model in a throwaway chat. Nothing is added to the chat you are in.
    func startBtw(_ question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let from = current else { return }
        endBtw()
        var side = Session(project: from.project, folder: from.folder, model: from.model)
        side.incognito = true; side.side = true; side.title = "btw"
        sessions.append(side)
        btw = (q, side.id, from.id)
        let history = from.messages.filter { !$0.text.isEmpty }.map { (who: $0.role == .user ? "User" : "Assistant", text: $0.text) }
        send(Self.btwPrompt(question: q, history: history), attachments: [], to: side.id)
    }

    /// Closes the side answer and throws its chat away.
    func endBtw() {
        guard let side = btw?.side else { return }
        btw = nil
        stop(side)
        sessions.removeAll { $0.id == side }
    }

    // MARK: Questions

    /// Shows a popup and waits for the answer (nil if skipped or the chat was stopped).
    @MainActor func askAndWait(title: String, question: String, options: [String], sessionID: UUID?) async -> String? {
        await withCheckedContinuation { continuation in
            pendingAsks.append(AskRequest(sessionID: sessionID, title: title, question: question, options: options) { continuation.resume(returning: $0) })
            Notifier.needsAnswer(title: title)
        }
    }

    /// The question to show in the box of this chat (see `AskDockPick`). A question a reply ended with
    /// (on this Mac or on any other device) shows while it is still the newest message of its chat.
    func askFor(_ chat: UUID?) -> AskRequest? {
        if let waiting = AskDockPick.pick(pendingAsks, for: chat, visible: Set(panes.count >= 2 ? livePanes : selected.map { [$0] } ?? [])) { return waiting }
        guard let chat, let session = sessions.first(where: { $0.id == chat }), let open = Self.openAsk(session) else { return nil }
        let writer = open.message.by ?? session.model
        var request = AskRequest(sessionID: chat, title: compactModelName(writer) + " asks", question: open.ask.question, options: open.ask.options) { _ in }
        request.id = open.message.id   // stable, so typing in the box survives redraws
        return request
    }

    /// The question still waiting in a chat: the newest message is a finished reply that ends with one nobody skipped.
    static func openAsk(_ s: Session) -> (message: Message, ask: AskQuestion)? {
        guard !s.working, let last = s.messages.last, last.role == .agent, last.done, let ask = last.ask, ask.closed != true else { return nil }
        return (last, ask)
    }

    func answerAsk(_ id: UUID, _ answer: String?) {
        if let at = pendingAsks.firstIndex(where: { $0.id == id }) { pendingAsks.remove(at: at).onAnswer(answer); return }
        // A question kept in the chat itself.
        guard let i = sessions.firstIndex(where: { $0.messages.last?.id == id }) else { return }
        let chat = sessions[i].id
        if let answer, !answer.isEmpty { send(answer, attachments: [], to: chat); return }
        sessions[i].messages[sessions[i].messages.count - 1].ask?.closed = true
        persist()
    }

    /// Sending anything to a chat answers its open question, so the box stops offering it (here and on synced devices).
    func dismissAsk(in i: Int) {
        cancelAsks(for: sessions[i].id)
        guard let last = sessions[i].messages.indices.last, sessions[i].messages[last].ask != nil,
              sessions[i].messages[last].ask?.closed != true else { return }
        sessions[i].messages[last].ask?.closed = true
        persist()
    }

    func cancelAsks(for session: UUID) {
        let mine = pendingAsks.filter { $0.sessionID == session }
        pendingAsks.removeAll { $0.sessionID == session }
        mine.forEach { $0.onAnswer(nil) }
    }

    /// A finished reply that ends with a question block: the block leaves the text and is kept with the reply,
    /// so the chat box offers it here and on every other device until it is answered or skipped.
    func captureAsk(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), let last = sessions[i].messages.indices.last,
              sessions[i].messages[last].role == .agent else { return }
        let found = AskUser.extract(sessions[i].messages[last].text)
        guard let ask = found.ask else { return }
        sessions[i].messages[last].text = found.clean
        sessions[i].messages[last].ask = ask
        persist()
        Notifier.needsAnswer(title: sessions[i].title)
    }

    // MARK: Project lead routing

    private static let blockedKey = "autoroute.blocked.v1", claudeModelKey = "autoroute.claudeModel", currentKey = "autoroute.current.v1"

    /// The Claude model a project lead uses when it moves a chat that was on Codex or the cloud back to Claude.
    var autoClaudeModel: ModelOption {
        get { UserDefaults.standard.string(forKey: Self.claudeModelKey).flatMap { id in models.first { $0.id == id && $0.provider == .claude } } ?? ModelOption.fallback }
        set { UserDefaults.standard.set(newValue.id, forKey: Self.claudeModelKey) }
    }
    var codexModel: ModelOption { models.first { $0.provider == .codex } ?? ModelOption(id: "default", name: "Codex", provider: .codex) }

    var autoBlocked: [String: Date] {
        get { (UserDefaults.standard.data(forKey: Self.blockedKey).flatMap { try? JSONDecoder().decode([String: Date].self, from: $0) } ?? [:]).filter { $0.value > Date() } }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: Self.blockedKey) }
    }
    /// The source used last. It stays in use until it is used up.
    var autoCurrent: AutoRoute.Source? {
        get { UserDefaults.standard.data(forKey: Self.currentKey).flatMap { try? JSONDecoder().decode(AutoRoute.Source.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.currentKey) }
    }

    func routesLead(_ session: Session) -> Bool {
        session.incognito != true && session.side != true && isLeadChat(session)
    }

    /// The subscriptions: each enabled Claude and Codex account that is not known to be signed out.
    func autoSources() -> [AutoRoute.Source] {
        let usable = accounts.filter { $0.enabled && $0.reportsUsage && signIn[$0.loginKey]?.signedIn != false }
        // Claude logins first, then Codex, each in the order the user arranged them.
        return (usable.filter { $0.kind == .claude } + usable.filter { $0.kind == .codex }).map(AutoRoute.Source.login)
    }

    func blockAuto(_ source: AutoRoute.Source, limit: AutoRoute.Limit) {
        var blocked = autoBlocked
        let now = Date()
        blocked[source.key] = limit.resetsAt.flatMap { $0 > now ? $0 : nil }
            ?? AutoRoute.blockedUntil(source, usage: usage, now: now)
        autoBlocked = blocked
        if autoCurrent == source { autoCurrent = nil }
    }

    /// Resume the most recent user message, including a follow-up Claude already accepted.
    func autoRetry(_ id: UUID, source: AutoRoute.Source, limit: AutoRoute.Limit) -> Bool {
        guard let i = sessions.firstIndex(where: { $0.id == id }), routesLead(sessions[i]),
              var reply = sessions[i].messages.last, reply.role == .agent,
              let request = sessions[i].messages.dropLast().last, request.role == .user else { return false }
        blockAuto(source, limit: limit)
        let hasWork = !reply.text.split(whereSeparator: \.isNewline).allSatisfy {
            AutoRoute.looksRateLimited(String($0)) || $0.trimmingCharacters(in: .whitespaces).isEmpty
        } || reply.activities?.isEmpty == false || reply.thinking?.isEmpty == false
        if hasWork {
            reply.done = true
            reply.background = nil
            if let activities = reply.activities {
                reply.activities = activities.map {
                    var activity = $0
                    if activity.status == "running" { activity.status = "interrupted" }
                    return activity
                }
            }
            sessions[i].messages[sessions[i].messages.count - 1] = reply
        } else {
            sessions[i].messages.removeLast()
        }
        sessions[i].working = false
        // Anything offered to the old process but never acknowledged stays in the queue.
        if let waiting = queued[id] {
            queued[id] = waiting.map { QueuedMessage(text: $0.text, attachments: $0.attachments) }
        }
        persist()
        send(request.text, attachments: request.attachments, to: id, continuing: true)
        return true
    }

    /// Leaves a visible reason when no subscription or approved cloud model can take the message.
    func noteAutoStopped(_ id: UUID, text: String, attachments: [URL], continuing: Bool, reason: String) {
        guard routing.contains(id), let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        if sessions[i].messages.isEmpty { sessions[i].title = String(text.prefix(40)) }
        if !continuing { sessions[i].messages.append(Message(role: .user, text: text, attachments: attachments)) }
        sessions[i].messages.append(Message(role: .agent, text: reason))
        persist()
    }

    /// Decides where the next message goes. nil means it was not sent (you said no, or nothing was available);
    /// the reason has been added to the chat.
    @MainActor func autoRoutePick(for id: UUID, token: UUID, text: String, attachments: [URL], continuing: Bool) async -> AutoRoute.Decision? {
        guard sessions.contains(where: { $0.id == id }) else { return nil }
        let sources = autoSources()
        if !continuing {
            let missing = sources.filter { autoBlocked[$0.key] == nil && usage[$0.fiveHourKey] == nil && usage[$0.weekKey] == nil }
            if !missing.isEmpty {
                await Self.waitForUsage(missing) { source in
                    await self.refreshUsage(provider: source.provider, accountID: source.account)
                }
            }
        }
        guard routeTokens[id] == token, let chat = sessions.first(where: { $0.id == id }) else { return nil }
        // The model you picked wins: stay on its provider (Claude or Codex) while that still has room,
        // and only move to another subscription when it is used up.
        let sameProvider = sources.filter { $0.provider == chat.model.provider }
        let stickyHere = autoCurrent.flatMap { $0.provider == chat.model.provider ? $0 : nil }
        if let source = AutoRoute.pick(from: sameProvider, usage: usage, blocked: autoBlocked, sticky: stickyHere)
            ?? AutoRoute.pick(from: sources, usage: usage, blocked: autoBlocked, sticky: autoCurrent) {
            cloudApproved.remove(id)
            autoCurrent = source
            if source.provider == .codex {
                let model = chat.model.provider == .codex ? chat.model : codexModel
                return AutoRoute.Decision(model: model, account: source.account, source: source)
            }
            let model = chat.model.provider == .claude ? chat.model : autoClaudeModel
            return AutoRoute.Decision(model: model, account: source.account, source: source)
        }
        // All of them are used up.
        guard KeyVault.read("openrouter") != nil else {
            noteAutoStopped(id, text: text, attachments: attachments, continuing: continuing, reason: "All your subscriptions are used up and no OpenRouter key is saved, so nothing was sent. Try again after a limit resets, or save a key in Settings > Cloud models.")
            return nil
        }
        let quote = await autoRouteCap()
        guard routeTokens[id] == token else { return nil }
        guard let cap = quote else {
            noteAutoStopped(id, text: text, attachments: attachments, continuing: continuing, reason: "All your subscriptions are used up, and Qwen4 Max's price could not be read from OpenRouter to set the cloud limit, so nothing was sent.")
            return nil
        }
        let model = AutoRoute.cloudChoice(current: chat.model, prices: prices, cap: cap)
        let price = prices[model.id] ?? cap
        if !cloudApproved.contains(id) {
            let answer = await askAndWait(
                title: "Subscriptions used up",
                question: "All your Claude and Codex accounts are used up. Continue this chat on \(model.name) in the cloud? It costs \(price.inText) in / \(price.outText) out per 1M tokens, and never more than Qwen4 Max's \(cap.inText) / \(cap.outText).",
                options: ["Yes", "No"], sessionID: id)
            guard routeTokens[id] == token else { return nil }
            guard answer == "Yes" else {
                noteAutoStopped(id, text: text, attachments: attachments, continuing: continuing, reason: "All your subscriptions are used up and cloud was not approved, so nothing was sent. Send again to be asked again.")
                return nil
            }
            cloudApproved.insert(id)
        }
        return AutoRoute.Decision(model: model, account: nil, source: nil)
    }

    /// Share one deadline across all missing readings. A task group alone would wait for
    /// the detached CLI reads even after cancellation. Late results can still update the bars.
    @MainActor static func waitForUsage(_ sources: [AutoRoute.Source], timeout: Duration = .seconds(6),
                                        read: @escaping @MainActor (AutoRoute.Source) async -> Void) async {
        let (finished, signal) = AsyncStream<Void>.makeStream()
        for source in sources {
            Task { await read(source); signal.yield(()) }
        }
        let timer = Task {
            try? await Task.sleep(for: timeout)
            signal.finish()
        }
        defer { timer.cancel() }
        for await _ in finished.prefix(sources.count) {}
    }

    /// Qwen4 Max's price per million tokens: the ceiling for the cloud fallback. From the loaded catalog,
    /// otherwise read once from OpenRouter's public model list (no key sent).
    @MainActor func autoRouteCap() async -> ModelPrice? {
        if let known = prices[AutoRoute.capModelID] { return known }
        if let cached = autoCapCache { return cached }
        guard let url = URL(string: "https://openrouter.ai/api/v1/models"),
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20)),
              let price = AutoRoute.price(inCatalog: data, id: AutoRoute.capModelID) else { return nil }
        autoCapCache = price
        return price
    }
}
