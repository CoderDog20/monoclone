import Foundation

/// Any JSON value, so fields this app does not know about survive a decode and encode unchanged.
enum JSONValue: Codable, Equatable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

private struct AnyKey: CodingKey {
    var stringValue: String; var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// A project is one lead chat (same JSON as the Mac and the server). Times are milliseconds.
/// Fields this app does not know about are kept in `extra` and written back.
struct Project: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString.lowercased()
    var name: String
    var instructions: String = ""
    var folder: String? = nil
    /// The lead chat's id (lowercase). A project without one is ignored.
    var leadChat: String? = nil
    var created: Int = Project.nowMs
    var updated: Int = Project.nowMs
    var deleted: Bool? = nil
    var extra: [String: JSONValue] = [:]
    static var nowMs: Int { Int(Date().timeIntervalSince1970 * 1000) }
    init(id: String = UUID().uuidString.lowercased(), name: String, instructions: String = "", folder: String? = nil, leadChat: String? = nil) {
        self.id = id; self.name = name; self.instructions = instructions; self.folder = folder; self.leadChat = leadChat
    }
    private static let known: Set<String> = ["id", "name", "instructions", "folder", "leadChat", "created", "updated", "deleted"]
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: AnyKey.self)
        id = try c.decode(String.self, forKey: AnyKey("id")); name = try c.decode(String.self, forKey: AnyKey("name"))
        instructions = (try? c.decode(String.self, forKey: AnyKey("instructions"))) ?? ""
        folder = try? c.decode(String.self, forKey: AnyKey("folder")); leadChat = try? c.decode(String.self, forKey: AnyKey("leadChat"))
        created = (try? c.decode(Int.self, forKey: AnyKey("created"))) ?? 0; updated = (try? c.decode(Int.self, forKey: AnyKey("updated"))) ?? 0
        deleted = try? c.decode(Bool.self, forKey: AnyKey("deleted"))
        for k in c.allKeys where !Self.known.contains(k.stringValue) { extra[k.stringValue] = try? c.decode(JSONValue.self, forKey: k) }
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: AnyKey.self)
        for (k, v) in extra where !Self.known.contains(k) { try c.encode(v, forKey: AnyKey(k)) }
        try c.encode(id, forKey: AnyKey("id")); try c.encode(name, forKey: AnyKey("name")); try c.encode(instructions, forKey: AnyKey("instructions"))
        try c.encodeIfPresent(folder, forKey: AnyKey("folder")); try c.encodeIfPresent(leadChat, forKey: AnyKey("leadChat"))
        try c.encode(created, forKey: AnyKey("created")); try c.encode(updated, forKey: AnyKey("updated"))
        try c.encodeIfPresent(deleted, forKey: AnyKey("deleted"))
    }
}

/// Pure rules for projects and lead chats, kept free of the app's types so the checks in ios/tests can run them.
enum ProjectRules {
    static func live(_ projects: [Project]) -> [Project] { projects.filter { $0.deleted != true && $0.leadChat != nil } }
    /// "Project N", N = live projects + 1.
    static func nextName(_ projects: [Project]) -> String { "Project \(projects.filter { $0.deleted != true }.count + 1)" }
    /// A lead chat is the chat whose lowercase id is the project's leadChat and whose projectId is that project.
    static func isLead(chatID: String, projectId: String?, in projects: [Project]) -> Bool {
        guard let projectId else { return false }
        return live(projects).contains { $0.id == projectId && $0.leadChat == chatID.lowercased() }
    }
    static func project(forLead chatID: String, projectId: String?, in projects: [Project]) -> Project? {
        guard let projectId else { return nil }
        return live(projects).first { $0.id == projectId && $0.leadChat == chatID.lowercased() }
    }
    /// Chat ids to hide from the ordinary recents list.
    static func leadIDs(_ projects: [Project]) -> Set<String> { Set(live(projects).compactMap(\.leadChat)) }
}

/// One worker agent a lead chat has started (server session JSON `workers`).
struct Worker: Decodable, Identifiable, Equatable {
    var id: String
    var name: String
    var worker: String
    var state: String
    var started: Int
    var action: String
    var brief: String
    var output: String
    /// When the server recorded the end, if it says so. Otherwise the phone only knows when it first saw the worker stopped.
    var ended: Int? = nil
    var isActive: Bool { state == "queued" || state == "running" }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: AnyKey.self)
        func str(_ k: String) -> String { (try? c.decode(String.self, forKey: AnyKey(k))) ?? "" }
        id = str("id"); name = str("name"); worker = str("worker"); state = str("state").isEmpty ? "queued" : str("state")
        started = (try? c.decode(Int.self, forKey: AnyKey("started"))) ?? Int((try? c.decode(Double.self, forKey: AnyKey("started"))) ?? 0)
        action = str("action"); brief = str("brief"); output = str("output")
        for key in ["ended", "finished", "completed"] where ended == nil { ended = try? c.decode(Int.self, forKey: AnyKey(key)) }
    }
    init(id: String, name: String = "", worker: String = "", state: String = "queued", started: Int = 0, action: String = "", brief: String = "", output: String = "") {
        self.id = id; self.name = name; self.worker = worker; self.state = state; self.started = started; self.action = action; self.brief = brief; self.output = output
    }
    /// Reads `workers` from a session's JSON. Missing, wrong type or unreadable entries give no strip.
    static func decodeList(from session: Data) -> [Worker] {
        guard let obj = try? JSONSerialization.jsonObject(with: session) as? [String: Any], let arr = obj["workers"] as? [Any],
              let data = try? JSONSerialization.data(withJSONObject: arr.filter { $0 is [String: Any] }),
              let list = try? JSONDecoder().decode([Worker].self, from: data) else { return [] }
        return list.filter { !$0.id.isEmpty }
    }
    /// mm:ss; a finished worker keeps counting only if no end is known, so pass `now`.
    static func clock(started: Int, now: Int) -> String {
        guard started > 0 else { return "00:00" }
        let s = max(0, (now - started) / 1000)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
