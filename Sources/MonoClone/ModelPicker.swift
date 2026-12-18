import SwiftUI

func compactModelName(_ model: ModelOption) -> String {
    if model.provider == .claude { return model.name.replacingOccurrences(of: "Claude ", with: "") }
    if model.provider == .ollama {  // display only: drop the uploader prefix and :latest
        var n = RemoteOllama.plain(model.name).split(separator: "/").last.map(String.init) ?? model.name
        if n.hasSuffix(":latest") { n.removeLast(7) }
        if n.hasSuffix("-cpu") { n = String(n.dropLast(4)) + " (CPU only)" }
        if n.hasPrefix("berry-") { n.removeFirst(6) }
        return n
    }
    return model.name
}

/// ChatGPT-style effort slider: a pill track with a stop for every level the selected model
/// supports, a blue fill up to a white knob. Click or drag; it snaps to the nearest stop.
struct EffortSlider: View {
    let levels: [Effort]
    @Binding var selection: Effort
    private let height: CGFloat = 34

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width, inset = height / 2
            let count = max(levels.count, 1)
            let index = levels.firstIndex(of: selection) ?? 0
            let x: (Int) -> CGFloat = { i in count == 1 ? inset : inset + (width - height) * CGFloat(i) / CGFloat(count - 1) }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.13))
                Capsule().fill(T.toggle).frame(width: x(index) + inset)
                ForEach(levels.indices, id: \.self) { i in
                    if i != index {
                        Circle().fill(Color.white.opacity(i < index ? 0.6 : 0.3)).frame(width: 5, height: 5)
                            .position(x: x(i), y: height / 2)
                    }
                }
                Circle().fill(Color.white).frame(width: height, height: height)
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    .position(x: x(index), y: height / 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                let t = (value.location.x - inset) / max(width - height, 1)
                let i = min(max(Int((t * CGFloat(count - 1)).rounded()), 0), count - 1)
                if levels.indices.contains(i), levels[i] != selection { selection = levels[i] }
            })
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.12), value: selection)
        .focusable()
        .onKeyPress(.leftArrow) { step(-1); return .handled }
        .onKeyPress(.rightArrow) { step(1); return .handled }
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in step(direction == .increment ? 1 : -1) }
        .accessibilityLabel("Effort")
        .accessibilityValue(selection.label)
    }

    private func step(_ delta: Int) {
        guard !levels.isEmpty else { return }
        let index = levels.firstIndex(of: selection) ?? 0
        selection = levels[min(levels.count - 1, max(0, index + delta))]
    }
}

/// One panel for effort and model: the effort slider on top (only when the model has effort
/// levels), then the ticked-model list with a provider rail. It replaces the old two-step
/// menu whose second panel opened off to the side.
/// The model picker: sources down the left, search and sorting on top, one tidy row per model.
/// The info button opens everything known about a model without leaving the picker.
struct ModelPicker: View {
    @EnvironmentObject var store: Store
    var close: () -> Void
    /// For choosing a model for something other than the chat, such as a team member.
    var chosen: ModelOption? = nil
    var onPick: ((ModelOption) -> Void)? = nil
    private var current: ModelOption { chosen ?? store.model }
    private func pick(_ model: ModelOption) { if let onPick { onPick(model) } else { store.chooseModel(model) }; close() }
    @ObservedObject private var menus = MenuStore.shared
    @State private var query = ""
    @State private var tab = Tab.all
    @State private var sub = "All"
    @State private var info: ModelOption?
    @AppStorage("model.sort") private var sortRaw = ModelSort.smart.rawValue
    @AppStorage("model.group") private var groupRaw = ModelGroup.none.rawValue

    enum Tab: Hashable { case all, favorites, provider(Provider) }
    private var sort: ModelSort { ModelSort(rawValue: sortRaw) ?? .smart }
    private var group: ModelGroup { ModelGroup.saved(groupRaw) }

