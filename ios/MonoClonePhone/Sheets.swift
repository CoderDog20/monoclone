import SwiftUI

/// Same glass look as the Mac's GlassKit: big continuous cards, quiet wells inside them, no outlines.
enum GlassKit {
    static let cardRadius: CGFloat = 22
    static let innerRadius: CGFloat = 14
    static let controlRadius: CGFloat = 12
}
extension View {
    func glassCard(_ radius: CGFloat = GlassKit.cardRadius) -> some View {
        glassShape(RoundedRectangle(cornerRadius: radius, style: .continuous), fallback: T.panel)
    }
    func glassWell(_ radius: CGFloat = GlassKit.controlRadius) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.06)))
    }
}

struct SheetFrame<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    var leading: AnyView? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            HStack { leading; Text(title).font(.system(size: 15, weight: .semibold)); Spacer(); trailing }.padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 10)
            content
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(T.menu.ignoresSafeArea()).foregroundStyle(T.text)
    }
}

struct MenuRow<Trailing: View>: View {
    var icon: String? = nil
    let title: String
    var detail: String? = nil
    var checked = false
    var tint: Color = T.text
    let action: () -> Void
    @ViewBuilder var trailing: Trailing
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 16)).foregroundStyle(tint).frame(width: 24) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15)).lineLimit(2).multilineTextAlignment(.leading)
                    if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(T.faint).multilineTextAlignment(.leading) }
                }
                Spacer(minLength: 6)
                trailing
                if checked { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
            }.padding(.horizontal, 12).padding(.vertical, detail == nil ? 0 : 6).frame(minHeight: 44).background(RoundedRectangle(cornerRadius: GlassKit.controlRadius, style: .continuous).fill(checked ? T.selected : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(tint).padding(.horizontal, 6)
    }
}
extension MenuRow where Trailing == EmptyView {
    init(icon: String? = nil, title: String, detail: String? = nil, checked: Bool = false, tint: Color = T.text, action: @escaping () -> Void) {
        self.init(icon: icon, title: title, detail: detail, checked: checked, tint: tint, action: action) { EmptyView() }
    }
}

struct ActionRow: Identifiable {
    let id = UUID()
    let icon: String, title: String
    var destructive = false
    let run: () -> Void
}

/// Long-press menu for drawer rows, in the same glass card and row style as every other sheet.
struct GlassActionSheet: View {
    let title: String
    let rows: [ActionRow]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        SheetFrame(title: title) {
            VStack(spacing: 2) {
                ForEach(rows) { r in
                    MenuRow(icon: r.icon, title: r.title, tint: r.destructive ? T.del : T.text) {
                        dismiss()
                        // Alerts and dialogs that follow wait for this sheet to finish leaving.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { r.run() }
                    }.accessibilityLabel(r.title)
                }
            }.padding(.vertical, 8).glassCard().padding(.horizontal, 12).padding(.top, 4)
            Spacer(minLength: 0)
        }
    }
}

struct PermSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @AppStorage("chat.planMode") private var planMode = false
    @AppStorage("chat.webSearch") private var webSearch: Bool?
    /// Same row as every other menu: symbol, name, what it allows, checkmark when on.
    private func tile(_ icon: String, _ label: String, detail: String? = nil, tint: Color = T.text, on: Bool, _ action: @escaping () -> Void) -> some View {
        MenuRow(icon: icon, title: label, detail: detail, checked: on, tint: tint, action: action).accessibilityLabel(label + (detail.map { ". " + $0 } ?? "")).accessibilityAddTraits(on ? .isSelected : [])
    }
    var body: some View {
        SheetFrame(title: "Permissions") {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Perm.allCases, id: \.self) { p in
                        tile(p.icon, p.title, detail: p.detail, tint: p == .full ? Color.yellow : T.text, on: store.shownPerm == p) { store.choosePerm(p); store.persist(); dismiss() }
                    }
                    do {
                        Label("Full access runs anything without asking, including commands that change or delete files.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12)).foregroundStyle(Color.yellow).padding(.horizontal, 18).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if store.catalog.webSearch, store.model.provider == .ollama || store.model.provider == .openrouter {
                        let enabled = webSearch ?? (store.model.provider == .ollama)
                        Divider().overlay(T.line).padding(.vertical, 6).padding(.horizontal, 18)
                        tile("globe", "Web search", detail: "Let the model search and read public pages.", on: enabled) { webSearch = !enabled; dismiss() }
                    }
                }.padding(.vertical, 8).glassCard().padding(.horizontal, 12).padding(.top, 4)
            }
        }
    }
}

