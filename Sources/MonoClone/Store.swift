import SwiftUI

struct QueuedMessage: Equatable, Identifiable {
    let id = UUID()
    var text: String; var attachments: [URL]
    /// Set when it was handed to the running reply: exactly what was sent.
    var handed: String? = nil
}
/// What a running reply was started with. A queued message only joins it if none of this has changed.
struct RunningWith: Equatable { var model: ModelOption; var permission: Permission; var account: String }

final class Store: ObservableObject {
    @Published var sessions: [Session] = []
    @Published private var filesByChat: [UUID: [URL]] = [:]
    var draftAttachments: [URL] {
        get { filesByChat[draftKey] ?? [] }
        set { filesByChat[draftKey] = newValue.isEmpty ? nil : newValue }
    }
    /// Unsent prompt text per chat (nil key = the home screen), kept while you look at other chats.
    let draftBuffer = DraftBuffer()
    var drafts: [UUID: String] { draftBuffer.values }
    static let homeDraftKey = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    @Published var selected: UUID? { didSet { paneFollowSelection(from: oldValue) } }
    /// Chats shown side by side (two or more), in order. Empty means one chat fills the window.
    @Published var panes: [UUID] = []
    /// Question popups waiting for an answer, oldest first.
    @Published var pendingAsks: [AskRequest] = []
    var draggingSession: (id: UUID, at: Date)?
    /// A chat being dragged out of the sidebar with the pointer (see `ChatDrag`): which chat, and where the pointer is in the window.
    /// The sidebar width on screen right now (set by the window layout; not published).
    var sidebarShownWidth: CGFloat = 300
    /// The side question being answered (/btw): the question and the throwaway chat that answers it.
    @Published var btw: (question: String, side: UUID, from: UUID)?
    @Published var chatDrag: (id: UUID, title: String, point: CGPoint)?
    /// Chats where you said yes to the cloud fallback; asked again once a subscription is available again.
    var cloudApproved: Set<UUID> = []
    var autoCapCache: ModelPrice?
    /// Tests use a fixture executable to exercise real process and routing callbacks.
    var makeRunner: () -> Runner = { Runner() }
    /// Chats your server serves run through this (nil means the live sync server). Tests inject a fake.
    var remoteTransport: RemoteTransport?
    var remoteTasks: [UUID: Task<Void, Never>] = [:]
    var remotePollNanos: UInt64 = 1_000_000_000
    /// Left space reserved for the window's traffic lights (small in full screen).
    /// Live tokens per second of the local model's reply, per session. Chunks are counted as tokens while streaming; the final value comes from Ollama's own timing.
    @Published var tps: [UUID: Double] = [:]
    private var tpsClock: [UUID: (start: Date, count: Int, shown: Date)] = [:]
    func noteChunk(_ id: UUID) {
        let now = Date()
        var clock = tpsClock[id] ?? (start: now, count: 0, shown: .distantPast)
        clock.count += 1
        let elapsed = now.timeIntervalSince(clock.start)
        if elapsed >= 0.4, now.timeIntervalSince(clock.shown) >= 0.25 { tps[id] = Double(clock.count - 1) / elapsed; clock.shown = now }
        tpsClock[id] = clock
    }
    func noteStats(_ id: UUID, _ stats: String) {
        guard let range = stats.range(of: #"(\d+(?:\.\d+)?) tok/s"#, options: .regularExpression),
              let value = Double(stats[range].replacingOccurrences(of: " tok/s", with: "")) else { return }
        tps[id] = value
        // Remember the speed per model (ignores very short replies).
        if let out = stats.range(of: #"(\d+) out"#, options: .regularExpression), let tokens = Int(stats[out].replacingOccurrences(of: " out", with: "")),
           let name = stats.components(separatedBy: " · ").first, !name.isEmpty {
            Speed.record(name, tps: value, tokens: tokens); localSpeeds[name] = value
        }
    }
    /// OpenRouter prepaid balance in US dollars (left, total), read with the saved key.
    @Published var credits: (left: Double, total: Double)?
    /// OpenRouter's balance can trail a reply by several seconds, so one read right after it can show the old number.
    @MainActor func refreshCreditsSoon() {
        guard KeyVault.read("openrouter") != nil else { return }
        Task { [weak self] in
            for wait in [0.0, 6, 25, 90] {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                await self?.refreshCredits()
            }
        }
    }
    @MainActor func refreshCredits() async {
        guard let key = KeyVault.read("openrouter"), let url = URL(string: "https://openrouter.ai/api/v1/credits") else { credits = nil; return }
        var request = URLRequest(url: url, timeoutInterval: 15); request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let data = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [String: Any],
              let total = (data["total_credits"] as? NSNumber)?.doubleValue, let used = (data["total_usage"] as? NSNumber)?.doubleValue else { return }
        credits = (total - used, total)
    }
    /// Measured tokens per second per local model on this Mac.
    @Published var localSpeeds: [String: Double] = Speed.load()
    /// A local default or composer choice takes priority over the provider default.
    @Published var effort: Effort = Effort(rawValue: UserDefaults.standard.string(forKey: Pref.defaultEffort) ?? "") ?? .medium
    @Published private var permissionOverride: Permission?
    @Published private var syncedPermission: Permission?
    var permission: Permission {
        get { permission(for: model.provider) }
        set { permissionOverride = newValue }
    }
    var explicitPermission: Permission? {
        permissionOverride ?? UserDefaults.standard.string(forKey: Pref.defaultPermission).flatMap(Permission.init(rawValue:))
    }
    func resetPermissionOverride() { permissionOverride = nil }
    func adoptSyncedPermission(_ mode: Permission) { syncedPermission = mode }
    func permission(for provider: Provider) -> Permission {
        explicitPermission ?? (provider == .openrouter ? .full : syncedPermission ?? .readOnly)
    }
    /// What a chat actually runs with: a lead uses its own stored choice (full until one is picked).
    func effectivePermission(_ id: UUID, provider: Provider) -> Permission {
        guard let session = sessions.first(where: { $0.id == id }) else { return permission(for: provider) }
        return effectivePermission(session, provider: provider)
    }
    func effectivePermission(_ session: Session, provider: Provider) -> Permission {
        isLeadChat(session) ? (session.leadPermission ?? .full) : permission(for: provider)
    }
    /// The permission the picker shows and changes for the open chat.
    var shownPermission: Permission { current.map { effectivePermission($0, provider: model.provider) } ?? permission }
    func choosePermission(_ mode: Permission) {
        if let id = selected, isLeadChat(current) { mutate(id) { $0.leadPermission = mode }; persist() }
        else { permission = mode }
    }
    func capabilityLabel(web: Bool) -> String? {
        if let reply = current?.messages.last, let status = reply.capability {
            if current?.working == true { return status }
            if reply.by == model, reply.requestedPermission == shownPermission,
               status != RunnerCapability.webRestriction { return status }
        }
        if model.provider == .openrouter {
            let info = facts(model)
            if info.makesImages { return "Image only · no workspace tools" }
            if info.tools == false { return "Chat only · model lacks tool support" }
        }
        if [.ollama, .openrouter].contains(model.provider), WebTools.limited(permission, web: web) != permission {
            return RunnerCapability.webRestriction
        }
        return nil
    }
    @Published var model: ModelOption = ModelOption.fallback {
        didSet { if oldValue != model { Task { @MainActor [weak self] in await self?.updateEffortChoices() } } }
    }
    /// nil uses $CODEX_HOME or ~/.codex/models_cache.json. Tests point this at a fixture.
    var codexCacheURL: URL?
    /// Reasoning levels the Codex CLI cache lists for the selected Codex model, verbatim.
    @Published var codexEffortLevels: [String] = []
    var effortChoices: [Effort] {
        Effort.menu(for: model.provider, cachedCodexLevels: model.provider == .codex ? codexEffortLevels : [])
    }
    /// The picture shown large over the window, if any.
    @Published var preview: URL?
    /// False until the first settings merge after launch (SettingsSync).
    var settingsSettled = false
    var modelPickedBeforeSettingsSync = false
    @Published var favorites = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? []) {
        didSet { UserDefaults.standard.set(Array(favorites), forKey: "favorites") }
    }
    @Published var showSidebar = true
    /// Rate-limit readings by `UsageKey`. Saved so the footer bars survive restarts.
    @Published var usage: [String: UsageWindow] = {
        guard let data = UserDefaults.standard.data(forKey: "usage.v1"),
              let saved = try? JSONDecoder().decode([String: UsageWindow].self, from: data) else { return [:] }
        return saved
    }()
    /// Last known sign-in state per login ("codex", "claude:<account id>"), from the CLIs' own
    /// read-only status commands. Never triggers a sign-in.
    @Published var signIn: [String: SignInState] = {
        guard let data = UserDefaults.standard.data(forKey: "signIn.v1"),
              let saved = try? JSONDecoder().decode([String: SignInState].self, from: data) else { return [:] }
        return saved
    }()
    /// Models the user ticked for the composer list. nil means "never customized": every
    /// non-OpenRouter model is listed and no cloud model is.
    @Published var enabledKeys: Set<String>? = UserDefaults.standard.stringArray(forKey: "enabledModels.v1").map(Set.init) {
        didSet { UserDefaults.standard.set(enabledKeys.map(Array.init), forKey: "enabledModels.v1") }
    }
    /// OpenRouter prices in US dollars per million tokens, by model ID.
    @Published var prices: [String: ModelPrice] = [:]
    /// Where you left the sidebar, kept between launches.
    @Published var sidebarWidth: CGFloat? = (UserDefaults.standard.object(forKey: "sidebarWidth") as? Double).map { CGFloat($0) } {
        didSet { if let sidebarWidth { UserDefaults.standard.set(Double(sidebarWidth), forKey: "sidebarWidth") } }
    }
    @Published var selectionHistory: [UUID] = []
    @Published var historyPosition = -1

    @Published var mascot = UserDefaults.standard.object(forKey: "mascot") as? Int ?? 0 {
        didSet { UserDefaults.standard.set(mascot, forKey: "mascot") }
    }
    @Published var logoIndex = UserDefaults.standard.object(forKey: "logoIndex") as? Int ?? 9 {
        didSet { UserDefaults.standard.set(logoIndex, forKey: "logoIndex") }
    }
    var logoColor: Color { logoColors[min(max(logoIndex, 0), logoColors.count - 1)] }
    /// The working folder new sessions run in. There is no separate project concept.
    @Published var folder = NSHomeDirectory()
    var folderName: String { URL(fileURLWithPath: folder).lastPathComponent }
    /// Projects, each with one lead chat. Kept on every device through the server's preferences.
    @Published var projects: [Project] = []
    /// Workers a lead chat has running (see Orchestrator.swift).
    @Published var workerRuns: [UUID: [WorkerRun]] = [:]
    var workerTasks: [UUID: Task<Void, Never>] = [:]
    var workerRunners: [UUID: Runner] = [:]
    var delegationRound: [UUID: Int] = [:]
    /// True only while the lead is being sent its workers' reports, so those do not count as a new user request.
    var autoReport = false
    @Published var rightWidth = CGFloat(UserDefaults.standard.object(forKey: "rightPanelWidth") as? Double ?? 360) {
        didSet { UserDefaults.standard.set(Double(rightWidth), forKey: "rightPanelWidth") }
    }
    @Published var rightTab = "agents"

    func toggleRightPanel(_ tab: String) {
        if showRight && rightTab == tab { showRight = false; return }
        rightTab = tab
        showRight = true
        if tab == "changes" { refreshChanges() }
    }

    @Published var showRight = false {
        // Any close is the user's own (auto-open only ever opens), so remember it for this run.
        didSet { if oldValue && !showRight { workerPanel.userClosed = true } }
    }
    /// Auto-open bookkeeping for the current worker run (see WorkerPanelState).
    var workerPanel = WorkerPanelState()
    /// How each chat's folder looked before its first message, for the "This chat" changes list.
    var snapshots: [UUID: FolderSnapshot] = [:]
    @Published var showTerminal = false
    @Published var searchTarget: UUID?
    @Published var showSearch = false
    @Published var notes: [String] = []
    private var runners: [UUID: Runner] = [:]
    /// A reply is being produced for this chat by something on this Mac.
    func hasLiveTask(_ id: UUID) -> Bool { runners[id] != nil || routeTokens[id] != nil || remoteTasks[id] != nil }

    var current: Session? { sessions.first { $0.id == selected } }

    /// Starts a session. If an untouched empty one already exists (of the same kind) it is reused,
    /// so repeated New / Cmd-T / `/new` cannot pile up blank sessions.
    /// Incognito moves to the abliterated Qwen3 8B when this Mac (or else your server) has it.
    var incognitoModel: ModelOption? {
        let found = models.filter { m in let n = m.id.lowercased(); return m.provider == .ollama && n.contains("qwen3") && n.contains("8b") && n.contains("ablit") }
        return found.first { !RemoteOllama.isRemote($0.id) } ?? found.first
    }
    private var modelBeforeIncognito: ModelOption?

    func receiveAttachments(_ providers: [NSItemProvider]) {
        let incognito = current?.incognito == true
        for provider in providers {
            Attachments.load(provider, incognito: incognito) { [weak self] url in
                DispatchQueue.main.async { self?.attachToDraft(url) }
            }
        }
    }

    func attachToDraft(_ url: URL) {
        let kept = Attachments.keep(url, incognito: current?.incognito == true)
        if !draftAttachments.contains(kept) { draftAttachments.append(kept) }
    }

    func newSession(incognito: Bool = false, serverHosted: Bool = false) {
        let hosted = serverHosted && !incognito
        if incognito {
            if current?.incognito != true { modelBeforeIncognito = model }
            if let chosen = incognitoModel { model = chosen }
        } else if current?.incognito == true, let before = modelBeforeIncognito { model = before }
        if let index = sessions.firstIndex(where: { $0.messages.isEmpty && !$0.working && $0.archived != true && $0.projectID == nil && ($0.incognito == true) == incognito && (RunTarget.of($0) == .server) == hosted }) {
            sessions[index].model = model
            sessions[index].folder = folder
            sessions[index].project = folderName
            sessions[index].accountID = accountID
            var reused = sessions.remove(at: index)
            if incognito { reused.title = "Incognito" }
            sessions.insert(reused, at: 0)
            select(reused.id)
            return
        }
        var s = Session(project: folderName, folder: folder, model: model)
        if incognito { s.incognito = true; s.title = "Incognito" }
        if hosted { s.servedBy = "server" }
        s.accountID = accountID
        sessions.insert(s, at: 0)
        selected = s.id
        rememberSelection(s.id)
        persist()
    }

    /// The incognito button: on starts a session that is never saved; off goes back to a normal one.
    /// An incognito chat with messages stays in the sidebar, so turning it off loses nothing.
    func toggleIncognito() {
        guard let now = current, now.incognito == true else { newSession(incognito: true); return }
        let before = modelBeforeIncognito
        if now.messages.isEmpty && !now.working { close(now.id) }
        newSession()
        if let before { model = before; if let i = sessions.firstIndex(where: { $0.id == selected }), sessions[i].messages.isEmpty { sessions[i].model = before } }
    }

    func close(_ id: UUID) {
        cancelRoute(id)
        if panes.contains(id) { closePane(id) }
        if selected == id { selected = nil }
        // Blank sessions and incognito sessions leave no trace once closed.
        if let session = sessions.first(where: { $0.id == id }), !session.working, session.projectID == nil, session.messages.isEmpty || session.incognito == true {
            sessions.removeAll { $0.id == id }
            selectionHistory.removeAll { $0 == id }
            historyPosition = min(historyPosition, selectionHistory.count - 1)
        }
    }

    /// Save a manual choice with the chat so a later sync cannot restore its old model.
    func chooseModel(_ choice: ModelOption) {
        model = choice
        if choice.provider == .claude { autoClaudeModel = choice }
        if !settingsSettled { modelPickedBeforeSettingsSync = true }
        if let i = sessions.firstIndex(where: { $0.id == selected }) {
            sessions[i].model = choice
        }
        persist()
    }

    func select(_ id: UUID) {
        searchTarget = nil
        selected = id
        rememberSelection(id)
        if let s = current { model = s.model; accountID = s.accountID ?? "existing" }; refreshChanges()
    }

    /// Messages typed while a reply is still running. They are sent one by one when it ends.
    @Published var queued: [UUID: [QueuedMessage]] = [:]

    /// Project leads waiting for a subscription.
    @Published private(set) var routeTokens: [UUID: UUID] = [:]
    var routing: Set<UUID> { Set(routeTokens.keys) }

    func cancelRoute(_ id: UUID) {
        guard routeTokens.removeValue(forKey: id) != nil else { return }
        cancelAsks(for: id)
    }

    /// Keep an unsent lead draft in its original chat until the route succeeds.
    func submitDraft(_ prompt: String, for key: UUID, includeFiles: Bool) {
        guard !routing.contains(key) else { return }
        let original = drafts[key]
        let files = includeFiles ? filesByChat[key] ?? [] : []
        let clear = { [weak self] in
            guard let self else { return }
            if self.drafts[key] == original { self.setDraft("", for: key) }
            if includeFiles { self.filesByChat[key]?.removeAll { files.contains($0) } }
        }
        send(prompt, attachments: files, to: key == Self.homeDraftKey ? nil : key, onRouted: clear)
        if !routing.contains(key) { clear() }
    }

    var runningWith: [UUID: RunningWith] = [:]
    private var resumingCodex = Set<UUID>()

    func send(_ text: String, attachments: [URL], to target: UUID? = nil, via: AutoRoute.Decision? = nil, continuing: Bool = false, onRouted: (() -> Void)? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if Persistent.isFinish(t), persistentOn(target ?? selected ?? UUID()) { finishPersistent(target ?? selected ?? UUID()); return }
        if target == nil, current == nil { newSession() }
        guard let i = sessions.firstIndex(where: { $0.id == (target ?? selected) }) else { return }
        dismissAsk(in: i)
        if autoReport { autoReport = false } else { delegationRound[sessions[i].id] = 0 }
        if sessions[i].working || routing.contains(sessions[i].id) {
            let id = sessions[i].id
            queued[id, default: []].append(QueuedMessage(text: t, attachments: attachments))
            if RunTarget.of(sessions[i]) == .server {
                if queued[id]?.count == 1 {
                    let activeModel = id == selected ? model : sessions[i].model
                    offerRemoteFollowUp(id, model: activeModel, permission: effectivePermission(sessions[i], provider: activeModel.provider))
                }
            } else {
                offerQueuedMessage(id)
            }
            return
        }
        // A chat your server serves never starts anything here: not a CLI, a process, a local model or local workers.
        if RunTarget.of(sessions[i]) == .server {
            if sessions[i].messages.isEmpty, sessions[i].incognito != true { sessions[i].title = String(t.prefix(40)) }
            sendRemote(t, attachments: attachments, at: i)
            return
        }
        // Project leads only: pick the subscription (or the cloud, after a yes) first, then send as usual with `via`.
        if via == nil, routesLead(sessions[i]) {
            let id = sessions[i].id
            let token = UUID()
            routeTokens[id] = token
            Task { @MainActor [weak self] in
                guard let self, self.routeTokens[id] == token else { return }
                let decision = await self.autoRoutePick(for: id, token: token, text: t, attachments: attachments, continuing: continuing)
                // Stop pressed (or the chat closed) while it decided: do not send.
                guard self.routeTokens[id] == token else { return }
                self.routeTokens[id] = nil
                guard self.sessions.contains(where: { $0.id == id && self.routesLead($0) }), let decision else { return }
                onRouted?()
                self.send(t, attachments: attachments, to: id, via: decision, continuing: continuing)
            }
            return
        }
        // A queued message can belong to a chat that is no longer on screen: use that chat's own model.
        let model = via?.model ?? (sessions[i].id == selected ? self.model : sessions[i].model)
        let permission = effectivePermission(sessions[i], provider: model.provider)
        // The picker's effort level may not exist for the routed model.
        let levels = Effort.menu(for: model.provider)
        let effort = via?.model == nil || levels.isEmpty || levels.contains(self.effort) ? self.effort : .medium
        let accountID = via.map { $0.account ?? (sessions[i].accountID ?? "existing") } ?? (sessions[i].id == selected ? self.accountID : (sessions[i].accountID ?? "existing"))
        // The model chip shows where the message actually went.
        if via != nil, sessions[i].id == selected { self.model = model; self.accountID = accountID }
        let incognito = sessions[i].incognito == true
        if sessions[i].messages.isEmpty, !incognito { sessions[i].title = String(t.prefix(40)) }
        takeSnapshot(i)
        let account = self.account(for: model, preferred: accountID)
        var prompt = model.provider == .codex ? SlashCommands.codexPrompt(t, folder: sessions[i].folder) : t
        if continuing { prompt = "Continue the request below after a subscription limit. Check the conversation and workspace for work already done before proceeding.\n\n" + prompt }
        for attachment in attachments { prompt += "\nAttached project path: " + attachment.path }
        // Stories from local models come out without confidence tags (StoryTags).
        let story = model.provider == .ollama && StoryTags.isStory(sessions[i].messages.filter { $0.role == .user }.map(\.text) + [t])
        let tagStripper = story ? StoryTags.Stripper() : nil
        let systemPrompt = [self.systemPrompt(for: model.provider), projectNote(for: sessions[i]), story ? StoryTags.note : "", AskUser.instruction].filter { !$0.isEmpty }.joined(separator: "\n\n")
        let canResume = sessions[i].agentSessionID != nil && !incognito && sessions[i].agentProvider == model.provider && sessions[i].agentAccountID == accountID && sessions[i].agentPermission == permission
        let resume = canResume ? sessions[i].agentSessionID : nil
        if !canResume && !sessions[i].messages.isEmpty {
            // Most recent turns first-in-budget, so an imported or very long chat cannot overflow the prompt.
            var lines: [String] = [], budget = 30_000
            for message in sessions[i].messages.reversed() where !message.text.isEmpty {
                let line = "\(message.role.rawValue): \(message.text)"
                if line.count > budget { break }
                budget -= line.count; lines.insert(line, at: 0)
            }
            prompt = "Previous conversation for context:\n" + lines.joined(separator: "\n") + "\nCurrent request:\n" + prompt
        }
        sessions[i].model = model
        sessions[i].accountID = accountID
        if !continuing {
            sessions[i].messages.append(Message(role: .user, text: t, attachments: attachments))
            if !canResume || ![Provider.claude, .codex].contains(model.provider),
               sessions[i].messages.dropLast().last(where: { $0.systemPrompt != nil })?.systemPrompt != systemPrompt {
                sessions[i].messages[sessions[i].messages.count - 1].systemPrompt = systemPrompt.isEmpty ? nil : systemPrompt
            }
        }
        var history = sessions[i].messages
        if continuing && model.provider == .openrouter { history.append(Message(role: .user, text: prompt)) }
        if !attachments.isEmpty { history[history.count - 1].text += "\nAttached files: " + attachments.map { $0.path.replacingOccurrences(of: sessions[i].folder + "/", with: "") }.joined(separator: ", ") }
        sessions[i].messages.append(Message(role: .agent, text: "", done: false, usageEffort: model.provider == .openrouter ? effort : nil, by: model, requestedPermission: permission))
        sessions[i].working = true
        let id = sessions[i].id, selectedModel = model, selectedAccount = accountID, selectedPermission = permission
        let r = makeRunner(); runners[id] = r
        runningWith[id] = RunningWith(model: selectedModel, permission: selectedPermission, account: selectedAccount)
        let usageBox = UsageBox()
        let startedAt = Date(), replyID = sessions[i].messages[sessions[i].messages.count - 1].id
        let usageAccount = account?.id ?? selectedAccount
        let beforeFive = fiveHourWindow(provider: selectedModel.provider, account: usageAccount)
        var limitHit: AutoRoute.Limit?
        if selectedModel.provider == .ollama { Task { @MainActor [weak self] in await self?.noteIfLoading(id, selectedModel) } }
        if selectedModel.provider == .ollama { tps[id] = nil; tpsClock[id] = nil }
        persist()
        // Local replies arrive token by token. Draw them in batches (see LiveText). Their callbacks are on the main actor.
        // Cloud replies are batched too (about 16 redraws a second): one redraw per chunk made the whole window lag.
        let isLocal = selectedModel.provider == .ollama
        let live: LiveText? = MainActor.assumeIsolated {
            LiveText(floor: isLocal ? 0.1 : 0.06) { [weak self] text, thinking in
                self?.mutate(id) {
                    let last = $0.messages.count - 1
                    // A reply that starts after a queued message must not open with blank lines.
                    if !text.isEmpty { $0.messages[last].text += isLocal || !$0.messages[last].text.isEmpty ? text : String(text.drop { $0 == "\n" }) }
                    if !thinking.isEmpty { $0.messages[last].thinking = ($0.messages[last].thinking ?? "") + thinking }
                }
            }
        }
        let flush = { if let live { MainActor.assumeIsolated { live.flush() } } }
        let write: (String) -> Void = { [weak self] c in
            guard !c.isEmpty else { return }
            if let live { MainActor.assumeIsolated { live.add(c) }; if isLocal { self?.noteChunk(id) } }
            else { self?.mutate(id) {
                let last = $0.messages.count - 1
                // A reply that starts after a queued message must not open with blank lines.
                $0.messages[last].text += $0.messages[last].text.isEmpty ? String(c.drop { $0 == "\n" }) : c
            } }
        }
        r.run(model: model, account: account, prompt: prompt, history: history, cwd: sessions[i].folder, permission: permission, effort: effort, resume: resume, ollamaURL: ollamaURL, systemPrompt: systemPrompt, incognito: incognito,
              onChunk: { [weak self] c in
                  // Writing nil still redraws everything, so only clear a note that is there.
                  if self?.statusNotes[id] != nil { self?.statusNotes[id] = nil }
                  write(tagStripper?.feed(c) ?? c)
              },
              onSession: { [weak self] sid in self?.mutate(id) { $0.agentSessionID = sid; $0.agentProvider = selectedModel.provider; $0.agentAccountID = selectedAccount; $0.agentPermission = selectedPermission } },
              approve: { [weak self] path, content in
                  await MainActor.run { live?.flush() }
                  return await withCheckedContinuation { continuation in
                      guard let self else { continuation.resume(returning: false); return }
                      self.pendingWrites.append(PendingWrite(sessionID: id, path: path, content: content, continuation: continuation))
                  }
              },
              onActivity: { [weak self] activity in
                  flush(); self?.tpsClock[id] = nil   // time spent in a tool is not writing time
                  self?.mutate(id) { $0.record(activity) }
                  if selectedModel.provider == .codex, ["Ran command", "Command failed"].contains(activity.title) {
                      self?.resumeCodexWithQueuedMessage(id, runner: r)
                  }
              },
              onStats: { [weak self] stats in flush(); self?.mutate(id) { $0.messages[$0.messages.count - 1].stats = stats }; self?.noteStats(id, stats) },
              onUsage: { usageBox.windows.merge($0) { _, new in new } },
              onThinking: { [weak self] thought in
                  if self?.statusNotes[id] != nil { self?.statusNotes[id] = nil }   // it has loaded: it is thinking now
                  if let live { MainActor.assumeIsolated { live.add(thinking: thought) }; if isLocal { self?.noteChunk(id) } }
                  else { self?.mutate(id) { $0.messages[$0.messages.count - 1].thinking = ($0.messages[$0.messages.count - 1].thinking ?? "") + thought } }
              },
              onBackground: { [weak self] count in
                  self?.mutate(id) { $0.messages[$0.messages.count - 1].background = count == 0 ? nil : count }
              },
              onDelivered: { [weak self] words in flush(); self?.delivered(id, words) },
              outputs: facts(selectedModel).outputs, supportsTools: facts(selectedModel).tools,
              onCapability: { [weak self] status in
                  self?.mutate(id) { $0.messages[$0.messages.count - 1].capability = status }
              },
              onLimit: { limit in
                  if limitHit?.resetsAt == nil || limit.resetsAt != nil { limitHit = limit }
              },
              onDone: { [weak self] status in
                write(tagStripper?.end() ?? "")
                flush()
                self?.statusNotes[id] = nil
                // Project leads only: a limit hit in the middle of a reply moves on to the next source and sends it again.
                let thread = self?.sessions.first(where: { $0.id == id })?.agentSessionID
                self?.finishUsage(provider: selectedModel.provider, account: usageAccount, box: usageBox, sessionID: thread, before: beforeFive) { used in
                    self?.mutate(id) { if let k = $0.messages.lastIndex(where: { $0.id == replyID }) { $0.messages[k].fivePercent = used } }
                    self?.persist()
                }
                self?.runners[id] = nil
                self?.runningWith[id] = nil
                let resumeQueued = self?.resumingCodex.remove(id) != nil && status == 130
                var reportedLimit = false
                if status != 0, status != 130, let limitHit = limitHit ?? self?.sessions.first(where: { $0.id == id })?.messages.last.flatMap({
                    AutoRoute.Limit(diagnostic: String($0.text.suffix(1000)))
                }) {
                    if let source = via?.source, self?.autoRetry(id, source: source, limit: limitHit) == true { return }
                    reportedLimit = true
                    self?.mutate(id) {
                        let last = $0.messages.count - 1
                        if !AutoRoute.looksRateLimited($0.messages[last].text) { $0.messages[last].text += "\n" + limitHit.message }
                    }
                }
                // A routed subscription reply never needs to read the OpenRouter key.
                if selectedModel.provider == .openrouter { Task { @MainActor in self?.refreshCreditsSoon() } }
                self?.mutate(id) {
                    // 130 is your own Stop, which already says so.
                    if status != 0 && status != 130 && !reportedLimit { $0.messages[$0.messages.count - 1].text += "\nAgent exited with status \(status). Check Settings › Accounts if sign-in is needed." }
                    $0.messages[$0.messages.count - 1].done = true
                    $0.messages[$0.messages.count - 1].took = Date().timeIntervalSince(startedAt)
                    $0.messages[$0.messages.count - 1].background = nil
                    if var activities = $0.messages[$0.messages.count - 1].activities {
                        for index in activities.indices where activities[index].status == "running" { activities[index].status = "interrupted" }
                        $0.messages[$0.messages.count - 1].activities = activities
                    }
                    $0.working = false
                }
                self?.captureAsk(id)
                if !resumeQueued, let self, let session = self.sessions.first(where: { $0.id == id }) {
                    Notifier.turnFinished(title: session.title, failed: status != 0)
                }
                self?.persist(); self?.refreshChanges()
                if status == 0 || resumeQueued, let self, var waiting = self.queued[id], !waiting.isEmpty {
                    let next = waiting.removeFirst()
                    self.queued[id] = waiting.map { QueuedMessage(text: $0.text, attachments: $0.attachments) }
                    self.send(next.text, attachments: next.attachments, to: id)
                } else if status == 0 { self?.delegateIfAsked(id) }
                else if let self, let waiting = self.queued[id] {
                    self.queued[id] = waiting.map { QueuedMessage(text: $0.text, attachments: $0.attachments) }
                }
                self?.persistentContinue(id, status: status)
                if let self, self.canSaveState {
                    Task { @MainActor in await self.syncNow() }
                    if let folder = self.sessions.first(where: { $0.id == id })?.folder { Task { @MainActor in self.mirrorSoon(folder) } }
                }
              })
        offerQueuedMessage(id)
    }

    /// The user's standing instructions for this kind of model (Settings > System prompts).
    func systemPrompt(for provider: Provider) -> String {
        let key: String
        switch provider {
        case .claude, .codex, .antigravity, .custom: key = Pref.systemSubscription
        case .ollama: key = Pref.systemLocal
        case .openrouter: key = Pref.systemSubscription
        }
        return (UserDefaults.standard.string(forKey: key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Usage (read when a prompt ends, never polled)

    @Published var usageRefreshing: Set<String> = []
    @Published var usageNotes: [String: String] = [:]

    /// On-demand recheck for one bar. Claude: the CLI's own `/cost` report (a local command that
    /// makes no model request). Codex: the newest rate-limit reading in its session logs, which
    /// is as fresh as the last time Codex ran.
    @MainActor func refreshUsage(provider: Provider, accountID: String) async {
        let profile = accounts.first { $0.id == accountID }
        let id = profile?.loginKey ?? (provider == .claude ? "claude:" + accountID : "codex")
        guard provider == .claude || provider == .codex else { return }
        guard !usageRefreshing.contains(id) else { return }
        usageRefreshing.insert(id); usageNotes[id] = nil
        defer { usageRefreshing.remove(id) }
        if provider == .claude {
            guard let account = accounts.first(where: { $0.id == accountID }) else { return }
            let env = CLICommand.make(model: ModelOption(id: "default", name: "", provider: .claude), account: account, permission: .readOnly, effort: .medium, resume: nil).environment
            let output: String? = await Task.detached { Self.runStatus("claude", ["-p", "/cost"], env: env, timeout: 60)?.output }.value
            let found = UsageReader.parseClaudeCost(output ?? "")
            if found.isEmpty { usageNotes[id] = "Could not read usage from `claude /cost`. Is this account signed in?" }
            else { applyUsage(found.reduce(into: [:]) { $0[UsageKey.claude(accountID, $1.key)] = $1.value }) }
        } else {
            let root = profile?.configDirectory.map { URL(fileURLWithPath: $0).appendingPathComponent("sessions") } ?? UsageReader.codexSessionsRoot
            let found: [String: UsageWindow] = await Task.detached { UsageReader.codexLatest(root: root) }.value
            if found.isEmpty { usageNotes[id] = "No Codex usage reading found yet. Run a Codex prompt first." }
            else { applyUsage(found.reduce(into: [:]) { $0[profile?.usageKey($1.key) ?? UsageKey.codex($1.key)] = $1.value }) }
        }
    }

    func applyUsage(_ new: [String: UsageWindow]) {
        guard !new.isEmpty else { return }
        usage.merge(new) { _, fresh in fresh }
        if canSaveState, let data = try? JSONEncoder().encode(usage) { UserDefaults.standard.set(data, forKey: "usage.v1") }
    }
    /// The saved 5-hour reading for the login a provider uses (nil for local and cloud models).
    func fiveHourWindow(provider: Provider, account: String?) -> UsageWindow? {
        switch provider {
        case .claude: return account.flatMap { usage[UsageKey.claude($0, "5h")] }
        case .codex: return usage[accounts.first { $0.id == account }?.usageKey("5h") ?? UsageKey.codex("5h")]
        default: return nil
        }
    }
    /// Percentage points the 5-hour reading rose between two readings. A new window counts from zero.
    static func fiveHourUsed(before: UsageWindow?, after: UsageWindow) -> Double {
        guard let before, !before.isReset(), abs(before.resetsAt.timeIntervalSince(after.resetsAt)) < 600 else { return after.percent }
        return max(0, after.percent - before.percent)
    }
    private func finishUsage(provider: Provider, account: String, box: UsageBox, sessionID: String?, before: UsageWindow?, onUsed: @escaping (Double) -> Void) {
        switch provider {
        case .claude:
            applyUsage(box.windows.reduce(into: [:]) { $0[UsageKey.claude(account, $1.key)] = $1.value })
            if let five = box.windows["5h"] { onUsed(Self.fiveHourUsed(before: before, after: five)) }
        case .codex:
            let profile = accounts.first { $0.id == account && $0.kind == .codex }
            let root = profile?.configDirectory.map { URL(fileURLWithPath: $0).appendingPathComponent("sessions") } ?? UsageReader.codexSessionsRoot
            Task.detached { [weak self] in
                let found = UsageReader.codexLatest(sessionID: sessionID, root: root)
                await MainActor.run {
                    self?.applyUsage(found.reduce(into: [:]) { $0[profile?.usageKey($1.key) ?? UsageKey.codex($1.key)] = $1.value })
                    if let five = found["5h"] { onUsed(Self.fiveHourUsed(before: before, after: five)) }
                }
            }
        default: break
        }
    }

    // MARK: Sign-in status (read-only; never starts a login)

    func refreshSignIn() {
        let accountList = accounts.filter(\.enabled)
        Task.detached { [weak self] in
            var found: [String: SignInState] = [:]
            for account in accountList {
                let command = CLICommand.make(model: ModelOption(id: "default", name: "", provider: account.kind), account: account, permission: .readOnly, effort: .medium, resume: nil)
                switch account.kind {
                case .claude:
                    if let result = Self.runStatus("claude", ["auth", "status"], env: command.environment) {
                        let json = try? JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any]
                        let loggedIn = json?["loggedIn"] as? Bool ?? (result.code == 0)
                        found[account.loginKey] = SignInState(signedIn: loggedIn, detail: (json?["authMethod"] as? String) ?? "", checked: Date(), email: json?["email"] as? String)
                    }
                case .codex:
                    if let result = Self.runStatus("codex", ["login", "status"], env: command.environment) {
                        let text = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                        found[account.loginKey] = SignInState(signedIn: result.code == 0 && text.lowercased().contains("logged in"), detail: text.replacingOccurrences(of: "Logged in using ", with: ""), checked: Date())
                    }
                case .antigravity, .custom:
                    // Only providers with a documented status command can be checked; others stay "unknown".
                    if let spec = command.spec, !spec.statusArgs.isEmpty,
                       let result = Self.runStatus(spec.command, CLIProviderSpec.tokens(spec.statusArgs), env: command.environment) {
                        found[account.loginKey] = SignInState(signedIn: result.code == 0, detail: result.output.trimmingCharacters(in: .whitespacesAndNewlines), checked: Date())
                    }
                default: break
                }
            }
            await MainActor.run { self?.applySignIn(found) }
        }
    }
    func applySignIn(_ found: [String: SignInState]) {
        guard !found.isEmpty else { return }
        signIn.merge(found) { _, fresh in fresh }
        if let data = try? JSONEncoder().encode(signIn) { UserDefaults.standard.set(data, forKey: "signIn.v1") }
    }
    private static func runStatus(_ name: String, _ arguments: [String], env: [String: String], timeout: TimeInterval = 20) -> (code: Int32, output: String)? {
        guard let exe = Runner.find(name) else { return nil }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.arguments = arguments; p.environment = env
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        // Never leave a status check hanging.
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: Which models appear in the composer

    static func modelKey(_ model: ModelOption) -> String { model.provider.rawValue + "|" + model.id }
    /// Only cloud models are chosen one by one; Claude, Codex and local models are always listed, like on the phone.
    func isEnabled(_ model: ModelOption) -> Bool {
        guard model.provider == .openrouter else { return true }
        return enabledKeys?.contains(Self.modelKey(model)) ?? false
    }
    func setEnabled(_ model: ModelOption, _ on: Bool) {
        var keys = enabledKeys ?? Set(models.filter(isEnabled).map(Self.modelKey))
        if on { keys.insert(Self.modelKey(model)) } else { keys.remove(Self.modelKey(model)) }
        enabledKeys = keys
    }
    var listedModels: [ModelOption] { models.filter(isEnabled) + providerModels }
    var enabledCount: Int { listedModels.count }
    /// Adds an exact model ID the user typed, lists it and selects it.
    func addCustomModel(_ option: ModelOption) {
        if !models.contains(option) { models.append(option) }
        setEnabled(option, true)
        model = option
    }

    // MARK: OpenRouter catalog cache (so prices and ticked cloud models survive a restart)

    private struct CachedCloudModel: Codable { var id: String; var name: String; var input: Double?; var output: Double? }
    private var catalogURL: URL { stateURL.deletingLastPathComponent().appendingPathComponent("openrouter-catalog.json") }
    private func loadCloudCatalog() {
        guard let data = try? Data(contentsOf: catalogURL), let cached = try? JSONDecoder().decode([CachedCloudModel].self, from: data) else { return }
        models.removeAll { $0.provider == .openrouter }
        models += cached.map { ModelOption(id: $0.id, name: $0.name, provider: .openrouter) }
        for entry in cached { if let i = entry.input, let o = entry.output { prices[entry.id] = ModelPrice(input: i, output: o) } }
    }
    func saveCloudCatalog() {
        guard canSaveState else { return }
        let cached = models.filter { $0.provider == .openrouter }.map { CachedCloudModel(id: $0.id, name: $0.name, input: prices[$0.id]?.input, output: prices[$0.id]?.output) }
        guard let data = try? JSONEncoder().encode(cached) else { return }
        try? FileManager.default.createDirectory(at: catalogURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: catalogURL, options: .atomic)
    }

    private func nextSteerableMessage(_ id: UUID) -> QueuedMessage? {
        guard let next = queued[id]?.first, next.handed == nil, !next.text.hasPrefix("/"),
              let session = sessions.first(where: { $0.id == id }), session.working,
              let running = runningWith[id] else { return nil }
        let model = id == selected ? self.model : session.model
        let setup = RunningWith(model: model, permission: effectivePermission(session, provider: model.provider),
                                account: id == selected ? accountID : (session.accountID ?? "existing"))
        return setup == running ? next : nil
    }

    private func offerQueuedMessage(_ id: UUID) {
        guard let next = nextSteerableMessage(id), let runner = runners[id] else { return }
        let words = next.attachments.reduce(next.text) { $0 + "\nAttached project path: " + $1.path }
        if runner.steer(words) { queued[id]?[0].handed = words }
    }

    /// Codex exec has no live input. Resume its saved thread after an active tool has finished.
    private func resumeCodexWithQueuedMessage(_ id: UUID, runner: Runner) {
        guard runners[id] === runner, nextSteerableMessage(id) != nil,
              let session = sessions.first(where: { $0.id == id }), session.agentSessionID != nil,
              session.incognito != true,
              session.messages.last?.activities?.contains(where: { $0.status == "running" }) != true else { return }
        if resumingCodex.insert(id).inserted { runner.cancel() }
    }

    /// A queued message has been read by the running reply: show it in the chat and continue under it.
    func delivered(_ id: UUID, _ words: String) {
        guard let at = queued[id]?.firstIndex(where: { $0.handed == words }), let item = queued[id]?.remove(at: at) else { return }
        mutate(id) { session in
            let last = session.messages.count - 1
            guard last >= 0 else { return }
            session.messages[last].done = true
            session.messages[last].background = nil
            session.messages.append(Message(role: .user, text: item.text, attachments: item.attachments))
            session.messages.append(Message(role: .agent, text: "", done: false, by: self.runningWith[id]?.model, requestedPermission: self.runningWith[id]?.permission, capability: session.messages[last].capability))
        }
        offerQueuedMessage(id)
    }

    func stop(_ id: UUID) {
        resumingCodex.remove(id)
        finishPersistent(id)
        cancelRoute(id)
        if let s = sessions.first(where: { $0.id == id }), RunTarget.of(s) == .server { stopRemote(id) }
        runners[id]?.cancel()
        cancelAsks(for: id)
        Task { @MainActor in TeamStore.shared.cancel(id) }
        stopWorkers(id)
        let matching = pendingWrites.filter { $0.sessionID == id }
        pendingWrites.removeAll { $0.sessionID == id }
        matching.forEach { $0.continuation.resume(returning: false) }
    }

    func mutate(_ id: UUID, _ f: (inout Session) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }; f(&sessions[i])
    }

    @Published var accounts = ProviderConfig.default.accounts { didSet { if accounts != oldValue { saveProviders() } } }
    @Published var providerSpecs = ProviderConfig.default.specs { didSet { if providerSpecs != oldValue { saveProviders() } } }
    @Published var showModelPicker = false
    @Published var accountID = "existing"

    func chooseAccount(_ id: String) {
        accountID = id
        if let i = sessions.firstIndex(where: { $0.id == selected }) {
            sessions[i].accountID = id
            persist()
        }
    }
    @Published var models = ModelOption.all
    @Published var showConnections = false
    @Published var showCloudChooser = false
    /// What a running reply is waiting for, such as a local model loading.
    @Published var statusNotes: [UUID: String] = [:]
    /// your server's model details, kept on disk so they show when it cannot be reached.
    @Published var catalogFacts: [String: ModelFacts] = (try? JSONDecoder().decode([String: ModelFacts].self, from: Data(contentsOf: Store.factsURL))) ?? [:]
    static let factsURL = URL(fileURLWithPath: NSHomeDirectory() + "/.monoclone/catalog.json")
    var serverCodexModels: [ModelOption] = []
    /// Models installed on your server, runnable from the Mac.
    @Published var pcModels: [OllamaModelInfo] = []
    /// The last list is kept, so your server's models are there as soon as the app opens.
    static func savedPCModels(_ defaults: UserDefaults = .standard) -> [OllamaModelInfo] {
        defaults.data(forKey: "pc.models").flatMap { try? JSONDecoder().decode([OllamaModelInfo].self, from: $0) } ?? []
    }
    static func savePCModels(_ list: [OllamaModelInfo], _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: "pc.models") }
    }
    @MainActor func showSavedPCModels() {
        guard pcModels.isEmpty, syncConfigured else { return }
        pcModels = Self.savedPCModels()
        models.removeAll { RemoteOllama.isRemote($0.id) }
        models += pcOptions
    }
    /// Two refreshes at once would only repeat the same questions.
    var pcRefreshing = false
    var prefsBusy = false
    @Published var pcStatus = ""
    var pcOptions: [ModelOption] {
        pcModels.filter { !$0.name.lowercased().contains("hermes") && !$0.name.lowercased().contains("embed") }
            .map { ModelOption(id: RemoteOllama.prefix + $0.name, name: $0.name, provider: .ollama) }
    }
    func ollamaInfo(_ model: ModelOption) -> OllamaModelInfo? {
        RemoteOllama.isRemote(model.id) ? pcModels.first { $0.name == RemoteOllama.plain(model.id) } : ollamaModels.first { $0.name == model.id }
    }
    func isFavorite(_ model: ModelOption) -> Bool { favorites.contains(RemoteOllama.plain(model.id)) }
    func toggleFavorite(_ model: ModelOption) {
        let id = RemoteOllama.plain(model.id)
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
    }
    @MainActor func refreshPCModels() async {
        guard syncConfigured else { pcStatus = "Set up sync to run models on your server."; return }
        guard !pcRefreshing else { return }
        pcRefreshing = true; defer { pcRefreshing = false }
        await RemoteOllama.choose()
        let base = RemoteOllama.base
        do {
            var found = try await OllamaAPI.tags(base)
            for index in found.indices {
                if let old = pcModels.first(where: { $0.name == found[index].name }), !old.capabilities.isEmpty {
                    found[index].contextLength = old.contextLength; found[index].capabilities = old.capabilities
                } else if let detail = try? await OllamaAPI.show(base, model: found[index].name) {
                    found[index].contextLength = detail.contextLength; found[index].capabilities = detail.capabilities
                }
            }
            if found != pcModels {
                pcModels = found
                Self.savePCModels(found)
                models.removeAll { RemoteOllama.isRemote($0.id) }
                models += pcOptions
            }
            pcStatus = RemoteOllama.usingAway ? "Away from home: using your server through Cloudflare." : ""
        } catch {
            // Keep the last list so a chat's model does not vanish while offline.
            pcStatus = "Your server is not reachable right now."
        }
    }
    /// "v" (vision) and "t" (thinking) per cloud or subscription model, from your server's list. Kept for offline use.
    @Published var modelTags = UserDefaults.standard.dictionary(forKey: "model.tags") as? [String: String] ?? [:]
    func capabilities(_ model: ModelOption) -> (vision: Bool, thinking: Bool) {
        if model.provider == .ollama {
            let found = ollamaInfo(model)?.capabilities ?? []
            return (found.contains("vision"), found.contains("thinking"))
        }
        // Claude models all do both, even before the server has been reached.
        if model.provider == .claude { return (true, true) }
        let value = modelTags[model.provider.rawValue + "|" + model.id] ?? ""
        return (value.contains("v"), value.contains("t"))
    }
    /// Page the full-window settings opens on (a `ConnectionSettings.SettingsPage` raw value).
    var settingsTarget = "General"
    func openSettings(_ page: String = "General") { settingsTarget = page; showConnections = true }
    @Published var connectionStatus = "Refresh a provider to discover available models."
    @Published var authStatus = "Login status has not been checked."
    @Published var loginOutput = ""
    @Published var linesAdded = 0
    @Published var linesDeleted = 0
    @Published var changes = "Choose a working folder to inspect changes."
    @Published var terminalOutput = ""
    @Published var terminalCommand = ""
    @Published var terminalRunning = false
    @Published var showNotes = false
    private(set) var notesFolder = ""
    @Published var projectNotes = "" {
        didSet {
            guard syncAllowed, !notesFolder.isEmpty else { return }
            WorkspaceNotes.save(projectNotes, folder: notesFolder, defaults: .standard)
        }
    }

    func openNotes(_ path: String? = nil) {
        notesFolder = URL(fileURLWithPath: path ?? current?.folder ?? folder).standardizedFileURL.path
        projectNotes = syncAllowed ? WorkspaceNotes.read(folder: notesFolder, defaults: .standard) : ""
        showNotes = true
    }
    @Published var pendingWrites: [PendingWrite] = []
    @Published var remoteApprovals: [UUID: RemoteApproval] = [:]
    @Published var ollamaURL = UserDefaults.standard.string(forKey: "ollamaURL") ?? "http://127.0.0.1:11434" {
        didSet { UserDefaults.standard.set(ollamaURL, forKey: "ollamaURL") }
    }
    var canSaveState = true
    /// Only the real app talks to the sync server. Tests and previews that use a temp file must never push to it.
    var syncAllowed = false
    private var authProcess: Process?
    private var terminalProcess: Process?
    let stateURL: URL

    // Ollama (Settings > Local models).
    @Published var ollamaModels: [OllamaModelInfo] = []
    @Published var ollamaVersion: String?
    @Published var ollamaStatus = "Not checked yet."
    @Published var ollamaChecking = false
    /// Model names with a load/unload/delete request in flight.
    @Published var ollamaBusy: Set<String> = []
    @Published var pullName = ""
    @Published var pullProgress: OllamaPullProgress?
    private var pullTask: Task<Void, Never>?

    /// `load: false` (tests, previews) never touches the real workspace file unless a separate
    /// `stateFile` is given. An earlier test run overwrote the real file because it did.
    init(load: Bool = true, stateFile: URL? = nil) {
        if load { PromptPolicy.migrate(); AppIdentity.migrateDefaultsOnce() }
        // `load: false` without a file gets a throwaway path, so nothing (even a stray persist or
        // new-projects.json read) can ever reach the real workspace folder.
        self.stateURL = stateFile ?? (load ? URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/MonoClone/workspace.json")
            : FileManager.default.temporaryDirectory.appendingPathComponent("MonoClone-unsaved-" + UUID().uuidString).appendingPathComponent("workspace.json"))
        canSaveState = load || stateFile != nil
        syncAllowed = load && stateFile == nil
        guard load else { return }
        defer { loadDrafts() }
        if syncAllowed, ProviderConfig.exists { reloadProviders() }
        loadWorkspaceFile()
        loadCloudCatalog()
        if load && stateFile == nil { retireFolderProjects(); applyNewProjectFile() }
        // One-time port of Monocode Native chats (the user asked for it); Settings > Data can re-run it.
        if !UserDefaults.standard.bool(forKey: "monocodeImported.v1"), MonocodeImport.available() {
            Task { @MainActor [weak self] in self?.importMonocodeChats() }
        }
        if load && stateFile == nil { importDroppedChats() }
        refreshSignIn()
        if load && stateFile == nil { startSyncLoop(); Task { await self.refreshCredits() } }
        Task.detached { [weak self] in
            let latest = UsageReader.codexLatest()
            await MainActor.run { self?.applyUsage(latest.reduce(into: [:]) { $0[UsageKey.codex($1.key)] = $1.value }) }
        }
        // Reads only ~/.codex/models_cache.json metadata; no network request or credential access.
        Task { @MainActor [weak self] in await self?.refreshCodexModels(announce: false) }
        // Read-only metadata calls to the local Ollama server (version, tags, ps, show).
        Task { @MainActor [weak self] in await self?.refreshOllama() }
    }
    /// Restore the saved chats independently of account discovery and sync.
    func loadWorkspaceFile() {
        do {
            if FileManager.default.fileExists(atPath: stateURL.path) {
                let state = try JSONDecoder().decode(SavedWorkspace.self, from: Data(contentsOf: stateURL))
                sessions = state.sessions.map { session in
                    var s = session
                    if s.working { s.working = false; if !s.messages.isEmpty { s.messages[s.messages.count - 1].done = true; s.messages[s.messages.count - 1].text += "\nInterrupted when the app closed." } }
                    return s
                }
                folder = state.folder; adoptSavedAccounts(state.accounts)
                projects = state.projects ?? []
                // Opens on a fresh screen; the last chat's model stays picked. Chats are in the sidebar.
                if let last = sessions.first(where: { $0.id == state.selected }) { model = last.model; accountID = last.accountID ?? "existing" }
            }
        } catch {
            let backup = stateURL.appendingPathExtension("unreadable-" + UUID().uuidString)
            do { try FileManager.default.copyItem(at: stateURL, to: backup); connectionStatus = "Saved workspace could not be loaded. A backup was preserved beside it." }
            catch { canSaveState = false; connectionStatus = "Saved workspace could not be loaded or backed up. Original state file is still at " + stateURL.path }
        }
    }

    /// Chats dropped as Session JSON files into Application Support/MonoClone/imports are added at launch
    /// (for example one exported from another tool). Each file is then moved into imports/done, never deleted.
    func importDroppedChats() {
        let fm = FileManager.default
        let folder = stateURL.deletingLastPathComponent().appendingPathComponent("imports")
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter({ $0.pathExtension == "json" }), !files.isEmpty else { return }
        let done = folder.appendingPathComponent("done")
        try? fm.createDirectory(at: done, withIntermediateDirectories: true)
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let data = try? Data(contentsOf: file), let session = try? JSONDecoder().decode(Session.self, from: data),
               !sessions.contains(where: { $0.id == session.id || ($0.importedFrom != nil && $0.importedFrom == session.importedFrom) }) {
                sessions.insert(session, at: 0)
            }
            try? fm.moveItem(at: file, to: done.appendingPathComponent(file.lastPathComponent))
        }
        persist()
    }
    /// Brings chats over from Monocode Native. Chats already imported are skipped.
    @MainActor @discardableResult func importMonocodeChats() -> String {
        guard MonocodeImport.available() else { return "Monocode Native's chat database was not found." }
        do {
            let found = try MonocodeImport.read()
            let known = Set(sessions.compactMap(\.importedFrom))
            let fresh = found.filter { !known.contains($0.importedFrom ?? "") }
            sessions = (sessions + fresh).sorted { $0.created > $1.created }
            UserDefaults.standard.set(true, forKey: "monocodeImported.v1")
            persist()
            let hidden = fresh.filter { $0.archived == true }.count
            let message = fresh.isEmpty ? "Nothing new to import (\(found.count) Monocode chats already here)."
                : "Imported \(fresh.count) chats from Monocode Native" + (hidden > 0 ? " (\(hidden) heartbeat chats are in the archive)." : ".")
            importStatus = message
            return message
        } catch {
            importStatus = error.localizedDescription
            return error.localizedDescription
        }
    }
    @Published var importStatus = ""
    @Published var syncStatus = ""
    var syncBusy = false
    var lastAccountUsageSent = ""
    @Published var mirrorStatus = ""
    var mirrorBusy = false
    var mirrorRequested = false
    var mirrorPriority: [String] = []
    var mirrorLast: [String: Date] = [:]

