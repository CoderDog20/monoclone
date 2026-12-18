import AppKit
import XCTest
@testable import MonoClone

final class ReplyStreamTests: XCTestCase {
    func testParagraphsAroundToolCallsStayApart() {
        var decoder = EventDecoder(provider: .claude)
        let start = #"{"type":"stream_event","event":{"type":"content_block_start","content_block":{"type":"text"}}}"#
        let delta = { (t: String) in #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":""# + t + #""}}}"# }
        var out = ""
        for line in [start, delta("one"), start, delta("two")] { out += decoder.decode(line).text ?? "" }
        XCTAssertEqual(out, "one\n\ntwo")
    }
    /// The event order captured from a real `claude -p` run with a background command.
    func testAnsweredWithACommandStillRunning() {
        var decoder = EventDecoder(provider: .claude)
        let one = #"{"type":"system","subtype":"background_tasks_changed","tasks":[{"task_id":"a"}]}"#
        XCTAssertEqual(decoder.decode(one).background, 0, "still answering")
        XCTAssertEqual(decoder.decode(#"{"type":"result","subtype":"success","result":"two"}"#).background, 1)
        XCTAssertEqual(decoder.decode(#"{"type":"system","subtype":"background_tasks_changed","tasks":[]}"#).background, 0)
        XCTAssertEqual(decoder.decode(#"{"type":"system","subtype":"init","session_id":"s"}"#).background, 0)
        var message = Message(role: .agent, text: "two", done: false); message.background = 2
        XCTAssertTrue(message.answeredWithCommandsRunning)
        XCTAssertEqual(message.backgroundNote, "2 commands still running")
    }
}

final class DroppedPictureTests: XCTestCase {
    func testADroppedPathBecomesAnAttachment() {
        let path = "/var/folders/x/T/Screenshot 2026-12-08 at 7.39.33 PM.png"
        let found = Attachments.dropped(old: "look ", new: "look " + path)
        XCTAssertEqual(found?.files.first?.path, path)
        XCTAssertEqual(found?.rest, "look ")
        XCTAssertEqual(Attachments.dropped(old: "", new: "'/a/b c.jpg'")?.files.first?.path, "/a/b c.jpg")
    }
    func testOrdinaryTextIsLeftAlone() {
        XCTAssertNil(Attachments.dropped(old: "", new: "please fix /usr/local/bin"))
        XCTAssertNil(Attachments.dropped(old: "/a/b.pn", new: "/a/b.png"), "typing a path is not a drop")
        XCTAssertNil(Attachments.dropped(old: "", new: "see photo.png"))
    }
}

final class ReplyLayoutTests: XCTestCase {
    func testLocalMarkdownLinkRevealsExistingFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("client parity.md")
        try Data().write(to: file)

        for destination in ["<\(file.path):3>", "client%20parity.md", file.absoluteString] {
            let reply = ReplyComposer.build("[Full parity checklist](\(destination))")
            let link = try XCTUnwrap(reply.text.attribute(.link, at: 0, effectiveRange: nil) as? URL)
            XCTAssertEqual(ReplyTextView.localFile(for: link.absoluteString, chatFolder: folder.path), file)
        }
        XCTAssertNil(ReplyTextView.localFile(for: "missing.md", chatFolder: folder.path))
        XCTAssertNil(ReplyTextView.localFile(for: "file://another-host\(file.path)", chatFolder: folder.path))
        XCTAssertNil(ReplyTextView.localFile(for: "other:client%20parity.md", chatFolder: folder.path))
    }

    func testWholeReplyIsOnePieceUnlessAPictureSplitsIt() {
        let reply = "# Title\n\ntext\n\n```swift\nlet a = \"![no](x.png)\"\n```\n\n| a | b |\n|--|--|\n| 1 | 2 |"
        XCTAssertEqual(Markdown.parts(reply).count, 1)
        XCTAssertEqual(Markdown.parts("before\n\n![shot](/tmp/a.png)\n\nafter"), [.words("before\n"), .picture("shot", "/tmp/a.png"), .words("\nafter")])
        let built = ReplyComposer.build(reply)
        XCTAssertEqual(built.codes, ["let a = \"![no](x.png)\""])
        for word in ["Title", "text", "let a", "1", "2"] { XCTAssertTrue(built.text.string.contains(word), word) }
    }
}
