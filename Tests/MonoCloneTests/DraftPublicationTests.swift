import XCTest
import Combine
@testable import MonoClone

final class DraftPublicationTests: XCTestCase {
    @MainActor func testDraftPublicationScope() throws {
        let store = Store(load: false)
        let key = UUID()
        var changes = 0
        let observer = store.objectWillChange.sink { changes += 1 }
        var edits = 0
        let editor = store.draftBuffer.objectWillChange.sink { edits += 1 }
        let start = Date()
        for n in 0..<10000 { store.setDraft(String(n), for: key) }
        store.setDraft("9999", for: key)
        withExtendedLifetime((observer, editor)) {
            print("Draft measurements", changes, Date().timeIntervalSince(start))
            XCTAssertEqual(changes, 0)
            XCTAssertEqual(edits, 10000)
            XCTAssertEqual(store.drafts[key], "9999")
        }
    }

    @MainActor func testDraftFlushAndPrivateChat() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = Store(load: false, stateFile: directory.appendingPathComponent("workspace.json"))
        defer { try? FileManager.default.removeItem(at: directory) }
        var session = Session(project: "private", folder: "/tmp", model: .fallback)
        session.incognito = true
        store.sessions = [session]
        store.setDraft("hidden", for: session.id)
        store.setDraft("first", for: Store.homeDraftKey)
        store.setDraft("latest", for: Store.homeDraftKey)
        try await Task.sleep(for: .milliseconds(700))
        func read() throws -> [String:String] {
            try JSONDecoder().decode([String:String].self, from: Data(contentsOf: store.draftsURL))
        }
        XCTAssertEqual(try read(), [Store.homeDraftKey.uuidString: "latest"])
        store.setDraft("quit", for: Store.homeDraftKey)
        store.saveDrafts()
        XCTAssertEqual(try read(), [Store.homeDraftKey.uuidString: "quit"])
        try Data("invalid".utf8).write(to: store.draftsURL)
        store.loadDrafts()
        XCTAssertTrue(store.connectionStatus.contains("Could not load drafts"))
    }
}
