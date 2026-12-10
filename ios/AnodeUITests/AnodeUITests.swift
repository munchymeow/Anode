import XCTest

final class AnodeUITests: XCTestCase {
    @MainActor
    func testGuestCanOpenAccountPageAndLocalLibrary() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()

        let login = app.descendants(matching: .any)["account.login"].firstMatch
        guard openTab("我的", expecting: login, in: app) else { return }
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.staticTexts["暂无本地收藏"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testLoginSheetOpensWithStatusLine() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()

        let login = app.descendants(matching: .any)["account.login"].firstMatch
        guard openTab("我的", expecting: login, in: app) else { return }
        login.tap()
        XCTAssertTrue(app.staticTexts["login.status"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["已完成登录"].exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(login.waitForExistence(timeout: 5))
    }

    @MainActor
    private func openTab(_ label: String, expecting destination: XCUIElement, in app: XCUIApplication) -> Bool {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
        guard query.firstMatch.waitForExistence(timeout: 20) else {
            XCTFail("Missing tab \(label).")
            return false
        }
        // iPad exposes overlapping parent and child accessibility elements for a floating tab.
        // Confirm the destination after tapping its visual center instead of trusting an AX role.
        for _ in 0..<3 {
            if destination.exists { return true }
            guard let tab = query.allElementsBoundByIndex.last(where: \.isHittable) else { continue }
            let frame = tab.frame.intersection(app.frame)
            guard !frame.isNull && !frame.isEmpty else { continue }
            let center = CGVector(dx: frame.midX - app.frame.minX, dy: frame.midY - app.frame.minY)
            app.coordinate(withNormalizedOffset: .zero).withOffset(center).tap()
            if destination.waitForExistence(timeout: 7) { return true }
        }
        XCTFail("Tab \(label) never displayed its destination.")
        return false
    }
}
