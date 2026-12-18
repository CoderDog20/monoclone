import Foundation

/// The two file tools the phone's models have besides list, read and write.
enum ProjectSearch {
    private static let skipped: Set<String> = [".git", ".build", "node_modules", "DerivedData", ".venv", "build", "dist", ".ssh", ".codex", ".claude"]

    /// Lines matching a pattern (a regular expression, or plain text if it is not a valid one).
    static func search(_ pattern: String, root: URL) -> String {
        let regex = (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive))
            ?? (try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern), options: .caseInsensitive))
        guard let regex, let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return "(nothing found)" }
        var found: [String] = [], looked = 0
        for case let file as URL in walker {
            if skipped.contains(file.lastPathComponent) { walker.skipDescendants(); continue }
            if file.lastPathComponent == ".env" || file.lastPathComponent.hasPrefix(".env.") { continue }
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true, (values.fileSize ?? 0) < 500_000 else { continue }
            looked += 1
            if looked > 3000 { found.append("(stopped after 3000 files)"); break }
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            for (number, line) in text.components(separatedBy: "\n").enumerated() where regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                // Both sides resolved the same way: /var and /private/var name the same folder.
                let base = root.resolvingSymlinksInPath().path, path = file.resolvingSymlinksInPath().path
                let relative = path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
                found.append("\(relative):\(number + 1): \(line.trimmingCharacters(in: .whitespaces).prefix(200))")
                if found.count >= 100 { return found.joined(separator: "\n") + "\n(first 100 matches)" }
            }
        }
        return found.isEmpty ? "(nothing found)" : found.joined(separator: "\n")
    }

    /// The new file contents after replacing one exact, unambiguous piece of text.
    static func edit(_ content: String, old: String, new: String) throws -> String {
        guard !old.isEmpty else { throw ConnectionError.message("old_text is empty.") }
        let count = content.components(separatedBy: old).count - 1
        guard count == 1 else { throw ConnectionError.message(count == 0 ? "old_text was not found in the file." : "old_text appears \(count) times. Include more of the surrounding text.") }
        return content.replacingOccurrences(of: old, with: new)
    }
}
