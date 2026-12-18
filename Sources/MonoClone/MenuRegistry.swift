import Foundation

/// One built-in menu item. `canHide: false` keeps Settings and Customize reachable.
struct MenuItemSpec: Equatable {
    var id: String
    var title: String
    var icon: String
    var shortcut: String? = nil
    /// The key for the main menu (with Command).
    var key: String? = nil
    var canHide = true
    var separator = false

    static func sep(_ number: Int) -> MenuItemSpec { MenuItemSpec(id: "sep:\(number)", title: "Separator", icon: "minus", separator: true) }
}

struct MenuSpec {
    var id: String
    /// Name shown in the Customize picker.
    var title: String
    var items: [MenuItemSpec]
    var allowsCustom = true
    var allowsSeparators = true
    /// Plain-language note about where the menu appears.
    var note = ""
}

/// Every built-in menu and item. Views draw from this plus the saved layout (MenuConfig.swift).
/// The order here is the default order; keep it equal to what the app showed before menus were configurable.
enum MenuRegistry {
    static let sidebarHeader = "sidebar.header"
    static let sidebarSections = "sidebar.sections"
    static let sidebarFilter = "sidebar.filter"
    static let sidebarSession = "sidebar.session"
    static let composerOptions = "composer.options"
    static let composerControls = "composer.controls"
    static let composerSlash = "composer.slash"
    static let topLeading = "topbar.leading"
    static let topTrailing = "topbar.trailing"
    static let modelSources = "models.sources"
    static let modelSections = "models.sections"
    static let replyActions = "chat.replyActions"
    static let sideTabs = "sidepanel.tabs"
    static let settingsPages = "settings.pages"
    static let settingsKeys = "settings.keys"
    static let appFile = "app.file"
    static let appView = "app.view"

    /// The "/" command names MonoClone runs itself, with their descriptions.
    static func slashSpecs() -> [MenuItemSpec] {
        SlashCommands.app.map { MenuItemSpec(id: "slash." + $0.name, title: $0.detail, icon: "slash.circle") }
    }

