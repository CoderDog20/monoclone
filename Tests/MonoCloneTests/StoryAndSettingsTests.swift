import XCTest
@testable import MonoClone

final class StoryTagTests: XCTestCase {
    func testStoryRequestsAndContinuations() {
        XCTAssertTrue(StoryTags.isStory(["tell me a story about a fox"]))
        XCTAssertTrue(StoryTags.isStory(["write a story", "keep going"]))
        XCTAssertFalse(StoryTags.isStory(["how tall is Everest?"]))
        XCTAssertFalse(StoryTags.isStory(["write a story", "what is 2+2?"]))
    }
    func testTagsGoEvenWhenSplitAcrossPieces() {
        let said = "[fictional] The fox ran [likely] home. **[confirmed]**\n[speculation] It slept [3] hours."
        for size in [1, 3, 7, 500] {
            let stripper = StoryTags.Stripper()
            var out = "", rest = Substring(said)
            while !rest.isEmpty { out += stripper.feed(String(rest.prefix(size))); rest = rest.dropFirst(size) }
            out += stripper.end()
            XCTAssertEqual(out, "The fox ran home.\nIt slept [3] hours.", "piece size \(size)")
        }
    }
}

final class SettingsSyncTests: XCTestCase {
    @MainActor func testLocalFullAccessDefaultSurvivesSettingsSync() {
        let defaults = UserDefaults.standard
        let savedPermission = defaults.object(forKey: Pref.defaultPermission)
        let savedBase = defaults.object(forKey: SettingsSync.baseKey)
        defer {
            defaults.set(savedPermission, forKey: Pref.defaultPermission)
            defaults.set(savedBase, forKey: SettingsSync.baseKey)
        }
        defaults.set(Permission.full.rawValue, forKey: Pref.defaultPermission)
        defaults.set(["permission": SettingsSync.text("auto")!], forKey: SettingsSync.baseKey)
        let store = Store(load: false)
        for _ in 0..<2 {
            let merged = store.mergeSettings(server: ["permission": "readOnly"])
            XCTAssertEqual(store.permission, .full)
            XCTAssertNil(merged.push["permission"])
            defaults.set(merged.base, forKey: SettingsSync.baseKey)
        }
    }

    func testWhoWins() {
        XCTAssertEqual(SettingsSync.settle(base: nil, local: "a", server: "b").adopt, "b")   // first sync: the server
        XCTAssertEqual(SettingsSync.settle(base: nil, local: "a", server: nil).push, "a")
        XCTAssertEqual(SettingsSync.settle(base: "a", local: "b", server: "a").push, "b")    // changed here
        XCTAssertEqual(SettingsSync.settle(base: "a", local: "a", server: "c").adopt, "c")   // changed on the phone
        XCTAssertEqual(SettingsSync.settle(base: "a", local: "a", server: nil).push, "a")   // an older server dropped it
        let same = SettingsSync.settle(base: "a", local: "a", server: "a")
        XCTAssertNil(same.push); XCTAssertNil(same.adopt)
    }
    func testNamesMatchTheServer() {
        XCTAssertEqual(SettingsSync.effortName(.xhigh), "xhigh")
        XCTAssertEqual(SettingsSync.effort("medium"), .medium)
        XCTAssertEqual(SettingsSync.permission("autoEdits"), .autoEdits)
    }
    func testPhoneContextIsCappedForThisMac() {
        let defaults = UserDefaults(suiteName: "monoclone.test.settings")!
        defer { defaults.removePersistentDomain(forName: "monoclone.test.settings") }
        SettingsSync.apply(options: ["num_ctx": 131072, "temperature": 0.4], to: defaults)
        XCTAssertEqual(SettingsSync.localOptions(defaults), ["num_ctx": 32768, "temperature": 0.4])
    }
}

