import Foundation

enum Prov: String, Codable, CaseIterable {
    case claude, codex, ollama, openrouter
    var label: String { switch self { case .claude: "Claude Code"; case .codex: "Codex"; case .ollama: "Local"; case .openrouter: "Cloud" } }
}

struct ModelRef: Codable, Hashable {
    var id: String
    var name: String
    var provider: Prov
    var inPrice: Double? = nil
    var outPrice: Double? = nil
    var params: String? = nil
    var activeParams: String? = nil
    /// True when the count came from the weight files rather than the maker's own description.
    var paramsCounted: Bool? = nil
    var vision: Bool? = nil
    var thinking: Bool? = nil
    var ctx: Int? = nil
    var desc: String? = nil
    var maxOut: Int? = nil
    var inputs: [String]? = nil
    var outputs: [String]? = nil
    var tools: Bool? = nil
    var reasoning: Bool? = nil
    var created: Int? = nil
    var family: String? = nil
    var quant: String? = nil
    var bytes: Int? = nil
    var tpsMeasured: Double? = nil
    var tpsEst: Double? = nil
    /// Local models: the thinking settings it accepts (false/true, or levels such as "low"), from the server.
    var thinkingValues: [ThinkValue]? = nil
    var reasoningEfforts: [String]? = nil
    var ctxMax: Int? = nil
    var ctxFit: Int? = nil
    var ctxFitSpill: Int? = nil
    var key: String { provider.rawValue + ":" + id }
    var short: String { name.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: ":free", with: "") ?? name }
    /// "30B · 3B active", "70B", or nil. Read from the server's size when it has one, else from the model id.
    var sizeInfo: String? {
        guard provider == .ollama || provider == .openrouter else { return nil }
        let text = (id + " " + name).lowercased()
        func first(_ pattern: String) -> String? {
            guard let r = try? NSRegularExpression(pattern: pattern), let m = r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let g = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[g]).uppercased() + "B"
        }
        let active = activeParams?.uppercased() ?? first(#"(?<![a-z0-9.])a(\d+(?:\.\d+)?)b(?![a-z])"#)
        let total = params.map { $0.uppercased() } ?? first(#"(?<![a-z0-9.])(\d+(?:\.\d+)?)b(?![a-z])"#)
        guard let total else { return nil }
        if let active, active != total { return total + " · " + active.replacingOccurrences(of: "A", with: "") + " active" }
        return total
    }
    /// Tokens per second on your server: what was measured in real chats, else an estimate (marked with ~).
    var pcSpeed: (value: Double, measured: Bool)? {
        if let m = tpsMeasured { return (m, true) }
        if let e = tpsEst { return (e, false) }
        return nil
    }
    /// Estimated tokens per second if this model ran fully offline on this iPhone, or nil when it would not fit.
    /// Memory budget is about half the phone's RAM minus 1 GB for the app and context. Speed is memory bound:
    /// about 38 GB/s usable (A20 Pro leak ~100 GB/s, 0.37 efficiency like the Mac measurements) divided by the weights read per token.
    var phoneSpeed: Double? {
        guard provider == .ollama, let b = bytes, b > 0 else { return nil }
        let budget = Double(ProcessInfo.processInfo.physicalMemory) * 0.5 - 1e9
        guard Double(b) <= budget else { return nil }
        var read = Double(b) / 1e9
        if let t = totalB, let a = activeB, t > 0 { read *= min(1, 0.1 + 0.9 * a / t) }
        return 38 / read * (activeB != nil ? 0.6 : 1)
    }
    /// "64K" style label for a token count.
    static func ctxText(_ n: Int) -> String { n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : "\(n / 1024)K" }
    /// Largest context that fits on your server's GPUs (nil when the weights alone do not fit).
    static let sonnet = ModelRef(id: "sonnet", name: "Claude Sonnet", provider: .claude)
}

