import XCTest
@testable import MonoClone

final class MacAuditTests: XCTestCase {
    func testLegacyNotesSeedOneFolderAndStayBackedUp() throws {
        let suite = "MonoCloneNotesTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("old notes", forKey: "projectNotes")
        XCTAssertEqual(WorkspaceNotes.read(folder: "/one", defaults: defaults), "old notes")
        XCTAssertEqual(WorkspaceNotes.read(folder: "/two", defaults: defaults), "")
        WorkspaceNotes.save("different", folder: "/two", defaults: defaults)
        WorkspaceNotes.save("", folder: "/one", defaults: defaults)
        XCTAssertEqual(WorkspaceNotes.read(folder: "/one", defaults: defaults), "")
        XCTAssertEqual(WorkspaceNotes.read(folder: "/two", defaults: defaults), "different")
        XCTAssertEqual(defaults.string(forKey: "projectNotes"), "old notes")
    }

    @MainActor func testSharingRequiresMatchingOptIn() {
        XCTAssertFalse(UsageHistoryView.allowsAutoShare(approved: "", server: "", configured: true))
        XCTAssertFalse(UsageHistoryView.allowsAutoShare(approved: "a", server: "b", configured: true))
        XCTAssertFalse(UsageHistoryView.allowsAutoShare(approved: "a", server: "a", configured: false))
        XCTAssertTrue(UsageHistoryView.allowsAutoShare(approved: "a", server: "a", configured: true))
    }

    @MainActor func testCancelKeepsDraftAndFilesInOriginalChat() throws {
        let store = Store(load: false)
        let dir = FileManager.default.temporaryDirectory
        store.addProject(name: "Test", folder: dir.path)
        let id = try XCTUnwrap(store.sessions.first?.id)
        store.selected = id
        store.setDraft("work", for: id)
        store.draftAttachments = [dir]
        store.submitDraft("work", for: id, includeFiles: true)
        let token = try XCTUnwrap(store.routeTokens[id])
        store.submitDraft("work", for: id, includeFiles: true)
        XCTAssertNil(store.queued[id])
        store.selected = nil
        XCTAssertTrue(store.draftAttachments.isEmpty)
        store.cancelRoute(id)
        store.selected = id
        XCTAssertEqual(store.drafts[id], "work")
        XCTAssertEqual(store.draftAttachments, [dir])
        store.submitDraft("work", for: id, includeFiles: true)
        XCTAssertNotEqual(store.routeTokens[id], token)
        store.cancelRoute(id)
        XCTAssertTrue(store.sessions[0].messages.isEmpty)
    }

    @MainActor func testComposerRecomputesInlineFit() {
        let long = String(repeating: "word ", count: 10)
        XCTAssertTrue(ComposerLayout.stacks(long, available: 120))
        XCTAssertFalse(ComposerLayout.stacks("word", available: 120))
        XCTAssertFalse(ComposerLayout.stacks(long, available: 800))
        XCTAssertTrue(ComposerLayout.stacks("a\nb", available: 800))
        XCTAssertTrue(ComposerLayout.stacks("", available: 59))
    }

    func testWalkPausesTurnsAndStaysInBounds() {
        func step(_ time: Double) -> MascotStep { MascotStep(seconds: time, width: 80) }
        XCTAssertEqual(step(0.5).x, 30)
        XCTAssertTrue(step(0.5).right)
        for time in [1.01, 1.3] {
            XCTAssertEqual(step(time).x, 60)
            XCTAssertEqual(step(time).frame, 0)
        }
        XCTAssertFalse(step(1.85).right)
        XCTAssertEqual(step(1.85).x, 30, accuracy: 0.001)
        for time in [2.36, 2.65] {
            XCTAssertEqual(step(time).x, 0)
            XCTAssertEqual(step(time).frame, 0)
        }
        XCTAssertTrue(step(2.8).right)
        for width in [10.0, 20, 20.5, 350] {
            for tick in 0...450 {
                let x = MascotStep(seconds: Double(tick) / 30, width: width).x
                XCTAssertTrue((0...max(0, width - 20)).contains(x))
            }
        }
    }

    func testEverySpriteHasFeetOnSameLastRow() {
        for sprite in Mascot.all {
            for frame in 0...1 {
                let rows = sprite.rows(frame)
                XCTAssertEqual(rows.count, 8)
                XCTAssertEqual(rows.map(\.count).max(), 10)
                XCTAssertTrue(rows.last?.contains("#") == true)
            }
        }
    }
}
