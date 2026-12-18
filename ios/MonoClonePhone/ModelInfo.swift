import SwiftUI

struct InfoItem: Identifiable { let m: ModelRef; var id: String { m.key } }

struct OllamaExtra: Decodable {
    var capabilities: [String]? = nil; var context: Int? = nil; var paramCount: Double? = nil; var arch: String? = nil
    var experts: Int? = nil; var expertsUsed: Int? = nil; var license: String? = nil; var error: String? = nil
    var desc: String? = nil; var quant: String? = nil; var params: String? = nil; var activeParams: String? = nil; var paramsCounted: Bool? = nil
}

enum Maker {
    private static let byPrefix: [String: String] = ["openai": "OpenAI", "anthropic": "Anthropic", "google": "Google", "meta-llama": "Meta", "mistralai": "Mistral AI", "qwen": "Alibaba (Qwen)",
        "deepseek": "DeepSeek", "x-ai": "xAI", "nvidia": "NVIDIA", "microsoft": "Microsoft", "cohere": "Cohere", "moonshotai": "Moonshot AI", "z-ai": "Z.ai", "minimax": "MiniMax",
        "amazon": "Amazon", "perplexity": "Perplexity", "nousresearch": "Nous Research", "thudm": "Tsinghua (THUDM)", "ai21": "AI21 Labs", "baidu": "Baidu", "tencent": "Tencent", "inflection": "Inflection"]
    private static let byFamily: [(String, String)] = [("qwen", "Alibaba (Qwen)"), ("gemma", "Google"), ("llama", "Meta"), ("mistral", "Mistral AI"), ("phi", "Microsoft"), ("deepseek", "DeepSeek"),
        ("granite", "IBM"), ("hermes", "Nous Research"), ("nemotron", "NVIDIA"), ("glm", "Z.ai"), ("gpt-oss", "OpenAI")]
    static func name(_ m: ModelRef) -> String {
        switch m.provider {
        case .claude: return "Anthropic"
        case .codex: return "OpenAI"
        case .openrouter:
            let p = m.id.split(separator: "/").first.map(String.init) ?? ""
            return byPrefix[p] ?? p.capitalized
        case .ollama:
            let t = (m.family ?? "") + " " + m.id.lowercased()
            let base = byFamily.first { t.contains($0.0) }?.1
            if m.id.contains("/"), let user = m.id.split(separator: "/").first { return (base.map { $0 + " base, " } ?? "") + "repackaged by " + user }
            return base ?? "Unknown"
        }
    }
}