struct EffortPopover: View {
    @EnvironmentObject var store: Store
    private let barHeight: CGFloat = 36, knob: CGFloat = 44
    var body: some View {
        let levels = store.levels
        let idx = max(0, levels.firstIndex(of: store.effort) ?? 0)
        VStack(spacing: 18) {
            Text(EffortName.label(store.effort)).font(.system(size: 20, weight: .medium))
                .padding(.horizontal, 14).padding(.vertical, 6)
                .glassWell()
            GeometryReader { g in
                // The knob stays inside the bar, so the ends are inset by half its width.
                let inset = knob / 2, span = max(1, g.size.width - knob)
                let x: (Int) -> CGFloat = { k in inset + (levels.count > 1 ? span * CGFloat(k) / CGFloat(levels.count - 1) : 0) }
                ZStack(alignment: .leading) {
                    Capsule().fill(T.raised).frame(height: barHeight)
                    Capsule().fill(T.toggle).frame(width: x(idx) + inset, height: barHeight)
                    ForEach(0..<levels.count, id: \.self) { k in
                        Circle().fill(Color.white.opacity(k <= idx ? 0.45 : 0.3)).frame(width: 6, height: 6).offset(x: x(k) - 3)
                    }
                    Circle().fill(.white).frame(width: knob, height: knob).shadow(color: .black.opacity(0.35), radius: 3, y: 1).offset(x: x(idx) - inset)
                }.frame(height: knob).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let f = min(1, max(0, (v.location.x - inset) / span)); let i = Int((f * CGFloat(max(1, levels.count - 1))).rounded())
                    select(i, from: levels)
                }.onEnded { _ in store.persist() })
            }.frame(height: knob)
                .accessibilityElement()
                .accessibilityLabel("Effort")
                .accessibilityValue(EffortName.label(store.effort))
                .accessibilityIdentifier("effort-slider")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: select(idx + 1, from: levels)
                    case .decrement: select(idx - 1, from: levels)
                    @unknown default: break
                    }
                    store.persist()
                }
        }.padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 14).frame(maxWidth: .infinity).foregroundStyle(T.text)
    }

    private func select(_ index: Int, from levels: [String]) {
        guard levels.indices.contains(index), levels[index] != store.effort else { return }
        store.effort = levels[index]
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

/// Small labels for what a model can do. They wrap onto a second line when the row is narrow.
struct CapabilityTags: View {
    let vision: Bool, thinking: Bool
    var makes = false, hears = false
    private var tags: [(String, String, Color)] {
        var out: [(String, String, Color)] = []
        if vision { out.append(("Vision", "eye", Color(red: 0.45, green: 0.75, blue: 1.0))) }
        if thinking { out.append(("Thinking", "brain", Color(red: 0.95, green: 0.78, blue: 0.35))) }
        if makes { out.append(("Makes images", "paintbrush", T.cloud)) }
        if hears { out.append(("Audio", "waveform", T.local)) }
        return out
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { ForEach(tags, id: \.0) { tag($0.0, $0.1, $0.2) } }.fixedSize()
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) { ForEach(Array(tags.prefix(2)), id: \.0) { tag($0.0, $0.1, $0.2) } }
                HStack(spacing: 4) { ForEach(Array(tags.dropFirst(2)), id: \.0) { tag($0.0, $0.1, $0.2) } }
            }
        }
    }
    private func tag(_ title: String, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 3) { Image(systemName: icon).font(.system(size: 8, weight: .semibold)); Text(title).font(.system(size: 9.5, weight: .medium)) }
            .foregroundStyle(color).padding(.horizontal, 5).frame(height: 16).background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
    }
}

