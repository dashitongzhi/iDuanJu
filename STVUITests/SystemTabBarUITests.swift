import XCTest

/// The native (system) tab bar is the app's root navigation: it must exist, carry every root
/// page, hide while a page is pushed on top of it, and come back — still on the same tab —
/// when the user swipes back to the root.
///
/// Launched through `STV_TAB` so the test starts on 我的 without depending on the home feed.
final class SystemTabBarUITests: XCTestCase {
    func testSystemTabsHideOnPushAndRestoreOnReturn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["STV_TAB"] = "3"   // 我的 (root tabs: 首页 / 找剧 / 可选音乐 / 我的)
        app.launch()
        let tabs = app.tabBars.firstMatch
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        XCTAssertFalse(tabs.buttons["TVBox"].exists)
        for title in ["首页", "找剧", "我的"] {
            XCTAssertTrue(tabs.buttons[title].exists, "missing native tab \(title)")
        }
        XCTAssertFalse(tabs.buttons["搜索"].exists)
        XCTAssertTrue(tabs.buttons["我的"].isSelected)

        let sources = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "片源管理")).firstMatch
        sources.tap()
        // Pushed one level deep: the tab bar gives the screen to the page.
        let hidden = NSPredicate(format: "exists == false")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: hidden, evaluatedWith: tabs)], timeout: 5), .completed)

        // Swipe back from the edge to pop to the root.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo:
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        XCTAssertTrue(tabs.waitForExistence(timeout: 5))
        XCTAssertTrue(tabs.buttons["我的"].isSelected)

        // The bar is live again: 找剧 switches tabs cleanly, 我的 goes back to the profile.
        tabs.buttons["找剧"].tap()
        XCTAssertTrue(tabs.buttons["找剧"].isSelected)
        tabs.buttons["我的"].tap()
        XCTAssertTrue(sources.waitForExistence(timeout: 5))
    }
}
