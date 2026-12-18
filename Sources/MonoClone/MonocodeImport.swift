import Foundation
import SQLite3

/// One-time port of chats from Monocode Native. It copies Monocode's database to a temporary
/// folder and reads the copy, so Monocode's own files are never opened for writing.
/// Only text messages and tool steps are carried over; Monocode's reasoning and notices are not.
enum MonocodeImport {
    static var databaseURL: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/com.monocode.desktop/monocode.db")
    }

    static func available(at url: URL = databaseURL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    /// Sessions with at least one user message, oldest first. Throws if the database cannot be read.
    static func read(from url: URL = databaseURL) throws -> [Session] {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("monoclone-import-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: url.path + suffix)
            if fm.fileExists(atPath: source.path) { try fm.copyItem(at: source, to: temp.appendingPathComponent("monocode.db" + suffix)) }
        }
        var db: OpaquePointer?
        guard sqlite3_open_v2(temp.appendingPathComponent("monocode.db").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            throw ConnectionError.message("Could not open the Monocode database.")
        }
        defer { sqlite3_close(db) }
        let sql = "select id, cwd, harness, model, title, blocks_json, created_at, archived, provider_account_id from sessions where has_user_message = 1 order by created_at"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ConnectionError.message("The Monocode database has an unexpected layout.")
        }
        defer { sqlite3_finalize(statement) }
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }

        var sessions: [Session] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let row = Row(id: text(0), cwd: text(1), harness: text(2), model: text(3), title: text(4), blocks: text(5),
                          createdMs: sqlite3_column_int64(statement, 6), archived: sqlite3_column_int(statement, 7) != 0, account: text(8))
            if let session = convert(row) { sessions.append(session) }
        }
        return sessions
    }

    struct Row { var id, cwd, harness, model, title, blocks: String; var createdMs: Int64; var archived: Bool; var account: String }

    static func convert(_ row: Row) -> Session? {
        guard let data = row.blocks.data(using: .utf8), let blocks = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        let provider: Provider = row.harness == "claude" ? .claude : .codex
        let modelID = row.model.components(separatedBy: ":").last ?? row.model
        var modelName = modelID
        var messages: [Message] = []
        var pending: [AgentActivity] = []

        for block in blocks {
            let role = block["role"] as? String ?? ""
            let text = block["text"] as? String ?? ""
            let sent = milliseconds(block["sentAt"] ?? block["startedAt"]).map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? Date(timeIntervalSince1970: Double(row.createdMs) / 1000)
            switch role {
            case "user":
                if block["internal"] as? Bool == true { continue }
                if let turn = block["turnModel"] as? [String: Any], let name = turn["name"] as? String, !name.isEmpty { modelName = name }
                messages.append(Message(role: .user, text: text, done: true, created: sent))
            case "assistant":
                var message = Message(role: .agent, text: text, done: true, created: sent)
                if !pending.isEmpty { message.activities = pending; pending = [] }
                messages.append(message)
            case "tool":
                guard pending.count < 60 else { continue }
                let tool = block["tool"] as? [String: Any]
                let native = tool?["nativeName"] as? String ?? "tool"
                pending.append(AgentActivity(id: "import-" + (block["id"] as? String ?? UUID().uuidString), title: toolTitle(native),
                                             detail: String(text.prefix(1200)), status: "completed"))
            default: continue
            }
        }
        // Tool steps after the last reply still belong to the conversation.
        if !pending.isEmpty { messages.append(Message(role: .agent, text: "", done: true, created: messages.last?.created ?? Date(), activities: pending)) }
        guard messages.contains(where: { $0.role == .user }) else { return nil }

        let model: ModelOption
        if provider == .claude {
            let id = modelID == "default" ? "sonnet" : modelID
            model = ModelOption(id: id, name: "Claude " + id.prefix(1).uppercased() + id.dropFirst(), provider: .claude)
        } else {
            model = ModelOption(id: modelID, name: modelName, provider: .codex)
        }
        var session = Session(title: row.title, project: URL(fileURLWithPath: row.cwd).lastPathComponent, folder: row.cwd, model: model)
        session.id = stableUUID(row.id)
        session.created = Date(timeIntervalSince1970: Double(row.createdMs) / 1000)
        session.messages = messages
        let claudeAccounts = ProviderRegistry.accounts.filter { $0.kind == .claude }
        let otherAccount = claudeAccounts.count > 1 ? claudeAccounts[1].id : claudeAccounts.first?.id
        session.accountID = provider == .claude ? (row.account == "default" || row.account.isEmpty ? claudeAccounts.first?.id ?? "existing" : otherAccount ?? "existing") : nil
        // Automated heartbeat chats are kept but hidden in the archive.
        session.archived = (row.archived || row.title.contains("Heartbeat")) ? true : nil
        session.importedFrom = "monocode:" + row.id
        return session
    }

    static func toolTitle(_ native: String) -> String {
        switch native {
        case "commandExecution", "Bash": return "Ran command"
        case "fileChange", "Edit", "Write", "MultiEdit": return "Changed files"
        case "Read": return "Read file"
        case "Grep", "Glob", "LS": return "Searched the project"
        default: return native
        }
    }

    static func milliseconds(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let string = value as? String { return Int64(string) }
        return nil
    }

    /// Monocode ids are 32-character hex strings; this gives each a stable UUID so a second
    /// import recognises (and skips) chats it already brought over.
    static func stableUUID(_ id: String) -> UUID {
        let hex = id.filter(\.isHexDigit)
        guard hex.count >= 32 else { return UUID() }
        let h = Array(hex.prefix(32))
        let s = String(h[0..<8]) + "-" + String(h[8..<12]) + "-" + String(h[12..<16]) + "-" + String(h[16..<20]) + "-" + String(h[20..<32])
        return UUID(uuidString: s) ?? UUID()
    }
}
