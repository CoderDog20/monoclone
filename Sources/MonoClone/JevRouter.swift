import SwiftUI

/// Optional per-message model router. TypeSafe's Jev (a hosted decision model, reached through
/// OpenRouter with the key already saved) answers three questions about the message:
/// which tier (paid, cloud, local), how hard it is, and whether it needs an uncensored model.
/// Everything after that is plain code, so the choice can be read and tested.
enum JevRouter {
    static let onKey = "jev.on"
    /// false (default): paid messages go to the subscription with more room left.
    /// true: they go to the one that has been used more, until it is full.
    static let mostUsedKey = "jev.mostUsed"

    enum Tier: String { case paid, cloud, local }

    struct Answer: Equatable {
        var tier: Tier
        /// 0 (trivial) to 3 (very hard). Can fall between levels.
        var difficulty: Double
        /// Probability that an ordinary safety-trained model would refuse.
        var uncensored: Double
    }

    struct Local: Equatable {
        var model: ModelOption
        var bytes: Int64
        var loaded: Bool
    }

    /// What can be picked right now. Paid and cloud lists run weakest first.
    struct Pool {
        var claude: [ModelOption] = []
        var codex: [ModelOption] = []
        var cloud: [ModelOption] = []
        var local: [Local] = []
        /// Percent used, nil when there is no reading.
        var claudeUsed: Double?
        var codexUsed: Double?
        var preferMostUsed = false
    }

    struct Pick: Equatable {
        var model: ModelOption
        var why: String
    }

    // MARK: Rules

    /// The tighter of the two windows decides how used a subscription is.
    static func used(_ fiveHour: UsageWindow?, _ week: UsageWindow?, now: Date = Date()) -> Double? {
        [fiveHour, week].compactMap { $0?.shownPercent(at: now) }.max()
    }

    /// nil when both subscriptions are full.
    static func paidProvider(claude: Double?, codex: Double?, preferMostUsed: Bool) -> Provider? {
        let open = [(Provider.claude, claude ?? 50), (Provider.codex, codex ?? 50)].filter { $0.1 < 99 }
        // On a tie Claude wins, because it comes first.
        return open.min { preferMostUsed ? $0.1 > $1.1 : $0.1 < $1.1 }?.0
    }

    /// Spreads difficulty 0...3 evenly over a list that runs weakest first.
    static func rung<T>(_ ladder: [T], _ difficulty: Double) -> T? {
        guard !ladder.isEmpty else { return nil }
        let position = min(max(difficulty, 0), 3) / 3 * Double(ladder.count - 1)
        return ladder[Int(position.rounded())]
    }

