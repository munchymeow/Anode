import XCTest

final class AnodeUITests: XCTestCase {
    @MainActor
    func testHomeShowsOnlyCategoriesAndComposeReturnsToPreviousTab() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let all = app.buttons["feed.board."]
        XCTAssertTrue(all.waitForExistence(timeout: 15))
        XCTAssertTrue(all.isSelected)
        XCTAssertFalse(app.navigationBars["Anode"].exists)
        XCTAssertFalse(app.buttons["新评论"].exists)
        XCTAssertFalse(app.buttons["feed.compose"].exists)
        let tabs = ["首页", "搜索", "发帖", "消息", "我的"].compactMap { label in
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
                .allElementsBoundByIndex.last(where: \.isHittable)
        }
        XCTAssertEqual(tabs.count, 5)
        XCTAssertEqual(tabs.map { $0.frame.midX }, tabs.map { $0.frame.midX }.sorted())
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home-categories-navigation"; shot.lifetime = .keepAlways; add(shot)

        let status = app.staticTexts["login.status"]
        guard openTab("发帖", expecting: status, in: app) else { return }
        XCTAssertTrue(app.buttons["已完成登录"].exists)
        app.buttons["取消"].tap()
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        XCTAssertTrue(all.isSelected)

        let search = app.textFields["search.input"]
        guard openTab("搜索", expecting: search, in: app) else { return }
        search.tap(); search.typeText("保留查询")
        app.buttons["search.dismiss-keyboard"].tap()
        guard openTab("发帖", expecting: status, in: app) else { return }
        app.buttons["取消"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "保留查询")
        guard openTab("发帖", expecting: status, in: app) else { return }
        app.buttons["取消"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5), "The compose action must be reusable without opening an empty tab")
    }

    @MainActor
    func testMessagesTabGuestLoginAndSearchState() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let search = app.textFields["search.input"]
        guard openTab("搜索", expecting: search, in: app) else { return }
        search.tap(); search.typeText("消息往返")
        app.buttons["search.dismiss-keyboard"].tap()
        let login = app.buttons["inbox.login"]
        guard openTab("消息", expecting: login, in: app) else { return }
        XCTAssertTrue(app.staticTexts["登录后查看消息"].exists)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "messages-guest-five-tabs"; shot.lifetime = .keepAlways; add(shot)
        login.tap()
        XCTAssertTrue(app.staticTexts["login.status"].waitForExistence(timeout: 8))
        app.buttons["取消"].tap()
        XCTAssertTrue(login.waitForExistence(timeout: 5))
        guard openTab("发帖", expecting: app.staticTexts["login.status"], in: app) else { return }
        app.buttons["取消"].tap()
        XCTAssertTrue(login.waitForExistence(timeout: 5), "Canceling compose returns to messages")
        guard openTab("搜索", expecting: search, in: app) else { return }
        XCTAssertEqual(search.value as? String, "消息往返")
        let account = app.descendants(matching: .any)["account.login"].firstMatch
        guard openTab("我的", expecting: account, in: app) else { return }
        XCTAssertFalse(app.collectionViews.buttons["消息"].exists, "The account list must not duplicate the top-level inbox")
    }

    @MainActor
    func testChannelManagementRetainsAVisibleCategorySelection() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let daily = app.buttons["feed.board.daily"]
        XCTAssertTrue(daily.waitForExistence(timeout: 15))
        daily.tap()
        XCTAssertTrue(daily.isSelected)
        let login = app.descendants(matching: .any)["account.login"].firstMatch
        guard openTab("我的", expecting: login, in: app) else { return }
        let channels = app.buttons["account.channels"]
        for _ in 0..<5 where !channels.isHittable { app.swipeUp() }
        XCTAssertTrue(channels.isHittable)
        channels.tap()
        let toggle = app.switches["日常"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.buttons["完成"].tap()
        let all = app.buttons["feed.board."]
        guard openTab("首页", expecting: all, in: app) else { return }
        XCTAssertTrue(all.isSelected, "Hiding the active category must fall back to All")
        XCTAssertFalse(daily.exists)
    }

    @MainActor
    func testBenchmarkTabsInLocalDraftPreview() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_MARKDOWN_DRAFT_PROBE"] == "1",
                          "Prepare a disposable local benchmark draft before this renderer probe")
        let app = XCUIApplication()
        app.launch()
        let login = app.descendants(matching: .any)["account.login"].firstMatch
        guard openTab("我的", expecting: login, in: app) else { return }
        let drafts = app.buttons["草稿"].firstMatch
        for _ in 0..<5 where !drafts.exists || !drafts.isHittable { app.swipeUp() }
        XCTAssertTrue(drafts.waitForExistence(timeout: 5) && drafts.isHittable,
                      "The drafts entry must be reachable in the signed-in account list")
        drafts.tap()
        let edit = app.buttons["继续编辑"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.tap()
        let preview = app.segmentedControls.buttons["预览"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        preview.tap()

        let first = app.buttons["markdown.tab.0"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(first.isSelected)
        let target = app.buttons["markdown.tab.6"].firstMatch
        let strip = app.scrollViews.containing(.button, identifier: "markdown.tab.0").allElementsBoundByIndex.last
        for _ in 0..<8 where !target.isHittable { strip?.swipeLeft() }
        XCTAssertTrue(target.isHittable, "Every report tab must be reachable")
        XCTAssertEqual(target.label, "单线程测速")
        target.tap()
        XCTAssertTrue(target.isSelected)
        XCTAssertFalse(first.isSelected)
        let image = app.buttons["图片"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 8), "The selected report must render its image")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "tabs-live-single-thread"; shot.lifetime = .keepAlways; add(shot)
        image.tap()
        XCTAssertTrue(app.navigationBars["7 / 7"].waitForExistence(timeout: 8), "Images in all tabs must remain in the gallery")
        let gallery = XCTAttachment(screenshot: app.screenshot())
        gallery.name = "tabs-live-gallery"; gallery.lifetime = .keepAlways; add(gallery)
        app.navigationBars.buttons["关闭"].firstMatch.tap()

        for _ in 0..<8 where !first.isHittable { strip?.swipeRight() }
        XCTAssertTrue(first.isHittable)
        first.tap()
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(target.isSelected)
        app.buttons["composer.close"].tap()
    }

    @MainActor
    func testHomeReselectionReturnsToTop() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state", "--ui-fixture-feed"]
        app.launch()
        let first = app.buttons["topic.9000001"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let y = first.frame.minY
        // On iPad the window center can be in the split view's detail pane.
        // Drag vertically in the feed column, then verify the first row left the viewport.
        let end = first.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let start = end.withOffset(CGVector(dx: 0, dy: (app.frame.maxY - first.frame.midY) * 0.65))
        start.press(forDuration: 0.1, thenDragTo: end)
        expectation(for: NSPredicate { _, _ in !first.isHittable }, evaluatedWith: first)
        waitForExpectations(timeout: 6)
        let home = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "首页"))
        guard let tab = home.allElementsBoundByIndex.last(where: \.isHittable) else { return XCTFail("Missing home") }
        tab.tap()
        expectation(for: NSPredicate { _, _ in first.isHittable && abs(first.frame.minY - y) <= 8 }, evaluatedWith: first)
        waitForExpectations(timeout: 6)
    }

    @MainActor
    func testHomeRetainsVisibleRowsAcrossDetailTabsAndForeground() {
        let app = XCUIApplication()
        if ProcessInfo.processInfo.environment["ANODE_SIGNED_CONTENT"] != "1" {
            app.launchArguments = ["--isolated-ui-state", "--ui-fixture-feed"]
        }
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 40), "The deterministic fixture feed must load")
        app.swipeUp()
        app.swipeUp()
        let visible = rows.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.minY > 170 && $0.frame.maxY < app.frame.maxY - 130 }
        guard let target = visible.first else { return XCTFail("No visible feed row after scrolling") }
        let identifier = target.identifier
        let before = target.frame.minY
        target.tap()
        XCTAssertTrue(app.staticTexts["thread.title"].waitForExistence(timeout: 15))
        if !app.buttons["feed.board."].isHittable {
            app.navigationBars.buttons.firstMatch.tap()
        }
        let restored = app.buttons[identifier]
        XCTAssertTrue(restored.waitForExistence(timeout: 8))
        // SwiftUI exposes the feed before the interactive navigation transition has settled.
        // Keep the same 8pt requirement and wait for the final position, rather than sampling a transition frame.
        let firstReturnY = restored.frame.minY
        let retainedPosition = NSPredicate { _, _ in
            restored.exists && abs(restored.frame.minY - before) <= 8
        }
        expectation(for: retainedPosition, evaluatedWith: restored)
        waitForExpectations(timeout: 5)
        let positions = XCTAttachment(string: "before=\(before); firstReturn=\(firstReturnY); settled=\(restored.frame.minY)")
        positions.name = "home-detail-return-coordinates"; positions.lifetime = .keepAlways; add(positions)
        XCTAssertEqual(restored.frame.minY, before, accuracy: 8, "Detail return must retain the reading position")
        let search = app.textFields["search.input"]
        guard openTab("搜索", expecting: search, in: app) else { return }
        if ProcessInfo.processInfo.environment["ANODE_STALE_PROBE"] == "1" {
            // Exercise the real 60-second freshness policy without an app-only test shortcut.
            sleep(61)
        }
        guard openTab("首页", expecting: restored, in: app) else { return }
        if ProcessInfo.processInfo.environment["ANODE_STALE_PROBE"] == "1" { sleep(5) }
        expectation(for: retainedPosition, evaluatedWith: restored)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(restored.frame.minY, before, accuracy: 8, "Tab return must retain the reading position")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(restored.waitForExistence(timeout: 8))
        expectation(for: retainedPosition, evaluatedWith: restored)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(restored.frame.minY, before, accuracy: 8, "Foreground return must retain the reading position")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "home-retained-scroll"; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor
    func testHomeScrollingAnimationPerformance() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_PERFORMANCE_PROBE"] == "1",
                          "Set ANODE_PERFORMANCE_PROBE=1 for the Instruments-backed scroll metric.")
        let app = XCUIApplication()
        if ProcessInfo.processInfo.environment["ANODE_SIGNED_CONTENT"] != "1" {
            app.launchArguments = ["--isolated-ui-state", "--ui-fixture-feed"]
        }
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 40), "The real public feed must load")

        measure(metrics: [XCTOSSignpostMetric.scrollingAndDecelerationMetric]) {
            app.swipeUp(velocity: .fast)
            app.swipeDown(velocity: .fast)
        }
    }

    @MainActor
    func testSearchHasItsOwnTabAndCanReturnFromAccount() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let search = app.textFields["search.input"]
        guard openTab("搜索", expecting: search, in: app) else { return }
        XCTAssertTrue(app.segmentedControls.buttons["帖子"].exists)
        XCTAssertTrue(app.segmentedControls.buttons["用户"].exists)
        search.tap()
        search.typeText("Anode")
        let dismissKeyboard = app.buttons["search.dismiss-keyboard"]
        XCTAssertTrue(dismissKeyboard.waitForExistence(timeout: 5))
        dismissKeyboard.tap()
        let login = app.descendants(matching: .any)["account.login"].firstMatch
        guard openTab("我的", expecting: login, in: app) else { return }
        guard openTab("搜索", expecting: search, in: app) else { return }
        XCTAssertTrue(search.exists)
        XCTAssertTrue(app.segmentedControls.buttons["帖子"].isSelected)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "search-tab"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSearchSubmissionCanBeClearedWithoutStaleResults() {
        let app = XCUIApplication()
        app.launchArguments = ["--isolated-ui-state"]
        app.launch()
        let search = app.textFields["search.input"]
        guard openTab("搜索", expecting: search, in: app) else { return }
        search.tap()
        search.typeText("Anode\n")
        XCTAssertEqual(search.value as? String, "Anode")
        let keyboardGone = NSPredicate(format: "exists == false")
        expectation(for: keyboardGone, evaluatedWith: app.keyboards.firstMatch)
        waitForExpectations(timeout: 5)
        app.buttons["search.clear"].tap()
        XCTAssertTrue(app.staticTexts["最近搜索"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic.")).firstMatch.exists)
        let scope = app.segmentedControls
        scope.buttons["用户"].tap()
        XCTAssertTrue(scope.buttons["用户"].isSelected)
        scope.buttons["帖子"].tap()
        XCTAssertTrue(scope.buttons["帖子"].isSelected)
    }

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