/// Brief about one model: who made it, its size, what it can do, and what it needs to run.
struct ModelDetailSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let m: ModelRef
    @State private var extra: OllamaExtra?
    private enum Lookup { case loading, done, failed }
    @State private var lookup = Lookup.loading

    private func gb(_ bytes: Double) -> String { String(format: "%.1f GB", bytes / 1e9) }
    private var paramsB: Double? {
        if let c = extra?.paramCount { return c / 1e9 }
        guard let t = m.sizeInfo?.split(separator: " ").first, t.hasSuffix("B") else { return nil }
        return Double(t.dropLast())
    }
    private var rows: [(String, String)] {
        var r: [(String, String)] = [("Maker", Maker.name(m)), ("Where it runs", m.provider == .ollama ? "Your server (local, free)" : m.provider == .openrouter ? "OpenRouter (cloud, pay per use)" : m.provider == .claude ? "Claude Code (your subscription)" : "Codex (your subscription)")]
        var sized = m; sized.params = extra?.params ?? m.params; sized.activeParams = extra?.activeParams ?? m.activeParams
        let size = m.provider == .openrouter ? sized.sizeInfo : m.sizeInfo
        let counted = (extra?.params != nil ? extra?.paramsCounted : m.paramsCounted) == true
        r.append(("Parameters", size.map { counted ? $0 + " (counted from the published weight files)" : $0 } ?? (m.provider == .openrouter && extra == nil ? (lookup == .failed ? "Could not load, try Retry" : "Checking...") : "Not published by the maker")))
        if let n = extra?.experts, n > 1 { r.append(("Design", "Mixture of experts, \(extra?.expertsUsed ?? 0) of \(n) experts per token")) }
        else if m.sizeInfo != nil, m.sizeInfo?.contains("active") == true { r.append(("Design", "Mixture of experts, only the active part runs per token")) }
        else if m.sizeInfo != nil { r.append(("Design", "Dense, all parameters run per token")) }
        if let c = extra?.context ?? m.ctx { r.append(("Context window", c >= 1_000_000 ? String(format: "%.1fM tokens", Double(c) / 1e6) : "\(c / 1000)K tokens")) }
        if let o = m.maxOut { r.append(("Max reply", "\(o / 1000)K tokens")) }
        if m.provider == .openrouter { r.append(("Price per million tokens", "in \(price(m.inPrice)), out \(price(m.outPrice))")) }
        if let i = m.inputs { r.append(("Reads", i.joined(separator: ", "))) }
        if let v = m.vision { r.append(("Vision", v ? "Yes, reads images" : "No")) }
        if let t = m.thinking { r.append(("Thinking", t ? "Yes" : "No")) }
        let caps = extra?.capabilities ?? []
        if let t = m.tools { r.append(("File tools", t ? "Supported" : "Not supported, chat only")) }
        else if !caps.isEmpty { r.append(("File tools", caps.contains("tools") ? "Supported" : "Not supported, chat only")) }
        if !caps.isEmpty { r.append(("Capabilities", caps.joined(separator: ", "))) }
        if let f = m.family ?? extra?.arch { r.append(("Family", f)) }
        if m.provider == .openrouter {
            let q = extra?.quant ?? m.quant ?? ""
            r.append(("Quantization", q.isEmpty ? "Not published by its providers" : q + " (depends on which provider serves the request)"))
        } else if m.provider == .ollama { r.append(("Quantization", m.quant ?? "Not listed")) }
        if m.provider == .ollama {
            if let s = m.pcSpeed { r.append(("Speed on your server", "\(Int(s.value.rounded())) tok/s " + (s.measured ? "(measured in your chats)" : "(estimate from memory speed, replaced by a real number after you use it)"))) }
            if let top = m.ctxMax { r.append(("Model's max context", ModelRef.ctxText(top) + " tokens")) }
            if let fit = m.ctxFit { r.append(("Max context you can run", ModelRef.ctxText(fit) + " tokens fully on your server's GPUs" + (fit == m.ctxMax ? " (the model's full limit)" : " (limited by GPU memory)"))) }
            else if let spill = m.ctxFitSpill { r.append(("Max context you can run", "Weights do not fit on the GPUs alone, so part runs on the CPU (slower). Up to " + ModelRef.ctxText(spill) + " tokens with system RAM.")) }
            if let p = m.phoneSpeed { r.append(("Offline on this iPhone", "about \(max(1, Int(p.rounded()))) tok/s (estimate). Small enough to run fully on the phone without any server.")) }
            else if m.bytes != nil { r.append(("Offline on this iPhone", "Too big for this phone's memory")) }
        }
        if let b = m.bytes {
            r.append(("Disk size", gb(Double(b))))
            let need = Double(b) * 1.15
            r.append(("Memory to run", "about " + gb(need)))
            r.append(("On your server", need <= 7.4e9 ? "Fits on the GPU (8 GB), fast" : need <= 27e9 ? "Too big for the GPU, splits onto CPU and RAM, slower" : "Too big, will not run well"))
        } else if m.provider == .openrouter, let p = paramsB {
            let est = p * 0.6 * 1e9
            r.append(("If run locally", "about " + gb(est) + " at 4-bit (estimate)"))
            r.append(("On your server", est <= 7.4e9 ? "Would fit on the GPU" : est <= 27e9 ? "Would need CPU and RAM, slow" : "Too big to run there"))
        }
        if let l = extra?.license, !l.isEmpty { r.append(("License", l)) }
        if let c = m.created { r.append(("Added", Date(timeIntervalSince1970: Double(c)).formatted(date: .abbreviated, time: .omitted))) }
        r.append(("Model id", m.id))
        return r
    }
    private var blurb: String? {
        switch m.provider {
        case .claude: (m.desc.flatMap { $0.isEmpty ? nil : $0 + " " } ?? "") + "Runs through the Claude Code CLI on your server with its own tools and permissions."
        case .codex: "OpenAI's coding agent, run through the Codex CLI on your server. Full agent with its own tools and permissions."
        default: (extra?.desc ?? m.desc).flatMap { $0.isEmpty ? nil : $0 }
        }
    }
    var body: some View {
        SheetFrame(title: "Model", trailing: AnyView(Button("Done") { dismiss() }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent))) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        ProviderBadge(provider: m.provider, size: 34)
                        ScrollView(.horizontal, showsIndicators: false) { Text(m.name).font(.system(size: 18, weight: .semibold)).lineLimit(1).fixedSize() }
                    }
                    if let blurb { MarkdownView(text: blurb).font(.system(size: 13)).foregroundStyle(T.dim).fixedSize(horizontal: false, vertical: true) }
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                            HStack(alignment: .top, spacing: 12) {
                                Text(row.0).font(.system(size: 13)).foregroundStyle(T.dim).frame(width: 118, alignment: .leading)
                                Text(row.1).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                            }.padding(.horizontal, 12).padding(.vertical, 9)
                            if i < rows.count - 1 { Rectangle().fill(T.line).frame(height: 1) }
                        }
                    }.glassCard()
                    if lookup == .loading { Label("Loading more details…", systemImage: "arrow.triangle.2.circlepath").font(.system(size: 12)).foregroundStyle(T.dim) }
                    if lookup == .failed {
                        HStack { Label("More details could not be loaded.", systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(Color.yellow); Spacer(minLength: 0)
                            Button("Retry") { Task { await loadExtra() } }.font(.system(size: 13, weight: .semibold)).foregroundStyle(T.accent).frame(minWidth: 44, minHeight: 44) }
                    }
                    if m.provider == .openrouter {
                        Button { store.toggleEnabled(m) } label: {
                            Text(store.isEnabled(m) ? "Remove from my model list" : "Add to my model list").font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 40)
                                .glassShape(Capsule(), tint: store.isEnabled(m) ? nil : T.accent.opacity(0.55), interactive: true, fallback: store.isEnabled(m) ? T.raised : T.accent).foregroundStyle(T.text)
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
        }
        .task { await loadExtra() }
    }
    private func loadExtra() async {
        guard m.provider == .ollama || m.provider == .openrouter else { return }
        lookup = .loading
        let id = m.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? m.id
        let found: OllamaExtra? = m.provider == .ollama ? try? await store.api.get("/api/modelinfo?id=" + id) : try? await store.api.get("/api/modelinfo?provider=openrouter&id=" + id, timeout: 60)
        if let found { extra = found; lookup = .done } else { lookup = .failed }
    }
}

