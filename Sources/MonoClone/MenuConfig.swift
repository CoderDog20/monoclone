import Foundation
import SwiftUI

/// What a custom menu item does when it is clicked. Nothing runs until then.
struct CustomAction: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case prompt, shell, link
        var label: String { switch self { case .prompt: "Prompt template"; case .shell: "Shell command"; case .link: "Link" } }
    }
    var kind: Kind
    /// The prompt text, the shell command, or the URL.
    var value: String
    /// Slash menu only: the word typed after "/".
    var command: String?
}

/// One saved row of a menu: built-in (id from the registry) or custom.
struct MenuEntry: Codable, Equatable, Identifiable {
    var id: String
    var visible = true
    var icon: String?
    var customTitle: String?
    var custom: CustomAction?
    static func separatorID() -> String { "sep:" + UUID().uuidString.prefix(8).lowercased() }
}

/// Only menus the user changed are stored (area "menus"). Renamed titles live in area "labels".
struct MenuConfig: Codable, Equatable {
    var menus: [String: [MenuEntry]] = [:]
}

/// A row ready to draw: registry defaults merged with what the user saved.
struct ResolvedItem: Identifiable, Equatable {
    var id: String
    var title: String
    var icon: String
    var shortcut: String?
    var visible: Bool
    var canHide: Bool
    var isSeparator: Bool
    var isCustom: Bool
    var renamed: Bool
    var reIconed: Bool
    var custom: CustomAction?
}

enum MenuResolver {
    static func isSeparator(_ id: String) -> Bool { id.hasPrefix("sep:") }
    static func labelKey(_ menu: String, _ item: String) -> String { menu + "/" + item }

    /// Saved order first, then any built-in item the save does not know about, placed after its default predecessor.
    static func resolve(_ spec: MenuSpec, entries: [MenuEntry]?, labels: [String: String]) -> [ResolvedItem] {
        let known = Dictionary(spec.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [ResolvedItem] = []
        var seen = Set<String>()
        func built(_ item: MenuItemSpec, entry: MenuEntry?) -> ResolvedItem {
            let label = labels[labelKey(spec.id, item.id)]
            let title = label?.trimmingCharacters(in: .whitespaces).isEmpty == false ? label! : item.title
            let visible = item.canHide ? (entry?.visible ?? true) : true
            return ResolvedItem(id: item.id, title: title, icon: entry?.icon ?? item.icon, shortcut: item.shortcut, visible: visible, canHide: item.canHide,
                                isSeparator: item.separator, isCustom: false, renamed: title != item.title, reIconed: entry?.icon != nil && entry?.icon != item.icon, custom: nil)
        }
        for entry in entries ?? [] where !seen.contains(entry.id) {
            if let item = known[entry.id] { out.append(built(item, entry: entry)); seen.insert(entry.id) }
            else if isSeparator(entry.id), spec.allowsSeparators {
                out.append(ResolvedItem(id: entry.id, title: "Separator", icon: "minus", shortcut: nil, visible: entry.visible, canHide: true, isSeparator: true, isCustom: true, renamed: false, reIconed: false, custom: nil)); seen.insert(entry.id)
            } else if let action = entry.custom, spec.allowsCustom {
                out.append(ResolvedItem(id: entry.id, title: entry.customTitle ?? "Custom item", icon: entry.icon ?? "star", shortcut: nil, visible: entry.visible, canHide: true, isSeparator: false, isCustom: true, renamed: false, reIconed: false, custom: action)); seen.insert(entry.id)
            }
        }
        for (index, item) in spec.items.enumerated() where !seen.contains(item.id) {
            // Insert after the closest earlier default item that is present, else at the start.
            var at = 0
            for earlier in spec.items[..<index].reversed() {
                if let position = out.firstIndex(where: { $0.id == earlier.id }) { at = position + 1; break }
            }
            out.insert(built(item, entry: nil), at: at)
        }
        return out
    }

    /// Items to draw: visible, available right now, with no leading, trailing or doubled separators.
    static func shown(_ items: [ResolvedItem], available: (String) -> Bool = { _ in true }) -> [ResolvedItem] {
        var out: [ResolvedItem] = []
        for item in items where item.visible && (item.isSeparator || item.isCustom || available(item.id)) {
            if item.isSeparator, out.last == nil || out.last?.isSeparator == true { continue }
            out.append(item)
        }
        while out.last?.isSeparator == true { out.removeLast() }
        return out
    }

    static func entries(from items: [ResolvedItem], spec: MenuSpec) -> [MenuEntry] {
        let defaults = Dictionary(spec.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return items.map { item in
            let icon: String? = item.isCustom ? item.icon : (defaults[item.id].map { item.icon == $0.icon ? nil : item.icon } ?? nil)
            return MenuEntry(id: item.id, visible: item.canHide ? item.visible : true, icon: icon, customTitle: item.isCustom && !item.isSeparator ? item.title : nil, custom: item.custom)
        }
    }

    /// True when the entries equal what the registry would draw with no saved change.
    static func isDefault(_ entries: [MenuEntry], spec: MenuSpec) -> Bool {
        entries == spec.items.map { MenuEntry(id: $0.id) }
    }

    // MARK: Editing (pure; the Customize page calls these)

    static func move(_ items: inout [ResolvedItem], from: IndexSet, to: Int) {
        let moving = from.sorted().map { items[$0] }
        let before = from.filter { $0 < to }.count
        for index in from.sorted(by: >) { items.remove(at: index) }
        items.insert(contentsOf: moving, at: max(0, min(items.count, to - before)))
    }

    static func setVisible(_ items: inout [ResolvedItem], id: String, _ visible: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].visible = items[index].canHide ? visible : true
    }

    static func remove(_ items: inout [ResolvedItem], id: String) {
        items.removeAll { $0.id == id && $0.isCustom }
    }
}

/// Live copy of the saved menu layout. Views observe it, so edits show at once.
final class MenuStore: ObservableObject {
    static let shared = MenuStore(persist: true)
    @Published private(set) var config: MenuConfig
    @Published private(set) var labels: [String: String]
    private let persist: Bool
    private var observer: NSObjectProtocol?

