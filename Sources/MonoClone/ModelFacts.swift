import Foundation

/// What is known about a model beyond its name. Cloud and subscription details come from your server's
/// catalog (the same one the phone shows); local details come from the Ollama that runs the model.
struct ModelFacts: Codable, Equatable {
    var params: String?
    var activeParams: String?
    var quant: String?
    var ctx: Int?
    var maxOut: Int?
    var desc: String?
    var inputs: [String]?
    var outputs: [String]?
    var tools: Bool?
    var created: Int?
    var vision: Bool?
    var thinking: Bool?
    var family: String?
    var bytes: Int64?
    var inPrice: Double?
    var outPrice: Double?
    var tpsMeasured: Double?
    var tpsEst: Double?
    var ctxMax: Int?
    var ctxFit: Int?

    /// "30B · 3B active", from the stated size or a "30b" in the id.
    func size(_ id: String) -> String? {
        func inID(_ pattern: String) -> String? {
            guard let r = try? NSRegularExpression(pattern: pattern), let m = r.firstMatch(in: id.lowercased(), range: NSRange(id.startIndex..., in: id)),
                  let g = Range(m.range(at: 1), in: id.lowercased()) else { return nil }
            return String(id.lowercased()[g]) + "B"
        }
        guard let total = params?.uppercased() ?? inID(#"(?<![a-z0-9.])(\d+(?:\.\d+)?)b(?![a-z])"#) else { return nil }
        let active = activeParams?.uppercased() ?? inID(#"(?<![a-z0-9.])a(\d+(?:\.\d+)?)b(?![a-z])"#)
        if let active, active != total { return total + " · " + active + " active" }
        return total
    }
    var makesImages: Bool { outputs?.contains("image") == true }
    var hearsAudio: Bool { inputs?.contains("audio") == true }
    /// What the model can do, for the "Kind" tabs and row labels. One model can have several.
    static let kindOrder = ["Thinking", "Sees images", "Makes images", "Hears audio", "Watches video", "Uses tools", "MoE", "Dense"]
    func kinds(_ id: String) -> [String] {
        let has = [thinking == true, vision == true, makesImages, hearsAudio, inputs?.contains("video") == true, tools == true,
                   isMoE(id), !isMoE(id) && totalBillions(id) != nil]
        return zip(Self.kindOrder, has).filter(\.1).map(\.0)
    }
    func totalBillions(_ id: String) -> Double? { size(id).flatMap { Double($0.prefix { $0.isNumber || $0 == "." }) } }
    func isMoE(_ id: String) -> Bool { size(id)?.contains("active") == true || (family ?? "").lowercased().contains("moe") }
    static func ctxText(_ n: Int) -> String { n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1e6) : "\(Int((Double(n) / 1024).rounded()))K" }

    /// Server catalog keys ("openrouter:qwen/x") to facts.
    static func parse(catalog: [String: Any]) -> [String: ModelFacts] {
        var out: [String: ModelFacts] = [:]
        for slug in ["claude", "codex", "ollama", "openrouter"] {
            for entry in catalog[slug] as? [[String: Any]] ?? [] {
                guard let id = entry["id"] as? String, let data = try? JSONSerialization.data(withJSONObject: entry),
                      let facts = try? JSONDecoder().decode(ModelFacts.self, from: data) else { continue }
                out[slug + ":" + id] = facts
            }
        }
        return out
    }
}

enum ModelSort: String, CaseIterable {
    case smart = "Smartest first (estimated)", name = "Name", params = "Parameters, largest first", price = "Price, cheapest first", context = "Context, longest first", newest = "Newest first"
}
enum ModelGroup: String, CaseIterable {
    case none = "No subtabs", maker = "Maker", kind = "Kind (what it can do)", size = "Size"
    /// Also accepts the name "Kind" had before.
    static func saved(_ raw: String) -> ModelGroup { ModelGroup(rawValue: raw) ?? (raw.hasPrefix("Kind") ? .kind : .none) }
}

enum ModelOrg {
    static func maker(_ model: ModelOption) -> String {
        switch model.provider {
        case .claude: return "Anthropic"
        case .codex: return "OpenAI"
        case .antigravity: return "Google"
        case .custom: return "Custom"
        case .openrouter:
            let prefix = String(model.id.split(separator: "/").first ?? "")
            let names = ["openai": "OpenAI", "anthropic": "Anthropic", "google": "Google", "meta-llama": "Meta", "mistralai": "Mistral AI", "qwen": "Qwen", "deepseek": "DeepSeek",
                         "x-ai": "xAI", "nvidia": "NVIDIA", "microsoft": "Microsoft", "moonshotai": "Moonshot AI", "z-ai": "Z.ai", "minimax": "MiniMax", "amazon": "Amazon"]
            return names[prefix] ?? prefix.capitalized
        case .ollama:
            let t = model.id.lowercased()
            return [("qwen", "Qwen"), ("gemma", "Google"), ("llama", "Meta"), ("mistral", "Mistral AI"), ("phi", "Microsoft"), ("deepseek", "DeepSeek"), ("nomic", "Nomic")].first { t.contains($0.0) }?.1 ?? "Other"
        }
    }
    static func group(_ model: ModelOption, _ facts: ModelFacts, _ mode: ModelGroup) -> String {
        switch mode {
        case .none: return "All"
        case .maker: return maker(model)
        case .kind: return facts.kinds(model.id).first ?? "Not listed"
        case .size:
            guard let b = facts.totalBillions(model.id) else { return "Not listed" }
            return b < 10 ? "Under 10B" : b < 40 ? "10B to 40B" : b < 150 ? "40B to 150B" : "Over 150B"
        }
    }
    /// Whether a model belongs under a subtab. By kind it can belong under several.
    static func belongs(_ model: ModelOption, _ facts: ModelFacts, _ mode: ModelGroup, _ tab: String) -> Bool {
        mode == .kind ? facts.kinds(model.id).contains(tab) : group(model, facts, mode) == tab
    }
    private static let claudeRank = ["opus-5", "sonnet-5", "opus-4-7", "opus-4-6", "haiku-5", "opus-4-5", "sonnet-4-6", "haiku-4"]
    /// A rough estimate of capability, only used to order the list.
    static func smartScore(_ model: ModelOption, _ facts: ModelFacts) -> Double {
        switch model.provider {
        case .claude: return 1000 - Double(claudeRank.firstIndex { model.id.contains($0) } ?? claudeRank.count)
        case .codex:
            let version = model.id.split(separator: "-").compactMap { Double($0) }.first ?? 0
            let penalty = model.id.contains("mini") ? 0.3 : model.id.contains("nano") ? 0.5 : model.id.contains("luna") ? 0.05 : model.id.contains("terra") ? 0.02 : 0
            return version - penalty
        case .antigravity, .custom: return 0
        case .ollama: return facts.totalBillions(model.id) ?? 0
        case .openrouter: return (facts.outPrice ?? 0) * 10 + (facts.totalBillions(model.id) ?? 0) * 0.5
        }
    }
    static func sorted(_ models: [ModelOption], _ sort: ModelSort, facts: (ModelOption) -> ModelFacts) -> [ModelOption] {
        func by<T: Comparable>(_ key: (ModelFacts, ModelOption) -> T, descending: Bool) -> [ModelOption] {
            let keyed = models.map { ($0, key(facts($0), $0)) }
            return keyed.sorted { a, b in
                a.1 == b.1 ? a.0.name.localizedStandardCompare(b.0.name) == .orderedAscending : (descending ? a.1 > b.1 : a.1 < b.1)
            }.map(\.0)
        }
        switch sort {
        case .smart: return by({ f, m in smartScore(m, f) }, descending: true)
        case .name: return models.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .params: return by({ f, m in f.totalBillions(m.id) ?? -1 }, descending: true)
        case .price: return by({ f, _ in (f.inPrice ?? 0) + (f.outPrice ?? 0) }, descending: false)
        case .context: return by({ f, _ in f.ctx ?? f.ctxMax ?? 0 }, descending: true)
        case .newest: return by({ f, _ in f.created ?? 0 }, descending: true)
        }
    }
}

extension Store {
    /// Server catalog facts, with what this Mac knows itself laid on top.
    func facts(_ model: ModelOption) -> ModelFacts {
        let slug = SyncCodec.slugs[model.provider] ?? "claude"
        var f = catalogFacts[slug + ":" + RemoteOllama.plain(model.id)] ?? ModelFacts()
        if model.provider == .ollama {
            // A Mac copy is a different computer: drop your server's speed and fit figures.
            if !RemoteOllama.isRemote(model.id) { f.tpsMeasured = nil; f.tpsEst = nil; f.ctxFit = nil }
            if let info = ollamaInfo(model) {
                f.params = info.parameterSize ?? f.params; f.quant = info.quantization ?? f.quant; f.family = info.family ?? f.family
                f.bytes = info.sizeBytes > 0 ? info.sizeBytes : f.bytes; f.ctxMax = info.contextLength ?? f.ctxMax
            }
            if let mine = localSpeeds[model.id] { f.tpsMeasured = mine }
        }
        if let price = prices[model.id] { f.inPrice = price.input; f.outPrice = price.output }
        let can = capabilities(model)
        f.vision = can.vision || f.vision == true; f.thinking = can.thinking || f.thinking == true
        // Claude and Codex always work as agents; local models say so themselves.
        if model.provider == .claude || model.provider == .codex { f.tools = true }
        if model.provider == .ollama, let found = ollamaInfo(model)?.capabilities {
            if found.contains("tools") { f.tools = true }
            if found.contains("audio") { f.inputs = (f.inputs ?? []) + ["audio"] }
        }
        return f
    }
    /// Says so while a local model that is not in memory yet is loading.
    @MainActor func noteIfLoading(_ session: UUID, _ model: ModelOption) async {
        let remote = RemoteOllama.isRemote(model.id), name = RemoteOllama.plain(model.id)
        guard let loaded = try? await OllamaAPI.running(remote ? RemoteOllama.base : ollamaURL), loaded[name] == nil,
              let current = sessions.first(where: { $0.id == session }), current.working, current.messages.last?.text.isEmpty == true, current.messages.last?.thinking?.isEmpty != false else { return }
        statusNotes[session] = "Loading \(name) into memory" + (remote ? " on your server" : "")
    }
}
