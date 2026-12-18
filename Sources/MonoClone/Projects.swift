import SwiftUI
import AppKit

/// A project is one lead chat. You talk to the lead in plain words; it writes precise briefs, hands them to
/// worker agents (Claude on either login, Codex), checks what comes back and reports to you.
/// Times are milliseconds so the same JSON works on the Mac, the iPhone, the phone web page and the server.
struct Project: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString.lowercased()
    var name: String
    /// Standing notes for the lead (goals, rules, checks). Optional.
    var instructions: String = ""
    /// The folder the lead and its workers run in.
    var folder: String?
    /// The lead chat (a `Session.id`, lowercase). Older folder-style projects have none and are retired on launch.
    var leadChat: String?
    var created: Int = Project.nowMs
    var updated: Int = Project.nowMs
    /// A removed project stays as a marker so the other devices remove it too.
    var deleted: Bool?
    static var nowMs: Int { Int(Date().timeIntervalSince1970 * 1000) }
    var isDeleted: Bool { deleted == true }
}

enum ProjectSync {
    /// Both lists in one: the newer copy of each project wins, nothing is dropped.
    static func merge(_ a: [Project], _ b: [Project]) -> [Project] {
        var byID: [String: Project] = [:]
        for p in a + b { if let old = byID[p.id], old.updated >= p.updated { continue }; byID[p.id] = p }
        return byID.values.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }
    static func wire(_ p: Project) -> [String: Any] {
        var d: [String: Any] = ["id": p.id, "name": p.name, "instructions": p.instructions, "created": p.created, "updated": p.updated]
        if let f = p.folder { d["folder"] = f }
        if let l = p.leadChat { d["leadChat"] = l }
        if p.isDeleted { d["deleted"] = true }
        return d
    }
    static func parse(_ list: [[String: Any]]) -> [Project] {
        list.compactMap { d in
            guard let id = d["id"] as? String, let name = d["name"] as? String else { return nil }
            var p = Project(id: id, name: name)
            p.instructions = d["instructions"] as? String ?? ""
            p.folder = d["folder"] as? String
            p.leadChat = d["leadChat"] as? String
            p.created = (d["created"] as? NSNumber)?.intValue ?? 0
            p.updated = (d["updated"] as? NSNumber)?.intValue ?? 0
            p.deleted = d["deleted"] as? Bool == true ? true : nil
            return p
        }
    }
}

extension Store {
    var liveProjects: [Project] { projects.filter { !$0.isDeleted } }
    var projectLeadIDs: Set<UUID> {
        Set(liveProjects.compactMap { $0.leadChat.flatMap(UUID.init(uuidString:)) })
    }
    func project(_ id: String?) -> Project? { id.flatMap { id in liveProjects.first { $0.id == id } } }
    /// The project whose lead chat this is, if any.
    func leadProject(of session: Session) -> Project? {
        guard let p = project(session.projectID), p.leadChat == SyncCodec.id(session.id) else { return nil }
        return p
    }

