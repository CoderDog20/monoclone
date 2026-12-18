import SwiftUI

/// A team like Berry's: an orchestrator splits the goal, workers do the parts one after another,
/// checkers review. Each member can use any listed model.
struct TeamMember: Identifiable, Codable, Equatable {
    enum Role: String, Codable, CaseIterable { case orchestrator, worker, checker }
    var id = UUID()
    var name: String
    var role: Role
    var model: ModelOption
    var job: String
    var symbol: String { role == .orchestrator ? "point.3.connected.trianglepath.dotted" : role == .worker ? "hammer" : "checkmark.seal" }
}

struct TeamProgress: Equatable {
    enum State: String { case idle = "Idle", waiting = "Waiting", working = "Working", done = "Done", failed = "Failed", stopped = "Stopped" }
    var state = State.idle
    var task = ""
    var output = ""
    var action = ""
}

@MainActor final class TeamStore: ObservableObject {
    static let shared = TeamStore()
    /// Off for offscreen previews, so demo members never reach the saved team.
    static var persists = true
    /// The chat the running team is writing into.
    private(set) var sessionID: UUID?
    @Published var members: [TeamMember] = [] { didSet { save() } }
    @Published var progress: [UUID: TeamProgress] = [:]
    @Published var goal = ""
    @Published var running = false
    @Published var note = ""
    private let file: URL
    private var runner: Runner?
    private var task: Task<Void, Never>?
    /// Replaced in tests so a team can run without any model.
    var call: ((TeamMember, String, Permission) async -> (Bool, String))?

