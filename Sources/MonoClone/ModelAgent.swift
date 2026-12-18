import Foundation

// Local/cloud models share a small tool harness. What they may do depends on the permission level (AgentActions).
enum ProjectFiles {
    static func resolve(_ path: String, root: String) throws -> URL {
        let base = URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath()
        guard !path.hasPrefix("/") else { throw ConnectionError.message("Use a path relative to the selected project.") }
        var ancestor = base.appendingPathComponent(path).standardizedFileURL
        var suffix: [String] = []
        // Foundation does not resolve symlinks when the final file does not exist.
        // Resolve the closest existing ancestor before appending new components.
        while !FileManager.default.fileExists(atPath: ancestor.path) && ancestor.path != "/" {
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: ancestor.path)) != nil {
                throw ConnectionError.message("Cannot write through a dangling symlink.")
            }
            suffix.insert(ancestor.lastPathComponent, at: 0)
            ancestor.deleteLastPathComponent()
        }
        var url = ancestor.resolvingSymlinksInPath()
        for component in suffix { url.appendPathComponent(component) }
        guard url.path == base.path || url.path.hasPrefix(base.path + "/") else { throw ConnectionError.message("File is outside the selected project.") }
        guard !url.pathComponents.contains(where: { [".git", ".ssh", ".codex", ".claude", ".env"].contains($0) || $0.hasPrefix(".env.") }) else { throw ConnectionError.message("This path contains private settings or credentials.") }
        return url
    }
    static let tools: [[String: Any]] = [
        ["type": "function", "function": ["name": "list_files", "description": "List a project directory", "parameters": ["type": "object", "properties": ["path": ["type": "string"]], "required": ["path"]]]],
        ["type": "function", "function": ["name": "read_file", "description": "Read a UTF-8 project file", "parameters": ["type": "object", "properties": ["path": ["type": "string"]], "required": ["path"]]]],
        ["type": "function", "function": ["name": "search_files", "description": "Search the project's files for a pattern", "parameters": ["type": "object", "properties": ["pattern": ["type": "string"], "path": ["type": "string"]], "required": ["pattern"]]]],
        ["type": "function", "function": ["name": "edit_file", "description": "Replace one exact piece of text in a project file", "parameters": ["type": "object", "properties": ["path": ["type": "string"], "old_text": ["type": "string"], "new_text": ["type": "string"]], "required": ["path", "old_text", "new_text"]]]],
        ["type": "function", "function": ["name": "write_file", "description": "Write a complete UTF-8 project file.", "parameters": ["type": "object", "properties": ["path": ["type": "string"], "content": ["type": "string"]], "required": ["path", "content"]]]]
    ]
}

/// Small local models sometimes repeat the same lines until stopped by hand.
enum RepeatGuard {
    /// True when the last finished lines are one block (1 to 4 lines) said 5 times in a row.
    static func isLooping(_ text: String) -> Bool { repeatsInLine(text) || repeatsLines(text) }

    /// True when the text ends in one phrase (up to 200 characters) said over and over, with or without line breaks.
    // shortcut: wordy data such as "null, null, ..." past 160 characters also counts; raise the limits if that bites.
    private static func repeatsInLine(_ text: String) -> Bool {
        let end = Array(text.unicodeScalars.suffix(1600))
        for size in 4...200 {
            let span = max(size * 8, 160)
            guard span <= end.count else { continue }
            let tail = end.suffix(span)
            // A phrase repeats when the tail equals itself shifted by one phrase. Rules such as ----- have no letters.
            // The shortest match decides, so a doubled "0.0f, " does not pass as two letters.
            if tail.dropFirst(size).elementsEqual(tail.dropLast(size)) {
                let unit = tail.prefix(size)
                // Repeated lines are left to the line rule below, which allows things like closing tags.
                return !unit.contains("\n") && unit.filter({ $0.properties.isAlphabetic }).count >= 2
            }
        }
        return false
    }

    private static func repeatsLines(_ text: String) -> Bool {
        // The last piece is still being written (or empty), so it is left out.
        let lines = text.suffix(6000).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for size in 1...4 where lines.count >= size * 5 {
            let tail = Array(lines.suffix(size * 5)), block = Array(tail.prefix(size))
            // Short lines such as closing tags repeat in ordinary code.
            guard block.reduce(0, { $0 + $1.count }) >= 30 else { continue }
            if tail.indices.allSatisfy({ tail[$0] == block[$0 % size] }) { return true }
        }
        return false
    }
}

