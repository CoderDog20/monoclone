import Foundation

/// What changed in a chat's folder since the chat's first message, with or without Git.
/// A snapshot is taken before the agent starts; nothing is written to the folder.
struct FolderSnapshot {
    struct File { var modified: Date; var size: Int; var text: String? }
    struct Change: Identifiable, Equatable {
        enum Kind: String { case added = "A", modified = "M", deleted = "D" }
        let path: String, kind: Kind
        var id: String { path }
    }
    let root: URL
    var files: [String: File]
    var taken = Date()

    static let skipped: Set<String> = [".git", ".build", "node_modules", "build", "dist", "DerivedData", ".venv", "venv", "__pycache__", "Pods", ".next", "Library", ".Trash", "target"]
    static func secret(_ name: String) -> Bool {
        let n = name.lowercased()
        return n == ".env" || n.hasPrefix(".env.") || ["auth.json", ".credentials.json", "credentials.json", "token", ".netrc"].contains(n) || n.hasSuffix(".pem") || n.hasSuffix(".key")
    }

    /// nil when the folder is too big to follow (a home folder, for example).
    private static func walk(_ root: URL, limit: Int, _ body: (String, URL, Date, Int) -> Void) -> Bool {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { return false }
        var count = 0, seen = 0
        let prefix = root.path + "/"
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            seen += 1
            if seen > limit * 4 { return false }
            if v.isDirectory == true { if skipped.contains(url.lastPathComponent) { walker.skipDescendants() }; continue }
            guard v.isRegularFile == true, url.lastPathComponent != ".DS_Store" else { continue }
            count += 1
            if count > limit { return false }
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            body(path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : url.lastPathComponent, url, v.contentModificationDate ?? .distantPast, v.fileSize ?? 0)
        }
        return true
    }

    static func take(_ folder: String, limit: Int = 4000) -> FolderSnapshot? {
        let root = URL(fileURLWithPath: folder).standardizedFileURL.resolvingSymlinksInPath()
        guard root.path != NSHomeDirectory(), root.path != "/" else { return nil }
        var files: [String: File] = [:], kept = 0
        let whole = walk(root, limit: limit) { path, url, modified, size in
            var text: String?
            if size <= 200_000, kept < 40_000_000, !secret(url.lastPathComponent), let data = try? Data(contentsOf: url), !data.contains(0) {
                text = String(data: data, encoding: .utf8); kept += size
            }
            files[path] = File(modified: modified, size: size, text: text)
        }
        return whole ? FolderSnapshot(root: root, files: files) : nil
    }

    func changes() -> [Change] {
        var now: Set<String> = [], out: [Change] = []
        _ = Self.walk(root, limit: 6000) { path, url, modified, size in
            now.insert(path)
            guard let before = files[path] else { out.append(Change(path: path, kind: .added)); return }
            if before.size == size && abs(before.modified.timeIntervalSince(modified)) < 0.01 { return }
            // Saved again without a difference is not a change.
            if let text = before.text, before.size == size, (try? String(contentsOf: url, encoding: .utf8)) == text { return }
            out.append(Change(path: path, kind: .modified))
        }
        out += files.keys.filter { !now.contains($0) && !FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }.map { Change(path: $0, kind: .deleted) }
        return out.sorted { $0.path < $1.path }
    }

    func diff(_ change: Change) -> String {
        if Self.secret((change.path as NSString).lastPathComponent) { return "Preview hidden for a credential or private-key file." }
        let before = files[change.path]?.text
        let after = change.kind == .deleted ? nil : (try? Data(contentsOf: root.appendingPathComponent(change.path))).flatMap { $0.count <= 200_000 && !$0.contains(0) ? String(data: $0, encoding: .utf8) : nil }
        if change.kind != .added && before == nil { return "The earlier text was not kept (large or binary file)." }
        if change.kind != .deleted && after == nil { return "No text preview (large or binary file)." }
        return Self.lineDiff(before ?? "", after ?? "")
    }

    /// Changed lines with three lines of context around each group.
    static func lineDiff(_ old: String, _ new: String, context: Int = 3) -> String {
        let a = old.isEmpty ? [] : old.components(separatedBy: "\n"), b = new.isEmpty ? [] : new.components(separatedBy: "\n")
        guard a.count + b.count < 12_000 else { return "This file is too long to compare line by line." }
        var removed = Set<Int>(), added = Set<Int>()
        for step in b.difference(from: a) {
            switch step { case .remove(let i, _, _): removed.insert(i); case .insert(let i, _, _): added.insert(i) }
        }
        var rows: [String] = [], i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count && removed.contains(i) { rows.append("-" + a[i]); i += 1 }
            else if j < b.count && added.contains(j) { rows.append("+" + b[j]); j += 1 }
            else { rows.append(" " + (j < b.count ? b[j] : a[i])); i += 1; j += 1 }
        }
        let changed = rows.indices.filter { !rows[$0].hasPrefix(" ") }
        var keep = Set<Int>()
        for c in changed { keep.formUnion(max(0, c - context)...min(rows.count - 1, c + context)) }
        var out: [String] = [], last = -1
        for k in keep.sorted() { if k != last + 1 { out.append("@@") }; out.append(rows[k]); last = k }
        return out.joined(separator: "\n")
    }

    /// For folders too big to snapshot: the files the agent says it touched.
    static func reported(_ messages: [Message]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for activity in messages.flatMap({ $0.activities ?? [] }) {
            let title = activity.title.lowercased()
            guard ["edit", "write", "change", "notebook"].contains(where: title.contains), activity.status != "failed" else { continue }
            for line in activity.detail.split(separator: "\n") {
                var path = String(line)
                for verb in ["add ", "update ", "delete ", "change "] where path.hasPrefix(verb) { path.removeFirst(verb.count) }
                if (path.contains("/") || path.contains(".")), !path.contains("  "), seen.insert(path).inserted { out.append(path) }
            }
        }
        return out
    }
}
