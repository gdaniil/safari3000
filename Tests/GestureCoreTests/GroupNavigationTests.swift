import GestureCore
import XCTest

final class GroupNavigationTests: XCTestCase {
    func testAdjacentNamedGroups() {
        XCTAssertEqual(adjacentGroupIndex(in: .next, currentIndex: 1, groupCount: 3), 2)
        XCTAssertEqual(adjacentGroupIndex(in: .previous, currentIndex: 1, groupCount: 3), 0)
    }

    func testStopsAtBothBoundaries() {
        XCTAssertNil(adjacentGroupIndex(in: .previous, currentIndex: 0, groupCount: 3))
        XCTAssertNil(adjacentGroupIndex(in: .next, currentIndex: 2, groupCount: 3))
        XCTAssertNil(adjacentGroupIndex(in: .next, currentIndex: 0, groupCount: 1))
    }

    func testRejectsMissingSelection() {
        XCTAssertNil(adjacentGroupIndex(in: .next, currentIndex: 0, groupCount: 0))
        XCTAssertNil(adjacentGroupIndex(in: .previous, currentIndex: -1, groupCount: 3))
        XCTAssertNil(adjacentGroupIndex(in: .previous, currentIndex: 3, groupCount: 3))
    }
}