    private var inTab: [ModelOption] {
        store.listedModels.filter { model in
            switch tab {
            case .all: true
            case .favorites: store.isFavorite(model)
            case .provider(let p): model.provider == p
            }
        }.filter { query.isEmpty || CloudModelChooser.matches($0, query + "") || ModelOrg.maker($0).localizedCaseInsensitiveContains(query) }
    }
    private var subTabs: [String] {
        guard group != .none else { return [] }
        if group == .kind {
            let found = Set(inTab.flatMap { store.facts($0).kinds($0.id) })
            return found.isEmpty ? [] : ["All"] + ModelFacts.kindOrder.filter(found.contains)
        }
        let names = Set(inTab.map { ModelOrg.group($0, store.facts($0), group) })
        return names.count > 1 ? ["All"] + names.sorted() : []
    }
    /// All and starred are grouped by source; a single source is one list.
    private var sections: [(title: String?, models: [ModelOption])] {
        let shown = subTabs.contains(sub) && sub != "All" ? inTab.filter { ModelOrg.belongs($0, store.facts($0), group, sub) } : inTab
        let order = { (list: [ModelOption]) in ModelOrg.sorted(list, sort) { store.facts($0) } }
        if case .provider(let p) = tab {
            return p == .ollama ? split(shown, order) : [(nil, order(shown))]
        }
        return menus.shown(MenuRegistry.modelSections).compactMap { item in
            let models: [ModelOption]
            switch item.id {
            case "mac": models = shown.filter { $0.provider == .ollama && !RemoteOllama.isRemote($0.id) }
            case "server": models = shown.filter { $0.provider == .ollama && RemoteOllama.isRemote($0.id) }
            default:
                guard let provider = MenuRegistry.modelProviders.first(where: { $0.id == item.id })?.provider else { return nil }
                models = shown.filter { $0.provider == provider }
            }
            return models.isEmpty ? nil : (item.title, order(models))
        }
    }

