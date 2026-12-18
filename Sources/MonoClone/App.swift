import SwiftUI
import UniformTypeIdentifiers

struct MonoCloneApp: App {
    @StateObject private var store = Store()
    @AppStorage(Pref.notes) private var notesEnabled = true
    @ObservedObject private var menus = MenuStore.shared
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .monoCloneOnboarding(store)
                .frame(minWidth: 240, minHeight: 200)
                .frame(idealWidth: 1280, idealHeight: 800)
                .preferredColorScheme(AppearanceStore.shared.colorScheme)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            SwiftUI.CommandGroup(after: .newItem) {
                ForEach(menus.shown(MenuRegistry.appFile)) { item in menuBarButton(item, group: MenuRegistry.appFile) }
            }
            SwiftUI.CommandGroup(after: .sidebar) {
                ForEach(menus.shown(MenuRegistry.appView, available: { $0 != "notes" || notesEnabled })) { item in menuBarButton(item, group: MenuRegistry.appView) }
            }
        }
    }

    @ViewBuilder private func menuBarButton(_ item: ResolvedItem, group: String) -> some View {
        let spec = MenuRegistry.spec(group)?.items.first { $0.id == item.id }
        let run: () -> Void = {
            if let action = item.custom { MenuActions.run(action, store: store); return }
            switch (group, item.id) {
            case (MenuRegistry.appFile, "newProject"): NotificationCenter.default.post(name: .newProjectSheet, object: nil)
            case (MenuRegistry.appFile, "newSession"): store.newSession()
            case (MenuRegistry.appFile, "folder"): store.chooseFolder()
            case (MenuRegistry.appFile, "settings"): store.openSettings()
            case (MenuRegistry.appView, "sidebar"): NotificationCenter.default.post(name: .toggleChatSidebar, object: nil)
            case (MenuRegistry.appView, "back"): store.navigate(-1)
            case (MenuRegistry.appView, "forward"): store.navigate(1)
            case (MenuRegistry.appView, "search"): store.showSearch = true
            case (MenuRegistry.appView, "notes"): store.openNotes()
            case (MenuRegistry.appView, "terminal"): store.showTerminal.toggle()
            case (MenuRegistry.appView, "changes"): store.toggleRightPanel("changes")
            case (MenuRegistry.appView, "files"): store.toggleRightPanel("files")
            case (MenuRegistry.appView, "agents"): store.toggleRightPanel("agents")
            default: break
            }
        }
        if let key = spec?.key, let character = key.first { Button(item.title, action: run).keyboardShortcut(KeyEquivalent(character)) }
        else { Button(item.title, action: run) }
    }
}

/// Where a drag of the sidebar's edge leaves it, from the pointer's distance to the window's left side.
enum SidebarDrag: Equatable {
    case hidden, shown(CGFloat)
    static let narrowest: CGFloat = 220, widest: CGFloat = 560, hideBelow: CGFloat = 150
    /// The width used when none was ever dragged: a fifth of the window.
    static func width(saved: CGFloat?, window: CGFloat) -> CGFloat { min(widest, max(narrowest, saved ?? window * 0.22)) }
    static func result(at x: CGFloat) -> SidebarDrag { x < hideBelow ? .hidden : .shown(min(widest, max(narrowest, x))) }
}

extension Notification.Name {
    static let toggleChatSidebar = Notification.Name("MonoClone.toggleChatSidebar")
}

extension EnvironmentValues {
    @Entry var chatHeight: CGFloat = 800
}

struct ChatBudget {
    static let minimumWidth: CGFloat = 360
    let sidebar: CGFloat
    let dockRight, dockSideTerminal: Bool
    let bottomHeight, chatWidth, rightWidth: CGFloat

