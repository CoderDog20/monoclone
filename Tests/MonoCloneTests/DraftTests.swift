import XCTest
@testable import MonoClone

@MainActor
final class DraftTests: XCTestCase {
    private func temp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("workspace.json")
    }

    func testDraftSurvivesSwitchingChatsAndBack() {
        let store = Store(load: false)
        let a = Session(title: "A", project: "x", folder: "/tmp", model: .fallback)
        let b = Session(title: "B", project: "x", folder: "/tmp", model: .fallback)
        store.sessions = [a, b]
        store.select(a.id)
        store.setDraft("half a thought", for: store.draftKey)
        store.select(b.id)
        XCTAssertNil(store.drafts[store.draftKey])
        // A late write from the old field still lands in chat A, not B.
        store.setDraft("half a thought!", for: a.id)
        XCTAssertNil(store.drafts[b.id])
        store.select(a.id)
        XCTAssertEqual(store.drafts[store.draftKey], "half a thought!")
        store.selected = nil
        XCTAssertNil(store.drafts[store.draftKey])
        store.select(a.id)
        XCTAssertEqual(store.drafts[store.draftKey], "half a thought!")
    }

    func testDraftsAreKeptAcrossRestart() {
        let file = temp()
        let s = Session(title: "A", project: "x", folder: "/tmp", model: .fallback)
        let first = Store(load: false, stateFile: file)
        first.sessions = [s]
        first.setDraft("unsent", for: s.id)
        first.setDraft("home text", for: Store.homeDraftKey)
        first.setDraft("gone chat", for: UUID())
        first.saveDrafts()
        let second = Store(load: false, stateFile: file)
        second.sessions = [s]
        second.loadDrafts()
        XCTAssertEqual(second.drafts[s.id], "unsent")
        XCTAssertEqual(second.drafts[Store.homeDraftKey], "home text")
        XCTAssertEqual(second.drafts.count, 2)
    }

    func testUnsavedStoreNeverPointsAtTheRealWorkspace() {
        let store = Store(load: false)
        XCTAssertFalse(store.stateURL.path.contains("Application Support/MonoClone"))
    }
}
