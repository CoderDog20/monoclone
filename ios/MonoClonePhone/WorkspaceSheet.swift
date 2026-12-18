import SwiftUI

struct WorkspaceSheet: View {
    enum Tab: String, CaseIterable {
        case changes = "Changes", files = "Files", notes = "Notes"
    }

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @AppStorage("workspace.notes") private var notesData = Data()
    @State private var tab: Tab
    @State private var directory = ""
    @State private var hidden = false
    @State private var git = false
    @State private var file: String?
    @State private var files: [FileEntry] = []
    @State private var changes: [ChangeEntry] = []
    @State private var preview = ""
    @State private var failure: String?
    @State private var loading = false
    @State private var revision = 0

    /// Set when shown as a Settings page: Back goes to the Settings list instead of closing the sheet.
    var onClose: (() -> Void)? = nil
    init(tab: Tab = .files, onClose: (() -> Void)? = nil) { _tab = State(initialValue: tab); self.onClose = onClose }

    private struct FileEntry: Decodable, Identifiable {
        var id: String { name }
        let name: String
        let dir: Bool
    }

    private struct ChangeEntry: Decodable, Identifiable {
        var id: String { path }
        let path: String
        let kind: String?
    }

    private struct ChangeList: Decodable {
        let files: [ChangeEntry]?
        let error: String?
    }

    private struct Preview: Decodable {
        let text: String?
        let why: String?
        let diff: String?
    }

    private struct Request: Equatable {
        let tab: Tab
        let folder: String
        let chat: String?
        let directory: String
        let hidden: Bool
        let git: Bool
        let file: String?
        let revision: Int
    }

    private var folder: String {
        if let folder = store.current?.folder, !folder.isEmpty { return folder }
        return store.folder
    }

    private var request: Request {
        Request(tab: tab, folder: folder, chat: store.selected, directory: directory, hidden: hidden, git: git, file: file, revision: revision)
    }

    private var notes: Binding<String> {
        Binding {
            (try? JSONDecoder().decode([String: String].self, from: notesData))?[folder] ?? ""
        } set: { text in
            var saved = (try? JSONDecoder().decode([String: String].self, from: notesData)) ?? [:]
            saved[folder] = text.isEmpty ? nil : text
            if let data = try? JSONEncoder().encode(saved) { notesData = data }
        }
    }

    var body: some View {
        let request = request
        SheetFrame(title: "Workspace", trailing: onClose == nil ? AnyView(Button("Done") { dismiss() }.foregroundStyle(T.accent)) : nil, leading: onClose.map { close in AnyView(Button { close() } label: { HStack(spacing: 3) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)); Text("Back") }.font(.system(size: 14, weight: .medium)).foregroundStyle(T.accent).backTarget() }.buttonStyle(.plain)) }) {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Workspace view", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).onChange(of: tab) { _, _ in file = nil }
                if tab == .notes {
                    Text("Notes for \(folder.split(separator: "/").last.map(String.init) ?? "this workspace")")
                        .font(.system(size: 13)).foregroundStyle(T.dim)
                    TextEditor(text: notes).scrollContentBackground(.hidden).padding(8)
                        .glassWell(14)
                        .accessibilityLabel("Workspace notes")
                } else {
                    toolbar
                    results
                }
            }.padding(14)
        }.task(id: request) { await load(request) }
    }

    private var toolbar: some View {
        HStack {
            if file != nil {
                Button { file = nil } label: { Label("List", systemImage: "chevron.left").labelStyle(.titleAndIcon).frame(minHeight: 44).contentShape(Rectangle()) }
                Text(file ?? "").lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                Button { UIPasteboard.general.string = file; store.say("Path copied") } label: { Image(systemName: "doc.on.doc").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Copy path")
            } else if tab == .files {
                if !directory.isEmpty {
                    Button { directory = directory.split(separator: "/").dropLast().joined(separator: "/") } label: { Text("Up").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                }
                Text(directory.isEmpty ? "/" : directory).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                Button { UIPasteboard.general.string = directory.isEmpty ? "/" : directory; store.say("Path copied") } label: { Image(systemName: "doc.on.doc").frame(width: 44, height: 44).contentShape(Rectangle()) }.accessibilityLabel("Copy path")
                Spacer()
                Toggle("Hidden files", isOn: $hidden).toggleStyle(.button).frame(minHeight: 44)
            } else {
                Picker("Changes source", selection: $git) {
                    Text("This chat").tag(false)
                    Text("Git").tag(true)
                }.pickerStyle(.segmented)
            }
            Spacer(minLength: 0)
            Button { revision += 1 } label: { Image(systemName: "arrow.clockwise").frame(width: 44, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("Refresh workspace")
        }.font(.system(size: 13)).foregroundStyle(T.dim)
    }

    @ViewBuilder private var results: some View {
        if loading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let failure {
            VStack(alignment: .leading, spacing: 12) {
                Text(failure).foregroundStyle(T.dim)
                Button("Retry") { revision += 1 }.foregroundStyle(T.accent).frame(minHeight: 44)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else if file != nil {
            ScrollView([.vertical, .horizontal]) {
                Text(preview.isEmpty ? "This file is empty." : preview).font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(T.text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            List {
                if tab == .files {
                    if files.isEmpty { Text("This folder is empty.").foregroundStyle(T.dim).listRowBackground(Color.clear) }
                    ForEach(files) { entry in
                        row(entry.name, icon: entry.dir ? "folder" : "doc") {
                            let path = directory.isEmpty ? entry.name : directory + "/" + entry.name
                            if entry.dir { directory = path } else { file = path }
                        }
                    }
                } else {
                    if changes.isEmpty { Text("No changes to show.").foregroundStyle(T.dim).listRowBackground(Color.clear) }
                    ForEach(changes) { entry in row(entry.path, icon: "doc.text") { file = entry.path } }
                }
            }.listStyle(.plain).scrollContentBackground(.hidden)
        }
    }

    private func row(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.system(size: 13))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).listRowBackground(Color.clear)
    }

    private func path(_ name: String, _ parameters: [URLQueryItem]) -> String {
        var url = URLComponents()
        url.path = "/api/desktop/" + name
        url.queryItems = parameters
        return url.string ?? url.path
    }

    private func load(_ request: Request) async {
        guard request.tab != .notes else { return }
        loading = true
        failure = nil
        let folder = URLQueryItem(name: "folder", value: request.folder)
        let chat = URLQueryItem(name: "session", value: request.chat ?? "")
        do {
            if let file = request.file {
                let entry = URLQueryItem(name: "path", value: file)
                let route = request.tab == .files ? "file" : request.git ? "gitdiff" : "diff"
                let result: Preview = try await store.api.get(path(route, [folder, chat, entry]))
                guard !Task.isCancelled else { return }
                preview = result.text ?? result.diff ?? result.why ?? "No preview available."
            } else if request.tab == .files {
                let result: [FileEntry] = try await store.api.get(path("files", [
                    folder, URLQueryItem(name: "path", value: request.directory), URLQueryItem(name: "hidden", value: request.hidden ? "1" : "0")
                ]))
                guard !Task.isCancelled else { return }
                files = result
            } else {
                let result: ChangeList = try await store.api.get(path(request.git ? "git" : "changes", [folder, chat]))
                guard !Task.isCancelled else { return }
                changes = result.files ?? []
                failure = result.error
            }
        } catch {
            guard !Task.isCancelled else { return }
            failure = (error as? APIError)?.errorDescription ?? "Could not load the workspace."
        }
        loading = false
    }
}
