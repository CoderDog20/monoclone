import XCTest
@testable import MonoClone

/// Ticks and stars must survive changes made on either device.
final class SyncMergeTests: XCTestCase {
    func testChangesFromBothSidesAreKept() {
        let merged = Store.mergeKeys(base: ["a", "b"], local: ["a", "mac"], server: ["a", "b", "phone"])
        XCTAssertEqual(merged, ["a", "mac", "phone"]) // b was removed on the Mac
    }
    func testRemovalOnThePhoneStays() {
        XCTAssertEqual(Store.mergeKeys(base: ["a", "b"], local: ["a", "b"], server: ["a"]), ["a"])
    }
    func testFirstSyncKeepsBothLists() {
        XCTAssertEqual(Store.mergeKeys(base: nil, local: ["mac"], server: ["phone"]), ["mac", "phone"])
    }
}

final class PhoneContinuationTests: XCTestCase {
    func testPhoneOnlyFolderGetsUsableMacDirectoryAndNoForeignThread() throws {
        let json: [String: Any] = ["id": UUID().uuidString, "folder": "/home/user/phone-only-project", "model": ["id": "sonnet", "provider": "claude"], "messages": [["role": "user", "text": "Remember this context"]], "agentSessionID": "pc-only"]
        let session = try XCTUnwrap(SyncCodec.decode(json, existing: nil))
        XCTAssertEqual(session.folder, NSHomeDirectory())
        XCTAssertNil(session.agentSessionID)
        XCTAssertEqual(session.messages.first?.text, "Remember this context")
    }
    func testExistingMacFolderSurvivesPhoneOnlyPath() throws {
        let old = Session(id: UUID(), title: "chat", project: "tmp", folder: NSTemporaryDirectory(), model: ModelOption(id: "sonnet", name: "Sonnet", provider: .claude))
        let json: [String: Any] = ["id": old.id.uuidString, "folder": "/home/user/phone-only-project", "model": ["id": "sonnet", "provider": "claude"]]
        XCTAssertEqual(try XCTUnwrap(SyncCodec.decode(json, existing: old)).folder, old.folder)
    }
}

final class CodeFenceTests: XCTestCase {
    func testLongFenceContainsLiteralShortFenceAndPreservesIndentation() {
        let blocks = CodeFences.parse("Before\n````markdown\n  ```swift\n    let x = 1\n  ```\n````\nAfter")
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[1].language, "markdown")
        XCTAssertEqual(blocks[1].text, "  ```swift\n    let x = 1\n  ```")
        XCTAssertTrue(blocks[1].code)
    }
    func testInlineBackticksDoNotOpenBlocks() {
        let blocks = CodeFences.parse("Use ``` in a sentence.")
        XCTAssertEqual(blocks.count, 1)
        XCTAssertFalse(blocks[0].code)
    }
    func testTildeAndUnclosedStreamingFences() {
        let blocks = CodeFences.parse("  ~~~python\n\n    print('hello')\n")
        XCTAssertEqual(blocks.last?.language, "python")
        XCTAssertEqual(blocks.last?.text, "\n    print('hello')\n")
        XCTAssertEqual(blocks.last?.code, true)
    }
}

final class SyncPayloadTests: XCTestCase {
    func testSameLengthAndEarlierEditsChangeSignature() {
        var chat = Session(folder: "/tmp", model: .fallback)
        chat.messages = [Message(role: .user, text: "cat"), Message(role: .agent, text: "yes")]
        let original = SyncCodec.signature(chat)
        XCTAssertEqual(original, SyncCodec.signature(chat))
        chat.messages[0].text = "dog"
        XCTAssertNotEqual(original, SyncCodec.signature(chat))
        let edited = SyncCodec.signature(chat)
        chat.messages[1].thinking = "thinking changed"
        XCTAssertNotEqual(edited, SyncCodec.signature(chat))
    }
}
