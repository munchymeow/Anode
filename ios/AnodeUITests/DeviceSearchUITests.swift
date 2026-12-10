import XCTest

/// Read-only search check on a real device. Opt in with `ANODE_LIVE_PROBE=1`.
final class DeviceSearchUITests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ANODE_LIVE_PROBE"] == "1",
                          "Set ANODE_LIVE_PROBE=1 to run the live site probes.")
    }

    @MainActor
    func testSearchReturnsResults() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.cells.buttons.firstMatch.waitForExistence(timeout: 40))
        let search = app.searchFields.firstMatch
        if !search.exists {
            app.swipeDown()
            app.swipeDown()
        }
        XCTAssertTrue(search.waitForExistence(timeout: 10), "Search field is not reachable on the home screen")
        search.tap()
        search.typeText("dmit\n")
        sleep(8)
        let rows = app.cells.buttons.count
        print("SEARCH rows=\(rows) first=\(app.cells.buttons.firstMatch.label)")
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "search-dmit"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertGreaterThan(rows, 0, "Search returned no rows")
    }
}
