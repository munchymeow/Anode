import XCTest

/// Read-only walk through the signed-in app on a real device. It never taps a button that writes to the site.
/// Opt in with `ANODE_LIVE_PROBE=1`. Screenshots are attached to the test result.
final class DeviceReadFlowUITests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1",
                          "Set ANODE_LIVE_PROBE=1 to run the live site probes.")
        continueAfterFailure = true
    }

    @MainActor
    func testSignedInReadingFlow() {
        let app = XCUIApplication()
        app.launch()

        // 1. Home feed
        let firstTopic = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic.")).firstMatch
        XCTAssertTrue(firstTopic.waitForExistence(timeout: 40), "No topic row appeared on the home feed")
        shot(app, "01-home")
        XCTAssertFalse(app.staticTexts["访客 RSS"].exists, "Home still shows the guest RSS feed")
        print("FLOW home first topic: \(firstTopic.label)")

        // 2. Open a thread
        firstTopic.tap()
        XCTAssertTrue(app.staticTexts["thread.title"].waitForExistence(timeout: 15), "Thread screen did not open")
        sleep(6)
        shot(app, "02-thread-top")
        XCTAssertFalse(app.buttons["thread.login"].exists, "Thread asked a signed-in user to log in")
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        shot(app, "03-thread-scrolled")

        // 3. Next page when the thread has one
        let next = app.buttons["下一页"].firstMatch
        for _ in 0..<6 where !next.exists || !next.isHittable { app.swipeUp() }
        if next.exists && next.isHittable && next.isEnabled {
            next.tap()
            sleep(5)
            shot(app, "04-thread-page2")
            print("FLOW thread page 2 opened")
        } else {
            print("FLOW thread has no further page")
        }

        // 4. Back to the feed
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.cells.buttons.firstMatch.waitForExistence(timeout: 10), "Did not return to the feed")

        // 5. Search
        goTab("搜索", app)
        let search = app.textFields["search.input"]
        if search.waitForExistence(timeout: 5) {
            search.tap()
            search.typeText("dmit\n")
            sleep(6)
            shot(app, "05-search-dmit")
            print("FLOW search rows: \(app.cells.buttons.count)")
            let cancel = app.buttons["取消"].firstMatch
            if cancel.exists { cancel.tap() }
        }

        // 6. Messages is a top-level tab. Listing never marks messages as read.
        goTab("消息", app)
        XCTAssertTrue(app.segmentedControls["inbox.categories"].waitForExistence(timeout: 15))
        shot(app, "06-inbox")

        // 7. Account page
        goTab("我的", app)
        sleep(2)
        shot(app, "07-account")
        for destination in ["每日签到", "草稿"] {
            let row = app.buttons[destination].firstMatch
            guard row.waitForExistence(timeout: 5) else {
                print("FLOW missing account row \(destination)")
                continue
            }
            row.tap()
            sleep(5)
            shot(app, "08-\(destination)")
            app.navigationBars.buttons.firstMatch.tap()
            sleep(1)
        }
    }

    @MainActor
    private func goTab(_ label: String, _ app: XCUIApplication) {
        let query = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
        guard let tab = query.allElementsBoundByIndex.last(where: \.isHittable) else {
            XCTFail("Missing tab \(label)")
            return
        }
        let frame = tab.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
