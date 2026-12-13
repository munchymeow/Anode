import XCTest

/// Diagnostics against the real NodeSeek site. They take about a minute each and depend on the network,
/// so they only run when `ANODE_LIVE_PROBE=1` is set for the test process.
final class LiveProbeUITests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1",
                          "Set ANODE_LIVE_PROBE=1 to run the live site probes.")
    }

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

    @MainActor
    func testLiveOpenFirstThread() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let row = app.cells.buttons.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        sleep(2)
        print("TOPIC-ROW: \(row.label)")
        row.tap()
        sleep(12)
        attach(app, "3-thread-after-12s")
        print("THREAD-NAV-TITLE: \(app.navigationBars.element(boundBy: 0).identifier)")
    }

    @MainActor
    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
