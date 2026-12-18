import AppKit

/// What local and cloud models may do beyond reading and writing files, by permission level.
/// Auto can open things; only Full access can run commands.
enum AgentActions {
    static func asksBeforeWriting(_ permission: Permission) -> Bool { permission == .supervised }
    static func canOpen(_ permission: Permission) -> Bool { permission == .auto || permission == .full }
    static func canRun(_ permission: Permission) -> Bool { permission == .full }

    /// Replaced by tests, which must not open windows.
    static var opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }

    static func tools(_ permission: Permission) -> [[String: Any]] {
        func tool(_ name: String, _ description: String, _ field: String) -> [String: Any] {
            ["type": "function", "function": ["name": name, "description": description,
                "parameters": ["type": "object", "properties": [field: ["type": "string"]], "required": [field]]]]
        }
        var out = ProjectFiles.tools
        if permission == .readOnly {
            out.removeAll { item in
                let name = (item["function"] as? [String: Any])?["name"] as? String
                return name == "edit_file" || name == "write_file"
            }
        }
        if canOpen(permission) {
            out.append(tool("open", "Open a project file (web page, image, PDF or text) or a web address on the user's Mac, for example to show them a page you made.", "target"))
        }
        if canRun(permission) {
            out.append(tool("run_command", "Run a zsh command in the project folder on the user's Mac and get its output. 120 second limit.", "command"))
        }
        return out
    }

    static func writing(_ permission: Permission) -> String {
        asksBeforeWriting(permission) ? "The user reviews each file before it is saved. "
            : permission == .readOnly ? "Permissions are read-only, so you cannot change files. " : "Files you write are saved directly, with a backup of what was there. "
    }
    static func instructions(_ permission: Permission) -> String {
        var text = writing(permission)
        if canRun(permission) { text += "You can run commands with run_command and show things with open. Do it yourself instead of asking the user to. " }
        else if canOpen(permission) { text += "You can show pages and files with open: do that instead of asking the user to. There is no run_command tool right now, so do not try to call it; if a command is needed, say it needs the Full access permission. " }
        else { text += "You cannot open things or run commands at this permission level. If asked, say to switch permissions to Auto (open) or Full access (commands). " }
        return text
    }

    /// Only things that display: never apps, scripts or anything that would execute.
    private static let openable: Set<String> = ["html", "htm", "svg", "png", "jpg", "jpeg", "gif", "webp", "pdf", "txt", "md", "json", "csv", "css"]

    static func open(_ target: String, root: String, permission: Permission) throws -> String {
        guard canOpen(permission) else { throw ConnectionError.message("Opening things needs the Auto or Full access permission.") }
        if let url = URL(string: target), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            // A web address can carry data out in its text, so outside this Mac it needs Full access.
            guard permission == .full || ["localhost", "127.0.0.1"].contains(url.host ?? "") else {
                throw ConnectionError.message("Opening web addresses needs Full access.")
            }
            guard opener(url) else { throw ConnectionError.message("Could not open that address.") }
            return "Opened " + target
        }
        let file = try ProjectFiles.resolve(target, root: root)
        guard openable.contains(file.pathExtension.lowercased()) else { throw ConnectionError.message("That kind of file is not opened from here.") }
        guard FileManager.default.fileExists(atPath: file.path) else { throw ConnectionError.message("No such file.") }
        guard opener(file) else { throw ConnectionError.message("Could not open the file.") }
        return "Opened " + target
    }

    static func run(_ command: String, root: String) async throws -> String {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("monoclone-command-" + UUID().uuidString)
        FileManager.default.createFile(atPath: output.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        process.environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !["KEY", "TOKEN", "SECRET", "PASSWORD"].contains { key.uppercased().contains($0) }
        }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = handle; process.standardError = handle
        try process.run()
        // Stop and the time limit both end the command and what it started.
        func end() {
            let children = Process(); children.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            children.arguments = ["-P", String(process.processIdentifier)]; try? children.run(); children.waitUntilExit()
            process.terminate()
        }
        let deadline = Date().addingTimeInterval(120)
        var timedOut = false
        while process.isRunning {
            if Task.isCancelled { end(); throw CancellationError() }
            if Date() > deadline { timedOut = true; end(); break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        process.waitUntilExit()
        let text = String(decoding: (try? Data(contentsOf: output)) ?? Data(), as: UTF8.self)
        let tail = text.count > 20_000 ? "…" + String(text.suffix(20_000)) : text
        return (timedOut ? "Stopped after 120 seconds.\n" : "Exit code \(process.terminationStatus).\n") + tail
    }

    /// Copies a file that is about to be replaced, away from the project so it does not clutter it.
    static var backupFolder = URL(fileURLWithPath: NSHomeDirectory() + "/.monoclone/backups")
    static func backUp(_ file: URL) throws {
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let formatter = DateFormatter(); formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = formatter.string(from: Date()) + "-" + UUID().uuidString.prefix(6) + "-" + file.lastPathComponent
        try FileManager.default.copyItem(at: file, to: backupFolder.appendingPathComponent(name))
    }
}
