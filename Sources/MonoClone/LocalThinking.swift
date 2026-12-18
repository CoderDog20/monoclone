import SwiftUI

/// Turning thinking off for local models. What works depends on the model (measured 2026-12-07).
enum LocalThinking {
    static let key = "ollama.think"
    enum Switch: Equatable {
        case parameter   // Ollama's own think:false (gemma4, qwen3.5, TwIL)
        case words       // the first Qwen3 ones want "/no_think" in the message
        case fixed       // ignores both
    }
    static func style(_ id: String) -> Switch {
        let name = RemoteOllama.plain(id).lowercased()
        if name == "qwen3:4b" { return .fixed }   // tested: it only moves its reasoning into the answer
        if name.range(of: #"qwen3(?![.\d])"#, options: .regularExpression) != nil, !name.contains("coder") { return .words }
        return .parameter
    }
    /// Applies "thinking off" to an /api/chat body.
    static func off(_ body: inout [String: Any], model: String) {
        switch style(model) {
        case .parameter: body["think"] = false
        case .words:
            var messages = body["messages"] as? [[String: Any]] ?? []
            if let i = messages.lastIndex(where: { $0["role"] as? String == "user" }), let text = messages[i]["content"] as? String {
                messages[i]["content"] = text + " /no_think"; body["messages"] = messages
            }
        case .fixed: break
        }
    }
}

/// Some models write their reasoning into the answer between <think> tags. This moves a leading block
/// to the thinking side, even when the tags arrive split across pieces.
struct ThinkSplitter {
    private enum Place { case start, thinking, answer }
    private var place = Place.start
    private var held = ""

    mutating func feed(_ piece: String) -> (answer: String, thinking: String) {
        held += piece
        var answer = "", thinking = ""
        if place == .start {
            let lead = held.drop { $0.isWhitespace }
            if lead.hasPrefix("<think>") { held = String(lead.dropFirst(7)); place = .thinking }
            else if "<think>".hasPrefix(String(lead)) { return ("", "") }   // could still become the tag
            else { place = .answer }
        }
        if place == .thinking {
            if let end = held.range(of: "</think>") {
                thinking = String(held[..<end.lowerBound]); held = String(held[end.upperBound...]); place = .answer
                held = String(held.drop { $0.isWhitespace })
            } else {
                // Keep back anything that could be the start of the closing tag.
                let keep = (1..<8).reversed().first { held.hasSuffix(String("</think>".prefix($0))) } ?? 0
                thinking = String(held.dropLast(keep)); held = String(held.suffix(keep))
                return ("", thinking.allSatisfy(\.isWhitespace) ? "" : thinking)
            }
        }
        answer = held; held = ""
        return (answer, thinking.allSatisfy(\.isWhitespace) ? "" : thinking)
    }
}

/// The composer's switch, shown for local models.
struct ThinkingToggle: View {
    let model: String
    @AppStorage(LocalThinking.key) private var think = false
    var body: some View {
        let fixed = LocalThinking.style(model) == .fixed
        Button { think.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "brain").font(.system(size: 11))
                Text(fixed ? "Always thinks" : think ? "Thinking on" : "Thinking off").font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(fixed ? T.faint : think ? T.text : T.dim)
            .padding(.horizontal, 8).frame(height: 27).background(RoundedRectangle(cornerRadius: 6).fill(think && !fixed ? T.accent.opacity(0.22) : T.raised))
        }
        .buttonStyle(.plain).disabled(fixed)
        .help(fixed ? "This model cannot stop thinking. Pick another for quick answers." : think ? "It reasons before answering. Click to answer right away." : "It answers right away. Click to let it reason first.")
    }
}