/// One model line. The name scrolls sideways when it is too long for the row.
struct ModelLine: View {
    let m: ModelRef
    var showPrice = true
    /// Speed on your server, then in blue and parentheses the speed if it ran fully offline on this iPhone.
    @ViewBuilder private var speedLabel: some View {
        HStack(spacing: 4) {
            if let s = m.pcSpeed { Text("\(s.measured ? "" : "~")\(Int(s.value.rounded())) tok/s").foregroundStyle(T.text.opacity(0.85)) }
            if let p = m.phoneSpeed { Text("(~\(max(1, Int(p.rounded()))) tok/s)").foregroundStyle(T.offline) }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) { Text(m.name).font(.system(size: 14)).lineLimit(1).fixedSize() }
            // On their own line so they never squeeze the name.
            if m.vision == true || m.thinking == true || m.makesImages || m.hearsAudio { CapabilityTags(vision: m.vision == true, thinking: m.thinking == true, makes: m.makesImages, hears: m.hearsAudio) }
            // Two short lines, so nothing is cut off on a narrow screen.
            HStack(spacing: 8) {
                if m.provider != .claude && m.provider != .codex { Text(m.sizeInfo ?? "Size not listed").foregroundStyle(m.sizeInfo == nil ? T.faint : T.dim) }
                if m.provider == .ollama || m.provider == .openrouter { Text(m.quant ?? "quant n/a").foregroundStyle(m.quant == nil ? T.faint : T.dim) }
                if m.provider == .ollama { speedLabel }
            }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.8)
            if m.provider == .ollama || m.provider == .openrouter {
                HStack(spacing: 8) {
                    if m.provider == .ollama, let c = m.ctxFit ?? m.ctxFitSpill { Text("\(ModelRef.ctxText(c)) ctx" + (m.ctxFit == nil ? " (CPU)" : "")) }
                    if showPrice, m.provider == .openrouter { Text("in \(price(m.inPrice)) · out \(price(m.outPrice))") }
                    if let c = m.ctx, m.provider == .openrouter { Text(c >= 1_000_000 ? String(format: "%.1fM ctx", Double(c) / 1e6) : "\(c / 1000)K ctx") }
                }.font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

struct ModelSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var tab = ""
    @State private var query = ""
    @State private var info: InfoItem?
    @State private var sub = "All"
    @AppStorage("model.sort") private var sortRaw = ModelSort.smart.rawValue
    @AppStorage("model.group") private var groupRaw = ModelGroup.maker.rawValue
    private let tabs: [(String, String)] = [("all", "square.stack.3d.up"), ("fav", "star"), ("claude", "sparkle"), ("codex", "openai"), ("ollama", "desktopcomputer"), ("openrouter", "cloud")]
    private static let tabNames = ["all": "All models", "fav": "Starred", "claude": "Claude Code", "codex": "Codex", "ollama": "Local models", "openrouter": "Cloud models"]
    private var current: String { tab.isEmpty ? store.model.provider.rawValue : tab }

    private var list: [ModelRef] {
        var items = store.catalog.all.filter { $0.provider != .openrouter || store.isEnabled($0) }
        items += store.customCloud
        if current == "fav" { items = items.filter(store.isFav) } else if current != "all" { items = items.filter { $0.provider.rawValue == current } }
        if !query.isEmpty { items = items.filter { ModelSearch.score(query, $0) != nil } }
        return items
    }
    private var group: ModelGroup { ModelGroup.saved(groupRaw) }
    private var subTabs: [String] { current == "fav" || current == "all" ? [] : ModelOrg.tabs(list, group) }
    private var shown: [ModelRef] {
        let sort = ModelSort(rawValue: sortRaw) ?? .smart
        // Starred tab: by source first (Claude, Codex, local, cloud), each most capable first.
        if current == "fav" || current == "all" { return ModelOrg.byProvider(list, sort) }
        let base = sub == "All" || !subTabs.contains(sub) ? list : list.filter { ModelOrg.belongs($0, group, sub) }
        return ModelOrg.sorted(base, sort)
    }
    var body: some View {
        SheetFrame(title: "Models") { picker }
            .sheet(item: $info) { ModelDetailSheet(m: $0.m).presentationDetents([.large]).presentationBackground(T.menu) }
    }
    private var picker: some View {
        Group {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(tabs, id: \.0) { t in
                        let tint: Color = t.0 == "fav" ? .yellow : t.0 == "all" ? T.text : T.source(Prov(rawValue: t.0) ?? .claude)
                        Button { tab = t.0; sub = "All" } label: {
                            Group { if t.0 == "claude" { ClaudeMark().frame(width: 16, height: 16) } else if t.0 == "codex" { Image("OpenAIMark").resizable().renderingMode(.template).scaledToFit().frame(width: 16, height: 16) } else { Image(systemName: t.1).font(.system(size: 14, weight: .semibold)) } }.frame(maxWidth: .infinity).frame(height: 44)
                                .foregroundStyle(tint)
                                .background(Capsule().fill(tint.opacity(current == t.0 ? 0.28 : 0.08)).frame(height: 34))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(Self.tabNames[t.0] ?? t.0).accessibilityAddTraits(current == t.0 ? .isSelected : [])
                    }
                }.padding(.horizontal, 12)
                if current == "ollama" || current == "fav" || current == "all" {
                    HStack(spacing: 4) {
                        Text("tok/s on your server, ~ means estimated.").foregroundStyle(T.faint)
                        Text("(Blue) = could run offline on this iPhone.").foregroundStyle(T.offline)
                    }.font(.system(size: 10.5)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 18).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(T.dim)
                    TextField("Search", text: $query).font(.system(size: 14)).textInputAutocapitalization(.never).autocorrectionDisabled()
                }.padding(.horizontal, 10).frame(height: 44).background(RoundedRectangle(cornerRadius: 8).fill(T.raised)).padding(.horizontal, 12)
                SortGroupBar(tabs: subTabs.isEmpty ? ["All"] : subTabs, sub: $sub, showGroupMenu: current != "claude" && current != "codex" && current != "all" && current != "fav")
                CatalogStatus()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown, id: \.key) { m in row(m) }
                        if list.isEmpty {
                            VStack(spacing: 10) {
                                Text(empty).font(.system(size: 13)).foregroundStyle(T.faint).multilineTextAlignment(.center)
                                if !query.isEmpty { Button("Clear search") { query = "" }.font(.system(size: 14, weight: .semibold)).foregroundStyle(T.accent).frame(minHeight: 44) }
                            }.padding(24).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }
    private var empty: String {
        // A search with no hits is not an empty catalog.
        if !query.isEmpty { return "No models match \"" + query + "\"." }
        return switch current {
        case "fav": "Star a model to keep it here."
        case "openrouter": "No cloud models yet. Add them in Settings, under Models."
        case "ollama": "No local models found on your server."
        case "all": "No models yet."
        default: "No models."
        }
    }
    private func row(_ m: ModelRef) -> some View {
        HStack(spacing: 8) {
            SourceBar(provider: m.provider, height: 26)
            Button { store.pick(m); dismiss() } label: {
                ModelLine(m: m).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(m.name).accessibilityAddTraits(m.key == store.model.key ? .isSelected : [])
            if m.key == store.model.key { Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)) }
            Button { info = InfoItem(m: m) } label: { Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(T.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Details for " + m.name)
            Button { store.toggleFav(m) } label: { Image(systemName: store.isFav(m) ? "star.fill" : "star").font(.system(size: 14)).foregroundStyle(store.isFav(m) ? Color.yellow : T.faint).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
                .accessibilityLabel(store.isFav(m) ? "Unstar " + m.name : "Star " + m.name)
        }.padding(.horizontal, 12).padding(.vertical, 5).background(RoundedRectangle(cornerRadius: 8).fill(m.key == store.model.key ? T.selected : .clear)).padding(.horizontal, 6)
    }
}

/// Shows when the model list is loading or could not be refreshed, with Retry. Saved rows stay on screen.
struct CatalogStatus: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if store.catalogLoading {
            Label("Updating models…", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 12)).foregroundStyle(T.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
        } else if store.catalogFailed {
            HStack(spacing: 8) {
                Label("Showing saved models. They could not be refreshed.", systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Color.yellow)
                Spacer(minLength: 0)
                Button("Retry") { Task { await store.loadMeta() } }.font(.system(size: 13, weight: .semibold)).foregroundStyle(T.accent).buttonStyle(.plain).frame(minWidth: 44, minHeight: 44)
            }.padding(.horizontal, 18)
        }
    }
}

/// Settings page for choosing which cloud models appear in the model list.
struct CloudModelsPage: View {
    @EnvironmentObject var store: Store
    let back: () -> Void
    @State private var query = ""
    @State private var info: InfoItem?
    @State private var sub = "All"
    @State private var onlyAdded = false
    @State private var onlyFree = false
    @AppStorage("model.sort") private var sortRaw = ModelSort.smart.rawValue
    @AppStorage("model.group") private var groupRaw = ModelGroup.maker.rawValue
    private var group: ModelGroup { ModelGroup.saved(groupRaw) }
    private var all: [ModelRef] {
        var a = store.catalog.openrouter + store.customCloud
        if onlyAdded { a = a.filter(store.isEnabled) }
        if onlyFree { a = a.filter { ($0.inPrice ?? 1) == 0 && ($0.outPrice ?? 1) == 0 } }
        return a
    }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var subTabs: [String] { ModelOrg.tabs(all, group) }
    /// A search looks through everything, whatever subtab is selected, best name match first.
    private var items: [ModelRef] {
        let sort = ModelSort(rawValue: sortRaw) ?? .smart
        if searching {
            let ranked = ModelOrg.sorted(all, sort).enumerated().compactMap { i, m in ModelSearch.score(query, m).map { (m, $0, i) } }
            return ranked.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }.map(\.0)
        }
        let base = sub == "All" || !subTabs.contains(sub) ? all : all.filter { ModelOrg.belongs($0, group, sub) }
        return ModelOrg.sorted(base, sort)
    }
    /// A full id that the catalog does not list can still be added.
    private var newID: String? {
        let id = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return id.contains("/") && !id.contains(" ") && !all.contains { $0.id == id } ? id : nil
    }
    private func filterChip(_ title: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(title).font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 30)
                .foregroundStyle(on.wrappedValue ? Color.black : T.dim).background(RoundedRectangle(cornerRadius: 7).fill(on.wrappedValue ? T.accent : T.raised))
                .frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
    }
    var body: some View {
        page.sheet(item: $info) { ModelDetailSheet(m: $0.m).presentationDetents([.large]).presentationBackground(T.menu) }
        #if DEBUG
            .onAppear { debugQuery() }
            .task { if let id = ProcessInfo.processInfo.environment["MC_INFO"] { try? await Task.sleep(nanoseconds: 2_000_000_000); info = store.catalog.openrouter.first { $0.id == id }.map { InfoItem(m: $0) } } }
        #endif
    }
    private var page: some View {
        SheetFrame(title: "Cloud models", leading: AnyView(Button { back() } label: { HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)); Text("Back") }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).backTarget() }.buttonStyle(.plain))) {
            VStack(spacing: 8) {
                Text(store.catalog.openrouterKey ? "Tick the models you want in the model list." : "Tick models here. They also need your OpenRouter key saved on your server.").font(.system(size: 12)).foregroundStyle(T.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(T.dim)
                    TextField("Search \(store.catalog.openrouter.count) models, or paste an id", text: $query).font(.system(size: 15)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(T.faint).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Clear search") }
                }.padding(.leading, 10).frame(height: 44).background(RoundedRectangle(cornerRadius: 8).fill(T.raised)).padding(.horizontal, 12)
                HStack(spacing: 6) {
                    filterChip("Added", $onlyAdded); filterChip("Free", $onlyFree); Spacer()
                    Text(searching ? "\(items.count) found" : "").font(.system(size: 11)).foregroundStyle(T.faint)
                }.padding(.horizontal, 12)
                if !searching { SortGroupBar(tabs: subTabs.isEmpty ? ["All"] : subTabs, sub: $sub) }
                CatalogStatus()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(items, id: \.key) { m in
                            HStack(spacing: 8) {
                                Button { info = InfoItem(m: m) } label: { ModelLine(m: m).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(m.name)
                                Button { info = InfoItem(m: m) } label: { Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(T.dim).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Details for " + m.name)
                                Button { store.toggleEnabled(m) } label: { Image(systemName: store.isEnabled(m) ? "checkmark.square.fill" : "square").font(.system(size: 19)).foregroundStyle(store.isEnabled(m) ? T.accent : T.faint).frame(width: 44, height: 44).contentShape(Rectangle()) }.buttonStyle(.plain)
                                    .accessibilityLabel((store.isEnabled(m) ? "Remove " : "Add ") + m.name + (store.isEnabled(m) ? " from your list" : " to your list"))
                            }.padding(.horizontal, 18).padding(.vertical, 4)
                        }
                        if let id = newID {
                            Button { add(id); query = "" } label: { Text("Add \(id)").font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.plain)
                        } else if items.isEmpty {
                            VStack(spacing: 10) {
                                Text(all.isEmpty ? (store.catalogLoading ? "Loading models…" : "The cloud catalog is empty or has not loaded.") : "No models match.").font(.system(size: 13)).foregroundStyle(T.faint)
                                if searching { Button("Clear search") { query = "" }.font(.system(size: 14, weight: .semibold)).foregroundStyle(T.accent).frame(minHeight: 44) }
                                else if all.isEmpty && !store.catalogLoading { Button("Retry") { Task { await store.loadMeta() } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(T.accent).frame(minHeight: 44) }
                            }.padding(24)
                        }
                    }
                }.scrollDismissesKeyboard(.interactively)
            }
        }
    }
    #if DEBUG
    private func debugQuery() { if let q = ProcessInfo.processInfo.environment["MC_CLOUD"] { query = q } }
    #endif
    private func add(_ id: String) {
        let m = store.catalog.openrouter.first { $0.id == id } ?? ModelRef(id: id, name: id, provider: .openrouter)
        if !store.isEnabled(m) { store.toggleEnabled(m) }
    }
}

