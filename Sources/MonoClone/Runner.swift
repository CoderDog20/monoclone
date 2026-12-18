import Foundation

struct CLICommand {
    var executable: String
    var arguments: [String]
    var environment: [String: String]
    /// Set for Antigravity and custom CLI providers: how their output is read and whether the prompt goes in on stdin.
    var spec: CLIProviderSpec?
    /// Text to send on stdin ahead of the prompt for generic providers (their system prompt), empty otherwise.
    var promptPrefix = ""
    static func make(model: ModelOption, account givenAccount: AccountProfile?, permission: Permission, effort: Effort, resume: String?, systemPrompt: String = "", incognito: Bool = false, prompt: String = "", cwd: String = "") -> CLICommand {
        // An account only applies to the provider it signs in to.
        let account = givenAccount.flatMap { $0.kind == model.provider ? $0 : nil }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = NSHomeDirectory() + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env.removeValue(forKey: "CLAUDECODE")
        if model.provider == .claude, let directory = account?.configDirectory { env["CLAUDE_CONFIG_DIR"] = directory }
        else { env.removeValue(forKey: "CLAUDE_CONFIG_DIR") }
        if model.provider == .codex, let directory = account?.configDirectory { env["CODEX_HOME"] = directory }
        let level = [Effort.ultracode, .ultrathink].contains(effort) ? "high" : effort.rawValue.lowercased().replacingOccurrences(of: "extra high", with: "xhigh")
        if model.provider == .claude {
            // Subscription profiles must not silently inherit API billing or a custom gateway.
            for name in ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN"] { env.removeValue(forKey: name) }
            // Messages go in as JSON on an open pipe, so one you queue can join the run between tool calls.
            var args = ["-p", "--input-format", "stream-json", "--replay-user-messages", "--model", model.id, "--output-format", "stream-json", "--verbose", "--include-partial-messages", "--effort", level, "--permission-prompts", "none"]
            if let resume { args += ["--resume", resume] }
            if !systemPrompt.isEmpty { args += ["--system-prompt-snapshot", "off", "--append-system-prompt", systemPrompt] }
            if incognito { args += ["--no-session-persistence"] }
            switch permission {
            case .readOnly: args += ["--permission-mode", "plan"]
            case .autoEdits: args += ["--permission-mode", "acceptEdits"]
            case .auto: args += ["--permission-mode", "auto"] + Permission.deployAllowRules
            case .full: args += ["--dangerously-skip-permissions"]
            case .supervised: args += ["--permission-mode", "dontAsk"]
            }
            return CLICommand(executable: "claude", arguments: args, environment: env)
        }
        if model.provider == .antigravity || model.provider == .custom {
            guard let spec = ProviderRegistry.spec(for: model.provider, account: account) ?? CLIProviderSpec.specID(of: model).flatMap({ ProviderRegistry.spec(id: $0) }) else {
                return CLICommand(executable: "", arguments: [], environment: env)
            }
            for (key, value) in spec.env { env[key] = NSString(string: value).expandingTildeInPath }
            if !spec.configEnvVar.isEmpty, let directory = account?.configDirectory { env[spec.configEnvVar] = directory }
            let system = spec.args.contains("{system}") ? systemPrompt : ""
            let args = spec.arguments(model: CLIProviderSpec.rawModel(model), prompt: prompt, effort: level, resume: resume, cwd: cwd, system: system, permission: permission)
            var command = CLICommand(executable: spec.command, arguments: args, environment: env, spec: spec)
            if !spec.args.contains("{system}"), !systemPrompt.isEmpty { command.promptPrefix = systemPrompt + "\n\n" }
            return command
        }
        env.removeValue(forKey: "OPENAI_API_KEY")
        env.removeValue(forKey: "CODEX_API_KEY")
        let sandbox = permission == .full ? "danger-full-access" : (permission == .readOnly || permission == .supervised ? "read-only" : "workspace-write")
        // Resume does not accept --sandbox after its subcommand. Supply it at the root.
        var args = resume == nil ? ["exec"] : ["--sandbox", sandbox, "exec"]
        if let resume { args += ["resume", resume] }
        args += ["--json", "--skip-git-repo-check"]
        if incognito { args += ["--ephemeral"] }
        if resume == nil { args += ["--color", "never"] }
        if model.id != "default" { args += ["--model", model.id] }
        if !systemPrompt.isEmpty {
            let data = try! JSONEncoder().encode(systemPrompt)
            args += ["-c", "developer_instructions=" + String(decoding: data, as: UTF8.self)]
        }
        args += ["-c", "model_reasoning_effort=\"\(level)\""]
        if resume == nil { args += ["--sandbox", sandbox] }
        // Auto may deploy, and the deploy script needs the network (ssh/scp to your server).
        if permission == .auto { args += ["-c", "sandbox_workspace_write.network_access=true"] }
        args += ["-"]
        return CLICommand(executable: "codex", arguments: args, environment: env)
    }
}

