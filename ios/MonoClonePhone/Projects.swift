import SwiftUI

extension Store {
    /// A chat's title from its first message: the words only, never the picture links.
    static func title(from text: String) -> String {
        let words = PictureLinks.split(text).words
        return words.isEmpty ? "Picture" : String(words.prefix(48))
    }
    /// Projects that have a lead chat. Anything older (no leadChat) is ignored.
    var liveProjects: [Project] { ProjectRules.live(prefs.projects) }
    func project(_ id: String?) -> Project? { id.flatMap { id in liveProjects.first { $0.id == id } } }
    /// The project this chat leads, if any.
    func leadProject(of chat: Chat?) -> Project? { chat.flatMap { ProjectRules.project(forLead: $0.id, projectId: $0.projectId, in: prefs.projects) } }
    func isLeadChat(_ chat: Chat?) -> Bool { leadProject(of: chat) != nil }
    var leadChatIDs: Set<String> { ProjectRules.leadIDs(prefs.projects) }

    /// The drawer's + button: a new project and its lead chat at once, in the current folder, opened. No popup.
    @discardableResult func quickProject(folder chosen: String? = nil) -> Project {
        let dest = chosen ?? folder
        var p = Project(name: ProjectRules.nextName(prefs.projects), folder: dest)
        var lead = Chat(); lead.title = p.name; lead.folder = dest; lead.model = model; lead.projectId = p.id
        p.leadChat = lead.id
        chats[lead.id] = lead; prefs.projects.append(p); selected = lead.id
        savePrefs(["projects"]); return p
    }
    /// Opens the project's lead chat, making a new one if it is missing here.
    func openProject(_ id: String) {
        guard let p = project(id), let lid = p.leadChat else { return }
        if chats[lid] == nil {
            var lead = Chat(); lead.id = lid; lead.title = p.name; lead.folder = p.folder ?? folder; lead.model = model; lead.projectId = p.id; lead.updated = 0
            chats[lid] = lead
        }
        open(lid)
    }
    func updateProject(_ id: String, name: String, instructions: String, folder newFolder: String? = nil) {
        guard let i = prefs.projects.firstIndex(where: { $0.id == id }) else { return }
        if let newFolder, newFolder != prefs.projects[i].folder {
            prefs.projects[i].folder = newFolder
            // A lead that has not said anything yet follows the new folder; one with history keeps its own.
            if let lid = prefs.projects[i].leadChat, chats[lid]?.messages.isEmpty == true { mutate(lid) { $0.folder = newFolder } }
        }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { prefs.projects[i].name = n }
        prefs.projects[i].instructions = instructions; prefs.projects[i].updated = Project.nowMs
        if !n.isEmpty, let lid = prefs.projects[i].leadChat, chats[lid] != nil { mutate(lid, touch: !(chats[lid]?.messages.isEmpty ?? true)) { $0.title = n } }
        savePrefs(["projects"]); Task { await sync() }
    }
    /// The project goes; its lead chat stays as a plain chat.
    func deleteProject(_ id: String) {
        guard let i = prefs.projects.firstIndex(where: { $0.id == id }) else { return }
        prefs.projects[i].deleted = true; prefs.projects[i].updated = Project.nowMs
        for (key, c) in chats where c.projectId == id { mutate(key, touch: true) { $0.projectId = nil } }
        savePrefs(["projects"]); Task { await sync() }
    }

    // MARK: workers strip
    /// Reads `workers` from the lead chat's session JSON on the server. A missing field clears the strip.
    func refreshWorkers(_ id: String) async {
        guard authed else { return }
        guard let data = try? await api.send("/api/sessions/" + id, timeout: 8) else { workersStale.insert(id); return }
        workersStale.remove(id)
        let list = Worker.decodeList(from: data)
        let now = Date()
        for w in list where !w.isActive && workerEnded[w.id] == nil { workerEnded[w.id] = now }
        if workers[id] ?? [] != list { workers[id] = list }
    }
    /// Stops every worker of this lead chat; the server takes only the session id. Returns false when it could not be told.
    @discardableResult func stopWorker(_ chat: String) async -> Bool {
        guard let body = try? JSONSerialization.data(withJSONObject: ["sessionId": chat]) else { return false }
        let told = (try? await api.send("/api/workers/stop", method: "POST", body: body, timeout: 8)) != nil
        await refreshWorkers(chat)
        return told
    }
}

