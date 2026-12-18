import XCTest
@testable import MonoClone

final class ChatSurfaceTests: XCTestCase {
    func testNativeTranscriptsKeepPromptsOutOfMessageRows() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in ["Sources/MonoClone/Transcript.swift", "ios/MonoClonePhone/MainView.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            XCTAssertFalse(source.contains(".systemPrompt"), path)
        }
    }

    func testPhoneDropEnclosesMessagesAndComposer() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("ios/MonoClonePhone/Composer.swift"), encoding: .utf8)
        let body = try XCTUnwrap(source.range(of: "var body: some View"))
        let drop = try XCTUnwrap(source.range(of: ".onDrop(of: [.image]"))
        XCTAssertTrue(source[body.upperBound..<drop.lowerBound].contains("MessagesView(draft: text)"))
        XCTAssertTrue(source[body.upperBound..<drop.lowerBound].contains("\n            stack\n        }"))
        XCTAssertEqual(source.components(separatedBy: ".onDrop(").count, 2)
    }

    @MainActor func testRapidDraftsAcrossManySessions() throws {
        let store = Store(load: false)
        store.sessions = (0..<2000).map { Session(project: "test\($0)", folder: "/tmp", model: .fallback) }
        let ids = store.sessions.map(\.id)
        for i in 0..<20000 { store.setDraft(String(i), for: ids[i % ids.count]) }
        for (i, id) in ids.enumerated() { XCTAssertEqual(store.drafts[id], String(18000 + i)) }
        XCTAssertTrue(store.sessions.allSatisfy { $0.messages.isEmpty })
    }
}