@MainActor final class SettingsLaunchTests: XCTestCase {
    func testStartUpDefaultsDoNotOverwriteTheOtherDevice() {
        let saved = UserDefaults.standard.dictionary(forKey: SettingsSync.baseKey)
        defer { UserDefaults.standard.set(saved, forKey: SettingsSync.baseKey) }
        UserDefaults.standard.set(["effort": SettingsSync.text("high")!], forKey: SettingsSync.baseKey)
        let store = Store(load: false)
        store.effort = .medium                                      // what a fresh launch holds
        let first = store.mergeSettings(server: ["effort": "high"])
        XCTAssertNil(first.push["effort"])
        XCTAssertEqual(store.effort, .high)
        UserDefaults.standard.set(first.base, forKey: SettingsSync.baseKey)
        store.effort = .low                                         // a real choice afterwards is sent
        XCTAssertEqual(store.mergeSettings(server: ["effort": "high"]).push["effort"] as? String, "low")
    }
}

@MainActor final class ModelStaysPickedTests: XCTestCase {
    /// Sonnet 5.5 is the app's default model. Choosing it after another model must not be read as "no choice".
    func testPickingTheDefaultModelIsNotUndoneByTheNextSync() {
        let saved = UserDefaults.standard.dictionary(forKey: SettingsSync.baseKey)
        defer { UserDefaults.standard.set(saved, forKey: SettingsSync.baseKey) }
        let gpt: [String: String] = ["provider": "codex", "id": "gpt-6.1-sol", "name": "GPT-6.1-Sol"]
        let gptText = SettingsSync.text(gpt)!
        UserDefaults.standard.set(["model": gptText], forKey: SettingsSync.baseKey)
        let store = Store(load: false)
        store.settingsSettled = true
        store.models.append(ModelOption(id: "gpt-6.1-sol", name: "GPT-6.1-Sol", provider: .codex))
        store.chooseModel(ModelOption.fallback)
        let merged = store.mergeSettings(server: ["model": gpt])
        XCTAssertEqual(store.model, ModelOption.fallback)
        XCTAssertNotNil(merged.push["model"])
    }
}

@MainActor final class DroppedChatImportTests: XCTestCase {
    func testDroppedChatIsAddedOnceAndKept() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mc-drop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("imports"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var chat = Session(folder: "/tmp", model: .fallback)
        chat.title = "Dropped"; chat.importedFrom = "test:1"
        chat.messages = [Message(role: .user, text: "hi")]
        let file = dir.appendingPathComponent("imports/a.json")
        try JSONEncoder().encode(chat).write(to: file)
        let store = Store(load: false, stateFile: dir.appendingPathComponent("workspace.json"))
        store.importDroppedChats()
        XCTAssertEqual(store.sessions.filter { $0.importedFrom == "test:1" }.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("imports/done/a.json").path))
        try JSONEncoder().encode(chat).write(to: file)          // same chat again: skipped
        store.importDroppedChats()
        XCTAssertEqual(store.sessions.filter { $0.importedFrom == "test:1" }.count, 1)
    }
}

@MainActor final class WriterModelTests: XCTestCase {
    func testReplyKeepsTheModelThatWroteItAndSurvivesSaving() throws {
        let gpt = ModelOption(id: "gpt-6.1-sol", name: "GPT-6.1-Sol", provider: .codex)
        var reply = Message(role: .agent, text: "hi", by: gpt)
        let back = try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(reply))
        XCTAssertEqual(back.by, gpt)
        reply.by = nil
        XCTAssertNil(try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(reply)).by)   // older replies still load
        // A sync that replaces the chat keeps the writer.
        var chat = Session(folder: "/tmp", model: .fallback)
        chat.messages = [Message(role: .agent, text: "hi", by: gpt)]
        var wire = SyncCodec.encode(chat, updated: 1)
        wire["messages"] = (wire["messages"] as! [[String: Any]])
        let decoded = SyncCodec.decode(wire, existing: chat)
        XCTAssertEqual(decoded?.messages.first?.by, gpt)
    }
}
