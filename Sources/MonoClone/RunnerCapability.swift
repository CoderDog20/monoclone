import Foundation

enum RunnerCapability {
    static let webRestriction = "Edits only · web search disables commands"
    static let approvalFailure = "Host restricted · runner could not request approval"

    static func approvalFailed(_ payload: [String: Any]) -> Bool {
        guard let type = payload["type"] as? String, ["custom_tool_call_output", "function_call_output"].contains(type) else { return false }
        let chunks = (payload["output"] as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? [payload["output"] as? String ?? ""]
        return chunks.contains { $0.contains("CreateProcess") && $0.contains("Rejected(") && $0.contains("approval request failed") }
    }

    static func codex(_ context: [String: Any]) -> String? {
        guard let profile = context["permission_profile"] as? [String: Any],
              profile["type"] as? String == "managed" else { return nil }
        let sandbox = (context["sandbox_policy"] as? [String: Any])?["type"] as? String
        switch sandbox {
        case "read-only": return "Read-only · managed Codex host blocks writes and limits commands"
        case "workspace-write": return "Workspace write · managed Codex host limits execution"
        case "danger-full-access": return "Host restricted · Codex reports additional managed permissions"
        default: return "Host restricted · Codex uses a managed permission profile"
        }
    }

    static func diagnostic(_ line: String) -> String? {
        // Inspect runner-produced errors, not arbitrary assistant text or successful command output.
        var diagnostic = line
        if line.first == "{" {
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] else { return nil }
            let type = json["type"] as? String
            if type == "item.completed", let item = json["item"] as? [String: Any],
               item["type"] as? String == "command_execution", (item["exit_code"] as? Int ?? 0) != 0 {
                diagnostic = item["aggregated_output"] as? String ?? ""
            } else if type == "error" || type == "turn.failed" {
                diagnostic = json["message"] as? String ?? (json["error"] as? [String: Any])?["message"] as? String ?? ""
            } else { return nil }
        }
        let lower = diagnostic.lowercased()
        if lower.contains("approval request failed") { return approvalFailure }
        if lower.contains("read-only file system") { return "Read-only · the runner reported a read-only filesystem" }
        if lower.contains("sandbox") && (lower.contains("denied") || lower.contains("not allowed") || lower.contains("requirements")) {
            return "Host restricted · runner sandbox rejected an action"
        }
        return nil
    }

    static func isHostDenial(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain && [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError, NSFileReadNoPermissionError].contains(e.code) { return true }
        if e.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM), Int(EROFS)].contains(e.code) { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? NSError).map { isHostDenial($0) } ?? false
    }
}
