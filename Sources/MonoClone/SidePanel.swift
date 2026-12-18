import SwiftUI
import AppKit

/// The right side of the window: what changed, the folder's files, and the agent team.
struct SidePanel: View {
    let topInset: CGFloat
    @EnvironmentObject var store: Store
    private var tab: String { store.rightTab }
    @AppStorage("side.changes") private var source = "chat"

    var body: some View {
        VStack(spacing: 0) {
            if tab != "agents" {
            HStack(spacing: 6) {
                HStack(spacing: 2) {
                    ConfiguredMenuItems(menu: MenuRegistry.sideTabs, available: { $0 != "agents" }) { item in
                        tabButton(item.id, item.title, item.icon, badge: item.id == "agents" ? store.runningWorkerCount + store.runningSubagentCount : 0)
                    }
                }.padding(3).glassEffect(.regular, in: Capsule())
                Spacer(minLength: 0)
            }.padding(.horizontal, 12).padding(.top, topInset + 10).padding(.bottom, 8)
            }
            VStack(spacing: 0) {
            switch tab {
            case "files": FilesTab()
            case "agents": AgentTeamTab()
            default:
                HStack(spacing: 2) { sourceButton("chat", "This chat"); sourceButton("git", "Git") }
                    .padding(3).glassWell(14).padding(10)
                if source == "git" { ChangesPanel() } else { ChatChangesTab() }
            }
            }
            .clipShape(RoundedRectangle(cornerRadius: GlassKit.cardRadius, style: .continuous))
            .glassCard()
            .padding(.horizontal, 10).padding(.top, tab == "agents" ? topInset + 6 : 0).padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(T.sidebar.opacity(0.4))
    }
    private func sourceButton(_ id: String, _ title: String) -> some View {
        Button { source = id } label: {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(source == id ? T.text : T.dim)
                .frame(maxWidth: .infinity).frame(height: 28).background(Capsule().fill(source == id ? Color.white.opacity(0.14) : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func tabButton(_ id: String, _ title: String, _ icon: String, badge: Int = 0) -> some View {
        Button { store.rightTab = id; if id == "changes" { store.refreshChanges() } } label: {
            HStack(spacing: 5) {
                Label(title, systemImage: icon)
                if badge > 0 {
                    Text("\(badge)").font(.system(size: 9.5, weight: .semibold).monospacedDigit()).foregroundStyle(.black)
                        .padding(.horizontal, 5).frame(minWidth: 15, minHeight: 15).background(Capsule().fill(T.accent))
                        .accessibilityLabel("\(badge) workers running")
                }
            }.font(.system(size: 11.5, weight: .medium)).foregroundStyle(tab == id ? T.text : T.dim)
                .padding(.horizontal, 10).frame(height: 28).background(Capsule().fill(tab == id ? Color.white.opacity(0.14) : .clear)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

/// Coloured diff text, shared by both change views.
struct DiffText: View {
    let diff: String
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(diff.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line).font(.system(size: 10.5, design: .monospaced)).textSelection(.enabled).fixedSize()
                        .foregroundStyle(line.hasPrefix("+") ? T.add : line.hasPrefix("-") ? T.del : T.dim)
                        .padding(.horizontal, 10).padding(.vertical, 1)
                }
            }.padding(.vertical, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.black.opacity(0.18))
    }
}

struct ChatChangesTab: View {
    @EnvironmentObject var store: Store
    @State private var changes: [FolderSnapshot.Change] = []
    @State private var selected: String?
    @State private var diff = ""

    private var snapshot: FolderSnapshot? { store.current.flatMap { store.snapshots[$0.id] } }
    private var reported: [String] { FolderSnapshot.reported(store.current?.messages ?? []) }
    private var folder: String { store.current?.folder ?? store.folder }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(summary).font(.system(size: 11)).foregroundStyle(T.dim).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                IconButton(name: "arrow.clockwise", actionName: "Refresh", size: 11) { refresh() }.help("Refresh")
            }.padding(.horizontal, 14).padding(.vertical, 6)
            if snapshot != nil {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(changes) { change in
                            row(change.path, badge: change.kind.rawValue, tint: change.kind == .added ? T.add : change.kind == .deleted ? T.del : T.accent, on: selected == change.path) { show(change) }
                        }
                    }.padding(6)
                }.frame(maxHeight: diff.isEmpty ? .infinity : 190)
                if !diff.isEmpty { DiffText(diff: diff).clipShape(RoundedRectangle(cornerRadius: GlassKit.innerRadius, style: .continuous)).padding(8) }
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(reported, id: \.self) { path in
                            row(path, badge: "", tint: T.dim, on: false) {
                                let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(fileURLWithPath: folder).appendingPathComponent(path)
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }
                        }
                    }.padding(6)
                }
            }
        }
        .task(id: store.current?.id) { selected = nil; diff = ""; refresh() }
        .onChange(of: store.current?.working) { _, _ in refresh() }
    }

    private var summary: String {
        if store.current?.messages.isEmpty != false { return "Send a message and anything that changes in the folder shows here." }
        if snapshot != nil { return changes.isEmpty ? "Nothing in the folder has changed since this chat started here." : "\(changes.count) changed since this chat started here." }
        if !reported.isEmpty { return "Files the agent says it edited. This folder is too big to compare, so no before and after." }
        return "No changes to show. Folders as big as your home folder cannot be compared; pick a project folder for before and after."
    }
    private func row(_ path: String, badge: String, tint: Color, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").font(.system(size: 11)).foregroundStyle(T.dim)
                Text((path as NSString).lastPathComponent).font(.system(size: 11)).foregroundStyle(T.text).lineLimit(1)
                Text((path as NSString).deletingLastPathComponent).font(.system(size: 10)).foregroundStyle(T.faint).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 4)
                Text(badge).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(tint)
            }.padding(.horizontal, 8).frame(height: 28).contentShape(Rectangle()).hoverRow(selected: on)
        }.buttonStyle(.plain).help(path)
    }
    private func show(_ change: FolderSnapshot.Change) { selected = change.path; diff = snapshot?.diff(change) ?? "" }
    private func refresh() {
        changes = snapshot?.changes() ?? []
        if let selected, let same = changes.first(where: { $0.path == selected }) { show(same) } else { selected = nil; diff = "" }
    }
}

