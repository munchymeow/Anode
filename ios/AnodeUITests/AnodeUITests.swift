import XCTest

final class AnodeUITests: XCTestCase {
    @MainActor
    func testGuestCanOpenLocalLibraryAndValuation() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 10))
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.buttons["登录或添加账号"].exists)
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.staticTexts["暂无本地收藏"].waitForExistence(timeout: 5))
        app.tabBars.buttons["功能栏"].tap()
        app.buttons["VPS 剩余价值"].tap()
        XCTAssertTrue(app.textFields["续费金额"].waitForExistence(timeout: 5))
    }
}
