import XCTest
@testable import MonoClone

final class MenuConfigTests: XCTestCase {
    func testRegistryIDsUniqueAndMenusUnique() {
        XCTAssertEqual(Set(MenuRegistry.menus.map(\.id)).count, MenuRegistry.menus.count)
        for menu in MenuRegistry.menus {
            XCTAssertEqual(Set(menu.items.map(\.id)).count, menu.items.count, menu.id)
            XCTAssertFalse(menu.items.isEmpty, menu.id)
        }
    }

    func testDefaultsMatchOldOrder() {
        func ids(_ m: String) -> [String] { MenuResolver.resolve(MenuRegistry.spec(m)!, entries: nil, labels: [:]).map(\.id) }
        XCTAssertEqual(ids(MenuRegistry.composerOptions), ["attach", "sep:1", "permissions", "effort", "plan", "sep:2", "persistent", "localSettings"])
        XCTAssertEqual(ids(MenuRegistry.sidebarSession), ["open", "side", "rename", "closeIncognito", "sep:1", "notes", "reveal", "archive"])
        XCTAssertEqual(ids(MenuRegistry.sidebarFilter), ["filter.all", "filter.folder", "filter.working", "filter.archived"])
        XCTAssertEqual(ids(MenuRegistry.composerSlash), SlashCommands.app.map { "slash." + $0.name })
        XCTAssertEqual(ids(MenuRegistry.topTrailing), ["search", "sidePanel", "settings"])
        XCTAssertEqual(ids(MenuRegistry.sideTabs), ["changes", "files", "agents"])
        XCTAssertEqual(ConnectionSettings.SettingsPage.allCases.map(\.rawValue), ids(MenuRegistry.settingsPages))
    }

    func testConfigRoundTrip() throws {
        var config = MenuConfig()
        config.menus["x"] = [MenuEntry(id: "a", visible: false, icon: "star"), MenuEntry(id: "c", custom: CustomAction(kind: .shell, value: "ls", command: nil))]
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(MenuConfig.self, from: data), config)
    }

    func testHideRenameReorder() {
        let spec = MenuRegistry.spec(MenuRegistry.composerOptions)!
        var items = MenuResolver.resolve(spec, entries: nil, labels: [:])
        MenuResolver.setVisible(&items, id: "plan", false)
        MenuResolver.move(&items, from: IndexSet(integer: 0), to: items.count)
        let entries = MenuResolver.entries(from: items, spec: spec)
        let back = MenuResolver.resolve(spec, entries: entries, labels: [MenuResolver.labelKey(spec.id, "attach"): "Upload"])
        XCTAssertEqual(back.last?.id, "attach")
        XCTAssertEqual(back.last?.title, "Upload")
        XCTAssertTrue(back.last!.renamed)
        XCTAssertFalse(back.first { $0.id == "plan" }!.visible)
        XCTAssertFalse(MenuResolver.shown(back).contains { $0.id == "plan" })
        // Unknown built-in items added later appear at their default place.
        let partial = MenuResolver.resolve(spec, entries: [MenuEntry(id: "attach")], labels: [:])
        XCTAssertEqual(partial.map(\.id), spec.items.map(\.id))
    }

    func testSeparatorsCleaned() {
        let spec = MenuRegistry.spec(MenuRegistry.composerOptions)!
        let items = MenuResolver.resolve(spec, entries: nil, labels: [:])
        let shown = MenuResolver.shown(items) { $0 != "localSettings" && $0 != "persistent" }
        XCTAssertEqual(shown.last?.id, "plan")
        XCTAssertNotEqual(shown.first?.isSeparator, true)
    }

    func testLockOutProtection() {
        for id in [MenuRegistry.topTrailing, MenuRegistry.settingsPages, MenuRegistry.appFile, MenuRegistry.settingsKeys] {
            let spec = MenuRegistry.spec(id)!
            let hidden = spec.items.map { MenuEntry(id: $0.id, visible: false) }
            let shown = MenuResolver.shown(MenuResolver.resolve(spec, entries: hidden, labels: [:])).map(\.id)
            XCTAssertTrue(shown.contains { $0 == "settings" || $0 == "key.settings" || $0 == "Customize" }, id)
        }
        let spec = MenuRegistry.spec(MenuRegistry.settingsPages)!
        XCTAssertFalse(spec.items.first { $0.id == "Customize" }!.canHide)
        XCTAssertEqual(ConnectionSettings.SettingsPage.allCases.first, .general)
        XCTAssertTrue(ConnectionSettings.SettingsPage.allCases.contains(.customize))
        XCTAssertEqual(ConnectionSettings.SettingsPage.allCases.filter { $0.matches("export import") }, [.customize])
    }

    func testSlashMerging() {
        let spec = MenuRegistry.spec(MenuRegistry.composerSlash)!
        var entries = spec.items.map { MenuEntry(id: $0.id) }
        entries = entries.map { $0.id == "slash.stop" ? MenuEntry(id: $0.id, visible: false) : $0 }
        entries.insert(MenuEntry(id: "custom:1", customTitle: "Review code", custom: CustomAction(kind: .prompt, value: "Review this", command: "review")), at: 0)
        let resolved = MenuResolver.resolve(spec, entries: entries, labels: [:])
        let skills = [SlashCommand(name: "review", detail: "skill", kind: .skill), SlashCommand(name: "pdf", detail: "x", kind: .skill)]
        let out = SlashCommands.compose(resolved: resolved, skills: skills, notesEnabled: false)
        XCTAssertEqual(out.first?.name, "review")
        XCTAssertEqual(out.first?.kind, .custom)
        XCTAssertFalse(out.contains { $0.name == "stop" || $0.name == "notes" })
        XCTAssertEqual(out.filter { $0.name == "review" }.count, 1)
        XCTAssertEqual(out.last?.name, "pdf")
    }

    func testStoreSaveResetAndActions() {
        let store = MenuStore(persist: false)
        var items = store.items(MenuRegistry.sidebarFilter)
        items[0].title = "Everything"; items[0].renamed = true
        store.save(MenuRegistry.sidebarFilter, items: items)
        XCTAssertEqual(store.title(MenuRegistry.sidebarFilter, "filter.all"), "Everything")
        store.reset(MenuRegistry.sidebarFilter)
        XCTAssertEqual(store.title(MenuRegistry.sidebarFilter, "filter.all"), "All sessions")
        XCTAssertNil(store.config.menus[MenuRegistry.sidebarFilter])
        XCTAssertNotNil(MenuActions.allowedLink("https://example.com"))
        XCTAssertNil(MenuActions.allowedLink("file:///etc/passwd"))
        XCTAssertEqual(MenuActions.promptText(existing: "", template: "T"), "T")
        XCTAssertEqual(MenuActions.promptText(existing: "a", template: "T"), "a\nT")
    }
}
