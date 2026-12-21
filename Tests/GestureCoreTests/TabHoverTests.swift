import GestureCore
import XCTest

final class TabHoverTests: XCTestCase {
    private var state = TabHoverIntent()

    private func move(_ time: Double, inside: Bool, width: Double, down: Bool = false) -> TabHoverIntent.Action? {
        state.update(at: time, inside: inside, width: width, mouseDown: down)
    }

    func testAlreadyExpandedNeverRestored() {
        XCTAssertNil(move(0, inside: true, width: 240))
        XCTAssertNil(move(1, inside: true, width: 240))
        XCTAssertNil(move(2, inside: false, width: 240))
        XCTAssertNil(move(3, inside: false, width: 240))
        XCTAssertNil(state.restoreWidth(current: 240))
    }

    func testDwellAndReturnToOriginalWidthOnlyAfterContinuousExit() {
        XCTAssertNil(move(0, inside: true, width: 52.5))
        XCTAssertNil(move(0.1, inside: false, width: 52.5))
        XCTAssertNil(move(1, inside: true, width: 52.5))
        XCTAssertNil(move(1.099, inside: true, width: 52.5))
        XCTAssertEqual(move(1.100, inside: true, width: 52.5), .expand)
        state.didExpand(from: 52.5, to: 210.5)
        XCTAssertNil(move(2, inside: false, width: 210.5))
        XCTAssertNil(move(2.09, inside: true, width: 210.5))
        XCTAssertNil(move(3, inside: false, width: 210.5))
        XCTAssertNil(move(3.099, inside: false, width: 210.5))
        XCTAssertEqual(move(3.100, inside: false, width: 210.5), .restore(52.5))
    }

    func testManualResizeRelinquishesOwnership() {
        state.didExpand(from: 52, to: 240)
        XCTAssertNil(state.restoreWidth(current: 310))
        XCTAssertNil(move(1, inside: false, width: 310, down: true))
        XCTAssertNil(move(2, inside: false, width: 310))
        XCTAssertFalse(state.ownsExpansion)
    }

    func testManualCollapseWaitsForExitAndDragBlocksExpansion() {
        state = TabHoverIntent(waitForExit: true)
        XCTAssertNil(move(0, inside: true, width: 52))
        XCTAssertNil(move(1, inside: true, width: 52))
        XCTAssertNil(move(2, inside: false, width: 52))
        XCTAssertNil(move(3, inside: true, width: 52, down: true))
        XCTAssertNil(move(4, inside: true, width: 52))
        XCTAssertEqual(move(4.2, inside: true, width: 52), .expand)
        XCTAssertNil(move(5, inside: true, width: 52))
        XCTAssertFalse(state.ownsExpansion)
    }
}
