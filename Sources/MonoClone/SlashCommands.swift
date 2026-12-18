import Foundation

/// One entry in the "/" menu above the composer.
struct SlashCommand: Identifiable, Equatable {
    enum Kind: Equatable { case app, skill, custom }
    var name: String          // without the leading slash
    var detail: String
    var kind: Kind
    /// Menu customization: an icon chosen by the user, and what a custom command does.
    var icon: String? = nil
    var action: CustomAction? = nil
    var id: String { (kind == .app ? "app:" : kind == .skill ? "skill:" : "custom:") + name }
}

enum SlashCommands {
    /// Commands MonoClone runs itself. They never reach the model.
    static let app: [SlashCommand] = [
        .init(name: "new", detail: "Start a new session", kind: .app),
        .init(name: "incognito", detail: "Start a session that is never saved", kind: .app),
        .init(name: "model", detail: "Choose the model", kind: .app),
        .init(name: "thinking", detail: "Choose the thinking level", kind: .app),
        .init(name: "permissions", detail: "Change what the agent may do", kind: .app),
        .init(name: "plan", detail: "Toggle plan prompt (permissions unchanged)", kind: .app),
        .init(name: "stop", detail: "Stop the running agent", kind: .app),
        .init(name: "settings", detail: "Open Settings", kind: .app),
        .init(name: "accounts", detail: "Open Settings > Accounts", kind: .app),
        .init(name: "models", detail: "Choose which models appear in the list", kind: .app),
        .init(name: "terminal", detail: "Show or hide the command panel", kind: .app),
        .init(name: "notes", detail: "Open workspace notes", kind: .app),
        .init(name: "finish", detail: "End persistent mode", kind: .app),
        .init(name: "btw", detail: "Ask a side question that stays out of this chat", kind: .app),
    ]

    /// The command list for the "/" menu: built-in commands in the saved order (hidden ones left out, descriptions
    /// and icons as customized), then the user's own commands, then skills. A custom command hides a skill of the same name.
    static func compose(resolved: [ResolvedItem], skills: [SlashCommand], notesEnabled: Bool) -> [SlashCommand] {
        var out: [SlashCommand] = []
        for item in resolved where item.visible && !item.isSeparator {
            if item.isCustom {
                guard let action = item.custom, let name = customName(item, action) else { continue }
                if !out.contains(where: { $0.name == name }) { out.append(SlashCommand(name: name, detail: item.title, kind: .custom, icon: item.icon, action: action)) }
            } else if item.id.hasPrefix("slash."), var command = app.first(where: { "slash." + $0.name == item.id }) {
                if command.name == "notes" && !notesEnabled { continue }
                command.detail = item.title
                if item.reIconed { command.icon = item.icon }
                out.append(command)
            }
        }
        return out + skills.filter { skill in !out.contains(where: { $0.name == skill.name }) && !app.contains(where: { $0.name == skill.name }) }
    }

