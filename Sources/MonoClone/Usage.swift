import SwiftUI

/// One rate-limit window (for example Claude's 5-hour window). `percent` is 0...100.
/// Values come only from what the CLIs already report; nothing is estimated.
struct UsageWindow: Codable, Equatable {
    var percent: Double
    var resetsAt: Date

    /// Once the reset time has passed, the window is empty again even if no new reading arrived.
    func isReset(at now: Date = Date()) -> Bool { now >= resetsAt }
    func shownPercent(at now: Date = Date()) -> Double { isReset(at: now) ? 0 : min(max(percent, 0), 100) }
}

enum UsageKey {
    static func claude(_ account: String, _ window: String) -> String { "claude:\(account):\(window)" }
    static func codex(_ window: String) -> String { "codex:\(window)" }
}

enum UsageFormat {
    /// "4h 24m", "4d 14h", "12m", "<1m".
    static func remaining(until date: Date, now: Date = Date()) -> String {
        let seconds = Int(date.timeIntervalSince(now))
        if seconds <= 0 { return "reset" }
        let minutes = seconds / 60, hours = minutes / 60, days = hours / 24
        if days > 0 { return "\(days)d \(hours % 24)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "<1m"
    }
}

/// Reads rate-limit readings. Each function is called only when a prompt finishes (and once at
/// launch for Codex), so there is no polling and no network request.
enum UsageReader {
    /// Claude Code's stream-json `rate_limit_event`. Window names: "5h" and "week".
    static func claudeWindows(_ json: [String: Any]) -> [String: UsageWindow] {
        guard let info = json["rate_limit_info"] as? [String: Any],
              let windows = info["unifiedWindows"] as? [String: Any] else { return [:] }
        var result: [String: UsageWindow] = [:]
        for (source, name) in [("five_hour", "5h"), ("seven_day", "week")] {
            guard let entry = windows[source] as? [String: Any],
                  let utilization = (entry["utilization"] as? NSNumber)?.doubleValue,
                  let reset = (entry["resetsAt"] as? NSNumber)?.doubleValue else { continue }
            // Claude reports 0...1.
            result[name] = UsageWindow(percent: utilization <= 1 ? utilization * 100 : utilization,
                                       resetsAt: Date(timeIntervalSince1970: reset))
        }
        return result
    }

    /// Parses `claude -p /cost` output such as
    /// `Current session: 83% used · resets Dec 5 at 10:29pm (America/Los_Angeles)` and
    /// `Current week (all models): 37% used · resets Dec 7 at 7:59am (America/Los_Angeles)`.
    static func parseClaudeCost(_ text: String, now: Date = Date()) -> [String: UsageWindow] {
        var result: [String: UsageWindow] = [:]
        for (label, name) in [("Current session", "5h"), ("Current week (all models)", "week")] {
            guard let line = text.components(separatedBy: "\n").first(where: { $0.contains(label) }),
                  let regex = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)%\s*used.*?resets\s+(.+?)\s*\(([^)]+)\)"#),
                  let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                  let percentRange = Range(match.range(at: 1), in: line), let resetRange = Range(match.range(at: 2), in: line),
                  let zoneRange = Range(match.range(at: 3), in: line),
                  let percent = Double(line[percentRange]),
                  let reset = parseReset(String(line[resetRange]), zone: String(line[zoneRange]), now: now) else { continue }
            result[name] = UsageWindow(percent: percent, resetsAt: reset)
        }
        return result
    }

    /// "Dec 5 at 10:29pm", "10:29pm" or "7pm" in the given time zone, as the next such moment.
    static func parseReset(_ text: String, zone: String, now: Date) -> Date? {
        guard let timeZone = TimeZone(identifier: zone) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = timeZone; formatter.defaultDate = now
        for (format, hasDate) in [("MMM d 'at' h:mma", true), ("MMM d 'at' ha", true), ("MMM d, h:mma", true), ("h:mma", false), ("ha", false)] {
            formatter.dateFormat = format
            guard var date = formatter.date(from: text.trimmingCharacters(in: .whitespaces)) else { continue }
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timeZone
            if date < now.addingTimeInterval(-6 * 3600) { date = calendar.date(byAdding: hasDate ? .year : .day, value: 1, to: date) ?? date }
            return date
        }
        return nil
    }

    static var codexSessionsRoot: URL {
        let base = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: NSHomeDirectory() + "/.codex")
        return base.appendingPathComponent("sessions")
    }

    /// Parses a Codex session log line holding `rate_limits` (primary = 5h, secondary = week).
    static func codexWindows(_ json: [String: Any]) -> [String: UsageWindow] {
        let payload = json["payload"] as? [String: Any]
        guard let limits = payload?["rate_limits"] as? [String: Any] else { return [:] }
        var result: [String: UsageWindow] = [:]
        for key in ["primary", "secondary"] {
            guard let entry = limits[key] as? [String: Any],
                  let used = (entry["used_percent"] as? NSNumber)?.doubleValue,
                  let reset = (entry["resets_at"] as? NSNumber)?.doubleValue else { continue }
            let minutes = (entry["window_minutes"] as? NSNumber)?.doubleValue ?? (key == "primary" ? 300 : 10080)
            result[minutes <= 600 ? "5h" : "week"] = UsageWindow(percent: used, resetsAt: Date(timeIntervalSince1970: reset))
        }
        return result
    }

    /// Newest Codex session log (optionally the one for `sessionID`). Looks only at the few most
    /// recent day folders instead of walking the whole history.
    static func codexLatest(sessionID: String? = nil, root: URL = codexSessionsRoot) -> [String: UsageWindow] {
        let fm = FileManager.default
        func children(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.first?.isNumber == true }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        var days: [URL] = []
        outer: for year in children(root) {
            for month in children(year) {
                for day in children(month) {
                    days.append(day)
                    if days.count >= 3 { break outer }
                }
            }
        }
        for day in days {
            let files = ((try? fm.contentsOfDirectory(at: day, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasPrefix("rollout-") && $0.pathExtension == "jsonl" }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
            for file in files {
                if let sessionID, !file.lastPathComponent.contains(sessionID) { continue }
                let found = lastCodexReading(in: file)
                if !found.isEmpty { return found }
            }
        }
        return [:]
    }

    /// Reads only the end of the file; session logs can be large.
    static func lastCodexReading(in file: URL) -> [String: UsageWindow] {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return [:] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > 600_000 ? size - 600_000 : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            guard let lineData = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else { continue }
            let windows = codexWindows(json)
            if !windows.isEmpty { return windows }
        }
        return [:]
    }
}

