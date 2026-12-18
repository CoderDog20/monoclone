import Foundation

/// Soft limits on how long a local model may think and how long its answer may be (0 = no limit).
/// A model cannot be hurt, so "punishing" it means acting on the stream. There is no hard ceiling: up to the
/// limit nothing happens, and past it the pressure to stop grows with every extra token (see `pressure`).
/// When the pressure beats this turn's `luck`, the thinking is closed and the model must answer, or the
/// answer is ended. Same rule in server.py.
struct ReplyBudget: Equatable {
    var thinking = 0
    var answer = 0
    /// How much pressure this turn can take before it gives way. Drawn fresh for every turn from an
    /// exponential curve, so the cut-off point is never a fixed number the model could sit just under.
    var luck = -log(1 - Double.random(in: 0..<1))

    static let defaultThinking = 1000
    static let defaultAnswer = 700

    /// What Settings holds right now.
    static func current(_ defaults: UserDefaults = .standard) -> ReplyBudget {
        ReplyBudget(thinking: defaults.object(forKey: Pref.thinkBudget) as? Int ?? defaultThinking,
                    answer: defaults.object(forKey: Pref.answerLimit) as? Int ?? defaultAnswer)
    }

    /// About four characters to a token. Close enough to judge a limit, and it does not depend on how the text arrived in pieces.
    static func tokens(_ text: String) -> Int { (text.utf8.count + 3) / 4 }

    /// Total pressure after `used` tokens against a soft `limit`: zero up to the limit, then (2/3)(over/limit)^3.
    /// That is 0.67 one limit past it (about a 49% chance it has already been stopped), 5.3 two limits past it (certain).
    static func pressure(used: Int, limit: Int) -> Double {
        guard limit > 0, used > limit else { return 0 }
        let over = Double(used - limit) / Double(limit)
        return 2.0 / 3.0 * over * over * over
    }

    func thinkingOver(_ thought: String) -> Bool { Self.pressure(used: Self.tokens(thought), limit: thinking) > luck }
    func answerOver(_ text: String) -> Bool { Self.pressure(used: Self.tokens(text), limit: answer) > luck }

    /// A soft nudge in the system prompt, so the model aims under the limit before it is cut off.
    var lengthHint: String { answer > 0 ? " Aim to keep every reply under about \(answer * 3 / 4) words; the longer it runs past that, the more likely it is to be cut off." : "" }

    static func cutNote(_ answer: Int) -> String {
        "\n\n[Cut off: the reply ran well past the length limit of about \(answer) tokens. Ask for the rest if you want it.]"
    }
}

/// Budget forcing for models that cannot turn thinking off (qwen3:4b): stop their thinking, write
/// "answer now" for them, close the <think> block and let them continue with the answer.
enum ForcedAnswer {
    static let nudge = "I have thought long enough. I must give the final answer now, briefly."

    /// A ChatML prompt (Qwen's format) that ends inside a closed thinking block.
    static func prompt(messages: [[String: Any]], thought: String) -> String {
        var out = ""
        for m in messages {
            guard let role = m["role"] as? String, let text = m["content"] as? String, role != "tool", !text.isEmpty else { continue }
            out += "<|im_start|>\(role)\n\(text)<|im_end|>\n"
        }
        return out + "<|im_start|>assistant\n<think>\n" + thought.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + nudge + "\n</think>\n\n"
    }

    /// Models whose template is ChatML, so the raw prompt above is right for them.
    static func canForce(_ model: String) -> Bool { RemoteOllama.plain(model).lowercased().contains("qwen") }
}