    private func split(_ list: [ModelOption], _ order: ([ModelOption]) -> [ModelOption]) -> [(title: String?, models: [ModelOption])] {
        [("On this Mac", list.filter { !RemoteOllama.isRemote($0.id) }), ("On your server", list.filter { RemoteOllama.isRemote($0.id) })]
            .filter { !$0.1.isEmpty }.map { (title: $0.0, models: order($0.1)) }
    }
    static func title(_ provider: Provider) -> String {
        switch provider { case .claude: "Claude"; case .codex: "Codex"; case .ollama: "Local"; case .openrouter: "Cloud"; case .antigravity: "Antigravity"; case .custom: "Custom" }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            rail
            Rectangle().fill(T.line).frame(width: 1)
            if let info { ModelDetail(model: info, back: { self.info = nil }, use: { pick(info) }) }
            else { list }
        }
        .frame(width: 540, height: 480, alignment: .topLeading)
    }

    private var rail: some View {
        VStack(spacing: 4) {
            ForEach(menus.shown(MenuRegistry.modelSources, available: { id in
                guard let provider = MenuRegistry.modelProviders.first(where: { $0.id == id })?.provider,
                      provider == .antigravity || provider == .custom else { return true }
                return store.accounts.contains { $0.kind == provider && $0.enabled }
            })) { item in
                if let entry = MenuRegistry.modelProviders.first(where: { $0.id == item.id }) {
                    railButton(.provider(entry.provider), help: item.title) {
                        if item.icon == entry.icon { ProviderIcon(provider: entry.provider, size: 14) }
                        else { Image(systemName: item.icon).font(.system(size: 14)).foregroundStyle(T.text) }
                    }
                } else {
                    let value: Tab = item.id == "favorites" ? .favorites : .all
                    railButton(value, help: item.title) {
                        Image(systemName: item.icon).font(.system(size: 14)).foregroundStyle(tab == value ? T.text : T.dim)
                    }
                }
            }
            Spacer(minLength: 8)
        }.padding(6).frame(width: 44)
    }
    private func railButton<Label: View>(_ value: Tab, help: String, @ViewBuilder label: () -> Label) -> some View {
        Button { tab = value; sub = "All"; info = nil } label: { label().frame(width: 32, height: 32).hoverRow(selected: tab == value) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(tab == value ? .isSelected : [])
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(T.dim)
                TextField("Search models", text: $query).textFieldStyle(.plain).font(.system(size: 13)).accessibilityIdentifier("models.search")
                Menu {
                    Picker("Sort", selection: $sortRaw) { ForEach(ModelSort.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                    Picker("Subtabs", selection: $groupRaw) { ForEach(ModelGroup.allCases, id: \.rawValue) { Text($0.rawValue).tag($0.rawValue) } }
                } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 12)).foregroundStyle(T.dim) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28, height: 28).help("Sort and subtabs")
            }.padding(.leading, 12).padding(.trailing, 6).frame(height: 40)
            if !subTabs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(subTabs, id: \.self) { name in
                            Button { sub = name } label: {
                                Text(name).font(.system(size: 11, weight: .medium)).padding(.horizontal, 9).frame(height: 28)
                                    .foregroundStyle(sub == name ? T.text : T.dim).background(RoundedRectangle(cornerRadius: 6).fill(sub == name ? T.selected : T.raised))
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal, 10)
                }.padding(.bottom, 7)
            }
            Rectangle().fill(T.line).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let groups = sections
                    ForEach(Array(groups.enumerated()), id: \.offset) { _, section in
                        if let title = section.title {
                            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(T.faint).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 3)
                        }
                        ForEach(section.models) { model in row(model) }
                    }
                    if groups.allSatisfy({ $0.models.isEmpty }) {
                        Text(tab == .favorites ? "Nothing starred yet." : "No matching models.").font(.system(size: 12)).foregroundStyle(T.dim).padding(12)
                    }
                    if tab == .all || tab == .provider(.antigravity) || tab == .provider(.custom) { ProviderModelAdder(close: close) }
                    if tab == .provider(.openrouter) || tab == .all {
                        Button { close(); store.showCloudChooser = true } label: {
                            Label("Choose more models", systemImage: "plus").font(.system(size: 12, weight: .medium)).foregroundStyle(T.cloud)
                                .frame(maxWidth: .infinity, minHeight: 34).background(RoundedRectangle(cornerRadius: 7).fill(T.cloud.opacity(0.1))).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.top, 6)
                    }
                }.padding(6)
            }
        }.frame(maxWidth: .infinity)
    }

    /// The facts worth a glance, in one quiet line.
    private func summary(_ model: ModelOption, _ f: ModelFacts) -> String {
        var parts: [String] = []
        if model.provider == .ollama || model.provider == .openrouter {
            if let size = f.size(model.id) { parts.append(size) }
            if let quant = f.quant, !quant.isEmpty { parts.append(quant) }
        }
        if let ctx = f.ctxFit ?? f.ctx ?? f.ctxMax { parts.append(ModelFacts.ctxText(ctx) + " ctx") }
        if model.provider == .ollama, let tps = f.tpsMeasured ?? f.tpsEst { parts.append((f.tpsMeasured == nil ? "~" : "") + "\(Int(tps.rounded())) tok/s") }
        if model.provider == .openrouter, let i = f.inPrice, let o = f.outPrice { parts.append(ModelPrice.format(i) + " / " + ModelPrice.format(o)) }
        return parts.joined(separator: "  ·  ")
    }

    private func row(_ model: ModelOption) -> some View {
        let favorite = store.isFavorite(model)
        let f = store.facts(model)
        let line = summary(model, f)
        return HStack(spacing: 2) {
            Button { pick(model) } label: {
                HStack(spacing: 8) {
                    SourceBar(provider: model.provider).padding(.vertical, 7)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(compactModelName(model)).font(.system(size: 13)).foregroundStyle(T.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            CapabilityTags(model: model)
                            if store.ollamaInfo(model)?.loaded == true { Circle().fill(T.add).frame(width: 5, height: 5).help("Loaded in memory") }
                        }
                        if !line.isEmpty { Text(line).font(.system(size: 10.5)).foregroundStyle(T.faint).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    if model == current { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(T.dim) }
                }.padding(.leading, 6).padding(.vertical, 5).frame(minHeight: 36).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { info = model } label: { Image(systemName: "info.circle").font(.system(size: 12)).foregroundStyle(T.faint).frame(width: 28, height: 30).contentShape(Rectangle()) }
                .buttonStyle(.plain).help("About this model")
            Button { store.toggleFavorite(model) } label: {
                Image(systemName: favorite ? "star.fill" : "star").font(.system(size: 11)).foregroundStyle(favorite ? T.text.opacity(0.85) : T.faint).frame(width: 28, height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).help(favorite ? "Remove star" : "Star")
        }
        .padding(.trailing, 4)
        .hoverRow(selected: model == current)
    }
}

/// Everything known about one model.
struct ModelDetail: View {
    @EnvironmentObject var store: Store
    let model: ModelOption
    var back: () -> Void
    var use: () -> Void

    private var rows: [(String, String)] {
        let f = store.facts(model)
        var r: [(String, String)] = [("Maker", ModelOrg.maker(model)), ("Runs on", model.provider == .ollama ? (RemoteOllama.isRemote(model.id) ? "your server, free" : "this Mac, free")
            : model.provider == .openrouter ? "OpenRouter, pay per use" : model.provider == .claude ? "your Claude subscription" : model.provider == .codex ? "your ChatGPT subscription" : "your own command line tool")]
        r.append(("Parameters", f.size(model.id) ?? "Not published"))
        if model.provider == .ollama || model.provider == .openrouter { r.append(("Quantization", (f.quant?.isEmpty == false ? f.quant! : "Not published"))) }
        if let c = f.ctx ?? f.ctxMax { r.append(("Context", ModelFacts.ctxText(c) + " tokens")) }
        if let fit = f.ctxFit { r.append(("Fits on the GPUs", ModelFacts.ctxText(fit) + " tokens")) }
        if let o = f.maxOut { r.append(("Longest reply", "\(o / 1000)K tokens")) }
        r.append(("Reads images", f.vision == true ? "Yes" : "No")); r.append(("Thinking", f.thinking == true ? "Yes" : "No"))
        if let t = f.tools { r.append(("File tools", t ? "Yes" : "No, chat only")) }
        if model.provider == .openrouter, let i = f.inPrice, let o = f.outPrice { r.append(("Price per 1M", "in \(ModelPrice.format(i)), out \(ModelPrice.format(o))")) }
        if model.provider == .ollama {
            if let t = f.tpsMeasured { r.append(("Speed", "\(Int(t.rounded())) tok/s, measured")) } else if let t = f.tpsEst { r.append(("Speed", "about \(Int(t.rounded())) tok/s, estimated")) }
            if let b = f.bytes, b > 0 { r.append(("Size on disk", String(format: "%.1f GB", Double(b) / 1e9))); r.append(("Memory needed", String(format: "about %.1f GB", Double(b) * 1.15 / 1e9))) }
            if let b = f.bytes, !RemoteOllama.isRemote(model.id), let phone = Speed.phoneEstimate(bytes: b) { r.append(("Offline on iPhone", String(format: "about %.0f tok/s, estimated", max(1, phone)))) }
        }
        if let c = f.created { r.append(("Added", Date(timeIntervalSince1970: Double(c)).formatted(date: .abbreviated, time: .omitted))) }
        r.append(("Model ID", RemoteOllama.plain(model.id)))
        return r
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button(action: back) { Label("Back", systemImage: "chevron.left").font(.system(size: 12, weight: .medium)).foregroundStyle(T.accent).backTarget() }.buttonStyle(.plain)
                Spacer()
                if model.provider == .openrouter {
                    Button("Remove from list") { store.setEnabled(model, false); back() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(T.dim)
                }
                Button("Use this model", action: use).controlSize(.small)
            }.padding(.leading, 12).padding(.trailing, 6).frame(height: 40)
            Rectangle().fill(T.line).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(compactModelName(model)).font(.system(size: 16, weight: .semibold)).foregroundStyle(T.text).fixedSize(horizontal: false, vertical: true)
                    // Always something to read: the looked-up text, or a plain statement of what this is.
                    Markdown(text: store.facts(model).desc.flatMap { $0.isEmpty ? nil : $0 } ?? WebFacts.fallback(model, store.facts(model)))
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            HStack(alignment: .top, spacing: 10) {
                                Text(row.0).font(.system(size: 12)).foregroundStyle(T.dim).frame(width: 118, alignment: .leading)
                                Text(row.1).font(.system(size: 12)).foregroundStyle(T.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(.vertical, 6)
                            Rectangle().fill(T.line).frame(height: 1)
                        }
                    }
                }.padding(14)
            }
        }.frame(maxWidth: .infinity)
        .task(id: model.id) { await store.modelDetails(model) }
    }
}

