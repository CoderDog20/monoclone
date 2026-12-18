import XCTest
@testable import MonoClone

final class AutoRouteTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let mine = AutoRoute.Source.claude("existing"), second = AutoRoute.Source.claude("second"), codex = AutoRoute.Source.codex

    private func window(_ percent: Double, resetsIn hours: Double = 3) -> UsageWindow { UsageWindow(percent: percent, resetsAt: now.addingTimeInterval(hours * 3600)) }
    private func usage(_ entries: [(AutoRoute.Source, Double, Double)]) -> [String: UsageWindow] {
        var out: [String: UsageWindow] = [:]
        for (source, five, week) in entries { out[source.fiveHourKey] = window(five); out[source.weekKey] = window(week, resetsIn: 90) }
        return out
    }

    func testLeastUsedComesFirstAndBothWindowsCount() {
        // Second has a low 5h reading but a nearly full week: it ranks worse than the other login.
        let u = usage([(mine, 40, 30), (second, 5, 80), (codex, 60, 60)])
        XCTAssertEqual(AutoRoute.pick(from: [mine, second, codex], usage: u, now: now), mine)
    }

    func testCodexIsSlightlyDisfavoured() {
        // 8 points apart: inside the bias, so a Claude login wins. 15 apart: Codex is clearly lower and wins.
        XCTAssertEqual(AutoRoute.pick(from: [mine, codex], usage: usage([(mine, 20, 20), (codex, 12, 12)]), now: now), mine)
        XCTAssertEqual(AutoRoute.pick(from: [mine, codex], usage: usage([(mine, 40, 40), (codex, 10, 10)]), now: now), codex)
    }

    func testExhaustedByEitherWindowIsSkipped() {
        let fiveFull = usage([(mine, 100, 10), (second, 50, 50)])
        XCTAssertEqual(AutoRoute.pick(from: [mine, second], usage: fiveFull, now: now), second)
        let weekFull = usage([(mine, 10, 100), (second, 50, 50)])
        XCTAssertEqual(AutoRoute.pick(from: [mine, second], usage: weekFull, now: now), second)
    }

    func testUsesOneUpBeforeMovingOn() {
        // Second has the lower numbers, but mine was used last and still has room: it stays.
        let u = usage([(mine, 60, 40), (second, 10, 10), (codex, 5, 5)])
        XCTAssertEqual(AutoRoute.pick(from: [mine, second, codex], usage: u, sticky: mine, now: now), mine)
        // Once it is used up the least used of the rest takes over.
        let used = usage([(mine, 100, 40), (second, 30, 10), (codex, 5, 5)])
        XCTAssertEqual(AutoRoute.pick(from: [mine, second, codex], usage: used, sticky: mine, now: now), codex)
    }

    func testAllExhaustedGivesNilAndAResetWindowIsOpenAgain() {
        var u = usage([(mine, 100, 20), (second, 100, 20), (codex, 20, 100)])
        XCTAssertNil(AutoRoute.pick(from: [mine, second, codex], usage: u, now: now))
        u[mine.fiveHourKey] = UsageWindow(percent: 100, resetsAt: now.addingTimeInterval(-60))   // reset a minute ago
        XCTAssertEqual(AutoRoute.pick(from: [mine, second, codex], usage: u, now: now), mine)
    }

    func testUnknownReadingIsNeutral() {
        // Nothing known about the second: it ranks between a low and a high reading.
        let low = usage([(mine, 10, 10)]), high = usage([(mine, 80, 80)])
        XCTAssertEqual(AutoRoute.pick(from: [mine, second], usage: low, now: now), mine)
        XCTAssertEqual(AutoRoute.pick(from: [mine, second], usage: high, now: now), second)
    }

    func testBlockedSourceIsSkippedUntilItsTime() {
        let u = usage([(mine, 10, 10), (second, 50, 50)])
        let blocked = [mine.key: now.addingTimeInterval(600)]
        XCTAssertEqual(AutoRoute.pick(from: [mine, second], usage: u, blocked: blocked, now: now), second)
        XCTAssertEqual(AutoRoute.pick(from: [mine, second], usage: u, blocked: blocked, now: now.addingTimeInterval(700)), mine)
    }

    func testBlockedUntilUsesTheFullWindowsResetOrHalfAnHour() {
        let u = [mine.fiveHourKey: window(96, resetsIn: 2), mine.weekKey: window(40, resetsIn: 90)]
        XCTAssertEqual(AutoRoute.blockedUntil(mine, usage: u, now: now), now.addingTimeInterval(2 * 3600))
        XCTAssertEqual(AutoRoute.blockedUntil(second, usage: u, now: now), now.addingTimeInterval(1800))
    }

    func testLimitMessagesAreRecognised() {
        XCTAssertTrue(AutoRoute.looksRateLimited("5-hour limit reached ∙ resets 3am"))
        XCTAssertTrue(AutoRoute.looksRateLimited("Error: You've hit your usage limit. Try again at 4:12 PM."))
        XCTAssertTrue(AutoRoute.looksRateLimited("You've hit your 5-hour limit · resets 11:10pm (America/Los_Angeles)"))
        XCTAssertFalse(AutoRoute.looksRateLimited("Here is how to set a limit on a loop."))
        XCTAssertFalse(AutoRoute.looksRateLimited("The quota settings are in that file."))
        let reset = try? XCTUnwrap(AutoRoute.Limit(diagnostic: "You’ve hit your 5-hour limit · resets 11:10pm (America/Los_Angeles)", now: now)?.resetsAt)
        XCTAssertEqual(reset, UsageReader.parseReset("11:10pm", zone: "America/Los_Angeles", now: now))
    }

    func testCatalogPriceAndCap() throws {
        let json = #"{"data":[{"id":"qwen/qwen4-max","pricing":{"prompt":"0.000001425","completion":"0.000004275"}},{"id":"x/y","pricing":{"prompt":"0.000002","completion":"0.000006"}}]}"#
        let cap = try XCTUnwrap(AutoRoute.price(inCatalog: Data(json.utf8), id: "qwen/qwen4-max"))
        XCTAssertEqual(cap, ModelPrice(input: 1.425, output: 4.275))
        XCTAssertTrue(AutoRoute.withinCap(cap, cap: cap), "the cap model itself is allowed")
        let dearer = try XCTUnwrap(AutoRoute.price(inCatalog: Data(json.utf8), id: "x/y"))
        XCTAssertFalse(AutoRoute.withinCap(dearer, cap: cap), "either price above the cap is refused")
        XCTAssertFalse(AutoRoute.withinCap(ModelPrice(input: 0.1, output: 4.3), cap: cap))
        XCTAssertNil(AutoRoute.price(inCatalog: Data(json.utf8), id: "missing"))
    }

    func testCloudChoiceKeepsACheapChatModelAndOtherwiseUsesTheCapModel() {
        let cap = ModelPrice(input: 1.425, output: 4.275)
        let cheap = ModelOption(id: "deepseek/x", name: "Cheap", provider: .openrouter)
        let dear = ModelOption(id: "big/y", name: "Dear", provider: .openrouter)
        let prices = ["deepseek/x": ModelPrice(input: 0.02, output: 0.2), "big/y": ModelPrice(input: 5, output: 15)]
        XCTAssertEqual(AutoRoute.cloudChoice(current: cheap, prices: prices, cap: cap), cheap)
        XCTAssertEqual(AutoRoute.cloudChoice(current: dear, prices: prices, cap: cap).id, AutoRoute.capModelID)
        XCTAssertEqual(AutoRoute.cloudChoice(current: ModelOption.fallback, prices: prices, cap: cap).id, AutoRoute.capModelID)
        XCTAssertEqual(AutoRoute.cloudChoice(current: ModelOption.fallback, prices: prices, cap: cap).provider, .openrouter)
    }

    @MainActor func testUsageDeadlineDoesNotWaitForSlowReads() async {
        var started = Set<AutoRoute.Source>()
        var completed = false
        await Store.waitForUsage([mine, codex], timeout: .milliseconds(25)) { source in
            started.insert(source)
            try? await Task.sleep(for: .milliseconds(500))
            completed = true
        }
        XCTAssertEqual(started, [mine, codex])
        XCTAssertFalse(completed)
    }

    @MainActor func testLeadSendKeepsChosenCodexModelAndFullAccess() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cli = dir.appendingPathComponent("codex")
        try """
        #!/bin/sh
        cat >/dev/null
        printf '%s\\n' '{"type":"item.completed","item":{"type":"agent_message","text":"Lead replied."}}'
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let store = Store(load: false)
        let blocked = store.autoBlocked, current = store.autoCurrent
        defer { store.autoBlocked = blocked; store.autoCurrent = current }
        store.autoBlocked = [:]
        store.accounts = store.accounts.filter { $0.kind == .codex }
        store.signIn = [:]
        store.usage = [codex.fiveHourKey: window(10)]
        store.makeRunner = { Runner { _ in cli.path } }
        store.permission = .readOnly
        store.addProject(name: "Fixture", folder: dir.path)
        store.selected = store.sessions[0].id
        let choice = ModelOption(id: "fixture-codex", name: "Fixture", provider: .codex)
        store.chooseModel(choice)
        let key = store.draftKey
        store.setDraft("Check the project", for: key)
        store.submitDraft("Check the project", for: key, includeFiles: true)
        XCTAssertEqual(store.drafts[key], "Check the project")
        for _ in 0..<100 where store.current?.messages.last?.done != true || store.routing.contains(store.sessions[0].id) {
            try await Task.sleep(for: .milliseconds(25))
        }
        let reply = try XCTUnwrap(store.current?.messages.last)
        XCTAssertNil(store.drafts[key])
        XCTAssertEqual(reply.by, choice)
        XCTAssertEqual(reply.requestedPermission, .full)
        XCTAssertTrue(reply.text.contains("Lead replied."))
    }

    @MainActor func testClaudeLimitHandsPartialWorkToCodex() async throws {
        try await checkHandoff(claude: """
        printf '%s\\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"Patched the first file."}]}}'
        printf '%s\\n' '{"type":"result","is_error":true,"result":"You’ve hit your 5-hour limit · resets 11:10pm (America/Los_Angeles)"}'
        exit 0
        """, partial: true)
    }

    @MainActor func testClaudeLimitOnStderrHandsOffWithoutDuplicatingRequest() async throws {
        try await checkHandoff(claude: """
        printf '%s' "You've hit your 5-hour limit · resets 11:10pm (America/Los_Angeles)" >&2
        exit 1
        """, partial: false)
    }

    @MainActor private func checkHandoff(claude: String, partial: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func executable(_ name: String, _ body: String) throws -> String {
            let url = dir.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            return url.path
        }
        let claudePath = try executable("claude", claude)
        let codexPath = try executable("codex", """
        prompt=$(cat)
        case "$prompt" in
          *"Continue the request below"*"Finish the patch"*) ;;
          *) exit 8 ;;
        esac
        printf '%s\\n' '{"type":"item.completed","item":{"type":"agent_message","text":"Codex continued the patch."}}'
        """)
        let store = Store(load: false)
        let oldBlocked = store.autoBlocked, oldCurrent = store.autoCurrent
        defer { store.autoBlocked = oldBlocked; store.autoCurrent = oldCurrent }
        store.autoBlocked = [:]; store.autoCurrent = mine
        store.usage = [mine.fiveHourKey: window(10), codex.fiveHourKey: window(20)]
        store.accounts = store.accounts.filter { $0.id == mine.account || $0.kind == .codex }
        store.signIn = [:]
        var launched: [String] = []
        store.makeRunner = { Runner { name in
            launched.append(name)
            return name == "claude" ? claudePath : codexPath
        } }
        store.model = .fallback
        store.addProject(name: "Fixture", folder: dir.path)
        let session = store.sessions[0]
        store.send("Finish the patch", attachments: [], to: session.id)
        for _ in 0..<100 where store.sessions[0].messages.last?.text.contains("Codex continued") != true {
            try await Task.sleep(for: .milliseconds(25))
        }
        let messages = store.sessions[0].messages
        XCTAssertEqual(launched, ["claude", "codex"])
        XCTAssertEqual(messages.filter { $0.role == .user }.map(\.text), ["Finish the patch"])
        XCTAssertEqual(messages.count, partial ? 3 : 2)
        if partial { XCTAssertTrue(messages[1].text.contains("Patched the first file.")) }
        XCTAssertTrue(messages.last?.text.contains("Codex continued the patch.") == true)
        XCTAssertNotNil(store.autoBlocked[mine.key])
    }

    @MainActor func testNormalChatKeepsChosenModelAndLoginAtLimit() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cli = dir.appendingPathComponent("claude")
        try """
        #!/bin/sh
        printf '%s' "$CLAUDE_CONFIG_DIR" > login
        printf '%s' "You've hit your 5-hour limit" >&2
        exit 1
        """.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let store = Store(load: false)
        store.folder = dir.path
        store.newSession()
        let choice = ModelOption(id: "fixture-claude", name: "Fixture", provider: .claude)
        store.chooseModel(choice)
        store.accounts.append(AccountProfile(id: "second", name: "Account 2", configDirectory: "/tmp/mc-second-login")); store.chooseAccount("second")
        var launched: [String] = []
        store.makeRunner = { Runner { name in
            launched.append(name)
            return cli.path
        } }
        store.send("Check login", attachments: [])
        for _ in 0..<100 where store.current?.messages.last?.done != true {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(launched, ["claude"])
        XCTAssertEqual(store.current?.messages.last?.by, choice)
        XCTAssertEqual(store.current?.accountID, "second")
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("login"), encoding: .utf8),
                       store.accounts.first { $0.id == "second" }?.configDirectory)
        XCTAssertTrue(store.current?.messages.last?.text.contains("5-hour limit") == true)
    }

    @MainActor func testOnlyLiveProjectLeadsCanSwitchSubscriptions() throws {
        let store = Store(load: false)
        let project = store.addProject(name: "Fixture", folder: NSTemporaryDirectory())
        var lead = try XCTUnwrap(store.sessions.first)
        XCTAssertTrue(store.routesLead(lead))
        lead.incognito = true
        XCTAssertFalse(store.routesLead(lead))
        lead.incognito = nil
        lead.side = true
        XCTAssertFalse(store.routesLead(lead))
        store.deleteProject(project.id)
        XCTAssertFalse(store.routesLead(store.sessions[0]))
        store.newSession()
        store.accounts.append(AccountProfile(id: "second", name: "Account 2", configDirectory: "/tmp/mc-second-login")); store.chooseAccount("second")
        let draft = try XCTUnwrap(store.current)
        XCTAssertFalse(store.routesLead(draft))
        XCTAssertEqual(draft.accountID, "second")
    }

    @MainActor func testStoppingTheChatSkipsItsPopup() async {
        let store = Store(load: false)
        let id = UUID()
        async let answer = store.askAndWait(title: "t", question: "q", options: ["Yes", "No"], sessionID: id)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(store.pendingAsks.count, 1)
        store.cancelAsks(for: id)
        let result = await answer
        XCTAssertNil(result)
        XCTAssertTrue(store.pendingAsks.isEmpty)
    }

    @MainActor func testAnsweringReturnsTheChoiceAndLeavesTheNextPopup() async {
        let store = Store(load: false)
        async let first = store.askAndWait(title: "a", question: "q1", options: ["Yes", "No"], sessionID: nil)
        try? await Task.sleep(nanoseconds: 50_000_000)
        async let second = store.askAndWait(title: "b", question: "q2", options: ["Red"], sessionID: nil)
        try? await Task.sleep(nanoseconds: 50_000_000)
        store.answerAsk(store.pendingAsks[0].id, "Yes")
        let a = await first
        XCTAssertEqual(a, "Yes")
        XCTAssertEqual(store.pendingAsks.map(\.question), ["q2"])
        store.answerAsk(store.pendingAsks[0].id, "Red")
        let b = await second
        XCTAssertEqual(b, "Red")
    }
}
