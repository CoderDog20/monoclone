import XCTest
@testable import MonoClone

final class ProviderTests: XCTestCase {
    func testFirstRunHasOneClaudeAndOneCodex() {
        let list = AccountProfile.defaults
        XCTAssertEqual(list.map(\.kind), [.claude, .codex])
        XCTAssertEqual(list.map(\.name), ["Claude Code", "Codex"])
    }

    func testAccountCRUD() {
        var list = AccountProfile.defaults
        let a = list.addAccount(kind: .claude)
        let b = list.addAccount(kind: .claude)
        XCTAssertEqual([a.name, b.name], ["Claude Code 2", "Claude Code 3"])
        XCTAssertEqual(Set(list.map(\.id)).count, list.count, "ids are unique")
        list.moveAccount(b.id, by: -3)
        XCTAssertEqual(list.first?.id, b.id)
        list.moveAccount(b.id, by: -5)
        XCTAssertEqual(list.first?.id, b.id, "moving past the start stays at the start")
        list.removeAccount(a.id)
        XCTAssertFalse(list.contains { $0.id == a.id })
        list[0].enabled = false
        XCTAssertFalse(list.enabledAccounts.contains { $0.id == b.id })
        list[0].colorHex = "112233"
        XCTAssertNotNil(AppearanceColor.color(list[0].colorHex ?? ""))
    }

