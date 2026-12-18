import SwiftUI

/// The project lead pattern (after Anthropic's orchestrator-worker design): you talk to one lead chat in plain words,
/// the lead writes a precise brief per worker, workers run in their own fresh context and return a short report,
/// and the lead checks the reports before it answers you. Workers cannot delegate further.
struct WorkerKind: Hashable {
    /// The id of the account this worker runs as (see `AccountProfile.id`).
    var id: String
    /// The default Codex account.
    static let codex = WorkerKind(id: "codex")
    var accountID: String { id }
    var rawValue: String { id }
    var account: AccountProfile? { ProviderRegistry.accounts.first { $0.id == id } }
    var label: String {
        guard let account else { return id }
        let kind = ProviderRegistry.kindName(account.kind, cliID: account.cliID)
        return account.name == kind ? kind : account.name + " (" + kind + ")"
    }

    /// Matches what a lead wrote in "worker": an account id or name, or a provider name for its first account.
    static func resolve(_ text: String?, accounts: [AccountProfile] = ProviderRegistry.accounts) -> WorkerKind? {
        let usable = accounts.filter(\.enabled)
        guard let wanted = text?.trimmingCharacters(in: .whitespaces).lowercased(), !wanted.isEmpty else { return nil }
        if let hit = usable.first(where: { $0.id.lowercased() == wanted }) { return WorkerKind(id: hit.id) }
        if let hit = usable.first(where: { $0.name.lowercased() == wanted }) { return WorkerKind(id: hit.id) }
        if let hit = usable.first(where: { $0.kind.slug == wanted || $0.kind.rawValue.lowercased() == wanted }) { return WorkerKind(id: hit.id) }
        return nil
    }
    /// Used when the brief names no worker or an unknown one: the first Claude account, else the first enabled one.
    static func fallback(accounts: [AccountProfile] = ProviderRegistry.accounts) -> WorkerKind {
        let usable = accounts.filter(\.enabled)
        return WorkerKind(id: (usable.first { $0.kind == .claude } ?? usable.first ?? accounts.first)?.id ?? "existing")
    }
}

/// One instruction the lead gives a worker. The four parts follow Anthropic's finding that vague briefs cause
/// misreads and duplicated work: objective, output format, tools and sources, boundaries.
struct Brief: Equatable {
    var worker: WorkerKind
    var name: String
    var objective: String
    var output: String
    var tools: String
    var boundaries: String
    var text: String {
        "Objective: \(objective)\n\nExpected output: \(output.isEmpty ? "A short summary of what you did and found." : output)\n"
            + (tools.isEmpty ? "" : "\nTools and sources: \(tools)\n")
            + (boundaries.isEmpty ? "" : "\nBoundaries (what you must not touch, and what other workers cover): \(boundaries)\n")
    }
}

struct WorkerRun: Identifiable, Equatable {
    enum State: String { case running = "Running", done = "Done", failed = "Failed", stopped = "Stopped" }
    let id = UUID()
    var brief: Brief
    var state = State.running
    var output = ""
    var action = ""
    var started = Date()
    var ended: Date?
    /// The CLI's session id, so a follow-up can resume the same conversation.
    var sessionID: String?
    /// Follow-ups typed while the worker was still running; they go out when it finishes.
    var queued: [String] = []
}

enum Orchestrator {
    static let maxPerTurn = 4
    static let maxRounds = 3