/// A plain file browser for the chat's folder, with a preview.
struct FilesTab: View {
    @EnvironmentObject var store: Store
    @State private var open: Set<String> = []
    @State private var selected: URL?
    @State private var showHidden = false
    @State private var reload = 0
    private var root: URL { URL(fileURLWithPath: store.current?.folder ?? store.folder) }

    struct Entry: Identifiable { let url: URL; let folder: Bool; let depth: Int; var id: String { url.path } }

    @State private var limit = 1500

    static func list(_ root: URL, open: Set<String>, hidden: Bool, limit: Int = 1500) -> [Entry] {
        scan(root, open: open, hidden: hidden, limit: limit).entries
    }

    static func scan(_ root: URL, open: Set<String>, hidden: Bool, limit: Int) -> (entries: [Entry], errors: [String], limited: Bool) {
        var errors: [String] = []
        var limited = false
        var out: [Entry] = []
        func add(_ directory: URL, _ depth: Int) {
            let found: [URL]
            do { found = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: hidden ? [] : [.skipsHiddenFiles]) }
            catch { errors.append(directory.path + " · " + error.localizedDescription); return }
            let items = found.map { (url: $0, folder: (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true) }
                .sorted { $0.folder != $1.folder ? $0.folder : $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
            for item in items {
                guard out.count < limit else { limited = true; return }
                out.append(Entry(url: item.url, folder: item.folder, depth: depth))
                if item.folder && open.contains(item.url.path) { add(item.url, depth + 1) }
            }
        }
        add(root, 0)
        return (out, errors, limited)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(root.lastPathComponent).font(.system(size: 11, weight: .medium)).foregroundStyle(T.dim).lineLimit(1).help(root.path)
                Spacer()
                IconButton(name: showHidden ? "eye" : "eye.slash", actionName: showHidden ? "Hide hidden files" : "Show hidden files", size: 11) { showHidden.toggle() }.help(showHidden ? "Hide hidden files" : "Show hidden files")
                IconButton(name: "arrow.clockwise", actionName: "Refresh", size: 11) { reload += 1 }.help("Refresh")
            }.padding(.horizontal, 14).frame(height: 34)
            ScrollView {
                LazyVStack(spacing: 0) {
                    let result = Self.scan(root, open: open, hidden: showHidden, limit: limit)
                    ForEach(result.entries) { entry in row(entry) }
                    if result.limited { Button("Show more files") { limit += 1500 } }
                    if !result.errors.isEmpty {
                        Text(result.errors.joined(separator: "\n")).font(.caption).textSelection(.enabled)
                        Button("Retry") { reload += 1 }
                    } else if result.entries.isEmpty {
                        Text(FileManager.default.fileExists(atPath: root.path) ? "This folder is empty." : "This folder is not on this Mac.")
                            .font(.system(size: 11)).foregroundStyle(T.faint).padding(20)
                    }
                }.padding(6).id(reload)
            }.frame(maxHeight: selected == nil ? .infinity : 220)
            if let selected { FilePreview(url: selected, close: { self.selected = nil }).glassWell(GlassKit.innerRadius).padding(8) }
        }
        .onChange(of: root) { _, _ in open = []; selected = nil; limit = 1500 }
        .onChange(of: store.current?.working) { _, working in if working == false { reload += 1 } }
    }
    private func row(_ entry: Entry) -> some View {
        Button {
            if entry.folder { if open.contains(entry.url.path) { open.remove(entry.url.path) } else { open.insert(entry.url.path) } }
            else { selected = entry.url }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: entry.folder ? (open.contains(entry.url.path) ? "chevron.down" : "chevron.right") : "doc")
                    .font(.system(size: 9, weight: .semibold)).foregroundStyle(T.faint).frame(width: 12)
                if entry.folder { Image(systemName: "folder.fill").font(.system(size: 11)).foregroundStyle(T.dim) }
                Text(entry.url.lastPathComponent).font(.system(size: 12)).foregroundStyle(T.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }.padding(.leading, CGFloat(min(entry.depth, 8)) * 14 + 6).frame(height: 28).contentShape(Rectangle()).hoverRow(selected: selected == entry.url)
        }.buttonStyle(.plain).help(entry.url.path)
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(entry.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
            Button("Copy path") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(entry.url.path, forType: .string) }
        }
    }
}

