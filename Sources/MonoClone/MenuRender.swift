import SwiftUI

/// Draws one configured menu. `row` draws each built-in item; separators and custom items are drawn here.
/// Views pass `available` for items that only apply sometimes (for example "Local model settings").
struct ConfiguredMenuItems<Row: View>: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var menus = MenuStore.shared
    let menu: String
    var available: (String) -> Bool = { _ in true }
    /// Called before a custom item runs (to close the menu).
    var done: () -> Void = {}
    /// Optional look for custom items, so they match the surrounding rows.
    var customRow: ((ResolvedItem, @escaping () -> Void) -> AnyView)? = nil
    @ViewBuilder var row: (ResolvedItem) -> Row

    var body: some View {
        ForEach(menus.shown(menu, available: available)) { item in
            if item.isSeparator {
                MenuDivider()
            } else if item.isCustom, let action = item.custom {
                let run = { done(); MenuActions.run(action, store: store) }
                if let customRow { customRow(item, run) } else { MenuItem(icon: item.icon, title: item.title, action: run) }
            } else {
                row(item)
            }
        }
    }
}