struct EventUpdate {
    var text: String?
    var sessionID: String?
    var activity: AgentActivity?
    /// A single Claude message may announce several parallel tool uses.
    var activities: [AgentActivity]
    /// Rate-limit readings ("5h", "week") reported by the CLI, if this event carried any.
    var usage: [String: UsageWindow]
    var thinking: String?
    var limit: AutoRoute.Limit?
    var failed = false
    /// Set when it changes: commands still running after Claude has finished answering (0 while it is answering).
    var background: Int?
    /// A message sent into the run that Claude has now taken in.
    var delivered: String?
    /// Claude has answered and has nothing left running.
    var finished = false

    init(thinking: String? = nil, text: String? = nil, sessionID: String? = nil, activity: AgentActivity? = nil, activities: [AgentActivity] = [], usage: [String: UsageWindow] = [:]) {
        self.usage = usage
        self.thinking = thinking
        self.text = text
        self.sessionID = sessionID
        self.activity = activity ?? activities.first
        self.activities = activities.isEmpty ? activity.map { [$0] } ?? [] : activities
    }
}

struct EventDecoder {
    var provider: Provider
    /// For generic CLI providers: how their output is read.
    var mode: CLIOutputMode = .plain
    var sawDelta = false
    private var wrote = false
    private var running = 0
    private var answered = false
    private var claudeTools: [String: AgentActivity] = [:]
    /// Subagent task id to the Agent tool call that started it, and the calls that run in the background.
    private var subagentTools: [String: String] = [:]
    private var codexSubagents: [String: AgentActivity] = [:]
    private var backgroundAgents: Set<String> = []

    init(provider: Provider, mode: CLIOutputMode = .plain) { self.provider = provider; self.mode = mode }

