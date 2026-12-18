import Foundation

/// Ollama server API used by Settings > Local models and the local agent loop.
/// Endpoints follow the public Ollama API docs (github.com/ollama/ollama/blob/main/docs/api.md):
/// GET /api/version, GET /api/tags, POST /api/show, GET /api/ps, POST /api/pull (streamed),
/// DELETE /api/delete, POST /api/generate (load/unload via keep_alive), POST /api/chat (streamed).
/// The base URL goes through `HTTP.endpoint`, so plain HTTP is allowed only on localhost.

/// One installed model, merged from /api/tags, /api/show and /api/ps.
struct OllamaModelInfo: Identifiable, Equatable, Codable {
    var id: String { name }
    var name: String
    var sizeBytes: Int64 = 0
    var modifiedAt: Date?
    var family: String?
    var parameterSize: String?
    var quantization: String?
    var format: String?
    // From /api/show (filled in after the list loads).
    var contextLength: Int?
    var capabilities: [String] = []
    // From /api/ps.
    var loaded = false
    var vramBytes: Int64 = 0
    var expiresAt: Date?

    var supportsTools: Bool { capabilities.contains("tools") }

    static func formatBytes(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let formatter = ByteCountFormatter(); formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}

/// One line of /api/pull progress.
struct OllamaPullProgress: Equatable {
    var status: String
    var total: Int64?
    var completed: Int64?
    var error: String?
    var fraction: Double? {
        guard let total, total > 0, let completed else { return nil }
        return min(1, max(0, Double(completed) / Double(total)))
    }
    var finished: Bool { status == "success" }

    static func parse(_ line: String) -> OllamaPullProgress? {
        guard let data = line.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = json["error"] as? String { return OllamaPullProgress(status: "error", error: error) }
        return OllamaPullProgress(status: json["status"] as? String ?? "",
                                  total: OllamaAPI.int64(json["total"]),
                                  completed: OllamaAPI.int64(json["completed"]))
    }
}

/// Token counts and speed from the final `done` line of a streamed chat.
struct OllamaStats: Equatable {
    var promptTokens = 0
    var outputTokens = 0
    var evalSeconds = 0.0
    var loadSeconds = 0.0
    /// Pieces of text that reached this Mac and the time from the first to the last: the speed you actually see.
    var arrivedPieces = 0
    var arrivedSeconds = 0.0
    /// From sending to the first piece back, and how much of that the model spent reading the prompt.
    var firstWordSeconds = 0.0
    var promptSeconds = 0.0
    var tokensPerSecond: Double? { evalSeconds > 0 ? Double(outputTokens) / evalSeconds : nil }
    var summary: String {
        var parts = ["\(promptTokens) in", "\(outputTokens) out"]
        if let rate = tokensPerSecond { parts.append(String(format: "%.1f tok/s", rate)) }
        // Very short replies say nothing about speed.
        if arrivedPieces >= 10, arrivedSeconds > 0 { parts.append(String(format: "%.1f/s reached here", Double(arrivedPieces - 1) / arrivedSeconds)) }
        if firstWordSeconds >= 0.5 { parts.append(String(format: "first word %.1fs (reading %.1fs)", firstWordSeconds, promptSeconds)) }
        if loadSeconds >= 0.5 { parts.append(String(format: "loaded in %.1fs", loadSeconds)) }
        return parts.joined(separator: " · ")
    }
}

/// Folds the NDJSON lines of a streamed /api/chat response into one assistant message.
struct OllamaChatAccumulator {
    var content = ""
    var thinking = ""
    var toolCalls: [[String: Any]] = []
    var done = false
    /// The reply was cut off here because it kept repeating.
    var looped = false
    /// The model thought past its limit with no answer yet, so the stream was cut (ReplyBudget).
    var thinkingCut = false
    /// The answer went past its limit and was cut.
    var lengthCut = false
    var stats: OllamaStats?
    var error: String?
    private var splitter = ThinkSplitter()

    /// Consumes one line and returns the visible text it adds (empty if none).
    @discardableResult mutating func consume(_ line: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        if let message = json["error"] as? String { error = message; return "" }
        var added = ""
        if let message = json["message"] as? [String: Any] {
            if let text = message["content"] as? String, !text.isEmpty {
                let part = splitter.feed(text)
                content += part.answer; added = part.answer; thinking += part.thinking
            }
            if let text = message["thinking"] as? String { thinking += text }
            if let calls = message["tool_calls"] as? [[String: Any]] { toolCalls += calls }
        }
        if json["done"] as? Bool == true {
            done = true
            var s = OllamaStats()
            s.promptTokens = OllamaAPI.int(json["prompt_eval_count"]) ?? 0
            s.outputTokens = OllamaAPI.int(json["eval_count"]) ?? 0
            s.evalSeconds = Double(OllamaAPI.int64(json["eval_duration"]) ?? 0) / 1_000_000_000
            s.promptSeconds = Double(OllamaAPI.int64(json["prompt_eval_duration"]) ?? 0) / 1_000_000_000
            s.loadSeconds = Double(OllamaAPI.int64(json["load_duration"]) ?? 0) / 1_000_000_000
            stats = s
        }
        return added
    }

