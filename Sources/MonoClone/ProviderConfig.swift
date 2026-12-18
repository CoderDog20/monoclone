import SwiftUI

/// How a command line provider writes its answer.
enum CLIOutputMode: String, Codable, CaseIterable {
    /// Every line printed is shown as reply text.
    case plain
    /// Newline-delimited JSON events (init, step_update, result), read on a best-effort basis.
    case streamJSON = "stream-json"
    var label: String { self == .plain ? "Plain text lines" : "stream-json events" }
}

/// Describes how to run one command line coding tool so it can go through the same Runner path as Claude Code and Codex.
/// Argument templates are split on spaces (quotes group words). Placeholders: {model} {prompt} {effort} {resume} {cwd} {system}.
/// A token whose placeholder is empty is left out, together with the flag in front of it (`--model {model}` vanishes with no model).
struct CLIProviderSpec: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var command: String
    var args: String
    /// Added when a conversation is resumed. {resume} is the session or conversation id.
    var resumeArgs: String = ""
    /// Extra arguments per permission level, keyed by `Permission.rawValue`.
    var permissionArgs: [String: String] = [:]
    var env: [String: String] = [:]
    /// Environment variable that holds the account's config directory (empty if the tool has none).
    var configEnvVar: String = ""
    var output: CLIOutputMode = .plain
    var symbol: String = "terminal"
    var colorHex: String = "7C8CF8"
    /// Model ids offered in pickers. Any other id can be typed.
    var models: [String] = []
    /// Effort words the tool understands, passed as {effort}. Empty means no effort control.
    var efforts: [String] = []
    /// Arguments that print the sign-in state (exit status 0 means signed in) and that start a sign-in. Empty if the tool has none.
    var statusArgs: String = ""
    var loginArgs: String = ""
    /// Shown in Settings under the provider.
    var note: String = ""
    /// False for presets that were written from documentation and not run on this machine.
    var verified = false

    var usesStdin: Bool { !args.contains("{prompt}") }

    /// Antigravity CLI. Flags are from the official docs (antigravity.google/docs/cli/reference and /headless):
    /// -p, --output-format, --model, --effort, --conversation, --mode, --dangerously-skip-permissions.
    /// The CLI documents no config-directory variable and no sign-in subcommand: sign in once by running `agy` in a terminal.
    static let antigravity = CLIProviderSpec(
        id: "antigravity", name: "Antigravity", command: "agy",
        args: "-p {prompt} --output-format text --model {model} --effort {effort}",
        resumeArgs: "--conversation {resume}",
        permissionArgs: [
            Permission.readOnly.rawValue: "--mode plan", Permission.supervised.rawValue: "--mode plan",
            Permission.autoEdits.rawValue: "--mode accept-edits", Permission.auto.rawValue: "--mode accept-edits",
            Permission.full.rawValue: "--dangerously-skip-permissions"],
        output: .plain, symbol: "arrow.up.forward.circle", colorHex: "4C8DF6",
        efforts: ["low", "medium", "high", "xhigh", "max"],
        note: "Preset written from Google's published agy docs. agy was not installed when it was made, so it is unverified here. Edit the arguments if your version differs. Sign in once by running agy in a terminal; run agy models to see model ids.",
        verified: false)

    /// Splits a template into words. Single or double quotes keep spaces together.
    static func tokens(_ template: String) -> [String] {
        var out: [String] = [], current = "", quote: Character? = nil, started = false
        for ch in template {
            if let q = quote { if ch == q { quote = nil } else { current.append(ch) } }
            else if ch == "\"" || ch == "'" { quote = ch; started = true }
            else if ch == " " || ch == "\t" || ch == "\n" { if started || !current.isEmpty { out.append(current) }; current = ""; started = false }
            else { current.append(ch) }
        }
        if started || !current.isEmpty { out.append(current) }
        return out
    }

    /// Fills placeholders. Empty values drop their token and a bare flag in front of it.
    static func fill(_ template: String, _ values: [String: String]) -> [String] {
        let words = tokens(template)
        var out: [String] = [], keptFlag: [Bool] = []
        for word in words {
            let names = values.keys.filter { word.contains("{" + $0 + "}") }
            var text = word
            for name in names { text = text.replacingOccurrences(of: "{" + name + "}", with: values[name] ?? "") }
            if !names.isEmpty, text.isEmpty {
                if let last = out.last, keptFlag.last == true, last.hasPrefix("-") { out.removeLast(); keptFlag.removeLast() }
                continue
            }
            out.append(text); keptFlag.append(names.isEmpty)
        }
        return out
    }

    /// The final argument list for one run.
    func arguments(model: String, prompt: String, effort: String, resume: String?, cwd: String, system: String = "", permission: Permission) -> [String] {
        let values = ["model": model == "default" ? "" : model, "prompt": prompt, "effort": efforts.isEmpty ? "" : effort, "resume": resume ?? "", "cwd": cwd, "system": system]
        var list = Self.fill(args, values)
        if resume != nil, !resumeArgs.isEmpty { list += Self.fill(resumeArgs, values) }
        if let extra = permissionArgs[permission.rawValue] { list += Self.fill(extra, values) }
        return list
    }

    /// The model entry this provider offers for a raw model id. Custom providers carry their id so the right command runs.
    func modelOption(_ raw: String) -> ModelOption {
        if id == Self.antigravity.id { return ModelOption(id: raw, name: name + " " + raw, provider: .antigravity) }
        return ModelOption(id: id + "::" + raw, name: name + " " + raw, provider: .custom)
    }
    /// The id to pass as {model} for an option made by `modelOption`.
    static func rawModel(_ option: ModelOption) -> String {
        guard option.provider == .custom, let range = option.id.range(of: "::") else { return option.id }
        return String(option.id[range.upperBound...])
    }
    static func specID(of option: ModelOption) -> String? {
        if option.provider == .antigravity { return antigravity.id }
        guard option.provider == .custom, let range = option.id.range(of: "::") else { return nil }
        return String(option.id[..<range.lowerBound])
    }
}