/// The project editor: a new project (project is nil) or rename and notes for an existing one.
struct ProjectSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let project: Project?
    var onCreate: () -> Void = {}
    @State private var name = ""
    @State private var instructions = ""
    @State private var folder = ""
    /// Every folder the phone knows about: copied from the Mac first, then the favorites on your server.
    private var options: [(path: String, name: String)] {
        var seen = Set<String>(), out: [(String, String)] = []
        for m in store.mirrors where seen.insert(m.path).inserted { out.append((m.path, m.name)) }
        for f in store.prefs.folders where seen.insert(f).inserted { out.append((f, f.split(separator: "/").last.map(String.init) ?? f)) }
        if !folder.isEmpty, seen.insert(folder).inserted { out.append((folder, folder.split(separator: "/").last.map(String.init) ?? folder)) }
        return out
    }
    private var canSave: Bool { !folder.isEmpty || options.isEmpty }

    private func card<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim); c() }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).glassCard()
    }
    private func save() {
        if let project { store.updateProject(project.id, name: name, instructions: instructions, folder: folder.isEmpty ? nil : folder) }
        else {
            let made = store.quickProject(folder: folder.isEmpty ? nil : folder)
            store.updateProject(made.id, name: name, instructions: instructions)
            onCreate()
        }
        dismiss()
    }
    var body: some View {
        SheetFrame(title: project == nil ? "New project" : "Edit project",
                   trailing: AnyView(Button(project == nil ? "Create" : "Save") { save() }.font(.system(size: 14, weight: .semibold)).foregroundStyle(canSave ? T.accent : T.faint).frame(minWidth: 44, minHeight: 44).disabled(!canSave)),
                   leading: AnyView(Button { dismiss() } label: { Text("Cancel").font(.system(size: 14, weight: .medium)).foregroundStyle(T.dim).backTarget() }.buttonStyle(.plain))) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    card("Name") {
                        TextField("Project name", text: $name, axis: .vertical).lineLimit(1...2).font(.system(size: 15)).padding(12).glassWell(14)
                    }
                    card("Working folder") {
                        Menu {
                            ForEach(options, id: \.path) { o in
                                Button { folder = o.path } label: { if o.path == folder { Label(o.name, systemImage: "checkmark") } else { Text(o.name) } }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder").foregroundStyle(T.dim)
                                Text(folder.isEmpty ? "Choose a folder" : folder).font(.system(size: 14)).lineLimit(2).multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11)).foregroundStyle(T.dim)
                            }.foregroundStyle(T.text).padding(12).frame(minHeight: 44).glassWell(14).contentShape(Rectangle())
                        }.disabled(options.isEmpty).accessibilityLabel("Working folder: " + (folder.isEmpty ? "none" : folder))
                        Text(options.isEmpty ? "Add folders in Settings, under Working folders." : "The lead and its agents work here.").font(.system(size: 11)).foregroundStyle(T.faint)
                    }
                    card("Notes for the lead") {
                        TextEditor(text: $instructions).font(.system(size: 14)).scrollContentBackground(.hidden).padding(8).frame(minHeight: 150, maxHeight: 220).glassWell(14)
                        Text("Goals, rules and how to check the work.").font(.system(size: 11)).foregroundStyle(T.faint)
                    }
                }.padding(16)
            }.scrollDismissesKeyboard(.interactively)
        }
        .onAppear { name = project?.name ?? ""; instructions = project?.instructions ?? ""; folder = project?.folder ?? store.folder }
    }
}