    mutating func decode(_ line: String) -> EventUpdate {
        if provider == .antigravity || provider == .custom {
            if mode == .plain { return EventUpdate(text: line + "\n") }
            return decodeStreamJSON(line)
        }
        guard let data = line.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return EventUpdate() }
        let type = json["type"] as? String ?? ""
        if provider == .codex { return decodeCodex(json, type: type) }
        return decodeClaude(json, type: type)
    }

    /// Best-effort reader for a CLI's stream-json events: an init event with a conversation id, step_update events
    /// (agent_response text, tool calls) and a final result. Field names beyond those are tried loosely.
    private mutating func decodeStreamJSON(_ line: String) -> EventUpdate {
        guard let data = line.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return line.trimmingCharacters(in: .whitespaces).isEmpty ? EventUpdate() : EventUpdate(text: line + "\n")
        }
        let type = (json["type"] ?? json["event"]) as? String ?? ""
        func firstString(_ object: [String: Any], _ keys: [String]) -> String? {
            for key in keys { if let text = object[key] as? String, !text.isEmpty { return text } }
            return nil
        }
        switch type {
        case "init":
            return EventUpdate(sessionID: firstString(json, ["conversation_id", "session_id", "id"]))
        case "step_update":
            let step = json["step"] as? [String: Any] ?? json
            let kind = firstString(step, ["type", "step_type", "kind"]) ?? ""
            if kind == "agent_response", let text = firstString(step, ["response", "text", "content", "message"]) {
                sawDelta = true
                return EventUpdate(text: text + "\n\n")
            }
            if kind == "tool" {
                let info = step["tool_info"] as? [String: Any] ?? [:]
                let name = firstString(info, ["name", "tool", "tool_name"]) ?? "Tool"
                let detail = firstString(info, ["command", "path", "file_path", "description", "query", "url"]) ?? ""
                let id = firstString(step, ["id", "step_id"]) ?? firstString(info, ["id"]) ?? UUID().uuidString
                let done = ["completed", "done", "success", "SUCCESS"].contains(firstString(step, ["status"]) ?? "")
                return EventUpdate(activity: AgentActivity(id: id, title: name, detail: safeDetail(detail), status: done ? "completed" : "running"))
            }
            return EventUpdate()
        case "result":
            var update = EventUpdate(sessionID: firstString(json, ["conversation_id"]))
            let status = (json["status"] as? String)?.uppercased() ?? "SUCCESS"
            if status == "ERROR" || status == "INVALID" {
                let message = firstString(json, ["error", "response"]) ?? "The command failed."
                update.text = "\nError: " + message; update.failed = true
                update.limit = AutoRoute.Limit(diagnostic: message)
            } else if !sawDelta, let response = firstString(json, ["response"]) {
                update.text = response
            }
            update.finished = true
            return update
        default:
            return EventUpdate()
        }
    }

    private mutating func decodeCodex(_ json: [String: Any], type: String) -> EventUpdate {
        if type == "thread.started" { return EventUpdate(sessionID: json["thread_id"] as? String) }
        if ["item.started", "item.updated", "item.completed"].contains(type), let item = json["item"] as? [String: Any] {
            let kind = item["type"] as? String ?? ""
            if type == "item.completed", kind == "agent_message" {
                return EventUpdate(text: (item["text"] as? String ?? "") + "\n\n")
            }
            if kind == "collab_tool_call" || kind == "collab_agent_tool_call" {
                let tool = item["tool"] as? String ?? ""
                let states = item["agents_states"] as? [String: [String: Any]] ?? [:]
                let receivers = item["receiver_thread_ids"] as? [String] ?? Array(states.keys).sorted()
                let activities = receivers.map { id in
                    let state = states[id] ?? [:]
                    let status = (state["status"] as? String).map(Self.subagentStatus)
                        ?? (tool == "close_agent" && type == "item.completed" ? "interrupted" : "running")
                    var activity = codexSubagents[id] ?? AgentActivity(id: id, title: "Codex subagent",
                        detail: item["prompt"] as? String ?? "", status: "running")
                    if let report = state["message"] as? String, !report.isEmpty {
                        activity.detail = CLISubagents.parts(activity).title + "\n\nReport: " + report
                    }
                    if states[id] != nil || status == "interrupted" { activity.status = status }
                    activity.detail = safeDetail(activity.detail)
                    codexSubagents[id] = activity
                    return activity
                }
                return EventUpdate(activities: activities)
            }
            guard let id = item["id"] as? String else { return EventUpdate() }
            let ended = type == "item.completed"
            let explicitStatus = item["status"] as? String ?? ""
            let hasError = item["error"] != nil && !(item["error"] is NSNull)
            let exitFailed = (item["exit_code"] as? Int).map { $0 != 0 } ?? false
            let failed = explicitStatus == "failed" || hasError || exitFailed
            let status = failed ? "failed" : ended || explicitStatus == "completed" ? "completed" : "running"
            switch kind {
            case "command_execution":
                let command = item["command"] as? String ?? ""
                let title = failed ? "Command failed" : ended ? "Ran command" : "Run command"
                return EventUpdate(activity: AgentActivity(id: id, title: title, detail: safeDetail(command), status: status))
            case "file_change":
                let changes = item["changes"] as? [[String: Any]] ?? []
                let detail = changes.compactMap { change -> String? in
                    guard let path = change["path"] as? String else { return nil }
                    let operation = change["kind"] as? String ?? "change"
                    return operation + " " + path
                }.joined(separator: "\n")
                let title = failed ? "File change failed" : ended ? "Changed files" : "Change files"
                return EventUpdate(activity: AgentActivity(id: id, title: title, detail: safeDetail(detail), status: status))
            case "mcp_tool_call":
                let server = item["server"] as? String ?? ""
                let tool = item["tool"] as? String ?? "MCP tool"
                let title = (ended ? "Called " : "Call ") + tool
                return EventUpdate(activity: AgentActivity(id: id, title: title, detail: safeDetail(server), status: status))
            default: break
            }
        }
        if type == "error" || type == "turn.failed" {
            let error = json["error"] as? [String: Any]
            let message = (json["message"] ?? error?["message"]) as? String
            var update = EventUpdate(text: message.map { "\nError: " + $0 })
            update.limit = message.flatMap { AutoRoute.Limit(diagnostic: $0) }
            update.failed = type == "turn.failed"
            if update.text == nil, type == "error" { update.text = "\nError: Agent failed" }
            return update
        }
        return EventUpdate()
    }

    /// Claude working again after it answered (a queued message, or a finished background task woke it):
    /// it is answering, so nothing counts as "commands still running after the answer" and Stop shows.
    private mutating func decodeClaude(_ json: [String: Any], type: String) -> EventUpdate {
        let subtype = json["subtype"] as? String
        let resumed = answered && (type == "stream_event" || type == "assistant" || (type == "system" && ["status", "thinking_tokens"].contains(subtype ?? "")))
        if resumed { answered = false }
        var update = decodeClaudeEvent(json, type: type)
        if resumed, update.background == nil { update.background = 0 }
        return update
    }

    /// Claude Code subagents (the Agent/Task tool). Background ones answer their tool call at once, so they
    /// stay running until the CLI's task notification says how they ended.
    private mutating func subagentUpdate(_ json: [String: Any], subtype: String) -> AgentActivity? {
        let taskID = json["task_id"] as? String ?? ""
        if let toolID = json["tool_use_id"] as? String, !taskID.isEmpty { subagentTools[taskID] = toolID }
        guard let toolID = (json["tool_use_id"] as? String) ?? subagentTools[taskID] else { return nil }
        var activity = claudeTools[toolID] ?? AgentActivity(id: toolID, title: "Agent", detail: safeDetail(json["description"] as? String ?? ""), status: "running")
        switch subtype {
        case "task_started":
            if json["is_backgrounded"] as? Bool == true { backgroundAgents.insert(toolID) }
            if activity.detail.isEmpty { activity.detail = safeDetail(json["description"] as? String ?? "") }
            activity.status = "running"
        case "task_updated":
            guard let status = (json["patch"] as? [String: Any])?["status"] as? String else { return nil }
            activity.status = Self.subagentStatus(status)
        default: // task_notification
            activity.status = Self.subagentStatus(json["status"] as? String ?? "completed")
            if let summary = json["summary"] as? String, !summary.isEmpty, !activity.detail.contains("\n\nReport: ") {
                activity.detail = safeDetail(activity.detail + "\n\nReport: " + summary)
            }
        }
        claudeTools[toolID] = activity
        return activity
    }

    static func subagentStatus(_ status: String) -> String {
        switch status.lowercased() {
        case "completed", "done", "success": "completed"
        case "failed", "errored", "error", "killed", "stopped", "cancelled", "canceled": "failed"
        case "shutdown", "interrupted": "interrupted"
        default: "running"
        }
    }

    private mutating func decodeClaudeEvent(_ json: [String: Any], type: String) -> EventUpdate {
        if type == "rate_limit_event" {
            var update = EventUpdate(usage: UsageReader.claudeWindows(json))
            if let info = json["rate_limit_info"] as? [String: Any],
               info["status"] as? String == "rejected", info["isUsingOverage"] as? Bool != true {
                let reset = (info["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                update.limit = AutoRoute.Limit(message: "Claude hit its subscription limit.", resetsAt: reset)
            }
            return update
        }
        if type == "system" {
            var update = EventUpdate(sessionID: json["session_id"] as? String)
            let subtype = json["subtype"] as? String
            if subtype == "compact_boundary" {
                update.activities = [AgentActivity(id: UUID().uuidString, title: "Context compacted", detail: "The CLI rebuilt the context with the system prompt.", status: "completed")]
                update.activity = update.activities.first
            }
            if subtype == "background_tasks_changed" { running = (json["tasks"] as? [Any])?.count ?? 0; update.background = answered ? running : 0 }
            // A finished command wakes Claude up again, which starts a new turn.
            if subtype == "init" { answered = false; update.background = 0 }
            if let subtype, ["task_started", "task_updated", "task_notification"].contains(subtype), json["task_type"] as? String ?? "local_agent" == "local_agent" || subtype != "task_started",
               let activity = subagentUpdate(json, subtype: subtype) {
                update.activity = activity
                update.activities = [activity]
            }
            return update
        }
        // Text before and after a tool call arrives as separate pieces; without a break they run together.
        if type == "stream_event", let event = json["event"] as? [String: Any], event["type"] as? String == "content_block_start",
           (event["content_block"] as? [String: Any])?["type"] as? String == "text" {
            defer { wrote = true }
            return EventUpdate(text: wrote ? "\n\n" : nil)
        }
        if type == "result" {
            answered = true
            var update = EventUpdate(text: json["is_error"] as? Bool == true ? "\n" + (json["result"] as? String ?? "Claude failed. Check sign-in and permissions.") : nil)
            update.failed = update.text != nil
            if let error = update.text { update.limit = AutoRoute.Limit(diagnostic: error) }
            update.background = running
            update.finished = running == 0
            return update
        }
        if type == "stream_event", let event = json["event"] as? [String: Any] {
            if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta" {
                sawDelta = true
                return EventUpdate(text: delta["text"] as? String)
            }
            if let delta = event["delta"] as? [String: Any], delta["type"] as? String == "thinking_delta" { return EventUpdate(thinking: delta["thinking"] as? String) }
            if event["type"] as? String == "content_block_start", let block = event["content_block"] as? [String: Any], let activity = claudeTool(block) {
                return EventUpdate(activity: activity)
            }
        }
        if type == "assistant", let message = json["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] {
            let activities = content.compactMap { claudeTool($0) }
            let text = sawDelta ? nil : content.compactMap { $0["text"] as? String }.joined()
            var update = EventUpdate(text: text?.isEmpty == false ? text : nil, activities: activities)
            if json["error"] != nil || message["error"] != nil {
                let diagnostic = content.compactMap { $0["text"] as? String }.joined()
                update.limit = AutoRoute.Limit(diagnostic: diagnostic)
            }
            return update
        }
        if type == "user", json["isReplay"] as? Bool == true, let message = json["message"] as? [String: Any] {
            var update = EventUpdate()
            update.delivered = message["content"] as? String ?? (message["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
            return update
        }
        if type == "user", let message = json["message"] as? [String: Any], let content = message["content"] as? [[String: Any]] {
            var completed: [AgentActivity] = []
            for result in content where result["type"] as? String == "tool_result" {
                guard let id = result["tool_use_id"] as? String, var activity = claudeTools[id] else { continue }
                // A background subagent's tool call only says it launched; its task notification ends it.
                if backgroundAgents.contains(id), result["is_error"] as? Bool != true { continue }
                activity.status = result["is_error"] as? Bool == true ? "failed" : "completed"
                claudeTools[id] = activity
                completed.append(activity)
            }
            return EventUpdate(activities: completed)
        }
        return EventUpdate()
    }

    private mutating func claudeTool(_ block: [String: Any]) -> AgentActivity? {
        guard block["type"] as? String == "tool_use", let id = block["id"] as? String, let name = block["name"] as? String else { return nil }
        let input = block["input"] as? [String: Any] ?? [:]
        // Show paths/commands, never entire tool arguments or file contents.
        let detailKeys = ["file_path", "path", "command", "pattern", "description", "url"]
        let details = detailKeys.compactMap { input[$0] as? String }.filter { !$0.isEmpty }.joined(separator: "\n")
        var activity = AgentActivity(id: id, title: name, detail: safeDetail(details), status: "running")
        if let existing = claudeTools[id], activity.detail.isEmpty { activity.detail = existing.detail }
        claudeTools[id] = activity
        return activity
    }

    private func safeDetail(_ text: String) -> String {
        let bounded = String(text.prefix(4000))
        // Commands can contain environment assignments. Do not persist obvious inline secrets.
        let pattern = #"(?i)([A-Z0-9_]*(?:API_KEY|ACCESS_TOKEN|AUTH_TOKEN|PASSWORD|SECRET)[A-Z0-9_]*\s*=\s*)(?:"[^"]*"|'[^']*'|[^\s;]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return bounded }
        return regex.stringByReplacingMatches(in: bounded, range: NSRange(bounded.startIndex..., in: bounded), withTemplate: "$1[redacted]")
    }
}

final class Runner {
    private var proc: Process?
    private var cancelled = false
    private var task: Task<Void, Never>?
    // Messages added while a reply is running. `pipe` is Claude's open input; `inbox` is for local and cloud models.
    private let lock = NSLock()
    private var pipe: FileHandle?
    private var startingClaude = false
    private var earlyInput: [String] = []
    private var undelivered: [String] = []
    private var inbox: [String] = []
    private var takesInbox = false

    /// One line of Claude's stream-json input.
    static func inputLine(_ text: String) -> Data {
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": [["type": "text", "text": text]]]]
        return ((try? JSONSerialization.data(withJSONObject: message)) ?? Data()) + Data("\n".utf8)
    }

    /// Hands a message to the running reply, to be read after the current tool call. False if it cannot take one
    /// (Codex, or already finishing), and then it is sent as the next turn instead.
    func steer(_ text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if takesInbox { inbox.append(text); return true }
        if startingClaude { earlyInput.append(text); return true }
        guard let pipe, (try? pipe.write(contentsOf: Self.inputLine(text))) != nil else { return false }
        undelivered.append(text)
        return true
    }
    private func takeInbox() -> [String] {
        lock.lock(); defer { lock.unlock() }
        defer { inbox = [] }
        return inbox
    }
    private func took(_ text: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let at = undelivered.firstIndex(of: text) else { return false }
        undelivered.remove(at: at); return true
    }
    /// Closing the input is what lets Claude exit.
    private func closeInput(onlyIfIdle: Bool) {
        lock.lock(); defer { lock.unlock() }
        if onlyIfIdle && !undelivered.isEmpty { return }
        startingClaude = false; earlyInput.removeAll()
        try? pipe?.close(); pipe = nil
    }
    private let executable: (String) -> String?
    init(executable: @escaping (String) -> String? = Runner.find) { self.executable = executable }

    static func find(_ name: String) -> String? {
        if name.contains("/") {
            let path = NSString(string: name).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }
        for d in [NSHomeDirectory() + "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] {
            let p = "\(d)/\(name)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }
    func run(model: ModelOption, account: AccountProfile?, prompt: String, history: [Message], cwd: String, permission: Permission, effort: Effort, resume: String?, ollamaURL: String, systemPrompt: String = "", incognito: Bool = false,
             onChunk: @escaping (String) -> Void, onSession: @escaping (String) -> Void,
             approve: @escaping (String, String) async -> Bool, onActivity: @escaping (AgentActivity) -> Void = { _ in }, onStats: @escaping (String) -> Void = { _ in }, onUsage: @escaping ([String: UsageWindow]) -> Void = { _ in }, onThinking: @escaping (String) -> Void = { _ in }, onBackground: @escaping (Int) -> Void = { _ in }, onDelivered: @escaping (String) -> Void = { _ in }, outputs: [String]? = nil, supportsTools: Bool? = nil, onCapability: @escaping (String) -> Void = { _ in }, onLimit: @escaping (AutoRoute.Limit) -> Void = { _ in }, onDone: @escaping (Int32) -> Void) {
        if model.provider == .ollama || model.provider == .openrouter {
            takesInbox = true
            task = Task { @MainActor in
                do {
                    try await ModelAgent.run(model: model, history: history, cwd: cwd, permission: permission, ollamaURL: ollamaURL, onChunk: onChunk, approve: approve, onActivity: onActivity, onStats: onStats, effort: effort, systemPrompt: systemPrompt, incognito: incognito, onThinking: onThinking, outputs: outputs, supportsTools: supportsTools, onCapability: onCapability, inbox: { [weak self] in
                        let waiting = self?.takeInbox() ?? []
                        waiting.forEach(onDelivered)
                        return waiting
                    })
                    onDone(0)
                } catch is CancellationError { onChunk("\nStopped."); onDone(130) }
                catch { onChunk("\n" + error.localizedDescription); onDone(1) }
            }
            return
        }
        let command = CLICommand.make(model: model, account: account, permission: permission, effort: effort, resume: resume, systemPrompt: systemPrompt, incognito: incognito, prompt: prompt, cwd: cwd)
        let generic = command.spec != nil
        guard !command.executable.isEmpty, let path = executable(command.executable) else {
            if command.executable.isEmpty { onChunk("This provider has no command set. Check Settings > Accounts."); onDone(127); return }
            onChunk("Install the \(command.executable) CLI, then sign in under Settings › Accounts."); onDone(127); return
        }
        let p = Process(), output = Pipe(), input = Pipe(), errors = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.arguments = command.arguments; p.environment = command.environment
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        p.standardOutput = output; p.standardInput = input; p.standardError = errors
        let started = Date()
        // Writing to a program that has just exited must fail quietly, not end this app.
        signal(SIGPIPE, SIG_IGN)
        do {
            try p.run(); proc = p
            let diagnostic = DispatchWorkItem {
                var pending = Data()
                while true {
                    let data = errors.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    pending.append(data)
                    while let index = pending.firstIndex(of: 10) {
                        let line = String(decoding: pending.prefix(upTo: index), as: UTF8.self)
                        if let notice = RunnerCapability.diagnostic(line) {
                            DispatchQueue.main.async { onCapability(notice) }
                        }
                        if let limit = AutoRoute.Limit(diagnostic: line) {
                            DispatchQueue.main.async { onLimit(limit) }
                        }
                        pending.removeSubrange(...index)
                    }
                    if pending.count > 16_384 { pending = Data(pending.suffix(4096)) }
                }
                let tail = String(decoding: pending, as: UTF8.self)
                if let notice = RunnerCapability.diagnostic(tail) {
                    DispatchQueue.main.async { onCapability(notice) }
                }
                if let limit = AutoRoute.Limit(diagnostic: tail) {
                    DispatchQueue.main.async { onLimit(limit) }
                }
            }
            DispatchQueue.global(qos: .userInitiated).async(execute: diagnostic)
            if model.provider == .claude { lock.lock(); startingClaude = true; lock.unlock() }
            DispatchQueue.global(qos: .userInitiated).async {
                if model.provider == .claude {
                    let writer = input.fileHandleForWriting
                    let sent = (try? writer.write(contentsOf: Self.inputLine(prompt))) != nil
                    self.lock.lock()
                    if sent && self.startingClaude {
                        self.pipe = writer
                        for words in self.earlyInput {
                            if (try? writer.write(contentsOf: Self.inputLine(words))) != nil { self.undelivered.append(words) }
                        }
                    } else { try? writer.close() }
                    self.startingClaude = false
                    self.earlyInput.removeAll()
                    self.lock.unlock()
                }
                else if generic && command.spec?.usesStdin != true { try? input.fileHandleForWriting.close() }
                else { try? input.fileHandleForWriting.write(contentsOf: Data((command.promptPrefix + prompt).utf8)); try? input.fileHandleForWriting.close() }
                var pending = Data(), decoder = EventDecoder(provider: model.provider, mode: command.spec?.output ?? .plain)
                var thread = resume ?? ""
                var failed = false
                let compactions = CompactionMonitor(since: started, codexHome: command.environment["CODEX_HOME"])
                var toolImages = Set<String>()
                var shownImages = Set<String>()
                func consume(_ line: Data) {
                    let raw = String(decoding: line, as: UTF8.self)
                    let event = decoder.decode(raw)
                    if event.failed { failed = true }
                    let limit = event.limit ?? (raw.first == "{" ? nil : AutoRoute.Limit(diagnostic: raw))
                    var pictures: [String] = []
                    if let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                       json["type"] as? String == "item.completed",
                       let item = json["item"] as? [String: Any], item["type"] as? String == "mcp_tool_call" {
                        for url in ChatImages.toolDataURLs(in: item) where toolImages.insert(url).inserted {
                            if let name = ChatImages.save(dataURL: url), shownImages.insert(name).inserted { pictures.append(name) }
                        }
                    }
                    if let sid = event.sessionID { thread = sid }
                    let compacted = model.provider == .codex ? compactions.poll(thread: thread) : []
                    let capability = compactions.takeCapability() ?? RunnerCapability.diagnostic(raw)
                    let delivered = event.delivered.flatMap { self.took($0) ? $0 : nil }
                    if event.finished { self.closeInput(onlyIfIdle: true) }
                    DispatchQueue.main.async {
                        if let sid = event.sessionID { onSession(sid) }
                        if let capability { onCapability(capability) }
                        if let delivered { onDelivered(delivered) }
                        if let text = event.text { onChunk(text) }
                        if !pictures.isEmpty { onChunk("\n\n" + pictures.map(ChatImages.markdown).joined(separator: "\n\n") + "\n\n") }
                        if let thought = event.thinking { onThinking(thought) }
                        for activity in compacted { onActivity(activity) }
                        for activity in event.activities { onActivity(activity) }
                        if let count = event.background { onBackground(count) }
                        if !event.usage.isEmpty { onUsage(event.usage) }
                        if let limit { onLimit(limit) }
                    }
                }
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    pending.append(data)
                    while let index = pending.firstIndex(of: 10) {
                        consume(pending.subdata(in: 0..<index)); pending.removeSubrange(0...index)
                    }
                }
                if !pending.isEmpty { consume(pending) }
                self.closeInput(onlyIfIdle: false)
                p.waitUntilExit(); diagnostic.wait()
                // Pictures Codex drew during this turn become part of the reply.
                let recovered = model.provider == .codex ? ChatImages.codexPictures(thread: thread, since: started) + ChatImages.codexToolPictures(thread: thread, since: started, excluding: toolImages) : []
                let pictures = recovered.filter { shownImages.insert($0).inserted }
                let compacted = model.provider == .codex ? compactions.poll(thread: thread, force: true) : []
                let status = p.terminationStatus == 0 && failed ? 1 : p.terminationStatus
                DispatchQueue.main.async {
                    if let capability = compactions.takeCapability() { onCapability(capability) }
                    for activity in compacted { onActivity(activity) }
                    if !pictures.isEmpty { onChunk("\n" + pictures.map(ChatImages.markdown).joined(separator: "\n\n") + "\n") }
                    onDone(self.cancelled ? 130 : status)
                }
            }
        } catch { onChunk("Failed to launch: \(error.localizedDescription)"); onDone(1) }
    }
    func cancel() { cancelled = true; task?.cancel(); closeInput(onlyIfIdle: false); proc?.terminate() }
}
