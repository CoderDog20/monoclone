import SwiftUI
import Foundation

private struct GitChange: Identifiable, Equatable {
    let path: String
    let status: String
    let originalPath: String?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var directory: String {
        let value = (path as NSString).deletingLastPathComponent
        return value == "." ? "" : value
    }
    var untracked: Bool { status == "??" }
    var badge: String {
        if untracked { return "U" }
        if status.contains("U") || status == "AA" || status == "DD" { return "!" }
        if status.contains("R") { return "R" }
        if status.contains("D") { return "D" }
        if status.contains("A") { return "A" }
        return "M"
    }
    var tint: Color {
        if untracked || badge == "A" { return T.add }
        if badge == "D" || badge == "!" { return T.del }
        return T.accent
    }
}

private enum GitRead {
    struct Result {
        let data: Data
        let status: Int32
        let truncated: Bool
    }

    // Read-only processes run off the UI thread, drain their output, and never invoke a shell.
    static func command(_ arguments: [String], folder: String) async throws -> Result {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                process.arguments = ["-c", "core.fsmonitor=false", "-c", "submodule.recurse=false", "-C", folder] + arguments
                var environment = ProcessInfo.processInfo.environment
                environment["GIT_OPTIONAL_LOCKS"] = "0"
                environment["GIT_PAGER"] = "cat"
                environment["LC_ALL"] = "C"
                process.environment = environment
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                    DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: timeout)
                    var output = Data(), truncated = false
                    let limit = 2_000_000
                    while true {
                        let chunk = pipe.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        let remaining = max(0, limit - output.count)
                        if chunk.count > remaining { truncated = true }
                        if remaining > 0 { output.append(chunk.prefix(remaining)) }
                    }
                    process.waitUntilExit()
                    timeout.cancel()
                    continuation.resume(returning: Result(data: output, status: process.terminationStatus, truncated: truncated))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    static func changes(_ data: Data) -> [GitChange] {
        let records = data.split(separator: 0, omittingEmptySubsequences: false)
        var index = 0, files: [GitChange] = []
        while index < records.count {
            let record = records[index]
            index += 1
            guard record.count >= 4 else { continue }
            let bytes = Array(record)
            let status = String(decoding: bytes.prefix(2), as: UTF8.self)
            let path = String(decoding: bytes.dropFirst(3), as: UTF8.self)
            guard !path.isEmpty else { continue }
            var original: String?
            if status.contains("R") || status.contains("C") {
                if index < records.count { original = String(decoding: records[index], as: UTF8.self); index += 1 }
            }
            files.append(GitChange(path: path, status: status, originalPath: original))
            if files.count == 500 { break }
        }
        return files
    }

    static func untrackedPreview(_ change: GitChange, folder: String) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let root = URL(fileURLWithPath: folder).standardizedFileURL.resolvingSymlinksInPath()
                    let file = root.appendingPathComponent(change.path).standardizedFileURL
                    guard file.path.hasPrefix(root.path + "/") else {
                        continuation.resume(returning: "Preview is outside the selected project."); return
                    }
                    let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                    if values.isSymbolicLink == true {
                        let target = try FileManager.default.destinationOfSymbolicLink(atPath: file.path)
                        continuation.resume(returning: "Symbolic link → " + target); return
                    }
                    guard file.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else {
                        continuation.resume(returning: "The file resolves outside the selected project."); return
                    }
                    guard values.isRegularFile == true else {
                        continuation.resume(returning: "Preview is available for regular files only."); return
                    }
                    guard (values.fileSize ?? 0) <= 200_000 else {
                        continuation.resume(returning: "This file is larger than the 200 KB preview limit."); return
                    }
                    let data = try Data(contentsOf: file)
                    guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
                        continuation.resume(returning: "Binary file. A text preview is not available."); return
                    }
                    let lines = text.components(separatedBy: "\n").map { "+" + $0 }.joined(separator: "\n")
                    continuation.resume(returning: "Untracked file\n" + lines)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}

struct ChangesPanel: View {
    @EnvironmentObject var store: Store
    @State private var files: [GitChange] = []
    @State private var selectedPath: String?
    @State private var diff = ""
    @State private var loading = false
    @State private var loadingDiff = false
    @State private var error: String?
    @State private var truncatedList = false
    @State private var refreshID = UUID()
    @State private var diffID = UUID()
    @State private var repositoryRoot: String?

