import XCTest
import AppKit
import SwiftUI
@testable import MonoClone

final class SidebarHandleTests: XCTestCase {
    private func event(_ type: NSEvent.EventType, x: CGFloat, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 40), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    func testDraggingMovesTheEdgeByTheDistanceTravelled() {
        let handle = SidebarResizeHandle.Handle()
        var seen: [CGFloat] = []
        handle.edge = { 300 }
        handle.onDrag = { seen.append($0) }
        handle.mouseDown(with: event(.leftMouseDown, x: 298))     // grabbed 2 points inside the wall
        handle.mouseDragged(with: event(.leftMouseDragged, x: 348))
        handle.mouseDragged(with: event(.leftMouseDragged, x: 250))
        XCTAssertEqual(seen, [350, 252], "no jump when the wall is grabbed off centre")
        XCTAssertFalse(handle.mouseDownCanMoveWindow, "dragging the wall must never move the window")
        XCTAssertTrue(handle.acceptsFirstMouse(for: nil))
    }

    func testDraggingOutFromAHiddenSidebarOpensIt() {
        let handle = SidebarResizeHandle.Handle()
        var last: CGFloat = 0
        handle.edge = { 0 }                                       // hidden
        handle.onDrag = { last = $0 }
        handle.mouseDown(with: event(.leftMouseDown, x: 3))
        handle.mouseDragged(with: event(.leftMouseDragged, x: 303))
        XCTAssertEqual(SidebarDrag.result(at: last), .shown(300))
    }

    func testDoubleClickToggles() {
        let handle = SidebarResizeHandle.Handle()
        var toggled = 0
        handle.onDoubleClick = { toggled += 1 }
        handle.mouseDown(with: event(.leftMouseDown, x: 5, clicks: 2))
        XCTAssertEqual(toggled, 1)
    }

    func testWidthFollowsTheDragAndIsClamped() {
        XCTAssertEqual(SidebarDrag.width(saved: nil, window: 1000), 220)
        XCTAssertEqual(SidebarDrag.width(saved: 480, window: 1000), 480)
        XCTAssertEqual(SidebarDrag.width(saved: 900, window: 1000), 560)
        XCTAssertEqual(SidebarDrag.result(at: 149), .hidden)
        XCTAssertEqual(SidebarDrag.result(at: 151), .shown(220))
    }

    func testPointerArrivingAtTheScreenEdgePullsTheSidebarOut() {
        // Arrives at the edge from the right with the sidebar hidden.
        XCTAssertTrue(EdgeReveal.shouldReveal(previousX: 120, x: 0, screenMinX: 0, sidebarHidden: true, buttonDown: false))
        // Not while the sidebar is showing, nor while a button is held (dragging it shut against the edge).
        XCTAssertFalse(EdgeReveal.shouldReveal(previousX: 120, x: 0, screenMinX: 0, sidebarHidden: false, buttonDown: false))
        XCTAssertFalse(EdgeReveal.shouldReveal(previousX: 120, x: 0, screenMinX: 0, sidebarHidden: true, buttonDown: true))
        // Resting at the edge after the drag does not reopen it; leaving and coming back does.
        XCTAssertFalse(EdgeReveal.shouldReveal(previousX: 0, x: 0, screenMinX: 0, sidebarHidden: true, buttonDown: false))
        XCTAssertFalse(EdgeReveal.shouldReveal(previousX: 120, x: 30, screenMinX: 0, sidebarHidden: true, buttonDown: false))
        // A screen to the left of the main one has its own edge.
        XCTAssertTrue(EdgeReveal.shouldReveal(previousX: -1800, x: -1919, screenMinX: -1920, sidebarHidden: true, buttonDown: false))
    }
}