struct Activity: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var detail: String
    var status: String
    /// How much of the reply (Unicode scalars) was written when this call started. nil in older chats.
    var at: Int? = nil
    init(id: String, title: String, detail: String = "", status: String = "running", at: Int? = nil) { self.id = id; self.title = title; self.detail = detail; self.status = status; self.at = at }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); title = (try? c.decode(String.self, forKey: .title)) ?? ""
        detail = (try? c.decode(String.self, forKey: .detail)) ?? ""; status = (try? c.decode(String.self, forKey: .status)) ?? "completed"
        at = try? c.decode(Int.self, forKey: .at)
    }
    enum K: String, CodingKey { case id, title, detail, status, at }
}

/// A reply in the order it happened: words, then the calls made after them, and so on.
enum ReplyPart: Equatable {
    case words(String), tools([Activity])

    static func split(_ text: String, _ activities: [Activity]) -> [ReplyPart] {
        let scalars = text.unicodeScalars
        var parts: [ReplyPart] = [], tools: [Activity] = [], from = scalars.startIndex
        for activity in activities {
            var cut = scalars.index(scalars.startIndex, offsetBy: activity.at ?? 0, limitedBy: scalars.endIndex) ?? scalars.endIndex
            // Never break a line in two.
            if cut > scalars.startIndex, cut < scalars.endIndex, scalars[scalars.index(before: cut)] != "\n" {
                cut = scalars[cut...].firstIndex(of: "\n") ?? scalars.endIndex
            }
            if cut > from {
                let words = String(text[from..<cut]).trimmingCharacters(in: .newlines)
                from = cut
                if !words.isEmpty {
                    if !tools.isEmpty { parts.append(.tools(tools)); tools = [] }
                    parts.append(.words(words))
                }
            }
            tools.append(activity)
        }
        let rest = String(text[from...]).trimmingCharacters(in: .newlines)
        if !tools.isEmpty { parts.append(.tools(tools)) }
        if !rest.isEmpty { parts.append(.words(rest)) }
        return parts
    }
}

struct Msg: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString.lowercased()
    var role: String
    var text: String
    var created: Int = Int(Date().timeIntervalSince1970 * 1000)
    var done: Bool = true
    var activities: [Activity] = []
    var stats: String? = nil
    var capability: String? = nil
    var thinking: String? = nil
    /// Which model the Mac's router picked; kept so a save from the phone does not erase it.
    var route: String? = nil
    /// The system prompt the model was given with this message (shown folded above it).
    var systemPrompt: String? = nil
    /// Commands still running after the answer was finished.
    var background: Int? = nil
    /// A question the reply ended with; the chat box offers it until it is answered or skipped (same on every device).
    var ask: AskQ? = nil
    var continuation: SubscriptionContinuation? = nil
    /// The effort the Mac used for this reply; kept so a save from the phone does not erase it.
    var usageEffort: String? = nil
    var isUser: Bool { role == "user" }
    init(role: String, text: String, done: Bool = true) { self.role = role; self.text = text; self.done = done }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString.lowercased()
        role = (try? c.decode(String.self, forKey: .role)) ?? "agent"; text = (try? c.decode(String.self, forKey: .text)) ?? ""
        created = (try? c.decode(Int.self, forKey: .created)) ?? 0; done = (try? c.decode(Bool.self, forKey: .done)) ?? true
        capability = try? c.decode(String.self, forKey: .capability)
        activities = (try? c.decode([Activity].self, forKey: .activities)) ?? []; stats = try? c.decode(String.self, forKey: .stats); thinking = try? c.decode(String.self, forKey: .thinking)
        route = try? c.decode(String.self, forKey: .route)
        background = try? c.decode(Int.self, forKey: .background)
        systemPrompt = try? c.decode(String.self, forKey: .systemPrompt)
        ask = try? c.decode(AskQ.self, forKey: .ask)
        continuation = try? c.decode(SubscriptionContinuation.self, forKey: .continuation)
        usageEffort = try? c.decode(String.self, forKey: .usageEffort)
    }
    enum K: String, CodingKey { case id, role, text, created, done, activities, stats, capability, thinking, route, background, systemPrompt, ask, usageEffort, continuation }
}

struct SubscriptionContinuation: Codable, Equatable {
    var provider: String
    var tried: [String]
    /// The model of the same strength on the next subscription, and what to call that subscription.
    var model: ModelRef? = nil
    var label: String? = nil
    var name: String {
        let who = label ?? (provider == "codex" ? "Codex" : "Claude")
        return model.map { who + " (" + $0.name + ")" } ?? who
    }
}