    func persist() {
        guard canSaveState else { return }
        do {
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let kept = sessions.filter { $0.incognito != true && (!$0.messages.isEmpty || $0.projectID != nil) }
            let data = try JSONEncoder().encode(SavedWorkspace(sessions: kept, selected: kept.contains(where: { $0.id == selected }) ? selected : nil, folder: folder, accounts: accounts, projects: projects))
            try data.write(to: stateURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
        } catch { connectionStatus = "Could not save workspace: " + error.localizedDescription }
    }
    func chooseFolder() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.prompt = "Use folder"; panel.message = "Choose the working folder for new sessions."
        panel.directoryURL = URL(fileURLWithPath: folder)
        if panel.runModal() == .OK, let url = panel.url { setFolder(url.path) }
    }
    /// Sets the working folder for new sessions. Existing sessions keep their own folder.
    func setFolder(_ path: String) {
        folder = path
        selected = nil; persist(); refreshChanges()
        Task { @MainActor [weak self] in self?.mirrorSoon(path) }
    }
    private func rememberSelection(_ id: UUID) {
        if historyPosition >= 0 && selectionHistory.indices.contains(historyPosition) && selectionHistory[historyPosition] == id { return }
        if historyPosition + 1 < selectionHistory.count { selectionHistory = Array(selectionHistory.prefix(historyPosition + 1)) }
        selectionHistory.append(id); historyPosition = selectionHistory.count - 1
    }
    func navigate(_ offset: Int) {
        let position = historyPosition + offset
        guard selectionHistory.indices.contains(position) else { return }
        historyPosition = position; let id = selectionHistory[position]
        selected = id
        if let s = current { model = s.model; accountID = s.accountID ?? "existing" }
        refreshChanges()
    }
    func rename(_ id: UUID, title: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }), !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        sessions[index].title = title; persist()
    }
    func archive(_ id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }), !sessions[index].working else { return }
        sessions[index].archived = sessions[index].archived != true
        if sessions[index].archived == true { close(id) }
        persist()
    }
    @MainActor func refreshCodexModels(announce: Bool = true) async {
        let cacheURL = codexCacheURL
        let found = await ModelDiscovery.codexModels(cacheURL: cacheURL)
        models.removeAll { $0.provider == .codex }
        models.insert(contentsOf: found, at: 0)
        mergeServerCodexModels()
        retireCodexDefault()
        let discovered = found.count
        if announce { connectionStatus = discovered > 0
            ? "Loaded \(discovered) Codex models from the Codex CLI's local model cache."
            : "No Codex model list found. Open Codex once, or enter an exact model ID." }
        await updateEffortChoices()
    }
    /// "Codex default" is no longer offered. Chats and the picker that used it move to the newest GPT model.
    func retireCodexDefault() {
        guard let newest = models.first(where: { $0.provider == .codex && $0.id != "default" }) else { return }
        func old(_ m: ModelOption) -> Bool { m.provider == .codex && m.id == "default" }
        if old(model) { model = newest }
        for i in sessions.indices where old(sessions[i].model) { sessions[i].model = newest }
    }
    /// Limits the reasoning menu to levels the selected model supports and keeps the
    /// current effort valid. Falls back to the cached default level, then Medium.
    @MainActor func updateEffortChoices() async {
        let cacheURL = codexCacheURL
        let modelID = model.id, provider = model.provider
        var levels: [String] = []
        if provider == .codex { levels = await ModelDiscovery.codexReasoningEfforts(for: modelID, cacheURL: cacheURL) }
        guard model.id == modelID, model.provider == provider else { return }
        codexEffortLevels = levels
        let choices = effortChoices
        guard !choices.isEmpty, !choices.contains(effort) else { return }
        var fallback: Effort?
        if provider == .codex, let level = await ModelDiscovery.codexDefaultReasoningEffort(for: modelID, cacheURL: cacheURL) {
            fallback = Effort(codexLevel: level)
        }
        guard model.id == modelID else { return }
        if let fallback, choices.contains(fallback) { effort = fallback }
        else { effort = choices.contains(.medium) ? .medium : choices[0] }
    }
    @MainActor func refreshModels(_ provider: Provider) async {
        if provider == .codex { await refreshCodexModels(); return }
        if provider == .ollama { await refreshOllama(); connectionStatus = ollamaStatus; return }
        connectionStatus = "Loading \(provider.rawValue) models…"
        do {
            let url = try HTTP.endpoint("https://openrouter.ai/api", "/v1/models", local: false)
            let response = try await HTTP.json(url)
            let entries = response["data"] as? [[String: Any]] ?? []
            var newPrices: [String: ModelPrice] = [:]
            let found = entries.compactMap { entry -> ModelOption? in
                guard let id = entry["id"] as? String else { return nil }
                if let pricing = entry["pricing"] as? [String: Any],
                   let input = Double(pricing["prompt"] as? String ?? ""), let output = Double(pricing["completion"] as? String ?? "") {
                    newPrices[id] = ModelPrice(input: input * 1_000_000, output: output * 1_000_000)
                }
                return ModelOption(id: id, name: entry["name"] as? String ?? id, provider: provider)
            }.sorted { $0.name < $1.name }
            models.removeAll { $0.provider == provider }; models += found
            prices = newPrices
            saveCloudCatalog()
            await addImageOnlyModels()
            connectionStatus = "Loaded \(found.count) \(provider.rawValue) models. Cloud catalog includes both open and proprietary models."
        } catch { connectionStatus = error.localizedDescription }
    }

    /// Asks OpenRouter about the saved key (label, spend and remaining limit). Sends only the key.
    @MainActor func testOpenRouterKey() async {
        guard let key = KeyVault.read("openrouter")?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            connectionStatus = "No OpenRouter key is saved. Paste it above and press Save."; return
        }
        connectionStatus = "Checking the OpenRouter key…"
        do {
            let url = try HTTP.endpoint("https://openrouter.ai/api", "/v1/key", local: false)
            let json = try await HTTP.json(url, key: key, timeout: 30, providerMessage: true)
            let info = json["data"] as? [String: Any] ?? [:]
            var parts = ["Key works"]
            if let label = info["label"] as? String { parts[0] += " (" + label + ")" }
            if let usage = info["usage"] as? Double { parts.append(String(format: "spent $%.2f", usage)) }
            if let remaining = info["limit_remaining"] as? Double { parts.append(String(format: "$%.2f left on this key's limit", remaining)) }
            if info["is_free_tier"] as? Bool == true { parts.append("free tier: add credit to use paid models") }
            connectionStatus = parts.joined(separator: " · ")
        } catch { connectionStatus = error.localizedDescription + " Replace the key on this page if it is rejected." }
    }

    // MARK: Ollama

    /// Checks the server version, lists installed models (/api/tags), marks the ones loaded in
    /// memory (/api/ps), then fills context length and capabilities from /api/show.
    @MainActor func refreshOllama() async {
        guard !ollamaChecking else { return }
        ollamaChecking = true
        defer { ollamaChecking = false }
        let base = ollamaURL
        do {
            let version = try await OllamaAPI.version(base)
            var found = try await OllamaAPI.tags(base)
            let running = (try? await OllamaAPI.running(base)) ?? [:]
            for index in found.indices {
                if let old = ollamaModels.first(where: { $0.name == found[index].name }) {
                    found[index].contextLength = old.contextLength; found[index].capabilities = old.capabilities
                }
                if let live = running[found[index].name] {
                    found[index].loaded = true; found[index].vramBytes = live.vram; found[index].expiresAt = live.expires
                }
            }
            guard base == ollamaURL else { return }
            ollamaVersion = version
            ollamaModels = found
            models.removeAll { $0.provider == .ollama }
            // Hermes variants are hidden from the list (they stay installed). Everything else, abliterated included, is listed.
            models += found.filter { !$0.name.lowercased().contains("hermes") }.map { ModelOption(id: $0.name, name: $0.name, provider: .ollama) }
            models += pcOptions
            let loadedCount = found.filter(\.loaded).count
            ollamaStatus = "Ollama \(version) at \(base) · \(found.count) installed · \(loadedCount) loaded in memory."
            for name in found.filter({ $0.capabilities.isEmpty }).map(\.name) {
                guard let detail = try? await OllamaAPI.show(base, model: name), base == ollamaURL,
                      let index = ollamaModels.firstIndex(where: { $0.name == name }) else { continue }
                ollamaModels[index].contextLength = detail.contextLength
                ollamaModels[index].capabilities = detail.capabilities
            }
        } catch {
            guard base == ollamaURL else { return }
            ollamaVersion = nil
            ollamaStatus = "Ollama is not reachable at \(base). Start the Ollama app or `ollama serve`, then refresh. " + error.localizedDescription
        }
    }

    /// Downloads a model with `/api/pull`, showing streamed progress. Only runs when the user
    /// presses Download; the app never pulls weights on its own.
    @MainActor func pullOllamaModel() {
        let name = pullName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, pullTask == nil else { return }
        let base = ollamaURL
        pullProgress = OllamaPullProgress(status: "Starting download…")
        pullTask = Task { @MainActor [weak self] in
            do {
                try await OllamaAPI.pull(base, model: name) { progress in self?.pullProgress = progress }
                self?.ollamaStatus = "Downloaded \(name)."
                self?.pullName = ""
            } catch let error as URLError where error.code == .cancelled {
                self?.ollamaStatus = "Download of \(name) stopped."
            } catch is CancellationError {
                self?.ollamaStatus = "Download of \(name) stopped."
            } catch {
                self?.ollamaStatus = error.localizedDescription
            }
            self?.pullProgress = nil
            self?.pullTask = nil
            await self?.refreshOllama()
        }
    }
    @MainActor func cancelOllamaPull() { pullTask?.cancel() }
    var ollamaPulling: Bool { pullTask != nil }

    /// Loads a model into memory or unloads it (`keep_alive: 0`).
    @MainActor func setOllamaLoaded(_ name: String, loaded: Bool) async {
        ollamaBusy.insert(name)
        do {
            try await OllamaAPI.setLoaded(ollamaURL, model: name, loaded: loaded,
                                          keepAlive: UserDefaults.standard.string(forKey: Pref.ollamaKeepAlive) ?? "5m")
            ollamaStatus = loaded ? "Loaded \(name) into memory." : "Unloaded \(name) from memory."
        } catch { ollamaStatus = error.localizedDescription }
        ollamaBusy.remove(name)
        await refreshOllama()
    }

    /// Removes a model from the Ollama server. The UI asks for confirmation first.
    @MainActor func deleteOllamaModel(_ name: String) async {
        ollamaBusy.insert(name)
        do {
            try await OllamaAPI.delete(ollamaURL, model: name)
            ollamaStatus = "Deleted \(name) from Ollama."
            if model.provider == .ollama && model.id == name { model = ModelOption.fallback }
        } catch { ollamaStatus = error.localizedDescription }
        ollamaBusy.remove(name)
        await refreshOllama()
    }
    func checkLogin(_ provider: Provider, account: AccountProfile? = nil) {
        guard authProcess == nil else { return }
        launchAuth(provider, account: account, login: false)
    }
    func startLogin(_ provider: Provider, account: AccountProfile? = nil) {
        guard authProcess == nil else { return }
        if let dir = account?.configDirectory { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
        launchAuth(provider, account: account, login: true)
    }
    private func launchAuth(_ provider: Provider, account: AccountProfile?, login: Bool) {
        let command = CLICommand.make(model: ModelOption(id: "default", name: "", provider: provider), account: account, permission: .readOnly, effort: .medium, resume: nil)
        if let spec = command.spec, (login ? spec.loginArgs : spec.statusArgs).isEmpty {
            authStatus = login ? "\(spec.name) has no sign-in command. Sign in by running \(spec.command) in a terminal." : "\(spec.name) has no status command to check."
            return
        }
        guard let exe = Runner.find(command.executable) else { authStatus = "Install the \(command.executable) CLI first."; return }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: exe); p.environment = command.environment
        if let spec = command.spec { p.arguments = CLIProviderSpec.tokens(login ? spec.loginArgs : spec.statusArgs) }
        else { p.arguments = provider == .claude ? ["auth", login ? "login" : "status"] : (login ? ["login", "--device-auth"] : ["login", "status"]) }
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        authStatus = login ? "Complete the official provider sign-in flow." : "Checking login…"
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if login, let text = String(data: d, encoding: .utf8) { DispatchQueue.main.async { self?.loginOutput += text; if (self?.loginOutput.count ?? 0) > 12000 { self?.loginOutput = String(self?.loginOutput.suffix(12000) ?? "") } } }
        }
        p.terminationHandler = { [weak self] process in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.authStatus = process.terminationStatus == 0 ? "\(provider.rawValue): signed in." : "\(provider.rawValue): sign-in required or check failed."; self?.authProcess = nil; self?.loginOutput = "" }
        }
        do { try p.run(); authProcess = p } catch { authStatus = error.localizedDescription }
    }
    func cancelLogin() { authProcess?.terminate(); loginOutput = "" }
    func refreshChanges() {
        let workingFolder = current?.folder ?? folder
        DispatchQueue.global().async { [weak self] in
            let p = Process(), pipe = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git"); p.arguments = ["-C", workingFolder, "diff", "--no-ext-diff", "--stat"]
            p.standardOutput = pipe; p.standardError = pipe
            do {
                try p.run(); let data = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
                let text = p.terminationStatus == 0 ? (String(data: data, encoding: .utf8) ?? "") : "This folder is not a Git repository."
                let countsProcess = Process(), countsPipe = Pipe()
                countsProcess.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                countsProcess.arguments = ["-C", workingFolder, "diff", "--no-ext-diff", "--numstat"]
                countsProcess.standardOutput = countsPipe; countsProcess.standardError = FileHandle.nullDevice
                try countsProcess.run()
                let counts = String(decoding: countsPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                countsProcess.waitUntilExit()
                var added = 0, deleted = 0
                for line in counts.split(separator: "\n") {
                    let columns = line.split(separator: "\t")
                    if columns.count >= 2 { added += Int(columns[0]) ?? 0; deleted += Int(columns[1]) ?? 0 }
                }
                DispatchQueue.main.async { self?.changes = text.isEmpty ? "No tracked changes. New untracked files are not included." : text; self?.linesAdded = added; self?.linesDeleted = deleted }
            } catch { DispatchQueue.main.async { self?.changes = error.localizedDescription } }
        }
    }
    func runTerminal() {
        guard !terminalRunning, !terminalCommand.isEmpty else { return }
        let command = terminalCommand; terminalCommand = ""; terminalOutput += "\n$ " + command + "\n"
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lc", command]; p.currentDirectoryURL = URL(fileURLWithPath: current?.folder ?? folder)
        p.standardOutput = pipe; p.standardError = pipe; p.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            DispatchQueue.main.async { self?.terminalOutput += String(decoding: data, as: UTF8.self) }
        }
        p.terminationHandler = { [weak self] process in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.terminalRunning = false; self?.terminalProcess = nil; self?.terminalOutput += "\n[exit \(process.terminationStatus)]\n"; self?.refreshChanges() }
        }
        do { try p.run(); terminalProcess = p; terminalRunning = true } catch { terminalOutput += error.localizedDescription }
    }
    func stopTerminal() { terminalProcess?.terminate() }
}

struct PendingWrite: Identifiable {
    let id = UUID()
    let sessionID: UUID
    let path: String
    let content: String
    let continuation: CheckedContinuation<Bool, Never>
}

enum WorkspaceNotes {
    private static let key = "workspaceNotes.v1"

    static func read(folder: String, defaults: UserDefaults) -> String {
        if let notes = defaults.dictionary(forKey: key) { return notes[folder] as? String ?? "" }
        // The old global entry remains an untouched backup. Seed only the first folder opened.
        let legacy = defaults.string(forKey: "projectNotes") ?? ""
        save(legacy, folder: folder, defaults: defaults)
        return legacy
    }

    static func save(_ text: String, folder: String, defaults: UserDefaults) {
        var notes = defaults.dictionary(forKey: key) ?? [:]
        notes[folder] = text
        defaults.set(notes, forKey: key)
    }
}
