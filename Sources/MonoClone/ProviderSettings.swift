import SwiftUI

/// Settings > Accounts: any number of accounts per provider, plus the command line providers they can use.
struct ProviderAccountsPage: View {
    @EnvironmentObject var store: Store
    @State private var openSpec: String?
    @State private var openAccount: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            label("ACCOUNTS")
            VStack(spacing: 0) {
                ForEach(Array(store.accounts.enumerated()), id: \.element.id) { index, account in
                    accountRow(index, account)
                    if index < store.accounts.count - 1 { Rectangle().fill(T.line).frame(height: 1).padding(.leading, 50) }
                }
                if store.accounts.isEmpty { Text("No accounts yet. Add one below.").font(.system(size: 12)).foregroundStyle(T.dim).padding(14) }
            }.background(rowBackground)
            HStack(spacing: 8) {
                Menu {
                    Button("Claude Code") { store.addAccount(kind: .claude) }
                    Button("Codex") { store.addAccount(kind: .codex) }
                    ForEach(store.providerSpecs) { spec in
                        Button(spec.name) { store.addAccount(kind: spec.id == CLIProviderSpec.antigravity.id ? .antigravity : .custom, cliID: spec.id) }
                    }
                } label: { chip("Add account", icon: "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                Spacer()
                let count = store.models.filter { $0.provider == .codex }.count
                Text(count > 0 ? "\(count) Codex models" : "Codex model list not cached yet.").font(.system(size: 11)).foregroundStyle(T.dim)
                button("Reload models", icon: "arrow.clockwise") { Task { await store.refreshModels(.codex) } }
            }
            Text("Each account signs in separately. Pick the account in the composer before sending. Add a config folder to keep a second sign-in apart (CLAUDE_CONFIG_DIR for Claude Code, CODEX_HOME for Codex).")
                .font(.system(size: 11)).foregroundStyle(T.dim).lineSpacing(3)

            label("COMMAND LINE PROVIDERS")
            VStack(spacing: 0) {
                ForEach(Array(store.providerSpecs.enumerated()), id: \.element.id) { index, spec in
                    specRow(index, spec)
                    if index < store.providerSpecs.count - 1 { Rectangle().fill(T.line).frame(height: 1).padding(.leading, 50) }
                }
            }.background(rowBackground)
            HStack {
                button("Add custom CLI", icon: "plus") {
                    let id = "cli-" + String(UUID().uuidString.prefix(6)).lowercased()
                    store.providerSpecs.append(CLIProviderSpec(id: id, name: "My CLI", command: "my-cli", args: "{prompt}", note: "Runs your command with the prompt. Set the arguments to match the tool."))
                    openSpec = id
                }
                Spacer()
            }
            Text("A provider is a command, an argument template and how to read its output. Placeholders: {model} {prompt} {effort} {resume} {cwd} {system}. A part with an empty placeholder is left out with its flag.")
                .font(.system(size: 11)).foregroundStyle(T.dim).lineSpacing(3)

            if !store.loginOutput.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(store.loginOutput).font(.system(size: 11, design: .monospaced)).foregroundStyle(T.text).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(fieldBackground)
                    button("Cancel sign-in") { store.cancelLogin() }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: PersonalConfig.didChange)) { _ in store.reloadProviders() }
    }

    // MARK: Accounts

    private func accountRow(_ index: Int, _ account: AccountProfile) -> some View {
        let state = store.signIn[account.loginKey]
        let color = ProviderRegistry.color(account, in: store.accounts)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                icon(account).frame(width: 32, height: 32).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.18)))
                VStack(alignment: .leading, spacing: 3) {
                    TextField("Account name", text: $store.accounts[index].name).textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(T.text)
                    HStack(spacing: 5) {
                        Text(ProviderRegistry.kindName(account.kind, cliID: account.cliID)).font(.system(size: 11)).foregroundStyle(T.faint)
                        signInLabel(state, account)
                    }
                }
                Spacer(minLength: 4)
                if account.kind == .claude || account.kind == .codex || spec(account)?.statusArgs.isEmpty == false {
                    button("Check", icon: "arrow.clockwise") { store.checkLogin(account.kind, account: account); store.refreshSignIn() }
                }
                if account.kind == .claude || account.kind == .codex || spec(account)?.loginArgs.isEmpty == false {
                    button(state?.signedIn == true ? "Sign in again" : "Sign in") { store.startLogin(account.kind, account: account) }
                }
                Toggle("", isOn: $store.accounts[index].enabled).labelsHidden().toggleStyle(.switch).controlSize(.mini).help("Use this account")
                Button { openAccount = openAccount == account.id ? nil : account.id } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 14)).foregroundStyle(T.dim).frame(width: 28, height: 28)
                }.buttonStyle(.plain).help("Colour, folder, order, remove").accessibilityLabel("Account options")
            }
            if openAccount == account.id {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Colour").font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 90, alignment: .leading)
                        ColorPicker("", selection: colorBinding(index), supportsOpacity: false).labelsHidden()
                        if account.colorHex != nil { button("Default") { store.accounts[index].colorHex = nil } }
                        Spacer()
                        button("Up", icon: "arrow.up") { store.accounts.moveAccount(account.id, by: -1) }
                        button("Down", icon: "arrow.down") { store.accounts.moveAccount(account.id, by: 1) }
                    }
                    HStack(spacing: 8) {
                        Text("Config folder").font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 90, alignment: .leading)
                        TextField("Default login", text: Binding(get: { store.accounts[index].configDirectory ?? "" },
                                                                set: { store.accounts[index].configDirectory = $0.isEmpty ? nil : $0 }))
                            .textFieldStyle(.plain).font(.system(size: 11, design: .monospaced)).padding(.horizontal, 8).frame(height: 28).background(fieldBackground)
                    }
                    HStack {
                        Spacer()
                        button("Remove account") { store.removeAccount(account.id) }
                    }
                }.padding(.leading, 42)
            }
        }.padding(12)
    }

    private func spec(_ account: AccountProfile) -> CLIProviderSpec? { store.providerSpecs.first { $0.id == account.cliID } }

    private func colorBinding(_ index: Int) -> Binding<Color> {
        Binding(get: { ProviderRegistry.color(store.accounts[index], in: store.accounts) },
                set: { store.accounts[index].colorHex = AppearanceColor.hex($0) })
    }

    @ViewBuilder private func icon(_ account: AccountProfile) -> some View {
        if account.kind == .claude || account.kind == .codex { ProviderIcon(provider: account.kind, size: 15) }
        else {
            Image(systemName: spec(account)?.symbol ?? "terminal").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ProviderRegistry.color(account, in: store.accounts))
        }
    }

    private func signInLabel(_ state: SignInState?, _ account: AccountProfile) -> some View {
        HStack(spacing: 5) {
            if let state {
                Circle().fill(state.signedIn ? T.add : T.del).frame(width: 6, height: 6)
                Text(state.signedIn ? "Signed in" + (state.detail.isEmpty ? "" : " · " + state.detail) : "Signed out")
                    .font(.system(size: 11)).foregroundStyle(state.signedIn ? T.add : T.del).lineLimit(1)
            } else {
                Text(account.configDirectory == nil ? "Uses the CLI's normal login" : "Separate sign-in").font(.system(size: 11)).foregroundStyle(T.dim)
            }
        }
    }

    // MARK: Command line providers

    private func specRow(_ index: Int, _ spec: CLIProviderSpec) -> some View {
        let color = AppearanceColor.color(spec.colorHex) ?? T.dim
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: spec.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 32, height: 32).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color.opacity(0.18)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(spec.name).font(.system(size: 12, weight: .medium)).foregroundStyle(T.text)
                    Text(spec.command + (spec.verified ? "" : "  ·  unverified preset")).font(.system(size: 11)).foregroundStyle(T.faint)
                }
                Spacer()
                Button { openSpec = openSpec == spec.id ? nil : spec.id } label: {
                    Text(openSpec == spec.id ? "Close" : "Edit").font(.system(size: 11, weight: .medium)).foregroundStyle(T.text).padding(.horizontal, 10).frame(height: 28).background(buttonBackground)
                }.buttonStyle(.plain)
            }
            if !spec.note.isEmpty {
                Text(spec.note).font(.system(size: 11)).foregroundStyle(T.dim).lineSpacing(3).fixedSize(horizontal: false, vertical: true).padding(.leading, 42)
            }
            if openSpec == spec.id { editor(index, spec).padding(.leading, 42) }
        }.padding(12)
    }

    private func editor(_ i: Int, _ spec: CLIProviderSpec) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Name", $store.providerSpecs[i].name)
            field("Command", $store.providerSpecs[i].command, mono: true)
            field("Arguments", $store.providerSpecs[i].args, mono: true)
            field("Resume args", $store.providerSpecs[i].resumeArgs, mono: true)
            field("Config env var", $store.providerSpecs[i].configEnvVar, mono: true)
            field("Environment", Binding(get: { spec.env.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ") },
                                         set: { text in
                var out: [String: String] = [:]
                for part in text.split(separator: ";") {
                    let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    if pair.count == 2, !pair[0].isEmpty { out[pair[0]] = pair[1] }
                }
                store.providerSpecs[i].env = out
            }), mono: true)
            HStack(spacing: 8) {
                Text("Output").font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 90, alignment: .leading)
                Picker("", selection: $store.providerSpecs[i].output) { ForEach(CLIOutputMode.allCases, id: \.self) { Text($0.label).tag($0) } }.labelsHidden().frame(width: 190)
                Spacer()
            }
            field("Models", Binding(get: { spec.models.joined(separator: ", ") },
                                    set: { store.providerSpecs[i].models = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }), mono: true)
            field("Effort levels", Binding(get: { spec.efforts.joined(separator: ", ") },
                                           set: { store.providerSpecs[i].efforts = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }), mono: true)
            field("Status args", $store.providerSpecs[i].statusArgs, mono: true)
            field("Sign-in args", $store.providerSpecs[i].loginArgs, mono: true)
            field("Read-only args", permissionBinding(i, .readOnly), mono: true)
            field("Edits args", permissionBinding(i, .autoEdits), mono: true)
            field("Full access args", permissionBinding(i, .full), mono: true)
            field("Icon (SF Symbol)", $store.providerSpecs[i].symbol, mono: true)
            HStack(spacing: 8) {
                Text("Colour").font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 90, alignment: .leading)
                ColorPicker("", selection: Binding(get: { AppearanceColor.color(spec.colorHex) ?? T.dim },
                                                   set: { store.providerSpecs[i].colorHex = AppearanceColor.hex($0) }), supportsOpacity: false).labelsHidden()
                Spacer()
                if spec.id == CLIProviderSpec.antigravity.id {
                    button("Reset to preset") { store.providerSpecs[i] = .antigravity }
                } else {
                    button("Remove provider") {
                        store.accounts.removeAll { $0.cliID == spec.id }
                        store.providerSpecs.removeAll { $0.id == spec.id }
                    }
                }
            }
        }
    }

    private func permissionBinding(_ i: Int, _ permission: Permission) -> Binding<String> {
        Binding(get: { store.providerSpecs[i].permissionArgs[permission.rawValue] ?? "" },
                set: { store.providerSpecs[i].permissionArgs[permission.rawValue] = $0.isEmpty ? nil : $0 })
    }

    // MARK: Pieces

    private func field(_ title: String, _ text: Binding<String>, mono: Bool = false) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 90, alignment: .leading)
            TextField("", text: text).textFieldStyle(.plain).font(mono ? .system(size: 11, design: .monospaced) : .system(size: 11))
                .padding(.horizontal, 8).frame(height: 28).background(fieldBackground)
        }
    }
    private func label(_ text: String) -> some View {
        Text(text).font(.system(size: 9, weight: .semibold)).tracking(0.7).foregroundStyle(T.faint)
    }
    private var rowBackground: some View { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)) }
    private var fieldBackground: some View { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)) }
    private var buttonBackground: some View { Capsule().fill(Color.white.opacity(0.10)) }
    private func chip(_ title: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10))
            Text(title).font(.system(size: 11, weight: .medium))
        }.foregroundStyle(T.text).padding(.horizontal, 10).frame(height: 30).background(buttonBackground)
    }
    private func button(_ title: String, icon: String? = nil, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 10)) }
                Text(title).font(.system(size: 11, weight: .medium))
            }.foregroundStyle(T.text).padding(.horizontal, 10).frame(height: 28).background(buttonBackground)
        }.buttonStyle(.plain)
    }
}