    init(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".monoclone/team.json")) {
        self.file = file
        members = (try? JSONDecoder().decode([TeamMember].self, from: Data(contentsOf: file))) ?? []
    }
    private func save() {
        guard Self.persists else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(members).write(to: file, options: .atomic)
    }

    func createDefault(_ model: ModelOption) {
        members = [TeamMember(name: "Orchestrator", role: .orchestrator, model: model, job: "Split the goal into parts and give each worker one."),
                   TeamMember(name: "Worker 1", role: .worker, model: model, job: "Do the main part of the work."),
                   TeamMember(name: "Worker 2", role: .worker, model: model, job: "Do the remaining part: tests, docs or polish."),
                   TeamMember(name: "Checker", role: .checker, model: model, job: "Review the work and list real problems.")]
        progress = [:]
    }
    func add(_ role: TeamMember.Role, model: ModelOption) {
        let number = members.filter { $0.role == role }.count + 1
        members.append(TeamMember(name: (role == .worker ? "Worker " : "Checker ") + "\(number)", role: role, model: model, job: ""))
    }
    func remove(_ id: UUID) { members.removeAll { $0.id == id }; progress[id] = nil }

    static func planPrompt(goal: String, orchestrator: TeamMember, workers: [TeamMember]) -> String {
        "You lead a team of agents working in the same project folder. \(orchestrator.job)\n\nGoal: \(goal)\n\nWorkers:\n"
            + workers.map { "- \($0.name): \($0.job.isEmpty ? "general work" : $0.job)" }.joined(separator: "\n")
            + "\n\nDo not change any files. Reply with only JSON: {\"tasks\":[{\"name\":\"<worker name>\",\"task\":\"<what that worker should do>\"}]}"
    }
    /// The tasks by worker name; a reply that is not the asked JSON gives none.
    static func parsePlan(_ reply: String) -> [String: String] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any], let tasks = json["tasks"] as? [[String: Any]] else { return [:] }
        return Dictionary(tasks.compactMap { t in (t["name"] as? String).flatMap { n in (t["task"] as? String).map { (n, $0) } } }, uniquingKeysWith: { a, b in a + " " + b })
    }

    func run(_ store: Store) {
        let aim = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let workers = members.filter { $0.role == .worker }
        if aim.isEmpty { note = "Type the goal first."; return }
        if workers.isEmpty { note = "Add at least one worker."; return }
        guard !running else { return }
        if store.current == nil { store.newSession() }
        guard let sessionID = store.current?.id, store.current?.working != true else { note = "This chat is busy. Wait or start a new one."; return }
        note = ""; running = true
        progress = Dictionary(members.map { ($0.id, TeamProgress(state: .waiting)) }, uniquingKeysWith: { a, _ in a })
        let folder = store.current?.folder ?? store.folder, permission = store.permission
        let incognito = store.current?.incognito == true
        store.beginTeamReply(sessionID, goal: aim)
        self.sessionID = sessionID
        task = Task { @MainActor in
            var reports: [String] = []
            func member(_ m: TeamMember, _ prompt: String, _ allowed: Permission) async -> (Bool, String) {
                let result = await self.step(m, prompt, allowed, store: store, sessionID: sessionID, folder: folder, incognito: incognito)
                if m.role != .orchestrator { store.showTeamProgress(sessionID, (reports + ["**\(m.name)**\n\n\(result.1)"]).joined(separator: "\n\n")) }
                return result
            }
            var plan: [String: String] = [:]
            if let lead = members.first(where: { $0.role == .orchestrator }) {
                let (ok, reply) = await member(lead, Self.planPrompt(goal: aim, orchestrator: lead, workers: workers), .readOnly)
                if ok { plan = Self.parsePlan(reply) }
            }
            for w in workers where !Task.isCancelled {
                let part = plan[w.name] ?? (w.job.isEmpty ? aim : w.job)
                progress[w.id]?.task = part
                let before = reports.isEmpty ? "" : "\n\nWhat earlier workers reported:\n" + String(reports.joined(separator: "\n\n").suffix(6000))
                let (_, reply) = await member(w, "Team goal: \(aim)\n\nYour part: \(part)\(before)\n\nDo your part in this project folder, then report briefly what you did.", permission)
                reports.append("**\(w.name)**\n\n\(reply)")
            }
            for c in members where c.role == .checker && !Task.isCancelled {
                progress[c.id]?.task = c.job
                let (_, reply) = await member(c, "Team goal: \(aim)\n\nWorker reports:\n\(String(reports.joined(separator: "\n\n").suffix(8000)))\n\nYour job: \(c.job.isEmpty ? "Check the work." : c.job)\nInspect the actual files. Do not change anything. List real problems, or say it looks right.", .readOnly)
                reports.append("**\(c.name)**\n\n\(reply)")
            }
            let stopped = Task.isCancelled
            for (id, p) in progress where p.state == .waiting || p.state == .working { progress[id]?.state = .stopped }
            running = false; self.sessionID = nil
            store.finishTeamReply(sessionID, text: (stopped ? "Team stopped.\n\n" : "") + reports.joined(separator: "\n\n"))
        }
    }

    private func step(_ m: TeamMember, _ prompt: String, _ allowed: Permission, store: Store, sessionID: UUID, folder: String, incognito: Bool) async -> (Bool, String) {
        progress[m.id]?.state = .working
        let result: (Bool, String)
        if let call { result = await call(m, prompt, allowed) }
        else { result = await ask(m, prompt, allowed, store: store, sessionID: sessionID, folder: folder, incognito: incognito) }
        if Task.isCancelled { progress[m.id]?.state = .stopped; return (false, result.1) }
        progress[m.id]?.state = result.0 ? .done : .failed
        progress[m.id]?.output = result.1
        return result
    }

    private func ask(_ m: TeamMember, _ prompt: String, _ permission: Permission, store: Store, sessionID: UUID, folder: String, incognito: Bool) async -> (Bool, String) {
        let account = store.accounts.first { $0.id == store.accountID }
        var output = ""
        let current = Runner(); runner = current
        let code: Int32 = await withCheckedContinuation { continuation in
            current.run(model: m.model, account: account, prompt: prompt, history: [Message(role: .user, text: prompt)], cwd: folder, permission: permission, effort: store.effort,
                        resume: nil, ollamaURL: store.ollamaURL, systemPrompt: "", incognito: incognito,
                        onChunk: { [weak self] c in output += c; self?.progress[m.id]?.output = output },
                        onSession: { _ in },
                        approve: { path, content in await store.approveWrite(sessionID, path: path, content: content) },
                        onActivity: { [weak self] a in self?.progress[m.id]?.action = a.title + " " + a.detail.prefix(80) },
                        outputs: store.facts(m.model).outputs,
                        onDone: { continuation.resume(returning: $0) })
        }
        return (code == 0, output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func stop(_ store: Store) {
        guard let sessionID else { return }
        cancel(sessionID); store.stop(sessionID)   // also declines any write waiting for approval
    }
    /// Stops the team writing into this chat, if that is the one.
    func cancel(_ chat: UUID) {
        guard chat == sessionID else { return }
        task?.cancel(); runner?.cancel()
    }
}

extension Store {
    /// The team writes into the chat you are in, so the result stays with it.
    func beginTeamReply(_ id: UUID, goal: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        takeSnapshot(i)
        if sessions[i].messages.isEmpty, sessions[i].incognito != true { sessions[i].title = String(goal.prefix(40)) }
        sessions[i].messages.append(Message(role: .user, text: "Team goal: " + goal))
        sessions[i].messages.append(Message(role: .agent, text: "", done: false))
        sessions[i].working = true
    }
    func showTeamProgress(_ id: UUID, _ text: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), !sessions[i].messages.isEmpty else { return }
        sessions[i].messages[sessions[i].messages.count - 1].text = text
    }
    func finishTeamReply(_ id: UUID, text: String) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), !sessions[i].messages.isEmpty else { return }
        sessions[i].messages[sessions[i].messages.count - 1].text = text
        sessions[i].messages[sessions[i].messages.count - 1].done = true
        sessions[i].working = false
        persist(); refreshChanges()
        // Anything you typed while the team was working goes out now.
        if var waiting = queued[id], !waiting.isEmpty {
            let next = waiting.removeFirst(); queued[id] = waiting
            send(next.text, attachments: next.attachments, to: id)
        }
    }
    func approveWrite(_ id: UUID, path: String, content: String) async -> Bool {
        await withCheckedContinuation { continuation in pendingWrites.append(PendingWrite(sessionID: id, path: path, content: content, continuation: continuation)) }
    }
    /// Remembers how a chat's folder looked before the agent touched it.
    func takeSnapshot(_ index: Int) {
        let session = sessions[index]
        if snapshots[session.id]?.root.path != URL(fileURLWithPath: session.folder).standardizedFileURL.resolvingSymlinksInPath().path {
            snapshots[session.id] = FolderSnapshot.take(session.folder)
        }
    }
}