/// Everything saved in the "providers" personalization area.
struct ProviderConfig: Codable, Equatable {
    var accounts: [AccountProfile]
    var specs: [CLIProviderSpec]

    static var `default`: ProviderConfig { ProviderConfig(accounts: AccountProfile.defaults, specs: [CLIProviderSpec.antigravity]) }

    static var exists: Bool { FileManager.default.fileExists(atPath: PersonalConfig.url("providers").path) }

    static func load() -> ProviderConfig {
        var config = PersonalConfig.load("providers", fallback: ProviderConfig.default)
        config.normalize()
        return config
    }
    func save() { PersonalConfig.save(self, as: "providers") }

    /// Keeps the antigravity preset available and drops accounts that point at a missing CLI.
    mutating func normalize() {
        if !specs.contains(where: { $0.id == CLIProviderSpec.antigravity.id }) { specs.insert(.antigravity, at: 0) }
        var seen = Set<String>()
        accounts = accounts.filter { seen.insert($0.id).inserted }
    }

    /// Accounts from a workspace saved before accounts were user-defined: ids stay, old built-in names become neutral,
    /// names the user chose are kept, and a Codex account is added if there is none.
    static func migrate(saved: [AccountProfile]) -> [AccountProfile] {
        var list = saved
        var position = 0
        for index in list.indices where list[index].kind == .claude {
            position += 1
            let lower = list[index].name.lowercased()
            if lower.hasSuffix(" · existing login") || lower.hasSuffix(" · separate login") || list[index].name.trimmingCharacters(in: .whitespaces).isEmpty {
                list[index].name = "Account \(position)"
            }
        }
        if !list.contains(where: { $0.kind == .codex }) { list.append(AccountProfile(id: "codex", name: "Codex", kind: .codex)) }
        return list
    }
}

