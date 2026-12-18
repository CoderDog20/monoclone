import Foundation

/// Search over chats by title, folder, project name and the words said inside them.
enum SessionSearch {
    struct Hit: Identifiable {
        let session: Session
        /// A short piece of the message that matched, when the title did not already explain the match.
        let snippet: String?
        /// "You" or "Reply", for the snippet.
        let speaker: String?
        var messageID: UUID? = nil
        var id: UUID { session.id }
    }

    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func words(_ query: String) -> [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    private static func contains(_ text: String, _ needle: String) -> Bool {
        text.range(of: needle, options: options) != nil
    }

    /// Chats that match every word of the query, titles first, then chats where the words appear in a message.
    /// Newer chats come first inside each group. An empty query lists the newest chats.
    static func hits(_ sessions: [Session], query: String, projectName: (Session) -> String? = { _ in nil }, limit: Int = 12) -> [Hit] {
        let live = sessions.filter { !$0.messages.isEmpty && $0.side != true }.sorted { $0.touched > $1.touched }
        let terms = words(query)
        guard !terms.isEmpty else { return live.prefix(limit).map { Hit(session: $0, snippet: nil, speaker: nil) } }
        let phrase = terms.joined(separator: " ")
        var byTitle: [Hit] = [], byText: [Hit] = []
        for s in live {
            let head = [s.title, s.folder, projectName(s) ?? ""].joined(separator: " ")
            if terms.allSatisfy({ contains(head, $0) }) { byTitle.append(Hit(session: s, snippet: nil, speaker: nil)); continue }
            if let found = messageMatch(s, terms: terms, phrase: phrase) { byText.append(found) }
        }
        return Array((byTitle + byText).prefix(limit))
    }

    /// The best message for the query: one holding the whole phrase beats one that only holds all the words,
    /// and what you said beats what the model said.
    private static func messageMatch(_ s: Session, terms: [String], phrase: String) -> Hit? {
        var best: (score: Int, hit: Hit)?
        for m in s.messages {
            let text = ChatImages.plain(m.text)
            let whole = contains(text, phrase)
            guard whole || terms.allSatisfy({ contains(text, $0) }) else { continue }
            let score = (whole ? 2 : 0) + (m.role == .user ? 1 : 0)
            if best == nil || score > best!.score {
                let anchor = whole ? phrase : terms[0]
                best = (score, Hit(session: s, snippet: snippet(text, around: anchor), speaker: m.role == .user ? "You" : "Reply", messageID: m.id))
            }
            if score == 3 { break }
        }
        return best?.hit
    }

    /// About 90 characters around the first match, on one line.
    static func snippet(_ text: String, around needle: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "  ", with: " ")
        guard let r = flat.range(of: needle, options: options) else { return String(flat.prefix(90)) }
        let start = flat.index(r.lowerBound, offsetBy: -30, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(r.upperBound, offsetBy: 60, limitedBy: flat.endIndex) ?? flat.endIndex
        return (start > flat.startIndex ? "…" : "") + flat[start..<end].trimmingCharacters(in: .whitespaces) + (end < flat.endIndex ? "…" : "")
    }
}
