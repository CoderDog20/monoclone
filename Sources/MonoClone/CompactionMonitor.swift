import Foundation

/// Observe local rollout boundaries because codex exec omits them from its JSON stream.
final class CompactionMonitor {
    private var handle: FileHandle?
    private var pending = Data()
    private var lastCheck = Date.distantPast
    private let since: Date
    private let codexHome: URL
    private var capability: String?
    private var hostPolicy: String?
    init(since: Date, home: URL = FileManager.default.homeDirectoryForCurrentUser, codexHome: String? = nil) {
        self.since = since
        self.codexHome = codexHome.map { URL(fileURLWithPath: $0) } ?? home.appendingPathComponent(".codex")
    }
    func takeCapability() -> String? {
        defer { capability = nil }
        return capability
    }
    deinit { try? handle?.close() }

    func poll(thread: String, force: Bool = false) -> [AgentActivity] {
        guard !thread.isEmpty, !thread.contains("/"), !thread.contains(".."), force || Date().timeIntervalSince(lastCheck) > 0.5 else { return [] }
        lastCheck = Date()
        if handle == nil, let files = FileManager.default.enumerator(at: codexHome.appendingPathComponent("sessions"), includingPropertiesForKeys: nil) {
            for case let file as URL in files where file.lastPathComponent.hasSuffix(thread + ".jsonl") {
                handle = try? FileHandle(forReadingFrom: file); break
            }
        }
        guard let handle, let chunk = try? handle.readToEnd() else { return [] }
        pending.append(chunk)
        var found: [AgentActivity] = []
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        while let newline = pending.firstIndex(of: 10) {
            let line = pending.subdata(in: 0..<newline); pending.removeSubrange(0...newline)
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let stamp = json["timestamp"] as? String, let date = formatter.date(from: stamp), date.timeIntervalSince(since) >= -0.001 else { continue }
            if json["type"] as? String == "turn_context", let payload = json["payload"] as? [String: Any] {
                hostPolicy = RunnerCapability.codex(payload)
                capability = hostPolicy
            } else if json["type"] as? String == "response_item", let payload = json["payload"] as? [String: Any],
                      RunnerCapability.approvalFailed(payload) {
                capability = hostPolicy.map { $0 + ". Approval request failed." } ?? RunnerCapability.approvalFailure
            }
            guard json["type"] as? String == "compacted" else { continue }
            found.append(AgentActivity(id: UUID().uuidString, title: "Context compacted", detail: "Codex rebuilt the context with the system instructions.", status: "completed"))
        }
        return found
    }
}
