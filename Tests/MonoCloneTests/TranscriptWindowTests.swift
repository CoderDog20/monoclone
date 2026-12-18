import XCTest
@testable import MonoClone

final class TranscriptWindowTests: XCTestCase {
    func testStreamingWorkIsBounded() {
        for count in 10000..<11000 {
            var visits = 0
            let page = TranscriptWindow(count: count, limit: 40) { visits += 1; return $0 == 0 }
            XCTAssertEqual(visits, 40)
            XCTAssertEqual(page.turn, count-40..<count)
            XCTAssertTrue(page.history.isEmpty)
        }
    }

    func testPagingAndSearchKeepOrder() {
        for count in [0, 1, 40, 41, 10000] {
            for limit in [40, 80, 10000] {
                let page = TranscriptWindow(count: count, limit: limit) { $0.isMultiple(of: 2) }
                XCTAssertEqual(Array(page.history) + Array(page.turn), Array((0..<count).suffix(limit)))
                if count > 1 { XCTAssertEqual(page.turn.lowerBound, (count-1)/2*2) }
            }
        }
    }
}