// MARK: sorting and grouping

extension ModelRef {
    private var sizeParts: [String] { (sizeInfo ?? "").components(separatedBy: " · ") }
    private func number(_ s: String?) -> Double? { s.flatMap { Double($0.split(separator: " ").first.map { String($0).replacingOccurrences(of: "B", with: "") } ?? "") } }
    var totalB: Double? { number(sizeParts.first) }
    var activeB: Double? { sizeParts.count > 1 ? number(sizeParts[1]) : nil }
    var isMoE: Bool { activeB != nil || (family ?? "").lowercased().contains("moe") }
    /// "MoE", "Dense", or "Not listed" when the size is unknown.
    var kind: String { isMoE ? "MoE" : totalB != nil ? "Dense" : "Not listed" }
    var sizeClass: String {
        guard let b = totalB else { return "Not listed" }
        return b < 10 ? "Small, under 10B" : b < 40 ? "Medium, 10B to 40B" : b < 150 ? "Large, 40B to 150B" : "Huge, over 150B"
    }
    var familyName: String {
        let t = id.lowercased()
        for f in ["opus", "sonnet", "haiku"] where t.contains(f) { return f.capitalized }
        return "Other"
    }
}

enum ModelSort: String, CaseIterable {
    case smart = "Smartest first (estimated)", name = "Name", maker = "Maker", params = "Parameters, largest first", kind = "Kind (what it can do)", price = "Price, cheapest first", context = "Context, longest first", newest = "Newest first"
}
enum ModelGroup: String, CaseIterable {
    case maker = "Maker", kind = "Kind (what it can do)", size = "Size", none = "No subtabs"
    /// Also accepts the name "Kind" had before.
    static func saved(_ raw: String) -> ModelGroup { ModelGroup(rawValue: raw) ?? (raw.hasPrefix("Kind") ? .kind : .maker) }
}

