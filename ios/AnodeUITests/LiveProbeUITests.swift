import XCTest

final class LiveProbeUITests: XCTestCase {
    @MainActor
    func testLiveHomeAndLoginPage() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        sleep(20)
        attach(app, "1-home-after-20s")

        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "我的")).allElementsBoundByIndex.last(where: \.isHittable)
        tab?.tap()
        let login = app.buttons["登录或添加账号"]
        XCTAssertTrue(login.waitForExistence(timeout: 10))
        login.tap()
        sleep(25)
        attach(app, "2-login-webview-after-25s")
        let status = app.staticTexts["login.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let note = XCTAttachment(string: "login.status = \(status.label)")
        note.name = "login-status"
        note.lifetime = .keepAlways
        add(note)
        print("LOGIN-STATUS: \(status.label)")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
