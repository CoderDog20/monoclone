import SwiftUI
import Charts

/// Reply of GET /api/usage/history. Only token counts and names: no chat text, no account ids.
struct UsageHistoryReport: Decodable {
    struct Span: Decodable { let from: String; let to: String; let days: Int }
    struct Counts: Decodable { let input: Int; let output: Int; let cached: Int; let total: Int; let replies: Int }
    struct Row: Decodable, Identifiable {
        let label: String; let input: Int; let output: Int; let cached: Int; let total: Int
        var id: String { label }
    }
    struct Day: Decodable { let date: String; let total: Int }
    struct Source: Decodable, Identifiable {
        let source: String; let status: String; let detail: String
        var id: String { source }
    }
    let range: Span
    let totals: Counts
    let providers: [Row]
    let models: [Row]
    let daily: [Day]
    let coverage: [Source]
    let notes: [String]
}

/// Settings page: date range, provider and model breakdown, input, output and cache counts.
struct UsageHistoryPage: View {
    let back: () -> Void
    @EnvironmentObject var store: Store
    @State private var days = 365
    @State private var custom = false
    @State private var from = Calendar.current.date(byAdding: .day, value: -29, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var report: UsageHistoryReport?
    @State private var error = ""
    @State private var loading = true
    @State private var retry = 0
    @State private var showAllModels = false
    @State private var expandedLabels: Set<String> = []
    @State private var pickedDay: Date?

    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private var path: String {
        custom ? "/api/usage/history?from=\(Self.day.string(from: from))&to=\(Self.day.string(from: to))" : "/api/usage/history?days=\(days)"
    }

    var body: some View {
        let requestPath = path
        return SheetFrame(title: "Usage history", leading: AnyView(Button { back() } label: {
            HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)); Text("Back") }
                .font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).backTarget()
        }.buttonStyle(.plain))) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ranges
                    if loading {
                        ProgressView("Loading usage history")
                    } else if !error.isEmpty {
                        Text(error).font(.system(size: 13)).foregroundStyle(T.del)
                        Button("Retry") { retry += 1 }.foregroundStyle(T.accent)
                    } else if let report {
                        content(report)
                    }
                }.padding(16)
            }
        }
        .task(id: "\(retry):\(requestPath)") { await load(requestPath) }
    }

    private var ranges: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Range", selection: Binding(get: { custom ? 0 : days }, set: { if $0 == 0 { custom = true } else { custom = false; days = $0 } })) {
                Text("7 days").tag(7); Text("30 days").tag(30); Text("90 days").tag(90); Text("1 year").tag(365); Text("Custom").tag(0)
            }.pickerStyle(.segmented)
            if custom {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                        DatePicker("To", selection: $to, in: from...Date(), displayedComponents: .date)
                    }
                    VStack(alignment: .leading) {
                        DatePicker("From", selection: $from, in: ...to, displayedComponents: .date)
                        DatePicker("To", selection: $to, in: from...Date(), displayedComponents: .date)
                    }
                }.font(.system(size: 13))
            }
        }
    }

    private func load(_ requestPath: String) async {
        guard !Task.isCancelled else { return }
        loading = true
        error = ""
        defer { if !Task.isCancelled { loading = false } }
        do {
            let response = try await store.api.get(requestPath, as: UsageHistoryReport.self, timeout: 60)
            try Task.checkCancellation()
            report = response
        } catch {
            guard !Task.isCancelled else { return }
            report = nil
            if (error as? APIError)?.statusCode == 404 {
                self.error = "Usage History needs a newer MonoClone server on your server. Retry after the server updates."
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    private func short(_ n: Int) -> String {
        n >= 1_000_000_000 ? String(format: "%.1fB", Double(n) / 1e9) : n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6)
            : n >= 10_000 ? "\(n / 1000)k" : n.formatted()
    }

    private static let parse: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"; return f
    }()

    @ViewBuilder private func content(_ r: UsageHistoryReport) -> some View {
        let days: [(date: Date, total: Int)] = r.daily.compactMap { d in Self.parse.date(from: d.date).map { ($0, d.total) } }
        HStack(spacing: 8) {
            stat("Recorded", r.totals.total); stat("Input", r.totals.input); stat("Output", r.totals.output); stat("Cache", r.totals.cached)
        }
        heatmap(days)
        trend(days)
        table("By provider", r.providers)
        table("By model", showAllModels ? r.models : Array(r.models.prefix(25)))
        if r.models.count > 25 {
            Button(showAllModels ? "Show top 25 only" : "Show all \(r.models.count) models") { showAllModels.toggle() }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(T.accent).frame(minHeight: 44)
        }
        Text("\(r.range.from) to \(r.range.to) · \(r.totals.replies) replies · input includes cached reads")
            .font(.system(size: 11)).foregroundStyle(T.faint)
        VStack(alignment: .leading, spacing: 6) {
            Text("Source coverage").font(.system(size: 12, weight: .semibold)).foregroundStyle(T.dim)
            ForEach(r.coverage) { c in
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(c.source) · \(c.status)").font(.system(size: 12, weight: .medium))
                    Text(c.detail).font(.system(size: 11)).foregroundStyle(T.faint)
                }
            }
            ForEach(r.notes, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(T.faint) }
        }
    }

    private func stat(_ label: String, _ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(short(n)).font(.system(size: 16, weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.system(size: 11)).foregroundStyle(T.faint)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .glassCard(GlassKit.innerRadius)
    }

    private func tint(_ level: Int) -> Color {
        [Color.white.opacity(0.05), Color(red: 0.07, green: 0.14, blue: 0.27), Color(red: 0.11, green: 0.24, blue: 0.47),
         Color(red: 0.16, green: 0.36, blue: 0.72), Color(red: 0.23, green: 0.51, blue: 1)][level]
    }

    /// Same strip and day grid as the Mac: longest streak, averages, then one square per day (whole weeks, newest on the right).
    private func heatmap(_ days: [(date: Date, total: Int)]) -> some View {
        let cal = Calendar.current
        guard let first = days.first?.date, let last = days.last?.date else { return AnyView(EmptyView()) }
        let span = max(1, (cal.dateComponents([.day], from: first, to: last).day ?? 0) + 1)
        let total = days.reduce(0) { $0 + $1.total }
        var longest = 0, run = 0
        for d in days { run = d.total > 0 ? run + 1 : 0; longest = max(longest, run) }
        let peak = days.map(\.total).max() ?? 0
        let byDay = Dictionary(uniqueKeysWithValues: days.map { (cal.startOfDay(for: $0.date), $0.total) })
        let offset = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let gridStart = cal.date(byAdding: .day, value: -offset, to: first) ?? first
        let weeks = (offset + span + 6) / 7
        func level(_ n: Int) -> Int { n > 0 && peak > 0 ? min(4, max(1, Int((Double(n) / Double(peak) * 4).rounded(.up)))) : 0 }
        return AnyView(VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 0) {
                cell("Longest streak", "\(longest) day\(longest == 1 ? "" : "s")")
                cell("Avg / day", (total / span).formatted())
                cell("Avg / week", Int((Double(total) / Double(span) * 7).rounded()).formatted())
                cell("Total", short(total))
            }
            // The frame follows the real cell size, so a short range does not leave empty space.
            let size = min(11, max(5, (UIScreen.main.bounds.width - 56 - CGFloat(weeks - 1) * 2) / CGFloat(weeks)))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(0..<weeks, id: \.self) { week in
                            VStack(spacing: 2) {
                                ForEach(0..<7, id: \.self) { row in
                                    let date = cal.date(byAdding: .day, value: week * 7 + row, to: gridStart) ?? gridStart
                                    if date < cal.startOfDay(for: first) || date > last { Color.clear.frame(width: size, height: size) }
                                    else {
                                        let n = byDay[cal.startOfDay(for: date)] ?? 0
                                        RoundedRectangle(cornerRadius: 2).fill(tint(level(n))).frame(width: size, height: size)
                                            .overlay(RoundedRectangle(cornerRadius: 2).stroke(T.text, lineWidth: pickedDay == date ? 1.5 : 0))
                                            .contentShape(Rectangle().inset(by: -1)).onTapGesture { pickedDay = date }
                                            .accessibilityElement().accessibilityLabel(date.formatted(date: .complete, time: .omitted) + ", " + n.formatted() + " tokens").accessibilityAddTraits(.isButton)
                                    }
                                }
                            }.id(week)
                        }
                    }.onAppear { proxy.scrollTo(weeks - 1, anchor: .trailing) }
                }
            }.frame(height: 7 * size + 6 * 2 + 4)
            Text(pickedDay.map { $0.formatted(date: .abbreviated, time: .omitted) + ": " + (byDay[cal.startOfDay(for: $0)] ?? 0).formatted() + " tokens" } ?? "Tap a square to see that day.")
                .font(.system(size: 12)).foregroundStyle(T.dim).accessibilityAddTraits(.updatesFrequently)
            HStack(spacing: 4) {
                Text("Less").font(.system(size: 10)).foregroundStyle(T.dim)
                ForEach(0..<5, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(tint($0)).frame(width: 12, height: 12) }
                Text("More").font(.system(size: 10)).foregroundStyle(T.dim)
            }
        }.padding(12).glassCard(GlassKit.innerRadius))
    }

    private func cell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(T.dim).lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(.system(size: 14, weight: .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Tokens per day (one bar per day, never grouped by week).
    private func trend(_ days: [(date: Date, total: Int)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Daily tokens").font(.system(size: 12, weight: .semibold)).foregroundStyle(T.dim)
            Chart {
                ForEach(days, id: \.date) { day in
                    BarMark(x: .value("Day", day.date, unit: .day), y: .value("Tokens", day.total))
                        .foregroundStyle(Color(red: 0.84, green: 0.49, blue: 0.33))
                }
            }
            .chartYAxis { AxisMarks(position: .leading) { AxisGridLine(); AxisValueLabel(format: IntegerFormatStyle<Int>().notation(.compactName)) } }
            .frame(height: 170)
        }.padding(12).glassCard(GlassKit.innerRadius)
    }

    private func table(_ title: String, _ rows: [UsageHistoryReport.Row]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(T.dim)
            if rows.isEmpty { Text("No usage in this range.").font(.system(size: 12)).foregroundStyle(T.faint) }
            else {
                HStack(spacing: 4) {
                    Text("").frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(["In", "Out", "Cache"], id: \.self) { Text($0).frame(width: 46, alignment: .trailing) }
                }.font(.system(size: 11)).foregroundStyle(T.faint)
                ForEach(rows) { row in
                    HStack(spacing: 4) {
                        Text(row.label).lineLimit(expandedLabels.contains(row.label) ? nil : 2).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle()).onTapGesture { if expandedLabels.contains(row.label) { expandedLabels.remove(row.label) } else { expandedLabels.insert(row.label) } }
                            .accessibilityHint("Tap to show the whole name")
                        Text(short(row.input)).frame(width: 46, alignment: .trailing)
                        Text(short(row.output)).frame(width: 46, alignment: .trailing)
                        Text(short(row.cached)).frame(width: 46, alignment: .trailing)
                    }.font(.system(size: 12).monospacedDigit())
                }
            }
        }
    }
}
