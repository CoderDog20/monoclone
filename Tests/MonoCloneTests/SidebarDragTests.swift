import XCTest
@testable import MonoClone

final class SidebarDragTests: XCTestCase {
    func testDraggingTheEdgeResizesAndHides() {
        XCTAssertEqual(SidebarDrag.result(at: 20), .hidden)
        XCTAssertEqual(SidebarDrag.result(at: 180), .shown(220))
        XCTAssertEqual(SidebarDrag.result(at: 300), .shown(300))
        XCTAssertEqual(SidebarDrag.result(at: 900), .shown(560))
    }
}