    init(persist: Bool, config: MenuConfig = MenuConfig(), labels: [String: String] = [:]) {
        self.persist = persist
        if persist {
            self.config = PersonalConfig.load("menus", fallback: MenuConfig())
            self.labels = PersonalConfig.load("labels", fallback: [String: String]())
            observer = NotificationCenter.default.addObserver(forName: PersonalConfig.didChange, object: nil, queue: .main) { [weak self] _ in
                self?.reload()
            }
        } else { self.config = config; self.labels = labels }
    }

    func reload() {
        guard persist else { return }
        config = PersonalConfig.load("menus", fallback: MenuConfig())
        labels = PersonalConfig.load("labels", fallback: [String: String]())
    }

    func items(_ menu: String) -> [ResolvedItem] {
        guard let spec = MenuRegistry.spec(menu) else { return [] }
        return MenuResolver.resolve(spec, entries: config.menus[menu], labels: labels)
    }

    func shown(_ menu: String, available: (String) -> Bool = { _ in true }) -> [ResolvedItem] {
        MenuResolver.shown(items(menu), available: available)
    }

    func isShown(_ menu: String, _ item: String) -> Bool { items(menu).first { $0.id == item }?.visible ?? true }

    /// The current title of a built-in item (renamed or default).
    func title(_ menu: String, _ item: String) -> String {
        items(menu).first { $0.id == item }?.title ?? MenuRegistry.spec(menu)?.items.first { $0.id == item }?.title ?? item
    }

    /// Saves a whole menu. `titles` are built-in renames to keep (item id to new title).
    func save(_ menu: String, items: [ResolvedItem]) {
        guard let spec = MenuRegistry.spec(menu) else { return }
        let entries = MenuResolver.entries(from: items, spec: spec)
        var newLabels = labels.filter { !$0.key.hasPrefix(menu + "/") }
        for item in items where !item.isCustom && item.renamed { newLabels[MenuResolver.labelKey(menu, item.id)] = item.title }
        if MenuResolver.isDefault(entries, spec: spec) { config.menus[menu] = nil } else { config.menus[menu] = entries }
        labels = newLabels
        write()
    }

    func reset(_ menu: String) {
        config.menus[menu] = nil
        labels = labels.filter { !$0.key.hasPrefix(menu + "/") }
        write()
    }

    func resetAll() {
        config = MenuConfig(); labels = [:]
        write()
    }

    private func write() {
        guard persist else { return }
        if config.menus.isEmpty { PersonalConfig.reset("menus") } else { PersonalConfig.save(config, as: "menus") }
        if labels.isEmpty { PersonalConfig.reset("labels") } else { PersonalConfig.save(labels, as: "labels") }
    }
}

/// Runs a custom item. Shell commands and links only ever run from a click.
enum MenuActions {
    static func shellArguments(_ command: String) -> [String] { ["-c", command] }

    static func allowedLink(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme) else { return nil }
        return url
    }

    /// Text for the composer: a template is added after what is already typed.
    static func promptText(existing: String, template: String) -> String {
        existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? template : existing + "\n" + template
    }

    @MainActor static func run(_ action: CustomAction, store: Store, folder: String? = nil) {
        switch action.kind {
        case .prompt:
            store.setDraft(promptText(existing: store.drafts[store.draftKey] ?? "", template: action.value), for: store.draftKey)
        case .link:
            if let url = allowedLink(action.value) { NSWorkspace.shared.open(url) } else { NSSound.beep() }
        case .shell:
            let command = action.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { return }
            let directory = folder ?? store.current?.folder ?? store.folder
            Task.detached {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = shellArguments(command)
                process.currentDirectoryURL = URL(fileURLWithPath: directory)
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run(); process.waitUntilExit(); if process.terminationStatus != 0 { await MainActor.run { NSSound.beep() } } }
                catch { await MainActor.run { NSSound.beep() } }
            }
        }
    }
}
