import XCTest
@testable import MonoClone

final class UsageTests: XCTestCase {
    func testClaudeRateLimitEventGivesTwoWindows() throws {
        let line = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","unifiedWindows":{"five_hour":{"utilization":0.76,"resetsAt":1796538600,"status":"allowed"},"seven_day":{"utilization":0.35,"resetsAt":1796659200,"status":"allowed"}}}}"#
        var decoder = EventDecoder(provider: .claude)
        let update = decoder.decode(line)
        XCTAssertEqual(update.usage["5h"]?.percent ?? 0, 76, accuracy: 0.001)
        XCTAssertEqual(update.usage["week"]?.percent ?? 0, 35, accuracy: 0.001)
        XCTAssertEqual(update.usage["5h"]?.resetsAt, Date(timeIntervalSince1970: 1796538600))
    }

    func testCodexRateLimitsMapPrimaryToFiveHourAndSecondaryToWeek() throws {
        let line = #"{"type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":96.0,"window_minutes":300,"resets_at":1796544006},"secondary":{"used_percent":24.0,"window_minutes":10080,"resets_at":1796925835}}}}"#
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        let windows = UsageReader.codexWindows(json)
        XCTAssertEqual(windows["5h"]?.percent, 96)
        XCTAssertEqual(windows["week"]?.percent, 24)
    }

    func testCodexLatestReadsNewestLogTail() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-" + UUID().uuidString)
        let day = root.appendingPathComponent("2026/12/05")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = #"{"payload":{"rate_limits":{"primary":{"used_percent":10,"window_minutes":300,"resets_at":1}}}}"#
        let new = #"{"payload":{"rate_limits":{"primary":{"used_percent":55,"window_minutes":300,"resets_at":2}}}}"#
        try (old + "\n" + #"{"payload":{"type":"other"}}"# + "\n" + new + "\n" + #"{"payload":{"type":"other"}}"# + "\n")
            .write(to: day.appendingPathComponent("rollout-2026-12-05T10-00-00-abc.jsonl"), atomically: true, encoding: .utf8)
        XCTAssertEqual(UsageReader.codexLatest(root: root)["5h"]?.percent, 55)
        XCTAssertEqual(UsageReader.codexLatest(sessionID: "abc", root: root)["5h"]?.percent, 55)
        XCTAssertTrue(UsageReader.codexLatest(sessionID: "nope", root: root).isEmpty)
    }

