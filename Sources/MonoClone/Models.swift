import SwiftUI

enum Provider: String, CaseIterable, Codable {
    case claude = "Claude Code", codex = "Codex", ollama = "Local · Ollama", openrouter = "Cloud · OpenRouter"
    /// Antigravity CLI (`agy`) and user-defined command line tools run through the same Runner path (see ProviderConfig.swift).
    case antigravity = "Antigravity", custom = "Custom CLI"
    /// Providers that run as a command line program signed in to an account.
    var isCLI: Bool { self == .claude || self == .codex || self == .antigravity || self == .custom }
    /// Short lowercase name used in storage keys.
    var slug: String {
        switch self { case .claude: "claude"; case .codex: "codex"; case .ollama: "ollama"; case .openrouter: "openrouter"; case .antigravity: "antigravity"; case .custom: "custom" }
    }
}
enum Effort: String, CaseIterable, Codable { case low = "Low", medium = "Medium", high = "High", xhigh = "Extra High", max = "Max", ultra = "Ultra", persistent = "Persistent", ultracode = "Ultracode", ultrathink = "Ultrathink" }
extension Effort {
    var label: String { self == .persistent ? "waste tokens" : rawValue }

    /// Maps a Codex CLI reasoning level string. Unknown levels (for example "minimal" or
    /// newer names) return nil rather than being relabeled as a different effort.
    init?(codexLevel: String) {
        switch codexLevel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "low": self = .low
        case "medium": self = .medium
        case "high": self = .high
        case "xhigh": self = .xhigh
        case "max": self = .max
        case "ultra": self = .ultra
        case "persistent": self = .persistent
        default: return nil
        }
    }

    /// Efforts offered in the composer. Ultracode/Ultrathink are not offered because the
    /// CLIs have no distinct mode for them (they used to be silently sent as "high").
    static func menu(for provider: Provider, cachedCodexLevels: [String] = []) -> [Effort] {
        switch provider {
        case .codex:
            let cached = cachedCodexLevels.compactMap(Effort.init(codexLevel:)).filter { $0 != .persistent }
            return cached.isEmpty ? [.low, .medium, .high, .xhigh] : cached
        case .claude: return [.low, .medium, .high, .xhigh, .max]
        case .openrouter: return [.low, .medium, .high]
        case .antigravity: return [.low, .medium, .high, .xhigh, .max]
        case .ollama, .custom: return []
        }
    }
}

enum Permission: String, CaseIterable, Codable {
    case readOnly = "Read-only", supervised = "Deny unapproved tools", autoEdits = "Auto-accept edits", auto = "Auto", full = "Full access"
    /// Auto lets Claude run the queued-deploy script (it installs only when your server is idle). deploy.sh stays gated.
    static let deployAllowRules = ["--allowedTools", "Bash(scripts/queue-update.sh:*)", "Bash(./scripts/queue-update.sh:*)", "Bash(bash scripts/queue-update.sh:*)"]
    var icon: String {
        switch self {
        case .readOnly: "lock"
        case .supervised: "lock"
        case .autoEdits: "square.and.pencil"
        case .auto: "wand.and.stars"
        case .full: "exclamationmark.shield"
        }
    }
    /// One-line explanation shown under each option in the permission menu. Wording follows
    /// what CLICommand actually passes to the CLIs, not the reference app's semantics.
    var detail: String {
        switch self {
        case .readOnly: "Inspect without changing files."
        case .supervised: "Claude and Codex refuse gated tools. Local and cloud models ask before each file write."
        case .autoEdits: "Auto-approve edits in the project. Claude refuses other gated actions."
        case .auto: "Edits without prompts and can deploy with scripts/queue-update.sh. Local and cloud models can also open pages and files."
        case .full: "Anything without prompts, including commands. Local and cloud models can do all your account can."
        }
    }
}

