import XCTest
@testable import MonoClone

final class CompactTests: XCTestCase {
    func testLevelsByWindowSize() {
        XCTAssertEqual(Compact.level(width: 1280, height: 800), 0)
        XCTAssertEqual(Compact.level(width: 700, height: 700), 1)   // narrow
        XCTAssertEqual(Compact.level(width: 1200, height: 450), 1)  // short
        XCTAssertEqual(Compact.level(width: 400, height: 700), 2)
        XCTAssertEqual(Compact.level(width: 900, height: 300), 2)
    }
    func testSidebarLeavesBelowItsLimit() {
        XCTAssertTrue(639 < Compact.sidebarBelow)
        XCTAssertFalse(700 < Compact.sidebarBelow)
    }
}