/// Workers a lead chat has started: state, time so far, what each is doing, one Stop for the whole set, and tap for the brief and report.
struct WorkersStrip: View {
    @EnvironmentObject var store: Store
    let chat: String
    @State private var open: Set<String> = []
    @State private var stopping = false
    var body: some View {
        let list = store.workers[chat] ?? []
        VStack(spacing: 4) {
            if !list.isEmpty {
                if list.contains(where: \.isActive) {
                    HStack {
                        Text("Stop applies to every worker in this project.").font(.system(size: 11)).foregroundStyle(T.faint)
                        Spacer(minLength: 4)
                        Button { stopAll() } label: { Text(stopping ? "Stopping…" : "Stop all workers").font(.system(size: 12, weight: .semibold)).foregroundStyle(T.del).frame(minHeight: 44).contentShape(Rectangle()) }
                            .buttonStyle(.plain).disabled(stopping)
                    }
                }
                ForEach(list) { w in row(w) }
                if store.workersStale.contains(chat) { Text("Could not refresh workers. Showing the last known state.").font(.system(size: 11)).foregroundStyle(Color.yellow).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .padding(.horizontal, 10).padding(.top, list.isEmpty ? 0 : 8)
        .task(id: chat) {
            while !Task.isCancelled {
                await store.refreshWorkers(chat)
                let active = store.workers[chat]?.contains { $0.isActive } == true
                try? await Task.sleep(nanoseconds: active || store.running.contains(chat) ? 2_000_000_000 : 6_000_000_000)
            }
        }
    }
    private func stopAll() {
        stopping = true
        Task {
            let told = await store.stopWorker(chat)
            stopping = false
            if !told { store.say("Workers could not be stopped. Try again.") }
        }
    }
    @ViewBuilder private func row(_ w: Worker) -> some View {
        let expanded = open.contains(w.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(T.faint).frame(width: 10)
                Image(systemName: icon(w.state)).font(.system(size: 11)).foregroundStyle(color(w.state)).frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(w.name.isEmpty ? w.worker : w.name).font(.system(size: 13, weight: .medium)).lineLimit(expanded ? nil : 1)
                    Text(w.action.isEmpty ? w.state : w.action).font(.system(size: 11)).foregroundStyle(T.dim).lineLimit(expanded ? nil : 1)
                }
                Spacer(minLength: 4)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let recorded = w.ended
                    let end = w.isActive ? Int(ctx.date.timeIntervalSince1970 * 1000) : (recorded ?? store.workerEnded[w.id].map { Int($0.timeIntervalSince1970 * 1000) } ?? Int(ctx.date.timeIntervalSince1970 * 1000))
                    // Without a recorded end, the time is when this phone first saw it stopped, so it is marked as an estimate.
                    Text(w.state + " " + (!w.isActive && recorded == nil ? "~" : "") + Worker.clock(started: w.started, now: end))
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(T.faint)
                }
            }.frame(minHeight: 44)
            if expanded {
                if !w.brief.isEmpty { detail("Brief", w.brief) }
                if !w.output.isEmpty { detail("Report", w.output) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 2).glassCard(GlassKit.innerRadius)
        .contentShape(Rectangle()).foregroundStyle(T.text)
        .onTapGesture { if expanded { open.remove(w.id) } else { open.insert(w.id) } }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityHint(expanded ? "Hides the brief and report" : "Shows the brief and report")
    }
    private func detail(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(T.dim)
            ScrollView { Text(text).font(.system(size: 12)).foregroundStyle(T.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 240)
        }
    }
    private func icon(_ s: String) -> String { switch s { case "running": "circle.dotted"; case "done": "checkmark.circle.fill"; case "failed": "xmark.octagon.fill"; case "stopped": "stop.circle"; default: "clock" } }
    private func color(_ s: String) -> Color { switch s { case "done": T.accent; case "failed": T.del; default: T.dim } }
}
