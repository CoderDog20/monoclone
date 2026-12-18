import SwiftUI

enum Sheet: Identifiable { case perm, model, settings, cloudModels, folders, localOptions, workspace, notes, usage; var id: Int { hashValue } }

struct MainView: View {
    @EnvironmentObject var store: Store
    @State private var drawer = false
    @State private var sheet: Sheet?
    @State private var text = ""
    /// Unsent text per chat, so switching chats does not lose it.
    @State private var drafts: [String: String] = [:]

    var body: some View {
        ZStack(alignment: .leading) {
            T.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                topBar
                Rectangle().fill(T.line).frame(height: 1)
                // The model pill took the title's place in the bar, so the session name keeps a line of its own.
                if let c = store.current, !c.messages.isEmpty, !store.isLeadChat(c) {
                    Text(c.title).font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 5).accessibilityLabel("Session: " + c.title)
                }
                Composer(text: $text, sheet: $sheet)
            }
            .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { v in
                if v.translation.height > 14, abs(v.translation.height) > abs(v.translation.width) * 0.7 { Keyboard.hide() }
            })
            if drawer {
                Color.black.opacity(0.5).ignoresSafeArea().onTapGesture { withAnimation(.easeOut(duration: 0.2)) { drawer = false } }.transition(.opacity)
                Drawer(close: { withAnimation(.easeOut(duration: 0.2)) { drawer = false } }, openSettings: { drawer = false; sheet = .settings })
                    .transition(.move(edge: .leading))
            }
            // Below the top bar, so it never covers a tall draft; a sheet shows its own copy because it sits above this one.
            if sheet == nil { ToastBanner().padding(.top, 54) }
        }
        .onAppear { KeyboardSwipe.shared.install() }
        .onChange(of: drawer) { _, open in if open { Keyboard.hide() } }
        .onChange(of: store.selected) { old, new in
            // A blank chat is dropped when another one opens. Its unsent words move to the shared "new" slot,
            // and the next blank chat picks them up, so nothing is stranded under an id nobody can open.
            if let old, store.chat(old) == nil { if !text.isEmpty { drafts["new"] = text } }
            else { drafts[old ?? "new"] = text }
            if let new, store.chat(new)?.messages.isEmpty == true, drafts[new] == nil || drafts[new]!.isEmpty { text = drafts["new"] ?? ""; drafts["new"] = nil }
            else { text = drafts[new ?? "new"] ?? "" }
        }
        .onAppear {
            #if DEBUG
            let env = ProcessInfo.processInfo.environment
            if let id = env["MC_SELECT"] { store.open(id) }
            if env["MC_DRAWER"] != nil { drawer = true }
            if let s = env["MC_SHEET"] { sheet = ["perm": .perm, "model": .model, "settings": .settings, "folders": .folders, "localOptions": .localOptions, "workspace": .workspace][s] }
            if let t = env["MC_TEXT"] { text = t }
            if let m = env["MC_MODEL"], let found = store.catalog.all.first(where: { $0.key == m }) { store.pick(found) }
            if let t = env["MC_SEND"] { Task { try? await Task.sleep(nanoseconds: 2_000_000_000); if let m = env["MC_MODEL"], let found = store.catalog.all.first(where: { $0.key == m }) { store.pick(found) }; store.newChat(); store.send(t) } }
            #endif
        }
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .perm: PermSheet().presentationDetents([.medium, .large])
                case .model: ModelSheet().presentationDetents([.large])
                case .settings: SettingsSheet().presentationDetents([.large])
                case .cloudModels: SettingsSheet(startOnCloud: true).presentationDetents([.large])
                case .folders: FolderSheet().presentationDetents([.medium, .large])
                case .localOptions: LocalOptionsPage().presentationDetents([.large])
                case .workspace: WorkspaceSheet().presentationDetents([.large])
                case .notes: WorkspaceSheet(tab: .notes).presentationDetents([.large])
                case .usage: UsageDetailSheet().presentationDetents([.medium, .large])
                }
            }.overlay(alignment: .top) { ToastBanner().padding(.top, 8) }.presentationBackground(T.menu).presentationCornerRadius(GlassKit.cardRadius + 6)
        }
    }

    private var compact: Bool { UIScreen.main.bounds.width < 380 }
    /// The title sits in the middle of the bar but never wider than the space both sides leave it.
    private var centerWidth: CGFloat {
        let statusWidth: CGFloat = compact ? 8 : 70
        return min(180, UIScreen.main.bounds.width - 24 - 2 * (44 + 4 + statusWidth + 4))
    }
    private var topBar: some View {
        HStack(spacing: 4) {
            IconButton(name: "sidebar.left", size: 15, label: "Open chats") { Keyboard.hide(); withAnimation(.easeOut(duration: 0.2)) { drawer = true } }
            Spacer(minLength: 0)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Circle().fill(store.syncStatus == "Synced" ? T.add : store.syncStatus == "Offline" ? T.faint : T.accent).frame(width: 6, height: 6)
                if !compact { Text(store.syncStatus).font(.system(size: 11)).foregroundStyle(T.dim).lineLimit(1) }
            }.accessibilityElement(children: .ignore).accessibilityLabel(store.syncStatus)
            IconButton(name: "plus", size: 15, label: "New session") { store.newChat() }
        }.overlay { Group {
            if store.isLeadChat(store.current) {
                HStack(spacing: 7) {
                    ProviderBadge(provider: store.current?.model.provider ?? store.model.provider, size: 20)
                    Text(store.current?.title ?? "New session").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                }
            } else {
                Button { Keyboard.hide(); sheet = .model } label: {
                    HStack(spacing: 6) {
                        if store.current?.incognito == true { Image(systemName: "eye.slash").font(.system(size: 12)).foregroundStyle(T.dim) }
                        ProviderIcon(provider: store.model.provider, size: 14)
                        Text(store.model.short).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(T.dim)
                    }.foregroundStyle(T.text).padding(.horizontal, 14).frame(height: 44).contentShape(Capsule())
                }
                .buttonStyle(.plain).glassShape(Capsule(), interactive: true, fallback: T.raised)
                .accessibilityLabel("Model: " + store.model.short).accessibilityIdentifier("model-button")
            }
        }.frame(maxWidth: centerWidth) }.foregroundStyle(T.text).padding(.horizontal, 12).padding(.top, 4).frame(height: 50)
    }
}

