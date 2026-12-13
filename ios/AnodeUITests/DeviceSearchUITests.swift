import XCTest
import UIKit

/// Read-only search check on a real device. Opt in with `ANODE_LIVE_PROBE=1`.
final class DeviceSearchUITests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1",
                          "Set ANODE_LIVE_PROBE=1 to run the live site probes.")
    }

    @MainActor
    func testRankBadgeOpensNativeThread() throws {
        let app = XCUIApplication()
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        guard rows.firstMatch.waitForExistence(timeout: 25) else { return XCTFail("Feed unavailable") }
        let ranked = rows.matching(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "阅读需要 Lv.", "仅作者可见"))
        for _ in 0..<12 {
            if let row = ranked.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.midY < app.frame.height - 105 }) {
                row.tap()
                XCTAssertTrue(app.staticTexts["thread.title"].waitForExistence(timeout: 10))
                let badge = app.descendants(matching: .any)["topic.access.0"].firstMatch
                XCTAssertTrue(badge.waitForExistence(timeout: 8))
                let denied = app.buttons["暂时无法回复"]
                let readable = app.buttons["主帖"]
                let locked = app.buttons["帖子已锁定"]
                let complete = NSPredicate { _, _ in denied.exists || readable.exists || locked.exists }
                expectation(for: complete, evaluatedWith: app)
                waitForExpectations(timeout: 20)
                if denied.exists { XCTAssertFalse(denied.isEnabled) }
                XCTAssertTrue(badge.exists)
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "device-ranked-thread"; shot.lifetime = .keepAlways; add(shot)
                return
            }
            app.swipeUp(velocity: .slow)
        }
        throw XCTSkip("No ranked topic visible in sampled feed")
    }

    @MainActor
    func testPullRefreshScrollAndTabRecovery() throws {
        let app = XCUIApplication()
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        guard rows.firstMatch.waitForExistence(timeout: 25) else { return XCTFail("Feed unavailable") }
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        app.swipeUp(velocity: .fast)
        app.swipeDown(velocity: .fast)
        for label in ["搜索", "首页", "消息", "首页"] {
            let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
            try XCTUnwrap(tabs.allElementsBoundByIndex.last(where: \.isHittable)).tap()
            if label == "首页" {
                XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
                app.swipeUp(velocity: .fast)
            } else if label == "搜索" {
                XCTAssertTrue(app.textFields["search.input"].waitForExistence(timeout: 10))
            } else {
                XCTAssertTrue(app.segmentedControls["inbox.categories"].waitForExistence(timeout: 10))
            }
        }
        XCTAssertTrue(rows.allElementsBoundByIndex.contains(where: \.isHittable))
    }

    @MainActor
    func testComposeTabOpensEditorAndRetainsCategoryAndSearch() {
        let app = XCUIApplication()
        app.launch()
        let daily = app.buttons["feed.board.daily"]
        XCTAssertTrue(daily.waitForExistence(timeout: 20))
        daily.tap()
        XCTAssertTrue(daily.isSelected)
        let compose = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "发帖"))
        compose.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        let body = app.textViews["composer.body"]
        XCTAssertTrue(body.waitForExistence(timeout: 10), "A signed-in user must reach the existing editor")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "compose-from-bottom-navigation"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["composer.close"].tap()
        XCTAssertTrue(daily.waitForExistence(timeout: 8))
        XCTAssertTrue(daily.isSelected, "Closing the editor must retain the selected home category")
        app.buttons["feed.board."].tap()
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "搜索"))
        tab.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        let search = app.textFields["search.input"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap(); search.typeText("draft navigation")
        app.buttons["search.dismiss-keyboard"].tap()
        compose.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        app.buttons["composer.close"].tap()
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        XCTAssertEqual(search.value as? String, "draft navigation")
    }

    @MainActor
    func testComposerAcceptsChineseAndRestoresDraft() {
        let app = XCUIApplication()
        app.launch()

        func openComposer() -> XCUIElement {
            let compose = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "发帖"))
            compose.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
            let body = app.textViews["composer.body"]
            XCTAssertTrue(body.waitForExistence(timeout: 10), "A signed-in user must reach the editor")
            return body
        }

        let sample = "中文回复，Markdown **测试** 🙂"
        var body = openComposer()
        body.tap()
        body.typeText(sample)
        XCTAssertEqual(body.value as? String, sample)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "composer-chinese-markdown-emoji"
        shot.lifetime = .keepAlways
        add(shot)

        // Wait past the editor's 700 ms debounce and verify that the non-ASCII text is persisted and restored.
        sleep(2)
        app.buttons["composer.close"].tap()
        body = openComposer()
        XCTAssertTrue(app.staticTexts["已恢复上次未提交的草稿"].waitForExistence(timeout: 5))
        XCTAssertEqual(body.value as? String, sample)
        app.buttons["放弃"].firstMatch.tap()
        app.buttons["composer.close"].tap()
    }

    @MainActor
    func testReplyComposerAcceptsChineseWithoutChangingPost() throws {
        let app = XCUIApplication()
        app.launch()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 25), "Feed unavailable")

        let identifiers = rows.allElementsBoundByIndex
            .filter(\.isHittable)
            .prefix(8)
            .compactMap(\.identifier)
        var selectedReply: XCUIElement?
        for identifier in identifiers {
            let topic = app.buttons[identifier]
            guard topic.waitForExistence(timeout: 5), topic.isHittable else { continue }
            topic.tap()
            _ = app.staticTexts["thread.title"].waitForExistence(timeout: 10)
            let reply = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "写回复")).firstMatch
            if reply.waitForExistence(timeout: 5), reply.isEnabled {
                selectedReply = reply
                break
            }
            app.navigationBars.buttons.firstMatch.tap()
            _ = rows.firstMatch.waitForExistence(timeout: 8)
        }
        let reply = try XCTUnwrap(selectedReply, "No sampled topic can be replied to by this account")
        reply.tap()
        let body = app.textViews["composer.body"]
        XCTAssertTrue(body.waitForExistence(timeout: 10))

        let sample = "回复测试：中文 mixed 🙂"
        body.tap()
        body.typeText(sample)
        XCTAssertEqual(body.value as? String, sample)
        sleep(2)
        app.buttons["composer.close"].tap()

        reply.tap()
        XCTAssertTrue(app.staticTexts["已恢复上次未提交的草稿"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textViews["composer.body"].value as? String, sample)
        app.buttons["放弃"].firstMatch.tap()
        app.buttons["composer.close"].tap()
    }

    @MainActor
    func testSearchReturnsResults() {
        let originalAppearance = XCUIDevice.shared.appearance
        if let appearance = ProcessInfo.processInfo.environment["ANODE_SHOT_APPEARANCE"] {
            XCUIDevice.shared.appearance = appearance == "dark" ? .dark : .light
        }
        defer { XCUIDevice.shared.appearance = originalAppearance }
        let app = XCUIApplication()
        app.launch()
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "搜索"))
        XCTAssertTrue(tab.firstMatch.waitForExistence(timeout: 15))
        tab.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        let search = app.textFields["search.input"]
        if !search.exists {
            app.swipeDown()
            app.swipeDown()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 10), "Search field is not reachable on the search tab")
        search.tap()
        search.typeText("dmit\n")
        XCTAssertEqual(search.value as? String, "dmit", "Submitting must retain the search term")
        sleep(8)
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "topic."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "Search returned no topic rows")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "search-dmit"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(rows.count, 0, "Search returned no rows")
        rows.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["thread.title"].waitForExistence(timeout: 15), "A search result must open the thread")
    }

    @MainActor
    func testMemberSearchReturnsResults() {
        let app = XCUIApplication()
        app.launch()
        let tab = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "搜索"))
        XCTAssertTrue(tab.firstMatch.waitForExistence(timeout: 15))
        tab.allElementsBoundByIndex.last(where: \.isHittable)?.tap()
        let search = app.textFields["search.input"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        app.segmentedControls.buttons["用户"].tap()
        search.tap()
        search.typeText("ataraxia\n")
        XCTAssertEqual(search.value as? String, "ataraxia", "Submitting must retain the member search term")
        let members = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "search.member."))
        XCTAssertTrue(members.firstMatch.waitForExistence(timeout: 30), "Member search returned no users")
        XCTAssertEqual(search.value as? String, "ataraxia", "Loading results must retain the member search term")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "search-member"
        attachment.lifetime = .keepAlways
        add(attachment)
        let memberID = members.firstMatch.identifier.replacingOccurrences(of: "search.member.", with: "")
        members.firstMatch.tap()
        let profileID = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Member #")).firstMatch
        XCTAssertTrue(profileID.waitForExistence(timeout: 20),
                      "A member search result must open the matching profile")
        XCTAssertEqual(profileID.label.filter(\.isNumber), memberID)
        guard ProcessInfo.processInfo.environment["ANODE_SIGNED_CONTENT"] == "1" else { return }
        let sections = app.segmentedControls["profile.sections"]
        guard sections.waitForExistence(timeout: 10) else { return XCTFail("Missing profile activity picker") }
        for (section, name) in [("资料","about"),("帖子","posts"),("回复","replies")] {
            let button = sections.buttons[section]
            guard button.isHittable else { return XCTFail("Profile section not reachable") }
            button.tap()
            if section != "资料" {
                let activity = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "activity.")).firstMatch
                XCTAssertTrue(activity.waitForExistence(timeout: 15), "Expected public activity")
            }
            let image = XCTAttachment(screenshot: app.screenshot())
            image.name = "profile-" + name
            image.lifetime = .keepAlways
            add(image)
        }
    }

    @MainActor
    func testMessageCategoriesRemainNativeAndRetainSelection() {
        let app = XCUIApplication()
        app.launch()
        func selectTab(_ title: String) {
            let items = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", title))
            XCTAssertTrue(items.firstMatch.waitForExistence(timeout: 15))
            guard let item = items.allElementsBoundByIndex.last(where: \.isHittable) else { return XCTFail("Missing tab " + title) }
            item.tap()
        }
        selectTab("消息")
        let categories = app.segmentedControls["inbox.categories"]
        XCTAssertTrue(categories.waitForExistence(timeout: 15), "Existing signed-in account should reach messages directly")
        for (title, key) in [("回复", "replies"), ("提及", "mentions"), ("私信", "messages")] {
            categories.buttons[title].tap()
            let ready = NSPredicate { _, _ in
                app.descendants(matching: .any)["inbox.list." + key].firstMatch.exists ||
                app.descendants(matching: .any)["inbox.empty"].firstMatch.exists
            }
            expectation(for: ready, evaluatedWith: app)
            waitForExpectations(timeout: 35)
            XCTAssertTrue(categories.buttons[title].isSelected)
            XCTAssertFalse(app.staticTexts["正在加载消息"].exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "device-inbox-" + key; shot.lifetime = .keepAlways; add(shot)
        }
        categories.buttons["提及"].tap()
        selectTab("搜索")
        let search = app.textFields["search.input"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap(); search.typeText("消息状态保留")
        app.buttons["search.dismiss-keyboard"].tap()
        selectTab("消息")
        XCTAssertTrue(categories.buttons["提及"].waitForExistence(timeout: 8))
        XCTAssertTrue(categories.buttons["提及"].isSelected, "Tab return preserves message category")
        selectTab("发帖")
        XCTAssertTrue(app.textViews["composer.body"].waitForExistence(timeout: 10))
        app.buttons["composer.close"].tap()
        XCTAssertTrue(categories.buttons["提及"].waitForExistence(timeout: 8))
        XCTAssertTrue(categories.buttons["提及"].isSelected, "Dismiss compose returns to messages")
        selectTab("搜索")
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        XCTAssertEqual(search.value as? String, "消息状态保留")
        selectTab("消息")
        categories.buttons["回复"].tap()
        let notice = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "inbox.notice.", "已读")).firstMatch
        if notice.waitForExistence(timeout: 8) {
            notice.tap()
            XCTAssertTrue(app.buttons["帖子操作"].waitForExistence(timeout: 15), "A floor link opens native thread controls even when the title has scrolled away")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(categories.waitForExistence(timeout: 8))
        }
        // Opening a private conversation may mark it read. This probe deliberately stays on the lists.
    }

    @MainActor
    func testConfirmedReadNoticePersistsAfterRelaunch() throws {
        // Prefer a specific verified notice. Otherwise pin the first already-read
        // server row across both launches. Never tap a row to manufacture a sample.
        var identifier = ProcessInfo.processInfo.environment["ANODE_READ_NOTICE_ID"].map { "inbox.notice.notice-" + $0 }
        let app = XCUIApplication()
        for _ in 0..<2 {
            app.launch()
            let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "消息"))
            XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 15))
            try XCTUnwrap(tabs.allElementsBoundByIndex.last(where: \.isHittable)).tap()
            XCTAssertTrue(app.segmentedControls["inbox.categories"].waitForExistence(timeout: 12))
            if identifier == nil {
                let read = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@",
                                                          "inbox.notice.notice-", "已读")).firstMatch
                guard read.waitForExistence(timeout: 20) else {
                    guard app.descendants(matching: .any)["inbox.empty"].firstMatch.exists ||
                          app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "inbox.notice.")).firstMatch.exists
                    else { return XCTFail("Reply list failed to load") }
                    throw XCTSkip("No existing read reply in the visible server page")
                }
                identifier = read.identifier
            }
            let row = app.buttons[try XCTUnwrap(identifier)]
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            XCTAssertEqual(row.value as? String, "已读", "Fresh server response must preserve confirmed read state")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "device-confirmed-read-after-launch"; shot.lifetime = .keepAlways; add(shot)
            app.terminate()
        }
    }

    @MainActor
    func testOpeningUnreadNoticeSynchronizesReadState() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_READ_STATE_PROBE"] == "1",
                          "This opt-in changes only the read state of one existing notification")
        let app = XCUIApplication()
        app.launch()
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "消息"))
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 15))
        try XCTUnwrap(tabs.allElementsBoundByIndex.last(where: \.isHittable)).tap()
        let categories = app.segmentedControls["inbox.categories"]
        XCTAssertTrue(categories.waitForExistence(timeout: 15))
        let unread = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "inbox.notice.", "未读"))
        guard unread.firstMatch.waitForExistence(timeout: 15) else { throw XCTSkip("No unread reply notification exists on this account") }
        let id = unread.firstMatch.identifier
        let row = app.buttons[id]
        let before = XCTAttachment(screenshot: app.screenshot())
        before.name = "unread-before-open"; before.lifetime = .keepAlways; add(before)
        row.tap()
        XCTAssertTrue(app.buttons["帖子操作"].waitForExistence(timeout: 15))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(categories.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "value == %@", "已读"), evaluatedWith: row)
        waitForExpectations(timeout: 15)
        XCTAssertEqual(row.value as? String, "已读")
        let after = XCTAttachment(screenshot: app.screenshot())
        after.name = "read-after-return"; after.lifetime = .keepAlways; add(after)
        app.terminate(); app.launch()
        XCTAssertTrue(tabs.firstMatch.waitForExistence(timeout: 15))
        try XCTUnwrap(tabs.allElementsBoundByIndex.last(where: \.isHittable)).tap()
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        XCTAssertEqual(row.value as? String, "已读", "A fresh server list after app relaunch must retain read state")
    }

    @MainActor
    func testInstalledServiceUniversalLinks() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_UNIVERSAL_PROBE"] == "1",
                          "Opt-in after verifying the installed apps on this physical device")
        #if targetEnvironment(simulator)
        throw XCTSkip("Installed third-party handoff requires a physical iPhone")
        #else
        let app = XCUIApplication()
        app.launch()
        var outcomes = [String]()
        // Installed app inventory was checked with devicectl. Public landing pages avoid media playback or writes.
        for (raw, bundle) in [
            ("https://github.com/swiftlang/swift", "com.github.stormbreaker.prod"),
            ("https://www.youtube.com/@Apple", "com.google.ios.youtube"),
            ("https://discord.com/", "com.hammerandchisel.discord")
        ] {
            let handled = await UIApplication.shared.open(URL(string: raw)!, options: [.universalLinksOnly: true])
            if handled {
                let target = XCUIApplication(bundleIdentifier: bundle)
                XCTAssertTrue(target.wait(for: .runningForeground, timeout: 10), "System accepted the Universal Link but target did not enter foreground")
            }
            outcomes.append(raw + ": " + (handled ? "installed app foreground verified" : "system declined; web fallback required"))
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        }
        let evidence = XCTAttachment(string: outcomes.joined(separator: "\n"))
        evidence.name = "device-universal-link-outcomes"; evidence.lifetime = .keepAlways; add(evidence)
        #endif
    }

    @MainActor
    func testPinnedTopicsCanBeRevealedAndHidden() {
        let app = XCUIApplication()
        app.launch()
        let toggle = app.buttons["feed.pinned-toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 40))
        let originalLabel = toggle.label
        toggle.tap()
        let changed = NSPredicate(format: "label != %@", originalLabel)
        expectation(for: changed, evaluatedWith: toggle)
        waitForExpectations(timeout: 5)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "home-pinned-toggle"
        attachment.lifetime = .keepAlways
        add(attachment)
        let changedLabel = toggle.label
        app.terminate()
        app.launch()
        XCTAssertTrue(toggle.waitForExistence(timeout: 15))
        XCTAssertEqual(toggle.label, changedLabel, "Pinned visibility must survive relaunch")
        toggle.tap()
        XCTAssertEqual(toggle.label, originalLabel)
    }
}
