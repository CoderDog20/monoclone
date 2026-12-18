import XCTest
@testable import MonoClone

/// A chat arriving from your server is put in place after a wait on the network, during which the list can change.
final class ChatKeepingTests: XCTestCase {
    private func chat(_ title: String) -> Session {
        var s = Session(project: "p", folder: "/tmp", model: ModelOption(id: "m", name: "m", provider: .ollama))
        s.title = title; s.messages = [Message(role: .user, text: title)]
        return s
    }
    @MainActor func testAChatStartedDuringTheWaitIsNotOverwritten() {
        let store = Store(load: false)
        let old = chat("old")
        store.sessions = [old]
        let before = SyncCodec.signature(old)
        let mine = chat("just started")
        store.sessions.insert(mine, at: 0)   // you press New while the other chat is downloading
        var newer = old; newer.title = "from your server"
        XCTAssertTrue(store.adopt(newer, ifStill: before))
        XCTAssertEqual(store.sessions.map(\.title), ["just started", "from your server"])
    }
    @MainActor func testAChatYouChangedDuringTheWaitKeepsYourChange() {
        let store = Store(load: false)
        let old = chat("old")
        let before = SyncCodec.signature(old)
        var edited = old; edited.messages.append(Message(role: .user, text: "more"))
        store.sessions = [edited]
        XCTAssertFalse(store.adopt(chat("stale"), ifStill: before), "a chat that is not here yet must be expected to be new")
        var newer = old; newer.title = "from your server"
        XCTAssertFalse(store.adopt(newer, ifStill: before))
        XCTAssertEqual(store.sessions[0].messages.count, 2)
    }
    @MainActor func testANewChatIsAddedOnce() {
        let store = Store(load: false)
        let new = chat("phone chat")
        XCTAssertTrue(store.adopt(new, ifStill: nil))
        XCTAssertFalse(store.adopt(new, ifStill: nil))
        XCTAssertEqual(store.sessions.count, 1)
    }
    @MainActor func testManualModelChoiceSurvivesStaleSync() {
        let store = Store(load: false)
        var old = chat("model choice")
        old.model = ModelOption(id: "shared-id", name: "Codex", provider: .codex)
        store.sessions = [old]; store.selected = old.id; store.model = old.model
        let signature = SyncCodec.signature(old)
        let claude = ModelOption(id: "shared-id", name: "Claude", provider: .claude)
        store.chooseModel(claude)
        XCTAssertEqual(store.model, claude)
        XCTAssertEqual(store.current?.model, claude)
        XCTAssertFalse(store.adopt(old, ifStill: signature))
        XCTAssertEqual(store.current?.model, claude)
    }

    @MainActor func testManualModelChoiceWinsFirstSettingsSync() {
        let saved = UserDefaults.standard.object(forKey: SettingsSync.baseKey)
        defer { UserDefaults.standard.set(saved, forKey: SettingsSync.baseKey) }
        UserDefaults.standard.removeObject(forKey: SettingsSync.baseKey)
        let store = Store(load: false)
        let claude = ModelOption(id: "sonnet", name: "Sonnet", provider: .claude)
        store.chooseModel(claude)
        let merged = store.mergeSettings(server: ["model": ["provider": "codex", "id": "gpt", "name": "GPT"]])
        XCTAssertEqual(store.model, claude)
        XCTAssertEqual((merged.push["model"] as? [String: String])?["provider"], "claude")
    }

}