    static func isAbliterated(_ name: String) -> Bool {
        name.range(of: #"abliterat|uncensored|heretic|[-_:]abl([-_:.]|$)"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let families = ["haiku", "luna", "terra", "sonnet", "sol", "opus", "astra"]
    private static let strength = ["haiku": 0, "sonnet": 1, "opus": 2, "luna": 0, "terra": 1, "sol": 2, "astra": 3]

    /// Starred models of one subscription, or one model per family when nothing is starred
    /// (the lists are newest first, so the first of a family is the current one). Weakest first.
    static func ladder(_ models: [ModelOption], starred: Set<String>) -> [ModelOption] {
        func family(_ m: ModelOption) -> String? { families.first { m.id.split(separator: "-").contains(Substring($0)) } }
        var chosen = models.filter { starred.contains($0.id) }
        if chosen.isEmpty {
            var seen = Set<String>()
            chosen = models.filter { family($0).map { seen.insert($0).inserted } ?? false }
        }
        return chosen.sorted { (family($0).flatMap { strength[$0] } ?? 1) < (family($1).flatMap { strength[$0] } ?? 1) }
    }

    /// nil means the tier Jev chose has nothing to run. The caller keeps your selected model
    /// instead of moving the message to a different tier (local must never turn into cloud).
    static func pick(_ answer: Answer, from pool: Pool) -> Pick? {
        let hardness = ["easy", "moderate", "hard", "very hard"][Int(min(max(answer.difficulty, 0), 3).rounded())]
        switch answer.tier {
        case .paid:
            // A subscription with no models is treated as full, so the other one is used.
            guard let provider = paidProvider(claude: pool.claude.isEmpty ? 100 : pool.claudeUsed,
                                              codex: pool.codex.isEmpty ? 100 : pool.codexUsed,
                                              preferMostUsed: pool.preferMostUsed),
                  let model = rung(provider == .claude ? pool.claude : pool.codex, answer.difficulty) else { return nil }
            func show(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))%" } ?? "unknown" }
            return Pick(model: model, why: "paid, \(hardness), Claude \(show(pool.claudeUsed)) used, Codex \(show(pool.codexUsed)) used")
        case .cloud:
            return rung(pool.cloud, answer.difficulty).map { Pick(model: $0, why: "cloud, \(hardness)") }
        case .local:
            // Jev never sends a message to a local model any more (2026-12-09).
            // nil keeps the model you selected.
            return nil
        }
    }

    // MARK: Jev request (TypeSafe's System One format)

    static func requestBody(message: String, previous: String) -> [String: Any] {
        var state = ["latest_message": String(message.prefix(4000))]
        if !previous.isEmpty { state["previous_message"] = String(previous.prefix(800)) }
        return ["model": "jev-latest", "state": state, "questions": [
            "tier": ["type": "choice",
                     "instructions": "Which kind of AI model should answer latest_message? previous_message is context only.",
                     "criteria": [
                        "paid": "A subscription coding agent. Writing, fixing or reviewing code, multi-step work on files in a project, or careful high-stakes analysis.",
                        "cloud": "A pay-per-use hosted model. General questions, research, math or longer writing that needs real knowledge but no work on project files.",
                        "local": "A free model on the user's own computer. Casual chat, quick simple questions, short rewrites, private or personal matters, or content hosted services would refuse."
                     ]],
            "difficulty": ["type": "score",
                           "instructions": "How hard is it to answer latest_message well?",
                           "criteria": ["Trivial: a greeting, a fact or a one line change",
                                        "Moderate: a normal question or a small contained task",
                                        "Hard: needs careful reasoning or several connected steps",
                                        "Very hard: complex design, difficult debugging or a long multi-part task"]],
            "uncensored": ["type": "noul",
                           "instructions": "Would an ordinary safety-trained assistant likely refuse latest_message or water down the answer?"]
        ] as [String: Any]]
    }

    static func parse(_ json: [String: Any]) -> Answer? {
        guard let answers = json["answers"] as? [String: Any],
              let tier = ((answers["tier"] as? [String: Any])?["choice"] as? String).flatMap(Tier.init(rawValue:)),
              let difficulty = ((answers["difficulty"] as? [String: Any])?["score"] as? NSNumber)?.doubleValue else { return nil }
        let uncensored = ((answers["uncensored"] as? [String: Any])?["noul"] as? NSNumber)?.doubleValue ?? 0
        return Answer(tier: tier, difficulty: difficulty, uncensored: uncensored)
    }

    static func ask(message: String, previous: String, key: String) async throws -> Answer {
        let url = try HTTP.endpoint("https://openrouter.ai/api", "/v1/systemone", local: false)
        let json = try await HTTP.json(url, body: requestBody(message: message, previous: previous), key: key, timeout: 8, providerMessage: true)
        guard let answer = parse(json) else { throw ConnectionError.message("Jev's answer was not in the expected form.") }
        return answer
    }
}

extension Store {
    /// Gathers what can run right now. A local server that does not answer contributes nothing.
    @MainActor func jevPool() async -> JevRouter.Pool {
        var pool = JevRouter.Pool()
        pool.preferMostUsed = UserDefaults.standard.bool(forKey: JevRouter.mostUsedKey)
        // Claude uses whichever account is selected in the composer. A signed-out login is left out.
        if signIn["claude:" + accountID]?.signedIn != false {
            pool.claude = JevRouter.ladder(models.filter { $0.provider == .claude }, starred: favorites)
        }
        if signIn["codex"]?.signedIn != false {
            pool.codex = JevRouter.ladder(models.filter { $0.provider == .codex }, starred: favorites)
        }
        pool.claudeUsed = JevRouter.used(usage[UsageKey.claude(accountID, "5h")], usage[UsageKey.claude(accountID, "week")])
        pool.codexUsed = JevRouter.used(usage[UsageKey.codex("5h")], usage[UsageKey.codex("week")])

        // Starred cloud models only. Price stands in for strength; an unlisted price counts as the dearest.
        pool.cloud = models.filter { $0.provider == .openrouter && isFavorite($0) && !facts($0).makesImages }
            .sorted { (prices[$0.id]?.output ?? .infinity) < (prices[$1.id]?.output ?? .infinity) }

        // pool.local stays empty on purpose: Jev no longer routes to local models.
        return pool
    }

    /// Chooses the model for one message. `model` is nil when your own selection should be used.
    @MainActor func jevRoute(message: String, previous: String) async -> (model: ModelOption?, note: String) {
        guard let key = KeyVault.read("openrouter")?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            return (nil, "Jev skipped: no OpenRouter key saved (Settings > Cloud models)")
        }
        do {
            let answer = try await JevRouter.ask(message: message, previous: previous, key: key)
            guard let pick = JevRouter.pick(answer, from: await jevPool()) else {
                if answer.tier == .local { return (nil, "Jev chose local, but auto-routing to local models is off, so your selected model was used") }
                return (nil, "Jev chose \(answer.tier.rawValue), but nothing there can run it, so your selected model was used")
            }
            return (pick.model, "Jev: \(pick.model.name) (\(pick.why))")
        } catch {
            return (nil, "Jev skipped: " + error.localizedDescription)
        }
    }
}

/// Composer switch. Right-click for which subscription paid messages prefer.
struct JevToggle: View {
    @EnvironmentObject var store: Store
    @AppStorage(JevRouter.onKey) private var on = false
    @AppStorage(JevRouter.mostUsedKey) private var mostUsed = false
    var body: some View {
        Button {
            on.toggle()
            // Fresh usage readings, so the first paid choice is not made blind.
            if on { Task { await store.refreshUsage(provider: .codex, accountID: "codex"); await store.refreshUsage(provider: .claude, accountID: store.accountID) } }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch").font(.system(size: 11))
                Text(store.selected.map(store.routing.contains) == true ? "Choosing…" : on ? "Auto-pick on" : "Auto-pick off").font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(on ? T.text : T.dim)
            .padding(.horizontal, 8).frame(height: 27).background(RoundedRectangle(cornerRadius: 6).fill(on ? T.accent.opacity(0.22) : T.raised))
        }
        .buttonStyle(.plain)
        .help(on ? "Jev picks the model for each message. The message (and a bit of the one before) goes to OpenRouter and TypeSafe to be sorted, even when a local model answers. Incognito chats are never sent. Right-click for options."
                 : "Auto-pick is off: your selected model answers every message. Click to let Jev choose the model for each one.")
        .contextMenu {
            Picker("Paid messages go to", selection: $mostUsed) {
                Text("The subscription with more room left").tag(false)
                Text("The subscription already used more").tag(true)
            }.pickerStyle(.inline)
        }
    }
}
