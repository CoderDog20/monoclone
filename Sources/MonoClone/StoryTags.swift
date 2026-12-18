import Foundation

/// Keeps confidence tags such as [confirmed] out of stories written by local models. The system prompt may ask for
/// a tag on every claim; in fiction that only gets in the way. Same rules as server/extras.py.
enum StoryTags {
    static let note = "The user is asking for fiction. Write only the story itself, as plain prose. Do not add bracketed tags such as "
        + "[confirmed], [likely], [speculation], [unverified] or [fictional], no labels, no placeholders in square brackets and no notes "
        + "about accuracy. This replaces any earlier instruction to tag claims."
    private static let fiction = #"(?i)\b(story|stories|storytime|tale|fiction|fictional|fictonal|role-?play|rp|fanfic(tion)?|poem|screenplay|once upon a time)\b"#
    private static let tag = try! NSRegularExpression(pattern: #"[ \t]?\*{0,2}\[\s*(confirmed|likely|speculation|speculative|unverified|fiction|fictional|fictonal)\s*\]\*{0,2}[ \t]?"#, options: .caseInsensitive)

    /// True when the newest message asks for fiction, or carries on one asked for a little earlier.
    static func isStory(_ userMessages: [String]) -> Bool {
        guard let latest = userMessages.last?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        func asks(_ t: String) -> Bool { t.range(of: fiction, options: .regularExpression) != nil }
        if asks(latest) { return true }
        return !latest.hasSuffix("?") && userMessages.dropLast().suffix(6).contains(where: asks)
    }

    /// Removes the tags from a reply as it streams in, even when one is split across pieces.
    final class Stripper {
        private var held = ""
        private var last: Character = "\n"

        func feed(_ piece: String) -> String {
            held += piece
            let text = held as NSString
            // Hold back anything that could still turn into a tag: from the last unclosed "[" and the space or stars before it.
            var cut = text.length
            let open = text.range(of: "[", options: .backwards).location
            if open != NSNotFound, text.range(of: "]", range: NSRange(location: open, length: text.length - open)).location == NSNotFound, text.length - open <= 20 { cut = open }
            while cut > 0, [32, 9, 42].contains(text.character(at: cut - 1)) { cut -= 1 }   // space, tab, *
            // A finished tag at the very end waits too: the stars or space after it belong to it.
            for match in StoryTags.tag.matches(in: held, range: NSRange(location: 0, length: text.length)) {
                let start = match.range.location, end = start + match.range.length
                if end >= cut && start < cut { cut = start } else if end == text.length { cut = min(cut, start) }
            }
            let ready = text.substring(to: cut)
            held = text.substring(from: cut)
            return clean(ready)
        }

        func end() -> String {
            let ready = held; held = ""
            return clean(ready)
        }

        private func clean(_ text: String) -> String {
            guard !text.isEmpty else { return "" }
            let source = text as NSString
            var out = "", from = 0
            for match in StoryTags.tag.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                out += source.substring(with: NSRange(location: from, length: match.range.location - from))
                from = match.range.location + match.range.length
                // Keep one space when the tag sat between two words.
                let found = source.substring(with: match.range)
                let before: Character = match.range.location > 0 ? Character(source.substring(with: NSRange(location: match.range.location - 1, length: 1))) : last
                let after = from < source.length ? source.substring(with: NSRange(location: from, length: 1)) : ""
                if let first = found.first, let final = found.last, " \t".contains(first), " \t".contains(final), !" \n".contains(before), after != "\n" { out += " " }
            }
            out += source.substring(from: from)
            if let character = out.last { last = character }
            return out
        }
    }
}
