import SwiftUI
import AppKit

extension Notification.Name { static let newProjectSheet = Notification.Name("MonoClone.newProjectSheet") }

/// Sidebar: New and the session list. Drag its right edge to resize or hide it.
/// Each project is one lead chat that hands work to workers (see Orchestrator.swift). Other new
/// sessions run in the chosen working folder, and each session remembers its own folder.
struct Sidebar: View {
    @EnvironmentObject var store: Store
    @AppStorage(Pref.notes) private var notesEnabled = true
    @State private var filter = "All sessions"
    @State private var renameID: UUID?
    @State private var renameTitle = ""
    @State private var showFilter = false
    @State private var menuSession: UUID?
    @State private var memo = SidebarMemo()
    enum ProjectEdit: Identifiable { case new, edit(String); var id: String { switch self { case .new: "new"; case .edit(let id): id } } }
    @Binding var editing: ProjectEdit?

    static let filters: [(name: String, icon: String)] = [
        ("All sessions", "tray.full"), ("This folder", "folder"), ("Working", "bolt.horizontal"), ("Archived", "archivebox")
    ]
    static func include(_ session: Session, _ filter: String, folder: String, leadIDs: Set<UUID> = []) -> Bool {
        guard !session.messages.isEmpty, session.side != true else { return false }
        // A project's lead chat is opened from the Projects list, not the main list.
        if leadIDs.contains(session.id) { return false }
        if session.projectID != nil && session.incognito != true && filter != "Archived" { return false }
        switch filter {
        case "Working": return session.working
        case "Archived": return session.archived == true
        case "This folder": return session.folder == folder && session.archived != true
        default: return session.archived != true
        }
    }
    /// Filtered and newest first; recomputed only when something the list shows changes.
    private var visible: [Session] { memo.list(store.sessions, filter: filter, folder: store.folder, leadIDs: store.projectLeadIDs) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Room for the window's close, minimize and zoom buttons.
            Color.clear.frame(height: 40)
            VStack(spacing: 0) {
                ConfiguredMenuItems(menu: MenuRegistry.sidebarHeader, customRow: { item, run in AnyView(headerRow(icon: item.icon, title: item.title, key: nil, action: run).padding(.horizontal, 8).padding(.top, 2)) }) { item in
                    switch item.id {
                    case "duet": DuetLinkRows().padding(.horizontal, 8).padding(.top, 10)
                    case "new":
                        headerRow(icon: item.icon, title: item.title, key: "⌘T") { store.newSession() }
                            .contextMenu {
                                if store.syncConfigured {
                                    Button("New Server Chat") { store.newSession(serverHosted: true) }
                                }
                            }
                            .padding(.horizontal, 8).padding(.top, 8)
                    case "newProject": headerRow(icon: item.icon, title: item.title, key: "⌘N") { editing = .new }.padding(.horizontal, 8).padding(.top, 2)
                    default: EmptyView()
                    }
                }
            }.padding(.bottom, 18)
            ConfiguredMenuItems(menu: MenuRegistry.sidebarSections, customRow: { item, run in AnyView(headerRow(icon: item.icon, title: item.title, key: nil, action: run).padding(.horizontal, 8).padding(.bottom, 6)) }) { item in
                switch item.id {
                case "projects": projectsBlock
                case "chats": recents
                default: EmptyView()
                }
            }
            Spacer(minLength: 0)
        }
        .background(T.sidebar.opacity(Glass.tint))
        .overlay(alignment: .trailing) { Rectangle().fill(T.line.opacity(0.4)).frame(width: 1) }
        .alert("Rename session", isPresented: Binding(get: { renameID != nil }, set: { if !$0 { renameID = nil } })) {
            TextField("Session name", text: $renameTitle)
            Button("Cancel", role: .cancel) { renameID = nil }
            Button("Save") { if let id = renameID { store.rename(id, title: renameTitle) }; renameID = nil }
        }
    }
    private func headerRow(icon: String, title: String, key: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15)).frame(width: 18)
                Text(title).font(.system(size: 14, weight: .medium))
                Spacer(); if let key { Text(key).font(.system(size: 11)).foregroundStyle(T.faint) }
            }.foregroundStyle(T.dim).padding(.horizontal, 12).frame(height: 36).sideRow()
        }.buttonStyle(.plain)
    }

    /// Menu item ids for the filter names, so the filter menu can be reordered and renamed.
    static let filterIDs = ["filter.all": "All sessions", "filter.folder": "This folder", "filter.working": "Working", "filter.archived": "Archived"]

    /// The filter row and the list of chats.
    @ViewBuilder private var recents: some View {
            let leads = store.projectLeadIDs
            HStack {
                Text(filter == "All sessions" ? MenuStore.shared.title(MenuRegistry.sidebarSections, "chats") : filter).font(.system(size: 11.5, weight: .medium)).foregroundStyle(T.faint)
                Spacer()
                Button { showFilter.toggle() } label: {
                    Image(systemName: "line.3.horizontal.decrease").font(.system(size: 12))
                        .foregroundStyle(filter == "All sessions" ? T.dim : T.text)
                        .frame(width: 28, height: 28).background(Circle().fill(showFilter || filter != "All sessions" ? Color.white.opacity(0.12) : .clear))
                }
                .buttonStyle(.plain).help("Filter sessions")
                .dropdown(isPresented: $showFilter, edge: .below) {
                    MenuPanel(width: 236) {
                        MenuSection(title: "Show")
                        ConfiguredMenuItems(menu: MenuRegistry.sidebarFilter) { item in
                            if let name = Self.filterIDs[item.id] {
                                MenuItem(icon: item.icon, title: item.title, shortcut: String(store.sessions.filter { Self.include($0, name, folder: store.folder, leadIDs: leads) }.count),
                                         checked: filter == name) {
                                    filter = name; showFilter = false
                                }
                            }
                        }
                    }
                }
            }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 8)
            ScrollView {
                LazyVStack(spacing: 2) {
                    // One flat list, newest first. A repo name shows as a small tag on each row.
                    ForEach(visible) { session in
                        EquatableRow(key: RowKey(item: SidebarMemo.Item(session), age: ageString(session.touched),
                                                 selected: store.selected == session.id, menuOpen: menuSession == session.id)) { sessionRow(session) }.equatable()
                    }
                    if visible.isEmpty {
                        Text(["Archived": "No archived sessions", "Working": "No sessions running", "This folder": "No chats in this folder"][filter] ?? "Your sessions will appear here")
                            .font(.system(size: 11)).foregroundStyle(T.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 9).padding(.top, 12)
                        if filter != "All sessions" { Button("Show all") { filter = "All sessions" } }
                    }
                }.padding(.horizontal, 8).padding(.vertical, 6)
            }
            .edgeFade(top: 14, bottom: 22)
    }

    // MARK: Projects

    private var projectsBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(MenuStore.shared.title(MenuRegistry.sidebarSections, "projects")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(T.faint)
                Spacer()
                Button { editing = .new } label: {
                    Image(systemName: "plus").font(.system(size: 12)).foregroundStyle(T.dim).frame(width: 28, height: 28)
                }.buttonStyle(.plain).help("New project chat")
            }.padding(.leading, 20).padding(.trailing, 12).padding(.bottom, 4)
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(store.liveProjects) { p in
                        let lead = store.sessions.first { SyncCodec.id($0.id) == p.leadChat?.lowercased() }
                        Button { store.openProject(p.id) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 12)).foregroundStyle(T.dim).frame(width: 16)
                                Text(p.name).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).foregroundStyle(T.text)
                                Spacer(minLength: 4)
                                if lead?.working == true || !(store.workerRuns[lead?.id ?? UUID()] ?? []).filter({ $0.state == .running }).isEmpty { ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 9, height: 9) }
                            }.padding(.horizontal, 12).padding(.vertical, 7).frame(minHeight: 32).sideRow(selected: lead != nil && store.selected == lead?.id)
                        }.buttonStyle(.plain)
                        .contextMenu { Button("Rename or edit notes…") { editing = .edit(p.id) } }
                    }
                }.padding(.horizontal, 8)
            }.frame(maxHeight: 190).fixedSize(horizontal: false, vertical: true)
            Color.clear.frame(height: 10)
        }
    }

    /// Repo folder name for chats inside ~/GitHub; nothing for scratch chats.
    static func folderTag(_ folder: String) -> String? {
        let name = HomeRepos.group(for: folder)
        return name == "Scratch" ? nil : name
    }

    struct RowKey: Equatable { let item: SidebarMemo.Item, age: String, selected: Bool, menuOpen: Bool }

    func sessionRow(_ session: Session) -> some View {
        Button { store.select(session.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    if session.incognito == true { Image(systemName: "eye.slash").font(.system(size: 10)).foregroundStyle(T.dim) }
                    Text(session.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 2)
                    let waiting = session.working && session.messages.last?.answeredWithCommandsRunning == true
                    if session.working && !waiting { ProgressView().controlSize(.mini).scaleEffect(0.6).frame(width: 9, height: 9) }
                    Text(waiting ? "Done · \(session.messages.last?.background ?? 0) running" : session.working ? "Working…" : ageString(session.touched)).font(.system(size: 10.5)).foregroundStyle(T.dim).lineLimit(1)
                }.foregroundStyle(T.text)
                HStack(spacing: 4) {
                    if let tag = Self.folderTag(session.folder) { Text(tag).lineLimit(1).foregroundStyle(T.faint) }
                    Spacer(minLength: 4)
                    if RunTarget.of(session) == .server { Image(systemName: "server.rack").font(.system(size: 9)).foregroundStyle(T.faint).help("Runs on your server") }
                    Text(session.model.name.replacingOccurrences(of: "Claude ", with: "")).lineLimit(1)
                    ProviderIcon(provider: session.model.provider, size: 10)
                }.font(.system(size: 11)).foregroundStyle(T.dim)
            }.padding(.horizontal, 12).frame(height: 52).sideRow(selected: store.selected == session.id)
        }
        .buttonStyle(.plain)
        // Drag a chat into the main area to open it side by side with the others (see ChatDrag).
        .simultaneousGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("workspace"))
                .onChanged { store.chatDrag = (session.id, session.title, $0.location) }
                .onEnded { value in
                    store.chatDrag = nil
                    if ChatDrag.overChat(x: value.location.x, sidebarWidth: store.sidebarShownWidth, sidebarShown: store.showSidebar) { store.openInSplit(session.id) }
                })
        .overlay(RightClickCatcher { menuSession = session.id })
        .dropdown(isPresented: Binding(get: { menuSession == session.id }, set: { if !$0, menuSession == session.id { menuSession = nil } }), edge: .below) {
            sessionMenu(session)
        }
    }

    /// Right-click menu in the app's own style (the system context menu looked out of place).
    func sessionMenu(_ session: Session) -> some View {
        MenuPanel(width: 230) {
            ConfiguredMenuItems(menu: MenuRegistry.sidebarSession, available: { id in
                switch id {
                case "closeIncognito": return session.incognito == true && !session.working
                case "notes": return notesEnabled
                case "archive": return !session.working
                default: return true
                }
            }, done: { menuSession = nil }) { item in
                switch item.id {
                case "open": MenuItem(icon: item.icon, title: item.title) { menuSession = nil; store.select(session.id) }
                case "side": MenuItem(icon: item.icon, title: item.title) { menuSession = nil; store.openInSplit(session.id) }
                case "rename": MenuItem(icon: item.icon, title: item.title) { menuSession = nil; renameTitle = session.title; renameID = session.id }
                case "closeIncognito": MenuItem(icon: item.icon, title: item.title) { menuSession = nil; store.close(session.id) }
                case "notes":
                    MenuItem(icon: item.icon, title: item.title) {
                        menuSession = nil
                        store.openNotes(session.folder)
                    }
                case "reveal":
                    MenuItem(icon: item.icon, title: item.title) {
                        menuSession = nil; NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: session.folder)])
                    }
                case "archive":
                    let restoring = session.archived == true
                    MenuItem(icon: restoring && !item.reIconed ? "tray.and.arrow.up" : item.icon, title: restoring && !item.renamed ? "Restore session" : item.title) {
                        menuSession = nil; store.archive(session.id)
                    }
                default: EmptyView()
                }
            }
        }
    }
}

/// Catches right-clicks (and control-clicks) on the view it overlays. Ordinary clicks fall
/// through to the view underneath.
struct RightClickCatcher: NSViewRepresentable {
    var onRightClick: () -> Void
    func makeNSView(context: Context) -> CatcherView { let view = CatcherView(); view.onRightClick = onRightClick; return view }
    func updateNSView(_ view: CatcherView, context: Context) { view.onRightClick = onRightClick }

    final class CatcherView: NSView {
        var onRightClick: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let wanted = event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return wanted ? super.hitTest(point) : nil
        }
        override func rightMouseDown(with event: NSEvent) { onRightClick?() }
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { onRightClick?() } else { super.mouseDown(with: event) }
        }
    }
}

/// Calm sidebar row: a soft rounded pill when selected, a lighter one on hover, no outline.
struct SideRow: ViewModifier {
    var selected = false
    @State private var hovering = false
    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(selected ? 0.11 : hovering ? 0.05 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onHover { hovering = $0 }
    }
}
extension View { func sideRow(selected: Bool = false) -> some View { modifier(SideRow(selected: selected)) } }