    func testWindowShowsZeroOnceResetTimePasses() {
        let window = UsageWindow(percent: 80, resetsAt: Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(window.shownPercent(at: Date(timeIntervalSince1970: 999)), 80)
        XCTAssertEqual(window.shownPercent(at: Date(timeIntervalSince1970: 1000)), 0)
        XCTAssertEqual(UsageFormat.remaining(until: Date(timeIntervalSince1970: 1000 + 4 * 3600 + 24 * 60), now: Date(timeIntervalSince1970: 1000)), "4h 24m")
        XCTAssertEqual(UsageFormat.remaining(until: Date(timeIntervalSince1970: 1000), now: Date(timeIntervalSince1970: 1000)), "reset")
    }

    func testSlashMatching() {
        let all = SlashCommands.app + [SlashCommand(name: "ponytail", detail: "", kind: .skill)]
        XCTAssertEqual(SlashCommands.matches("/", all: all).count, all.count)
        XCTAssertEqual(SlashCommands.matches("/pla", all: all).first?.name, "plan")
        XCTAssertTrue(SlashCommands.matches("/plan now", all: all).isEmpty)
        XCTAssertTrue(SlashCommands.matches("hello", all: all).isEmpty)
        XCTAssertEqual(SlashCommands.matches("/pony", all: all).first?.kind, .skill)
    }

    func testModelListDefaultsAndTicking() {
        let store = Store(load: false)
        let cloud = ModelOption(id: "vendor/cheap", name: "Cheap", provider: .openrouter)
        store.models.append(cloud)
        XCTAssertFalse(store.isEnabled(cloud), "cloud models start unticked")
        XCTAssertTrue(store.isEnabled(ModelOption.all[1]), "built-in models start listed")
        let saved = UserDefaults.standard.stringArray(forKey: "enabledModels.v1")
        defer { UserDefaults.standard.set(saved, forKey: "enabledModels.v1") }
        store.setEnabled(cloud, true)
        XCTAssertTrue(store.isEnabled(cloud))
        XCTAssertTrue(store.listedModels.contains(cloud))
        store.setEnabled(cloud, false)
        XCTAssertFalse(store.listedModels.contains(cloud))
        XCTAssertTrue(store.isEnabled(ModelOption.all[1]), "other models keep their state")
    }

    func testPriceFormatting() {
        XCTAssertEqual(ModelPrice.format(0.09), "$0.090")
        XCTAssertEqual(ModelPrice.format(0.5), "$0.50")
        XCTAssertEqual(ModelPrice.format(0), "free")
    }
}

final class FormattingAndPromptTests: XCTestCase {
    func testClaudeCostParsing() throws {
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 3% used · resets Dec 6 at 3:29am (America/Los_Angeles)
        Current week (all models): 37% used · resets Dec 7 at 7:59am (America/Los_Angeles)
        """
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 22, minute: 30))!
        let found = UsageReader.parseClaudeCost(text, now: now)
        XCTAssertEqual(found["5h"]?.percent, 3)
        XCTAssertEqual(found["week"]?.percent, 37)
        let five = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: try XCTUnwrap(found["5h"]?.resetsAt))
        XCTAssertEqual([five.year, five.month, five.day, five.hour, five.minute], [2026, 12, 6, 3, 29])
        let timeOnly = UsageReader.parseReset("3:29am", zone: "America/Los_Angeles", now: now)
        XCTAssertEqual(calendar.component(.day, from: try XCTUnwrap(timeOnly)), 6)
    }

    func testTablesListsQuotesAndHeadings() {
        let table = MarkdownBlocks.parse("| Model | Price |\n|:--|--:|\n| A | $1 |\n| B | $2 |")
        guard case .table(let header, let rows, let alignments) = table.first else { return XCTFail("expected a table") }
        XCTAssertEqual(header, ["Model", "Price"])
        XCTAssertEqual(rows, [["A", "$1"], ["B", "$2"]])
        XCTAssertEqual(alignments, [.leading, .trailing])

        let mixed = MarkdownBlocks.parse("Intro\n- one\n  - nested\n2. two\n> quoted\n---\n## Head")
        XCTAssertEqual(mixed.count, 5)
        guard case .list(let items) = mixed[1] else { return XCTFail("expected a list") }
        XCTAssertEqual(items.map(\.text), ["one", "nested", "two"])
        XCTAssertEqual(items.map(\.indent), [0, 1, 0])
        if case .heading(let level, let text) = mixed[4] { XCTAssertEqual(level, 2); XCTAssertEqual(text, "Head") } else { XCTFail("expected heading") }
        // A lone pipe in prose is not a table.
        if case .text = MarkdownBlocks.parse("a | b").first {} else { XCTFail("expected text") }
    }

    func testSystemPromptReachesEachProvider() throws {
        let claude = CLICommand.make(model: ModelOption.all[1], account: nil, permission: .readOnly, effort: .medium, resume: nil, systemPrompt: "Be brief.")
        let at = try XCTUnwrap(claude.arguments.firstIndex(of: "--append-system-prompt"))
        XCTAssertEqual(claude.arguments[at + 1], "Be brief.")
        let none = CLICommand.make(model: ModelOption.all[1], account: nil, permission: .readOnly, effort: .medium, resume: nil)
        XCTAssertFalse(none.arguments.contains("--append-system-prompt"))
    }

    func testEffortSliderStopsFollowTheModel() {
        XCTAssertEqual(Effort.menu(for: .codex, cachedCodexLevels: ["low", "medium", "high", "xhigh", "max", "ultra"]).count, 6)
        XCTAssertEqual(Effort.menu(for: .openrouter).count, 3)
        XCTAssertTrue(Effort.menu(for: .ollama).isEmpty)
    }
}

final class SessionBehaviorTests: XCTestCase {
    func testLaunchOpensNoTabs() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = Store(load: false, stateFile: file)
        first.newSession()
        first.sessions[0].messages.append(Message(role: .user, text: "Saved chat"))
        first.persist()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let again = Store(load: false, stateFile: file)
        again.loadWorkspaceFile()
        XCTAssertEqual(again.sessions.first?.id, first.selected)
        XCTAssertNil(again.selected)
    }
    func testRepeatedNewDoesNotPileUpBlankSessions() {
        let store = Store(load: false)
        store.newSession(); store.newSession(); store.newSession()
        XCTAssertEqual(store.sessions.count, 1)
        store.newSession(incognito: true); store.newSession(incognito: true)
        XCTAssertEqual(store.sessions.count, 2, "one normal and one incognito blank session")
        XCTAssertEqual(store.sessions.filter { $0.incognito == true }.count, 1)
    }

    func testClosingABlankOrIncognitoSessionRemovesIt() {
        let store = Store(load: false)
        store.newSession()
        store.close(store.sessions[0].id)
        XCTAssertTrue(store.sessions.isEmpty)
        store.newSession(incognito: true)
        store.sessions[0].messages.append(Message(role: .user, text: "secret"))
        store.close(store.sessions[0].id)
        XCTAssertTrue(store.sessions.isEmpty, "incognito sessions leave no trace once closed")
    }

    func testIncognitoUsesNoSavingFlags() {
        let claude = CLICommand.make(model: ModelOption.all[1], account: nil, permission: .readOnly, effort: .medium, resume: nil, incognito: true)
        XCTAssertTrue(claude.arguments.contains("--no-session-persistence"))
        let codex = CLICommand.make(model: ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex), account: nil, permission: .readOnly, effort: .medium, resume: nil, incognito: true)
        XCTAssertTrue(codex.arguments.contains("--ephemeral"))
        let normal = CLICommand.make(model: ModelOption.all[1], account: nil, permission: .readOnly, effort: .medium, resume: nil)
        XCTAssertFalse(normal.arguments.contains("--no-session-persistence"))
    }
}

final class ImportTests: XCTestCase {
    func testMonocodeRowConversion() throws {
        let blocks = """
        [{"id":"u1","role":"user","text":"hello","sentAt":1796527163693,"turnModel":{"name":"GPT-6.1-Sol","id":"codex:gpt-6.1-sol"}},
         {"id":"t1","role":"tool","tool":{"nativeName":"commandExecution"},"text":"ls -la","sentAt":"1796527170993"},
         {"id":"a1","role":"assistant","text":"hi there","sentAt":1796527180000},
         {"id":"s1","role":"system","notice":"x","text":"ignore me","sentAt":1796527181000},
         {"id":"u2","role":"user","text":"internal","internal":true}]
        """
        let session = try XCTUnwrap(MonocodeImport.convert(.init(id: "ed22c2f1aaaaaaaabbbbbbbbccccdddd", cwd: "/Users/x", harness: "codex", model: "codex:gpt-6.1-sol",
                                                               title: "Build", blocks: blocks, createdMs: 1796527163693, archived: false, account: "default")))
        XCTAssertEqual(session.messages.map(\.text), ["hello", "hi there"])
        XCTAssertEqual(session.messages[1].activities?.first?.title, "Ran command")
        XCTAssertEqual(session.model.id, "gpt-6.1-sol"); XCTAssertEqual(session.model.name, "GPT-6.1-Sol")
        XCTAssertEqual(session.importedFrom, "monocode:ed22c2f1aaaaaaaabbbbbbbbccccdddd")
        XCTAssertEqual(MonocodeImport.stableUUID("ed22c2f1aaaaaaaabbbbbbbbccccdddd"), MonocodeImport.stableUUID("ed22c2f1aaaaaaaabbbbbbbbccccdddd"))
        let saved = ProviderRegistry.accounts
        ProviderRegistry.accounts = [AccountProfile(id: "existing", name: "Account 1"), AccountProfile(id: "second", name: "Account 2")]
        defer { ProviderRegistry.accounts = saved }
        let heartbeat = try XCTUnwrap(MonocodeImport.convert(.init(id: "00", cwd: "/", harness: "claude", model: "claude:haiku", title: "MonoRobot · Heartbeat",
                                                                  blocks: "[{\"role\":\"user\",\"text\":\"ping\"}]", createdMs: 0, archived: false, account: "account-1")))
        XCTAssertEqual(heartbeat.archived, true); XCTAssertEqual(heartbeat.accountID, "second"); XCTAssertEqual(heartbeat.model.name, "Claude Haiku")
    }
}

final class SyncCodecTests: XCTestCase {
    func testRoundTripKeepsContent() throws {
        var s = Session(title: "Chat", project: "p", folder: "/tmp/p", model: ModelOption(id: "sonnet", name: "Claude Sonnet", provider: .claude))
        var user = Message(role: .user, text: "hello"); user.created = Date(timeIntervalSince1970: 100)
        var agent = Message(role: .agent, text: "| a | b |\n|---|---|\n| 1 | 2 |"); agent.created = Date(timeIntervalSince1970: 101)
        agent.activities = [AgentActivity(id: "t1", title: "Bash", detail: "ls", status: "completed")]
        s.messages = [user, agent]; s.agentSessionID = "mac-only"
        let json = SyncCodec.encode(s, updated: 5)
        XCTAssertNil(json["agentSessionID"])
        let data = try JSONSerialization.data(withJSONObject: json)
        let back = SyncCodec.decode(try JSONSerialization.jsonObject(with: data) as! [String: Any], existing: nil)
        XCTAssertEqual(back?.id, s.id)
        XCTAssertEqual(back?.messages.map(\.text), ["hello", "| a | b |\n|---|---|\n| 1 | 2 |"])
        XCTAssertEqual(back?.messages.last?.activities?.first?.title, "Bash")
        XCTAssertEqual(back?.model.provider, .claude)
        XCTAssertNil(back?.agentSessionID)
        XCTAssertEqual(SyncCodec.signature(back!), SyncCodec.signature(s))
    }
}

final class TPSTests: XCTestCase {
    @MainActor func testFinalStatsSetTokensPerSecond() {
        let store = Store(load: false)
        let id = UUID()
        store.noteStats(id, "qwen3:4b · 12 in · 80 out · 41.5 tok/s · loaded in 1.2s")
        XCTAssertEqual(store.tps[id] ?? 0, 41.5, accuracy: 0.001)
        store.noteStats(id, "no rate here")
        XCTAssertEqual(store.tps[id] ?? 0, 41.5, accuracy: 0.001)
    }
}

final class MirrorTests: XCTestCase {
    private func makeProject() throws -> String {
        let base = NSTemporaryDirectory() + "mirror-test-" + UUID().uuidString
        let fm = FileManager.default
        try fm.createDirectory(atPath: base + "/src", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: base + "/node_modules/x", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: base + "/Thing.app/Contents", withIntermediateDirectories: true)
        try "a".write(toFile: base + "/src/a.swift", atomically: true, encoding: .utf8)
        try "r".write(toFile: base + "/README.md", atomically: true, encoding: .utf8)
        try "skip".write(toFile: base + "/node_modules/x/b.js", atomically: true, encoding: .utf8)
        try "skip".write(toFile: base + "/Thing.app/Contents/x", atomically: true, encoding: .utf8)
        try "skip".write(toFile: base + "/.DS_Store", atomically: true, encoding: .utf8)
        return base
    }
    @MainActor func testSelectedAndEmptyProjectFoldersAreReadyBeforeFirstTurn() {
        let store = Store(load: false)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        let base = source
        store.folder = base
        store.projects = [Project(name: "new", folder: base + "/Sources"), Project(name: "retired", folder: base + "/Tests", deleted: true)]
        store.mirrorPriority = [base + "/Sources", base + "/Sources"]
        XCTAssertEqual(store.mirrorCandidates, [base + "/Sources", base])
        store.mirrorPriority = []
        XCTAssertEqual(store.mirrorCandidates, [base, base + "/Sources"])
    }

    func testProjectScopeAndPrivateFiles() {
        let home = NSHomeDirectory()
        for path in [home + "/", home + "/GitHub", home + "/.ssh", home + "/GitHub/.."] {
            XCTAssertFalse(ProjectMirror.eligible(path))
        }
        for name in [".git/config", "app/.env.local", ".ssh/id_ed25519", "key.pem", "secrets.json", ".aws/config", "app/.env"] {
            XCTAssertTrue(ProjectMirror.isExcluded(name), name)
        }
        XCTAssertFalse(ProjectMirror.isExcluded("Sources/File.swift"))
        XCTAssertTrue(RemoteRun.failure(status: 422, away: false, retryAfter: nil, body: nil).text.contains("Project folder unavailable"))
    }

    func testManifestSkipsBuildAndDependencyFolders() throws {
        let base = try makeProject(); defer { try? FileManager.default.removeItem(atPath: base) }
        let files = try XCTUnwrap(ProjectMirror.manifest(base))
        XCTAssertEqual(Set(files.keys), ["src/a.swift", "README.md"])
    }
    func testPackAndUnpackRoundTrip() throws {
        let base = try makeProject(); defer { try? FileManager.default.removeItem(atPath: base) }
        let copy = NSTemporaryDirectory() + "mirror-copy-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: copy, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(atPath: copy) }
        let data = try ProjectMirror.pack(base, ["src/a.swift", "README.md"])
        try ProjectMirror.unpack(data, into: copy)
        XCTAssertEqual(try String(contentsOfFile: copy + "/src/a.swift"), "a")
        XCTAssertEqual(try String(contentsOfFile: copy + "/README.md"), "r")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy + "/node_modules"))
    }
    func testBroadFoldersAreNeverCopied() {
        let home = NSHomeDirectory()
        for path in ["/", home, home + "/Desktop", home + "/Documents", home + "/Library/Application Support"] { XCTAssertFalse(ProjectMirror.eligible(path), path) }
    }
    func testRootEncodingMatchesServerFormat() {
        XCTAssertEqual(ProjectMirror.encodedRoot("/Users/a b/GitHub/x"), "%2FUsers%2Fa%20b%2FGitHub%2Fx")
    }
}