    /// Every ```delegate block in a lead reply, as JSON: worker, name, objective, output, tools, boundaries.
    static func parse(_ reply: String, accounts: [AccountProfile] = ProviderRegistry.accounts) -> [Brief] {
        var out: [Brief] = []
        var rest = Substring(reply)
        while let open = rest.range(of: "```delegate") {
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "```") else { break }
            let body = after[..<close.lowerBound]
            rest = after[close.upperBound...]
            guard let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}"), start < end,
                  let json = try? JSONSerialization.jsonObject(with: Data(body[start...end].utf8)) as? [String: Any],
                  let objective = (json["objective"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !objective.isEmpty else { continue }
            let worker = WorkerKind.resolve(json["worker"] as? String, accounts: accounts) ?? WorkerKind.fallback(accounts: accounts)
            out.append(Brief(worker: worker, name: (json["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Worker \(out.count + 1)",
                             objective: objective, output: json["output"] as? String ?? "", tools: json["tools"] as? String ?? "", boundaries: json["boundaries"] as? String ?? ""))
            if out.count == maxPerTurn { break }
        }
        return out
    }

    /// The reply without its ```delegate blocks (they are the app's, not words for the reader), including one still being written.
    static func strip(_ text: String) -> String {
        guard text.contains("`") else { return text }
        let tag = "```delegate"
        var out = text
        while let start = out.range(of: tag) {
            if let end = out.range(of: "```", range: start.upperBound..<out.endIndex) { out.removeSubrange(start.lowerBound..<end.upperBound) }
            else { out.removeSubrange(start.lowerBound..<out.endIndex) }
        }
        for length in stride(from: tag.count - 1, through: 1, by: -1) where out.hasSuffix(String(tag.prefix(length))) {
            out.removeLast(length); break
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func leadPrompt(project: Project, accounts: [AccountProfile] = ProviderRegistry.accounts) -> String {
        let usable = accounts.filter(\.enabled)
        let first = WorkerKind.fallback(accounts: usable).id
        var s = """
        You are the lead of the project "\(project.name)". The user talks only to you, in plain words. You do not need to do all the work yourself.

        How you work:
        1. Understand the request. If it is small, tightly coupled or needs the whole picture, just do it yourself. Most coding is like this. Do not delegate for the sake of it.
        2. If it splits into parts that can run alone (research, independent files, a review, tests), delegate. One worker for a simple job, two to four for a big one, never more than \(maxPerTurn) at once.
        3. Workers start cold. They see none of this chat, only the brief you write, so put everything they need in it.
        4. Check what comes back before you tell the user it is done. Run or read the real result, and send a fix brief if it is wrong. You get at most \(maxRounds) delegation rounds per user message.
        5. Answer the user briefly: what changed, what you verified, what is still open.

        To delegate, put one fenced block per worker at the end of your reply (nothing after the blocks). The block holds JSON:

        ```delegate
        {"worker": "\(first)", "name": "short label", "objective": "what to achieve and why", "output": "exact shape of the report, e.g. a summary under 200 words plus changed files", "tools": "which files, folders or commands to use", "boundaries": "what not to touch and what the other workers cover"}
        ```

        \(workerList(usable))
        Give each worker a different, non-overlapping job. Use a different worker for review than for the build. Workers cannot start workers. Each returns a short report; large results go in a file and the report names it.
        The project folder is \(project.folder ?? "the working folder"). Do not push to GitHub, send anything off this computer, delete files you did not make, or open windows without the user's OK.
        """
        let notes = project.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { s += "\n\nProject notes from the user:\n" + notes }
        return s
    }

    /// The sentence that tells the lead which workers exist: the user's own accounts.
    static func workerList(_ accounts: [AccountProfile]) -> String {
        guard !accounts.isEmpty else { return "Workers: none are set up, so do the work yourself." }
        let lines = accounts.map { "\"\($0.id)\" (\($0.name), \(ProviderRegistry.kindName($0.kind, cliID: $0.cliID)))" }
        return "Workers, named by id in \"worker\": " + lines.joined(separator: ", ") + ". Use a second account or provider for a second opinion or a parallel build."
    }

    static func workerPrompt(_ brief: Brief, project: Project) -> String {
        "You are a worker on the project \"\(project.name)\", sent by the project lead. Do only what this brief asks, in the project folder. Do not delegate. End with a short report: what you did, files changed, anything you could not do.\n\n"
            + brief.text
            + (project.instructions.isEmpty ? "" : "\nProject notes:\n" + project.instructions)
    }

    /// What a follow-up sends. A resumed session already knows the work, so it gets the question alone;
    /// otherwise the worker is briefed again with its earlier report as context.
    static func followUpPrompt(_ run: WorkerRun, question: String, resumed: Bool, project: Project) -> String {
        if resumed { return question }
        return workerPrompt(run.brief, project: project)
            + "\nYour earlier report:\n" + String(run.output.suffix(6000))
            + "\n\nThe lead now has a follow-up for you. Answer it, and do any work it asks, in the project folder:\n" + question
    }

    /// Replaces the model call in tests: (prompt, resume) -> (exit code, text, session id).
    nonisolated(unsafe) static var testCall: ((String, String?) async -> (Int32, String, String?))?

    static func report(_ runs: [WorkerRun], round: Int) -> String {
        "Worker reports (round \(round) of \(maxRounds)). Check each against its objective and verify the real result before you answer the user. Send a fix brief if something is wrong.\n\n"
            + runs.map { "### \($0.brief.name) (\($0.brief.worker.label)) · \($0.state.rawValue)\n" + ($0.output.isEmpty ? "No report." : String($0.output.suffix(6000))) }.joined(separator: "\n\n")
    }
}

extension Store {
    /// What the model is told about the project a chat leads. Only the lead chat gets it.
    func projectNote(for session: Session) -> String {
        guard session.incognito != true, let p = leadProject(of: session) else { return "" }
        return Orchestrator.leadPrompt(project: p)
    }

    /// Called when a lead reply ends: runs the workers it asked for, then hands their reports back to the lead.
    func delegateIfAsked(_ id: UUID) {
        // The server runs a lead's workers for a chat it serves.
        guard sessions.first(where: { $0.id == id }).map({ RunTarget.of($0) == .local }) == true else { return }
        guard let i = sessions.firstIndex(where: { $0.id == id }), let project = leadProject(of: sessions[i]),
              let reply = sessions[i].messages.last, reply.role == .agent, !reply.text.isEmpty else { return }
        let briefs = Orchestrator.parse(reply.text)
        guard !briefs.isEmpty, workerTasks[id] == nil else { return }
        let round = delegationRound[id, default: 0] + 1
        guard round <= Orchestrator.maxRounds else {
            mutate(id) { $0.messages[$0.messages.count - 1].text += "\n\nDelegation limit reached for this message (\(Orchestrator.maxRounds) rounds). Ask again to continue." }
            return
        }
        delegationRound[id] = round
        let folder = project.folder ?? sessions[i].folder
        workerRuns[id] = briefs.map { WorkerRun(brief: $0) }
        if round == 1 { workerPanel = WorkerPanelState() }
        autoOpenWorkersPanel()
        workerTasks[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                for run in self.workerRuns[id] ?? [] { group.addTask { @MainActor in await self.runWorker(run.id, lead: id, project: project, folder: folder) } }
            }
            let finished = self.workerRuns[id] ?? []
            self.workerTasks[id] = nil
            guard !Task.isCancelled, !finished.contains(where: { $0.state == .stopped }) else { return }
            self.autoReport = true
            self.send(Orchestrator.report(finished, round: round), attachments: [], to: id)
        }
    }

    private func updateRun(_ lead: UUID, _ run: UUID, _ change: (inout WorkerRun) -> Void) {
        guard var list = workerRuns[lead], let k = list.firstIndex(where: { $0.id == run }) else { return }
        change(&list[k]); workerRuns[lead] = list
    }

    private func workerModel(_ brief: Brief, lead: UUID) -> ModelOption? {
        let kind = brief.worker.account?.kind ?? .claude
        let leadModel = sessions.first(where: { $0.id == lead })?.model
        switch kind {
        case .codex: return models.first(where: { $0.provider == .codex })
        case .antigravity, .custom:
            let cli = brief.worker.account?.cliID
            return providerModels.first { $0.provider == kind && (kind == .antigravity || CLIProviderSpec.specID(of: $0) == cli) }
                ?? providerSpecs.first { $0.id == (cli ?? CLIProviderSpec.antigravity.id) }.map { $0.modelOption("default") }
        default:
            if let m = leadModel, m.provider == .claude { return m }
            return .fallback
        }
    }

    /// Test entry for runWorker.
    func testRunWorker(_ id: UUID, lead: UUID, project: Project) async { await runWorker(id, lead: lead, project: project, folder: "/tmp") }

    private func runWorker(_ runID: UUID, lead: UUID, project: Project, folder: String) async {
        guard let run = workerRuns[lead]?.first(where: { $0.id == runID }) else { return }
        await converse(runID, lead: lead, project: project, folder: folder, prompt: Orchestrator.workerPrompt(run.brief, project: project), resume: nil, prefix: "")
    }

    /// Runs one prompt on a worker, then any follow-ups queued meanwhile, each resuming the session when the CLI gave an id.
    private func converse(_ runID: UUID, lead: UUID, project: Project, folder: String, prompt first: String, resume first_resume: String?, prefix first_prefix: String) async {
        guard let run = workerRuns[lead]?.first(where: { $0.id == runID }) else { return }
        var prompt = first, resume = first_resume, prefix = first_prefix
        while true {
            let brief = run.brief
            var output = "", sid: String? = nil
            var code: Int32 = 1
            if let test = Orchestrator.testCall {
                let r = await test(prompt, resume); code = r.0; output = r.1; sid = r.2
                updateRun(lead, runID) { $0.output = prefix + output }
            } else if let model = workerModel(brief, lead: lead) {
                let account = accounts.first { $0.id == brief.worker.id }
                let runner = Runner(); workerRunners[runID] = runner
                code = await withCheckedContinuation { continuation in
                    runner.run(model: model, account: account, prompt: prompt, history: [Message(role: .user, text: prompt)],
                               cwd: folder, permission: effectivePermission(lead, provider: model.provider), effort: effort, resume: resume, ollamaURL: ollamaURL, systemPrompt: "", incognito: false,
                               onChunk: { [weak self] c in output += c; self?.updateRun(lead, runID) { $0.output = prefix + output } },
                               onSession: { sid = $0 },
                               approve: { [weak self] path, content in await self?.approveWrite(lead, path: path, content: content) ?? false },
                               onActivity: { [weak self] a in self?.updateRun(lead, runID) { $0.action = a.title + " " + a.detail.prefix(80) } },
                               outputs: facts(model).outputs,
                               onDone: { continuation.resume(returning: $0) })
                }
                workerRunners[runID] = nil
            } else {
                output = "No Codex model is available. Check Settings."
            }
            var next: String?
            updateRun(lead, runID) {
                $0.output = prefix + output.trimmingCharacters(in: .whitespacesAndNewlines); $0.ended = Date()
                if let sid { $0.sessionID = sid }
                $0.state = $0.state == .stopped || code == 130 ? .stopped : code == 0 ? .done : .failed
                if $0.state != .stopped, !$0.queued.isEmpty { next = $0.queued.removeFirst() }
            }
            guard let question = next, let now = workerRuns[lead]?.first(where: { $0.id == runID }) else { return }
            resume = now.sessionID
            prompt = Orchestrator.followUpPrompt(now, question: question, resumed: resume != nil, project: project)
            prefix = now.output + "\n\n**You:** " + question + "\n\n"
            updateRun(lead, runID) { $0.state = .running; $0.ended = nil; $0.started = Date(); $0.output = prefix }
        }
    }

    /// Sends a message to one worker. A running worker gets it when its current turn ends; a finished one is started again right away.
    @discardableResult func followUp(_ lead: UUID, run runID: UUID, text: String) -> Task<Void, Never>? {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let run = workerRuns[lead]?.first(where: { $0.id == runID }) else { return nil }
        if run.state == .running { updateRun(lead, runID) { $0.queued.append(question) }; return nil }
        guard let session = sessions.first(where: { $0.id == lead }), let project = leadProject(of: session) else { return nil }
        let folder = project.folder ?? session.folder
        let resume = run.sessionID
        let prompt = Orchestrator.followUpPrompt(run, question: question, resumed: resume != nil, project: project)
        let prefix = run.output + "\n\n**You:** " + question + "\n\n"
        updateRun(lead, runID) { $0.state = .running; $0.ended = nil; $0.started = Date(); $0.output = prefix }
        return Task { @MainActor [weak self] in
            await self?.converse(runID, lead: lead, project: project, folder: folder, prompt: prompt, resume: resume, prefix: prefix)
        }
    }

    func stopWorkers(_ lead: UUID) {
        guard let list = workerRuns[lead] else { return }
        for run in list where run.state == .running {
            updateRun(lead, run.id) { $0.state = .stopped }
            workerRunners[run.id]?.cancel()
        }
        workerTasks[lead]?.cancel()
    }
    func clearWorkers(_ lead: UUID) { if workerTasks[lead] == nil { workerRuns[lead] = nil } }
}

/// Rows of the workers a lead has running, above the chat box. Tap a row for its brief and report.
struct WorkerStrip: View {
    @EnvironmentObject var store: Store
    let lead: UUID
    @State private var open: UUID?
    @State private var showAll = false
    @State private var collapsed = false
    var body: some View {
        let runs = store.workerRuns[lead] ?? []
        if !runs.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Button { collapsed.toggle() } label: {
                        Label("Workers (\(runs.count))", systemImage: collapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 11, weight: .medium)).frame(minHeight: 28)
                    }.buttonStyle(.plain).help(collapsed ? "Expand workers" : "Collapse workers").accessibilityLabel(collapsed ? "Expand workers" : "Collapse workers")
                    Spacer()
                    if runs.contains(where: { $0.state == .running }) { Button { store.stopWorkers(lead) } label: { Text("Stop all").frame(minHeight: 28) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.dim) }
                    else { Button { store.clearWorkers(lead) } label: { Text("Clear").frame(minHeight: 28) }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(T.dim) }
                }
                if !collapsed && runs.count > 2 {
                    Button(showAll ? "Collapse older workers" : "Show \(runs.count - 2) older workers") { showAll.toggle() }
                        .buttonStyle(.plain).font(.caption)
                }
                ForEach(collapsed ? [] : showAll ? runs : Array(runs.suffix(2))) { run in
                    VStack(alignment: .leading, spacing: 3) {
                        Button { open = open == run.id ? nil : run.id } label: {
                            HStack(spacing: 7) {
                                Image(systemName: open == run.id ? "chevron.down" : "chevron.right").font(.caption)
                                if run.state == .running { PulsingDot(color: T.accent).frame(width: 10) }
                                else { Circle().fill(run.state == .done ? T.add : run.state == .failed ? T.del : T.faint).frame(width: 6, height: 6).frame(width: 10) }
                                Text(run.brief.name).font(.system(size: 12, weight: .medium)).foregroundStyle(T.text).lineLimit(1)
                                Text(run.brief.worker.label).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1)
                                Spacer(minLength: 4)
                                TimelineView(.periodic(from: .now, by: 1)) { _ in
                                    let s = Int((run.ended ?? Date()).timeIntervalSince(run.started))
                                    Text("\(run.state.rawValue) · \(s / 60)m \(s % 60)s").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(T.dim)
                                }
                            }.frame(minHeight: 28).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityValue(open == run.id ? "Expanded" : "Collapsed")
                        if run.state == .running, !run.action.isEmpty { Text(run.action).font(.system(size: 10, design: .monospaced)).foregroundStyle(T.dim).lineLimit(open == run.id ? nil : 1).padding(.leading, 17) }
                        if open == run.id {
                            Text("Brief\n" + run.brief.text).font(.system(size: 11)).foregroundStyle(T.dim).textSelection(.enabled).padding(.leading, 17)
                            if !run.output.isEmpty {
                                ScrollView { Text(run.output).font(.system(size: 11)).foregroundStyle(T.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 150).padding(.leading, 17)
                            }
                        }
                    }
                }
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(T.raised.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(T.line))
            .padding(.bottom, 8)
        }
    }
}
