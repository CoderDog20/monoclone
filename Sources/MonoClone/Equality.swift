import SwiftUI


/// A row that is drawn again only when its key changes, so rows that did not change are skipped while another one streams.
struct EquatableRow<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    let content: () -> Content
    var body: some View { content() }
    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
}

/// What the sidebar list shows, in order. The result is recomputed only when something it shows changes.
final class SidebarMemo {
    /// Every field the sidebar filters, sorts or draws a row from.
    struct Item: Equatable {
        let id: UUID
        let title: String
        let touched: Date
        let working: Bool
        let archived: Bool?
        let incognito: Bool?
        let side: Bool?
        let projectID: String?
        let folder: String
        let model: ModelOption
        let servedBy: String?
        let empty: Bool
        let background: Int?
        let lastDone: Bool?
        init(_ s: Session) {
            id = s.id; title = s.title; touched = s.touched; working = s.working; archived = s.archived; incognito = s.incognito
            side = s.side; projectID = s.projectID; folder = s.folder; model = s.model; servedBy = s.servedBy
            empty = s.messages.isEmpty; background = s.messages.last?.background; lastDone = s.messages.last?.done
        }
    }
    private var key: [Item] = []
    private var leadIDs: Set<UUID> = []
    private var filter = "", folder = ""
    private var result: [Session] = []
    private(set) var recomputes = 0

    func list(_ sessions: [Session], filter: String, folder: String, leadIDs: Set<UUID> = []) -> [Session] {
        let items = sessions.map(Item.init)
        if items == key, leadIDs == self.leadIDs, filter == self.filter, folder == self.folder { return result }
        self.leadIDs = leadIDs
        key = items; self.filter = filter; self.folder = folder; recomputes += 1
        result = sessions.filter { Sidebar.include($0, filter, folder: folder, leadIDs: leadIDs) }.sorted { $0.touched > $1.touched }
        return result
    }
}
