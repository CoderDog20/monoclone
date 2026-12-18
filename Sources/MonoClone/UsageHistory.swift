import Foundation
import Darwin

struct HistoryTokens: Codable, Equatable {
    var input = 0
    var output = 0
    /// Cached reads are included in input.
    var cached = 0
    var total: Int { input + output }

    static func + (lhs: Self, rhs: Self) -> Self {
        Self(input: lhs.input + rhs.input, output: lhs.output + rhs.output, cached: lhs.cached + rhs.cached)
    }

    func delta(from previous: Self) -> Self? {
        guard input >= previous.input, output >= previous.output, cached >= previous.cached else { return nil }
        return Self(input: input - previous.input, output: output - previous.output, cached: cached - previous.cached)
    }
}

struct HistoryRecord {
    var date: Date
    var provider: Provider
    var account: String
    var model: String
    var effort: String
    var mode: String
    var client: String
    var tokens: HistoryTokens
    var outputOnly = false
}

struct UsageHistory {
    var records: [HistoryRecord] = []
    var unreadableFiles = 0
    /// Records added from The server's server logs; they are not Mac data.
    var remoteCount = 0

    struct Row: Identifiable {
        let label: String
        let tokens: HistoryTokens
        var id: String { label }
    }

    struct Day: Identifiable {
        let date: Date
        let sources: [Provider: HistoryTokens]
        var tokens: HistoryTokens { sources.values.reduce(HistoryTokens(), +) }
        var id: Date { date }
    }

    var tokens: HistoryTokens { records.reduce(HistoryTokens()) { $0 + $1.tokens } }

    func breakdown(_ label: (HistoryRecord) -> String) -> [Row] {
        Dictionary(grouping: records, by: label).map { key, records in
            Row(label: key, tokens: records.reduce(HistoryTokens()) { $0 + $1.tokens })
        }.sorted { $0.tokens.total == $1.tokens.total ? $0.label < $1.label : $0.tokens.total > $1.tokens.total }
    }

    func days(calendar: Calendar = .current) -> [Day] {
        Dictionary(grouping: records, by: { calendar.startOfDay(for: $0.date) }).map { day, records in
            Day(date: day, sources: Dictionary(grouping: records, by: \.provider).mapValues {
                $0.reduce(HistoryTokens()) { $0 + $1.tokens }
            })
        }.sorted { $0.date < $1.date }
    }
}

extension UsageHistory {
    struct Summary: Equatable {
        var longestStreak = 0
        var averagePerDay = 0
        var averagePerWeek = 0
        var total = 0
    }

    /// Streak and averages over `first...last` (whole days). Averages divide by every day in the span, empty days included.
    static func summary(days: [Day], first: Date, last: Date, calendar: Calendar = .current) -> Summary {
        let start = calendar.startOfDay(for: first), end = calendar.startOfDay(for: last)
        guard end >= start else { return Summary() }
        let span = (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1
        let active = Set(days.filter { $0.tokens.total > 0 }.map { calendar.startOfDay(for: $0.date) })
        var longest = 0, run = 0
        for offset in 0..<span {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            run = active.contains(day) ? run + 1 : 0
            longest = max(longest, run)
        }
        let total = days.filter { $0.date >= start && $0.date <= end }.reduce(0) { $0 + $1.tokens.total }
        return Summary(longestStreak: longest, averagePerDay: total / span,
                       averagePerWeek: Int((Double(total) / Double(span) * 7).rounded()), total: total)
    }

    /// 0 for no use, 1...4 by share of the busiest day (quartiles of the maximum).
    static func heatLevel(_ tokens: Int, max peak: Int) -> Int {
        guard tokens > 0, peak > 0 else { return 0 }
        return min(4, max(1, Int((Double(tokens) / Double(peak) * 4).rounded(.up))))
    }
}

extension UsageHistory {
    /// The only data Share Mac totals sends: per day, Claude/Codex and model, for the last 365 days.
    /// No accounts, ids, prompts, paths or host names are included.
    func macShareRows(now: Date = .now, calendar: Calendar = .current) -> [[String: Any]] {
        let records = records.filter { !$0.client.hasPrefix("Server") }
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -364, to: today) else { return [] }
        let day = DateFormatter(); day.calendar = calendar; day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd"
        struct Key: Hashable { var date: String; var provider: String; var model: String }
        var totals: [Key: (HistoryTokens, Int)] = [:]
        for record in records where record.provider == .claude || record.provider == .codex {
            let start = calendar.startOfDay(for: record.date)
            guard start >= first, start <= today else { continue }
            let key = Key(date: day.string(from: start), provider: record.provider == .claude ? "claude" : "codex",
                          model: String(record.model.prefix(120)))
            let old = totals[key] ?? (HistoryTokens(), 0)
            totals[key] = (old.0 + record.tokens, old.1 + 1)
        }
        return totals.sorted { ($0.key.date, $0.key.provider, $0.key.model) < ($1.key.date, $1.key.provider, $1.key.model) }.map {
            ["date": $0.key.date, "provider": $0.key.provider, "model": $0.key.model, "input": $0.value.0.input,
             "cached": min($0.value.0.cached, $0.value.0.input), "output": $0.value.0.output, "requests": $0.value.1]
        }
    }
}

