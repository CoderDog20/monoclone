import Foundation

struct Prompts: Codable, Equatable {
    var subscription = ""; var local = ""; var cloud = ""
    init(subscription: String = "", local: String = "", cloud: String = "") { self.subscription = subscription; self.local = local; self.cloud = cloud }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subscription = try c.decodeIfPresent(String.self, forKey: .subscription) ?? c.decodeIfPresent(String.self, forKey: .cloud) ?? ""
        local = try c.decodeIfPresent(String.self, forKey: .local) ?? ""
        cloud = subscription
    }
    enum CodingKeys: String, CodingKey { case subscription, local, cloud }
}
/// Elapsed time stays readable after the first minute.
enum ElapsedTime {
    static func text(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        return total < 60 ? "\(total)s" : "\(total / 60)m \(total % 60)s"
    }
}

/// In-memory only. The caller excludes private, archived and unsent chats.
struct ChatHistory {
    private var ids: [String] = []
    private var index = -1

    mutating func visit(_ id: String) {
        guard index < 0 || ids[index] != id else { return }
        ids = Array(ids.prefix(index + 1).suffix(99))
        ids.append(id)
        index = ids.count - 1
    }

    func target(_ step: Int, eligible: (String) -> Bool) -> Int? {
        guard step == 1 || step == -1 else { return nil }
        var next = index + step
        while ids.indices.contains(next) {
            if ids[next] != ids[index], eligible(ids[next]) { return next }
            next += step
        }
        return nil
    }

    mutating func move(to position: Int) -> String {
        index = position
        return ids[position]
    }
}
