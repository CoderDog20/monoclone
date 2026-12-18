import SwiftUI
import Charts

struct UsageHistoryView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var history: UsageHistory?
    private let preview: Bool
    @State private var provider: Provider?
    @State private var range = Period.all
    @State private var group = Breakdown.account
    @State private var selectedDate: Date?
    @State private var refresh = 0
    @State private var loading = true
    @State private var loadingRemote = false
    @State private var shareRows: [[String: Any]] = []
    @State private var sharing = false
    @State private var confirmShare = false
    @State private var shareNote: String?
    @State private var shareFailed = false
    @AppStorage("usage.autoShareServer") private var approvedServer = ""

    static func allowsAutoShare(approved: String, server: String, configured: Bool) -> Bool {
        configured && !approved.isEmpty && approved == server
    }

    init(previewHistory: UsageHistory? = nil) {
        _history = State(initialValue: previewHistory)
        _loading = State(initialValue: previewHistory == nil)
        preview = previewHistory != nil
    }

    enum Period: String, CaseIterable {
        case all = "All time", quarter = "90 days", month = "30 days", week = "7 days"
        var offset: Int? {
            switch self {
            case .all: nil
            case .quarter: -89
            case .month: -29
            case .week: -6
            }
        }
    }

    enum Breakdown: String, CaseIterable {
        case account = "Accounts", model = "Models", mode = "Modes", effort = "Effort", client = "Clients"
        func label(_ record: HistoryRecord) -> String {
            let value: String
            switch self {
            case .account: return record.account
            case .model: value = record.model
            case .mode: value = record.mode
            case .effort: value = record.effort
            case .client: value = record.client
            }
            return "\(record.provider.rawValue) · \(value)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Usage history", systemImage: "chart.bar.xaxis")
                    .font(.system(size: 19, weight: .semibold))
                Spacer()
                if loading || loadingRemote {
                    Text(loading ? "Reading local records…" : "Loading Server totals…").font(.caption)
                    ProgressView().controlSize(.small)
                }
                Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise").frame(width: 28, height: 28) }
                    .help("Reload usage from saved records").disabled(loading || loadingRemote)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 15)
            Divider()
            if let history {
                dashboard(history)
            } else {
                VStack(spacing: 10) {
                    Text("Reading saved usage records").font(.headline)
                    Text("Claude Code, Codex, Ollama and OpenRouter").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheetSize(width: 780, height: 660)
        .background(T.sidebar.opacity(0.6)).foregroundStyle(T.text).preferredColorScheme(.dark)
        .task(id: refresh) {
            guard !preview else { return }
            loading = true
            let accounts = store.accounts
            let sessions = store.sessions
            let (result, rows) = await Task.detached(priority: .userInitiated) {
                let result = UsageHistoryReader().read(accounts: accounts, sessions: sessions)
                return (result, result.macShareRows())
            }.value
            guard !Task.isCancelled else { return }
            shareRows = rows
            history = result
            loading = false
            guard store.syncConfigured else { return }
            if Self.allowsAutoShare(approved: approvedServer, server: store.syncURL, configured: store.syncConfigured) {
                share(automatic: true)
            }
            loadingRemote = true
            let remote = await store.serverUsage()
            guard !Task.isCancelled else { return }
            loadingRemote = false
            history?.records.append(contentsOf: remote)
            history?.remoteCount = remote.count
        }
    }

    private func dashboard(_ history: UsageHistory) -> some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let start = range.offset.flatMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let filtered = UsageHistory(records: history.records.filter { record in
            (provider == nil || record.provider == provider) && (start.map { record.date >= $0 } ?? true)
        })
        let days = filtered.days(calendar: calendar)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("Source", selection: $provider) {
                        Text("All sources").tag(nil as Provider?)
                        ForEach(Provider.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }.fixedSize()
                    Spacer()
                    Picker("Period", selection: $range) {
                        ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).fixedSize()
                }
                .onChange(of: provider) { selectedDate = nil }
                .onChange(of: range) { selectedDate = nil }

                if days.isEmpty {
                    Text("No saved token counts for this selection.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    HStack(spacing: 10) {
                        metric("Recorded tokens", filtered.tokens.total)
                        metric("Input", filtered.tokens.input)
                        metric("Output", filtered.tokens.output)
                        metric("Known cached input", filtered.tokens.cached)
                    }
                    heatmap(days, from: start, calendar: calendar)
                    trend(days, from: start, calendar: calendar)
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 11) {
                            Text("Busiest days").font(.headline)
                            let ranked = days.sorted { $0.tokens.total == $1.tokens.total ? $0.date > $1.date : $0.tokens.total > $1.tokens.total }
                            ForEach(ranked.prefix(5)) { day in
                                Button { selectedDate = day.date } label: {
                                    valueRow(day.date.formatted(.dateTime.month(.abbreviated).day().year()), day.tokens.total)
                                }.buttonStyle(.plain).help("Highlight this day")
                            }
                        }.padding(12).frame(width: 215, alignment: .leading).glassCard(18)
                        VStack(alignment: .leading, spacing: 11) {
                            Picker("Breakdown", selection: $group) {
                                ForEach(Breakdown.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().pickerStyle(.segmented)
                            ForEach(filtered.breakdown(group.label)) { row in
                                valueRow(row.label, row.tokens.total)
                            }
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).glassCard(18)
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Share Mac totals").font(.headline)
                        Spacer()
                        Button(sharing ? "Sharing…" : shareFailed ? "Retry" : "Share Mac totals") { confirmShare = true }
                            .disabled(sharing || loading || preview || !store.syncConfigured || shareRows.isEmpty)
                    }
                    Text("Sends one replaceable snapshot to your configured private MonoClone server: for each of the last 365 days, the date, Claude or Codex, model name, input tokens, cached input tokens, output tokens and request count. It never sends accounts, IDs, prompts, replies, raw logs, file paths or host names. If enabled, automatic sharing starts on the next open or reload.")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("Automatically share with " + store.syncURL, isOn: Binding(
                        get: { !approvedServer.isEmpty && approvedServer == store.syncURL },
                        set: { approvedServer = $0 ? store.syncURL : "" }
                    )).disabled(preview || !store.syncConfigured)
                    if shareRows.isEmpty && !loading { Text("No Mac totals to share.").font(.caption) }
                    if !store.syncConfigured {
                        Text("Set up sync first. Sharing never uses the away route.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let shareNote { Text(shareNote).font(.caption).foregroundStyle(.secondary) }
                }.padding(12).glassCard(18)
                .confirmationDialog("Send Mac totals to your server?", isPresented: $confirmShare) {
                    Button("Send daily totals") { share() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("\(shareRows.count.formatted()) daily model totals will replace the previous Mac snapshot.")
                }
                Text(history.remoteCount > 0 ? "Coverage includes Claude and Codex logs on this Mac and on the server (chats and terminal use) plus saved or synced MonoClone Ollama and OpenRouter replies. Input includes cached tokens. The iPhone and browsers add nothing of their own; their chats run on the server." : "Coverage includes Claude and Codex logs on this Mac plus saved or synced MonoClone Ollama and OpenRouter replies. Server terminal and chat tokens appear once the server is updated and reachable. Input includes cached tokens.")
                    .font(.caption).foregroundStyle(.secondary)
                let partial = filtered.records.filter(\.outputOnly).count
                if partial > 0 {
                    Text("\(partial.formatted()) older Ollama replies recorded output only.").font(.caption).foregroundStyle(.secondary)
                }
                if history.unreadableFiles > 0 {
                    Text("\(history.unreadableFiles.formatted()) log files or folders could not be read.").font(.caption).foregroundStyle(.secondary)
                }
            }.padding(22)
        }
    }

    private func share(automatic: Bool = false) {
        let rows = shareRows
        guard !sharing, !rows.isEmpty else { return }
        let server = store.syncURL
        sharing = true
        shareFailed = false
        shareNote = automatic ? "Sharing automatically…" : "Sharing…"
        Task {
            do {
                let updated = try await store.shareMacUsage(rows: rows, server: server)
                shareNote = (automatic ? "Shared automatically " : "Shared ") + "\(rows.count.formatted()) daily model totals. Server snapshot time: \(updated)."
            } catch {
                shareFailed = true
                shareNote = (automatic ? "Automatic sharing failed. " : "Sharing failed. ") + error.localizedDescription
            }
            sharing = false
        }
    }

    private func heatmap(_ days: [UsageHistory.Day], from start: Date?, calendar: Calendar) -> some View {
        let today = calendar.startOfDay(for: .now)
        let spanStart = start ?? days[0].date
        // Show up to a year, whole weeks, ending with the current week.
        let yearAgo = calendar.date(byAdding: .day, value: -364, to: today) ?? today
        let shownFrom = max(spanStart, yearAgo)
        let weekday = calendar.component(.weekday, from: shownFrom) - calendar.firstWeekday
        let gridStart = calendar.date(byAdding: .day, value: -((weekday + 7) % 7), to: shownFrom) ?? shownFrom
        let dayCount = (calendar.dateComponents([.day], from: gridStart, to: today).day ?? 0) + 1
        let weeks = (dayCount + 6) / 7
        let byDay = Dictionary(uniqueKeysWithValues: days.map { (calendar.startOfDay(for: $0.date), $0.tokens.total) })
        let peak = days.map { $0.tokens.total }.max() ?? 0
        // Small fixed squares like the reference heatmap; they shrink only when a year of weeks needs the room.
        let cell = min(14, max(9, (690 - CGFloat(weeks) * 3) / CGFloat(weeks)))
        let summary = UsageHistory.summary(days: days, first: shownFrom, last: today, calendar: calendar)
        func tint(_ level: Int) -> Color {
            [Color.white.opacity(0.05), Color.white.opacity(0.18), Color.white.opacity(0.36), Color.white.opacity(0.58), Color.white.opacity(0.85)][level]
        }
        func name(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year()) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 0) {
                stat("Longest streak", "\(summary.longestStreak) day\(summary.longestStreak == 1 ? "" : "s")")
                stat("Avg / day", summary.averagePerDay.formatted())
                stat("Avg / week", summary.averagePerWeek.formatted())
                stat("Total", summary.total.formatted())
            }
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 3) {
                        ForEach(0..<weeks, id: \.self) { week in
                            let first = calendar.date(byAdding: .day, value: week * 7, to: gridStart) ?? gridStart
                            let newMonth = week == 0 || calendar.component(.month, from: first) != calendar.component(.month, from: calendar.date(byAdding: .day, value: -7, to: first) ?? first)
                            Text(newMonth ? first.formatted(.dateTime.month(.abbreviated)) : "")
                                .font(.system(size: 9)).foregroundStyle(.secondary)
                                .fixedSize().frame(width: cell, alignment: .leading)
                        }
                    }
                    HStack(spacing: 3) {
                        ForEach(0..<weeks, id: \.self) { week in
                            VStack(spacing: 3) {
                                ForEach(0..<7, id: \.self) { row in
                                    let date = calendar.date(byAdding: .day, value: week * 7 + row, to: gridStart) ?? gridStart
                                    if date > today || date < shownFrom {
                                        Color.clear.frame(width: cell, height: cell)
                                    } else {
                                        let tokens = byDay[date] ?? 0
                                        RoundedRectangle(cornerRadius: 2.5)
                                            .fill(tint(UsageHistory.heatLevel(tokens, max: peak)))
                                            .frame(width: cell, height: cell)
                                            .help("\(tokens.formatted()) tokens on \(name(date))")
                                            .onTapGesture { selectedDate = date }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            let day = min(today, max(shownFrom, calendar.startOfDay(for: selectedDate ?? today)))
            let dayLabel = "\(name(day)), \((byDay[day] ?? 0).formatted()) tokens"
            HStack {
                Button { selectedDate = calendar.date(byAdding: .day, value: -1, to: day) } label: {
                    Image(systemName: "chevron.left").frame(width: 28, height: 28)
                }.disabled(day <= shownFrom).accessibilityLabel("Previous day")
                Text(dayLabel).font(.caption).monospacedDigit().focusable()
                    .onKeyPress(.leftArrow) {
                        if day > shownFrom { selectedDate = calendar.date(byAdding: .day, value: -1, to: day) }
                        return .handled
                    }.onKeyPress(.rightArrow) {
                        if day < today { selectedDate = calendar.date(byAdding: .day, value: 1, to: day) }
                        return .handled
                    }
                Button { selectedDate = calendar.date(byAdding: .day, value: 1, to: day) } label: {
                    Image(systemName: "chevron.right").frame(width: 28, height: 28)
                }.disabled(day >= today).accessibilityLabel("Next day")
            }.buttonStyle(.plain)
            HStack(spacing: 4) {
                Text("Less").font(.system(size: 10)).foregroundStyle(.secondary)
                ForEach(0..<5, id: \.self) { RoundedRectangle(cornerRadius: 2.5).fill(tint($0)).frame(width: cell, height: cell) }
                Text("More").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }.padding(12).glassCard(18)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: String, _ number: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(number.formatted()).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6).textSelection(.enabled)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .glassCard(18)
    }

    private func valueRow(_ label: String, _ number: Int) -> some View {
        HStack {
            Text(label).lineLimit(1).help(label)
            Spacer()
            Text(number.formatted()).monospacedDigit().foregroundStyle(.secondary)
        }.font(.system(size: 12))
    }

    private func trend(_ days: [UsageHistory.Day], from start: Date?, calendar: Calendar) -> some View {
        let first = start ?? days[0].date
        let last = max(days[days.count - 1].date, calendar.startOfDay(for: .now))
        let end = calendar.date(byAdding: .day, value: 1, to: last) ?? last
        let selected = selectedDate.flatMap { date in days.first { calendar.isDate($0.date, inSameDayAs: date) } }
        let sources = Provider.allCases.filter { option in days.contains { $0.sources[option] != nil } }
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Daily tokens").font(.headline)
                Spacer()
                if let selected {
                    Text("\(selected.date.formatted(.dateTime.month().day())) · \(selected.tokens.total.formatted())")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Chart {
                ForEach(days) { day in
                    ForEach(sources.filter { day.sources[$0] != nil }, id: \.self) { source in
                        BarMark(x: .value("Day", day.date, unit: .day),
                                y: .value("Tokens", day.sources[source]?.total ?? 0))
                        .foregroundStyle(by: .value("Source", source.rawValue))
                    }
                }
                if let selected {
                    RuleMark(x: .value("Selected day", selected.date, unit: .day))
                        .foregroundStyle(T.text.opacity(0.6))
                }
            }
            .chartXScale(domain: first...end)
            .chartForegroundStyleScale(domain: sources.map(\.rawValue), range: sources.map(color))
            .chartXSelection(value: $selectedDate)
            .chartYAxis {
                AxisMarks(position: .leading) {
                    AxisGridLine()
                    AxisValueLabel(format: IntegerFormatStyle<Int>().notation(.compactName))
                }
            }
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 178)
        }.padding(12).glassCard(18)
    }

    private func color(_ provider: Provider) -> Color {
        switch provider {
        case .claude: Color(red: 0.84, green: 0.49, blue: 0.33)
        case .codex: Color(red: 0.62, green: 0.57, blue: 0.94)
        case .ollama: Color(red: 0.40, green: 0.76, blue: 0.57)
        case .openrouter: T.cloud
        case .antigravity, .custom: T.source(provider)
        }
    }
}