struct FilePreview: View {
    let url: URL
    var close: () -> Void
    @State private var text = ""
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(url.lastPathComponent).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(T.dim).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(GlassButtonStyle())
                Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(GlassButtonStyle())
                IconButton(name: "xmark", actionName: "Close preview", size: 9, action: close)
            }.padding(.horizontal, 10).frame(height: 32)
            if let image { Image(nsImage: image).resizable().scaledToFit().padding(10).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                ScrollView([.vertical, .horizontal]) {
                    Text(text).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(T.text).textSelection(.enabled).fixedSize().padding(10)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color.black.opacity(0.18))
            }
        }
        .task(id: url) { load() }
    }
    static func preview(_ url: URL) -> String {
        if FolderSnapshot.secret(url.lastPathComponent) { return "Preview hidden for a credential or private-key file." }
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return "Cannot read this file." }
        if size == 0 { return "Empty file (0 bytes)." }
        if size > 200_000 { return "Larger than the 200 KB preview limit. Use Open." }
        guard let data = try? Data(contentsOf: url), !data.contains(0), let text = String(data: data, encoding: .utf8) else { return "No text preview. Use Open." }
        return text
    }
    private func load() {
        image = ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg"].contains(url.pathExtension.lowercased()) ? NSImage(contentsOf: url) : nil
        if image == nil { text = Self.preview(url) }
    }
}
