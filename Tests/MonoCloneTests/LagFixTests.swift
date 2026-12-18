import XCTest
import AppKit
@testable import MonoClone

@MainActor
final class LagFixTests: XCTestCase {
    func testKeyVaultReadsEachAccountOnce() {
        let saved = KeyVault.reader
        defer { KeyVault.reader = saved; KeyVault.forget() }
        var reads = 0
        KeyVault.reader = { account in reads += 1; return account == "none" ? nil : "tok-" + account }
        KeyVault.forget()
        for _ in 0..<100 { XCTAssertEqual(KeyVault.read("sync-token"), "tok-sync-token") }
        for _ in 0..<100 { XCTAssertNil(KeyVault.read("none")) }
        XCTAssertEqual(reads, 2)
        KeyVault.forget()
        _ = KeyVault.read("sync-token")
        XCTAssertEqual(reads, 3)
    }

    private func session(_ title: String, age: TimeInterval, working: Bool = false) -> Session {
        var s = Session(title: title, project: "p", folder: "/tmp", model: .fallback)
        s.messages = [Message(role: .user, text: "hi", created: Date(timeIntervalSince1970: 1_000_000 - age))]
        s.working = working
        return s
    }

    func testSyncedLeadWithoutProjectIDAppearsOnlyUnderProjects() {
        let store = Store(load: false)
        let memo = SidebarMemo()
        var lead = session("Helper bot", age: 2)
        lead.servedBy = "server"
        lead.working = true
        let other = session("Helper bot", age: 5)
        store.sessions = [lead, other]
        func chats() -> [UUID] {
            memo.list(store.sessions, filter: "All sessions", folder: lead.folder, leadIDs: store.projectLeadIDs).map(\.id)
        }
        XCTAssertEqual(chats(), [lead.id, other.id])
        let project = Project(name: "Helper bot", leadChat: lead.id.uuidString)
        store.projects = [project]
        XCTAssertEqual(chats(), [other.id])
        for filter in Sidebar.filters {
            XCTAssertFalse(Sidebar.include(lead, filter.name, folder: lead.folder, leadIDs: store.projectLeadIDs))
        }
        store.openProject(project.id)
        XCTAssertEqual(store.selected, lead.id)
        XCTAssertEqual(store.sessions.count, 2)
        store.projects[0].deleted = true
        XCTAssertEqual(chats(), [lead.id, other.id])
    }

    func testSidebarMemoSortsFiltersAndRecomputesOnlyOnChange() {
        let memo = SidebarMemo()
        var list = [session("old", age: 300), session("new", age: 10), session("mid", age: 100)]
        list.append(Session(title: "blank", project: "p", folder: "/tmp", model: .fallback))
        var out = memo.list(list, filter: "All sessions", folder: "/tmp")
        XCTAssertEqual(out.map(\.title), ["new", "mid", "old"])
        for _ in 0..<50 { out = memo.list(list, filter: "All sessions", folder: "/tmp") }
        XCTAssertEqual(memo.recomputes, 1)
        list[0].title = "renamed"
        XCTAssertEqual(memo.list(list, filter: "All sessions", folder: "/tmp").map(\.title), ["new", "mid", "renamed"])
        XCTAssertEqual(memo.recomputes, 2)
        list[1].working = true
        XCTAssertEqual(memo.list(list, filter: "Working", folder: "/tmp").map(\.title), ["new"])
        list[2].archived = true
        XCTAssertEqual(memo.list(list, filter: "Archived", folder: "/tmp").map(\.title), ["mid"])
        // Streaming words into the last message changes neither the list nor a row.
        let before = memo.recomputes
        list[1].messages[0].text += " more words"
        _ = memo.list(list, filter: "Archived", folder: "/tmp")
        XCTAssertEqual(memo.recomputes, before)
    }

    func testStaleWorkingMarkDoesNotAnimate() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let old = now.addingTimeInterval(-12 * 3600)
        XCTAssertFalse(Ticking.isLive(working: true, hasTask: false, served: false, lastActivity: old, now: now))
        XCTAssertFalse(Ticking.isLive(working: true, hasTask: false, served: true, lastActivity: old, now: now))
        XCTAssertTrue(Ticking.isLive(working: true, hasTask: true, served: false, lastActivity: old, now: now))
        XCTAssertTrue(Ticking.isLive(working: true, hasTask: false, served: false, lastActivity: now.addingTimeInterval(-60), now: now))
        XCTAssertTrue(Ticking.isLive(working: true, hasTask: false, served: true, lastActivity: now.addingTimeInterval(-3600), now: now))
        XCTAssertFalse(Ticking.isLive(working: false, hasTask: true, served: false, lastActivity: now, now: now))
        XCTAssertLessThanOrEqual(1 / Ticking.mascotInterval, 15)
        XCTAssertLessThanOrEqual(1 / Ticking.statusInterval, 4)
    }

    func testStoreLiveOnlyWithATaskOrRecentMark() {
        let store = Store(load: false)
        var s = session("stale", age: 12 * 3600, working: true)
        s.servedBy = nil
        store.sessions = [s]
        XCTAssertFalse(store.isLive(store.sessions[0]))
        XCTAssertFalse(store.hasLiveTask(s.id))
    }

    func testMessageEqualityNoticesAnyChange() {
        let a = Message(role: .agent, text: "hello", done: false)
        var b = a
        XCTAssertEqual(a, b)
        b.text += "!"
        XCTAssertNotEqual(a, b)
        var c = a; c.activities = [AgentActivity(id: "1", title: "t", detail: "d", status: "running")]
        XCTAssertNotEqual(a, c)
    }

    func testThumbsDecodeSmallAndCache() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("thumbs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 1000, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = dir.appendingPathComponent("a.png")
        try rep.representation(using: .png, properties: [:])!.write(to: png)
        let text = dir.appendingPathComponent("b.txt"); try "x".write(to: text, atomically: true, encoding: .utf8)
        XCTAssertNil(Thumbs.cached(png, maxPixel: 300))
        let image = await Thumbs.load(png, maxPixel: 300)
        XCTAssertNotNil(image)
        XCTAssertLessThanOrEqual(image!.representations.first!.pixelsWide, 300)
        XCTAssertNotNil(Thumbs.cached(png, maxPixel: 300))
        let none = await Thumbs.load(text, maxPixel: 300)
        XCTAssertNil(none)
    }
}
