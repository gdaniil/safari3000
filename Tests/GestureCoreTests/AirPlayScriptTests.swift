import GestureCore
import XCTest

final class AirPlayScriptTests: XCTestCase {
    func testRepliesAreParsed() {
        XCTAssertEqual(AirPlayScript.Result("requested"), .requested(streamOnly: false))
        XCTAssertEqual(AirPlayScript.Result("stream"), .requested(streamOnly: true))
        XCTAssertEqual(AirPlayScript.Result("frame:https://player.example/embed/1"),
                       .embeddedPlayer(URL(string: "https://player.example/embed/1")!))
        XCTAssertEqual(AirPlayScript.Result("none"), .noVideo)
        XCTAssertEqual(AirPlayScript.Result(nil), .noVideo)
    }

    func testOnlyWebAddressesAreOpened() {
        for reply in ["frame:file:///etc/hosts", "frame:javascript:alert(1)", "frame:https:", "frame:"] {
            XCTAssertEqual(AirPlayScript.Result(reply), .noVideo, reply)
        }
    }
}