struct MessagesView: View {
    @EnvironmentObject var store: Store
    /// What is typed in the box, so the home greeting steps aside as soon as there is text.
    var draft = ""
    var body: some View {
        content.simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { v in
            if v.translation.height > 14 { Keyboard.hide() }
        })
    }
    /// Follow the reply only while you are at the bottom. Touching the list lets go; scrolling back down picks it up again.
    @State private var pinned = true
    private var content: some View {
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                if let c = store.current, !c.messages.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            let cut = c.messages.lastIndex(where: { $0.isUser }) ?? 0
                            ForEach(c.messages.prefix(cut)) { m in MessageRow(m: m).id(m.id) }
                            VStack(alignment: .leading, spacing: 9) {
                            ForEach(c.messages.suffix(from: cut)) { m in MessageRow(m: m, provider: c.model.provider, note: store.statusNote[c.id], live: m.id == c.messages.last?.id && store.running.contains(c.id) && !m.done, onGrow: { follow(proxy) }) }
                            }.frame(minHeight: max(0, viewport.size.height - 20), alignment: .top)
                            if !store.running.contains(c.id), let last = c.messages.last, !last.isUser, !last.done {
                                HStack(spacing: 8) {
                                    Label("Reply interrupted", systemImage: "wifi.exclamationmark").font(.system(size: 13)).foregroundStyle(T.dim)
                                    Spacer(minLength: 0)
                                    Button("Reconnect") { store.reconnect(c.id) }.font(.system(size: 13, weight: .semibold)).foregroundStyle(T.accent).buttonStyle(.plain).frame(minHeight: 44)
                                }.padding(.horizontal, 14).glassCard(16)
                            }
                            Color.clear.frame(height: 1).id("end")
                        }.padding(.horizontal, 14).padding(.top, 16).padding(.bottom, 26)
                    }
                    // Words fade out under the header and above the usage rings instead of ending on a hard edge.
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 14 / max(1, viewport.size.height)),
                                                 .init(color: .black, location: 1 - 26 / max(1, viewport.size.height)), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .defaultScrollAnchor(.top, for: .alignment)
                    .scrollDismissesKeyboard(.interactively)
                    .onScrollPhaseChange { _, phase, context in
                        if phase == .tracking || phase == .interacting { pinned = false }
                        else if phase == .idle {
                            let g = context.geometry
                            pinned = g.contentOffset.y + g.containerSize.height >= g.contentSize.height + g.contentInsets.bottom - 60
                        }
                    }
                    .onChange(of: store.current?.messages.last?.text) { _, _ in follow(proxy) }
                    // Follow back to the bottom only when you send. A reply or a delivered message while you read earlier text leaves your place alone.
                    .onChange(of: store.current?.messages.count) { _, _ in if store.current?.messages.last?.isUser == true || pinned { pinned = true; follow(proxy) } }
                    .onChange(of: store.selected) { _, _ in pinned = store.scrollTarget == nil; if pinned { follow(proxy) } }
                    .onChange(of: store.scrollTarget) { _, target in jump(to: target, proxy) }
                    .onAppear { if store.scrollTarget != nil { pinned = false; DispatchQueue.main.async { jump(to: store.scrollTarget, proxy) } } else { pinned = true; DispatchQueue.main.async { follow(proxy) } } }
                } else {
                    ZStack {
                        if store.current?.incognito == true {
                            VStack(alignment: .leading, spacing: 8) {
                                Spacer()
                                Label("Incognito", systemImage: "eye.slash").font(.system(size: 13)).foregroundStyle(T.dim)
                                Text("Not saved. Gone when you close the app.").font(.system(size: 22, weight: .regular))
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 14)
                        } else {
                            // Always laid out, only faded, so the space does not shift when the first letter is typed.
                            VStack(alignment: .leading) {
                                Spacer()
                                Text("What should we work on today?").font(.system(size: 24, weight: .bold)).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.bottom, 6)
                                homeStatus.padding(.horizontal, 20).padding(.bottom, 14)
                            }
                            .opacity(draft.isEmpty ? 1 : 0).animation(.easeOut(duration: 0.15), value: draft.isEmpty)
                                .accessibilityHidden(!draft.isEmpty).accessibilityIdentifier("home-greeting")
                        }
                    }.foregroundStyle(T.text)
                }
            }
        }
    }
    private func follow(_ proxy: ScrollViewProxy) { if pinned { proxy.scrollTo("end", anchor: .bottom) } }
    /// Opens a search hit at the message that matched.
    private func jump(to id: String?, _ proxy: ScrollViewProxy) {
        guard let id else { return }
        pinned = false
        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .top) }
        store.scrollTarget = nil
    }
    /// First load, nothing yet, or models that could not be refreshed look different from each other.
    @ViewBuilder private var homeStatus: some View {
        if !store.online && store.catalog.all.isEmpty && !store.catalogLoading {
            Text("Not connected to your server yet. Your sessions are kept on this phone.").font(.system(size: 13)).foregroundStyle(T.dim)
        } else if store.catalogLoading && store.catalog.all.isEmpty {
            Label("Loading models and sessions", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 13)).foregroundStyle(T.dim)
        } else if store.catalogFailed {
            HStack(spacing: 10) {
                Text("Models could not be refreshed.").font(.system(size: 13)).foregroundStyle(T.dim)
                Button("Retry") { Task { await store.loadMeta() } }.font(.system(size: 13, weight: .semibold)).foregroundStyle(T.accent).buttonStyle(.plain).frame(minHeight: 44)
            }
        } else if store.visible.isEmpty {
            Text("Type below to start your first session.").font(.system(size: 13)).foregroundStyle(T.dim)
        }
    }
}