struct FolderSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    private func choose(_ path: String) {
        store.folder = path
        if let id = store.selected, store.chat(id)?.messages.isEmpty == true { store.mutate(id) { $0.folder = path } }
        store.persist(); dismiss()
    }
    var body: some View {
        SheetFrame(title: "Working folder") {
            ScrollView { VStack(alignment: .leading, spacing: 2) {
                if !store.mirrors.isEmpty {
                    Text("Projects copied from your Mac").font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim).padding(.horizontal, 18).padding(.vertical, 6)
                    ForEach(store.mirrors, id: \.path) { m in
                        MenuRow(icon: "folder", title: m.name, detail: m.root, checked: store.folder == m.path) { choose(m.path) }
                    }
                }
                if !store.prefs.folders.isEmpty { Text("Folders on your server").font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim).padding(.horizontal, 18).padding(.vertical, 6) }
                ForEach(store.prefs.folders, id: \.self) { f in
                    MenuRow(icon: "folder", title: f.split(separator: "/").last.map(String.init) ?? f, detail: f, checked: store.folder == f) { choose(f) }
                }
                if store.prefs.folders.isEmpty && store.mirrors.isEmpty { Text("Add folders in Settings, under Projects.").font(.system(size: 13)).foregroundStyle(T.faint).padding(20) }
            } }
        }
    }
}

