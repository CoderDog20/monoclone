import Foundation

/// Model details this Mac can get by itself, so they do not depend on reaching your server:
/// cloud models from OpenRouter's public pages, local models from Ollama's library, Codex from its
/// own cached list. Only model names are ever sent, and no key or account is used.
enum WebFacts {
    // MARK: size stated in a description

    /// (total, active) as "552B" when the text says them.
    static func statedSize(_ text: String) -> (total: String?, active: String?) {
        func numbers(_ pattern: String) -> [Double] {
            guard let r = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
            return r.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
                guard let n = Range(m.range(at: 1), in: text), let u = Range(m.range(at: 2), in: text), let value = Double(text[n]) else { return nil }
                return value * (text[u].lowercased().hasPrefix("t") ? 1000 : 1)
            }
        }
        let unit = #"(\d+(?:\.\d+)?)[ -]?(trillion|billion|[TB])\b"#
        let totals = numbers(unit + #"[ -](?:total[ -])?param"#) + numbers(unit + #"[ -](?:total|backbone)"#)
        let active = (numbers(unit + #"[ -](?:active|activated)"#).first) ?? numbers(#"activat\w+ (?:only |about |roughly )?"# + unit).first
        let total = totals.max()
        func show(_ v: Double?) -> String? { v.map { $0 < 10 && $0 != $0.rounded() ? String(format: "%.1fB", $0) : "\(Int($0.rounded()))B" } }
        // A text that only names the active size has not told us the total.
        return (total == active ? nil : show(total), show(active))
    }

    // MARK: cloud

    /// Facts for every model in OpenRouter's public list.
    static func cloudFacts(from data: Data) -> [String: ModelFacts] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = json["data"] as? [[String: Any]] else { return [:] }
        var out: [String: ModelFacts] = [:]
        for m in list {
            guard let id = m["id"] as? String else { continue }
            let supported = m["supported_parameters"] as? [String] ?? [], architecture = m["architecture"] as? [String: Any]
            let inputs = architecture?["input_modalities"] as? [String]
            let desc = m["description"] as? String ?? ""
            let price = m["pricing"] as? [String: Any]
            var f = ModelFacts()
            f.desc = desc; f.ctx = m["context_length"] as? Int; f.maxOut = (m["top_provider"] as? [String: Any])?["max_completion_tokens"] as? Int
            f.outputs = architecture?["output_modalities"] as? [String]
            f.inputs = inputs; f.vision = inputs?.contains("image"); f.tools = (m["supported_parameters"] as? [String])?.contains("tools"); f.thinking = supported.contains("reasoning"); f.created = m["created"] as? Int
            f.inPrice = (price?["prompt"] as? String).flatMap(Double.init).map { $0 * 1_000_000 }
            f.outPrice = (price?["completion"] as? String).flatMap(Double.init).map { $0 * 1_000_000 }
            (f.params, f.activeParams) = statedSize(desc)
            out["openrouter:" + id] = f
        }
        return out
    }

    /// OpenRouter's list cuts descriptions off with "..."; the model's web page carries the whole text.
    static func fullDescription(page: String, short: String) -> String {
        let stem = String(short.trimmingCharacters(in: CharacterSet(charactersIn: ".… ")).prefix(80))
        guard !stem.isEmpty, let regex = try? NSRegularExpression(pattern: #"\\"description\\":\\"((?:\\\\.|[^\\])*?)\\""#) else { return short }
        func unescape(_ s: String) -> String? { try? JSONSerialization.jsonObject(with: Data(("\"" + s + "\"").utf8), options: .fragmentsAllowed) as? String }
        var best = short
        for match in regex.matches(in: page, range: NSRange(page.startIndex..., in: page)) {
            guard let range = Range(match.range(at: 1), in: page), let once = unescape(String(page[range])), let text = unescape(once) ?? Optional(once) else { continue }
            if text.hasPrefix(stem), text.count > best.count || best.hasSuffix("...") { best = text }
        }
        return best
    }

    static func quantization(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let endpoints = (json["data"] as? [String: Any])?["endpoints"] as? [[String: Any]] else { return nil }
        let levels = Set(endpoints.compactMap { $0["quantization"] as? String }.filter { $0 != "unknown" && !$0.isEmpty })
        return levels.isEmpty ? nil : levels.sorted().joined(separator: "/")
    }

    // MARK: local

    /// The ollama.com page for a model, only for publicly published names (never your own custom names).
    static func ollamaPage(_ name: String) -> URL? {
        let base = String(name.split(separator: ":").first ?? "")
        guard !base.isEmpty, !base.hasPrefix("hf.co") else { return nil }
        if base.contains("/") { return URL(string: "https://ollama.com/" + base) }
        let families = ["gemma", "qwen", "llama", "mistral", "mixtral", "phi", "deepseek", "nomic-embed", "gpt-oss", "granite", "llava"]
        let ownCopy = base.contains("-abl") || base.contains("hermes")
        return families.contains(where: base.hasPrefix) && !ownCopy ? URL(string: "https://ollama.com/library/" + base) : nil
    }

    static func metaDescription(_ html: String) -> String? {
        guard let r = try? NSRegularExpression(pattern: #"<meta name="description" content="([^"]*)""#),
              let m = r.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)), let g = Range(m.range(at: 1), in: html) else { return nil }
        let text = String(html[g]).replacingOccurrences(of: "&#39;", with: "'").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
        return text.isEmpty ? nil : text
    }

    // MARK: written here, for what no page describes

    static let claude: [String: String] = [
        "claude-opus-5-5": "Newest and most capable Opus. Best for hard, long coding tasks.",
        "claude-sonnet-5-5": "Newest Sonnet. Fast and strong, the everyday choice.",
        "claude-haiku-5-5": "Newest Haiku. Smallest, fastest and easiest on your limits."]

    static func codexDescription(_ id: String, cache: Data?) -> String? {
        guard let cache, let json = try? JSONSerialization.jsonObject(with: cache) as? [String: Any], let models = json["models"] as? [[String: Any]] else { return nil }
        return models.first { $0["slug"] as? String == id }?["description"] as? String
    }

    /// Something true to show at once, before or without any lookup.
    static func fallback(_ model: ModelOption, _ f: ModelFacts) -> String {
        switch model.provider {
        case .claude:
            if let known = claude[model.id] { return known }
            let kind = model.id.contains("opus") ? "Opus, the strongest line" : model.id.contains("sonnet") ? "Sonnet, the everyday line" : "Haiku, the small fast line"
            return "An earlier Claude model from the \(kind). Kept for when you want the older behavior."
        case .codex:
            return "OpenAI coding model run through the Codex CLI on your ChatGPT subscription."
        case .antigravity, .custom:
            return "A model run through a command line tool you set up under Settings > Accounts."
        case .openrouter:
            return "A cloud model from \(ModelOrg.maker(model)), run through OpenRouter and paid per use."
        case .ollama:
            let where_ = RemoteOllama.isRemote(model.id) ? "your server" : "this Mac"
            let facts = [f.family.map { "\($0) family" }, f.params.map { "\($0) parameters" }, f.quant.map { "\($0) compression" }].compactMap { $0 }.joined(separator: ", ")
            return "A model that runs entirely on \(where_) with Ollama, free and offline\(facts.isEmpty ? "." : ": " + facts + ".")"
        }
    }

    static func get(_ url: URL) async -> Data? {
        var request = URLRequest(url: url, timeoutInterval: 20); request.setValue("Mozilla/5.0 (MonoClone)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }
}

extension Store {
    /// Lays facts from the web over what is already known, without erasing anything with a blank.
    func absorb(_ new: [String: ModelFacts]) {
        for (key, f) in new {
            var merged = catalogFacts[key] ?? ModelFacts()
            // A full description fetched earlier must not be replaced by the cut-off one.
            if let d = f.desc, !d.isEmpty, !(d.hasSuffix("...") && (merged.desc?.count ?? 0) > d.count) { merged.desc = d }
            merged.ctx = f.ctx ?? merged.ctx; merged.maxOut = f.maxOut ?? merged.maxOut; merged.inputs = f.inputs ?? merged.inputs; merged.outputs = f.outputs ?? merged.outputs
            merged.vision = f.vision ?? merged.vision; merged.tools = f.tools ?? merged.tools; merged.thinking = f.thinking ?? merged.thinking
            merged.created = f.created ?? merged.created; merged.inPrice = f.inPrice ?? merged.inPrice; merged.outPrice = f.outPrice ?? merged.outPrice
            merged.params = f.params ?? merged.params; merged.activeParams = f.activeParams ?? merged.activeParams; merged.quant = f.quant ?? merged.quant
            catalogFacts[key] = merged
        }
    }
    func saveFacts() {
        guard canSaveState else { return }
        try? FileManager.default.createDirectory(at: Self.factsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(catalogFacts) { try? data.write(to: Self.factsURL, options: .atomic) }
    }
    @MainActor func refreshWebFacts() async {
        guard let url = URL(string: "https://openrouter.ai/api/v1/models"), let data = await WebFacts.get(url) else { return }
        let found = WebFacts.cloudFacts(from: data)
        guard !found.isEmpty else { return }
        absorb(found); saveFacts()
        await addImageOnlyModels()
    }
    /// Puts the picture-only models in the cloud list, so they can be ticked and chatted with.
    @MainActor func addImageOnlyModels() async {
        guard let url = URL(string: "https://openrouter.ai/api/v1/images/models"), let data = await WebFacts.get(url),
              let list = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["data"] as? [[String: Any]] else { return }
        let known = Set(models.filter { $0.provider == .openrouter }.map(\.id))
        // Only the ones the main list lacks: models that also write text are already there with their prices.
        let extra = ChatImages.imageOnlyModels(from: list).filter { catalogFacts["openrouter:" + $0.model.id]?.outputs?.contains("text") != true }
        models += extra.map(\.model).filter { !known.contains($0.id) }
        absorb(Dictionary(extra.map { ("openrouter:" + $0.model.id, $0.facts) }, uniquingKeysWith: { first, _ in first })); saveFacts()
    }
    /// Longer details looked up when a model's info is opened, and remembered.
    @MainActor func modelDetails(_ model: ModelOption) async {
        let slug = SyncCodec.slugs[model.provider] ?? "claude", key = slug + ":" + RemoteOllama.plain(model.id)
        var f = ModelFacts()
        switch model.provider {
        case .claude, .antigravity, .custom: return
        case .codex:
            let cache = try? Data(contentsOf: URL(fileURLWithPath: NSHomeDirectory() + "/.codex/models_cache.json"))
            f.desc = WebFacts.codexDescription(model.id, cache: cache)
        case .ollama:
            guard let url = WebFacts.ollamaPage(RemoteOllama.plain(model.id)), let page = await WebFacts.get(url) else { return }
            f.desc = WebFacts.metaDescription(String(decoding: page, as: UTF8.self))
        case .openrouter:
            guard let path = model.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return }
            let known = catalogFacts[key]
            if let url = URL(string: "https://openrouter.ai/api/v1/models/\(path)/endpoints"), let data = await WebFacts.get(url) { f.quant = WebFacts.quantization(from: data) }
            if let short = known?.desc, short.hasSuffix("..."), let url = URL(string: "https://openrouter.ai/" + path), let page = await WebFacts.get(url) {
                let full = WebFacts.fullDescription(page: String(decoding: page, as: UTF8.self), short: short)
                f.desc = full; (f.params, f.activeParams) = WebFacts.statedSize(full)
            }
        }
        absorb([key: f]); saveFacts()
    }
}
