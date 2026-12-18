import SwiftUI
import UniformTypeIdentifiers

struct Composer: View {
    @ObservedObject var buffer: DraftBuffer
    @EnvironmentObject var store: Store
    /// Each chat keeps its own unsent text, so switching chats never loses it.
    private var text: String {
        get { buffer.values[store.selected ?? Store.homeDraftKey] ?? "" }
        nonmutating set { store.setDraft(newValue, for: store.draftKey) }
    }
    /// Bound to the chat that was open when the body was built, and the field is rebuilt per chat,
    /// so the old chat's text never carries into (or is cleared from) the next one.
    private var draftBinding: Binding<String> {
        let key = store.draftKey
        return Binding(get: { buffer.values[key] ?? "" }, set: { store.setDraft($0, for: key) })
    }
    private var files: [URL] {
        get { store.draftAttachments }
        nonmutating set { store.draftAttachments = newValue }
    }
    @State private var showThinking = false
    @State private var showPermissions = false
    @State private var plan = false
    @State private var finished = false
    @AppStorage(WebTools.key) private var webSearch = false
    @FocusState private var promptFocused: Bool
    @State private var slashIndex = 0
    private static let placeholders = ["Ask anything", "Ask me anything…", "Ask away", "What's on your mind?", "Ask anything, build anything", "Got a question?", "Ask, or tell me what to build"]
    @State private var placeholder = Composer.placeholders.randomElement() ?? "Ask anything"
    @State private var skills: [SlashCommand] = []
    @State private var skillsFolder = ""
    @State private var showAccounts = false
    @AppStorage(ChatAppearance.widthKey) private var widthChoice = "wide"
    @Environment(\.compact) private var compact
    @AppStorage(Pref.notes) private var notesEnabled = true
    @State private var contentHeight: CGFloat = 20
    @Environment(\.chatHeight) private var chatHeight
    @State private var extrasHeight: CGFloat = 72
    @State private var fieldFrame = CGRect.zero

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }
    private var working: Bool { store.current?.working == true }
    private var routing: Bool { store.routing.contains(store.draftKey) }
    /// With an empty box the button stops the reply; with text it sends (or queues).
    private var stopping: Bool { routing || Self.sendMode(working: working, canSend: canSend, waitingOnCommands: waitingOnCommands) == .stop }
    /// The reply is finished and only commands it started (such as a monitor) are still running.
    private var waitingOnCommands: Bool { store.current?.messages.last?.answeredWithCommandsRunning == true }
    private var commandCount: Int { store.current?.messages.last?.background ?? 0 }

    enum SendMode { case send, stop }
    static func sendMode(working: Bool, canSend: Bool, waitingOnCommands: Bool) -> SendMode {
        working && !canSend && !waitingOnCommands ? .stop : .send
    }

    private let corner: CGFloat = 23
    private let sendBlue = Color(red: 0.04, green: 0.52, blue: 1.0)

    var body: some View {
        VStack(spacing: 12) {
            if let id = store.selected, store.routing.contains(id) { RoutingStatus() }
            if hasExtras {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let id = store.selected { WorkerStrip(lead: id) }
                        extras
                    }
                    .padding(4)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { extrasHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(extrasHeight, max(32, chatHeight * 0.28)))
            }
            VStack(alignment: .leading, spacing: 12) {
                if !files.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { ForEach(files, id: \.self) { thumb($0) } }.padding(.top, 6).padding(.horizontal, 6)
                    }
                }
                ComposerLayout(text: text) {
                    HStack(spacing: 6) {
                        ConfiguredMenuItems(menu: MenuRegistry.composerControls, available: { $0 != "send" && ($0 != "incognito" || store.current?.messages.isEmpty != false) }) { item in
                            if item.id == "more" { optionsMenu } else { incognitoToggle(icon: item.icon) }
                        }
                    }
                    promptField
                    HStack(spacing: 4) {
                        if plan {
                            Button { plan = false } label: {
                                Image(systemName: "list.bullet.clipboard").frame(width: 28, height: 28)
                            }.buttonStyle(.plain).foregroundStyle(T.accent)
                                .help("Plan prompt on. Permissions are unchanged. Click to turn off.")
                                .accessibilityLabel("Turn off plan prompt")
                        }
                        if store.persistentOn {
                            Button { store.finishPersistent(); finished = true } label: {
                                Text("Finish").font(.caption.weight(.medium)).padding(.horizontal, 10).frame(minHeight: 28)
                            }.buttonStyle(.plain).glassEffect(.regular.tint(T.accent).interactive(), in: Capsule())
                                .help("Persistent mode is on. Click to finish.")
                                .accessibilityLabel("Finish persistent mode").accessibilityIdentifier("composer.finish")
                        }
                        if compact == 2 && waitingOnCommands {
                            Button { if let id = store.selected { store.stop(id) } } label: {
                                Label("\(commandCount)", systemImage: "stop.fill").font(.caption).frame(minWidth: 28, minHeight: 28)
                            }.buttonStyle(.plain).accessibilityLabel("Stop \(commandCount) running commands")
                        }
                        sendButton
                    }
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 5)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            // A click anywhere in the box that no button handles puts the cursor in the prompt.
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .onTapGesture { promptFocused = true }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chatArea")) } action: { fieldFrame = $0 }
            .overlay(alignment: .topLeading) {
                if !slashMatches.isEmpty {
                    if roomBelow > roomAbove {
                        slashMenu.offset(y: fieldFrame.height + 4)
                    } else {
                        slashMenu.alignmentGuide(.top) { $0[.bottom] + 4 }
                    }
                }
            }
            if compact < 2 { checkoutBar }
        }
        .frame(maxWidth: ChatAppearance.maxWidth(widthChoice))
        .overlay(alignment: .top) {
            if finished {
                Text("Persistent mode off").font(.caption).padding(6).background(T.menu, in: Capsule())
                    .offset(y: -30).task {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { finished = false }
                    }
            }
        }
        .onChange(of: store.selected) { finished = false }
    }

    private var hasExtras: Bool {
        guard let id = store.selected else { return false }
        return store.workerRuns[id]?.isEmpty == false || store.queued[id]?.isEmpty == false ||
            store.askFor(id) != nil || store.btw?.from == id
    }

    @ViewBuilder private var extras: some View {
        if let id = store.selected, let waiting = store.queued[id], !waiting.isEmpty {
            VStack(spacing: 6) {
                ForEach(waiting) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.handed == nil ? "clock" : "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(T.faint)
                            .help(item.handed == nil ? "Sends when this reply ends" : "Goes in after the current tool call")
                        Text(item.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).foregroundStyle(T.dim)
                        Spacer(minLength: 0)
                        // Once handed to the reply it cannot be taken back.
                        if item.handed == nil {
                            Button { store.queued[id]?.removeAll { $0.id == item.id && $0.handed == nil } } label: { Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(T.faint).frame(width: 28, height: 28) }
                                .buttonStyle(.plain).help("Remove from queue").accessibilityLabel("Remove queued message: " + item.text)
                        }
                    }.padding(.leading, 14).padding(.trailing, 6).frame(minHeight: 30)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
            }
        }
        if let ask = store.askFor(store.selected) { AskDock(request: ask) }
        if let btw = store.btw, btw.from == store.selected { BtwCard(question: btw.question, side: btw.side) }
    }

    private var maxFieldHeight: CGFloat { max(20, chatHeight * (hasExtras ? 0.2 : 0.4)) }

    private var promptField: some View {
        ScrollView(.vertical) {
            TextField("", text: draftBinding, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(T.text)
                .lineLimit(1...)
                .id(store.draftKey)
                .frame(minHeight: 20, alignment: .leading)
                .padding(.horizontal, 6)
                .overlay(alignment: .leading) {
                    // One-line placeholder drawn here: the field's own would wrap in the narrow row and make the box two lines tall.
                    if draftBinding.wrappedValue.isEmpty {
                        Text(store.current?.incognito == true ? "Incognito: nothing is saved" : placeholder).font(.system(size: 14)).foregroundStyle(T.faint)
                            .lineLimit(1).padding(.horizontal, 6).allowsHitTesting(false)
                    }
                }
                .focused($promptFocused)
                .onSubmit(send)
                .onPasteCommand(of: [.image, .fileURL]) { providers in
                    receive(providers)
                }
                // Shift+Return adds a line at the cursor; plain Return still sends.
                .onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in
                    guard press.modifiers.contains(.shift),
                          let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return .ignored }
                    editor.insertNewlineIgnoringFieldEditor(nil)
                    return .handled
                }
                .onChange(of: text) { old, new in
                    // A picture dropped into the box arrives as its path; show the picture instead.
                    if let found = Attachments.dropped(old: old, new: new) {
                        text = found.rest
                        for url in found.files { attach(url) }
                        return
                    }
                    slashIndex = 0
                    if new.hasPrefix("/"), skillsFolder != folderPath + store.model.provider.rawValue {
                        skills = store.model.provider == .claude ? SlashCommands.claudeSkills(folder: folderPath) : store.model.provider == .codex ? SlashCommands.codexSkills(folder: folderPath) : []; skillsFolder = folderPath + store.model.provider.rawValue
                    }
                }
                .onKeyPress(.downArrow) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    slashIndex = min(slashIndex + 1, slashMatches.count - 1); return .handled
                }
                .onKeyPress(.upArrow) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    slashIndex = max(slashIndex - 1, 0); return .handled
                }
                .onKeyPress(.tab) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    chooseSlash(slashMatches[min(slashIndex, slashMatches.count - 1)]); return .handled
                }
                .onKeyPress(.escape) {
                    guard !slashMatches.isEmpty else { return .ignored }
                    text = ""; return .handled
                }
                .accessibilityIdentifier("composer.prompt")
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    contentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(contentHeight, 20), maxFieldHeight))
        .animation(nil, value: contentHeight)
    }

    @AppStorage(LocalThinking.key) private var localThinking = false

    @State private var showOptions = false

    private var optionsMenu: some View {
        Button { showOptions.toggle() } label: {
            Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(T.text).frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Circle())
        .help("More options").accessibilityLabel("More options").accessibilityIdentifier("composer.more")
        .dropdown(isPresented: $showOptions, edge: .above) { optionsPanel }
        .dropdown(isPresented: $showPermissions, edge: .above) { permissionPopover }
        .dropdown(isPresented: $showThinking, edge: .above) { EffortPanel() }
    }

    /// Only before the first message: a session is either incognito from the start or it is not.
    private func incognitoToggle(icon: String) -> some View {
        let on = store.current?.incognito == true
        return Button { store.toggleIncognito() } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .medium))
                .foregroundStyle(on ? Color(white: 0.9) : T.text).frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(on ? T.accent : nil).interactive(), in: Circle())
        .help(on ? "Incognito is on: nothing is saved. Click to leave it." : "Start this session incognito: never saved")
        .accessibilityLabel(on ? "Turn incognito off" : "Make this session incognito")
        .accessibilityIdentifier("composer.incognito")
        .transition(.scale(scale: 0.5).combined(with: .opacity))
    }

    private var optionsPanel: some View {
        let fixedThinking = store.model.provider == .ollama && store.effortChoices.isEmpty && LocalThinking.style(store.model.id) == .fixed
        return MenuPanel(width: 236) {
            ConfiguredMenuItems(menu: MenuRegistry.composerOptions, available: { id in
                switch id {
                case "effort": return (store.model.provider == .ollama && store.effortChoices.isEmpty) || !store.effortChoices.isEmpty
                case "localSettings": return store.model.provider == .ollama
                default: return true
                }
            }, done: { showOptions = false }) { item in
                switch item.id {
                case "attach":
                    MenuItem(icon: item.icon, title: item.title) {
                        showOptions = false
                        let panel = NSOpenPanel()
                        panel.allowsMultipleSelection = true
                        if panel.runModal() == .OK { panel.urls.forEach(attach) }
                    }
                case "permissions":
                    MenuItem(icon: item.icon, title: item.title) {
                        showOptions = false
                        showPermissions = true
                    }
                case "effort":
                    if store.model.provider == .ollama && store.effortChoices.isEmpty {
                        MenuItem(icon: item.icon == "bolt" ? "brain" : item.icon, title: item.title, detail: fixedThinking ? "Thinking always on" : "Thinking",
                                 checked: fixedThinking || localThinking) {
                            localThinking.toggle()
                        }
                        .disabled(fixedThinking)
                    } else {
                        MenuItem(icon: item.icon, title: item.title) { showOptions = false; showThinking = true }
                    }
                case "plan":
                    MenuItem(icon: item.icon, title: item.title, checked: plan) { plan.toggle() }
                case "persistent":
                    MenuItem(icon: item.icon, title: item.title, checked: store.persistentOn) {
                        showOptions = false
                        if store.current == nil { store.newSession() }
                        store.togglePersistent()
                    }
                case "localSettings":
                    MenuItem(icon: item.icon, title: item.title) { showOptions = false; store.openSettings("Local models") }
                default: EmptyView()
                }
            }
        }
    }

    private var sendButton: some View {
        let active = canSend || stopping
        return Button {
            if stopping { if let id = store.selected { store.stop(id) } }
            else { send() }
        } label: {
            Image(systemName: stopping ? "stop.fill" : "arrow.up")
                .font(.system(size: stopping ? 11 : 13, weight: .semibold))
                .foregroundStyle(active ? Color.white : T.faint)
                .shadow(color: .black.opacity(active ? 0.35 : 0), radius: 1)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(active ? .regular.tint(sendBlue).interactive() : .regular, in: Circle())
        .opacity(active ? 1 : 0.45)
        .animation(.easeInOut(duration: 0.2), value: active)
        .disabled(!canSend && !stopping)
        .help(stopping ? "Stop agent" : working ? "Queue message" : "Send message")
        .accessibilityLabel(stopping ? "Stop agent" : working ? "Queue message" : "Send message")
        .accessibilityIdentifier("composer.send")
    }

    private var checkoutBar: some View {
        HStack(spacing: 5) {
            if store.current?.incognito == true {
                Image(systemName: "eye.slash").font(.system(size: 11)).foregroundStyle(T.accent)
                Text("Incognito · not saved").font(.system(size: 11)).foregroundStyle(T.accent)
                    .help("Never written to disk. Claude and Codex are run without saving their own session files; cloud requests ask OpenRouter for providers that do not store prompts.")
            }
            Spacer()
            let chosenAccount = store.account(for: store.model, preferred: store.accountID)
            let kindAccounts = store.accounts(of: store.model.provider)
            if store.model.provider.isCLI, let key = chosenAccount?.loginKey, store.signIn[key]?.signedIn == false {
                Button("Sign in") { store.openSettings("Accounts") }.frame(minHeight: 28)
            }
            if store.model.provider.isCLI, store.model.provider == .claude || kindAccounts.count > 1 {
                Button { showAccounts.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle").font(.system(size: 10))
                        if let state = chosenAccount.flatMap({ store.signIn[$0.loginKey] }) {
                            Circle().fill(state.signedIn ? T.add : T.del).frame(width: 5, height: 5)
                                .help(state.signedIn ? "Signed in" : "Signed out. Use Settings > Accounts.")
                        }
                        Text(chosenAccount?.shortName ?? "Account")
                            .font(.system(size: 11))
                        Image(systemName: "chevron.down").font(.system(size: 7))
                    }.foregroundStyle(showAccounts ? T.text : T.faint).padding(.horizontal, 5).frame(height: 28).hoverRow(selected: showAccounts)
                }
                .buttonStyle(.plain).lineLimit(1)
                .help(chosenAccount?.name ?? "Choose account")
                .accessibilityIdentifier("composer.account")
                .dropdown(isPresented: $showAccounts, edge: .above) {
                    MenuPanel(width: 250) {
                        MenuSection(title: "\(store.model.provider == .custom ? "Account" : store.model.provider.rawValue) account")
                        ForEach(kindAccounts) { account in
                            MenuItem(icon: "person.crop.circle", title: account.name,
                                     detail: account.configDirectory == nil ? "Normal sign-in" : "Separate sign-in",
                                     checked: chosenAccount?.id == account.id) {
                                store.chooseAccount(account.id); showAccounts = false
                            }
                        }
                        MenuDivider()
                        MenuItem(icon: "gearshape", title: "Manage accounts…") { showAccounts = false; store.openSettings("Accounts") }
                    }
                }
            }
            if waitingOnCommands {
                Button { if let id = store.selected { store.stop(id) } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "eye").font(.system(size: 10))
                        Text("\(commandCount) running").font(.system(size: 11))
                        Image(systemName: "xmark.circle.fill").font(.system(size: 10))
                    }.foregroundStyle(T.accent).padding(.horizontal, 6).frame(height: 28).hoverRow(selected: false)
                }
                .buttonStyle(.plain)
                .help("The reply is done, but \(commandCount) command\(commandCount == 1 ? "" : "s") (such as a monitor) \(commandCount == 1 ? "is" : "are") still running. Click to stop \(commandCount == 1 ? "it" : "them").")
                .accessibilityLabel("Stop \(commandCount) running command\(commandCount == 1 ? "" : "s")")
            } else if working { ProgressView().controlSize(.mini).scaleEffect(0.8).frame(width: 13, height: 13) }
        }.foregroundStyle(T.faint).padding(.horizontal, 14)
    }

    private var isLead: Bool { store.isLeadChat(store.current) }
    private var folderPath: String { store.current?.folder ?? store.folder }
    private var allSlash: [SlashCommand] {
        let commands = skillsFolder == folderPath + store.model.provider.rawValue ? skills : store.model.provider == .claude ? SlashCommands.claudeSkills(folder: folderPath) : store.model.provider == .codex ? SlashCommands.codexSkills(folder: folderPath) : []
        return SlashCommands.compose(resolved: MenuStore.shared.items(MenuRegistry.composerSlash), skills: commands, notesEnabled: notesEnabled)
    }
    private var slashMatches: [SlashCommand] { text.hasPrefix("/") ? SlashCommands.matches(text, all: allSlash) : [] }

    private var roomAbove: CGFloat { max(0, fieldFrame.minY - 46) }
    private var roomBelow: CGFloat { max(0, chatHeight + 46 - fieldFrame.maxY) }

    private var slashMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(slashMatches.enumerated()), id: \.element.id) { index, command in
                            Button { chooseSlash(command) } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: command.icon ?? (command.kind == .skill ? "sparkles" : "slash.circle")).font(.system(size: 11))
                                        .foregroundStyle(command.kind == .skill ? T.accent : T.dim).frame(width: 14)
                                    Text("/" + command.name).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text)
                                    Text(command.detail).font(.system(size: 11.5)).foregroundStyle(T.dim).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if command.kind == .skill { Text(store.model.provider.rawValue).font(.system(size: 10)).foregroundStyle(T.faint) }
                                }
                                .padding(.horizontal, 9).frame(height: 30).hoverRow(selected: index == slashIndex)
                            }.buttonStyle(.plain).id(index)
                        }
                    }.padding(5)
                }
                .frame(height: min(CGFloat(slashMatches.count) * 31 + 10, 340, max(30, max(roomAbove, roomBelow) - 26)))
                .onChange(of: slashIndex) { _, new in proxy.scrollTo(new) }
            }
            Text("\(slashMatches.count) commands · ↑↓ choose · Return or Tab to use · Esc to close").lineLimit(1).font(.system(size: 10)).foregroundStyle(T.faint)
                .padding(.horizontal, 12).padding(.bottom, 6)
        }
        .frame(width: min(480, fieldFrame.width)).glassCard(GlassKit.innerRadius)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .accessibilityIdentifier("composer.slash")
    }

    /// App commands run here; skills are filled in for the active provider.
    private func chooseSlash(_ command: SlashCommand) {
        if command.kind == .skill || command.name == "btw" { text = "/" + command.name + " "; return }
        text = ""
        if command.kind == .custom, let action = command.action {
            MenuActions.run(action, store: store)
            return
        }
        runApp(command.name)
    }

    static func handleFinish(_ name: String, store: Store) -> Bool {
        guard name == "finish" else { return false }
        store.finishPersistent()
        return true
    }

    private func runApp(_ name: String) {
        if Self.handleFinish(name, store: store) { finished = true; return }
        switch name {
        case "new": store.newSession()
        case "incognito": store.newSession(incognito: true)
        case "model": store.showModelPicker = true
        case "thinking":
            if !store.effortChoices.isEmpty { showThinking = true }
            else if store.model.provider == .ollama, LocalThinking.style(store.model.id) != .fixed { localThinking.toggle() }
        case "permissions": showPermissions = true
        case "plan": plan.toggle()
        case "stop": if let id = store.selected { store.stop(id) }
        case "settings": store.openSettings("General")
        case "accounts": store.openSettings("Accounts")
        case "models": store.openSettings("Models")
        case "terminal": store.showTerminal.toggle()
        case "notes": if notesEnabled { store.openNotes() }
        default: break
        }
    }

    func send() {
        if !notesEnabled && text.split(whereSeparator: { $0.isWhitespace }).first == "/notes" { return }
        if !slashMatches.isEmpty { chooseSlash(slashMatches[min(slashIndex, slashMatches.count - 1)]); return }
        // "/plan some words" still runs the app command; anything else goes to the model.
        if text.hasPrefix("/btw ") || text == "/btw" {
            let question = String(text.dropFirst(4)); text = ""; store.startBtw(question); return
        }
        if text.hasPrefix("/"), let word = text.dropFirst().split(separator: " ").first,
           allSlash.contains(where: { $0.kind == .app && $0.name == String(word) }) {
            text = word == "plan" ? String(text.dropFirst(5).drop(while: { $0.isWhitespace })) : ""
            runApp(String(word)); return
        }
        guard canSend else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Look at the attached file." : text
        let t = plan ? RemoteRun.planPrefix + words : words
        store.submitDraft(t, for: store.draftKey, includeFiles: true)
    }

    private func receive(_ providers: [NSItemProvider]) {
        store.receiveAttachments(providers)
    }

    /// Adds a file to the message, keeping a copy of pictures: a screenshot's temporary file is soon deleted.
    private func attach(_ url: URL) {
        store.attachToDraft(url)
    }

    func thumb(_ file: URL) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                FileThumb(file: file, maxPixel: 200) { loading in
                    VStack(spacing: 3) {
                        if !loading {
                            Image(systemName: "doc.text").font(.system(size: 17))
                            Text(file.pathExtension.uppercased()).font(.system(size: 7, weight: .medium)).lineLimit(1)
                        }
                    }.foregroundStyle(T.dim)
                }
            }
            .frame(width: 72, height: 72).background(T.raised).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
            .contentShape(RoundedRectangle(cornerRadius: 14))
            .onTapGesture { if Attachments.pictureTypes.contains(file.pathExtension.lowercased()) { store.preview = file } }
            Button { files.removeAll { $0 == file } } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .medium)).foregroundStyle(T.text)
                    .frame(width: 28, height: 28).background(Circle().fill(T.raised))
            }.buttonStyle(.plain).accessibilityLabel("Remove " + file.lastPathComponent)
        }.padding(.trailing, 4).help(file.lastPathComponent)
    }

    private var permissionPopover: some View {
        VStack(spacing: 2) {
            if let status = store.capabilityLabel(web: webSearch) {
                Text(status).font(.system(size: 11)).foregroundStyle(Color.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            if store.model.provider == .ollama || store.model.provider == .openrouter {
                WebToggle()
            }
            ForEach(Permission.allCases, id: \.self) { permission in
                Button { store.choosePermission(permission); showPermissions = false } label: {
                    HStack(alignment: .top, spacing: 9) {
                        Image(systemName: permission.icon).font(.system(size: 11))
                            .foregroundStyle(permission == .full ? Color.yellow : T.dim)
                            .frame(width: 14).padding(.top, 2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(permission.rawValue).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text)
                            Text(permission.detail).font(.system(size: 11.5)).foregroundStyle(T.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 8)
                    .hoverRow(selected: permission == store.shownPermission)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("permissions." + String(describing: permission))
            }
        }
        .padding(5).frame(width: 285).preferredColorScheme(.dark)
    }
}

struct RoutingStatus: View {
    var body: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text("Selecting model…").font(.caption)
            Spacer(minLength: 0)
        }
    }
}
