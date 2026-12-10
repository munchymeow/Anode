import XCTest

final class AnodeUITests: XCTestCase {
    @MainActor
    func testGuestCanOpenLocalLibraryAndValuation() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let profile = tab("我的", in: app)
        guard profile.waitForExistence(timeout: 15) else {
            XCTFail("Missing profile tab in the current layout.")
            return
        }
        profile.tap()
        XCTAssertTrue(app.buttons["登录或添加账号"].exists)
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.staticTexts["暂无本地收藏"].waitForExistence(timeout: 5))
        tab("功能栏", in: app).tap()
        app.buttons["VPS 剩余价值"].tap()
        XCTAssertTrue(app.textFields["续费金额"].waitForExistence(timeout: 5))
    }

    @MainActor

    private func tab(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }
}
