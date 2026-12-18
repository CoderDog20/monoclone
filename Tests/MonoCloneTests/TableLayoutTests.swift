import XCTest
@testable import MonoClone

final class TableLayoutTests: XCTestCase {
    func testSmallTableKeepsNaturalWidths() {
        XCTAssertEqual(TableLayout.widths(natural: [50, 80], available: 700), [50, 80])
    }
    func testShortColumnsKeepTheirWidthAndLongOnesShareTheRest() {
        XCTAssertEqual(TableLayout.widths(natural: [100, 900, 60], available: 700), [100, 540, 60])
        XCTAssertEqual(TableLayout.widths(natural: [900, 800, 100], available: 700), [300, 300, 100])
    }
}