/// A short message that clears itself. Shown over the chat, and again inside any sheet that is open.
struct ToastBanner: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if !store.toast.isEmpty {
            VStack {
                Text(store.toast).font(.system(size: 12)).padding(.horizontal, 14).padding(.vertical, 8).background(T.menu, in: Capsule()).overlay(Capsule().stroke(T.line))
                    .accessibilityAddTraits(.updatesFrequently)
                Spacer()
            }.frame(maxWidth: .infinity).allowsHitTesting(false).transition(.opacity)
        }
    }
}

struct MessageRow: View {
    let m: Msg
    var provider: Prov = .claude
    var note: String? = nil
    var live = false
    var onGrow: () -> Void = {}
    @State private var showThinking = false
    @State private var copiedReply = false
    @State private var copyToken = 0
    @AppStorage(TextSize.key) private var textSize = "m"
    private var scale: CGFloat { TextSize.scale(textSize) }
    var body: some View {
        if m.isUser {
            UserBubble(text: m.text)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if m.activities.contains(where: { $0.title == "Context compacted" }) {
                    Label("Context compacted · system instructions retained", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 12)).foregroundStyle(T.dim)
                }
                if let route = m.route { Text(route).font(.system(size: 11)).foregroundStyle(T.faint) }
                if let th = m.thinking, !th.isEmpty { thinkingBox(th) }
                // A question block is the box's, not part of the words (also while it is still arriving).
                let parts: [ReplyPart] = ReplyPart.split(AskQ.strip(m.text), m.activities)
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    switch part {
                    case .words(let words): SmoothText(text: words, live: live && index == parts.count - 1, onGrow: onGrow).lineSpacing(4)
                    case .tools(let calls): CommandGroup(calls: calls).id(m.id + ":commands:" + (calls.first?.id ?? "")).padding(.bottom, 4)
                    }
                }
                if let q = m.ask {
                    Label(q.question + (q.options.isEmpty ? "" : "  [" + q.options.joined(separator: " / ") + "]"), systemImage: "questionmark.bubble").font(.system(size: 12)).foregroundStyle(T.dim)
                }
                if !m.done, let n = m.background { Label("Done · \(n) command\(n == 1 ? "" : "s") still running", systemImage: "checkmark.circle").font(.system(size: 12)).foregroundStyle(T.dim) }
                else if live { ThinkingView(since: m.created, provider: provider, note: note) }
                if let capability = m.capability { Label(capability, systemImage: "exclamationmark.shield").font(.system(size: 11)).foregroundStyle(Color.yellow) }
                if let s = m.stats { Text(s).font(.system(size: 11)).foregroundStyle(T.faint) }
                if m.done && !m.text.isEmpty {
                    Button {
                        UIPasteboard.general.string = AskQ.strip(m.text)
                        copiedReply = true; copyToken += 1
                        let token = copyToken
                        UIAccessibility.post(notification: .announcement, argument: "Reply copied")
                        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); if copyToken == token { copiedReply = false } }
                    } label: {
                        Label(copiedReply ? "Copied" : "Copy reply", systemImage: copiedReply ? "checkmark" : "document.on.document")
                            .font(.system(size: 12 * scale)).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(T.dim)
                }
            }.font(.system(size: 14 * TextSize.scale(textSize))).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }
    }
    /// The model's reasoning, folded away until you open it.
    private func thinkingBox(_ th: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeOut(duration: 0.15)) { showThinking.toggle() } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(showThinking ? 90 : 0))
                    Text(live && m.text.isEmpty ? "Thinking" : "Thought for a while").font(.system(size: 12 * scale))
                    Text("\((th.utf8.count + 3) / 4) tokens").font(.system(size: 11 * scale)).foregroundStyle(T.faint)
                    Spacer(minLength: 0)
                }.foregroundStyle(T.dim).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if showThinking {
                Text(th).font(.system(size: 12 * scale)).foregroundStyle(T.dim).padding(.leading, 12).overlay(alignment: .leading) { Rectangle().fill(T.line).frame(width: 2) }
            }
        }
    }
}

/// A disclosure whose whole header row (chevron, label, empty space) toggles it. Owns its own state.
struct FoldBox<Label: View, Content: View>: View {
    @State private var open: Bool
    @ViewBuilder let label: () -> Label
    @ViewBuilder let content: () -> Content
    init(startOpen: Bool = false, @ViewBuilder label: @escaping () -> Label, @ViewBuilder content: @escaping () -> Content) {
        _open = State(initialValue: startOpen); self.label = label; self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                    label()
                    Spacer(minLength: 0)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if open { content().padding(.leading, 16) }
        }
    }
}