/// Plain account list editing, used by Settings and tests.
extension Array where Element == AccountProfile {
    /// A new id that is not taken: "claude-code-2", "codex-3", ...
    func freshID(base: String) -> String {
        let slug = base.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        let root = slug.isEmpty ? "account" : slug
        if !contains(where: { $0.id == root }) { return root }
        var n = 2
        while contains(where: { $0.id == "\(root)-\(n)" }) { n += 1 }
        return "\(root)-\(n)"
    }
    /// Adds an account of a kind with a neutral name ("Claude Code 2") and the default colour for its place.
    @discardableResult mutating func addAccount(kind: Provider, cliID: String? = nil, name: String? = nil, configDirectory: String? = nil) -> AccountProfile {
        let base = name ?? ProviderRegistry.kindName(kind, cliID: cliID)
        let same = filter { $0.kind == kind && $0.cliID == cliID }.count
        let shown = name ?? (same == 0 ? base : "\(base) \(same + 1)")
        let account = AccountProfile(id: freshID(base: shown), name: shown, configDirectory: configDirectory, kind: kind, cliID: cliID)
        append(account)
        return account
    }
    mutating func removeAccount(_ id: String) { removeAll { $0.id == id } }
    mutating func moveAccount(_ id: String, by delta: Int) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        let j = Swift.min(Swift.max(i + delta, 0), count - 1)
        if i != j { swapAt(i, j) }
    }
    var enabledAccounts: [AccountProfile] { filter(\.enabled) }
}

extension AccountProfile {
    /// The key sign-in state is stored under. The default Codex account keeps the older plain "codex" key.
    var loginKey: String { kind == .codex && id == "codex" ? "codex" : kind.slug + ":" + id }
    /// Key for one usage window ("5h" or "week").
    func usageKey(_ window: String) -> String { kind == .codex && id == "codex" ? "codex:" + window : kind.slug + ":" + id + ":" + window }
    /// Only Claude Code and Codex report rate-limit readings.
    var reportsUsage: Bool { kind == .claude || kind == .codex }
    /// Name without a trailing " · detail".
    var shortName: String { name.components(separatedBy: " · ").first ?? name }
}

/// Process-wide copy of the account list and CLI descriptors, so code outside the Store (command building,
/// worker parsing, colours) sees what Settings saved. The Store keeps it current.
enum ProviderRegistry {
    nonisolated(unsafe) static var accounts: [AccountProfile] = AccountProfile.defaults
    nonisolated(unsafe) static var specs: [CLIProviderSpec] = [.antigravity]

    static func spec(id: String?) -> CLIProviderSpec? { id.flatMap { id in specs.first { $0.id == id } } }
    static func spec(for provider: Provider, account: AccountProfile?) -> CLIProviderSpec? {
        switch provider {
        case .antigravity: return spec(id: account?.cliID ?? CLIProviderSpec.antigravity.id)
        case .custom: return spec(id: account?.cliID)
        default: return nil
        }
    }
    static func kindName(_ kind: Provider, cliID: String?) -> String {
        if kind == .custom || kind == .antigravity, let spec = spec(id: cliID ?? (kind == .antigravity ? "antigravity" : nil)) { return spec.name }
        return kind.rawValue
    }

    /// Colours for accounts without a chosen one, by kind and position among accounts of that kind.
    static let palette = ["E8733F", "F55CA3", "3FA9FF", "5CC7A0", "A68CF2", "F2C14E", "7C8CF8", "E0605E"]

    static func color(_ account: AccountProfile, in list: [AccountProfile]? = nil) -> Color {
        if let hex = account.colorHex, let c = AppearanceColor.color(hex) { return c }
        let all = list ?? accounts
        let index = all.firstIndex { $0.id == account.id } ?? 0
        let position = all[..<Swift.min(index, all.count)].filter { $0.kind == account.kind }.count
        switch account.kind {
        case .codex: return position == 0 ? T.offline : AppearanceColor.color(palette[(position + 2) % palette.count]) ?? T.offline
        case .claude: return position == 0 ? T.accent : AppearanceColor.color(palette[position % palette.count]) ?? T.accent
        case .antigravity, .custom:
            if let hex = spec(id: account.cliID)?.colorHex, let c = AppearanceColor.color(hex) { return c }
            return AppearanceColor.color(palette[(position + 6) % palette.count]) ?? T.dim
        default: return T.dim
        }
    }
    static func color(provider: Provider, accountID: String?) -> Color {
        if let account = accounts.first(where: { $0.id == accountID }), account.kind == provider { return color(account) }
        if let account = accounts.first(where: { $0.kind == provider }) { return color(account) }
        return T.source(provider)
    }
}

extension Store {
    /// Accounts of a kind that are switched on, in the order the user arranged them.
    func accounts(of provider: Provider) -> [AccountProfile] { accounts.filter { $0.kind == provider && $0.enabled } }