    static var menus: [MenuSpec] { [
        MenuSpec(id: sidebarHeader, title: "Sidebar: top buttons", items: [
            .init(id: "duet", title: "Claude Duet", icon: "person.2.wave.2"),
            .init(id: "new", title: "New", icon: "plus.app", shortcut: "⌘T"),
            .init(id: "newProject", title: "New project", icon: "folder.badge.plus", shortcut: "⌘N"),
        ], allowsSeparators: false, note: "The buttons above the lists."),
        MenuSpec(id: sidebarSections, title: "Sidebar: sections", items: [
            .init(id: "projects", title: "Projects", icon: "point.3.connected.trianglepath.dotted"),
            .init(id: "chats", title: "Chats", icon: "bubble.left"),
        ], allowsSeparators: false, note: "The lists in the sidebar. Rename a section to change its heading."),
        MenuSpec(id: sidebarFilter, title: "Sidebar: filter menu", items: [
            .init(id: "filter.all", title: "All sessions", icon: "tray.full"),
            .init(id: "filter.folder", title: "This folder", icon: "folder"),
            .init(id: "filter.working", title: "Working", icon: "bolt.horizontal"),
            .init(id: "filter.archived", title: "Archived", icon: "archivebox"),
        ], allowsCustom: false, allowsSeparators: false, note: "The funnel button above the chat list."),
        MenuSpec(id: sidebarSession, title: "Sidebar: chat right-click menu", items: [
            .init(id: "open", title: "Open", icon: "arrow.up.forward.app"),
            .init(id: "side", title: "Open side by side", icon: "rectangle.split.2x1"),
            .init(id: "rename", title: "Rename…", icon: "pencil"),
            .init(id: "closeIncognito", title: "Close incognito chat", icon: "xmark.square"),
            .sep(1),
            .init(id: "notes", title: "Workspace notes", icon: "note.text"),
            .init(id: "reveal", title: "Reveal folder in Finder", icon: "folder"),
            .init(id: "archive", title: "Archive session", icon: "archivebox"),
        ], note: "Right-click a chat in the sidebar."),
        MenuSpec(id: composerOptions, title: "Composer: more options (...)", items: [
            .init(id: "attach", title: "Add photo or file", icon: "paperclip"),
            .sep(1),
            .init(id: "permissions", title: "Permissions", icon: "shield"),
            .init(id: "effort", title: "Effort", icon: "bolt"),
            .init(id: "plan", title: "Plan mode", icon: "list.bullet.clipboard"),
            .sep(2),
            .init(id: "persistent", title: "Persistent mode", icon: "infinity"),
            .init(id: "localSettings", title: "Local model settings", icon: "slider.horizontal.3"),
        ], note: "The round button at the left of the message box."),
        MenuSpec(id: composerControls, title: "Composer: buttons", items: [
            .init(id: "more", title: "More options", icon: "ellipsis"),
            .init(id: "incognito", title: "Incognito", icon: "eye.slash"),
            .init(id: "send", title: "Send", icon: "arrow.up", canHide: false),
        ], allowsCustom: false, allowsSeparators: false, note: "Buttons beside the message box. Send always stays."),
        MenuSpec(id: composerSlash, title: "Composer: slash commands", items: slashSpecs(), allowsSeparators: false,
                 note: "Typed after \"/\". The title is the description. Custom prompt commands insert their template."),
        MenuSpec(id: topLeading, title: "Top bar: left", items: [
            .init(id: "sidebarToggle", title: "Show chats", icon: "sidebar.left"),
            .init(id: "newSession", title: "New session", icon: "plus", shortcut: "⌘T"),
            .init(id: "title", title: "Session title", icon: "textformat"),
        ], allowsSeparators: false, note: "Shown when the sidebar is hidden or the window is narrow."),
        MenuSpec(id: topTrailing, title: "Top bar: right", items: [
            .init(id: "search", title: "Search chats", icon: "magnifyingglass"),
            .init(id: "sidePanel", title: "Agents", icon: "point.3.connected.trianglepath.dotted"),
            .init(id: "settings", title: "Settings", icon: "gearshape", shortcut: "⌘,", canHide: false),
        ], allowsSeparators: false, note: "Settings always stays."),
        MenuSpec(id: modelSources, title: "Model picker: source buttons", items: [
            .init(id: "all", title: "All models", icon: "square.grid.2x2", canHide: false),
            .init(id: "favorites", title: "Starred", icon: "star.fill"),
        ] + modelProviders.map { .init(id: $0.id, title: $0.title, icon: $0.icon) },
                 allowsCustom: false, allowsSeparators: false),
        MenuSpec(id: modelSections, title: "Model picker: list sections", items: modelProviders.flatMap {
            $0.provider == .ollama ? [.init(id: "mac", title: "On this Mac", icon: "desktopcomputer"), .init(id: "server", title: "On your server", icon: "server.rack")]
                : [.init(id: $0.id, title: $0.title, icon: $0.icon)]
        }, allowsCustom: false, allowsSeparators: false, note: "Sections in All models and Starred."),
        MenuSpec(id: replyActions, title: "Chat: response actions", items: [
            .init(id: "copy", title: "Copy response", icon: "doc.on.doc"),
            .init(id: "copyRaw", title: "Copy raw response", icon: "doc.plaintext"),
        ], allowsSeparators: false),
        MenuSpec(id: sideTabs, title: "Side panel: tabs", items: [
            .init(id: "changes", title: "Changes", icon: "plusminus", canHide: false),
            .init(id: "files", title: "Files", icon: "folder"),
            .init(id: "agents", title: "Agents", icon: "point.3.connected.trianglepath.dotted", canHide: false),
        ], allowsCustom: false, allowsSeparators: false),
        MenuSpec(id: settingsPages, title: "Settings: pages", items: settingsPageSpecs(), allowsCustom: false, allowsSeparators: false,
                 note: "Pages in the Settings sidebar. Customize always stays."),
        MenuSpec(id: settingsKeys, title: "Settings: shortcuts list", items: [
            .init(id: "key.newProject", title: "New project", icon: "folder.badge.plus", shortcut: "⌘N"),
            .init(id: "key.terminal", title: "Command panel", icon: "terminal", shortcut: "⌘J"),
            .init(id: "key.newSession", title: "New session", icon: "plus", shortcut: "⌘T"),
            .init(id: "key.folder", title: "Choose working folder", icon: "folder", shortcut: "⌘O"),
            .init(id: "key.settings", title: "Settings", icon: "gearshape", shortcut: "⌘,", canHide: false),
            .init(id: "key.sidebar", title: "Toggle sidebar", icon: "sidebar.left", shortcut: "⌘B"),
            .init(id: "key.back", title: "Back", icon: "chevron.left", shortcut: "⌘["),
            .init(id: "key.forward", title: "Forward", icon: "chevron.right", shortcut: "⌘]"),
            .init(id: "key.search", title: "Search sessions", icon: "magnifyingglass", shortcut: "⌘P"),
            .init(id: "key.send", title: "Send message", icon: "arrow.up", shortcut: "Return"),
            .init(id: "key.close", title: "Close settings or a panel", icon: "xmark", shortcut: "Esc"),
        ], allowsCustom: false, allowsSeparators: false, note: "Only the list on the Keybindings page changes; shortcuts themselves are fixed."),
        MenuSpec(id: appFile, title: "Menu bar: File", items: [
            .init(id: "newProject", title: "New project", icon: "folder.badge.plus", key: "n"),
            .init(id: "newSession", title: "New session", icon: "plus", key: "t"),
            .init(id: "folder", title: "Choose working folder…", icon: "folder", key: "o"),
            .init(id: "settings", title: "Settings…", icon: "gearshape", key: ",", canHide: false),
        ], allowsSeparators: false, note: "Items added by MonoClone to the macOS menu bar."),
        MenuSpec(id: appView, title: "Menu bar: View", items: [
            .init(id: "sidebar", title: "Toggle sidebar", icon: "sidebar.left", key: "b"),
            .init(id: "back", title: "Back", icon: "chevron.left", key: "["),
            .init(id: "forward", title: "Forward", icon: "chevron.right", key: "]"),
            .init(id: "search", title: "Search sessions", icon: "magnifyingglass", key: "p"),
            .init(id: "notes", title: "Notes", icon: "note.text"),
            .init(id: "terminal", title: "Command panel", icon: "terminal", key: "j"),
            .init(id: "agents", title: "Agents", icon: "point.3.connected.trianglepath.dotted"),
            .init(id: "changes", title: "Changes", icon: "plusminus"),
            .init(id: "files", title: "Files", icon: "folder"),
        ], allowsSeparators: false),
    ] }

    static let modelProviders: [(id: String, provider: Provider, title: String, icon: String)] = [
        ("claude", .claude, "Claude", "sparkle"),
        ("codex", .codex, "Codex", "circle.hexagongrid.fill"),
        ("antigravity", .antigravity, "Antigravity", "point.topleft.down.to.point.bottomright.curvepath"),
        ("custom", .custom, "Custom", "terminal"),
        ("local", .ollama, "Local", "desktopcomputer"),
        ("cloud", .openrouter, "Cloud", "cloud.fill"),
    ]

    static func spec(_ id: String) -> MenuSpec? { menus.first { $0.id == id } }

    /// Settings pages come from the page enum, so pages added later show up here without edits.
    static func settingsPageSpecs() -> [MenuItemSpec] {
        ConnectionSettings.SettingsPage.allCases.map {
            MenuItemSpec(id: $0.rawValue, title: $0.rawValue, icon: $0.icon, canHide: $0 != .customize)
        }
    }
}
