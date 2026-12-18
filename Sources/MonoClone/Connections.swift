import SwiftUI
import UserNotifications
import Security
import LocalAuthentication

// Only provider API keys live here. Subscription credentials remain owned by the CLIs.
enum KeyVault {
    private static let lock = NSLock()
    private static var cache: [String: String?] = [:]
    /// Replaced only by tests.
    static var reader: (String) -> String? = KeyVault.readKeychain
    /// Keychain reads are slow and ran on the main thread every sync cycle, so each account is read once per launch.
    /// save() refreshes the entry; forget() drops all of them.
    static func read(_ account: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if let hit = cache[account] { return hit }
        let value = reader(account)
        cache[account] = .some(value)
        return value
    }
    static func forget() { lock.lock(); cache = [:]; lock.unlock() }
    static func readKeychain(_ account: String) -> String? {
        // Keys saved by older builds live under the previous service id; they are read there when missing under the current one.
        readKeychain(account, service: AppIdentity.keychainService) ?? readKeychain(account, service: AppIdentity.legacyID)
    }
    private static func readKeychain(_ account: String, service: String) -> String? {
        let context = LAContext(); context.interactionNotAllowed = true
        var result: CFTypeRef?
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context]
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    static func save(_ value: String, account: String) throws {
        lock.lock(); cache[account] = nil; lock.unlock()
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppIdentity.keychainService, kSecAttrAccount as String: account]
        let attributes = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query; item.merge(attributes) { _, new in new }
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw ConnectionError.message("Keychain could not save the key (\(added)).") }
        } else if status != errSecSuccess { throw ConnectionError.message("Keychain could not update the key (\(status)).") }
    }
}

enum ConnectionError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let s) = self { return s }; return nil }
}