    func testProviderConfigRoundTripAndKeys() throws {
        var config = ProviderConfig.default
        config.accounts.addAccount(kind: .codex, configDirectory: "/tmp/codex-two")
        config.specs.append(CLIProviderSpec(id: "mine", name: "Mine", command: "mine", args: "{prompt}"))
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(ProviderConfig.self, from: data), config)
        XCTAssertEqual(config.accounts[1].loginKey, "codex", "default Codex keeps its older key")
        XCTAssertEqual(config.accounts[1].usageKey("5h"), "codex:5h")
        XCTAssertEqual(config.accounts[2].loginKey, "codex:codex-2")
        XCTAssertEqual(config.accounts[0].usageKey("week"), "claude:existing:week")
    }

    func testOldSavedWorkspaceMigration() throws {
        let old = """
        [{"id":"existing","name":"Someone · existing login"},{"id":"father","name":"Someone Else · separate login","configDirectory":"/tmp/x"},{"id":"third","name":"Work"}]
        """
        let decoded = try JSONDecoder().decode([AccountProfile].self, from: Data(old.utf8))
        XCTAssertTrue(decoded.allSatisfy { $0.kind == .claude && $0.enabled }, "older files have no kind")
        let migrated = ProviderConfig.migrate(saved: decoded)
        XCTAssertEqual(migrated.map(\.id), ["existing", "father", "third", "codex"])
        XCTAssertEqual(migrated.map(\.name), ["Account 1", "Account 2", "Work", "Codex"])
        XCTAssertEqual(migrated[1].configDirectory, "/tmp/x")
    }

    func testAccountOnlyAppliesToItsOwnProvider() {
        let claude = AccountProfile(id: "c", name: "C", configDirectory: "/tmp/claude-dir")
        let codex = AccountProfile(id: "x", name: "X", configDirectory: "/tmp/codex-dir", kind: .codex)
        let forCodex = CLICommand.make(model: ModelOption(id: "gpt", name: "gpt", provider: .codex), account: claude, permission: .readOnly, effort: .medium, resume: nil)
        XCTAssertNil(forCodex.environment["CLAUDE_CONFIG_DIR"])
        let own = CLICommand.make(model: ModelOption(id: "gpt", name: "gpt", provider: .codex), account: codex, permission: .readOnly, effort: .medium, resume: nil)
        XCTAssertEqual(own.environment["CODEX_HOME"], "/tmp/codex-dir")
    }

    func testOrchestratorUsesTheUsersAccounts() {
        let accounts = [AccountProfile(id: "a1", name: "Main"), AccountProfile(id: "a2", name: "Backup", enabled: false),
                        AccountProfile(id: "codex", name: "Codex", kind: .codex), AccountProfile(id: "g1", name: "Gemini", kind: .antigravity, cliID: "antigravity")]
        let prompt = Orchestrator.leadPrompt(project: Project(name: "P"), accounts: accounts)
        XCTAssertTrue(prompt.contains("\"a1\" (Main") && prompt.contains("\"g1\" (Gemini"))
        XCTAssertFalse(prompt.contains("\"a2\""), "disabled accounts are not offered")
        let reply = """
        ```delegate
        {"worker": "g1", "objective": "one"}
        ```
        ```delegate
        {"worker": "codex", "objective": "two"}
        ```
        ```delegate
        {"worker": "Main", "objective": "three"}
        ```
        ```delegate
        {"worker": "a2", "objective": "four (disabled falls back)"}
        ```
        """
        let briefs = Orchestrator.parse(reply, accounts: accounts)
        XCTAssertEqual(briefs.map(\.worker.id), ["g1", "codex", "a1", "a1"])
    }

    func testAntigravityCommand() {
        let model = ModelOption(id: "some-model", name: "x", provider: .antigravity)
        let command = CLICommand.make(model: model, account: nil, permission: .full, effort: .high, resume: "conv-1", prompt: "do it", cwd: "/tmp")
        XCTAssertEqual(command.executable, "agy")
        XCTAssertEqual(command.arguments, ["-p", "do it", "--output-format", "text", "--model", "some-model", "--effort", "high", "--conversation", "conv-1", "--dangerously-skip-permissions"])
        XCTAssertEqual(command.spec?.usesStdin, false)
        let bare = CLICommand.make(model: ModelOption(id: "default", name: "x", provider: .antigravity), account: nil, permission: .readOnly, effort: .medium, resume: nil, prompt: "hi", cwd: "/tmp")
        XCTAssertFalse(bare.arguments.contains("--model"), "no model id drops the flag")
        XCTAssertFalse(bare.arguments.contains("--conversation"))
        XCTAssertEqual(Array(bare.arguments.suffix(2)), ["--mode", "plan"])
    }

    func testCustomCLICommandAndStdin() {
        var spec = CLIProviderSpec(id: "tool", name: "Tool", command: "tool", args: "run --model {model} --dir \"{cwd}\"", env: ["TOOL_HOME": "~/x"], configEnvVar: "TOOL_CONFIG")
        spec.permissionArgs[Permission.autoEdits.rawValue] = "--edit"
        let saved = ProviderRegistry.specs
        ProviderRegistry.specs = [.antigravity, spec]
        defer { ProviderRegistry.specs = saved }
        let account = AccountProfile(id: "t1", name: "Tool", configDirectory: "/tmp/tool-config", kind: .custom, cliID: "tool")
        let model = spec.modelOption("m1")
        XCTAssertEqual(model.id, "tool::m1")
        let command = CLICommand.make(model: model, account: account, permission: .autoEdits, effort: .low, resume: nil, systemPrompt: "Be brief", prompt: "hi", cwd: "/my dir")
        XCTAssertEqual(command.arguments, ["run", "--model", "m1", "--dir", "/my dir", "--edit"])
        XCTAssertEqual(command.environment["TOOL_CONFIG"], "/tmp/tool-config")
        XCTAssertFalse(command.environment["TOOL_HOME"]?.hasPrefix("~") ?? true)
        XCTAssertTrue(command.spec?.usesStdin == true)
        XCTAssertEqual(command.promptPrefix, "Be brief\n\n")
        let missing = CLICommand.make(model: ModelOption(id: "nope::m", name: "x", provider: .custom), account: nil, permission: .readOnly, effort: .low, resume: nil)
        XCTAssertEqual(missing.executable, "")
    }

    func testPlainAndStreamJSONDecoding() {
        var plain = EventDecoder(provider: .custom, mode: .plain)
        XCTAssertEqual(plain.decode("hello").text, "hello\n")
        var stream = EventDecoder(provider: .antigravity, mode: .streamJSON)
        XCTAssertEqual(stream.decode(#"{"type":"init","conversation_id":"c9"}"#).sessionID, "c9")
        XCTAssertEqual(stream.decode(#"{"type":"step_update","step":{"type":"agent_response","response":"Done"}}"#).text, "Done\n\n")
        let end = stream.decode(#"{"type":"result","status":"SUCCESS","response":"Done"}"#)
        XCTAssertNil(end.text, "the final response is not repeated")
        XCTAssertTrue(end.finished)
        var failing = EventDecoder(provider: .antigravity, mode: .streamJSON)
        let bad = failing.decode(#"{"type":"result","status":"ERROR","error":"boom"}"#)
        XCTAssertTrue(bad.failed); XCTAssertEqual(bad.text, "\nError: boom")
    }

    @MainActor func testStoreAccountSelectionByProvider() {
        let store = Store(load: false)
        store.addAccount(kind: .antigravity)
        let agy = store.accounts.first { $0.kind == .antigravity }
        XCTAssertNotNil(agy)
        let model = ModelOption(id: "m", name: "m", provider: .antigravity)
        XCTAssertEqual(store.account(for: model, preferred: "existing")?.id, agy?.id, "an account of another provider is never used")
        XCTAssertTrue(store.providerModels.contains { $0.provider == .antigravity })
        XCTAssertNil(store.account(for: ModelOption(id: "o", name: "o", provider: .ollama), preferred: nil))
        store.removeAccount(agy?.id ?? "")
        XCTAssertFalse(store.providerModels.contains { $0.provider == .antigravity })
    }
}
