import XCTest
@testable import STV

@MainActor
final class PlayerAdjustTests: XCTestCase {
    func testPortraitOnlyOuterFifths() {
        let w: CGFloat = 400, e: CGFloat = 36
        XCTAssertNil(PlayerAdjuster.zone(x: 20, width: w, landscape: false, edge: e), "edge-back strip")
        XCTAssertEqual(PlayerAdjuster.zone(x: 60, width: w, landscape: false, edge: e), .brightness)
        XCTAssertNil(PlayerAdjuster.zone(x: 85, width: w, landscape: false, edge: e), "middle 60% for episode paging")
        XCTAssertNil(PlayerAdjuster.zone(x: 115, width: w, landscape: false, edge: e))
        XCTAssertNil(PlayerAdjuster.zone(x: 200, width: w, landscape: false, edge: e))
        XCTAssertNil(PlayerAdjuster.zone(x: 285, width: w, landscape: false, edge: e))
        XCTAssertNil(PlayerAdjuster.zone(x: 315, width: w, landscape: false, edge: e), "middle 60% right boundary")
        XCTAssertEqual(PlayerAdjuster.zone(x: 350, width: w, landscape: false, edge: e), .volume)
    }

    func testRejectsFastPortraitFlicksForEpisodePaging() {
        XCTAssertTrue(PlayerAdjuster.shouldBeginAdjust(velocity: CGPoint(x: 10, y: -300), landscape: false))
        XCTAssertFalse(PlayerAdjuster.shouldBeginAdjust(velocity: CGPoint(x: 10, y: -1200), landscape: false), "fast flick should page episodes")
        XCTAssertFalse(PlayerAdjuster.shouldBeginAdjust(velocity: CGPoint(x: 300, y: -200), landscape: false), "mostly horizontal")
        XCTAssertTrue(PlayerAdjuster.shouldBeginAdjust(velocity: CGPoint(x: 10, y: -1200), landscape: true), "landscape has no episode paging")
    }
    func testLandscapeReservesMiddleForEpisodePaging() {
        let w: CGFloat = 900, e: CGFloat = 36
        XCTAssertNil(PlayerAdjuster.zone(x: 10, width: w, landscape: true, edge: e))
        XCTAssertEqual(PlayerAdjuster.zone(x: 100, width: w, landscape: true, edge: e), .brightness)
        XCTAssertNil(PlayerAdjuster.zone(x: 300, width: w, landscape: true, edge: e), "middle 60%")
        XCTAssertNil(PlayerAdjuster.zone(x: 450, width: w, landscape: true, edge: e), "middle 60%")
        XCTAssertNil(PlayerAdjuster.zone(x: 600, width: w, landscape: true, edge: e), "middle 60%")
        XCTAssertEqual(PlayerAdjuster.zone(x: 800, width: w, landscape: true, edge: e), .volume)
        XCTAssertNil(PlayerAdjuster.zone(x: 899, width: w, landscape: true, edge: e), "system edge")
    }
    func testBrightnessClampAndRestore() {
        let a = PlayerAdjuster()
        let orig = UIScreen.main.brightness
        a.begin(.brightness)
        a.change(.brightness, fraction: 5)
        XCTAssertEqual(a.hud?.value, 1)
        a.change(.brightness, fraction: -5)
        XCTAssertEqual(a.hud?.value, 0)
        a.restoreBrightness()
        XCTAssertEqual(UIScreen.main.brightness, orig, accuracy: 0.01)
    }
}
