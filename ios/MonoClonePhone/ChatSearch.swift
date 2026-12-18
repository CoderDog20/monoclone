import Foundation

/// Finds words said inside a chat, so search is not limited to titles.
enum ChatSearch {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// The best message holding every word of the query (what you said beats what the model said, the whole
    /// phrase beats separate words), with about 90 characters around the match. nil when no message matches.
    static func snippet(in chat: Chat, for query: String) -> (speaker: String, text: String, id: String)? {
        let terms = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !terms.isEmpty else { return nil }
        let phrase = terms.joined(separator: " ")
        var best: (score: Int, speaker: String, text: String, id: String)?
        for m in chat.messages {
            let text = m.text.replacingOccurrences(of: #"!\[[^\]]*\]\(mc-image:[^)]*\)"#, with: "[picture]", options: .regularExpression)
            let whole = text.range(of: phrase, options: options) != nil
            guard whole || terms.allSatisfy({ text.range(of: $0, options: options) != nil }) else { continue }
            let score = (whole ? 2 : 0) + (m.isUser ? 1 : 0)
            if best == nil || score > best!.score { best = (score, m.isUser ? "You" : "Reply", around(text, whole ? phrase : terms[0]), m.id) }
            if score == 3 { break }
        }
        return best.map { ($0.speaker, $0.text, $0.id) }
    }

    static func around(_ text: String, _ needle: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard let r = flat.range(of: needle, options: options) else { return String(flat.prefix(90)) }
        let start = flat.index(r.lowerBound, offsetBy: -30, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(r.upperBound, offsetBy: 60, limitedBy: flat.endIndex) ?? flat.endIndex
        return (start > flat.startIndex ? "…" : "") + flat[start..<end].trimmingCharacters(in: .whitespaces) + (end < flat.endIndex ? "…" : "")
    }
}