enum SettingsPage: String { case connection, models, local, projects, prompts, archived, usage, notifications, account, workspace, textSize }

/// Settings is a short menu. Each row opens its own page, and changes are saved when you leave a page.
struct SettingsSheet: View {
    /// Opens straight on Cloud models (the /models command).
    var startOnCloud = false
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    #if DEBUG
    @State private var page = ProcessInfo.processInfo.environment["MC_PAGE"].flatMap(SettingsPage.init)
    #else
    @State private var page: SettingsPage?
    #endif
    @AppStorage(LocalOptions.key) private var optionsData = Data()
    #if DEBUG
    @State private var cloudPage = ProcessInfo.processInfo.environment["MC_CLOUD"] != nil
    #else
    @State private var cloudPage = false
    #endif
    @State private var folders = ""
    @State private var sub = ""
    @State private var basePrompts = Prompts()
    @State private var baseFolders: [String] = []
    @State private var local = ""
    @State private var url = UserDefaults.standard.string(forKey: "serverURL") ?? API.defaultBase
    @State private var token = ""
    @State private var note = ""
    @State private var checking = false

    var body: some View {
        Group {
            if cloudPage { CloudModelsPage { cloudPage = false }.transition(.move(edge: .trailing)) }
            else if let page { sub(page).transition(.move(edge: .trailing)) }
            else { menu.transition(.move(edge: .leading)) }
        }
        .animation(.easeOut(duration: 0.2), value: page)
        .animation(.easeOut(duration: 0.2), value: cloudPage)
        .onAppear { load(); if startOnCloud { cloudPage = true } }
        .task { await store.refreshPrefs() }
        .onChange(of: store.prefs) { _, new in
            if sub == basePrompts.subscription { sub = new.prompts.subscription }
            if local == basePrompts.local { local = new.prompts.local }
            if folders == baseFolders.joined(separator: "\n") { folders = new.folders.joined(separator: "\n") }
            basePrompts = new.prompts; baseFolders = new.folders
        }
        .onDisappear { save() }
    }

