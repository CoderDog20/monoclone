import SwiftUI

/// Copies the project folders your chats work in to your server, and brings back changes made there.
/// Both sides list their files (path, modified time, size); the newer copy of each file is sent to the other side.
/// Nothing is ever deleted on either side. Build output, dependency folders and files over 25 MB are skipped.
enum ProjectMirror {
    static let excludedDirs: Set<String> = [".git", ".ssh", ".aws", ".gnupg", ".secrets", "node_modules", ".build", "build", "dist", "DerivedData", ".venv", "venv", "__pycache__", "Pods", ".next", ".gradle", ".idea", ".swiftpm", "xcuserdata", ".cache", ".tox", ".Trash"]
    static let maxFile = 25 * 1024 * 1024, maxFiles = 20_000, maxTotal = 1_024 * 1_024 * 1_024
    static var serverRoot: String { LocalServerConfig.serverHome() + "/mc-projects/" }

    /// Folders that are too broad to copy (home, Desktop, Documents, ...).
    static func eligible(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        guard URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path == path,
              !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }),
              path != home + "/GitHub", path != "/Users/Shared" else { return false }
        var isDirectory: ObjCBool = false
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return false }
        let broad = ["", "Desktop", "Documents", "Downloads", "Library", "Applications", "Movies", "Music", "Pictures", "Public"].map { $0.isEmpty ? home : home + "/" + $0 }
        if path == "/" || broad.contains(path) || path.hasPrefix(home + "/Library") { return false }
        if path.hasPrefix("/System") || path.hasPrefix("/usr") || path.hasPrefix("/Applications") || path.hasPrefix("/private") { return false }
        return path.split(separator: "/").count >= 2
    }

    static func isExcluded(_ rel: String) -> Bool {
        let parts = rel.split(separator: "/").map(String.init)
        guard let last = parts.last else { return true }
        let lower = last.lowercased()
        if lower == ".env" || lower.hasPrefix(".env.") || [".netrc", ".npmrc", ".pypirc", "credentials.json", "secrets.json", "id_ed25519", "id_rsa"].contains(lower)
            || [".key", ".pem", ".p12", ".pfx", ".keychain-db"].contains(where: { lower.hasSuffix($0) }) { return true }
        return parts.dropLast().contains { excludedDirs.contains($0) || $0.hasSuffix(".app") } || last == ".DS_Store" || last.hasPrefix("._") || excludedDirs.contains(last)
    }

    /// path -> (modified seconds, bytes). nil when the folder is too big to mirror.
    static func manifest(_ base: String) -> [String: [Int]]? {
        var files: [String: [Int]] = [:], total = 0
        // The enumerator reports fully resolved paths (/private/var/... for /var/...), so measure against the same form.
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let resolved = realpath(base, &buffer) != nil ? String(cString: buffer) : base
        let url = URL(fileURLWithPath: resolved)
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: []) else { return [:] }
        for case let item as URL in walker {
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            let name = item.lastPathComponent
            if values.isDirectory == true {
                if excludedDirs.contains(name) || name.hasSuffix(".app") { walker.skipDescendants() }
                continue
            }
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let rel = String(item.path.dropFirst(resolved.count + 1))
            let size = values.fileSize ?? 0
            if isExcluded(rel) || size > maxFile { continue }
            files[rel] = [Int(values.contentModificationDate?.timeIntervalSince1970 ?? 0), size]; total += size
            if files.count > maxFiles || total > maxTotal { return nil }
        }
        return files
    }

    private static func run(_ args: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/tar"); p.arguments = args
        var env = ProcessInfo.processInfo.environment; env["COPYFILE_DISABLE"] = "1"; p.environment = env
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        if p.terminationStatus != 0 { throw ConnectionError.message("tar failed (\(p.terminationStatus)).") }
    }
    static func pack(_ base: String, _ paths: [String]) throws -> Data {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mc-" + UUID().uuidString)
        let list = tmp.appendingPathExtension("list"), archive = tmp.appendingPathExtension("tar")
        defer { try? FileManager.default.removeItem(at: list); try? FileManager.default.removeItem(at: archive) }
        try paths.joined(separator: "\0").write(to: list, atomically: true, encoding: .utf8)
        try run(["-C", base, "-cf", archive.path, "--null", "-T", list.path])
        return try Data(contentsOf: archive)
    }
    static func unpack(_ data: Data, into base: String) throws {
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("mc-" + UUID().uuidString + ".tar")
        defer { try? FileManager.default.removeItem(at: archive) }
        try data.write(to: archive)
        try run(["-C", base, "-xf", archive.path])
    }
    static func encodedRoot(_ path: String) -> String { path.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? path }
}

extension Store {
    var mirrorEnabled: Bool { UserDefaults.standard.object(forKey: "mirror.enabled") as? Bool ?? true }