struct ModelOption: Identifiable, Hashable, Codable {
    let id: String, name: String, provider: Provider
    static let all: [ModelOption] = [
        .init(id: "claude-opus-5-5", name: "Claude Opus 5.5", provider: .claude),
        .init(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", provider: .claude),
        .init(id: "claude-haiku-5-5", name: "Claude Haiku 5.5", provider: .claude),
        .init(id: "claude-opus-4-7", name: "Claude Opus 4.7", provider: .claude),
        .init(id: "claude-opus-4-6", name: "Claude Opus 4.6", provider: .claude),
        .init(id: "claude-opus-4-5", name: "Claude Opus 4.5", provider: .claude),
        .init(id: "claude-sonnet-4-6", name: "Claude Sonnet 4.6", provider: .claude),
        .init(id: "claude-haiku-4-5", name: "Claude Haiku 4.5", provider: .claude),
    ]
    /// Picked when nothing else has been chosen yet.
    static let fallback = all.first { $0.id == "claude-sonnet-5-5" } ?? all[0]
}

struct AgentActivity: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var detail: String
    /// Actual tool lifecycle: running, completed, or failed.
    var status: String
    /// How much of the reply (Unicode scalars) was written when this call started. nil in older chats.
    var at: Int? = nil
}

/// A reply in the order it happened: words, then the calls made after them, and so on.
enum ReplyPart: Equatable {
    case words(String), tools([AgentActivity])

    static func split(_ text: String, _ activities: [AgentActivity]) -> [ReplyPart] {
        let scalars = text.unicodeScalars
        var parts: [ReplyPart] = [], tools: [AgentActivity] = [], from = scalars.startIndex
        func addWords(upTo end: String.Index) {
            let words = String(text[from..<end]).trimmingCharacters(in: .newlines)
            from = end
            guard !words.isEmpty else { return }
            if !tools.isEmpty { parts.append(.tools(tools)); tools = [] }
            parts.append(.words(words))
        }
        for activity in activities {
            var cut = scalars.index(scalars.startIndex, offsetBy: activity.at ?? 0, limitedBy: scalars.endIndex) ?? scalars.endIndex
            // Never break a line in two.
            if cut > scalars.startIndex, cut < scalars.endIndex, scalars[scalars.index(before: cut)] != "\n" {
                cut = scalars[cut...].firstIndex(of: "\n") ?? scalars.endIndex
            }
            if cut > from { addWords(upTo: cut) }
            tools.append(activity)
        }
        // Words written after the last call.
        let rest = String(text[from...]).trimmingCharacters(in: .newlines)
        if !tools.isEmpty { parts.append(.tools(tools)) }
        if !rest.isEmpty { parts.append(.words(rest)) }
        return parts
    }
}

struct Message: Identifiable, Codable, Equatable {
    enum Role: String, Codable { case user, agent }
    var id = UUID()
    let role: Role
    var text: String
    var systemPrompt: String? = nil
    var attachments: [URL] = []
    var done = true
    var created = Date()
    var activities: [AgentActivity]?
    /// The model's reasoning, when it shares it.
    var thinking: String?
    /// Local model token counts and speed reported by Ollama (nil for other providers).
    var stats: String?
    var usageEffort: Effort?
    /// Seconds from sending to the finished answer (kept on this Mac only).
    var took: Double?
    /// How far the login's 5-hour usage reading rose while a subscription answer ran, in percentage points (this Mac only).
    var fivePercent: Double?
    /// The model that actually wrote this reply, fixed when it was sent. Older replies have none and show the chat's model.
    var by: ModelOption?
    var requestedPermission: Permission?
    var capability: String?
    /// A question the model ended this reply with (shown as a popup when it arrived).
    var ask: AskQuestion?
    /// Commands still running after the answer was finished.
    var background: Int?
    /// The answer is written, though something it started is still going.
    var answeredWithCommandsRunning: Bool { !done && (background ?? 0) > 0 }
    var backgroundNote: String { "\(background ?? 0) command\((background ?? 0) == 1 ? "" : "s") still running" }
}

struct Session: Identifiable, Codable {
    var id = UUID()
    var title = "New session"
    var project = "project"
    var folder: String
    var model: ModelOption
    var created = Date()
    var messages: [Message] = []
    var working = false
    var accountID: String?
    var agentSessionID: String?
    var agentProvider: Provider?
    var agentAccountID: String?
    var agentPermission: Permission?
    var archived: Bool?
    /// Incognito sessions are never written to disk and disappear when the app quits.
    var incognito: Bool?
    /// A throwaway chat behind a /btw side question: never listed, never saved.
    var side: Bool?
    /// Where an imported chat came from (for example "monocode:<id>"), so importing twice does not duplicate it.
    var importedFrom: String?
    /// The project this chat belongs to (a `Project.id`), or nil when it is in none.
    var projectID: String?
    /// Persistent mode: keep sending follow-up turns until the user says finish.
    var persistent: Bool?
    /// Permission chosen for a project lead chat. nil means full access, the lead default.
    var leadPermission: Permission?
    /// "server" when your server serves this chat (it was started there). Such a chat is never run on this Mac. nil for old data and Mac chats.
    var servedBy: String?
    /// When the chat was last written in; the sidebar is ordered by this.
    var touched: Date { messages.last?.created ?? created }