enum ModelAgent {
    /// Models have no clock of their own.
    static func clockNote(_ now: Date = Date(), zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.timeZone = zone
        format.dateFormat = "EEEE, MMMM d, yyyy, h:mm a zzz"
        return "(Clock on the user's computer when this was sent: " + format.string(from: now) + ". Use it if the date or time matters.)"
    }

    static func cloudToolRejection(_ message: String) -> Bool {
        let words = message.lowercased()
        return words.contains("no endpoints found that support") ||
            (words.contains("tool") && ["does not support", "not supported", "unsupported", "no endpoints", "not allowed"].contains { words.contains($0) })
    }

    @MainActor static func run(model: ModelOption, history: [Message], cwd: String, permission: Permission, ollamaURL: String, onChunk: (String) -> Void, approve: (String, String) async -> Bool, onActivity: (AgentActivity) -> Void = { _ in }, onStats: (String) -> Void = { _ in }, effort: Effort? = nil, systemPrompt: String = "", incognito: Bool = false, onThinking: (String) -> Void = { _ in }, outputs: [String]? = nil, supportsTools: Bool? = nil, onCapability: (String) -> Void = { _ in }, web: Bool = UserDefaults.standard.bool(forKey: WebTools.key), inbox: () -> [String] = { [] }) async throws {
        let local = model.provider == .ollama
        let budget = local ? ReplyBudget.current() : ReplyBudget()
        let key = local ? nil : KeyVault.read("openrouter")
        // A model picked from your server goes to that computer's Ollama instead of the Mac's.
        let remote = local && RemoteOllama.isRemote(model.id)
        let ollamaURL = remote ? RemoteOllama.base : ollamaURL
        let modelName = RemoteOllama.plain(model.id)
        if remote && !RemoteOllama.usingAway && RemoteOllama.token() == nil { throw ConnectionError.message("Set up sync first (Settings › Sync): it holds the token for your server.") }
        if !local && key == nil { throw ConnectionError.message("Save an OpenRouter API key in Settings › Cloud models first.") }
        let draws = !local && outputs?.contains("image") == true
        if draws { onCapability("Image only · no workspace tools") }
        let previousPicture = history.reversed().lazy.compactMap { ChatImages.names(in: $0.text).last }.first
        if draws, let key, outputs == ["image"] {
            // An image-only model: your words go in, a picture comes back.
            let prompt = history.last { $0.role == .user }?.text ?? ""
            let made = try await ChatImages.generate(model: model.id, prompt: prompt, previous: previousPicture, key: key, incognito: incognito)
            onChunk(made.names.map(ChatImages.markdown).joined(separator: "\n\n") + "\n")
            if let cost = made.cost { onStats(model.id + String(format: " · $%.4f", cost)) }
            return
        }
        let endpoint = try HTTP.endpoint(local ? ollamaURL : "https://openrouter.ai/api", local ? "/api/chat" : "/v1/chat/completions", local: local)
        // Web pages are untrusted, so searching takes away commands and opening.
        var effective = WebTools.limited(permission, web: web)
        if effective != permission && !draws { onCapability(RunnerCapability.webRestriction) }
        if !draws, supportsTools != false, effective != .readOnly && effective != .supervised {
            let probe = URL(fileURLWithPath: cwd).appendingPathComponent(".monoclone-access-" + UUID().uuidString)
            do {
                try Data().write(to: probe, options: .withoutOverwriting)
                try FileManager.default.removeItem(at: probe)
            } catch {
                effective = .readOnly
                onCapability("Read-only · the Mac cannot write in this project")
            }
        }
        let permission = effective
        var online = WebTools(userText: history.filter { $0.role == .user }.map(\.text))
        var messages: [[String: Any]] = [["role": "system", "content": "You are a coding assistant in the selected project. Use file tools to inspect actual source before changing it. Never claim an action succeeded without a successful tool result. " + (web ? AgentActions.writing(permission) + WebTools.instructions : AgentActions.instructions(permission)) + "Keep replies concise." + (local ? budget.lengthHint : "") + (systemPrompt.isEmpty ? "" : "\n\nAdditional instructions from the user:\n" + systemPrompt)]]
        // Cloud models are billed for every word resent, so only the recent part of a long chat goes along.
        for m in (local ? history : CloudCost.recent(history)) where !m.text.isEmpty {
            // Every message of yours keeps the time it was sent, so it reads the same on later turns and a local
            // model can reuse what it already read instead of starting over.
            let clock = m.role == .user ? "\n\n" + clockNote(m.created) : ""
            messages.append(["role": m.role == .user ? "user" : "assistant", "content": ChatImages.plain(m.text) + clock])
        }
        // So "make it blue" works: the last picture goes along with your newest message.
        if draws, let previousPicture, let url = ChatImages.dataURL(previousPicture), let i = messages.lastIndex(where: { $0["role"] as? String == "user" }) {
            messages[i]["content"] = [["type": "text", "text": messages[i]["content"] as? String ?? ""], ["type": "image_url", "image_url": ["url": url]]]
        }
        var totals = OllamaStats()
        var chatOnly = draws || (!local && supportsTools == false)
        func disableTools(_ why: String) {
            chatOnly = true
            onCapability(why)
            messages = messages.filter { $0["role"] as? String != "tool" }.map { message in
                var plain = message
                plain["tool_calls"] = nil
                return plain
            }
            messages[0] = ["role": "system", "content": "You are a helpful assistant. Workspace and web tools are unavailable here. Never claim to read files, save edits or run commands." + (systemPrompt.isEmpty ? "" : "\n\n" + systemPrompt)]
        }
        if chatOnly && !draws { disableTools("Chat only · model lacks tool support") }
        var cloudProvider: String?
        var cloudIn = 0, cloudOut = 0, cloudCached = 0, cloudCost = 0.0
        for _ in 0..<16 {
            try Task.checkCancellation()
            var body: [String: Any] = ["model": modelName, "messages": messages, "stream": false, "tools": AgentActions.tools(permission) + (web ? WebTools.tools : [])]
            if chatOnly { body["tools"] = nil }
            let message: [String: Any]?
            if local {
                // Streamed like OpenEnd-style local chat: text appears as Ollama produces it.
                let defaults = UserDefaults.standard
                let context = defaults.object(forKey: Pref.ollamaContext) as? Int ?? 8192
                let penalty = defaults.object(forKey: Pref.ollamaRepeatPenalty) as? Double ?? Pref.defaultRepeatPenalty
                // repeat_last_n: how far back Ollama looks for repeats (its own default is only 64 tokens).
                var options: [String: Any] = ["num_ctx": context, "num_predict": 4096, "repeat_penalty": penalty, "repeat_last_n": 128]
                // Temperature and the like, as set on the phone.
                for (key, value) in SettingsSync.localOptions(defaults) where key != "num_ctx" && key != "repeat_penalty" && key != "think_budget" && key != "answer_limit" {
                    options[key] = key == "top_k" || key == "num_predict" ? Int(value) as Any : value as Any
                }
                body["options"] = options
                body["keep_alive"] = OllamaAPI.keepAliveValue(defaults.string(forKey: Pref.ollamaKeepAlive) ?? "5m")
                if !defaults.bool(forKey: LocalThinking.key) { LocalThinking.off(&body, model: modelName) }
                var result: OllamaChatAccumulator
                do {
                    do { result = try await OllamaAPI.chat(ollamaURL, body: body, budget: budget, onText: onChunk, onThinking: onThinking) }
                    catch let error as ConnectionError where !chatOnly && error.localizedDescription.contains("does not support tools") {
                        disableTools("Chat only · Ollama model rejected tools")
                        body["tools"] = nil; body["messages"] = messages
                        if !defaults.bool(forKey: LocalThinking.key) { LocalThinking.off(&body, model: modelName) }
                        result = try await OllamaAPI.chat(ollamaURL, body: body, budget: budget, onText: onChunk, onThinking: onThinking)
                    }
                }
                catch let error as URLError where remote { throw ConnectionError.message("Could not reach your server (\(error.localizedDescription)). Check that Tailscale is connected.") }
                if result.thinkingCut {
                    // Punishment 1: it thought past its limit, so its thinking is ended and it must answer now.
                    onThinking("\n\n[Thinking limit of about \(budget.thinking) tokens reached. Answering now.]")
                    let thought = result.thinking
                    if LocalThinking.style(modelName) != .fixed {
                        // This model can be told not to think: ask the same question again with thinking off.
                        LocalThinking.off(&body, model: modelName)
                        result = try await OllamaAPI.chat(ollamaURL, body: body, budget: ReplyBudget(thinking: 0, answer: budget.answer), onText: onChunk, onThinking: onThinking)
                    } else if ForcedAnswer.canForce(modelName) {
                        // This one cannot: close its thinking for it and let it continue with the answer.
                        let raw = ForcedAnswer.prompt(messages: body["messages"] as? [[String: Any]] ?? messages, thought: thought)
                        result = try await OllamaAPI.generateRaw(ollamaURL, model: modelName, prompt: raw, options: body["options"] as? [String: Any] ?? [:], keepAlive: body["keep_alive"] ?? "5m", budget: budget, onText: onChunk)
                    } else {
                        onChunk("Stopped: the model thought past its limit and cannot be told to stop. Pick another model or raise the thinking limit in Settings.")
                        return
                    }
                }
                if result.looped {
                    onChunk("\n\nStopped: the model kept repeating itself. Try asking another way or pick another model.")
                    return
                }
                if result.lengthCut {
                    // Punishment 2: the answer ran past its limit, so it is ended there. The note stays in the chat for the model to read.
                    onChunk(ReplyBudget.cutNote(budget.answer))
                    return
                }
                if let stats = result.stats {
                    totals.promptTokens += stats.promptTokens; totals.outputTokens += stats.outputTokens
                    totals.evalSeconds += stats.evalSeconds; totals.loadSeconds += stats.loadSeconds
                    // The wait you notice is the one before the first reply starts.
                    if totals.firstWordSeconds == 0 { totals.firstWordSeconds = stats.firstWordSeconds }
                    totals.promptSeconds += stats.promptSeconds
                    totals.arrivedPieces += stats.arrivedPieces; totals.arrivedSeconds += stats.arrivedSeconds
                    onStats(modelName + (remote ? " on your server" : "") + " · " + totals.summary)
                }
                message = result.message
            } else {
                body["max_tokens"] = 4096
                body["usage"] = ["include": true]  // OpenRouter then reports tokens and the dollar cost of this call
                if draws { body["modalities"] = ["image", "text"]; body["tools"] = nil; body["max_tokens"] = nil }
                // Always send the request to the cheapest provider that serves this model.
                // Incognito also limits it to providers that do not store or train on prompts.
                var routing: [String: Any] = ["sort": "price"]
                if incognito { routing["data_collection"] = "deny" }
                if body["tools"] != nil { routing["require_parameters"] = true }
                body["provider"] = routing
                // OpenRouter's unified reasoning control. Models without reasoning ignore it.
                if let effort, [.low, .medium, .high].contains(effort) { body["reasoning"] = ["effort": effort.rawValue.lowercased()] }
                // Each tool step resends the whole chat. Cache marks let the provider bill the repeated part at about a tenth.
                let marked = !draws && CloudCost.shouldMark(modelName)
                if marked { body["messages"] = CloudCost.marked(messages) }
                func request() async throws -> [String: Any] {
                    let json = try await HTTP.json(endpoint, body: body, key: key, providerMessage: true)
                    if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                        throw ConnectionError.message("OpenRouter: " + String(message.prefix(240)))
                    }
                    return json
                }
                var retryReasoning = body["reasoning"] != nil
                var retryMarks = marked
                let json: [String: Any]
                while true {
                    do { json = try await request(); break }
                    catch let error as ConnectionError {
                        let rejectedTools = Self.cloudToolRejection(error.localizedDescription)
                        if retryMarks {
                            CloudCost.unmarkable.insert(modelName)
                            body["messages"] = messages
                            retryMarks = false
                        } else if rejectedTools, body["tools"] != nil, retryReasoning {
                            body["reasoning"] = nil
                            retryReasoning = false
                        } else if rejectedTools, body["tools"] != nil {
                            disableTools("Chat only · no eligible OpenRouter endpoint accepted tools")
                            body["tools"] = nil
                            body["messages"] = messages
                            routing["require_parameters"] = nil
                            body["provider"] = routing
                        } else { throw error }
                    }
                }
                cloudProvider = (json["provider"] as? String) ?? cloudProvider
                message = (json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any]
                if let reasoning = message?["reasoning"] as? String, !reasoning.isEmpty { onThinking(reasoning) }
                if let usage = json["usage"] as? [String: Any] {
                    cloudIn += (usage["prompt_tokens"] as? Int) ?? 0; cloudOut += (usage["completion_tokens"] as? Int) ?? 0
                    cloudCached += ((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int) ?? 0
                    cloudCost += (usage["cost"] as? NSNumber)?.doubleValue ?? 0
                    let money = cloudCost >= 0.0001 ? String(format: "$%.4f", cloudCost) : (cloudCost > 0 ? "under $0.0001" : "$0")
                    onStats(model.id + (cloudProvider.map { " via " + $0 } ?? "") + " · \(cloudIn) in" + (cloudCached > 0 ? " (\(cloudCached) cached)" : "") + " · \(cloudOut) out · " + money)
                }
            }
            try Task.checkCancellation()
            guard let message else { throw ConnectionError.message("The model did not return a chat response.") }
            var seenPictures = Set<String>()
            let pictures = (message["images"] as? [[String: Any]] ?? []).compactMap { (($0["image_url"] as? [String: Any])?["url"] as? String).flatMap { ChatImages.save(dataURL: $0) } }.filter { seenPictures.insert($0).inserted }
            if !pictures.isEmpty {
                let words = message["content"] as? String ?? ""
                onChunk((words.isEmpty ? "" : words + "\n\n") + pictures.map(ChatImages.markdown).joined(separator: "\n\n") + "\n")
                return
            }
            messages.append(message)
            if let content = message["content"] as? String, !content.isEmpty { onChunk(local ? "\n\n" : content + "\n\n") }
            guard !chatOnly, let calls = message["tool_calls"] as? [[String: Any]], !calls.isEmpty else {
                guard let content = message["content"] as? String, !content.isEmpty else { throw ConnectionError.message("Model returned no answer. Try a different model or shorten the conversation.") }
                return
            }
            for call in calls {
                try Task.checkCancellation()
                guard let function = call["function"] as? [String: Any], let name = function["name"] as? String else { continue }
                let args: [String: Any]
                if let value = function["arguments"] as? [String: Any] { args = value }
                else if let value = function["arguments"] as? String, let data = value.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { args = value }
                else { args = [:] }
                let path = args["path"] as? String ?? "."
                // What the activity row shows: the command, the thing opened, or the file path.
                let detail = name == "search_files" ? (args["pattern"] as? String ?? "") : name == "run_command" ? (args["command"] as? String ?? "") : name == "open" ? (args["target"] as? String ?? "") : name == "web_search" ? (args["query"] as? String ?? "") : name == "read_page" ? (args["url"] as? String ?? "") : path
                let activityID = "local-tool-" + UUID().uuidString
                let title = name == "read_file" ? "Read file" : name == "list_files" ? "List files" : name == "run_command" ? "Run command" : name == "open" ? "Open" : name == "search_files" ? "Search files" : name == "edit_file" ? "Edit file" : name == "web_search" ? "Web search" : name == "read_page" ? "Read page" : "Write file"
                onActivity(AgentActivity(id: activityID, title: title, detail: detail, status: "running"))
                var result: String
                var succeeded = true
                do {
                    // Command and open have no "path"; the file tools resolve theirs inside the project.
                    let url = try ProjectFiles.resolve(path, root: cwd)
                    switch name {
                    case "run_command":
                        guard AgentActions.canRun(permission) else { throw ConnectionError.message("Running commands needs the Full access permission.") }
                        guard let command = args["command"] as? String, !command.isEmpty else { throw ConnectionError.message("No command given.") }
                        result = try await AgentActions.run(command, root: cwd)
                        if !result.hasPrefix("Exit code 0.") {
                            if let restriction = RunnerCapability.diagnostic(result) { onCapability(restriction) }
                            succeeded = false
                        }
                    case "web_search", "read_page":
                        guard web else { throw ConnectionError.message("Web search is off.") }
                        result = name == "web_search" ? try await online.search(args["query"] as? String ?? "") : try await online.read(args["url"] as? String ?? "")
                    case "open":
                        result = try AgentActions.open(args["target"] as? String ?? "", root: cwd, permission: permission)
                    case "list_files":
                        result = try FileManager.default.contentsOfDirectory(atPath: url.path).filter { ![".git", ".build", "node_modules"].contains($0) }.sorted().prefix(500).joined(separator: "\n")
                    case "read_file":
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size < 200_000 else { throw ConnectionError.message("File is too large. Limit: 200 KB.") }
                        result = try String(contentsOf: url, encoding: .utf8)
                    case "search_files":
                        result = ProjectSearch.search(args["pattern"] as? String ?? "", root: url)
                    case "write_file", "edit_file":
                        guard permission != .readOnly else { throw ConnectionError.message("Writes are disabled in read-only mode.") }
                        let content: String
                        if name == "edit_file" {
                            content = try ProjectSearch.edit(String(contentsOf: url, encoding: .utf8), old: args["old_text"] as? String ?? "", new: args["new_text"] as? String ?? "")
                        } else {
                            guard let whole = args["content"] as? String else { throw ConnectionError.message("No content given.") }
                            content = whole
                        }
                        guard content.utf8.count < 500_000 else { throw ConnectionError.message("Proposed file exceeds 500 KB.") }
                        if AgentActions.asksBeforeWriting(permission) {
                            guard await approve(path, content) else { throw ConnectionError.message("User declined the proposed write.") }
                        }
                        try Task.checkCancellation()
                        // Resolve again after review to guard against symlink changes.
                        let checked = try ProjectFiles.resolve(path, root: cwd)
                        try FileManager.default.createDirectory(at: checked.deletingLastPathComponent(), withIntermediateDirectories: true)
                        if FileManager.default.fileExists(atPath: checked.path) {
                            try AgentActions.backUp(checked)
                        }
                        try content.write(to: checked, atomically: true, encoding: .utf8)
                        result = "Saved \(path)."; onChunk("\nSaved `\(path)`\n")
                    default: throw ConnectionError.message("Unknown tool.")
                    }
                    onActivity(AgentActivity(id: activityID, title: title, detail: detail, status: succeeded ? "completed" : "failed"))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if RunnerCapability.isHostDenial(error) {
                        onCapability(name == "run_command" ? "Host restricted · Mac denied command execution" : "Host restricted · Mac denied project file access")
                    }
                    result = "Error: " + error.localizedDescription
                    onActivity(AgentActivity(id: activityID, title: title, detail: detail + "\n" + error.localizedDescription, status: "failed"))
                }
                var reply: [String: Any] = ["role": "tool", "content": result]
                if local { reply["tool_name"] = name } else { reply["tool_call_id"] = call["id"] }
                messages.append(reply)
            }
            // A message you queued joins the conversation as soon as the tools are done.
            for waiting in inbox() { messages.append(["role": "user", "content": waiting]) }
        }
        onChunk("\nReached the 16-step limit. Send another message to continue.")
    }
}