/// Collects the readings of one run so they can be applied when the prompt ends.
final class UsageBox { var windows: [String: UsageWindow] = [:] }

/// Footer bars, one per login: each Claude account (labelled with its email from the sign-in
/// check) and Codex. The bar fills with the 5-hour window; the text also shows the weekly one.
/// They change only when a prompt finishes; the timeline just re-evaluates reset times.
struct UsageBars: View {
    @EnvironmentObject var store: Store
    @Environment(\.compact) private var compact

    private struct Spec: Identifiable {
        let id: String, label: String, provider: Provider, fiveHour: String, week: String, account: String
    }
    private var specs: [Spec] {
        store.accounts.filter { $0.enabled && $0.reportsUsage }.map { account in
            Spec(id: account.id, label: store.signIn[account.loginKey]?.email ?? account.shortName,
                 provider: account.kind, fiveHour: account.usageKey("5h"), week: account.usageKey("week"), account: account.id)
        }
    }

    var body: some View {
        HStack(spacing: compact > 0 ? 7 : 12) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                if compact > 0 {
                    orbs(now: context.date)
                } else {
                    // A narrow window drops names and weekly figures instead of squashing.
                    ViewThatFits(in: .horizontal) {
                        row(now: context.date, detail: 2)
                        row(now: context.date, detail: 1)
                        row(now: context.date, detail: 0)
                        ScrollView(.horizontal, showsIndicators: false) { row(now: context.date, detail: 0) }
                    }
                }
            }
        }
    }

    /// Small windows: each login is a ring that fills with its 5-hour use, and the cloud balance is one plain figure.
    private func orbs(now: Date) -> some View {
        HStack(spacing: 8) {
            ForEach(specs) { spec in
                let five = store.usage[spec.fiveHour], week = store.usage[spec.week]
                let percent = (five?.shownPercent(at: now) ?? 0) / 100
                let color: Color = percent >= 0.9 ? T.del : percent >= 0.75 ? T.accent : T.text.opacity(0.8)
                ZStack {
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 2)
                    Circle().trim(from: 0, to: max(percent > 0 ? 0.03 : 0, min(1, percent))).stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                    ProviderIcon(provider: spec.provider, size: 8)
                }
                .frame(width: 18, height: 18)
                .help("\(spec.label): \(text(five, "5h", now: now)), \(text(week, "wk", now: now)).")
            }
            if let c = store.credits {
                Text(String(format: "$%.2f", c.left)).font(.system(size: 10.5)).foregroundStyle(c.left < 2 ? T.del : T.dim)
                    .help(String(format: "OpenRouter prepaid balance: $%.2f left.", c.left))
            }
        }.lineLimit(1).fixedSize()
    }

    private func row(now: Date, detail: Int) -> some View {
        HStack(spacing: detail == 2 ? 16 : 10) {
            ForEach(specs) { spec in bar(spec, now: now, detail: detail) }
            if let c = store.credits {
                HStack(spacing: 5) {
                    ProviderIcon(provider: .openrouter, size: 9)
                    if detail == 2 { Text("Cloud").font(.system(size: 10.5)).foregroundStyle(T.dim) }
                    Text(String(format: detail == 2 ? "$%.2f left" : "$%.2f", c.left))
                        .font(.system(size: 10.5)).foregroundStyle(c.left < 2 ? T.del : T.dim)
                }.help(String(format: "OpenRouter prepaid balance: $%.2f left. Updated after each cloud reply.", c.left))
            }
        }.lineLimit(1).fixedSize()
    }

    private func text(_ window: UsageWindow?, _ name: String, now: Date) -> String {
        guard let window else { return "\(name) --" }
        if window.isReset(at: now) { return "\(name) 0% reset" }
        return "\(name) \(Int(window.shownPercent(at: now).rounded()))% \(UsageFormat.remaining(until: window.resetsAt, now: now))"
    }

    private func bar(_ spec: Spec, now: Date, detail: Int) -> some View {
        let five = store.usage[spec.fiveHour], week = store.usage[spec.week]
        let percent = five?.shownPercent(at: now)
        let fill: Color = (percent ?? 0) >= 90 ? T.del : (percent ?? 0) >= 75 ? T.accent : T.text.opacity(0.8)
        return HStack(spacing: 5) {
            ProviderIcon(provider: spec.provider, size: 9)
            if detail == 2 { Text(spec.label).font(.system(size: 10.5)).foregroundStyle(T.dim).lineLimit(1) }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                GeometryReader { proxy in
                    Capsule().fill(fill).frame(width: max(percent.map { $0 > 0 ? 3 : 0 } ?? 0, proxy.size.width * (percent ?? 0) / 100))
                }
            }.frame(width: 38, height: 4)
            if detail >= 1 { Text(text(five, "5h", now: now)).font(.system(size: 10.5)).foregroundStyle(T.dim) }
            else { Text(percent.map { "\(Int($0.rounded()))%" } ?? "--").font(.system(size: 10.5)).foregroundStyle(T.dim) }
            if detail == 2 { Text(text(week, "wk", now: now)).font(.system(size: 10.5)).foregroundStyle(T.faint) }
            let refreshID = store.accounts.first { $0.id == spec.account }?.loginKey ?? spec.account
            Button { Task { await store.refreshUsage(provider: spec.provider, accountID: spec.account) } } label: {
                if store.usageRefreshing.contains(refreshID) { ProgressView().controlSize(.mini).scaleEffect(0.55).frame(width: 12, height: 12) }
                else { Image(systemName: "arrow.clockwise").font(.system(size: 9.5, weight: .medium)).foregroundStyle(store.usageNotes[refreshID] == nil ? T.faint : T.del).frame(width: 12, height: 12) }
            }
            .buttonStyle(.plain)
            .help(store.usageNotes[refreshID] ?? (spec.provider == .claude ? "Recheck now (runs Claude's local /cost report, no model request)" : "Recheck now (reads Codex's latest saved reading)"))
        }
        .help("\(spec.label): \(text(five, "5h", now: now)), \(text(week, "wk", now: now)). Updated when a prompt finishes; a window shows reset when its reset time passes.")
    }
}