    private func rawRequest(_ path: String, body: Data, contentType: String, timeout: TimeInterval = 180) async throws -> Data {
        guard let token = KeyVault.read("sync-token"), let url = URL(string: syncURL + path) else { throw ConnectionError.message("Sync is not set up.") }
        var req = URLRequest(url: url, timeoutInterval: timeout); req.httpMethod = "POST"
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); req.setValue(contentType, forHTTPHeaderField: "Content-Type"); req.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw ConnectionError.message("Server answered \(code).") }
        return data
    }
    private func jsonRequest(_ path: String, _ body: [String: Any]) async throws -> Data {
        try await rawRequest(path, body: JSONSerialization.data(withJSONObject: body), contentType: "application/json")
    }

    /// Mirrors one folder both ways. Returns a short result for the status line.
    @MainActor func mirrorFolder(_ folder: String) async throws -> (sent: Int, received: Int) {
        guard let local = await Task.detached(priority: .utility, operation: { ProjectMirror.manifest(folder) }).value else {
            throw ConnectionError.message("\((folder as NSString).lastPathComponent) is too big to copy (limit 1 GB or 20,000 files).")
        }
        let reply = try await jsonRequest("/api/files/manifest", ["root": folder])
        guard let json = try JSONSerialization.jsonObject(with: reply) as? [String: Any] else {
            throw ConnectionError.message("Invalid project manifest.")
        }
        if json["files"] is [String: Any], (json["files"] as? [String: Any])?["tooBig"] != nil { throw ConnectionError.message("The copy on your server is too big to compare.") }
        guard let remote = json["files"] as? [String: [Int]], remote.values.allSatisfy({ $0.count == 2 }) else {
            throw ConnectionError.message("Invalid project file list.")
        }
        if local.isEmpty && json["exists"] as? Bool == false {
            _ = try await jsonRequest("/api/files/prepare", ["root": folder])
        }
        var up: [String] = [], down: [String] = []
        for (path, info) in local { if let r = remote[path] { if info[0] > r[0] + 2 { up.append(path) } } else { up.append(path) } }
        for (path, info) in remote where !ProjectMirror.isExcluded(path) { if let l = local[path] { if info[0] > l[0] + 2 { down.append(path) } } else { down.append(path) } }
        up.sort(); down.sort()
        // Send in chunks of about 30 MB.
        var chunk: [String] = [], chunkBytes = 0
        func flush() async throws {
            guard !chunk.isEmpty else { return }
            let data = try await Task.detached { try ProjectMirror.pack(folder, chunk) }.value
            _ = try await rawRequest("/api/files/put?root=" + ProjectMirror.encodedRoot(folder), body: data, contentType: "application/x-tar")
            chunk = []; chunkBytes = 0
        }
        for path in up {
            chunk.append(path); chunkBytes += local[path]?[1] ?? 0
            if chunkBytes > 30_000_000 || chunk.count >= 1500 { try await flush() }
        }
        try await flush()
        // Bring back files that are newer or new on your server.
        for start in stride(from: 0, to: down.count, by: 400) {
            let part = Array(down[start..<min(start + 400, down.count)])
            let data = try await jsonRequest("/api/files/get", ["root": folder, "paths": part])
            try await Task.detached { try ProjectMirror.unpack(data, into: folder) }.value
        }
        return (up.count, down.count)
    }

    /// Folders the chats work in, newest first (chats from the last 30 days).
    var mirrorCandidates: [String] {
        let cutoff = Date().addingTimeInterval(-30 * 86_400)
        var seen = Set<String>(), out: [String] = []
        let preferred = mirrorPriority + [folder] + liveProjects.compactMap(\.folder)
        for path in preferred where seen.insert(path).inserted && ProjectMirror.eligible(path) {
            out.append(path)
        }
        for s in sessions.sorted(by: { ($0.messages.last?.created ?? $0.created) > ($1.messages.last?.created ?? $1.created) })
        where s.incognito != true && !s.messages.isEmpty && (s.messages.last?.created ?? s.created) > cutoff {
            if seen.insert(s.folder).inserted, ProjectMirror.eligible(s.folder) { out.append(s.folder) }
        }
        return out
    }

    /// Mirrors folders that are due (each at most every 5 minutes), a few per call so it stays gentle.
    @MainActor func mirrorDue(limit: Int = 4) async {
        guard mirrorEnabled, syncConfigured, !mirrorBusy else { return }
        mirrorBusy = true
        defer {
            mirrorBusy = false
            if mirrorRequested { mirrorRequested = false; Task { @MainActor [weak self] in await self?.mirrorDue() } }
        }
        var done = 0, sent = 0, received = 0, problem: String?
        let candidates = mirrorCandidates
        mirrorPriority.removeAll()
        for folder in candidates {
            if let last = mirrorLast[folder], Date().timeIntervalSince(last) < 300 { continue }
            if sessions.contains(where: { $0.folder == folder && $0.working }) { continue } // files are changing
            if done >= limit { break }
            do { let r = try await mirrorFolder(folder); sent += r.sent; received += r.received; mirrorLast[folder] = Date() }
            catch { problem = error.localizedDescription; mirrorLast[folder] = nil }
            done += 1
        }
        guard done > 0 else { return }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        mirrorStatus = problem ?? "Projects checked at \(f.string(from: Date())): sent \(sent) files, received \(received)."
    }

    /// Called when a reply ends so the folder is copied right away.
    @MainActor func mirrorSoon(_ folder: String) {
        guard syncAllowed, mirrorEnabled, ProjectMirror.eligible(folder) else { return }
        mirrorLast[folder] = nil
        mirrorPriority.removeAll { $0 == folder }
        mirrorPriority.insert(folder, at: 0)
        if mirrorBusy { mirrorRequested = true; return }
        Task { @MainActor [weak self] in await self?.mirrorDue() }
    }
}