    private var folder: String { store.current?.folder ?? store.folder }
    private var selectedFile: GitChange? { files.first { $0.path == selectedPath } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let error {
                emptyState(icon: "folder", title: "No Git changes to show", detail: error)
            } else if files.isEmpty && !loading {
                emptyState(icon: "checkmark.circle", title: "Working tree is clean", detail: "Modified, staged and new files will appear here.")
            } else {
                fileList
                Rectangle().fill(T.line).frame(height: 1)
                diffHeader
                Rectangle().fill(T.line).frame(height: 1)
                if loadingDiff {
                    VStack(spacing: 10) { Spacer(); ProgressView().controlSize(.small); Text("Loading diff…").font(.system(size: 11)).foregroundStyle(T.faint); Spacer() }
                } else if diff.isEmpty {
                    emptyState(icon: "doc.text.magnifyingglass", title: "Select a changed file", detail: "Preview the diff for a file in the list.")
                } else {
                    diffContent
                }
            }
            footer
        }
        .overlay(alignment: .leading) { Rectangle().fill(T.line).frame(width: 1) }
        .task(id: folder) { await refresh() }
        .onChange(of: store.current?.working) { _, working in if working == false { Task { await refresh() } } }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 12)).foregroundStyle(T.dim)
            Text("Changes").font(.system(size: 12, weight: .semibold)).foregroundStyle(T.text)
            if !files.isEmpty {
                Text("\(files.count)\(truncatedList ? "+" : "")").font(.system(size: 10, weight: .medium)).foregroundStyle(T.dim)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(Capsule().fill(T.raised))
            }
            Spacer()
            if loading { ProgressView().controlSize(.mini).frame(width: 20) }
            IconButton(name: "arrow.clockwise", actionName: "Refresh", size: 11) { Task { await refresh() } }.help("Refresh changed files")
        }.padding(.leading, 14).padding(.trailing, 8).frame(height: 40)
            .overlay(alignment: .bottom) { Rectangle().fill(T.line).frame(height: 1) }
    }

    private var fileList: some View {
        ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(files) { file in
                    Button {
                        selectedPath = file.path
                        Task { await loadDiff(file) }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: file.untracked ? "doc.badge.plus" : "doc.text")
                                .font(.system(size: 11)).foregroundStyle(T.dim).frame(width: 14)
                            Text(file.name).font(.system(size: 11)).foregroundStyle(T.text).lineLimit(1)
                            if !file.directory.isEmpty {
                                Text(file.directory).font(.system(size: 10)).foregroundStyle(T.faint).lineLimit(1).truncationMode(.head)
                            }
                            Spacer(minLength: 4)
                            Text(file.badge).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(file.tint)
                        }.padding(.horizontal, 9).frame(height: 28).contentShape(Rectangle())
                            .hoverRow(selected: selectedPath == file.path)
                    }.buttonStyle(.plain).help(file.path)
                }
            }.padding(6)
        }.frame(height: files.count < 6 ? CGFloat(max(files.count, 1) * 29 + 12) : 186)
    }

    private var diffHeader: some View {
        HStack(spacing: 6) {
            if let file = selectedFile {
                Text(file.path).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(T.dim)
                    .lineLimit(1).truncationMode(.middle).help(file.path)
                Spacer(minLength: 4)
                Text(file.untracked ? "NEW FILE" : "DIFF").font(.system(size: 8, weight: .semibold)).tracking(0.5).foregroundStyle(T.faint)
            } else {
                Text("File preview").font(.system(size: 10)).foregroundStyle(T.faint)
                Spacer()
            }
        }.padding(.horizontal, 13).frame(height: 32).background(Color.white.opacity(0.04))
    }

    private var diffContent: some View {
        GeometryReader { geometry in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(diff.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(diffColor(line))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12).padding(.vertical, 2)
                            .frame(minWidth: geometry.size.width, alignment: .leading)
                            .background(diffBackground(line))
                    }
                }.padding(.vertical, 8)
            }
        }.background(Color.black.opacity(0.18))
    }

    private var footer: some View {
        HStack(spacing: 5) {
            Image(systemName: "eye").font(.system(size: 9))
            Text(truncatedList ? "Showing the first 500 files · read-only" : "Read-only · no files changed")
                .font(.system(size: 9))
            Spacer()
        }.foregroundStyle(T.faint).padding(.horizontal, 12).frame(height: 26)
            .overlay(alignment: .top) { Rectangle().fill(T.line).frame(height: 1) }
    }

    private func emptyState(icon: String, title: String, detail: String) -> some View {
        VStack(alignment: .center, spacing: 10) {
            Spacer(minLength: 24)
            Image(systemName: icon).font(.system(size: 23, weight: .light)).foregroundStyle(T.faint)
            Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(T.dim)
            Text(detail).font(.system(size: 11)).foregroundStyle(T.faint).multilineTextAlignment(.center).lineSpacing(3)
            Spacer(minLength: 24)
        }.padding(.horizontal, 24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func diffColor(_ line: String) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return T.dim }
        if line.hasPrefix("+") { return T.add }
        if line.hasPrefix("-") { return T.del }
        if line.hasPrefix("@@") { return T.dim }
        if line.hasPrefix("diff ") || line.hasPrefix("index ") { return T.faint }
        return T.dim
    }

    private func diffBackground(_ line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return T.add.opacity(0.07) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return T.del.opacity(0.07) }
        if line.hasPrefix("@@") { return Color.white.opacity(0.025) }
        return .clear
    }

    @MainActor private func refresh() async {
        let requestID = UUID(), workingFolder = folder
        refreshID = requestID
        loading = true
        do {
            let rootResult = try await GitRead.command(["rev-parse", "--show-toplevel"], folder: workingFolder)
            guard rootResult.status == 0 else { throw ConnectionError.message("Open a Git project to inspect its changed files.") }
            var rootPath = String(decoding: rootResult.data, as: UTF8.self)
            if rootPath.hasSuffix("\n") { rootPath.removeLast() }
            guard !rootPath.isEmpty else { throw ConnectionError.message("Git could not resolve this project's root folder.") }
            let result = try await GitRead.command(["status", "--porcelain=v1", "-z", "--untracked-files=all", "--ignore-submodules=all"], folder: rootPath)
            guard refreshID == requestID, folder == workingFolder else { return }
            guard result.status == 0 else { throw ConnectionError.message("Open a Git project to inspect its changed files.") }
            repositoryRoot = rootPath
            let updated = GitRead.changes(result.data)
            files = updated
            truncatedList = result.truncated || updated.count == 500
            error = nil
            loading = false
            if let selectedPath, let sameFile = updated.first(where: { $0.path == selectedPath }) {
                await loadDiff(sameFile)
            } else if let first = updated.first {
                selectedPath = first.path
                await loadDiff(first)
            } else {
                selectedPath = nil
                diff = ""
                loadingDiff = false
            }
        } catch {
            guard refreshID == requestID else { return }
            self.error = error.localizedDescription
            files = []; selectedPath = nil; diff = ""; loading = false; loadingDiff = false; repositoryRoot = nil
        }
    }

    @MainActor private func loadDiff(_ file: GitChange) async {
        let requestID = UUID(), workingFolder = folder
        let root = repositoryRoot ?? workingFolder
        diffID = requestID
        loadingDiff = true
        diff = ""
        do {
            let name = file.name.lowercased()
            let text: String
            if name == ".env" || name.hasPrefix(".env.") || ["auth.json", ".credentials.json", "credentials.json"].contains(name) || name.hasSuffix(".pem") || name.hasSuffix(".key") {
                text = "Preview hidden for a credential or private-key file."
            } else if file.untracked {
                text = try await GitRead.untrackedPreview(file, folder: root)
            } else {
                let options = ["--no-ext-diff", "--no-textconv", "--no-color", "--unified=3"]
                let paths = [file.originalPath, Optional(file.path)].compactMap { $0 }
                async let working = GitRead.command(["diff"] + options + ["--"] + paths, folder: root)
                async let staged = GitRead.command(["diff", "--cached"] + options + ["--"] + paths, folder: root)
                let (workingResult, stagedResult) = try await (working, staged)
                var parts: [String] = []
                if stagedResult.status == 0, !stagedResult.data.isEmpty { parts.append("Staged changes\n" + String(decoding: stagedResult.data, as: UTF8.self)) }
                if workingResult.status == 0, !workingResult.data.isEmpty { parts.append("Working tree changes\n" + String(decoding: workingResult.data, as: UTF8.self)) }
                if stagedResult.truncated || workingResult.truncated { parts.append("Preview truncated at the 2 MB limit.") }
                text = parts.isEmpty ? "No textual diff available. This may be a binary file, metadata change or an unresolved merge." : parts.joined(separator: "\n\n")
            }
            guard diffID == requestID, selectedPath == file.path, folder == workingFolder else { return }
            diff = text
            loadingDiff = false
        } catch {
            guard diffID == requestID, selectedPath == file.path, folder == workingFolder else { return }
            diff = "Could not load this file: " + error.localizedDescription
            loadingDiff = false
        }
    }
}