struct CommandGroup: View {
    let calls: [Activity]
    @AppStorage(TextSize.key) private var textSize = "m"
    #if DEBUG
    private let startOpen = ProcessInfo.processInfo.environment["MC_COMMANDS_OPEN"] != nil
    #else
    private let startOpen = false
    #endif
    var body: some View {
        if calls.count > 1 {
            FoldBox(startOpen: startOpen, label: {
                Text("\(calls.count) commands" + (calls.contains { $0.status == "running" } ? " · running" : "") + (calls.contains { $0.status == "failed" } ? " · failed" : ""))
                    .font(.system(size: 12 * TextSize.scale(textSize))).foregroundStyle(T.dim)
            }) {
                VStack(spacing: 3) { ForEach(calls) { ActivityRow(a: $0) } }
            }
        } else {
            ForEach(calls) { ActivityRow(a: $0) }
        }
    }
}

struct ActivityRow: View {
    let a: Activity
    private var icon: String {
        let t = a.title.lowercased()
        return t.contains("bash") || t.contains("command") ? "terminal" : t.contains("edit") || t.contains("write") || t.contains("change") ? "square.and.pencil" : t.contains("read") ? "doc.text" : t.contains("search") || t.contains("grep") || t.contains("glob") ? "magnifyingglass" : "wrench.and.screwdriver"
    }
    /// One line per tool call; tap it to read the whole command.
    @State private var open = false
    @AppStorage(TextSize.key) private var textSize = "m"
    private var statusText: String { a.status == "running" ? "Still running" : a.status == "failed" ? "Failed" : a.status == "interrupted" ? "Interrupted" : "Completed, no output recorded" }
    var body: some View {
        let scale = TextSize.scale(textSize)
        Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9)).foregroundStyle(T.faint)
                Image(systemName: a.status == "failed" ? "xmark.circle" : icon).font(.system(size: 11)).foregroundStyle(a.status == "failed" ? T.del : T.dim).frame(width: 15)
                Text(a.title).font(.system(size: 12 * scale, weight: .medium)).foregroundStyle(a.status == "failed" ? T.del : T.text).lineLimit(open ? nil : 1).layoutPriority(1)
                if !a.detail.isEmpty {
                    Text(open ? a.detail : String(a.detail.prefix { $0 != "\n" })).font(.system(size: 11 * scale, design: .monospaced)).foregroundStyle(T.faint)
                        .lineLimit(open ? nil : 1).truncationMode(.tail)
                } else if open {
                    Text(statusText).font(.system(size: 11 * scale)).foregroundStyle(T.faint)
                }
                Spacer(minLength: 0)
                if a.status == "running" { ProgressView().controlSize(.mini).tint(T.dim) }
            }
            .padding(.horizontal, 8).frame(minHeight: 44).background(T.panel, in: RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).stroke(T.line))
        }.buttonStyle(.plain)
    }
}

/// Reveals a streaming reply a few characters at a time, each new bit fading in, so it flows instead of arriving in lumps.
struct SmoothText: View {
    let text: String
    var onGrow: () -> Void
    /// Characters shown so far; nil shows everything (finished replies).
    @State private var shown: Int?
    /// How long the shown text was at each recent step, so only the newest part is still fading.
    @State private var marks: [(count: Int, at: Date)] = []
    private static let fade = 0.35
    init(text: String, live: Bool, onGrow: @escaping () -> Void) {
        self.text = text; self.onGrow = onGrow; _shown = State(initialValue: live ? 0 : nil)
    }
    private var busy: Bool { shown.map { $0 < text.count || !marks.isEmpty } ?? false }
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.03, paused: !busy)) { context in
            MarkdownView(text: shown.map { $0 < text.count ? String(text.prefix($0)) : text } ?? text, fading: tail(context.date))
                .onChange(of: context.date) { _, now in step(now) }
        }
    }
    private func step(_ now: Date) {
        guard let n = shown else { return }
        // The newest mark older than the fade is kept: it is where the fully visible text ends.
        while marks.count > 1, now.timeIntervalSince(marks[1].at) >= Self.fade { marks.removeFirst() }
        if n < text.count {
            if marks.isEmpty { marks.append((n, .distantPast)) }
            // Takes a share of the backlog each step: gentle when close, quick when far behind.
            let next = min(text.count, n + max(2, (text.count - n) / 10))
            shown = next; marks.append((next, now)); onGrow()
        } else if marks.count == 1 || marks.last.map({ now.timeIntervalSince($0.at) >= Self.fade }) == true {
            marks = []
        }
    }
    /// Pieces counted back from the end of the shown text, newest first, with how visible each is.
    private func tail(_ now: Date) -> [FadePiece] {
        guard marks.count > 1 else { return [] }
        return (1..<marks.count).reversed().map { i in
            FadePiece(length: marks[i].count - marks[i - 1].count, opacity: min(1, max(0.05, now.timeIntervalSince(marks[i].at) / Self.fade)))
        }
    }
}

