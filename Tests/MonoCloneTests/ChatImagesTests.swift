import XCTest
@testable import MonoClone

final class ChatImagesTests: XCTestCase {
    let png = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    override func setUp() { ChatImages.folder = FileManager.default.temporaryDirectory.appendingPathComponent("mc-pictures-" + UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: ChatImages.folder) }

    func testSameBytesAcrossRecoverySourcesHaveOneName() throws {
        let first = try XCTUnwrap(ChatImages.save(dataURL: png))
        let bytes = try XCTUnwrap(Data(base64Encoded: String(png.split(separator: ",")[1])))
        XCTAssertEqual(first, try ChatImages.save(bytes, ext: "PNG"))
        XCTAssertNotEqual(first, try ChatImages.save(Data("different".utf8), ext: "png"))
    }

    func testSaveShowAndDownload() throws {
        let name = try XCTUnwrap(ChatImages.save(dataURL: png))
        XCTAssertTrue(ChatImages.isName(name))
        let text = "Here it is.\n\n" + ChatImages.markdown(name)
        XCTAssertEqual(ChatImages.names(in: text), [name])
        XCTAssertEqual(ChatImages.plain(text), "Here it is.\n\n[picture]")
        let blocks = MarkdownBlocks.parse("see ![picture](mc-image:\(name)) now")
        guard blocks.count == 3, case .image(_, let source) = blocks[1] else { return XCTFail("expected text, picture, text") }
        let url = try XCTUnwrap(ChatImages.local(source, chatFolder: "/tmp"))
        let downloads = ChatImages.folder.appendingPathComponent("dl")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        XCTAssertEqual(try ChatImages.download(url, to: downloads).lastPathComponent, "picture.png")
        XCTAssertEqual(try ChatImages.download(url, to: downloads).lastPathComponent, "picture 2.png")
    }
    func testOnlyPicturesFromAllowedPlacesAreShown() throws {
        let project = ChatImages.folder.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        XCTAssertNotNil(ChatImages.local("art/a.png", chatFolder: project.path))
        XCTAssertNil(ChatImages.local("/etc/hosts", chatFolder: project.path))
        XCTAssertNil(ChatImages.local("../../../../../../secret.png", chatFolder: project.path))
        XCTAssertNil(ChatImages.local("https://example.com/x.png", chatFolder: project.path))
        XCTAssertNil(ChatImages.local("mc-image:../x.png", chatFolder: project.path))
    }
    /// macOS names screenshots "... 8.36.07<U+202F>PM.png". A model types a normal space, so the link must still find the file.
    func testScreenshotNameWithNarrowSpaceIsFoundFromNormalSpace() throws {
        let project = ChatImages.folder.appendingPathComponent("shots")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let real = project.appendingPathComponent("Screenshot 2026-12-08 at 8.36.07\u{202F}PM.png")
        try Data("x".utf8).write(to: real)
        let typed = project.path + "/Screenshot%202026-12-08%20at%208.36.07%20PM.png"
        let found = try XCTUnwrap(ChatImages.local(typed, chatFolder: project.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: found.path))
    }
    func testCodexPicturesAndImageOnlyModels() throws {
        let home = ChatImages.folder.appendingPathComponent("home"), made = home.appendingPathComponent(".codex/generated_images/t1")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: made.appendingPathComponent("a.png"))
        XCTAssertEqual(ChatImages.codexPictures(thread: "t1", since: Date(), home: home).count, 1)
        XCTAssertEqual(ChatImages.codexPictures(thread: "t1", since: Date().addingTimeInterval(60), home: home), [])
        XCTAssertEqual(ChatImages.codexPictures(thread: "../t1", since: .distantPast, home: home), [])
        let list = ChatImages.imageOnlyModels(from: [["id": "a/b", "name": "B", "architecture": ["input_modalities": ["text"]]], ["id": "a/vector"]])
        XCTAssertEqual(list.map(\.model.id), ["a/b"]); XCTAssertEqual(list[0].facts.outputs, ["image"])
    }
    func testToolImageBlocksAndRolloutFallback() throws {
        let content: [[String: Any]] = [["type": "input_text", "text": "screenshot"], ["type": "input_image", "image_url": png]]
        XCTAssertEqual(ChatImages.toolDataURLs(in: ["output": content]), [png])
        XCTAssertEqual(ChatImages.toolDataURLs(in: ["result": ["content": [["type": "image", "mimeType": "image/png", "data": String(png.split(separator: ",")[1])]]]]), [png])
        XCTAssertEqual(ChatImages.toolDataURLs(in: ["type": "input_image", "image_url": "https://example.com/a.png"]), [])
        let home = ChatImages.folder.appendingPathComponent("rollout-home")
        let directory = home.appendingPathComponent(".codex/sessions/2026/12/08")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let start = Date()
        func record(_ timestamp: Date, kind: String = "function_call_output") throws -> Data {
            let record: [String: Any] = ["timestamp": formatter.string(from: timestamp), "type": "response_item", "payload": ["type": kind, "output": content]]
            return try JSONSerialization.data(withJSONObject: record) + Data("\n".utf8)
        }
        let file = directory.appendingPathComponent("rollout-thread1.jsonl")
        try (record(start.addingTimeInterval(-60)) + record(start.addingTimeInterval(1)) + record(start.addingTimeInterval(2))).write(to: file)
        let pictures = ChatImages.codexToolPictures(thread: "thread1", since: start, home: home)
        XCTAssertEqual(pictures.count, 1, "ignore older turns and duplicate tool results")
        XCTAssertNotNil(NSImage(contentsOf: ChatImages.folder.appendingPathComponent(try XCTUnwrap(pictures.first))))
        XCTAssertEqual(ChatImages.codexToolPictures(thread: "thread1", since: start.addingTimeInterval(10), home: home), [])
    }

    func testImageDataDropWithoutAFileURL() async throws {
        let data = try XCTUnwrap(Data(base64Encoded: String(png.split(separator: ",")[1])))
        let image = try XCTUnwrap(NSImage(data: data))
        let provider = NSItemProvider(object: image)
        let done = expectation(description: "image loaded")
        Attachments.load(provider) { url in
            XCTAssertNotNil(NSImage(contentsOf: url))
            XCTAssertTrue(url.path.hasPrefix(ChatImages.folder.path))
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
    }

    /// A real Codex turn through the app's own runner: MC_IMAGE_TEST=1
    @MainActor func testRealCodexPictureArrivesInTheReply() async throws {
        guard ProcessInfo.processInfo.environment["MC_IMAGE_TEST"] != nil else { throw XCTSkip("set MC_IMAGE_TEST=1") }
        var reply = ""
        let done = expectation(description: "codex")
        let runner = Runner()
        runner.run(model: ModelOption(id: "gpt-6-luna", name: "Luna", provider: .codex), account: nil, prompt: "Make a picture of a small blue ball on grass.", history: [],
                   cwd: NSTemporaryDirectory(), permission: .readOnly, effort: .low, resume: nil, ollamaURL: "", onChunk: { reply += $0 }, onSession: { _ in },
                   approve: { _, _ in false }, onDone: { _ in done.fulfill() })
        await fulfillment(of: [done], timeout: 300)
        let name = try XCTUnwrap(ChatImages.names(in: reply).first, reply)
        XCTAssertNotNil(NSImage(contentsOf: ChatImages.folder.appendingPathComponent(name)))
    }
}