    /// Makes the project and its lead chat. Nothing in the folder is touched.
    @discardableResult func addProject(name: String, folder: String, instructions: String = "") -> Project {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var p = Project(name: clean.isEmpty ? "Untitled project" : clean, instructions: instructions)
        p.folder = folder
        var lead = Session(title: p.name, project: URL(fileURLWithPath: folder).lastPathComponent, folder: folder, model: model)
        lead.projectID = p.id
        p.leadChat = SyncCodec.id(lead.id)
        sessions.insert(lead, at: 0); projects.append(p)
        persist(); syncProjectsSoon()
        Task { @MainActor [weak self] in self?.mirrorSoon(folder) }
        return p
    }
    /// The sidebar's + button: a new project and its lead chat straight away, in the current folder. No popup.
    /// Name and notes can be changed later from the project's right-click menu.
    @discardableResult func quickProject() -> Project {
        let p = addProject(name: "Project \(liveProjects.count + 1)", folder: folder)
        openProject(p.id)
        return p
    }
    /// Lead chats use internal subscription routing and use full access even when the model changes.
    func isLeadChat(_ session: Session?) -> Bool { session.map { leadProject(of: $0) != nil } ?? false }
    func updateProject(_ id: String, name: String, instructions: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { projects[i].name = n }
        projects[i].instructions = instructions; projects[i].updated = Project.nowMs
        if !n.isEmpty, let k = sessions.firstIndex(where: { SyncCodec.id($0.id) == projects[i].leadChat }) { sessions[k].title = n }
        persist(); syncProjectsSoon()
    }
    /// Removes the project from the list. Its lead chat stays as an ordinary chat, so nothing is lost.
    func deleteProject(_ id: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].deleted = true; projects[i].updated = Project.nowMs
        for k in sessions.indices where sessions[k].projectID == id { sessions[k].projectID = nil }
        persist(); syncProjectsSoon()
    }
    /// Opens the project's lead chat, making a new one if it has gone missing.
    func openProject(_ id: String) {
        guard let p = project(id), let i = projects.firstIndex(where: { $0.id == id }) else { return }
        if let lead = sessions.first(where: { SyncCodec.id($0.id) == p.leadChat?.lowercased() }) { select(lead.id); return }
        var lead = Session(title: p.name, project: URL(fileURLWithPath: p.folder ?? folder).lastPathComponent, folder: p.folder ?? folder, model: model)
        lead.projectID = p.id
        projects[i].leadChat = SyncCodec.id(lead.id); projects[i].updated = Project.nowMs
        sessions.insert(lead, at: 0); select(lead.id); persist(); syncProjectsSoon()
    }
    /// One-time retirement of the old folder-style projects (no lead chat). Their chats stay, unfiled.
    func retireFolderProjects() {
        var changed = false
        for i in projects.indices where !projects[i].isDeleted && projects[i].leadChat == nil {
            projects[i].deleted = true; projects[i].updated = Project.nowMs
            for k in sessions.indices where sessions[k].projectID == projects[i].id { sessions[k].projectID = nil }
            changed = true
        }
        if changed { persist() }
    }

    /// One-time hand-off: `new-projects.json` (a list of {name, folder, notes}) in the app's data folder makes
    /// those projects at launch, then the file is renamed `.applied`. Lets a tool add a project while the app is closed.
    func applyNewProjectFile() {
        let url = stateURL.deletingLastPathComponent().appendingPathComponent("new-projects.json")
        guard let data = try? Data(contentsOf: url), let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        for d in list {
            guard let name = d["name"] as? String, let folder = d["folder"] as? String,
                  !liveProjects.contains(where: { $0.name == name && $0.folder == folder }) else { continue }
            addProject(name: name, folder: folder, instructions: d["notes"] as? String ?? "")
        }
        try? FileManager.default.moveItem(at: url, to: url.deletingPathExtension().appendingPathExtension("applied.json"))
    }

    func syncProjectsSoon() { Task { @MainActor in await self.syncNow() } }
}

/// Create or edit a project: name, folder and notes for the lead.
struct ProjectEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    var existing: Project?
    var onSaved: (Project) -> Void = { _ in }
    @State private var name = ""
    @State private var folder = ""
    @State private var instructions = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(existing == nil ? "New project" : "Edit project").font(.system(size: 18, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Name").font(.system(size: 12)).foregroundStyle(T.dim)
                        TextField("What are you building?", text: $name).textFieldStyle(.plain).font(.system(size: 14))
                            .padding(12).glassWell(14)
                    }
                    if existing == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Folder").font(.system(size: 12)).foregroundStyle(T.dim)
                            HStack {
                                Text(folder.isEmpty ? "No folder chosen" : (folder as NSString).abbreviatingWithTildeInPath).font(.system(size: 13)).foregroundStyle(folder.isEmpty ? T.faint : T.text).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Button("Choose…") {
                                    let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                                    if panel.runModal() == .OK, let url = panel.url { folder = url.path; if name.isEmpty { name = url.lastPathComponent } }
                                }.buttonStyle(GlassButtonStyle())
                            }.padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6).glassWell(14)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes for the lead").font(.system(size: 12)).foregroundStyle(T.dim)
                        TextEditor(text: $instructions).font(.system(size: 13)).scrollContentBackground(.hidden).padding(8)
                            .frame(height: 130).glassWell(14)
                        Text("Goals, rules and how to check the work. The lead puts what matters into every brief it writes.").font(.system(size: 11)).foregroundStyle(T.faint)
                    }
                }.padding(2)
            }
            HStack {
                if let existing {
                    Button("Remove project", role: .destructive) { store.deleteProject(existing.id); dismiss() }.buttonStyle(.plain).foregroundStyle(T.del).font(.system(size: 13))
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(GlassButtonStyle()).keyboardShortcut(.cancelAction)
                Button(existing == nil ? "Create" : "Save") {
                    if let existing { store.updateProject(existing.id, name: name, instructions: instructions); onSaved(store.project(existing.id) ?? existing) }
                    else { let p = store.addProject(name: name, folder: folder, instructions: instructions); store.openProject(p.id); onSaved(p) }
                    dismiss()
                }.buttonStyle(GlassButtonStyle(prominent: true)).keyboardShortcut(.defaultAction).disabled(existing == nil && (name.trimmingCharacters(in: .whitespaces).isEmpty || folder.isEmpty))
            }
        }
        .padding(26).sheetSize(width: 460, height: existing == nil ? 510 : 428).background(T.sidebar.opacity(0.5)).glassCard(28).padding(8)
        .onAppear { name = existing?.name ?? ""; instructions = existing?.instructions ?? "" }
    }
}