struct UsageBars: View {
    @EnvironmentObject var store: Store
    var open: () -> Void = {}
    struct R: Identifiable { let id: String; let name: String; let color: Color; let five: Double?; let week: Double?; let fiveReset: Int?; let weekReset: Int? }
    /// Orange is Jonathan's Claude, pink the father's (a login only the Mac reads), blue Codex.
    static func rings(_ store: Store) -> [R] {
        let dad = store.accountUsage.first { ["dad", "father"].contains(where: $0.label.lowercased().contains) } ?? store.accountUsage.first
        return [R(id: "claude", name: "Jonathan's Claude", color: T.accent, five: percent(store.usage["claude"]?["5h"]), week: percent(store.usage["claude"]?["week"]), fiveReset: store.usage["claude"]?["5h"]?.resetsAt, weekReset: store.usage["claude"]?["week"]?.resetsAt),
                R(id: "dad", name: "Dad's Claude", color: T.claudeFather, five: percent(dad?.five), week: percent(dad?.week), fiveReset: dad?.five?.resetsAt, weekReset: dad?.week?.resetsAt),
                R(id: "codex", name: "Codex", color: T.offline, five: percent(store.usage["codex"]?["5h"]), week: percent(store.usage["codex"]?["week"]), fiveReset: store.usage["codex"]?["5h"]?.resetsAt, weekReset: store.usage["codex"]?["week"]?.resetsAt)]
    }
    static func percent(_ w: UsageWin?) -> Double? {
        guard let w else { return nil }
        return Date().timeIntervalSince1970 * 1000 >= Double(w.resetsAt) ? 0 : min(100, w.percent)
    }
    static func spoken(_ r: R) -> String {
        func p(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) percent" } ?? "unknown" }
        return "\(r.name): 5 hour window \(p(r.five)), weekly window \(p(r.week))"
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            HStack(spacing: 8) {
                ForEach(Self.rings(store)) { r in ring(r, 46).accessibilityElement(children: .ignore).accessibilityLabel(Self.spoken(r)) }
                if let c = store.credits { balance(c.left).accessibilityElement(children: .ignore).accessibilityLabel(String(format: "OpenRouter balance $%.2f", c.left)) }
            }
            .padding(.leading, 14).padding(.trailing, 8).padding(.top, 4).padding(.bottom, 2)
            .contentShape(Rectangle()).onTapGesture(perform: open)
            .accessibilityElement(children: .contain)
            .accessibilityAction(named: "Show usage details", open)
        }
        .task { while !Task.isCancelled { await store.reloadUsage(); try? await Task.sleep(nanoseconds: 45_000_000_000) } }
    }
    /// Dollars over cents, like the Mac: $24 on top, .78 below.
    private func balance(_ left: Double) -> some View {
        let parts = String(format: "$%.2f", left).split(separator: ".", maxSplits: 1).map(String.init)
        return VStack(spacing: -1) {
            Text(parts.first ?? "").font(.system(size: 14, weight: .semibold).monospacedDigit())
            Text("." + (parts.count > 1 ? parts[1] : "00")).font(.system(size: 10.5, weight: .medium).monospacedDigit()).opacity(0.7)
        }.foregroundStyle(left < 2 ? T.del : T.text).lineLimit(1).fixedSize().padding(.leading, 2)
    }
    private func ring(_ r: R, _ size: CGFloat) -> some View {
        let five = (r.five ?? 0) / 100, week = (r.week ?? 0) / 100
        return ZStack {
            Circle().inset(by: 2).stroke(r.color.opacity(0.2), lineWidth: 4)
            Circle().inset(by: 2).trim(from: 0, to: max(five > 0 ? 0.03 : 0, min(1, five))).stroke(r.color, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
            Circle().inset(by: 8).stroke(r.color.opacity(0.14), lineWidth: 3)
            Circle().inset(by: 8).trim(from: 0, to: min(1, week)).stroke(r.color.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
            Text(r.five.map { "\(Int($0.rounded()))" } ?? "-").font(.system(size: 13, weight: .bold).monospacedDigit()).foregroundStyle(T.text)
        }.frame(width: size, height: size)
    }
}

/// What the rings mean in words: each account, each window, how much is used and when it resets, with one refresh and a link to the history.
struct UsageDetailSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var showingHistory = false
    var body: some View {
        if showingHistory { UsageHistoryPage(back: { showingHistory = false }) }
        else {
            SheetFrame(title: "Usage", trailing: AnyView(Button("Done") { dismiss() }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).frame(minWidth: 44, minHeight: 44))) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(UsageBars.rings(store)) { r in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) { Circle().fill(r.color).frame(width: 10, height: 10); Text(r.name).font(.system(size: 15, weight: .medium)) }
                                line("5 hour window", r.five, r.fiveReset)
                                line("Weekly window", r.week, r.weekReset)
                            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).glassCard()
                        }
                        if let c = store.credits {
                            Text(String(format: "OpenRouter balance $%.2f of $%.2f", c.left, c.total)).font(.system(size: 13)).foregroundStyle(T.dim)
                        }
                        Button { Task { await store.refreshUsageAll() } } label: {
                            Label(store.usageRefreshing ? "Checking…" : "Refresh usage", systemImage: "arrow.clockwise").font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                                .glassShape(Capsule(), interactive: true, fallback: T.raised).foregroundStyle(T.text)
                        }.buttonStyle(.plain).disabled(store.usageRefreshing)
                        if !store.usageStatus.isEmpty { Text(store.usageStatus).font(.system(size: 12)).foregroundStyle(T.dim).accessibilityAddTraits(.updatesFrequently) }
                        Button { showingHistory = true } label: {
                            Label("Usage history", systemImage: "chart.bar").font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                                .glassShape(Capsule(), interactive: true, fallback: T.raised).foregroundStyle(T.text)
                        }.buttonStyle(.plain)
                    }.padding(16)
                }
            }
        }
    }
    private func line(_ title: String, _ percent: Double?, _ reset: Int?) -> some View {
        HStack {
            Text(title).font(.system(size: 13)).foregroundStyle(T.dim)
            Spacer(minLength: 8)
            Text(percent.map { "\(Int($0.rounded()))% used" } ?? "No reading").font(.system(size: 13).monospacedDigit())
            if let reset, percent != nil { Text("resets in " + leftString(reset)).font(.system(size: 12)).foregroundStyle(T.faint) }
        }
    }
}