enum HTTP {
    static var session = URLSession.shared
    static func request(_ url: URL, method: String? = nil, body: [String: Any]? = nil, key: String? = nil, timeout: TimeInterval = 180) throws -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        if let body { request.httpMethod = "POST"; request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let method { request.httpMethod = method }
        if let key { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        else if RemoteOllama.owns(url), let token = RemoteOllama.token(for: url) { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }
    /// Throws for non-2xx responses. Server bodies are never echoed (they may contain prompts or
    /// credential metadata), except the short `error` string from a local Ollama server.
    static func check(_ response: URLResponse, data: Data? = nil, ollamaErrors: Bool = false, providerMessage: Bool = false) throws {
        guard let response = response as? HTTPURLResponse else { throw ConnectionError.message("Invalid HTTP response.") }
        guard (200..<300).contains(response.statusCode) else {
            if ollamaErrors {
                if let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let error = json["error"] as? String {
                    throw ConnectionError.message("Ollama: " + String(error.prefix(200)))
                }
                throw ConnectionError.message(response.statusCode == 404 ? "Ollama: model not found (HTTP 404)." : "Ollama returned HTTP \(response.statusCode).")
            }
            if providerMessage, let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let error = json["error"] as? [String: Any], let message = error["message"] as? String {
                // OpenRouter error messages describe the key/model/credit, not your prompt.
                throw ConnectionError.message("OpenRouter: " + String(message.prefix(240)) + " (HTTP \(response.statusCode))")
            }
            throw ConnectionError.message("Provider returned HTTP \(response.statusCode). Check the connection, model and account credit.")
        }
    }
    static func data(_ url: URL, method: String? = nil, body: [String: Any]? = nil, key: String? = nil, timeout: TimeInterval = 180, ollamaErrors: Bool = false, providerMessage: Bool = false) async throws -> Data {
        let built = try HTTP.request(url, method: method, body: body, key: key, timeout: timeout)
        let (payload, response) = try await session.data(for: built)
        try check(response, data: payload, ollamaErrors: ollamaErrors, providerMessage: providerMessage)
        return payload
    }
    static func json(_ url: URL, body: [String: Any]? = nil, key: String? = nil, timeout: TimeInterval = 180, providerMessage: Bool = false) async throws -> [String: Any] {
        let payload = try await HTTP.data(url, body: body, key: key, timeout: timeout, providerMessage: providerMessage)
        guard let json = try JSONSerialization.jsonObject(with: payload) as? [String: Any] else { throw ConnectionError.message("Provider returned invalid JSON.") }
        return json
    }
    static func endpoint(_ base: String, _ path: String, local: Bool) throws -> URL {
        guard let url = URL(string: base.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path),
              let host = url.host, ["http", "https"].contains(url.scheme ?? ""), url.user == nil, url.password == nil else {
            throw ConnectionError.message("Enter a valid HTTP endpoint without credentials.")
        }
        if !local && url.scheme != "https" { throw ConnectionError.message("Cloud endpoints require HTTPS.") }
        if local && url.scheme == "http" && !["localhost", "127.0.0.1", "::1"].contains(host) && !RemoteOllama.owns(url) {
            throw ConnectionError.message("Use HTTPS for a remote Ollama host. Plain HTTP is allowed only on localhost.")
        }
        return url
    }
}

/// Full-window settings (docs/ui-review/reference-settings-general.png): search + grouped
/// navigation on the left, breadcrumb bar, centered page with titled cards of
/// title/description rows and a switch or segmented control on the right.
/// Only options that change real behavior are shown; see `Pref` for where each is read.
struct ConnectionSettings: View {
    @EnvironmentObject var store: Store
    @State private var page = SettingsPage.general
    @State private var requestingAlerts = false
    @State private var alertIssue: String?
    @State private var compactSettings = false
    @State private var settingsSearch = ""
    @State private var key = ""
    @State private var feedback = ""

    @AppStorage(Pref.sounds) private var sounds = false
    @AppStorage(Pref.notifications) private var notifications = false
    @AppStorage(Pref.notes) private var notesEnabled = true
    @AppStorage(Pref.terminalPlacement) private var terminalPlacement = "Bottom"
    @AppStorage(Pref.defaultPermission) private var defaultPermission = ""
    @AppStorage(Pref.defaultEffort) private var defaultEffort = Effort.medium.rawValue
    @AppStorage(Pref.systemSubscription) private var systemSubscription = ""
    @AppStorage(Pref.systemLocal) private var systemLocal = ""
    @AppStorage(Pref.ollamaContext) private var ollamaContext = 8192
    @AppStorage(Pref.ollamaRepeatPenalty) private var repeatPenalty = Pref.defaultRepeatPenalty
    @AppStorage(Pref.thinkBudget) private var thinkBudget = ReplyBudget.defaultThinking
    @AppStorage(Pref.answerLimit) private var answerLimit = ReplyBudget.defaultAnswer
    @AppStorage(Pref.ollamaKeepAlive) private var ollamaKeepAlive = "5m"
    @State private var showPermissionChoices = false
    @State private var deleteCandidate: String?

    enum SettingsPage: String, CaseIterable {
        case general = "General", customize = "Customize", appearance = "Appearance", keybindings = "Keybindings"
        case chat = "Chat", prompts = "System prompts", accounts = "Accounts", local = "Local models", cloud = "Cloud models", models = "Models"
        var group: String { [.general, .customize, .appearance, .keybindings].contains(self) ? "App" : "Agents" }
        var icon: String {
            switch self {
            case .general: "slider.horizontal.3"
            case .customize: "switch.2"
            case .appearance: "paintpalette"
            case .keybindings: "keyboard"
            case .chat: "bubble.left"
            case .prompts: "text.quote"
            case .accounts: "person.crop.circle"
            case .local: "desktopcomputer"
            case .cloud: "cloud"
            case .models: "square.stack.3d.up"
            }
        }
        var subtitle: String {
            switch self {
            case .general: "How MonoClone tells you an agent is done, and the panels it shows."
            case .appearance: "Chat text size, message width and mascot."
            case .customize: "Choose what is in each menu and bar: order, names, icons, your own items. Export or reset everything."
            case .keybindings: "Keyboard shortcuts in this version. They are fixed for now."
            case .chat: "What new chats start with."
            case .prompts: "Standing instructions shared by paid subscriptions and cloud models, plus a separate local prompt."
            case .accounts: "Add as many accounts as you like for Claude Code, Codex, Antigravity or your own command line tools."
            case .local: "Models installed in Ollama on this Mac: status, details, downloads and memory."
            case .cloud: "Use prepaid credit with OpenRouter."
            case .models: "Choose which cloud models are in your list."
            }
        }
        /// Words that the settings search matches besides the page title.
        var keywords: String {
            switch self {
            case .general: "sounds notifications alerts word wrap code notes terminal command panel placement sidebar data storage reveal"
            case .appearance: "mascot logo color theme text size message width"
            case .customize: "menu menus toolbar sidebar slash commands reorder hide show rename icon custom item shell command link prompt template export import reset personalization settings pages"
            case .keybindings: "shortcuts keys keyboard"
            case .chat: "default permission effort reasoning read-only full access new chat"
            case .prompts: "system prompt instructions persona rules claude codex local cloud"
            case .accounts: "codex claude chatgpt antigravity agy gemini sign in login profile account provider cli custom command"
            case .local: "ollama local server download pull delete load unload memory vram context keep alive quantization"
            case .cloud: "openrouter api key credit prepaid"
            case .models: "model id favorites catalog"
            }
        }
        /// The page name as shown, including a rename saved in Customize.
        var title: String { MenuStore.shared.title(MenuRegistry.settingsPages, rawValue) }
        func matches(_ query: String) -> Bool {
            let q = query.trimmingCharacters(in: .whitespaces)
            return q.isEmpty || rawValue.localizedCaseInsensitiveContains(q) || title.localizedCaseInsensitiveContains(q) || keywords.localizedCaseInsensitiveContains(q)
        }
    }

    /// Pages in the saved order, without the ones hidden in Customize (Customize itself never hides).
    @ObservedObject private var menus = MenuStore.shared
    private var visiblePages: [SettingsPage] {
        let ids = menus.shown(MenuRegistry.settingsPages).map(\.id)
        let pages = ids.compactMap { SettingsPage(rawValue: $0) }
        return pages.contains(.customize) ? pages : pages + [.customize]
    }

    private func refreshAlerts() async {
        guard !requestingAlerts, let status = await Notifier.permission(), !requestingAlerts else { return }
        if status == .denied {
            notifications = false
            alertIssue = "Notifications are blocked in System Settings."
        } else {
            if status == .notDetermined { notifications = false }
            alertIssue = nil
        }
    }

    private func close() { store.persist(); store.showConnections = false }

    var body: some View {
        HStack(spacing: 0) {
            if !compactSettings { navigation }
            VStack(spacing: 0) {
                if compactSettings {
                    HStack {
                        Picker("Settings", selection: $page) {
                            ForEach(visiblePages, id: \.self) { Text($0.title).tag($0) }
                        }.labelsHidden()
                        Button("Done") { close() }.keyboardShortcut(.cancelAction)
                    }.padding(.horizontal, 12).padding(.top, 36)
                } else { breadcrumb }
                GeometryReader { area in
                    ScrollView([.horizontal, .vertical]) {
                        VStack(alignment: .leading, spacing: 0) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(page.title).font(.system(size: 22, weight: .semibold)).foregroundStyle(T.text)
                                Text(page.subtitle).font(.system(size: 13)).foregroundStyle(T.dim)
                            }.padding(.bottom, 22)
                            VStack(alignment: .leading, spacing: 18) {
                                switch page {
                                case .general: generalPage
                                case .appearance: appearancePage
                                case .customize: CustomizePage()
                                case .keybindings: keybindingsPage
                                case .chat: chatPage
                                case .prompts: promptsPage
                                case .accounts: accountsPage
                                case .local: localPage
                                case .cloud: cloudPage
                                case .models: modelsPage
                                }
                            }
                        }
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.horizontal, compactSettings ? 12 : 40).padding(.top, compactSettings ? 12 : 36).padding(.bottom, 40)
                        .frame(width: max(340, area.size.width))
                    }.scrollIndicators(.never)
                }
                if [.accounts, .local, .cloud, .models].contains(page) { statusBar }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(pageBackground)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 900 } action: { compactSettings = $0 }
        .background(T.bg)
        .contentShape(Rectangle()) // shown over the workspace; keep clicks here
        .preferredColorScheme(.dark)
        .alert("Delete \(deleteCandidate ?? "")?", isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } })) {
            Button("Cancel", role: .cancel) { deleteCandidate = nil }
            Button("Delete", role: .destructive) {
                if let name = deleteCandidate { Task { await store.deleteOllamaModel(name) } }
                deleteCandidate = nil
            }
        } message: {
            Text("This removes the model's files from Ollama on this Mac. You can download it again later.")
        }
        .onAppear {
            page = SettingsPage(rawValue: store.settingsTarget) ?? .general
            if page == .local { Task { await store.refreshOllama() } }
        }
        .onChange(of: page) { _, newPage in if newPage == .local { Task { await store.refreshOllama() } } }
        .task { await refreshAlerts() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refreshAlerts() }
        }
        .onDisappear { store.persist() }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Text("Settings").foregroundStyle(T.dim)
            Text("/").foregroundStyle(T.faint)
            Text(page.title).foregroundStyle(T.text)
            Spacer()
        }
        .font(.system(size: 13))
        .padding(.horizontal, 24).frame(height: 44)
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { Spacer() }.frame(height: 39) // traffic-light row
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(T.faint)
                TextField("Search settings", text: $settingsSearch).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(T.text)
                    .onSubmit { if let first = visiblePages.first(where: { $0.matches(settingsSearch) }) { page = first } }
                if !settingsSearch.isEmpty {
                    Button { settingsSearch = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(T.faint) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .glassWell(14)
            .padding(.horizontal, 10).padding(.bottom, 10)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    let shown = visiblePages.filter { $0.matches(settingsSearch) }
                    ForEach(["App", "Agents"], id: \.self) { group in
                        let items = shown.filter { $0.group == group }
                        if !items.isEmpty {
                            Text(group).font(.system(size: 11.5, weight: .medium)).foregroundStyle(T.faint)
                                .padding(.horizontal, 12).padding(.top, group == "App" ? 6 : 20).padding(.bottom, 6)
                            ForEach(items, id: \.self) { item in
                                Button { page = item } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: item.icon).font(.system(size: 12)).foregroundStyle(page == item ? T.text : T.dim).frame(width: 16)
                                        Text(item.title).font(.system(size: 13, weight: page == item ? .medium : .regular)).foregroundStyle(page == item ? T.text : T.dim)
                                        Spacer(minLength: 0)
                                    }.padding(.horizontal, 12).frame(height: 34)
                                    .modifier(SideRow(selected: page == item))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if shown.isEmpty {
                        Text("No settings match.").font(.system(size: 12)).foregroundStyle(T.faint).padding(10)
                    }
                }.padding(.horizontal, 8)
            }.scrollIndicators(.never)
            Spacer(minLength: 0)
            Button { close() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 10, weight: .medium))
                    Text("Back to app").font(.system(size: 13))
                    Spacer()
                    Text("esc").font(.system(size: 10.5)).foregroundStyle(T.faint)
                }.foregroundStyle(T.dim).padding(.horizontal, 12).frame(height: 36).modifier(SideRow())
            }
            .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            .padding(.horizontal, 8).padding(.bottom, 10)
        }
        .frame(width: 260)
        .background(T.sidebar.opacity(Glass.tint))
    }

    // MARK: App pages

    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 26) {
            card("Alerts") {
                settingRow("Sounds", "Play a short sound when an agent finishes a turn.") {
                    Toggle("Sounds", isOn: $sounds).labelsHidden()
                }
                cardDivider
                settingRow("Notifications", "Send a macOS notification when an agent finishes while MonoClone is in the background.") {
                    Toggle("Notifications", isOn: Binding(get: { notifications }, set: { on in
                        guard on else { notifications = false; return }
                        requestingAlerts = true
                        Task {
                            defer { requestingAlerts = false }
                            do {
                                notifications = try await Notifier.requestPermission()
                                alertIssue = notifications ? nil : "Allow notifications in System Settings."
                            } catch {
                                notifications = false
                                alertIssue = error.localizedDescription
                            }
                        }
                    })).labelsHidden().disabled(requestingAlerts)
                }
                if let alertIssue {
                    VStack(alignment: .leading) {
                        Text(alertIssue).font(.caption).textSelection(.enabled)
                        if let link = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            Link("Open Notification Settings", destination: link)
                        }
                    }.padding(12)
                }
            }
            card("Workspace") {
                settingRow("Notes", "Show Notes in chat context menus, composer options, the menu bar and slash commands.") {
                    Toggle("Notes", isOn: $notesEnabled).labelsHidden()
                }
                cardDivider
                settingRow("Terminal", "Show the panel for commands you run yourself.") {
                    Toggle("Terminal", isOn: $store.showTerminal).labelsHidden()
                }
                cardDivider
                settingRow("Terminal placement", "Docked below the chat, or as a column on the right.") {
                    segmented([("Bottom", "Bottom"), ("Side panel", "Side panel")], selection: $terminalPlacement)
                }
            }
            card("Data") {
                settingRow("Workspace file", "Sessions are saved to ~/Library/Application Support/MonoClone/workspace.json (owner read/write only).") {
                    action("Reveal", icon: "folder") {
                        let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/MonoClone/workspace.json")
                        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        else { NSWorkspace.shared.open(url.deletingLastPathComponent()) }
                    }
                }
                settingRow("Import from Monocode Native", store.importStatus.isEmpty ? "Copies your chats (text and tool steps) from Monocode Native. It reads a copy of Monocode's database and never changes it. Chats already imported are skipped." : store.importStatus) {
                    action("Import chats", icon: "square.and.arrow.down") { store.importMonocodeChats() }
                }
                cardDivider
                settingRow("Sync with your server and phone", (store.syncStatus.isEmpty ? "Chats, favorites and settings sync with your server so the phone app shows the same chats. Project folders your chats use are copied there too and brought back when changed. Needs Tailscale. The token is kept in the Keychain." : store.syncStatus) + (store.mirrorStatus.isEmpty ? "" : " " + store.mirrorStatus)) {
                    SyncControls()
                }
            }
        }
        .toggleStyle(.switch).tint(T.toggle).controlSize(.small)
    }

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 26) {
            AppearanceDesigner()
            card("Chat text") {
                ChatAppearancePanel().frame(maxWidth: .infinity, alignment: .leading)
            }
            card("Mascot") {
                settingRow("Color", "Used for the mascot while agents work.") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 4)]) {
                        ForEach(logoColors.indices, id: \.self) { i in
                            Button { store.logoIndex = i } label: {
                                Circle().fill(logoColors[i]).frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(Color.white, lineWidth: store.logoIndex == i ? 2 : 0).padding(-3))
                                    .frame(width: 28, height: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityLabel("Mascot color \(i + 1)")
                                .accessibilityAddTraits(store.logoIndex == i ? .isSelected : [])
                        }
                    }
                }
                cardDivider
                settingRow("Mascot", "Shown beside usage while agents work.") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 28), spacing: 4)]) {
                        ForEach(Mascot.all) { m in
                            Button { store.mascot = m.id } label: {
                                MascotView(mascot: m, color: store.mascot == m.id ? store.logoColor : T.dim, size: 14, always: true)
                                    .frame(width: 28, height: 28)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(store.mascot == m.id ? Color.white.opacity(0.12) : .clear))
                            }.buttonStyle(.plain).accessibilityLabel(m.name).accessibilityAddTraits(store.mascot == m.id ? .isSelected : [])
                                .help(m.name)
                        }
                    }
                }
            }
        }
        .toggleStyle(.switch).tint(T.toggle).controlSize(.small)
    }

    private var keybindingsPage: some View {
        let keys: [(String, String)] = menus.shown(MenuRegistry.settingsKeys).map { ($0.title, $0.shortcut ?? "") }
        return card("Shortcuts") {
            ForEach(Array(keys.enumerated()), id: \.offset) { index, item in
                if index > 0 { cardDivider }
                HStack {
                    Text(item.0).font(.system(size: 13)).foregroundStyle(T.text)
                    Spacer()
                    Text(item.1).font(.system(size: 12, design: .rounded)).foregroundStyle(T.dim)
                        .padding(.horizontal, 8).frame(height: 24)
                        .glassWell(8)
                }.padding(.horizontal, 18).frame(height: 46)
            }
        }
    }

    // MARK: Building blocks

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(T.dim).padding(.leading, 6)
            VStack(spacing: 0) { content() }
                .glassCard(20)
        }
    }
    private var cardDivider: some View { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 22) }

    /// A token limit slider; 0 shows as "Off".
    private func budgetSlider(_ value: Binding<Int>, _ top: Double, step: Double, label: String) -> some View {
        HStack(spacing: 8) {
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }), in: 0...top, step: step) { Text(label) }
                .labelsHidden().tint(T.accent).frame(width: 160)
            Text(value.wrappedValue == 0 ? "Off" : value.wrappedValue.formatted()).font(.system(size: 12).monospacedDigit()).foregroundStyle(T.text).frame(width: 44, alignment: .trailing)
        }
    }
    private func settingRow<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        let layout = compactSettings ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 20))
        return layout {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text)
                Text(detail).font(.system(size: 12)).foregroundStyle(T.dim).fixedSize(horizontal: false, vertical: true)
            }
            if !compactSettings { Spacer(minLength: 0) }
            control()
        }.padding(.horizontal, 24).padding(.vertical, 20)
    }

    private func segmented<V: Hashable>(_ options: [(String, V)], selection: Binding<V>) -> some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button { selection.wrappedValue = option.1 } label: {
                    Text(option.0).font(.system(size: 12, weight: selection.wrappedValue == option.1 ? .medium : .regular))
                        .foregroundStyle(selection.wrappedValue == option.1 ? T.text : T.dim)
                        .padding(.horizontal, 11).frame(height: 26)
                        .background(Capsule().fill(selection.wrappedValue == option.1 ? Color.white.opacity(0.14) : .clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .glassEffect(.regular, in: Capsule())
        .fixedSize()
    }

    // MARK: Agent pages

    private var accountsPage: some View { ProviderAccountsPage() }

    /// Green dot + "Signed in" from the last read-only status check (shown immediately after launch
    /// from the saved result, then refreshed in the background). Checking never signs anyone out.
    private func signInLabel(_ state: SignInState?, fallback: String) -> some View {
        HStack(spacing: 5) {
            if let state {
                Circle().fill(state.signedIn ? T.add : T.del).frame(width: 6, height: 6)
                Text(state.signedIn ? "Signed in" + (state.detail.isEmpty ? "" : " · " + state.detail) : "Signed out")
                    .font(.system(size: 11)).foregroundStyle(state.signedIn ? T.add : T.del)
                Text("· checked " + (ageString(state.checked) == "now" ? "just now" : ageString(state.checked) + " ago")).font(.system(size: 11)).foregroundStyle(T.faint)
            } else {
                Text(fallback).font(.system(size: 11)).foregroundStyle(T.dim)
            }
        }
    }

    private var promptsPage: some View {
        VStack(alignment: .leading, spacing: 22) {
            promptEditor("Paid subscriptions and cloud", icon: Provider.claude, text: $systemSubscription,
                         how: "Shared by Claude Code, Codex and OpenRouter cloud models. Includes a complete final changelog after the work is finished.")
            promptEditor("Local models", icon: Provider.ollama, text: $systemLocal,
                         how: "Added to the built-in instructions for Ollama models on this Mac. Keep it short; small models have small context windows.")
            Text("Changes apply to your next message. Existing Claude conversations pick them up too.").font(.system(size: 11)).foregroundStyle(T.faint)
        }
    }

    private func promptEditor(_ title: String, icon: Provider, text: Binding<String>, how: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                SourceBar(provider: icon).frame(height: 16)
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text)
                Spacer()
                Text("\(text.wrappedValue.count) characters").font(.system(size: 11)).foregroundStyle(T.faint)
                if !text.wrappedValue.isEmpty { action("Clear") { text.wrappedValue = "" } }
            }
            Text(how).font(.system(size: 11)).foregroundStyle(T.dim).lineSpacing(3)
            ZStack(alignment: .topLeading) {
                TextEditor(text: text).font(.system(size: 12.5)).scrollContentBackground(.hidden)
                    .foregroundStyle(T.text).padding(6).frame(height: 130)
                if text.wrappedValue.isEmpty {
                    Text("No standing instructions.").font(.system(size: 12.5)).foregroundStyle(T.faint).padding(.horizontal, 11).padding(.top, 14).allowsHitTesting(false)
                }
            }.background(fieldBackground)
        }.padding(14).background(rowBackground)
    }

    private var chatPage: some View {
        let current = Permission(rawValue: defaultPermission)
        return VStack(alignment: .leading, spacing: 26) {
            card("New chats") {
                settingRow("Default permission", "Cloud models start with Full access until you choose a default here. You can change access in the composer.") {
                    Button { showPermissionChoices.toggle() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: current?.icon ?? "slider.horizontal.3").font(.system(size: 11)).foregroundStyle(current == .full ? Color.yellow : T.dim)
                            Text(current?.rawValue ?? "By provider").font(.system(size: 12, weight: .medium))
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(T.dim)
                        }.foregroundStyle(T.text).padding(.horizontal, 10).frame(height: 30).background(buttonBackground)
                    }
                    .buttonStyle(.plain).fixedSize()
                    .dropdown(isPresented: $showPermissionChoices, edge: .below) {
                        MenuPanel(width: 285) {
                            MenuItem(icon: "slider.horizontal.3", title: "By provider", detail: "Cloud starts with Full access. Other models use the synced setting or Read-only.", checked: current == nil) {
                                defaultPermission = ""
                                store.resetPermissionOverride()
                                showPermissionChoices = false
                            }
                            ForEach(Permission.allCases, id: \.self) { option in
                                MenuItem(icon: option.icon, title: option.rawValue, detail: option.detail,
                                         checked: option == current, tint: option == .full ? Color.yellow : T.dim) {
                                    defaultPermission = option.rawValue; store.resetPermissionOverride(); showPermissionChoices = false
                                }
                            }
                        }
                    }
                }
                cardDivider
                settingRow("Default effort", "Starting effort for Codex and Claude. If the selected model does not support it, its own default is used.") {
                    segmented(Effort.menu(for: .claude).map { ($0.rawValue, $0.rawValue) }, selection: $defaultEffort)
                }
            }
        }
    }

    /// Local models, modeled on OpenEnd's Ollama features: server status and version, installed
    /// models with size/quantization/context/capabilities, loaded-in-memory state, load/unload,
    /// download with progress, delete, and chat defaults. Every control calls the Ollama API.
    private var localPage: some View {
        VStack(alignment: .leading, spacing: 26) {
            card("Server") {
                HStack(spacing: 11) {
                    providerBadge(.ollama)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(store.ollamaVersion == nil ? T.del : T.add).frame(width: 7, height: 7)
                            Text(store.ollamaVersion.map { "Ollama \($0)" } ?? "Not connected")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(T.text)
                        }
                        Text(store.ollamaVersion == nil
                             ? "Start the Ollama app or run ollama serve, then refresh."
                             : "\(store.ollamaModels.count) installed · \(store.ollamaModels.filter(\.loaded).count) loaded in memory")
                            .font(.system(size: 11)).foregroundStyle(T.dim)
                    }
                    Spacer()
                    if store.ollamaChecking { ProgressView().controlSize(.small) }
                    action("Refresh", icon: "arrow.clockwise") { Task { await store.refreshOllama() } }
                        .disabled(store.ollamaChecking)
                }.padding(.horizontal, 18).padding(.vertical, 14)
                cardDivider
                settingRow("Server address", "Plain HTTP is allowed only on this Mac. Use HTTPS for another computer.") {
                    TextField("http://127.0.0.1:11434", text: $store.ollamaURL)
                        .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced)).foregroundStyle(T.text)
                        .frame(maxWidth: 220).padding(.horizontal, 9).frame(height: 28).background(fieldBackground)
                        .onSubmit { Task { await store.refreshOllama() } }
                }
            }
            card("Chat with local models") {
                settingRow("Context length", "How much of the conversation the model sees (num_ctx). Longer uses more memory.") {
                    segmented([("4K", 4096), ("8K", 8192), ("16K", 16384), ("32K", 32768)], selection: $ollamaContext)
                }
                cardDivider
                settingRow("Repeat penalty", "Higher punishes repeating harder. 0 is off. Lower it if code or lists come out odd.") {
                    HStack(spacing: 8) {
                        // Shown as 0 to 1. Ollama's own scale starts at 1 (off), so the stored value is this plus 1.
                        Slider(value: Binding(get: { repeatPenalty - 1 }, set: { repeatPenalty = 1 + $0 }), in: 0...1, step: 0.05) { Text("Repeat penalty") }.labelsHidden().tint(T.accent).frame(width: 160)
                        Text(String(format: "%.2f", repeatPenalty - 1)).font(.system(size: 12).monospacedDigit()).foregroundStyle(T.text)
                    }
                }
                cardDivider
                settingRow("Thinking limit", "Where thinking starts to be punished. Past it, the longer a local model thinks the more likely it is to be stopped and made to answer; there is no fixed cutoff. Off lets it think as long as it likes.") {
                    budgetSlider($thinkBudget, 4000, step: 250, label: "Thinking limit")
                }
                cardDivider
                settingRow("Answer limit", "Where long replies start to be punished. Past it, the longer a local reply runs the more likely it is to be cut off with a note; there is no fixed cutoff. Off means no limit.") {
                    budgetSlider($answerLimit, 3000, step: 100, label: "Answer limit")
                }
                cardDivider
                settingRow("Keep loaded", "How long Ollama keeps a model in memory after a reply or Load (keep_alive).") {
                    segmented([("5 min", "5m"), ("30 min", "30m"), ("1 hour", "1h"), ("Always", "-1")], selection: $ollamaKeepAlive)
                }
            }
            card("Download a model") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Model name, for example qwen3:4b", text: $store.pullName)
                            .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(T.text)
                            .padding(.horizontal, 9).frame(height: 30).background(fieldBackground)
                            .disabled(store.pullProgress != nil)
                            .onSubmit { store.pullOllamaModel() }
                        if store.pullProgress != nil {
                            action("Stop", icon: "stop.fill") { store.cancelOllamaPull() }
                        } else {
                            action("Download", icon: "arrow.down.circle") { store.pullOllamaModel() }
                                .disabled(store.pullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.ollamaVersion == nil)
                        }
                    }
                    if let progress = store.pullProgress {
                        VStack(alignment: .leading, spacing: 5) {
                            if let fraction = progress.fraction { ProgressView(value: fraction).tint(T.accent) }
                            else { ProgressView().progressViewStyle(.linear).tint(T.accent) }
                            HStack {
                                Text(progress.status.isEmpty ? "Working…" : progress.status).lineLimit(1)
                                Spacer()
                                if let completed = progress.completed, let total = progress.total, total > 0 {
                                    Text(OllamaModelInfo.formatBytes(completed) + " of " + OllamaModelInfo.formatBytes(total))
                                }
                            }.font(.system(size: 11)).foregroundStyle(T.dim)
                        }
                    }
                    HStack(spacing: 4) {
                        Text("Downloads only start when you press Download. Names come from the")
                        Link("Ollama library", destination: URL(string: "https://ollama.com/library")!).foregroundStyle(T.accent)
                    }.font(.system(size: 11)).foregroundStyle(T.faint)
                }.padding(.horizontal, 22).padding(.vertical, 18)
            }
            card("Installed models") {
                if store.ollamaModels.isEmpty {
                    Text(store.ollamaVersion == nil ? "Connect to Ollama to see installed models." : "No models installed yet. Download one above.")
                        .font(.system(size: 12)).foregroundStyle(T.dim)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 15)
                } else {
                    ForEach(Array(store.ollamaModels.enumerated()), id: \.element.id) { index, info in
                        if index > 0 { cardDivider }
                        ollamaRow(info)
                    }
                }
            }
        }
    }

    private func ollamaRow(_ info: OllamaModelInfo) -> some View {
        let inUse = store.model.provider == .ollama && store.model.id == info.name
        let busy = store.ollamaBusy.contains(info.name)
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Text(info.name).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text).lineLimit(1).textSelection(.enabled)
                    if info.loaded { tag("Loaded", color: T.add) }
                    if inUse { tag("In use", color: T.accent) }
                }
                Text(Self.ollamaDetail(info)).font(.system(size: 11)).foregroundStyle(T.dim)
                    .fixedSize(horizontal: false, vertical: true)
                if !info.capabilities.isEmpty {
                    HStack(spacing: 4) { ForEach(info.capabilities, id: \.self) { tag($0, color: T.dim) } }
                }
                if !info.capabilities.isEmpty && !info.supportsTools {
                    Text("No tool support: this model can chat but cannot read or edit files.")
                        .font(.system(size: 10.5)).foregroundStyle(T.faint)
                }
            }
            Spacer(minLength: 8)
            if busy { ProgressView().controlSize(.small).padding(.top, 4) }
            HStack(spacing: 6) {
                action(inUse ? "Selected" : "Use") { store.chooseModel(ModelOption(id: info.name, name: info.name, provider: .ollama)) }
                    .disabled(inUse)
                action(info.loaded ? "Unload" : "Load") { Task { await store.setOllamaLoaded(info.name, loaded: !info.loaded) } }
                    .disabled(busy)
                    .help(info.loaded ? "Free its memory now (keep_alive 0)" : "Load into memory so the first reply is faster")
                Button { deleteCandidate = info.name } label: {
                    Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(T.del)
                        .frame(width: 28, height: 28).background(buttonBackground)
                }.buttonStyle(.plain).help("Delete from Ollama").disabled(busy)
            }
        }.padding(.horizontal, 18).padding(.vertical, 13)
    }

    static func ollamaDetail(_ info: OllamaModelInfo, now: Date = Date()) -> String {
        var parts: [String] = []
        if let size = info.parameterSize { parts.append(size) }
        if let quant = info.quantization { parts.append(quant) }
        if let family = info.family { parts.append(family) }
        parts.append(OllamaModelInfo.formatBytes(info.sizeBytes) + " on disk")
        if let context = info.contextLength { parts.append((context >= 1024 ? "\(context / 1024)K" : "\(context)") + " max context") }
        if info.loaded && info.vramBytes > 0 { parts.append(OllamaModelInfo.formatBytes(info.vramBytes) + " in GPU memory") }
        let relative = RelativeDateTimeFormatter()
        if info.loaded, let expires = info.expiresAt, expires > now, expires.timeIntervalSince(now) < 86_400 {
            parts.append("unloads " + relative.localizedString(for: expires, relativeTo: now))
        }
        if let modified = info.modifiedAt { parts.append("updated " + relative.localizedString(for: modified, relativeTo: now)) }
        return parts.joined(separator: " · ")
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 6).frame(height: 17)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.12)))
    }

    private var cloudPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 11) {
                providerBadge(.openrouter)
                VStack(alignment: .leading, spacing: 3) {
                    Text("OpenRouter").font(.system(size: 13, weight: .medium)).foregroundStyle(T.text)
                    Text("Prepaid, pay per token").font(.system(size: 11)).foregroundStyle(T.dim)
                }
                Spacer()
                Link(destination: URL(string: "https://openrouter.ai/settings/credits")!) {
                    HStack(spacing: 5) { Text("Add credit"); Image(systemName: "arrow.up.right").font(.system(size: 9)) }
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(T.text)
                        .padding(.horizontal, 10).frame(height: 30).background(buttonBackground)
                }.buttonStyle(.plain)
            }
            labelledField("API key") {
                HStack(spacing: 10) {
                    SecureField("Paste your OpenRouter key", text: $key)
                        .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(T.text)
                    action("Save") { saveKey() }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            HStack(spacing: 5) {
                Image(systemName: "lock").font(.system(size: 10))
                Text(feedback.isEmpty ? "Keys are stored in macOS Keychain" : feedback)
                    .font(.system(size: 11))
            }.foregroundStyle(T.dim)
            HStack {
                Link("Get an API key", destination: URL(string: "https://openrouter.ai/settings/keys")!)
                    .font(.system(size: 11)).foregroundStyle(T.accent)
                Spacer()
                action("Test key", icon: "checkmark.shield") { Task { await store.testOpenRouterKey() } }
                action("Refresh catalog", icon: "arrow.clockwise") { Task { await store.refreshModels(.openrouter) } }
            }
            Rectangle().fill(T.line).frame(height: 1)
            Text("Add credit to your OpenRouter account, then choose a model at the top of the chat. Card details and billing stay with OpenRouter.")
                .font(.system(size: 11)).foregroundStyle(T.dim).lineSpacing(3)
            Text("The catalog includes open-weight and proprietary models. Check a model's license if you need open source.")
                .font(.system(size: 11)).foregroundStyle(T.faint).lineSpacing(3)
            let loaded = store.models.filter { $0.provider == .openrouter }.count
            if loaded > 0 {
                HStack { Text("\(loaded) models available").font(.system(size: 12)).foregroundStyle(T.text); Spacer(); action("Choose more models") { store.showCloudChooser = true } }
                    .padding(12).background(rowBackground)
            }
        }
    }

    private var modelsPage: some View { CloudModelChooser() }

    private var statusBar: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "info.circle").font(.system(size: 10)).padding(.top, 1)
                Text(page == .accounts ? store.authStatus : page == .local ? store.ollamaStatus : store.connectionStatus)
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 0)
                Button("Refresh") {
                    switch page {
                    case .accounts: store.refreshSignIn()
                    case .local: Task { await store.refreshOllama() }
                    default: Task { await store.refreshModels(.openrouter) }
                    }
                }
            }.foregroundStyle(T.dim).padding(.horizontal, 24).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 78)
    }

    /// Local models pages read green and cloud pages blue; every other page keeps the neutral look.
    private var pageTint: Color? { page == .local ? T.local : page == .cloud ? T.cloud : nil }
    private var pageBackground: Color {
        switch page {
        default: return T.bg.opacity(0.35)
        }
    }
    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06))
    }
    private var buttonBackground: some View { Capsule().fill(Color.white.opacity(0.10)) }
    private var fieldBackground: some View { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)) }

    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).tracking(0.7).foregroundStyle(T.faint)
    }
    private func providerBadge(_ provider: Provider) -> some View {
        ProviderIcon(provider: provider, size: 15).frame(width: 32, height: 32)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.08)))
    }
    private func action(_ title: String, icon: String? = nil, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10)) }
                Text(title).font(.system(size: 11, weight: .medium))
            }.foregroundStyle(T.text).padding(.horizontal, 10).frame(height: 30).background(buttonBackground)
        }.buttonStyle(.plain)
    }
    private func labelledField<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(T.dim)
            content().padding(.horizontal, 10).frame(minHeight: 36).background(fieldBackground)
        }
    }
    private func saveKey() {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        do { try KeyVault.save(value, account: "openrouter"); key = ""; feedback = "Key saved in macOS Keychain." }
        catch { feedback = error.localizedDescription }
    }

}