extension ModelRef {
    /// A server that has not been updated does not list outputs, so fall back to the model's name.
    var makesImages: Bool { outputs?.contains("image") ?? (provider == .openrouter && (id.contains("-image") || id.contains("nano-banana"))) }
    var hearsAudio: Bool { inputs?.contains("audio") == true }
    /// What the model can do, for the "Kind" tabs. One model can have several.
    static let kindOrder = ["Thinking", "Sees images", "Makes images", "Hears audio", "Watches video", "Uses tools", "MoE", "Dense"]
    var kinds: [String] {
        let has = [thinking == true, vision == true, makesImages, hearsAudio, inputs?.contains("video") == true,
                   tools == true || provider == .claude || provider == .codex, isMoE, !isMoE && totalB != nil]
        return zip(Self.kindOrder, has).filter(\.1).map(\.0)
    }
}

/// Loose search: every word must appear somewhere, in any order, ignoring dashes, dots and spaces.
enum ModelSearch {
    static func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    /// nil when it does not match; higher is a closer match.
    static func score(_ query: String, _ m: ModelRef) -> Int? {
        let words = query.split(separator: " ").map { plain(String($0)) }.filter { !$0.isEmpty }
        if words.isEmpty { return 0 }
        let name = plain(m.name), id = plain(m.id)
        let extra = plain(Maker.name(m) + " " + (m.sizeInfo ?? "") + " " + (m.quant ?? "") + (m.vision == true ? " vision" : "") + (m.thinking == true ? " thinking" : ""))
        var total = 0
        for w in words {
            if name.hasPrefix(w) { total += 4 } else if name.contains(w) { total += 3 }
            else if id.contains(w) { total += 2 } else if extra.contains(w) { total += 1 }
            else { return nil }
        }
        return total
    }
}

enum ModelOrg {
    static func makerShort(_ m: ModelRef) -> String {
        let full = Maker.name(m)
        if let r = full.range(of: " base, ") { return String(full[..<r.lowerBound]) }
        if full.hasPrefix("repackaged") { return "Community" }
        return full
    }
    static func group(_ m: ModelRef, _ mode: ModelGroup) -> String {
        if mode == .kind { return m.kinds.first ?? "Not listed" }
        if m.provider == .claude { return m.familyName }
        if m.provider == .codex { return "All" }
        switch mode { case .maker: return makerShort(m); case .kind: return "All"; case .size: return m.sizeClass; case .none: return "All" }
    }
    /// Whether a model belongs under a subtab. By kind it can belong under several.
    static func belongs(_ m: ModelRef, _ mode: ModelGroup, _ tab: String) -> Bool { mode == .kind ? m.kinds.contains(tab) : group(m, mode) == tab }
    private static let sizeOrder = ["Small, under 10B", "Medium, 10B to 40B", "Large, 40B to 150B", "Huge, over 150B", "Not listed"]
    /// Subtab names for the given models, "All" first.
    static func tabs(_ items: [ModelRef], _ mode: ModelGroup) -> [String] {
        if mode == .kind {
            let found = Set(items.flatMap(\.kinds))
            return found.isEmpty ? [] : ["All"] + ModelRef.kindOrder.filter(found.contains)
        }
        var counts: [String: Int] = [:]
        for m in items { counts[group(m, mode), default: 0] += 1 }
        let names: [String]
        if items.first?.provider == .claude { names = ["Opus", "Sonnet", "Haiku", "Other"].filter { counts[$0] != nil } }
        else if mode == .size { names = sizeOrder.filter { counts[$0] != nil } }
        else { names = counts.keys.sorted { (counts[$0]!, $1) > (counts[$1]!, $0) } }
        return names.count > 1 ? ["All"] + names : []
    }
    /// How capable a model probably is. There is no benchmark feed, so this is an estimate:
    /// Claude by a fixed order, Codex by version, local models by size, cloud models by price and size.
    static let claudeRank = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-opus-4-7", "claude-opus-4-6", "claude-opus-4-5", "claude-sonnet-4-6", "claude-haiku-5-5", "claude-haiku-4-5"]
    static func smartScore(_ m: ModelRef) -> Double {
        switch m.provider {
        case .claude: return 10_000 - Double(claudeRank.firstIndex(of: m.id) ?? 50)
        case .codex:
            let v = m.id.split(whereSeparator: { !"0123456789.".contains($0) }).compactMap { Double($0) }.first ?? 0
            return v * 100 - (["mini", "nano", "spark"].contains { m.id.lowercased().contains($0) } ? 40 : 0)
        case .ollama: return (m.totalB ?? 0) + ((m.family ?? "").contains("moe") ? 0 : 0)
        case .openrouter: return (m.outPrice ?? 0) * 10 + (m.totalB ?? 0) * 0.5
        }
    }
    static let providerOrder: [Prov] = [.claude, .codex, .ollama, .openrouter]
    static func byProvider(_ items: [ModelRef], _ sort: ModelSort) -> [ModelRef] {
        providerOrder.flatMap { p in sorted(items.filter { $0.provider == p }, sort == .name ? .name : sort) }
    }
    static func sorted(_ items: [ModelRef], _ sort: ModelSort) -> [ModelRef] {
        func key<T: Comparable>(_ f: (ModelRef) -> T, descending: Bool = false) -> [ModelRef] {
            items.sorted { a, b in f(a) == f(b) ? a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending : (descending ? f(a) > f(b) : f(a) < f(b)) }
        }
        switch sort {
        case .smart: return items.enumerated().sorted { a, b in let x = smartScore(a.element), y = smartScore(b.element); return x == y ? a.offset < b.offset : x > y }.map(\.element)
        case .name:
            if items.allSatisfy({ $0.provider == .claude || $0.provider == .codex }) { return items }  // the server lists them newest first
            return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .maker: return key { makerShort($0) }
        case .params: return key({ $0.totalB ?? -1 }, descending: true)
        case .kind: return key { m in ModelRef.kindOrder.map { m.kinds.contains($0) ? "0" : "1" }.joined() }
        case .price: return key { ($0.inPrice ?? 0) + ($0.outPrice ?? 0) }
        case .context: return key({ $0.ctx ?? 0 }, descending: true)
        case .newest: return key({ $0.created ?? 0 }, descending: true)
        }
    }
}