/// Looks and works like the model button under the chat box, with the same picker.
struct MemberModelButton: View {
    let model: ModelOption
    let pick: (ModelOption) -> Void
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                ProviderIcon(provider: model.provider, size: 12)
                Text(compactModelName(model)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(T.dim)
            }
            .foregroundStyle(T.text).padding(.horizontal, 8).frame(height: 27)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(alignment: .leading) { SourceBar(provider: model.provider).padding(.vertical, 5).padding(.leading, 1) }
        }
        .buttonStyle(.plain).help("Choose this member's model")
        .dropdown(isPresented: $open) { ModelPicker(close: { open = false }, chosen: model, onPick: pick) }
    }
}

struct AgentTeamTab: View {
    @EnvironmentObject var store: Store
    @State private var open: Set<UUID> = []

    /// Lead chats that have started workers; the selected chat first.
    private var leads: [UUID] {
        store.workerRuns.filter { $0.key == store.selected ? !$0.value.isEmpty : $0.value.contains { $0.state == .running } }.keys.sorted { a, b in a == store.selected && b != store.selected }
    }
    private var running: Int { store.runningWorkerCount }
    private var summary: String {
        let runs = store.workerRuns.values.flatMap { $0 }
        let failed = runs.filter { $0.state == .failed }.count
        let stopped = runs.filter { $0.state == .stopped }.count
        let counts = [(running, "working"), (failed, "failed"), (stopped, "stopped")]
        return counts.allSatisfy { $0.0 == 0 } ? "All done" :
            counts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
    private var total: Int { store.workerRuns.values.reduce(0) { $0 + $1.count } }

    var body: some View {
        if leads.isEmpty && store.subagentChats.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 28, weight: .light)).foregroundStyle(T.faint)
                Text("No agents yet").font(.system(size: 13, weight: .medium)).foregroundStyle(T.dim)
                Text("When a chat starts subagents or a project chat hands work to workers, each one appears here live with its job, what it is doing now and its report.")
                    .font(.system(size: 11)).foregroundStyle(T.faint).multilineTextAlignment(.center)
            }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !leads.isEmpty {
                        HStack(spacing: 6) {
                            if running > 0 { PulsingDot(color: T.accent) }
                            Text(summary).font(.system(size: 12, weight: .semibold)).foregroundStyle(T.text)
                            Text("of \(total)").font(.system(size: 11)).foregroundStyle(T.faint)
                            Spacer()
                        }.padding(.horizontal, 2)
                        ForEach(leads, id: \.self) { lead in section(lead) }
                    }
                    if !store.subagentChats.isEmpty {
                        HStack(spacing: 6) {
                            if store.runningSubagentCount > 0 { PulsingDot(color: T.accent) }
                            Text(store.runningSubagentCount > 0 ? "\(store.runningSubagentCount) subagent\(store.runningSubagentCount == 1 ? "" : "s") working" : "Subagents")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(T.text)
                            Spacer()
                        }.padding(.horizontal, 2)
                        ForEach(store.subagentChats) { chat in SubagentSection(session: chat) }
                    }
                }.padding(12)
            }
        }
    }

    private func section(_ lead: UUID) -> some View {
        let runs = store.workerRuns[lead] ?? []
        let busy = runs.contains { $0.state == .running }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(store.sessions.first { $0.id == lead }?.title ?? "Chat").font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1)
                Spacer()
                if busy { Button { store.stopWorkers(lead) } label: { Text("Stop all").frame(minHeight: 28) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.dim) }
                else { Button { store.clearWorkers(lead) } label: { Text("Clear").frame(minHeight: 28) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.dim) }
            }
            ForEach(runs) { run in card(run, lead: lead) }
        }
    }

    private func tint(_ s: WorkerRun.State) -> Color {
        switch s { case .running: T.accent; case .done: T.add; case .failed: T.del; case .stopped: T.faint }
    }

    private func card(_ run: WorkerRun, lead: UUID) -> some View {
        let isOpen = open.contains(run.id)
        return VStack(alignment: .leading, spacing: 8) {
            Button { if isOpen { open.remove(run.id) } else { open.insert(run.id) } } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Group {
                        if run.state == .running { PulsingDot(color: T.accent) } else { Circle().fill(tint(run.state)).frame(width: 7, height: 7) }
                    }.frame(width: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.brief.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(T.text).lineLimit(1)
                        Text(run.brief.worker.label).font(.system(size: 10.5)).foregroundStyle(T.faint)
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(run.state.rawValue).font(.system(size: 11, weight: .medium)).foregroundStyle(tint(run.state))
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let sec = Int((run.ended ?? Date()).timeIntervalSince(run.started))
                            Text("\(sec / 60)m \(sec % 60)s").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(T.dim)
                        }
                    }
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(T.faint)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Text(run.brief.objective).font(.system(size: 11.5)).foregroundStyle(T.dim).lineLimit(isOpen ? nil : 2)
            if run.state == .running, !run.action.isEmpty {
                Text(run.action).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(T.accent.opacity(0.9)).lineLimit(isOpen ? nil : 1)
            }
            if isOpen {
                if !run.brief.boundaries.isEmpty || !run.brief.tools.isEmpty {
                    Text(run.brief.text).font(.system(size: 11)).foregroundStyle(T.faint).textSelection(.enabled)
                }
                if !run.output.isEmpty {
                    Text("Report").font(.system(size: 10.5, weight: .medium)).foregroundStyle(T.dim)
                    ScrollView { Text(run.output).font(.system(size: 11.5)).foregroundStyle(T.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 220)
                }
            } else if run.state != .running, !run.output.isEmpty {
                Text(run.output).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(2)
            }
            WorkerFollowUp(running: run.state == .running, queued: run.queued.count) { store.followUp(lead, run: run.id, text: $0) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).glassWell(GlassKit.innerRadius)
        .overlay(RoundedRectangle(cornerRadius: GlassKit.innerRadius, style: .continuous).stroke(run.state == .running ? T.accent.opacity(0.4) : .clear, lineWidth: 1))
        .animation(.easeOut(duration: 0.15), value: isOpen)
    }
}