    init(size: CGSize, sidebar requested: CGFloat, right: Bool, terminal: Bool, side: Bool, rightRequested: CGFloat = 360) {
        sidebar = size.width < Compact.sidebarBelow ? 0 : min(requested, max(0, size.width - Self.minimumWidth))
        var available = size.width - sidebar
        dockRight = right && available >= Self.minimumWidth + SidebarDrag.narrowest
        rightWidth = right ? min(rightRequested, dockRight ? available - Self.minimumWidth : available) : 0
        if dockRight { available -= rightWidth }
        dockSideTerminal = terminal && side && available >= Self.minimumWidth + 380
        chatWidth = available - (dockSideTerminal ? 380 : 0)
        bottomHeight = terminal && !side && size.height >= 360 ? min(220, size.height - 240) : 0
    }
}

enum HomeGreeting {
    static func visible(messages: Int, incognito: Bool, draft: String) -> Bool {
        messages == 0 && !incognito && draft.isEmpty
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var searchText = ""
    @State private var searchIndex = 0
    @State private var editing: Sidebar.ProjectEdit?
    @State private var imageDropTargeted = false
    @State private var compact = 0
    @State private var narrow = false
    @State private var trafficInset: CGFloat = 80
    @State private var liveResizing = false
    @State private var narrowSidebarOpen = false
    @AppStorage(Pref.notes) private var notesEnabled = true
    @AppStorage(Pref.terminalPlacement) private var terminalPlacement = "Bottom"
    private var chatDragHot: Bool {
        guard let drag = store.chatDrag else { return false }
        return ChatDrag.overChat(x: drag.point.x, sidebarWidth: store.sidebarShownWidth, sidebarShown: store.showSidebar)
    }
    private var terminalInSide: Bool { terminalPlacement == "Side panel" }

    var body: some View {
        GeometryReader { geometry in
            let requested = SidebarDrag.width(saved: store.sidebarWidth, window: geometry.size.width)
            let budget = ChatBudget(size: geometry.size, sidebar: store.showSidebar ? requested : 0,
                                    right: store.showRight, terminal: store.showTerminal, side: terminalInSide,
                                    rightRequested: SidebarDrag.width(saved: store.rightWidth, window: geometry.size.width))
            let width = budget.sidebar
            let _ = { store.sidebarShownWidth = width }()
            HStack(spacing: 0) {
                if store.showSidebar && !narrow {
                    Sidebar(editing: $editing).frame(width: width, alignment: .leading).clipped()
                }
                Group {
                    ZStack(alignment: .top) {
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                main.coordinateSpace(name: "chatArea").environment(\.compact, Compact.level(width: budget.chatWidth, height: geometry.size.height - budget.bottomHeight))
                                    .environment(\.chatHeight, geometry.size.height - budget.bottomHeight - topBarHeight)
                                    .frame(width: budget.chatWidth).frame(maxHeight: .infinity)
                                    .contentShape(Rectangle())
                                    .onDrop(of: [.fileURL, .image, .plainText], isTargeted: $imageDropTargeted) { providers in
                                        store.receiveAttachments(providers)
                                        return !providers.isEmpty
                                    }
                                    .overlay {
                                        if imageDropTargeted { DropVeil(text: "Drop images to attach", icon: "photo.on.rectangle.angled") }
                                        else if chatDragHot { DropVeil(text: "Drop to open side by side", icon: "rectangle.split.2x1") }
                                    }
                                    .animation(.easeOut(duration: 0.18), value: imageDropTargeted || chatDragHot)
                                if budget.bottomHeight > 0 {
                                    terminal.frame(height: budget.bottomHeight)
                                        .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
                                }
                            }
                            // The right panel runs the full height, down to the window's bottom edge.
                            if budget.dockRight { rightPanel(width: budget.rightWidth) }
                            if budget.dockSideTerminal {
                                terminal.padding(.top, topBarHeight).frame(width: 380).frame(maxHeight: .infinity)
                                    .overlay(alignment: .leading) { Rectangle().fill(T.line).frame(width: 1) }
                            }
                        }
                        if store.showRight && !budget.dockRight {
                            rightPanel(width: budget.rightWidth).clipped()
                                .background(T.bg).frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        if store.showTerminal && !budget.dockSideTerminal && budget.bottomHeight == 0 {
                            terminal.frame(height: min(220, geometry.size.height - topBarHeight))
                                .background(T.bg).frame(maxHeight: .infinity, alignment: .bottom)
                        }
                        topBar
                    }
                }
            }
            .overlay(alignment: .leading) { if !narrow { sidebarEdge(width) } }
            .overlay(alignment: .leading) {
                if narrow && narrowSidebarOpen {
                    ZStack(alignment: .leading) {
                        Color.black.opacity(0.35).onTapGesture { narrowSidebarOpen = false }
                        Sidebar(editing: $editing).frame(width: min(geometry.size.width - 40, 300), alignment: .leading).clipped().shadow(color: .black.opacity(0.5), radius: 18)
                    }.transition(.opacity)
                }
            }
            .onChange(of: geometry.size.height - budget.bottomHeight >= 260, initial: true) { _, visible in
                showUsage = visible
            }
            .onChange(of: Compact.level(width: geometry.size.width - width, height: geometry.size.height), initial: true) { _, level in
                compact = level
            }
            .onChange(of: geometry.size.width < Compact.sidebarBelow, initial: true) { _, isNarrow in
                narrow = isNarrow
                if !isNarrow { narrowSidebarOpen = false }
            }
            .onChange(of: store.selected) { _, _ in narrowSidebarOpen = false }
            .environment(\.compact, compact)
            .background(EdgeRevealWatcher(sidebarHidden: !store.showSidebar) { store.showSidebar = true })
            .coordinateSpace(name: "workspace")
            .overlay(alignment: .topLeading) {
                if let drag = store.chatDrag {
                    ChatDragGhost(title: drag.title, hot: chatDragHot).position(x: drag.point.x + 24, y: drag.point.y + 20)
                }
            }
        }
        .environment(\.workspaceLiveResize, liveResizing)
        .background(WindowGlass(onResize: { liveResizing = $0 }).overlay(T.canvasShade))
        .ignoresSafeArea()
        .overlay { if store.showSearch { searchOverlay } }
        .overlay { if let url = store.preview { PictureViewer(url: url) { store.preview = nil } } }
        // Full-window settings over the workspace, so drafts and scroll positions survive.
        .overlay { if store.showConnections { ConnectionSettings().environmentObject(store).transition(.opacity) } }
        .animation(.easeOut(duration: 0.15), value: store.showConnections)
        // No scroll bars anywhere: with a mouse attached macOS keeps them on screen. ".hidden" would not do that.
        .scrollIndicators(.never)
        .onReceive(NotificationCenter.default.publisher(for: .toggleChatSidebar)) { _ in
            if narrow { narrowSidebarOpen.toggle() } else { store.showSidebar.toggle() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .newProjectSheet)) { _ in
            editing = .new
        }
        .sheet(item: $editing) { mode in
            switch mode {
            case .new: ProjectEditor().environmentObject(store)
            case .edit(let id): ProjectEditor(existing: store.project(id)).environmentObject(store)
            }
        }
        .sheet(isPresented: $store.showCloudChooser) { CloudChooserSheet().environmentObject(store) }
        .sheet(isPresented: $store.showNotes) {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Text("Workspace notes").font(.title2); Spacer(); Button("Done") { store.showNotes = false } }
                Text(store.notesFolder).font(.caption).textSelection(.enabled)
                TextEditor(text: $store.projectNotes).font(.system(size: 13)).scrollContentBackground(.hidden).padding(12).glassWell(GlassKit.innerRadius)
            }.padding(24).sheetSize(width: 650, height: 480).glassCard().preferredColorScheme(.dark)
        }
        .sheet(isPresented: Binding(get: { !store.pendingWrites.isEmpty }, set: { if !$0 { decideWrite(false) } })) { writeReview }
        .sheet(isPresented: Binding(get: { store.selected.flatMap { store.remoteApprovals[$0] } != nil }, set: { _ in })) {
            if let id = store.selected, let review = store.remoteApprovals[id] {
                VStack(alignment: .leading, spacing: 14) {
                    Text(review.title ?? "Review proposed file").font(.title2)
                    Text(review.path).foregroundStyle(T.accent).textSelection(.enabled)
                    ScrollView {
                        Text(review.content).font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(12).glassWell(GlassKit.innerRadius)
                    if review.failed { Text("Approval could not be sent. Try again.").foregroundStyle(T.dim) }
                    HStack {
                        Button("Decline") { Task { await store.answerRemoteApproval(id, approved: false) } }
                        Spacer()
                        Button("Approve") { Task { await store.answerRemoteApproval(id, approved: true) } }
                            .buttonStyle(.borderedProminent).tint(T.accent)
                    }.disabled(review.sending)
                }.padding(24).sheetSize(width: 760, height: 600).glassCard().preferredColorScheme(.dark)
                    .interactiveDismissDisabled()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in store.saveDrafts(); store.persist(); AppearanceStore.shared.save() }
    }

    /// The wall between the sidebar and the chat: drag to resize, drag to the left edge to hide,
    /// drag back out from the left edge (or bring the pointer to the screen's left edge) to show it again.
    /// Double-click does the same as Command-B. It is an AppKit view, see SidebarResizeHandle.
    private func sidebarEdge(_ width: CGFloat) -> some View {
        SidebarResizeHandle(
            edge: { store.showSidebar ? width : 0 },
            onDrag: { x in
                switch SidebarDrag.result(at: x) {
                case .hidden: store.showSidebar = false
                case .shown(let newWidth): store.showSidebar = true; store.sidebarWidth = newWidth
                }
            },
            onDoubleClick: { store.showSidebar.toggle() })
            .frame(width: 9)
            .padding(.leading, store.showSidebar ? width - 4 : 0)
            .help("Drag to resize or hide the sidebar")
    }

    // MARK: Top bar
    private let topBarHeight: CGFloat = 46
    private var modelButton: some View {
        Button { store.showModelPicker.toggle() } label: {
            HStack(spacing: 6) {
                ProviderIcon(provider: store.model.provider, size: 13)
                Text((store.isLeadChat(store.current) ? "Prefer " : "") + compactModelName(store.model)).font(.system(size: 12, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(T.text).padding(.horizontal, 12).frame(height: 34).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: Capsule())
        .help(store.isLeadChat(store.current) ? "Preferred model. Leads may switch subscriptions based on availability." : "Choose model")
        .accessibilityLabel((store.isLeadChat(store.current) ? "Preferred model, " : "Model, ") + compactModelName(store.model))
        .accessibilityIdentifier("toolbar.model")
        .dropdown(isPresented: $store.showModelPicker, edge: .trailingBelow) {
            ModelPicker(close: { store.showModelPicker = false })
        }
    }

    var topBar: some View {
        GeometryReader { geometry in
            let labels = geometry.size.width >= 940 && compact == 0
            HStack(spacing: 6) {
                if geometry.size.width < 440 {
                    if narrow || !store.showSidebar { Color.clear.frame(width: trafficInset) }
                    Spacer(minLength: 0)
                    modelButton
                    Spacer(minLength: 0)
                    Menu {
                        Button("Chats") { if narrow { narrowSidebarOpen.toggle() } else { store.showSidebar.toggle() } }
                        Button("New session") { store.newSession() }
                        Button("Search chats") { store.showSearch = true }
                        if notesEnabled { Button("Notes") { store.openNotes() } }
                        Button(store.showRight && store.rightTab == "agents" ? "Hide Agents" : "Show Agents") {
                            store.toggleRightPanel("agents")
                        }
                        Button(store.showTerminal ? "Hide terminal" : "Show terminal") { store.showTerminal.toggle() }
                        Button("Settings") { store.openSettings() }
                    } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28).accessibilityLabel("Workspace actions")
                } else {
                    // Chat name on the left; the model sits on the right next to the tools.
                    leadingTools.frame(maxWidth: .infinity, alignment: .leading)
                    modelButton.frame(maxWidth: min(210, geometry.size.width * 0.3)).fixedSize(horizontal: geometry.size.width >= 700, vertical: false)
                    trailingTools(labels: labels)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, 13).padding(.top, 6).frame(height: topBarHeight)
        .background(TrafficLightWatcher { trafficInset = $0 })
    }

    private var leadingTools: some View {
        HStack(spacing: 4) {
            if !store.showSidebar || narrow {
                Color.clear.frame(width: trafficInset, height: 1)
            }
            ConfiguredMenuItems(menu: MenuRegistry.topLeading, available: { id in
                switch id {
                case "sidebarToggle": return (!store.showSidebar || narrow) && narrow
                case "newSession": return !store.showSidebar || narrow
                default: return store.livePanes.count < 2 && store.current?.messages.isEmpty == false
                }
            }, customRow: { item, run in AnyView(IconButton(name: item.icon, actionName: item.title, size: 13, action: run).help(item.title)) }) { item in
                switch item.id {
                case "sidebarToggle": IconButton(name: item.icon, actionName: "Show chats", size: 13) { withAnimation(.easeOut(duration: 0.15)) { narrowSidebarOpen.toggle() } }.help("Chats").accessibilityLabel("Show chats")
                case "newSession": IconButton(name: item.icon, actionName: item.title, size: 14) { store.newSession() }.help("New session · ⌘T")
                default:
                    if let session = store.current {
                        Text(session.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(T.text)
                            .lineLimit(1).truncationMode(.tail).padding(.leading, 8)
                            .help(session.title).accessibilityIdentifier("toolbar.title")
                    }
                }
            }
        }
    }

    private func trailingTools(labels: Bool) -> some View {
        HStack(spacing: 4) {
            ConfiguredMenuItems(menu: MenuRegistry.topTrailing, available: { id in
                switch id {
                case "search": return compact < 2
                default: return true
                }
            }, customRow: { item, run in AnyView(IconButton(name: item.icon, actionName: item.title, size: 12, label: labels ? item.title : nil, action: run).help(item.title)) }) { item in
                switch item.id {
                case "search": IconButton(name: item.icon, actionName: "Search chats", size: 12, label: labels ? item.title : nil) { store.showSearch = true }.help("Search chats")
                case "sidePanel":
                    let showingAgents = store.showRight && store.rightTab == "agents"
                    IconButton(name: item.icon, actionName: item.title, size: 12, label: labels ? item.title : nil) {
                        store.toggleRightPanel("agents")
                    }
                    .help(showingAgents ? "Hide Agents" : "Show Agents")
                    .accessibilityLabel(showingAgents ? "Hide Agents" : "Show Agents")
                    .accessibilityIdentifier("toolbar.agents")
                default:
                    IconButton(name: item.icon, actionName: "Settings", size: 13, label: labels ? item.title : nil) { store.openSettings() }.help("Settings · ⌘,").accessibilityLabel("Settings")
                }
            }
        }
    }

    @State private var showUsage = true
    // MARK: Main
    @ViewBuilder var main: some View {
        if store.livePanes.count >= 2 {
            SplitWorkspace().padding(.top, topBarHeight)
        } else {
            VStack(spacing: 0) {
                if let session = store.current, !session.messages.isEmpty {
                    Transcript(session: session)
                } else {
                    Spacer()
                    Text("What should we work on today?")
                        .font(.system(size: 22, weight: .bold)).foregroundStyle(T.text)
                        .lineLimit(1).minimumScaleFactor(0.7).allowsHitTesting(false)
                        .padding(.leading, 8).frame(maxWidth: 812, alignment: .leading)
                        .padding(.horizontal, compact == 0 ? 24 : 8).padding(.bottom, compact == 2 ? 8 : 14)
                        .modifier(GreetingVisibility(buffer: store.draftBuffer, key: store.draftKey, incognito: store.current?.incognito == true))
                }
                VStack(spacing: 0) {
                    if showUsage { UsageRow(working: store.current.map { store.isLive($0) } == true).padding(.bottom, 6) }
                    Composer(buffer: store.draftBuffer)
                }.frame(maxWidth: 812).padding(.horizontal, compact == 0 ? 24 : 8)
                    .padding(.bottom, compact == 0 ? 12 : 6).frame(maxWidth: .infinity)
            }.padding(.top, topBarHeight)
        }
    }
    private func rightPanel(width: CGFloat) -> some View {
        SidePanel(topInset: topBarHeight).environmentObject(store)
            .frame(width: width)
            .overlay(alignment: .leading) {
                Rectangle().fill(T.line).frame(width: 1)
                SidebarResizeHandle(
                    edge: { width },
                    onDrag: { requested in
                        switch SidebarDrag.result(at: requested) {
                        case .hidden: store.showRight = false
                        case .shown(let width): store.rightWidth = width
                        }
                    },
                    onDoubleClick: { store.showRight = false },
                    fromRight: true
                )
                .frame(width: 9)
                .help("Drag to resize or hide the panel")
            }
    }

    var terminal: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Terminal · commands you run in the session's folder").font(.system(size: 11)).foregroundStyle(T.dim)
                Spacer()
                if store.terminalRunning { Button("Stop") { store.stopTerminal() } }
                Button { store.showTerminal = false } label: { Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(T.dim).frame(width: 28, height: 28) }.buttonStyle(.plain).help("Close").accessibilityLabel("Close terminal")
            }
            ScrollView { Text(store.terminalOutput).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
            HStack {
                Text("$").foregroundStyle(T.accent)
                TextField("Enter a command", text: $store.terminalCommand).textFieldStyle(.plain).onSubmit { store.runTerminal() }.disabled(store.terminalRunning)
                Button("Run") { store.runTerminal() }.disabled(store.terminalRunning)
            }.font(.system(size: 12, design: .monospaced))
        }.padding(12)
    }

    var bottomBar: some View {
        HStack(spacing: 7) {
            UsageCluster()
            Spacer(minLength: 8)
            ProviderIcon(provider: store.model.provider, size: 10)
            if compact == 0 { Text(store.current?.working == true ? "Working" : store.model.provider == .ollama ? "Local model" : "Ready").font(.system(size: 10.5)).foregroundStyle(T.dim) }
            if compact == 0 { Button { store.refreshChanges() } label: { Image(systemName: "arrow.clockwise").font(.system(size: 10)).foregroundStyle(T.faint) }.buttonStyle(.plain).help("Refresh changes") }
        }.padding(.leading, 10).padding(.trailing, 14).padding(.vertical, 6).frame(minHeight: 26)
            .overlay(alignment: .top) { Rectangle().fill(T.line.opacity(0.5)).frame(height: 1) }
    }

    private func openHit(_ hit: SessionSearch.Hit) {
        store.select(hit.id)
        store.searchTarget = hit.messageID
        store.showSearch = false
    }

    @FocusState private var searchFocused: Bool
    var searchOverlay: some View {
        GeometryReader { viewport in
            ZStack {
                Color.black.opacity(0.5).onTapGesture { store.showSearch = false }
                let matches = SessionSearch.hits(store.sessions, query: searchText, projectName: { store.project($0.projectID)?.name }, limit: .max)
                ScrollViewReader { proxy in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 9) {
                            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(T.dim)
                            TextField("Search titles and everything said in chats", text: $searchText).textFieldStyle(.plain).font(.system(size: 15))
                                .focused($searchFocused).onAppear { searchFocused = true }
                                .onSubmit { if matches.indices.contains(searchIndex) { openHit(matches[searchIndex]) } }
                                .onKeyPress(.downArrow) { searchIndex = min(searchIndex + 1, max(0, matches.count - 1)); return .handled }
                                .onKeyPress(.upArrow) { searchIndex = max(0, searchIndex - 1); return .handled }
                                .onChange(of: searchText, initial: true) { searchIndex = 0; proxy.scrollTo(0) }
                                .onChange(of: searchIndex) { _, index in proxy.scrollTo(index) }
                            Text("esc").font(.system(size: 10.5)).foregroundStyle(T.faint)
                        }.padding(.horizontal, 14).frame(height: 46)
                        Rectangle().fill(T.line).frame(height: 1)
                        ScrollView {
                            LazyVStack(spacing: 1) {
                                if matches.isEmpty {
                                    Text("No sessions match.").font(.system(size: 12)).foregroundStyle(T.faint)
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                                }
                                ForEach(Array(matches.enumerated()), id: \.element.id) { index, hit in
                                    let s = hit.session
                                    Button { openHit(hit) } label: {
                                        HStack(spacing: 10) {
                                            ProviderIcon(provider: s.model.provider, size: 11).frame(width: 16)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(s.title).font(.system(size: 13)).foregroundStyle(T.text).lineLimit(1)
                                                if let snippet = hit.snippet {
                                                    Text("\(hit.speaker ?? ""): \(snippet)").font(.system(size: 11)).foregroundStyle(T.dim).lineLimit(1)
                                                }
                                            }
                                            Spacer(minLength: 6)
                                            Text(store.project(s.projectID)?.name ?? URL(fileURLWithPath: s.folder).lastPathComponent).font(.system(size: 11)).foregroundStyle(T.faint).lineLimit(1)
                                        }.padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: 32).hoverRow(selected: index == searchIndex)
                                    }.buttonStyle(.plain).id(index)
                                }
                            }.padding(6)
                        }
                    }
                    .frame(width: min(520, max(0, viewport.size.width - 24)), height: min(viewport.size.height - 24, 59 + CGFloat(max(1, min(12, matches.count))) * 44))
                    .glassCard(GlassKit.innerRadius)
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
                }
                Button("") { store.showSearch = false }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0)
            }
        }
    }

    var writeReview: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let write = store.pendingWrites.first {
                Text("Review proposed file").font(.title2)
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(write.path).font(.system(size: 12, design: .monospaced)).foregroundStyle(T.accent).textSelection(.enabled)
                        Text("Approve to save the full file. Existing content is backed up beside the file.").font(.system(size: 12)).foregroundStyle(T.dim)
                        Text(write.content).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(12).glassWell(GlassKit.innerRadius)
                HStack { Button("Decline") { decideWrite(false) }; Spacer(); Button("Approve & save") { decideWrite(true) }.buttonStyle(.borderedProminent).tint(T.accent) }
            }
        }.padding(24).sheetSize(width: 760, height: 600).glassCard().preferredColorScheme(.dark)
    }
    func decideWrite(_ approved: Bool) {
        guard !store.pendingWrites.isEmpty else { return }
        let write = store.pendingWrites.removeFirst(); write.continuation.resume(returning: approved)
    }
}

struct UsageRow: View {
    let working: Bool
    var body: some View {
        HStack(alignment: .bottom, spacing: 7) {
            UsageCluster().layoutPriority(1)
            if working { RunningMascot() } else { Spacer(minLength: 0) }
        }.padding(.horizontal, 6)
    }
}

private struct GreetingVisibility: ViewModifier {
    @ObservedObject var buffer: DraftBuffer
    let key: UUID
    let incognito: Bool
    func body(content: Content) -> some View {
        content.opacity(HomeGreeting.visible(messages: 0, incognito: incognito, draft: buffer.values[key] ?? "") ? 1 : 0)
    }
}