/// Read-only import. Only token totals and attribution fields leave the reader.
final class UsageHistoryReader {
    private typealias Object = [String: Any]
    private let fractional = ISO8601DateFormatter()
    private let wholeSeconds = ISO8601DateFormatter()
    private var unreadable = 0

    init() {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    func read(accounts: [AccountProfile], sessions: [Session], home: URL = FileManager.default.homeDirectoryForCurrentUser,
              codexHome: URL? = nil) -> UsageHistory {
        unreadable = 0
        var claude: [String: HistoryRecord] = [:]
        let profiles = (accounts.isEmpty ? AccountProfile.defaults : accounts).filter { $0.kind == .claude }
        for profile in profiles {
            let config = profile.configDirectory.map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".claude")
            for file in files(in: config.appendingPathComponent("projects")) {
                readClaude(file, account: profile.name, into: &claude)
            }
        }

        let codex = codexHome ?? ProcessInfo.processInfo.environment["CODEX_HOME"].flatMap {
            $0.isEmpty ? nil : URL(fileURLWithPath: $0)
        } ?? home.appendingPathComponent(".codex")
        // Compare only the recorded account identifier. Credentials are never returned or logged.
        let currentCodexAccount = (try? Data(contentsOf: codex.appendingPathComponent("auth.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? Object }
            .flatMap { ($0["tokens"] as? Object)?["account_id"] as? String }
        var codexRecords: [String: HistoryRecord] = [:]
        for root in ["sessions", "archived_sessions"] {
            for file in files(in: codex.appendingPathComponent(root)) {
                readCodex(file, currentAccount: currentCodexAccount, into: &codexRecords)
            }
        }

        var replies: [UUID: HistoryRecord] = [:]
        for session in sessions where session.incognito != true {
            for message in session.messages where message.role == .agent {
                guard let usage = Self.savedUsage(message, in: session) else { continue }
                if usage.tokens.total >= (replies[message.id]?.tokens.total ?? 0) {
                    replies[message.id] = usage
                }
            }
        }
        var records = Array(claude.values)
        records.append(contentsOf: codexRecords.values)
        records.append(contentsOf: replies.values)
        return UsageHistory(records: records, unreadableFiles: unreadable)
    }

    static func savedWorkspace(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> SavedWorkspace? {
        let file = home.appendingPathComponent("Library/Application Support/MonoClone/workspace.json")
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(SavedWorkspace.self, from: $0) }
    }

    private func files(in root: URL) -> [URL] {
        guard FileManager.default.fileExists(atPath: root.path),
              let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles], errorHandler: { _, _ in self.unreadable += 1; return true }) else { return [] }
        return entries.compactMap { $0 as? URL }.filter {
            $0.pathExtension == "jsonl" && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.path < $1.path }
    }

    private func lines(in file: URL, matching needles: [String], _ consume: (Object) -> Void) {
        guard let stream = fopen(file.path, "r") else { unreadable += 1; return }
        defer { fclose(stream) }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer { free(buffer) }
        while true {
            let length = getline(&buffer, &capacity, stream)
            guard length >= 0, let buffer else { break }
            guard needles.contains(where: { strstr(buffer, $0) != nil }) else { continue }
            let bytes = Data(bytes: buffer, count: length)
            if let json = (try? JSONSerialization.jsonObject(with: bytes)) as? Object { consume(json) }
        }
        if ferror(stream) != 0 { unreadable += 1 }
    }

    private func date(_ value: Any?) -> Date? {
        guard let value = value as? String else { return nil }
        return fractional.date(from: value) ?? wholeSeconds.date(from: value)
    }

    private static func integer(_ object: Object, _ key: String) -> Int {
        guard let value = object[key] as? Int, (0...1_000_000_000_000).contains(value) else { return 0 }
        return value
    }

    private static func label(_ value: Any?) -> String {
        guard let value = value as? String, !value.isEmpty else { return "Unknown" }
        return value.replacingOccurrences(of: "_", with: " ").capitalized
    }

    private func readClaude(_ file: URL, account: String, into records: inout [String: HistoryRecord]) {
        var permissionMode: String?
        lines(in: file, matching: ["\"usage\"", "\"permissionMode\""]) { line in
            let type = line["type"] as? String
            if (type == "user" || type == "permission-mode"), let mode = line["permissionMode"] as? String {
                permissionMode = mode
            }
            guard type == "assistant", let timestamp = date(line["timestamp"]),
                  let message = line["message"] as? Object, let usage = message["usage"] as? Object,
                  let identity = (message["id"] ?? line["requestId"] ?? line["uuid"]) as? String else { return }
            let cached = Self.integer(usage, "cache_read_input_tokens")
            let tokens = HistoryTokens(input: Self.integer(usage, "input_tokens")
                                       + Self.integer(usage, "cache_creation_input_tokens") + cached,
                                       output: Self.integer(usage, "output_tokens"), cached: cached)
            guard tokens.total > 0 else { return }
            let mode: String
            if line["isSidechain"] as? Bool == true {
                mode = "Subagent"
            } else {
                switch permissionMode {
                case "auto": mode = "Auto"
                case "plan": mode = "Plan"
                case "acceptEdits": mode = "Accept edits"
                case "bypassPermissions": mode = "Bypass permissions"
                default: mode = "Chat"
                }
            }
            let recordedMode = usage["speed"] as? String == "fast" ? mode + " · Fast" : mode
            var record = HistoryRecord(date: timestamp, provider: .claude, account: account,
                                       model: message["model"] as? String ?? "Unknown",
                                       effort: Self.label(line["perTurnEffort"] ?? line["effort"]), mode: recordedMode,
                                       client: Self.label(line["entrypoint"]), tokens: tokens)
            if let previous = records[identity] {
                // The same API message may appear once for each content block, with partial counts.
                if previous.tokens.total > tokens.total { record = previous }
                record.date = min(previous.date, timestamp)
                if previous.account != account { record.account = "Profile ambiguous" }
            }
            records[identity] = record
        }
    }

    private func readCodex(_ file: URL, currentAccount: String?, into records: inout [String: HistoryRecord]) {
        var account = "Codex · unknown account", session = file.lastPathComponent
        var model = "Unknown", effort = "Unknown", client = "Unknown", mode = "Unknown"
        var previous: HistoryTokens?
        lines(in: file, matching: ["\"session_meta\"", "\"turn_context\"", "\"token_count\""]) { line in
            guard let payload = line["payload"] as? Object else { return }
            switch line["type"] as? String {
            case "session_meta":
                session = (payload["id"] ?? payload["session_id"]) as? String ?? session
                if let id = payload["creator_account_id"] as? String, !id.isEmpty {
                    account = id == currentAccount ? "Codex · current login" : "Codex · account " + id
                }
                client = Self.label(payload["originator"] ?? payload["source"])
                if (payload["source"] as? Object)?["subagent"] != nil { mode = "Subagent" }
            case "turn_context":
                let collaboration = payload["collaboration_mode"] as? Object
                let settings = collaboration?["settings"] as? Object
                model = (payload["model"] ?? settings?["model"]) as? String ?? "Unknown"
                effort = Self.label(payload["effort"] ?? settings?["reasoning_effort"])
                if mode != "Subagent" {
                    let current = collaboration?["mode"] as? String
                    mode = current == "default" ? "Chat" : Self.label(current)
                }
            case "event_msg" where payload["type"] as? String == "token_count":
                guard let info = payload["info"] as? Object,
                      let total = info["total_token_usage"] as? Object else { return }
                func counts(_ usage: Object) -> HistoryTokens {
                    let input = Self.integer(usage, "input_tokens")
                    let reportedTotal = Self.integer(usage, "total_tokens")
                    let output = reportedTotal >= input && reportedTotal > 0
                        ? reportedTotal - input : Self.integer(usage, "output_tokens")
                    return HistoryTokens(input: input, output: output,
                                         cached: min(input, Self.integer(usage, "cached_input_tokens")))
                }
                let current = counts(total)
                let last = (info["last_token_usage"] as? Object).map(counts)
                let increment = previous.flatMap { current.delta(from: $0) } ?? last ?? current
                previous = current
                guard increment.total > 0, let timestamp = date(line["timestamp"]) else { return }
                let event = line["ordinal"].map { String(describing: $0) }
                    ?? "\(timestamp.timeIntervalSince1970):\(current.input):\(current.output)"
                let key = session + ":" + event
                if records[key] == nil {
                    records[key] = HistoryRecord(date: timestamp, provider: .codex, account: account, model: model,
                                                 effort: effort, mode: mode, client: client, tokens: increment)
                }
            default: break
            }
        }
    }

    static func savedUsage(_ message: Message, in session: Session) -> HistoryRecord? {
        guard let stats = message.stats else { return nil }
        let parts = stats.components(separatedBy: " · ")
        func amount(_ suffix: String) -> Int? {
            guard let part = parts.first(where: { $0.hasSuffix(suffix) }),
                  let value = Int(part.dropLast(suffix.count)), (0...1_000_000_000_000).contains(value) else { return nil }
            return value
        }
        let input = amount(" in")
        let output = amount(" out") ?? amount(" tokens")
        guard let output, output + (input ?? 0) > 0 else { return nil }
        let model = message.by ?? session.model
        // Older synced replies lack per-reply routing metadata. Their saved stats identify the backend.
        let looksLocal = parts.contains { $0.hasSuffix(" tok/s") }
        let looksCloud = parts.contains { $0.contains("$") }
        let provider: Provider = looksLocal ? .ollama : looksCloud ? .openrouter : model.provider
        guard provider == .ollama || provider == .openrouter else { return nil }
        let prefix = parts.first.flatMap { part in
            [" in", " out", " tokens"].contains(where: { part.hasSuffix($0) }) ? nil : part
        }
        let modelID = prefix?.replacingOccurrences(of: " on your server", with: "")
            ?? (model.provider == provider ? RemoteOllama.plain(model.id) : "Unknown")
        let account = provider == .ollama ? "Local · no login" : "OpenRouter · key unrecorded"
        return HistoryRecord(date: message.created, provider: provider, account: account, model: modelID,
                             effort: message.usageEffort?.rawValue ?? "Unknown",
                             mode: "Chat", client: "MonoClone",
                             tokens: HistoryTokens(input: input ?? 0, output: output), outputOnly: input == nil)
    }
}
