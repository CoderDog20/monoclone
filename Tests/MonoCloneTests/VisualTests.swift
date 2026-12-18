import XCTest
import AppKit
import SwiftUI
@testable import MonoClone

/// Offline checks for the pass-5 visual logic. No windows are created.
final class VisualTests: XCTestCase {
    func testSendButtonModes() {
        XCTAssertEqual(Composer.sendMode(working: false, canSend: false, waitingOnCommands: false), .send)
        XCTAssertEqual(Composer.sendMode(working: true, canSend: false, waitingOnCommands: false), .stop)
        XCTAssertEqual(Composer.sendMode(working: true, canSend: true, waitingOnCommands: false), .send)
        XCTAssertEqual(Composer.sendMode(working: true, canSend: false, waitingOnCommands: true), .send,
                       "A finished reply with a command running is not a reply to stop")
    }

    func testSessionFilters() {
        let folder = "/tmp/project-a"
        var working = Session(project: "a", folder: folder, model: ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex)); working.working = true
        var archived = Session(project: "a", folder: folder, model: ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex)); archived.archived = true
        var other = Session(project: "b", folder: "/tmp/project-b", model: ModelOption(id: "gpt-6.2-sol", name: "GPT-6.2-Sol", provider: .codex))
        working.messages = [Message(role: .user, text: "sent")]
        archived.messages = [Message(role: .user, text: "sent")]
        other.messages = [Message(role: .user, text: "sent")]
        let all = [working, archived, other]
        func names(_ filter: String) -> [UUID] { all.filter { Sidebar.include($0, filter, folder: folder) }.map(\.id) }
        XCTAssertEqual(names("All sessions"), [working.id, other.id])
        XCTAssertEqual(names("This folder"), [working.id])
        XCTAssertEqual(names("Working"), [working.id])
        XCTAssertEqual(names("Archived"), [archived.id])
    }

    func testSettingsSearchFindsPagesByKeyword() {
        typealias Page = ConnectionSettings.SettingsPage
        XCTAssertEqual(Page.allCases.filter { $0.matches("mascot") }, [.appearance])
        XCTAssertEqual(Page.allCases.filter { $0.matches("ollama") }, [.local])
        XCTAssertEqual(Page.allCases.filter { $0.matches("") }.count, Page.allCases.count)
        XCTAssertEqual(Page(rawValue: "Accounts"), .accounts, "openSettings targets use raw values")
        XCTAssertEqual(Page(rawValue: "Models"), .models)
        XCTAssertEqual(Page.allCases.filter { $0.matches("word wrap") }, [.general])
        XCTAssertEqual(Page.allCases.filter { $0.matches("default permission") }, [.chat])
        XCTAssertEqual(Page(rawValue: "Appearance"), .appearance, "Sidebar mascot opens this page")
    }
}