/// A question from the model (same JSON as AskQuestion on the Mac and extras.extract_ask on the server).
struct AskQ: Codable, Equatable {
    var question: String
    var options: [String] = []
    var closed: Bool? = nil

    private static let open = "<ask>", close = "</ask>"
    /// The words without question blocks, including one still being written, so it never flashes on screen.
    static func strip(_ text: String) -> String {
        guard text.contains("<") else { return text }
        var out = text
        while let start = out.range(of: open), let end = out.range(of: close, range: start.upperBound..<out.endIndex) { out.removeSubrange(start.lowerBound..<end.upperBound) }
        if let start = out.range(of: open) { out.removeSubrange(start.lowerBound..<out.endIndex) }
        for length in stride(from: open.count - 1, through: 1, by: -1) where out.hasSuffix(String(open.prefix(length))) { out.removeLast(length); break }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct Chat: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString.lowercased()
    var title: String = "New session"
    var folder: String = ""
    var model: ModelRef = .sonnet
    var created: Int = Int(Date().timeIntervalSince1970 * 1000)
    var updated: Int = Int(Date().timeIntervalSince1970 * 1000)
    var messages: [Msg] = []
    var archived: Bool = false
    var working: Bool = false
    var incognito: Bool = false
    var agentSessionID: String? = nil
    var agentProvider: String? = nil
    /// The project this chat belongs to (`Project.id`), if any.
    var projectId: String? = nil
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id)
        title = (try? c.decode(String.self, forKey: .title)) ?? "Chat"; folder = (try? c.decode(String.self, forKey: .folder)) ?? ""
        model = (try? c.decode(ModelRef.self, forKey: .model)) ?? .sonnet
        created = (try? c.decode(Int.self, forKey: .created)) ?? 0; updated = (try? c.decode(Int.self, forKey: .updated)) ?? 0
        messages = (try? c.decode([Msg].self, forKey: .messages)) ?? []; archived = (try? c.decode(Bool.self, forKey: .archived)) ?? false
        working = (try? c.decode(Bool.self, forKey: .working)) ?? false; incognito = (try? c.decode(Bool.self, forKey: .incognito)) ?? false
        agentSessionID = try? c.decode(String.self, forKey: .agentSessionID); agentProvider = try? c.decode(String.self, forKey: .agentProvider)
        projectId = try? c.decode(String.self, forKey: .projectId)
    }
    enum K: String, CodingKey { case id, title, folder, model, created, updated, messages, archived, working, incognito, agentSessionID, agentProvider, projectId }
}

struct ChatMeta: Decodable { var id: String; var updated: Int; var deleted: Bool?; var working: Bool? }
struct MetaList: Decodable { var sessions: [ChatMeta]; var now: Int }

struct Prefs: Codable, Equatable {
    var enabled: [String] = []; var favorites: [String] = []; var folders: [String] = []; var prompts = Prompts(); var projects: [Project] = []
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        enabled = (try? c.decode([String].self, forKey: .enabled)) ?? []; favorites = (try? c.decode([String].self, forKey: .favorites)) ?? []
        folders = (try? c.decode([String].self, forKey: .folders)) ?? []; prompts = (try? c.decode(Prompts.self, forKey: .prompts)) ?? Prompts()
        projects = (try? c.decode([Project].self, forKey: .projects)) ?? []
    }
    enum K: String, CodingKey { case enabled, favorites, folders, prompts, projects }
}