/// A small box on a worker card: type a message, it goes to that worker and the reply shows in the card's report.
struct WorkerFollowUp: View {
    let running: Bool
    let queued: Int
    let send: (String) -> Void
    @State private var text = ""
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                TextField(running ? "Message (sent when this turn ends)" : "Message this worker", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 11.5)).foregroundStyle(T.text)
                    .onSubmit(submit).accessibilityIdentifier("worker.followup")
                Button(action: submit) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 17)).foregroundStyle(canSend ? T.accent : T.faint).frame(width: 28, height: 28)
                }.buttonStyle(.plain).disabled(!canSend).help("Send to this worker").accessibilityLabel("Send to this worker")
            }
            .padding(.horizontal, 9).frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            if queued > 0 { Text("\(queued) waiting for this turn to end").font(.system(size: 10)).foregroundStyle(T.faint).padding(.leading, 9) }
        }
    }
    private func submit() {
        guard canSend else { return }
        send(text); text = ""
    }
}

/// Decides when a project chat's workers should pull the right panel open. Pure so it can be tested.
struct WorkerPanelState: Equatable {
    var opened = false       // already auto-opened for this run
    var userClosed = false   // the user closed the panel during this run
    var shouldAutoOpen: Bool { !opened && !userClosed }
}

extension Store {
    /// Workers still running, across all lead chats.
    var runningWorkerCount: Int { workerRuns.values.reduce(0) { $0 + $1.filter { $0.state == .running }.count } }

    /// Opens the right panel on the Agents tab once per run, unless the user closed it during that run.
    func autoOpenWorkersPanel() {
        guard runningWorkerCount > 0, workerPanel.shouldAutoOpen else { return }
        workerPanel.opened = true
        rightTab = "agents"
        showRight = true
    }
}

/// Status dot that breathes while something is running.
struct PulsingDot: View {
    let color: Color
    @State private var on = false
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .scaleEffect(on ? 1.0 : 0.6).opacity(on ? 1 : 0.45)
            .shadow(color: color.opacity(on ? 0.8 : 0), radius: 3)
            .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}