struct Drawer: View {
    @EnvironmentObject var store: Store
    @Environment(\.openURL) private var openURL
    let close: () -> Void, openSettings: () -> Void
    @State private var renaming: Chat?
    @State private var newTitle = ""
    @State private var projectEditing: Project?
    @State private var newProject = false
    @State private var query = ""
    @State private var filter: RecentsFilter = .all
    @State private var chatMenu: Chat?
    @State private var projectMenu: Project?
    @State private var deleting: Chat?
    private var projectsShown: [Project] {
        searchTerm.isEmpty ? store.liveProjects : store.liveProjects.filter { $0.name.localizedStandardContains(searchTerm) || ($0.folder ?? "").localizedStandardContains(searchTerm) }
    }
    private enum RecentsFilter: String, CaseIterable {
        case all = "All sessions", folder = "This folder", working = "Working", archived = "Archived"
    }

    private var searchTerm: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// One flat list, newest first.
    private var chats: [Chat] {
        let base = filter == .archived ? store.archived : store.visible
        let leads = store.leadChatIDs
        return base.filter { chat in
            // A project's lead stays out of the plain list, but a search can still find it.
            if leads.contains(chat.id) && searchTerm.isEmpty { return false }
            if filter == .folder && chat.folder != store.folder { return false }
            if filter == .working && !chat.working && !store.running.contains(chat.id) { return false }
            return searchTerm.isEmpty || chat.title.localizedStandardContains(searchTerm)
                || chat.folder.localizedStandardContains(searchTerm)
                || ChatSearch.snippet(in: chat, for: searchTerm) != nil
        }.sorted { $0.updated > $1.updated }
    }

    /// Claude Duet's own app uses the aibo:// link; if nothing on this phone answers it, the website opens instead.
    private func openDuet() {
        guard let app = URL(string: "aibo://"), let web = URL(string: "https://claude.ai") else { return }
        UIApplication.shared.open(app, options: [:]) { ok in if !ok { UIApplication.shared.open(web) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { openDuet() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.2.wave.2").font(.system(size: 13)).frame(width: 18)
                    Text("Claude Duet").font(.system(size: 13, weight: .medium))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.forward").font(.system(size: 9)).foregroundStyle(T.faint)
                }.foregroundStyle(T.dim).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).glassShape(RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true, fallback: T.raised.opacity(0.5))
                .padding(.horizontal, 10).padding(.top, 6)
            HStack(spacing: 0) {
                navRow("plus.app", "New") { store.newChat(); close() }
                let canGoBack = store.historyTarget(-1) != nil
                let canGoForward = store.historyTarget(1) != nil
                if canGoBack || canGoForward {
                    historyButton("chevron.left", "Back to previous chat", step: -1, enabled: canGoBack)
                    historyButton("chevron.right", "Forward to next chat", step: 1, enabled: canGoForward)
                }
            }
            .padding(.trailing, 10)
            navRow("folder.badge.plus", "New project") { newProject = true }
            recents
            VStack(spacing: 0) {
                navRow("eye.slash", "New incognito session") { store.newChat(incognito: true); close() }
                navRow("gearshape", "Settings", openSettings)
            }.padding(.top, 2)
        }
        .frame(width: min(UIScreen.main.bounds.width * 0.84, 340)).frame(maxHeight: .infinity).background(T.sidebar.ignoresSafeArea())
        .overlay(alignment: .trailing) { Rectangle().fill(T.line).frame(width: 1).ignoresSafeArea() }
        .alert("Rename session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $newTitle); Button("Save") { let t = newTitle.trimmingCharacters(in: .whitespacesAndNewlines); if let r = renaming, !t.isEmpty { store.rename(r.id, t) } }; Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $chatMenu) { c in
            GlassActionSheet(title: c.title, rows: [
                ActionRow(icon: "pencil", title: "Rename") { renaming = c; newTitle = c.title },
                c.archived ? ActionRow(icon: "tray.and.arrow.up", title: "Restore") { store.unarchive(c.id) } : ActionRow(icon: "archivebox", title: "Archive") { store.archive(c.id) },
                ActionRow(icon: "trash", title: "Delete", destructive: true) { deleting = c }
            ]).presentationDetents([.height(300)]).presentationBackground(T.menu).presentationCornerRadius(GlassKit.cardRadius + 6)
        }
        .sheet(item: $projectMenu) { p in
            GlassActionSheet(title: p.name, rows: [
                ActionRow(icon: "slider.horizontal.3", title: "Edit project") { projectEditing = p },
                ActionRow(icon: "minus.circle", title: "Remove project", destructive: true) { store.deleteProject(p.id) }
            ]).presentationDetents([.height(250)]).presentationBackground(T.menu).presentationCornerRadius(GlassKit.cardRadius + 6)
        }
        .confirmationDialog("Delete this session?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { c in
            Button("Delete", role: .destructive) { store.delete(c.id) }
            Button("Cancel", role: .cancel) {}
        } message: { c in Text("\(c.title) will be removed from this phone and your server.") }
        .sheet(item: $projectEditing) { p in
            ProjectSheet(project: p).environmentObject(store).presentationDetents([.large]).presentationBackground(T.menu)
        }
        .sheet(isPresented: $newProject) {
            ProjectSheet(project: nil, onCreate: { close() }).environmentObject(store).presentationDetents([.large]).presentationBackground(T.menu)
        }
    }