struct Catalog: Codable, Equatable {
    var claude: [ModelRef] = []; var codex: [ModelRef] = []; var ollama: [ModelRef] = []; var openrouter: [ModelRef] = []
    var codexLevels: [String] = ["low", "medium", "high", "xhigh"]; var openrouterKey = false
    var planMode = false; var webSearch = false
    var all: [ModelRef] { claude + codex + ollama + openrouter }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        claude = (try? c.decode([ModelRef].self, forKey: .claude)) ?? []; codex = (try? c.decode([ModelRef].self, forKey: .codex)) ?? []
        ollama = (try? c.decode([ModelRef].self, forKey: .ollama)) ?? []; openrouter = (try? c.decode([ModelRef].self, forKey: .openrouter)) ?? []
        codexLevels = (try? c.decode([String].self, forKey: .codexLevels)) ?? codexLevels; openrouterKey = (try? c.decode(Bool.self, forKey: .openrouterKey)) ?? false
        planMode = (try? c.decode(Bool.self, forKey: .planMode)) ?? false
        webSearch = (try? c.decode(Bool.self, forKey: .webSearch)) ?? false
    }
    enum K: String, CodingKey { case claude, codex, ollama, openrouter, codexLevels, openrouterKey, planMode, webSearch }
}

/// One thinking setting a local model accepts: on/off or a named level.
enum ThinkValue: Codable, Hashable {
    case on(Bool), level(String)
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .on(b) } else { self = .level((try? c.decode(String.self)) ?? "") }
    }
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); switch self { case .on(let b): try c.encode(b); case .level(let s): try c.encode(s) } }
}

struct UsageWin: Codable, Equatable { var percent: Double; var resetsAt: Int }
typealias Usage = [String: [String: UsageWin]]
/// A Claude login only the Mac can read (for example the father profile), pushed to your server by the Mac.
struct AccountUsage: Decodable, Identifiable, Equatable {
    var id: String; var label: String; var five: UsageWin?; var week: UsageWin?
    enum K: String, CodingKey { case id, label, five = "5h", week }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(String.self, forKey: .id); label = (try? c.decode(String.self, forKey: .label)) ?? id
        five = try? c.decode(UsageWin.self, forKey: .five); week = try? c.decode(UsageWin.self, forKey: .week)
    }
}
struct AccountUsageList: Decodable { var accounts: [AccountUsage] }

struct SlashItem: Decodable, Identifiable { var name: String; var description: String; var provider: String?; var id: String { (provider ?? "claude") + ":" + name } }

enum Perm: String, CaseIterable {
    case readOnly, supervised, autoEdits, auto, full
    var title: String { switch self { case .readOnly: "Read-only"; case .supervised: "Deny unapproved tools"; case .autoEdits: "Auto-accept edits"; case .auto: "Auto"; case .full: "Full access" } }
    var icon: String { switch self { case .readOnly: "lock"; case .supervised: "hand.raised"; case .autoEdits: "square.and.pencil"; case .auto: "wand.and.stars"; case .full: "exclamationmark.shield" } }
    /// Same wording as the Mac's permission menu.
    var detail: String { switch self { case .readOnly: "Inspect without changing files."; case .supervised: "Claude and Codex refuse gated tools. Local and cloud models ask before each file write."
        case .autoEdits: "Auto-approve edits in the project. Claude refuses other gated actions."
        case .auto: "Edits without prompts and can deploy with scripts/queue-update.sh. Local and cloud models can also open pages and files."
        case .full: "Anything without prompts, including commands. Local and cloud models can do all your account can." } }
}

enum EffortName {
    static func label(_ s: String) -> String { ["low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra High", "max": "Max", "ultra": "Ultra", "persistent": "waste tokens"][s] ?? s.capitalized }
    static func levels(for p: Prov, codex: [String]) -> [String] {
        switch p { case .claude: ["low", "medium", "high", "xhigh", "max"]; case .codex: codex; case .openrouter: ["low", "medium", "high"]; case .ollama: [] }
    }
}

struct MirrorFolder: Decodable, Hashable { var name: String; var path: String; var root: String }
struct FolderList: Decodable { var mirrors: [MirrorFolder] }

struct Credits: Codable, Equatable {
    var left: Double; var total: Double; var used: Double
    init(left: Double, total: Double, used: Double) { self.left = left; self.total = total; self.used = used }
    /// The server sends only left and total; "used" is worked out, so a missing field no longer drops the balance.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        left = try c.decode(Double.self, forKey: .left); total = (try? c.decode(Double.self, forKey: .total)) ?? left
        used = (try? c.decode(Double.self, forKey: .used)) ?? max(0, total - left)
    }
    enum K: String, CodingKey { case left, total, used }
}