    /// The word typed after "/" for a custom item: its own command, else the title as a slug.
    static func customName(_ item: ResolvedItem, _ action: CustomAction) -> String? {
        let raw = (action.command?.isEmpty == false ? action.command! : item.title).lowercased()
        let slug = raw.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ":" ? String($0) : "-" }.joined()
            .split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return slug.isEmpty ? nil : slug
    }

    /// Claude Code skills and custom commands. Claude's `-p` mode expands a prompt that starts
    /// with `/name`, so these are sent to Claude as typed.
    static func claudeSkills(folder: String) -> [SlashCommand] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var found: [String: SlashCommand] = [:]
        func add(_ name: String, detail: String) { if found[name] == nil { found[name] = SlashCommand(name: name, detail: detail, kind: .skill) } }
        func add(_ name: String, file: URL) {
            guard !name.isEmpty, found[name] == nil else { return }
            found[name] = SlashCommand(name: name, detail: description(of: file), kind: .skill)
        }
        // Plugin skills and commands (named plugin:skill), from the installed plugin cache.
        let cache = URL(fileURLWithPath: home + "/.claude/plugins/cache")
        for marketplace in (try? fm.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)) ?? [] {
            for plugin in (try? fm.contentsOfDirectory(at: marketplace, includingPropertiesForKeys: nil)) ?? [] {
                // Newest version folder only.
                guard let version = ((try? fm.contentsOfDirectory(at: plugin, includingPropertiesForKeys: nil)) ?? []).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).last else { continue }
                for dir in (try? fm.contentsOfDirectory(at: version.appendingPathComponent("skills"), includingPropertiesForKeys: nil)) ?? [] {
                    add(plugin.lastPathComponent + ":" + dir.lastPathComponent, file: dir.appendingPathComponent("SKILL.md"))
                }
                for file in (try? fm.contentsOfDirectory(at: version.appendingPathComponent("commands"), includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "md" {
                    add(plugin.lastPathComponent + ":" + file.deletingPathExtension().lastPathComponent, file: file)
                }
            }
        }
        for base in [folder + "/.claude", home + "/.claude"] {
            let skills = URL(fileURLWithPath: base + "/skills")
            for dir in (try? fm.contentsOfDirectory(at: skills, includingPropertiesForKeys: nil)) ?? [] {
                add(dir.lastPathComponent, file: dir.appendingPathComponent("SKILL.md"))
            }
            let commands = URL(fileURLWithPath: base + "/commands")
            for file in (try? fm.contentsOfDirectory(at: commands, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "md" {
                add(file.deletingPathExtension().lastPathComponent, file: file)
            }
        }
        // Built-in Claude commands that work in non-interactive (-p) mode. Checked: /cost and /context.
        add("cost", detail: "Show Claude session and weekly usage")
        add("context", detail: "Show what is using the context window")
        return found.values.sorted { $0.name < $1.name }
    }

    static func codexSkillFiles(folder: String) -> [String: URL] {
        let fm = FileManager.default
        var roots: [String] = []
        var directory = URL(fileURLWithPath: folder)
        while directory.path != "/" {
            roots.append(directory.appendingPathComponent(".agents/skills").path)
            directory.deleteLastPathComponent()
        }
        roots += [NSHomeDirectory() + "/.agents/skills", NSHomeDirectory() + "/.codex/skills"]
        var found: [String: URL] = [:]
        for root in roots {
            guard let files = fm.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil, options: [.skipsPackageDescendants]) else { continue }
            for case let file as URL in files where file.lastPathComponent == "SKILL.md" {
                let name = file.deletingLastPathComponent().lastPathComponent
                if found[name] == nil { found[name] = file }
            }
        }
        return found
    }

    static func codexSkills(folder: String) -> [SlashCommand] {
        codexSkillFiles(folder: folder).map { SlashCommand(name: $0.key, detail: description(of: $0.value), kind: .skill) }.sorted { $0.name < $1.name }
    }

    static func codexPrompt(_ text: String, folder: String) -> String {
        guard text.hasPrefix("/"), let word = text.split(whereSeparator: { $0.isWhitespace }).first,
              let file = codexSkillFiles(folder: folder)[String(word.dropFirst())] else { return text }
        return "Use the skill at " + file.path + ". Read its SKILL.md and follow its instructions.\n" + text.dropFirst(word.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// First `description:` line of the front matter, shortened. Reads at most the first 2 KB.
    static func description(of file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        let text = String(decoding: (try? handle.read(upToCount: 2048)) ?? Data(), as: UTF8.self)
        for line in text.split(separator: "\n") where line.hasPrefix("description:") {
            let value = line.dropFirst("description:".count).trimmingCharacters(in: CharacterSet(charactersIn: " \"'>|"))
            return value.count > 90 ? String(value.prefix(90)) + "…" : value
        }
        return ""
    }

    /// Matches while the user is still typing the command word (no space yet).
    static func matches(_ text: String, all: [SlashCommand]) -> [SlashCommand] {
        guard text.hasPrefix("/"), !text.contains(" "), !text.contains("\n") else { return [] }
        let word = String(text.dropFirst()).lowercased()
        let hits = all.filter { word.isEmpty || $0.name.lowercased().hasPrefix(word) }
        let loose = all.filter { !word.isEmpty && !$0.name.lowercased().hasPrefix(word) && $0.name.lowercased().contains(word) }
        return hits + loose
    }
}
