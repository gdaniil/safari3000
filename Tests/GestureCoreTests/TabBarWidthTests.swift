import GestureCore
import XCTest

final class TabBarWidthTests: XCTestCase {
    func testWideColumnCollapsesAndRemembersWidth() {
        XCTAssertEqual(
            tabBarToggle(currentWidth: 260, rememberedExpandedWidth: nil, windowWidth: 1400),
            .collapse(targetWidth: 0, remember: 260)
        )
    }

    func testNarrowColumnExpandsToRememberedWidth() {
        XCTAssertEqual(
            tabBarToggle(currentWidth: 52, rememberedExpandedWidth: 310, windowWidth: 1400),
            .expand(targetWidth: 310)
        )
    }

    func testFallsBackToDefaultWithoutPlausibleMemory() {
        XCTAssertEqual(tabBarToggle(currentWidth: 52, rememberedExpandedWidth: nil, windowWidth: 1400), .expand(targetWidth: 240))
        XCTAssertEqual(tabBarToggle(currentWidth: 52, rememberedExpandedWidth: 80, windowWidth: 1400), .expand(targetWidth: 240))
        XCTAssertEqual(tabBarToggle(currentWidth: 52, rememberedExpandedWidth: .nan, windowWidth: 1400), .expand(targetWidth: 240))
    }

    func testExpansionLeavesRoomForPage() {
        XCTAssertEqual(tabBarToggle(currentWidth: 52, rememberedExpandedWidth: 500, windowWidth: 600), .expand(targetWidth: 240))
        XCTAssertEqual(tabBarToggle(currentWidth: 52, rememberedExpandedWidth: nil, windowWidth: 300), .expand(targetWidth: 180))
    }

    func testRejectsInvalidWidth() {
        XCTAssertNil(tabBarToggle(currentWidth: 0, rememberedExpandedWidth: nil, windowWidth: 1400))
        XCTAssertNil(tabBarToggle(currentWidth: .infinity, rememberedExpandedWidth: nil, windowWidth: 1400))
    }

    func testSplitterValueKeepsObservedOffset() {
        XCTAssertEqual(splitterValue(forWidth: 52, currentWidth: 260, currentSplitterValue: 261), 53)
        XCTAssertEqual(splitterValue(forWidth: 0, currentWidth: 260, currentSplitterValue: 250), 0)
    }
}
