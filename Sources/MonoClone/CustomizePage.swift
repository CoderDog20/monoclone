import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings > Customize: edit what is in each menu, and export, import or reset all personalization.
struct CustomizePage: View {
    @ObservedObject private var menus = MenuStore.shared
    @State private var menuID = MenuRegistry.menus.first?.id ?? ""
    @State private var items: [ResolvedItem] = []
    @State private var editing: String?
    @State private var message = ""
    @State private var confirmReset = false

    private var spec: MenuSpec? { MenuRegistry.spec(menuID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            section("Menu") {
                HStack {
                    Picker("Menu", selection: $menuID) {
                        ForEach(MenuRegistry.menus, id: \.id) { Text($0.title).tag($0.id) }
                    }.labelsHidden().frame(maxWidth: 300)
                    Spacer()
                    Button("Reset this menu") { menus.reset(menuID); load() }
                    Button("Reset all menus") { menus.resetAll(); load() }
                }.padding(14)
                if let note = spec?.note, !note.isEmpty {
                    Text(note).font(.system(size: 12)).foregroundStyle(T.dim).padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
            section("Items") {
                if items.isEmpty {
                    Text("This menu has no items.").font(.system(size: 12)).foregroundStyle(T.faint).padding(16)
                } else {
                    List {
                        ForEach(items) { item in row(item) }
                            .onMove { from, to in MenuResolver.move(&items, from: from, to: to); commit() }
                    }
                    .listStyle(.plain).scrollContentBackground(.hidden).scrollDisabled(true)
                    .frame(height: CGFloat(items.count) * 44 + 8)
                }
                HStack(spacing: 10) {
                    if spec?.allowsCustom == true { Button("Add custom item") { addCustom() } }
                    if spec?.allowsSeparators == true { Button("Add separator") { items.append(separatorItem()); commit() } }
                    Spacer()
                    Text("Drag rows to reorder. The eye shows or hides an item.").font(.system(size: 11)).foregroundStyle(T.faint)
                }.padding(14)
            }
            section("Your setup") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Menus, appearance, providers and labels are saved as small files on this Mac. Export them to keep a copy or share them. Imports replace the matching parts.")
                        .font(.system(size: 12)).foregroundStyle(T.dim).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("Export…") { export() }
                        Button("Import…") { importBundle() }
                        Button("Reset everything…", role: .destructive) { confirmReset = true }
                        Spacer()
                    }
                    if !message.isEmpty { Text(message).font(.system(size: 12)).foregroundStyle(T.dim) }
                }.padding(14)
            }
        }
        .onAppear(perform: load)
        .onChange(of: menuID) { load() }
        .onReceive(NotificationCenter.default.publisher(for: PersonalConfig.didChange)) { _ in load() }
        .confirmationDialog("Reset all personalization?", isPresented: $confirmReset) {
            Button("Reset everything", role: .destructive) { resetEverything() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Menus, appearance, providers and labels go back to the defaults.") }
    }

    // MARK: Rows

    private func row(_ item: ResolvedItem) -> some View {
        HStack(spacing: 10) {
            Button {
                MenuResolver.setVisible(&items, id: item.id, !item.visible); commit()
            } label: {
                Image(systemName: item.visible ? "eye" : "eye.slash").frame(width: 22).foregroundStyle(item.canHide ? T.dim : T.faint)
            }
            .buttonStyle(.plain).disabled(!item.canHide).help(item.canHide ? (item.visible ? "Hide" : "Show") : "This item always stays")
            if item.isSeparator {
                Text("Separator line").font(.system(size: 13)).foregroundStyle(T.faint)
            } else {
                Image(systemName: item.icon).frame(width: 18).foregroundStyle(T.dim)
                Text(item.title).font(.system(size: 13)).foregroundStyle(item.visible ? T.text : T.faint).lineLimit(1)
                if item.isCustom { Text("custom").font(.system(size: 10.5)).foregroundStyle(T.accent) }
            }
            Spacer(minLength: 0)
            if !item.isSeparator {
                Button { editing = item.id } label: { Image(systemName: "pencil") }
                    .buttonStyle(.plain).foregroundStyle(T.dim).help("Rename, change icon" + (item.isCustom ? ", edit action" : ""))
                    .popover(isPresented: Binding(get: { editing == item.id }, set: { if !$0 { editing = nil } })) { editor(item) }
            }
            if item.isCustom {
                Button { MenuResolver.remove(&items, id: item.id); commit() } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(T.dim).help("Delete this custom item")
            }
        }
        .frame(height: 36)
        .listRowSeparator(.hidden).listRowBackground(Color.clear)
    }

    private func editor(_ item: ResolvedItem) -> some View {
        let index = items.firstIndex { $0.id == item.id }
        return VStack(alignment: .leading, spacing: 10) {
            if let index {
                Text(item.isCustom ? "Custom item" : "Built-in item").font(.system(size: 12, weight: .semibold)).foregroundStyle(T.dim)
                TextField(menuID == MenuRegistry.composerSlash ? "Description" : "Title", text: Binding(
                    get: { items[index].title },
                    set: { items[index].title = $0; if !items[index].isCustom { items[index].renamed = $0 != defaultTitle(items[index].id) }; commit() }))
                HStack {
                    TextField("Icon (SF Symbol name)", text: Binding(
                        get: { items[index].icon },
                        set: { items[index].icon = $0; items[index].reIconed = $0 != defaultIcon(items[index].id); commit() }))
                    Image(systemName: Self.validSymbol(items[index].icon) ? items[index].icon : "questionmark.square.dashed").frame(width: 22)
                }
                if !Self.validSymbol(items[index].icon) { Text("That symbol name is not known, so the default may show.").font(.system(size: 11)).foregroundStyle(T.faint) }
                if item.isCustom, let action = items[index].custom {
                    Picker("Does", selection: Binding(
                        get: { action.kind },
                        set: { items[index].custom?.kind = $0; commit() })) {
                        ForEach(CustomAction.Kind.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    TextField(action.kind == .prompt ? "Prompt text" : action.kind == .shell ? "Command (runs only when clicked)" : "https://…", text: Binding(
                        get: { items[index].custom?.value ?? "" },
                        set: { items[index].custom?.value = $0; commit() }), axis: .vertical).lineLimit(1...5)
                    if menuID == MenuRegistry.composerSlash {
                        TextField("Command word (after /)", text: Binding(
                            get: { items[index].custom?.command ?? "" },
                            set: { items[index].custom?.command = $0.isEmpty ? nil : $0; commit() }))
                    }
                    if action.kind == .shell {
                        Text("Runs in the current chat folder with your user rights, and only when you click the item.").font(.system(size: 11)).foregroundStyle(T.faint)
                    }
                } else if !item.isCustom {
                    Button("Reset this item") {
                        items[index].title = defaultTitle(item.id); items[index].renamed = false
                        items[index].icon = defaultIcon(item.id); items[index].reIconed = false; commit()
                    }
                }
            }
        }
        .textFieldStyle(.roundedBorder).padding(14).frame(width: 320)
    }

    // MARK: Logic

    static func validSymbol(_ name: String) -> Bool { NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil }

    private func defaultTitle(_ id: String) -> String { spec?.items.first { $0.id == id }?.title ?? id }
    private func defaultIcon(_ id: String) -> String { spec?.items.first { $0.id == id }?.icon ?? "star" }

    private func load() {
        if MenuRegistry.spec(menuID) == nil { menuID = MenuRegistry.menus.first?.id ?? "" }
        items = menus.items(menuID)
    }

    private func commit() { menus.save(menuID, items: items) }

    private func separatorItem() -> ResolvedItem {
        ResolvedItem(id: MenuEntry.separatorID(), title: "Separator", icon: "minus", shortcut: nil, visible: true, canHide: true, isSeparator: true, isCustom: true, renamed: false, reIconed: false, custom: nil)
    }

    private func addCustom() {
        let slash = menuID == MenuRegistry.composerSlash
        let id = "custom:" + UUID().uuidString.prefix(8).lowercased()
        items.append(ResolvedItem(id: id, title: "New item", icon: slash ? "text.badge.plus" : "star", shortcut: nil, visible: true, canHide: true, isSeparator: false, isCustom: true,
                                  renamed: false, reIconed: false, custom: CustomAction(kind: .prompt, value: "", command: slash ? "new-item" : nil)))
        commit()
        editing = id
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "monoclone-personalization.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = PersonalConfig.exportBundle(), (try? data.write(to: url, options: .atomic)) != nil { message = "Exported to " + url.lastPathComponent + "." }
        else { message = "Could not export." }
    }

    private func importBundle() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        let restored = PersonalConfig.importBundle(data)
        message = restored.isEmpty ? "Nothing to import in that file." : "Imported: " + restored.joined(separator: ", ") + "."
        NotificationCenter.default.post(name: PersonalConfig.didChange, object: nil)
        load()
    }

    private func resetEverything() {
        for name in PersonalConfig.areas { PersonalConfig.reset(name) }
        NotificationCenter.default.post(name: PersonalConfig.didChange, object: nil)
        message = "Everything is back to the defaults."
        load()
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(T.dim).padding(.leading, 6)
            VStack(alignment: .leading, spacing: 0) { content() }.glassCard(20)
        }
    }
}
