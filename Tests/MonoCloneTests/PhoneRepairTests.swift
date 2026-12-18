import XCTest
import AppKit
@testable import MonoClone

final class PhoneRepairTests: XCTestCase {
    func testElapsedMinutesAndSeconds() {
        let samples: [(Double, String)] = [(0, "0s"), (59, "59s"), (60, "1m 0s"), (61, "1m 1s"), (301, "5m 1s"), (3600, "60m 0s")]
        for (seconds, expected) in samples { XCTAssertEqual(ElapsedTime.text(seconds), expected) }
    }

    func testDraftNeverAppearsInAnySessionFilter() {
        var draft = Session(project: "tmp", folder: "/tmp", model: .fallback)
        for filter in Sidebar.filters { XCTAssertFalse(Sidebar.include(draft, filter.name, folder: "/tmp")) }
        draft.messages = [Message(role: .user, text: "sent")]
        XCTAssertTrue(Sidebar.include(draft, "All sessions", folder: "/tmp"))
    }

    func testFullChatDropSharesComposerAttachments() throws {
        let store = Store(load: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note.txt")
        try Data("attachment".utf8).write(to: file)
        let provider = NSItemProvider(contentsOf: file)!
        let loaded = expectation(description: "drop reaches shared draft")
        store.receiveAttachments([provider])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            XCTAssertEqual(store.draftAttachments.count, 1)
            XCTAssertEqual(store.draftAttachments.first?.lastPathComponent, "note.txt")
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 3)
    }
}