    private func navRow(_ icon: String, _ title: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15)).frame(width: 18)
                Text(title).font(.system(size: 14, weight: .medium))
                Spacer(minLength: 0)
            }.foregroundStyle(T.dim).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.horizontal, 10)
    }

    private func historyButton(_ icon: String, _ title: String, step: Int, enabled: Bool) -> some View {
        Button { store.navigate(step); close() } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? T.dim : T.faint.opacity(0.5))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!enabled).accessibilityLabel(title)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(T.dim)
            TextField("Search titles and what was said", text: $query).autocorrectionDisabled()
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(T.faint).frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel("Clear search")
            }
        }.font(.system(size: 14)).padding(.leading, 12).frame(minHeight: 44).glassWell(12)
    }

    private var recents: some View {
        List {
            searchField.padding(.horizontal, 12).padding(.top, 2)
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden)
            if filter == .all && (searchTerm.isEmpty || !projectsShown.isEmpty) {
                HStack {
                    sectionTitle("Projects"); Spacer()
                    Button { newProject = true } label: { Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(T.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("New project")
                }.listRowInsets(drawerInsets).listRowBackground(Color.clear).listRowSeparator(.hidden)
                ForEach(projectsShown) { p in
                    Button { store.openProject(p.id); close() } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 12)).foregroundStyle(T.dim).frame(width: 18).padding(.top, 2)
                            Text(p.name).font(.system(size: 14)).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            if let lid = p.leadChat, store.running.contains(lid) { ProgressView().controlSize(.mini) }
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(T.text)
                    .listRowInsets(drawerInsets).listRowBackground(selectedBackground(p.leadChat == store.selected)).listRowSeparator(.hidden)
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in projectMenu = p })
                }
            }
            HStack {
                sectionTitle(filter == .all ? "Chats" : filter.rawValue); Spacer()
                Menu {
                    Picker("Chat filter", selection: $filter) {
                        ForEach(RecentsFilter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: "line.3.horizontal.decrease").font(.system(size: 12)).foregroundStyle(filter == .all ? T.dim : T.text)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Chat filter: " + filter.rawValue)
            }.listRowInsets(drawerInsets).listRowBackground(Color.clear).listRowSeparator(.hidden)
            rows(chats)
            if chats.isEmpty {
                Text(filter == .archived ? "No archived sessions" : searchTerm.isEmpty && filter == .all ? "Your sessions will appear here" : "No matching chats")
                    .font(.system(size: 12)).foregroundStyle(T.faint)
                    .listRowInsets(drawerInsets).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain).listRowSpacing(0).environment(\.defaultMinListRowHeight, 44)
        .contentMargins(.vertical, 0, for: .scrollContent).scrollContentBackground(.hidden)
    }

    private var drawerInsets: EdgeInsets { EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12) }

    private func folderName(_ c: Chat) -> String? {
        if let p = store.leadProject(of: c) { return p.name }
        return c.folder.isEmpty ? nil : c.folder.split(separator: "/").last.map(String.init)
    }
    private func selectedBackground(_ on: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? T.selected : Color.clear).padding(.horizontal, 6)
    }
    private func sectionTitle(_ t: String) -> some View { Text(t).font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim).accessibilityAddTraits(.isHeader) }
    @ViewBuilder private func rows(_ list: [Chat]) -> some View {
        ForEach(list) { c in
            Button { store.open(c.id); if !searchTerm.isEmpty, let hit = ChatSearch.snippet(in: c, for: searchTerm) { store.scrollTarget = hit.id }; close() } label: {
                HStack(spacing: 9) {
                    SourceBar(provider: c.model.provider, height: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) { if c.incognito { Image(systemName: "eye.slash").font(.system(size: 10)).foregroundStyle(T.dim) }; Text(c.title).font(.system(size: 14)).lineLimit(searchTerm.isEmpty ? 1 : 3) }
                        if !searchTerm.isEmpty, !c.title.localizedStandardContains(searchTerm), let found = ChatSearch.snippet(in: c, for: searchTerm) {
                            Text((folderName(c).map { $0 + " · " } ?? "") + "\(found.speaker): \(found.text)").font(.system(size: 11)).foregroundStyle(T.dim).lineLimit(3)
                        } else {
                            Text("\(c.model.name.replacingOccurrences(of: "Claude ", with: "")) · \(ageString(c.updated))").font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1)
                        }
                    }
                    Spacer()
                    if store.running.contains(c.id) { ProgressView().controlSize(.mini) }
                }.padding(.vertical, 6).frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(T.text)
            .listRowInsets(drawerInsets).listRowBackground(selectedBackground(c.id == store.selected)).listRowSeparator(.hidden)
            // Archive is the quick swipe; Delete needs a deliberate tap and a confirmation.
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if c.archived { Button("Restore") { store.unarchive(c.id) }.tint(.gray) } else { Button("Archive") { store.archive(c.id) }.tint(.gray) }
                Button("Delete", role: .destructive) { deleting = c }
            }
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in chatMenu = c })
        }
    }
}