    /// Adds or updates a tool call. A call that finishes after a queued message split the reply stays where it began.
    mutating func record(_ activity: AgentActivity) {
        guard let last = messages.indices.last else { return }
        let has = { (m: Message) in m.activities?.contains { $0.id == activity.id } == true }
        // Codex reuses ids between turns, so an older reply only counts while its call is still running.
        let index = has(messages[last]) ? last : messages.lastIndex { m in
            m.activities?.contains { $0.id == activity.id && $0.status == "running" } == true } ?? last
        var calls = messages[index].activities ?? [], new = activity
        if let existing = calls.firstIndex(where: { $0.id == new.id }) { new.at = calls[existing].at; calls[existing] = new }
        else { new.at = messages[index].text.unicodeScalars.count; calls.append(new) }
        messages[index].activities = calls
    }
}

func ageString(_ d: Date) -> String {
    let s = Int(Date().timeIntervalSince(d))
    if s < 60 { return "now" }
    if s < 3600 { return "\(s / 60)m" }
    if s < 86400 { return "\(s / 3600)h \((s % 3600) / 60)m" }
    return "\(s / 86400)d"
}

/// One sign-in a user can chat through: any number per provider kind. Defaults and editing live in ProviderConfig.swift.
struct AccountProfile: Identifiable, Codable, Hashable {
    var id: String
    var name: String
    /// CLAUDE_CONFIG_DIR / CODEX_HOME (or the provider's own variable). nil uses the CLI's normal login.
    var configDirectory: String?
    /// Which CLI this account signs in to: .claude, .codex, .antigravity or .custom.
    var kind: Provider = .claude
    /// For .antigravity and .custom: the id of the CLIProviderSpec it runs.
    var cliID: String?
    /// Accent colour as RRGGBB, or nil for the default of its position.
    var colorHex: String?
    var enabled = true

    init(id: String, name: String, configDirectory: String? = nil, kind: Provider = .claude, cliID: String? = nil, colorHex: String? = nil, enabled: Bool = true) {
        self.id = id; self.name = name; self.configDirectory = configDirectory; self.kind = kind
        self.cliID = cliID; self.colorHex = colorHex; self.enabled = enabled
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        configDirectory = try c.decodeIfPresent(String.self, forKey: .configDirectory)
        kind = try c.decodeIfPresent(Provider.self, forKey: .kind) ?? .claude
        cliID = try c.decodeIfPresent(String.self, forKey: .cliID)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
    /// First run: one Claude Code login and one Codex login.
    static var defaults: [AccountProfile] {
        [AccountProfile(id: "existing", name: "Claude Code", kind: .claude), AccountProfile(id: "codex", name: "Codex", kind: .codex)]
    }
}

struct SavedWorkspace: Codable {
    var sessions: [Session]
    var selected: UUID?
    var folder: String
    var accounts: [AccountProfile]
    /// Older saved files have no projects.
    var projects: [Project]?
}

/// US dollars per million tokens, as listed by OpenRouter.
struct ModelPrice: Codable, Equatable {
    var input: Double
    var output: Double
    static func format(_ value: Double) -> String {
        if value <= 0 { return "free" }
        if value >= 10 { return String(format: "$%.0f", value) }
        if value >= 0.1 { return String(format: "$%.2f", value) }
        return String(format: "$%.3f", value)
    }
    var inText: String { Self.format(input) }
    var outText: String { Self.format(output) }
}

/// Whether a CLI login is active, from its read-only status command.
struct SignInState: Codable, Equatable {
    var signedIn: Bool
    var detail: String
    var checked: Date
    /// Account email reported by `claude auth status` (nil for Codex or older saved results).
    var email: String? = nil
}

/// Elapsed time stays readable after the first minute.
enum ElapsedTime {
    static func text(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total < 60 ? "\(total)s" : "\(total / 60)m \(total % 60)s"
    }
}
