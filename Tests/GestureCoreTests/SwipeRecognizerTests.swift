import XCTest
@testable import GestureCore

final class SwipeRecognizerTests: XCTestCase {
    func event(_ phase: SwipeEvent.Phase, _ x: Double = 0, _ y: Double = 0, eligible: Bool = true, context: String = "window", momentum: Bool = false) -> SwipeEvent {
        .init(phase: phase, x: x, y: y, eligible: eligible, context: context, momentum: momentum)
    }
    func testOneTriggerAndNewLifecycle() {
        var r = SwipeRecognizer()
        XCTAssertNil(r.consume(event(.began)))
        XCTAssertEqual(r.consume(event(.changed, -51)), .next)
        XCTAssertNil(r.consume(event(.changed, -100)))
        XCTAssertNil(r.consume(event(.ended)))
        XCTAssertNil(r.consume(event(.began)))
        XCTAssertEqual(r.consume(event(.changed, 50)), .previous)
    }
    func testRequiresEligibleBeginAndMatchingContext() {
        var r = SwipeRecognizer()
        XCTAssertNil(r.consume(event(.changed, 100)))
        XCTAssertNil(r.consume(event(.began, eligible: false)))
        XCTAssertNil(r.consume(event(.changed, 100)))
        XCTAssertNil(r.consume(event(.began)))
        XCTAssertNil(r.consume(event(.changed, 100, context: "other")))
        XCTAssertNil(r.consume(event(.changed, 100)))
    }
    func testVerticalDiagonalMomentumAndCancel() {
        var r = SwipeRecognizer()
        _ = r.consume(event(.began))
        XCTAssertNil(r.consume(event(.changed, 55, 40)))
        XCTAssertNil(r.consume(event(.changed, 100)))
        _ = r.consume(event(.began))
        XCTAssertNil(r.consume(event(.changed, 0, 60)))
        XCTAssertNil(r.consume(event(.changed, 100)))
        _ = r.consume(event(.began))
        XCTAssertNil(r.consume(event(.changed, 100, momentum: true)))
        XCTAssertNil(r.consume(event(.cancelled)))
        XCTAssertNil(r.consume(event(.changed, 100)))
    }
    func testConfigurableDirectionAndAccumulation() {
        var r = SwipeRecognizer(configuration: .init(threshold: 40, horizontalRatio: 2, positiveX: .next))
        _ = r.consume(event(.began, 10, 1))
        XCTAssertEqual(r.consume(event(.changed, 30, 2)), .next)
        XCTAssertNil(r.consume(event(.ended)))
        XCTAssertNil(r.consume(event(.began)))
        XCTAssertEqual(r.consume(event(.changed, -40, 2)), .previous)
    }
}