/// Claude Code style status line: a turning star, a playful word that changes every few seconds, and the time so far.
/// While a local model is loading, the server's note is shown instead of the word.
struct ThinkingView: View {
    let since: Int
    var provider: Prov = .claude
    var note: String? = nil
    private static let words = ["Thinking", "Dilly-dallying", "Pondering", "Noodling", "Cogitating", "Percolating", "Ruminating", "Mulling", "Simmering", "Brewing",
        "Puttering", "Tinkering", "Musing", "Marinating", "Wrangling", "Hatching", "Scheming", "Fiddling", "Spelunking", "Conjuring", "Meandering", "Whirring"]
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.05)) { ctx in
            let t = max(0, ctx.date.timeIntervalSince1970 - Double(since) / 1000)
            let word = note ?? Self.words[(Int(t / 3.2) + abs(since) % Self.words.count) % Self.words.count] + "…"
            HStack(spacing: 8) {
                // A drawn symbol keeps the tint consistent with the active source.
                Image(systemName: "asterisk").font(.system(size: 14, weight: .bold)).foregroundStyle(T.source(provider))
                    .rotationEffect(.degrees(t * 90)).scaleEffect(1 + 0.12 * sin(t * 4)).frame(width: 18, height: 18)
                    .accessibilityIdentifier("thinking-indicator").accessibilityValue(provider.rawValue)
                Text(word).font(.system(size: 13)).foregroundStyle(T.dim)
                    .overlay(alignment: .leading) {
                        Text(word).font(.system(size: 13)).foregroundStyle(T.text)
                            .mask(GeometryReader { g in LinearGradient(colors: [.clear, .white, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 60)
                                .offset(x: (CGFloat(t.truncatingRemainder(dividingBy: 1.6)) / 1.6) * (g.size.width + 60) - 60) })
                    }.lineLimit(2)
                Text(ElapsedTime.text(t)).font(.system(size: 11).monospacedDigit()).foregroundStyle(T.faint)
            }.padding(.vertical, 1)
        }
    }
}

/// Window-level swipe-down recognizer: SwiftUI drag gestures never fire over scroll views or text fields,
/// so this UIKit pan sits on the window, watches alongside everything else, and never blocks touches.
final class KeyboardSwipe: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardSwipe()
    private var installed = false, shown = false
    func install() {
        guard !installed else { return }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in self?.shown = true }
        nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in self?.shown = false }
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: { $0.isKeyWindow })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first else { return }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.cancelsTouchesInView = false; pan.delaysTouchesBegan = false; pan.delaysTouchesEnded = false
        pan.delegate = self
        window.addGestureRecognizer(pan)
        installed = true
    }
    @objc private func pan(_ g: UIPanGestureRecognizer) {
        guard shown, g.state == .changed || g.state == .ended else { return }
        // Only for a swipe on the chat itself: not inside a text editor, and not while a sheet is open.
        if g.view?.window?.rootViewController?.presentedViewController != nil { return }
        let t = g.translation(in: g.view), v = g.velocity(in: g.view)
        let here = g.location(in: g.view), began = CGPoint(x: here.x - t.x, y: here.y - t.y)
        var hit = g.view?.hitTest(began, with: nil)
        while let view = hit { if view is UITextView || view is UITextField { return }; hit = view.superview }
        if t.y > 24, t.y > abs(t.x) * 0.8, v.y > -50 { Keyboard.hide(); shown = false }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

enum Keyboard {
    /// Lowers the keyboard whatever has focus (also works when the field's own focus state is out of sync).
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        for scene in UIApplication.shared.connectedScenes { (scene as? UIWindowScene)?.windows.forEach { $0.endEditing(true) } }
    }
}

/// Pixel robot that paces back and forth in the free space beside the usage rings while a reply is running.
/// It stands on a flat baseline that lines up with the bottom of the rings, moves only sideways, and rests briefly at each end.
struct PhoneMascot: View {
    @EnvironmentObject var store: Store
    private static let body = ["....##....", "..######..", "..#.##.#..", "..######..", ".########.", ".#.####.#."]
    private static let legsA = ["...#..#...", "..##..##.."], legsB = ["...#..#...", "...##.##.."], legsStand = ["...#..#...", "...#..#..."]
    static let ringSize: CGFloat = 46
    private var working: Bool { store.current.map { store.running.contains($0.id) } ?? false }
    var body: some View {
        GeometryReader { geo in
            if working {
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    let w: CGFloat = 16, speed = 38.0, pause = 0.9
                    let travel = max(1, geo.size.width - w - 8)
                    let leg = Double(travel) / speed
                    let p = t.truncatingRemainder(dividingBy: 2 * (leg + pause))
                    // right, rest, left, rest
                    let (d, facingRight, moving): (Double, Bool, Bool) =
                        p < leg ? (p * speed, true, true)
                        : p < leg + pause ? (Double(travel), true, false)
                        : p < 2 * leg + pause ? (Double(travel) - (p - leg - pause) * speed, false, true)
                        : (0, false, false)
                    let rows = Self.body + (!moving ? Self.legsStand : Int(t * 6) % 2 == 0 ? Self.legsA : Self.legsB)
                    ZStack(alignment: .bottomLeading) {
                        Rectangle().fill(T.line).frame(width: geo.size.width - 8, height: 1).offset(x: 4)
                        Canvas { ctx, _ in
                            let cell = w / CGFloat(rows.count)
                            for (y, row) in rows.enumerated() { for (cx, ch) in row.enumerated() where ch != "." {
                                ctx.fill(Path(CGRect(x: CGFloat(cx) * cell, y: CGFloat(y) * cell, width: cell + 0.2, height: cell + 0.2)), with: .color(T.accent)) } }
                        }
                        .frame(width: w, height: w)
                        .scaleEffect(x: facingRight ? 1 : -1, y: 1)
                        .offset(x: 4 + CGFloat(d).rounded(), y: -1)
                    }.frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
                }
            }
        }.frame(height: Self.ringSize).accessibilityHidden(true).allowsHitTesting(false)
    }
}