    /// The assistant message to append to the conversation for the next tool round.
    var message: [String: Any] {
        var m: [String: Any] = ["role": "assistant", "content": content]
        if !toolCalls.isEmpty { m["tool_calls"] = toolCalls }
        return m
    }
}

enum OllamaAPI {
    static func int(_ value: Any?) -> Int? {
        if let v = value as? Int { return v }
        if let v = value as? NSNumber { return v.intValue }
        return nil
    }
    static func int64(_ value: Any?) -> Int64? {
        if let v = value as? Int64 { return v }
        if let v = value as? Int { return Int64(v) }
        if let v = value as? NSNumber { return v.int64Value }
        return nil
    }
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        // Ollama sometimes sends nanosecond fractions, which ISO8601DateFormatter rejects.
        if let dot = text.firstIndex(of: "."), let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let trimmed = String(text[..<dot]) + String(text[zone...])
            return formatter.date(from: trimmed)
        }
        return nil
    }

    // MARK: Parsing (pure, tested offline)

    static func parseTags(_ json: [String: Any]) -> [OllamaModelInfo] {
        let entries = json["models"] as? [[String: Any]] ?? []
        return entries.compactMap { entry -> OllamaModelInfo? in
            guard let name = (entry["name"] as? String) ?? (entry["model"] as? String), !name.isEmpty else { return nil }
            let details = entry["details"] as? [String: Any] ?? [:]
            var info = OllamaModelInfo(name: name)
            info.sizeBytes = int64(entry["size"]) ?? 0
            info.modifiedAt = date(entry["modified_at"])
            info.family = details["family"] as? String
            info.parameterSize = (details["parameter_size"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            info.quantization = (details["quantization_level"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            info.format = details["format"] as? String
            return info
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Context length comes from `model_info["<architecture>.context_length"]`.
    static func parseShow(_ json: [String: Any]) -> (contextLength: Int?, capabilities: [String]) {
        let info = json["model_info"] as? [String: Any] ?? [:]
        var context: Int?
        if let arch = info["general.architecture"] as? String { context = int(info[arch + ".context_length"]) }
        if context == nil, let key = info.keys.first(where: { $0.hasSuffix(".context_length") }) { context = int(info[key]) }
        let capabilities = json["capabilities"] as? [String] ?? []
        return (context, capabilities)
    }

    /// Loaded models from /api/ps keyed by name.
    static func parsePS(_ json: [String: Any]) -> [String: (vram: Int64, expires: Date?)] {
        var result: [String: (vram: Int64, expires: Date?)] = [:]
        for entry in json["models"] as? [[String: Any]] ?? [] {
            guard let name = (entry["name"] as? String) ?? (entry["model"] as? String) else { continue }
            result[name] = (int64(entry["size_vram"]) ?? 0, date(entry["expires_at"]))
        }
        return result
    }

    /// keep_alive values offered in Settings. "-1" keeps the model loaded until unloaded.
    static func keepAliveValue(_ setting: String) -> Any {
        switch setting {
        case "-1": return -1
        case "0": return 0
        default: return setting
        }
    }

    // MARK: Requests

    static func url(_ base: String, _ path: String) throws -> URL { try HTTP.endpoint(base, path, local: true) }

    static func version(_ base: String) async throws -> String {
        let json = try await HTTP.json(try url(base, "/api/version"), timeout: 4)
        return json["version"] as? String ?? "unknown"
    }
    static func tags(_ base: String) async throws -> [OllamaModelInfo] {
        parseTags(try await HTTP.json(try url(base, "/api/tags"), timeout: 10))
    }
    static func show(_ base: String, model: String) async throws -> (contextLength: Int?, capabilities: [String]) {
        parseShow(try await HTTP.json(try url(base, "/api/show"), body: ["model": model], timeout: 20))
    }
    static func running(_ base: String, timeout: TimeInterval = 10) async throws -> [String: (vram: Int64, expires: Date?)] {
        parsePS(try await HTTP.json(try url(base, "/api/ps"), timeout: timeout))
    }
    static func delete(_ base: String, model: String) async throws {
        _ = try await HTTP.data(try url(base, "/api/delete"), method: "DELETE", body: ["model": model], timeout: 30, ollamaErrors: true)
    }
    /// Loads the model into memory (empty prompt) or unloads it (keep_alive 0).
    static func setLoaded(_ base: String, model: String, loaded: Bool, keepAlive: String) async throws {
        let body: [String: Any] = ["model": model, "keep_alive": loaded ? keepAliveValue(keepAlive) : 0]
        _ = try await HTTP.data(try url(base, "/api/generate"), method: "POST", body: body, timeout: 300, ollamaErrors: true)
    }

    /// Streams /api/pull progress. Throws on a server error line.
    static func pull(_ base: String, model: String, onProgress: @escaping @MainActor (OllamaPullProgress) -> Void) async throws {
        let request = try HTTP.request(try url(base, "/api/pull"), method: "POST", body: ["model": model, "stream": true], timeout: 600)
        let (bytes, response) = try await HTTP.session.bytes(for: request)
        try HTTP.check(response, ollamaErrors: true)
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard let progress = OllamaPullProgress.parse(line) else { continue }
            if let error = progress.error { throw ConnectionError.message("Ollama: " + String(error.prefix(200))) }
            await onProgress(progress)
        }
    }

    /// Streams one /api/chat turn. `onText` receives visible content and `onThinking` the reasoning, both as they arrive.
    @MainActor static func chat(_ base: String, body: [String: Any], budget: ReplyBudget = ReplyBudget(), onText: (String) -> Void, onThinking: (String) -> Void = { _ in }) async throws -> OllamaChatAccumulator {
        var streamed = body; streamed["stream"] = true
        let request = try HTTP.request(try url(base, "/api/chat"), method: "POST", body: streamed, timeout: 300)
        var accumulator = OllamaChatAccumulator()
        let asked = Date()
        var pieces = 0, first = Date(), last = Date()
        do {
            let (bytes, response) = try await HTTP.session.bytes(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                // Ollama says why in the body, for example that a model "does not support tools".
                var said = Data()
                for try await byte in bytes.prefix(2000) { said.append(byte) }
                try HTTP.check(response, data: said, ollamaErrors: true)
            }
            try HTTP.check(response, ollamaErrors: true)
            for try await line in bytes.lines {
                try Task.checkCancellation()
                let before = accumulator.thinking.utf8.count
                let text = accumulator.consume(line)
                // A reasoning model can think for a minute before its first visible word, so show that as it happens.
                if accumulator.thinking.utf8.count > before { onThinking(String(decoding: accumulator.thinking.utf8.dropFirst(before), as: UTF8.self)) }
                if !text.isEmpty { onText(text) }
                if !text.isEmpty || accumulator.thinking.utf8.count > before {
                    last = Date(); if pieces == 0 { first = last }
                    pieces += 1
                }
                if !text.isEmpty && RepeatGuard.isLooping(accumulator.content) {
                    // Closing the connection also stops the model on the other end.
                    accumulator.looped = true; bytes.task.cancel(); break
                }
                if let error = accumulator.error { throw ConnectionError.message("Ollama: " + String(error.prefix(200))) }
                // Thinking for too long with nothing said and nothing asked of a tool: stop it here and make it answer.
                if accumulator.content.isEmpty, accumulator.toolCalls.isEmpty, budget.thinkingOver(accumulator.thinking) {
                    accumulator.thinkingCut = true; bytes.task.cancel(); break
                }
                // An answer past its limit is ended there.
                if !text.isEmpty, budget.answerOver(accumulator.content) {
                    accumulator.lengthCut = true; bytes.task.cancel(); break
                }
            }
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
        accumulator.stats?.firstWordSeconds = pieces > 0 ? first.timeIntervalSince(asked) : 0
        accumulator.stats?.arrivedPieces = pieces
        accumulator.stats?.arrivedSeconds = last.timeIntervalSince(first)
        return accumulator
    }

    /// Streams /api/generate with a raw prompt (no chat template). Used to continue a reply whose thinking was cut short.
    @MainActor static func generateRaw(_ base: String, model: String, prompt: String, options: [String: Any], keepAlive: Any, budget: ReplyBudget = ReplyBudget(), onText: (String) -> Void) async throws -> OllamaChatAccumulator {
        let body: [String: Any] = ["model": model, "prompt": prompt, "raw": true, "stream": true, "options": options, "keep_alive": keepAlive]
        let request = try HTTP.request(try url(base, "/api/generate"), method: "POST", body: body, timeout: 300)
        var accumulator = OllamaChatAccumulator()
        var splitter = ThinkSplitter()
        do {
            let (bytes, response) = try await HTTP.session.bytes(for: request)
            try HTTP.check(response, ollamaErrors: true)
            for try await line in bytes.lines {
                try Task.checkCancellation()
                guard let data = line.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                if let message = json["error"] as? String { throw ConnectionError.message("Ollama: " + String(message.prefix(200))) }
                if let piece = json["response"] as? String, !piece.isEmpty {
                    let part = splitter.feed(piece)
                    accumulator.content += part.answer
                    if !part.answer.isEmpty { onText(part.answer) }
                    if RepeatGuard.isLooping(accumulator.content) { accumulator.looped = true; bytes.task.cancel(); break }
                    if budget.answerOver(accumulator.content) { accumulator.lengthCut = true; bytes.task.cancel(); break }
                }
                if json["done"] as? Bool == true {
                    var s = OllamaStats()
                    s.promptTokens = OllamaAPI.int(json["prompt_eval_count"]) ?? 0
                    s.outputTokens = OllamaAPI.int(json["eval_count"]) ?? 0
                    s.evalSeconds = Double(OllamaAPI.int64(json["eval_duration"]) ?? 0) / 1_000_000_000
                    s.promptSeconds = Double(OllamaAPI.int64(json["prompt_eval_duration"]) ?? 0) / 1_000_000_000
                    s.loadSeconds = Double(OllamaAPI.int64(json["load_duration"]) ?? 0) / 1_000_000_000
                    accumulator.stats = s; accumulator.done = true
                }
            }
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        }
        return accumulator
    }
}