/// Keeps cloud (OpenRouter) requests from resending more than they need to.
enum CloudCost {
    /// About 15,000 tokens of earlier chat. Older messages stay in the app, they just are not resent.
    static let historyBudget = 60_000

    /// The newest messages that fit the budget, always including the newest one, starting at one of your messages.
    static func recent(_ history: [Message], budget: Int = historyBudget) -> [Message] {
        var kept: [Message] = [], left = budget
        for m in history.reversed() {
            if !kept.isEmpty && m.text.count > left { break }
            left -= m.text.count; kept.insert(m, at: 0)
        }
        // A reply without the question it answers only confuses the model.
        while kept.count > 1, kept.first?.role != .user { kept.removeFirst() }
        return kept
    }

    /// Qwen (Alibaba) and Claude only reuse a prompt when it is marked; other providers cache on their own.
    static var unmarkable: Set<String> = []
    static func shouldMark(_ model: String) -> Bool {
        (model.hasPrefix("qwen/") || model.hasPrefix("anthropic/")) && !unmarkable.contains(model)
    }

    /// Marks the system prompt (same all chat) and the newest message (where the next tool step picks up).
    static func marked(_ messages: [[String: Any]]) -> [[String: Any]] {
        var out = messages
        let last = out.lastIndex { ["user", "tool"].contains($0["role"] as? String ?? "") }
        for i in Set([0, last].compactMap { $0 }) {
            guard let text = out[i]["content"] as? String, !text.isEmpty, ["system", "user", "tool"].contains(out[i]["role"] as? String ?? "") else { continue }
            out[i]["content"] = [["type": "text", "text": text, "cache_control": ["type": "ephemeral"]]]
        }
        return out
    }
}