    /// The account a message to `model` runs as: the chosen one if it fits, otherwise the first that does.
    func account(for model: ModelOption, preferred id: String?) -> AccountProfile? {
        guard model.provider.isCLI else { return nil }
        func fits(_ a: AccountProfile) -> Bool {
            guard a.kind == model.provider else { return false }
            if model.provider == .custom { return a.cliID == CLIProviderSpec.specID(of: model) }
            return true
        }
        if let chosen = accounts.first(where: { $0.id == id && fits($0) }) { return chosen }
        return accounts.first { fits($0) && $0.enabled } ?? accounts.first(where: fits)
    }

    /// Models the user's CLI providers offer (Antigravity and custom commands).
    var providerModels: [ModelOption] {
        var out: [ModelOption] = []
        for spec in providerSpecs where accounts.contains(where: { $0.enabled && ($0.cliID ?? (CLIProviderSpec.antigravity.id)) == spec.id && ($0.kind == .custom || $0.kind == .antigravity) }) {
            let raws = spec.models.isEmpty ? ["default"] : spec.models
            for raw in raws { out.append(spec.modelOption(raw)) }
        }
        return out
    }

    /// Writes accounts and descriptors to the "providers" area and refreshes the process-wide copy.
    func saveProviders() {
        // Tests and previews (syncAllowed false) must not change the process-wide copy or the real files.
        guard syncAllowed else { return }
        ProviderRegistry.accounts = accounts
        ProviderRegistry.specs = providerSpecs
        ProviderConfig(accounts: accounts, specs: providerSpecs).save()
    }
    /// Reloads from disk (after an import or reset).
    func reloadProviders() {
        let config = ProviderConfig.load()
        accounts = config.accounts; providerSpecs = config.specs
        ProviderRegistry.accounts = accounts; ProviderRegistry.specs = providerSpecs
    }
    /// Old saved workspaces carry their own accounts. They are migrated once, when no providers file exists yet.
    func adoptSavedAccounts(_ saved: [AccountProfile]) {
        if ProviderConfig.exists { ProviderRegistry.accounts = accounts; return }
        accounts = ProviderConfig.migrate(saved: saved)
        saveProviders()
    }

    func addAccount(kind: Provider, cliID: String? = nil) {
        accounts.addAccount(kind: kind, cliID: cliID ?? (kind == .antigravity ? CLIProviderSpec.antigravity.id : nil))
    }
    func removeAccount(_ id: String) {
        accounts.removeAccount(id)
        if accountID == id { accountID = accounts.first(where: { $0.kind == .claude && $0.enabled })?.id ?? accounts.first?.id ?? "existing" }
    }

    /// Adds a typed model id to a CLI provider's list and selects it.
    func addProviderModel(spec id: String, raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let i = providerSpecs.firstIndex(where: { $0.id == id }) else { return }
        if !providerSpecs[i].models.contains(text) { providerSpecs[i].models.append(text) }
        chooseModel(providerSpecs[i].modelOption(text))
    }
}

/// A small field under the model list for typing any model id of a CLI provider.
struct ProviderModelAdder: View {
    @EnvironmentObject var store: Store
    var close: () -> Void
    @State private var text = ""
    @State private var specID = CLIProviderSpec.antigravity.id
    var body: some View {
        let shown = store.providerSpecs.filter { spec in store.accounts.contains { ($0.cliID ?? CLIProviderSpec.antigravity.id) == spec.id && ($0.kind == .antigravity || $0.kind == .custom) } }
        if !shown.isEmpty {
            HStack(spacing: 6) {
                if shown.count > 1 {
                    Picker("", selection: $specID) { ForEach(shown) { Text($0.name).tag($0.id) } }.labelsHidden().frame(width: 110)
                }
                TextField("Type any model id", text: $text).textFieldStyle(.plain).font(.system(size: 12))
                    .onSubmit { add(shown) }
                Button("Add") { add(shown) }.controlSize(.small).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(.horizontal, 10).frame(minHeight: 32)
        }
    }
    private func add(_ shown: [CLIProviderSpec]) {
        let id = shown.contains { $0.id == specID } ? specID : (shown.first?.id ?? specID)
        store.addProviderModel(spec: id, raw: text); text = ""; close()
    }
}
