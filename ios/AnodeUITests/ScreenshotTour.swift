import XCTest

/// Walks the main screens of the signed-in app on a device or simulator and attaches a screenshot of each.
/// Nothing is submitted to the site. Opt in with `ANODE_LIVE_PROBE=1`. `ANODE_SHOT_APPEARANCE` is `light` or `dark`.
final class ScreenshotTour: XCTestCase {
    private var appearanceName = "light"

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1",
                          "Set ANODE_LIVE_PROBE=1 to run the live site probes.")
        appearanceName = ProcessInfo.processInfo.environment["ANODE_SHOT_APPEARANCE"] ?? "light"
        continueAfterFailure = false
    }

    @MainActor
    func testTour() {
        let originalAppearance = XCUIDevice.shared.appearance
        XCUIDevice.shared.appearance = appearanceName == "dark" ? .dark : .light
        defer { XCUIDevice.shared.appearance = originalAppearance }
        let app = XCUIApplication()
        app.launch()

        let firstTopic = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic.")).firstMatch
        XCTAssertTrue(firstTopic.waitForExistence(timeout: 40), "No topic row on the home feed")
        sleep(3)
        shot(app, "01-home")
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        shot(app, "02-home-scrolled")
        app.swipeDown()
        app.swipeDown()
        app.swipeDown()

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        let target = rows.allElementsBoundByIndex.first(where: \.isHittable) ?? firstTopic
        target.tap()
        XCTAssertTrue(app.staticTexts["thread.title"].waitForExistence(timeout: 15))
        sleep(4)
        shot(app, "03-thread-top")
        app.swipeUp()
        sleep(1)
        shot(app, "04-thread-scroll-1")
        app.swipeUp()
        app.swipeUp()
        sleep(1)
        shot(app, "05-thread-scroll-2")

        let reply = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "写回复")).firstMatch
        if reply.waitForExistence(timeout: 3), reply.isHittable {
            reply.tap()
            XCTAssertTrue(app.textViews["composer.body"].waitForExistence(timeout: 8))
            shot(app, "06-reply-editor")
            let close = app.buttons["关闭"].firstMatch
            if close.exists { close.tap() }
            sleep(2)
        }
        returnToFeed(app)

        let compose = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "发帖"))
        XCTAssertTrue(compose.firstMatch.waitForExistence(timeout: 5))
        compose.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        XCTAssertTrue(app.textFields["composer.title"].waitForExistence(timeout: 8) || app.textViews["composer.title"].exists)
        XCTAssertTrue(app.textViews["composer.body"].exists)
        shot(app, "07-new-post-editor")
        app.buttons["composer.close"].tap()
        XCTAssertTrue(app.buttons["feed.board."].waitForExistence(timeout: 5))

        goTab("我的", app)
        sleep(2)
        shot(app, "08-account")
        for (index, destination) in ["消息", "每日签到", "我的主页", "外观", "内容过滤", "草稿"].enumerated() {
            XCTAssertTrue(openAccountRow(destination, in: app), "Missing account destination \(destination)")
            sleep(5)
            shot(app, "09-\(index)-\(destination)")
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
    private func returnToFeed(_ app: XCUIApplication) {
        for _ in 0..<4 {
            if app.buttons["feed.board."].exists && app.buttons["feed.board."].isHittable { return }
            let back = app.navigationBars.buttons.firstMatch
            if back.exists, back.isHittable { back.tap() }
            sleep(2)
        }
        XCTFail("Could not return from thread to the home feed")
    }

    @MainActor
    private func openAccountRow(_ label: String, in app: XCUIApplication) -> Bool {
        for _ in 0..<5 {
            let row = app.buttons[label].firstMatch
            if row.waitForExistence(timeout: 1), row.isHittable {
                row.tap()
                return true
            }
            app.swipeUp()
        }
        return false
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "\(appearanceName)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