/// Footer cluster: one small ring per enabled account (each in its own colour) with a thin weekly
/// track under each, and Claude cost or use in the middle. Clicking it opens the details and history.
struct UsageCluster: View {
    @EnvironmentObject var store: Store
    @State private var open = false
    @State private var history = false

    private struct Ring: Identifiable {
        let id: String, label: String, color: Color, provider: Provider, account: String, five: String, week: String
    }
    private var rings: [Ring] {
        store.accounts.filter { $0.enabled && $0.reportsUsage }.map { account in
            Ring(id: account.id, label: store.signIn[account.loginKey]?.email ?? account.shortName,
                 color: ProviderRegistry.color(account, in: store.accounts), provider: account.kind, account: account.id,
                 five: account.usageKey("5h"), week: account.usageKey("week"))
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Button { open.toggle() } label: { cluster(now: context.date) }
                .buttonStyle(.plain)
                .popover(isPresented: $open, arrowEdge: .top) { details(now: context.date) }
        }
        .sheet(isPresented: $history) { UsageHistoryView().environmentObject(store) }
    }

    /// Balance with dollars and cents, e.g. $25.00.
    static func money(_ value: Double) -> String { String(format: "$%.2f", value) }

    private func cluster(now: Date) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(rings.enumerated()), id: \.element.id) { _, ring in ringView(ring, now: now, size: 46) }
            if let c = store.credits { balance(c.left) }
        }
        .fixedSize().contentShape(Rectangle())
        .help("Usage: one ring per account, in the account's colour. Click for details.")
    }

    /// Dollars over cents, so it stays narrow: $25 on top, .00 below.
    private func balance(_ left: Double) -> some View {
        let parts = Self.money(left).split(separator: ".", maxSplits: 1).map(String.init)
        return VStack(spacing: -1) {
            Text(parts.first ?? "").font(.system(size: 14, weight: .semibold).monospacedDigit())
            Text("." + (parts.count > 1 ? parts[1] : "00")).font(.system(size: 10.5, weight: .medium).monospacedDigit()).opacity(0.7)
        }
        .foregroundStyle(left < 2 ? T.del : T.text).lineLimit(1).fixedSize()
        .padding(.leading, 2)
    }

    private func ringView(_ ring: Ring, now: Date, size: CGFloat) -> some View {
        let five = (store.usage[ring.five]?.shownPercent(at: now) ?? 0) / 100
        let week = (store.usage[ring.week]?.shownPercent(at: now) ?? 0) / 100
        let hasReading = store.usage[ring.five] != nil
        return ZStack {
            Circle().inset(by: 2).stroke(ring.color.opacity(0.2), lineWidth: 4)
            Circle().inset(by: 2).trim(from: 0, to: max(five > 0 ? 0.03 : 0, min(1, five))).stroke(ring.color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
            // Weekly track: the inner ring.
            Circle().inset(by: 8).stroke(ring.color.opacity(0.14), lineWidth: 3)
            Circle().inset(by: 8).trim(from: 0, to: min(1, week)).stroke(ring.color.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
            Text(hasReading ? "\(Int((five * 100).rounded()))" : "-")
                .font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundStyle(T.text)
        }.frame(width: size, height: size)
    }

    private func line(_ window: UsageWindow?, _ name: String, now: Date) -> String {
        guard let window else { return "\(name) --" }
        if window.isReset(at: now) { return "\(name) 0% reset" }
        return "\(name) \(Int(window.shownPercent(at: now).rounded()))% \(UsageFormat.remaining(until: window.resetsAt, now: now))"
    }

    private func details(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(rings) { ring in
                let refreshID = store.accounts.first { $0.id == ring.account }?.loginKey ?? ring.account
                HStack(spacing: 8) {
                    Circle().fill(ring.color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ring.label).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Text("\(line(store.usage[ring.five], "5h", now: now))  ·  \(line(store.usage[ring.week], "wk", now: now))")
                            .font(.system(size: 11)).foregroundStyle(T.dim)
                    }
                    Spacer(minLength: 8)
                    Button { Task { await store.refreshUsage(provider: ring.provider, accountID: ring.account) } } label: {
                        if store.usageRefreshing.contains(refreshID) { ProgressView().controlSize(.mini).scaleEffect(0.55).frame(width: 28, height: 28) }
                        else { Image(systemName: "arrow.clockwise").font(.system(size: 10.5, weight: .medium)).foregroundStyle(store.usageNotes[refreshID] == nil ? T.dim : T.del).frame(width: 28, height: 28) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Refresh usage for " + ring.label)
                    .help(store.usageNotes[refreshID] ?? (ring.provider == .claude ? "Recheck now (runs Claude's local /cost report, no model request)" : "Recheck now (reads Codex's latest saved reading)"))
                }
            }
            if let c = store.credits {
                Text("OpenRouter prepaid balance: \(Self.money(c.left)) left").font(.system(size: 11)).foregroundStyle(c.left < 2 ? T.del : T.dim)
            }
            Divider()
            Button { open = false; history = true } label: { Label("Usage history", systemImage: "chart.bar.xaxis").font(.system(size: 12)) }.buttonStyle(.plain)
        }.padding(14).frame(width: 300)
    }
}