/// Small labels for what a model can do: eye sees images, brain thinks, brush makes images, wave hears audio.
struct CapabilityTags: View {
    @EnvironmentObject var store: Store
    let model: ModelOption
    var body: some View {
        let f = store.facts(model)
        HStack(spacing: 3) {
            if f.vision == true { tag("eye", Color(red: 0.45, green: 0.75, blue: 1.0), "Vision: reads images") }
            if f.thinking == true { tag("brain", Color(red: 0.95, green: 0.78, blue: 0.35), "Thinking: reasons before answering") }
            if f.makesImages { tag("paintbrush", T.cloud, "Makes images") }
            if f.hearsAudio { tag("waveform", T.local, "Hears audio") }
        }.fixedSize()
    }
    private func tag(_ icon: String, _ color: Color, _ help: String) -> some View {
        Image(systemName: icon).font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
            .frame(width: 18, height: 15).background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 4)).help(help).accessibilityLabel(help)
    }
}

/// The thinking-level panel opened by its own button in the composer: the slider with a stop
/// for every level the selected model supports.
struct EffortPanel: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "bolt").font(.system(size: 13)).foregroundStyle(T.dim)
                Text(compactModelName(store.model)).font(.system(size: 14, weight: .semibold)).foregroundStyle(T.text).lineLimit(1)
                Text(store.effort.label).font(.system(size: 14)).foregroundStyle(T.dim)
                Spacer(minLength: 0)
            }
            EffortSlider(levels: store.effortChoices, selection: $store.effort)
            HStack {
                Text(store.effortChoices.first?.label ?? "").font(.system(size: 10.5)).foregroundStyle(T.faint)
                Spacer()
                Text(store.effortChoices.last?.label ?? "").font(.system(size: 10.5)).foregroundStyle(T.faint)
            }.padding(.horizontal, 6).padding(.top, -6)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 320)
        .preferredColorScheme(.dark)
    }
}