/// Subtab chips plus sort and group menus, shared by the model picker and the cloud models page.
struct SortGroupBar: View {
    let tabs: [String]
    @Binding var sub: String
    @AppStorage("model.sort") private var sortRaw = ModelSort.smart.rawValue
    @AppStorage("model.group") private var groupRaw = ModelGroup.maker.rawValue
    var sort: ModelSort { ModelSort(rawValue: sortRaw) ?? .smart }
    var group: ModelGroup { ModelGroup.saved(groupRaw) }
    var showGroupMenu = true
    static func sortIcon(_ s: ModelSort) -> String { switch s { case .smart: "brain"; case .name: "textformat"; case .maker: "building.2"; case .params: "scalemass"; case .kind: "square.stack.3d.up"; case .price: "dollarsign.circle"; case .context: "text.alignleft"; case .newest: "clock" } }
    static func sortColor(_ s: ModelSort) -> Color { switch s { case .smart: .pink; case .name: .blue; case .maker: .indigo; case .params: .purple; case .kind: .teal; case .price: .green; case .context: .yellow; case .newest: .orange } }
    /// A labelled menu: each choice is named, the current one has a checkmark.
    private func chooser(_ title: String, _ name: String, _ color: Color, _ options: [(String, Bool, String, Color)], _ pick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(options, id: \.0) { o in
                Button { pick(o.0) } label: { if o.1 { Label(o.0, systemImage: "checkmark") } else { Text(o.0) } }
            }
        } label: { icon(name).foregroundStyle(color) }
            .accessibilityLabel(title + ": " + (options.first { $0.1 }?.0 ?? ""))
    }
    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tabs, id: \.self) { t in
                        Button { sub = t } label: {
                            Text(t).font(.system(size: 12, weight: .medium)).lineLimit(1).padding(.horizontal, 10).frame(height: 28)
                                .foregroundStyle(sub == t ? T.text : T.dim).background(Capsule().fill(sub == t ? Color.accentColor.opacity(0.35) : T.raised))
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(sub == t ? .isSelected : [])
                    }
                }
            }
            if showGroupMenu {
                chooser("Group by", "square.grid.2x2", .teal, ModelGroup.allCases.map { ($0.rawValue, $0 == group, "square.grid.2x2", Color.teal) }) { groupRaw = $0 }
            }
            chooser("Sort by", "arrow.up.arrow.down", .orange, ModelSort.allCases.map { ($0.rawValue, $0 == sort, Self.sortIcon($0), Self.sortColor($0)) }) { sortRaw = $0 }
        }.padding(.horizontal, 12)
    }
    private func icon(_ n: String) -> some View {
        Image(systemName: n).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 28).background(Circle().fill(T.raised)).frame(width: 44, height: 44).contentShape(Rectangle())
    }
}
