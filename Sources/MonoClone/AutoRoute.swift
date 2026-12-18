import Foundation

/// Internal routing keeps a project lead chat going when a subscription runs out.
///
/// The subscriptions are the user's enabled Claude Code and Codex accounts. Each has a
/// 5-hour and a weekly window. A source counts as used up when either window is full.
/// The least used source goes first and is then used until it is used up (no hopping back and forth,
/// which would restart the CLI conversation every time). Codex gets a small penalty so the Claude
/// logins are preferred when the numbers are close. Only when all of them are used up does it offer
/// a cloud model, and never one priced above Qwen4 Max.
enum AutoRoute {
    struct Source: Hashable, Codable {
        var provider: Provider   // .claude or .codex
        var account: String      // account id; "codex" for the default Codex account
        static let codex = Source(provider: .codex, account: "codex")
        static func claude(_ account: String) -> Source { Source(provider: .claude, account: account) }
        static func login(_ account: AccountProfile) -> Source { Source(provider: account.kind, account: account.id) }
        /// Same spelling as the footer bars and `Store.signIn` (see `AccountProfile.loginKey`).
        var key: String { provider == .codex && account == "codex" ? "codex" : provider.slug + ":" + account }
        var fiveHourKey: String { provider == .codex && account == "codex" ? UsageKey.codex("5h") : provider.slug + ":" + account + ":5h" }
        var weekKey: String { provider == .codex && account == "codex" ? UsageKey.codex("week") : provider.slug + ":" + account + ":week" }
    }

    /// Where one message goes. `source` is nil for the cloud fallback.
    struct Decision {
        var model: ModelOption
        var account: String?
        var source: Source?
    }

    /// A window at or above this share is treated as full.
    static let exhaustedAt = 99.0
    /// Added to Codex's rank, in percentage points. Slight on purpose.
    static let codexBias = 10.0
    /// Rank for a source nothing has been read for yet: neither first nor last.
    static let unknownLoad = 50.0

    /// The price ceiling for the cloud fallback is this model's own price.
    static let capModelID = "qwen/qwen4-max"
    static let capModelName = "Qwen: Qwen4 Max"

    // MARK: Usage

    /// The fullest window of the source, 0...100, or nil when nothing has been read.
    static func peak(_ source: Source, usage: [String: UsageWindow], now: Date = Date()) -> Double? {
        [usage[source.fiveHourKey], usage[source.weekKey]].compactMap { $0?.shownPercent(at: now) }.max()
    }

    /// Lower is better. Both windows count: the fullest one decides, the other breaks ties.
    static func rank(_ source: Source, usage: [String: UsageWindow], now: Date = Date()) -> Double {
        let values = [usage[source.fiveHourKey], usage[source.weekKey]].compactMap { $0?.shownPercent(at: now) }.sorted(by: >)
        let load = values.first.map { $0 + 0.2 * (values.count > 1 ? values[1] : 0) } ?? unknownLoad
        return load + (source.provider == .codex ? codexBias : 0)
    }

    static func isExhausted(_ source: Source, usage: [String: UsageWindow], blocked: [String: Date] = [:], now: Date = Date()) -> Bool {
        if let until = blocked[source.key], until > now { return true }
        return (peak(source, usage: usage, now: now) ?? 0) >= exhaustedAt
    }

    /// The source to use now, or nil when every one is used up. `sticky` is the one used last:
    /// it stays until it is used up.
    static func pick(from sources: [Source], usage: [String: UsageWindow], blocked: [String: Date] = [:], sticky: Source? = nil, now: Date = Date()) -> Source? {
        let open = sources.filter { !isExhausted($0, usage: usage, blocked: blocked, now: now) }
        if let sticky, open.contains(sticky) { return sticky }
        // Ties go to the earlier source in the list.
        return open.enumerated().min { a, b in
            let ra = rank(a.element, usage: usage, now: now), rb = rank(b.element, usage: usage, now: now)
            return ra == rb ? a.offset < b.offset : ra < rb
        }?.element
    }

    /// When a source that just reported a limit is worth trying again: the last reset of its nearly full windows
    /// if that is known, otherwise half an hour.
    static func blockedUntil(_ source: Source, usage: [String: UsageWindow], now: Date = Date()) -> Date {
        let full = [usage[source.fiveHourKey], usage[source.weekKey]].compactMap { $0 }
            .filter { !$0.isReset(at: now) && $0.shownPercent(at: now) >= 90 }
            .map(\.resetsAt)
        return full.max() ?? now.addingTimeInterval(30 * 60)
    }

    struct Limit {
        var message: String
        var resetsAt: Date? = nil

        init?(diagnostic: String, now: Date = Date()) {
            let pattern = #"(?i)(?:you(?:['’]ve| have) hit your (?:5-hour|weekly|usage) limit|you(?:['’]ve| have) reached your (?:5-hour|weekly|usage) limit|(?:5-hour|weekly|usage) limit reached|rate[ _]limit(?:ed| exceeded| reached)|usage_limit_reached|out of extra usage|(?:insufficient|exceeded your current) quota)"#
            guard let line = diagnostic.split(whereSeparator: \.isNewline).first(where: {
                $0.range(of: pattern, options: .regularExpression) != nil
            }) else { return nil }
            message = String(line).trimmingCharacters(in: .whitespaces)
            if let range = message.range(of: #"(?i)\bresets\s+([^()]+)\s*\(([^()]+)\)"#, options: .regularExpression) {
                let parts = message[range].dropFirst("resets".count).split(separator: "(", maxSplits: 1)
                if parts.count == 2 {
                    resetsAt = UsageReader.parseReset(String(parts[0]), zone: String(parts[1].dropLast()), now: now)
                        .flatMap { $0 > now ? $0 : nil }
                }
            }
        }

        init(message: String, resetsAt: Date?) {
            self.message = message
            self.resetsAt = resetsAt
        }
    }

    static func looksRateLimited(_ text: String) -> Bool { Limit(diagnostic: text) != nil }

    // MARK: Cloud fallback

    /// Prices in a saved or fetched OpenRouter catalog (`/api/v1/models`), as dollars per million tokens.
    static func price(inCatalog data: Data, id: String) -> ModelPrice? {
        guard let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]],
              let entry = list.first(where: { $0["id"] as? String == id }),
              let pricing = entry["pricing"] as? [String: Any],
              let input = Double(pricing["prompt"] as? String ?? ""), let output = Double(pricing["completion"] as? String ?? "") else { return nil }
        // The catalog gives dollars per token; avoid 1.4249999999999998.
        func perMillion(_ value: Double) -> Double { (value * 1_000_000 * 10_000).rounded() / 10_000 }
        return ModelPrice(input: perMillion(input), output: perMillion(output))
    }

    static func withinCap(_ price: ModelPrice, cap: ModelPrice) -> Bool {
        price.input <= cap.input + 1e-9 && price.output <= cap.output + 1e-9
    }

    /// The chat's own cloud model if it is inside the cap, otherwise the capping model itself.
    static func cloudChoice(current: ModelOption, prices: [String: ModelPrice], cap: ModelPrice) -> ModelOption {
        if current.provider == .openrouter, let price = prices[current.id], withinCap(price, cap: cap) { return current }
        return ModelOption(id: capModelID, name: capModelName, provider: .openrouter)
    }
}