    // MARK: menu
    private var menu: some View {
        SheetFrame(title: "Settings", trailing: AnyView(Button("Done") { dismiss() }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent))) {
            ScrollView {
                VStack(spacing: 10) {
                    entry("network", "Connection", store.online ? "Connected to your server" : "Offline, changes sync later", .connection)
                    entry("cpu", "Models", "\(store.prefs.enabled.filter { $0.hasPrefix("openrouter:") }.count) cloud models chosen, \(store.catalog.ollama.count) local", .models)
                    entry("slider.horizontal.3", "Local model settings", localSummary, .local)
                    entry("folder", "Working folders", "\(store.prefs.folders.count) favorite folders, \(store.mirrors.count) copied from your Mac", .projects)
                    entry("text.alignleft", "System prompts", "Paid subscriptions and cloud, plus local models", .prompts)
                    entry("folder.badge.gearshape", "Workspace", "Files, changes and notes for the working folder", .workspace)
                    entry("archivebox", "Archived chats", "\(store.archived.count) archived", .archived)
                    entry("chart.bar", "Usage history", "Tokens by provider and model", .usage)
                    entry("textformat.size", "Text size", textSizeName, .textSize)
                    entry("bell", "Notifications", "Reply and question alerts", .notifications)
                    entry("person.crop.circle", "Account", "Sign out of this phone", .account)
                }.padding(14)
            }
        }
    }
    @AppStorage(TextSize.key) private var textSize = "m"
    private var textSizeName: String { textSize == "s" ? "Small" : textSize == "l" ? "Large" : "Medium" }
    private var localSummary: String {
        let n = LocalOptions.decode(optionsData).count
        return n == 0 ? "Temperature, reply length and more, all default" : "\(n) changed from default"
    }
    private func entry(_ icon: String, _ title: String, _ detail: String, _ p: SettingsPage) -> some View {
        Button { page = p } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(T.dim).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .medium))
                    Text(detail).font(.system(size: 12)).foregroundStyle(T.faint).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(T.faint)
            }.padding(.horizontal, 16).padding(.vertical, 14).glassCard().contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(T.text)
    }

    // MARK: pages
    private func frame<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        SheetFrame(title: title, leading: AnyView(Button { save(); page = nil } label: { HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)); Text("Back") }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).backTarget() }.buttonStyle(.plain))) {
            ScrollView { VStack(alignment: .leading, spacing: 16) { c() }.padding(16) }.scrollDismissesKeyboard(.interactively)
        }
    }
    @ViewBuilder private func sub(_ p: SettingsPage) -> some View {
        switch p {
        case .textSize:
            frame("Text size") {
                card("Message text") {
                    Picker("Text size", selection: $textSize) { Text("Small").tag("s"); Text("Medium").tag("m"); Text("Large").tag("l") }.pickerStyle(.segmented)
                    Text("Applies to replies and your messages in chats.").font(.system(size: 12)).foregroundStyle(T.faint)
                }
            }
        case .local:
            LocalOptionsPage(back: { page = nil })
        case .usage:
            UsageHistoryPage(back: { page = nil })
        case .workspace:
            WorkspaceSheet(onClose: { page = nil })
        case .notifications:
            frame("Notifications") { card("Reply alerts") { ReplyNotificationSettings() } }
        case .connection:
            frame("Connection") {
                card("Server") {
                    HStack(spacing: 6) { Circle().fill(store.online ? T.add : T.del).frame(width: 7, height: 7); Text(store.online ? "Connected to your server" : "Offline, changes sync later").font(.system(size: 13)).foregroundStyle(T.dim) }
                    field(TextField("Address", text: $url))
                    field(SecureField(store.api.configured ? "Token saved, paste to replace" : "Token", text: $token))
                    button(checking ? "Checking…" : "Save connection", primary: false) {
                        guard !checking else { return }
                        Task {
                            checking = true; note = "Checking the address…"
                            if token.isEmpty { note = await store.changeAddress(url) } else { note = await store.connect(url: url, token: token) ? "Connected." : "Could not connect. Check Tailscale, the address and the token."; token = "" }
                            checking = false
                        }
                    }
                    if !note.isEmpty { Text(note).font(.system(size: 12)).foregroundStyle(T.dim) }
                }
            }
        case .models:
            frame("Models") {
                card("Cloud models") {
                    Text(store.catalog.openrouterKey ? "OpenRouter key is set on your server." : "No OpenRouter key on your server yet. Cloud models need it saved at ~/.monoclone-server/openrouter.key.").font(.system(size: 13)).foregroundStyle(T.dim)
                    button("Choose cloud models", primary: false) { cloudPage = true }
                }
                card("In your list") {
                    Text("\(store.prefs.enabled.filter { $0.hasPrefix("openrouter:") }.count) cloud, \(store.catalog.ollama.count) local on your server, \(store.prefs.favorites.count) starred.").font(.system(size: 13)).foregroundStyle(T.dim)
                    Text("Star models in the model picker to show only those. Local models are found on your server automatically.").font(.system(size: 12)).foregroundStyle(T.faint)
                }
            }
        case .projects:
            frame("Working folders") {
                card("Favorite folders on your server, one per line") { editor($folders, 110) }
                card("Copied from your Mac") {
                    if store.mirrors.isEmpty { Text("None yet. Open MonoClone on the Mac and projects used in your chats copy over.").font(.system(size: 13)).foregroundStyle(T.dim) }
                    ForEach(store.mirrors, id: \.path) { m in
                        VStack(alignment: .leading, spacing: 1) { Text(m.name).font(.system(size: 13, weight: .medium)); Text(m.root).font(.system(size: 11)).foregroundStyle(T.faint) }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10).glassWell()
                    }
                }
            }
        case .prompts:
            frame("System prompts") {
                card("Paid subscriptions and cloud") { editor($sub, 130) }
                card("Local models") { editor($local, 110) }
            }

        case .archived:
            frame("Archived chats") {
                if store.archived.isEmpty { Text("Nothing archived. Swipe a chat in the list to archive it.").font(.system(size: 13)).foregroundStyle(T.dim) }
                ForEach(store.archived) { c in
                    HStack(spacing: 10) {
                        SourceBar(provider: c.model.provider, height: 26)
                        VStack(alignment: .leading, spacing: 2) { Text(c.title).font(.system(size: 14)); Text(ageString(c.updated)).font(.system(size: 11)).foregroundStyle(T.faint) }
                        Spacer()
                        Button("Restore") { store.unarchive(c.id) }.font(.system(size: 13, weight: .medium)).foregroundStyle(T.accent).frame(minWidth: 60, minHeight: 44)
                    }.padding(.horizontal, 14).padding(.vertical, 4).glassCard()
                }
            }
        case .account:
            frame("Account") {
                card("This phone") {
                    Text("MonoClone " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") + " (" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") + ")").font(.system(size: 12)).foregroundStyle(T.dim)
                    Text("Signing out removes the token from this phone. Your chats stay on your server.").font(.system(size: 13)).foregroundStyle(T.dim)
                    button("Sign out", primary: false) { store.signOut(); dismiss() }
                }
            }
        }
    }

    private func load() { basePrompts = store.prefs.prompts; baseFolders = store.prefs.folders; folders = baseFolders.joined(separator: "\n"); sub = basePrompts.subscription; local = basePrompts.local }
    private func save() {
        let list = folders.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var fields: Set<String> = []
        if list != baseFolders { store.prefs.folders = list; fields.insert("folders") }
        var prompts = store.prefs.prompts
        if sub != basePrompts.subscription { prompts.subscription = sub; prompts.cloud = sub; fields.insert("prompts") }
        if local != basePrompts.local { prompts.local = local; fields.insert("prompts") }
        guard !fields.isEmpty else { return }
        store.prefs.prompts = prompts
        if store.folder.isEmpty { store.folder = list.first ?? "" }
        store.savePrefs(fields); load(); store.say(store.online ? "Saved. Uploading to your server." : "Saved on this phone. It uploads when your server is reachable.")
    }
    private func card<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) { Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim); c() }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }
    private func field<V: View>(_ v: V) -> some View {
        v.textInputAutocapitalization(.never).autocorrectionDisabled().font(.system(size: 14)).padding(12).glassWell()
    }
    private func editor(_ b: Binding<String>, _ h: CGFloat) -> some View {
        TextEditor(text: b).scrollContentBackground(.hidden).font(.system(size: 13)).frame(height: h).padding(8).glassWell().textInputAutocapitalization(.never)
    }
    private func button(_ t: String, primary: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Text(t).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(minHeight: 44).glassShape(Capsule(), tint: primary ? T.accent.opacity(0.55) : nil, interactive: true, fallback: primary ? T.accent : T.raised).foregroundStyle(T.text) }.buttonStyle(.plain)
    }
}
