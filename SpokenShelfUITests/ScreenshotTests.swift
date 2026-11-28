import XCTest

/// Captures the App Store screenshots from the built-in demo library, so
/// no credentials are needed and nothing copyrighted appears. Each
/// attachment is named with a two-digit order prefix;
/// `scripts/capture_screenshots.sh` exports them into
/// `fastlane/screenshots/`. Captured in light appearance, deliberately.
@MainActor
final class ScreenshotTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        // Let covers load and animations settle.
        Thread.sleep(forTimeInterval: 1.5)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testStoreScreenshots() throws {
        let app = XCUIApplication.demo(appearance: "Light")
        app.launch()
        XCTAssertTrue(app.element("home.resume").waitForExistence(timeout: 20), "Home didn't load")
        capture(app, "01-Home")

        // The player, after a chapter jump: the undo chip is the feature
        // no other client has.
        app.element("home.resume").tap()
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 10))
        app.element("mini.playPause").tap()
        app.element("mini.player").tap()
        XCTAssertTrue(app.element("player.scrubber").waitForExistence(timeout: 5))
        app.element("player.chapters").tap()
        let last = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter '")).allElementsBoundByIndex.last
        last?.tap()
        _ = app.element("player.undo").waitForExistence(timeout: 5)
        capture(app, "02-Player")
        app.element("player.dismiss").tap()

        app.tab("Library").tap()
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 10))
        capture(app, "03-Library")

        app.buttons["Series"].firstMatch.tap()
        XCTAssertTrue(app.element("library.series").waitForExistence(timeout: 5))
        capture(app, "04-Series")

        // A series part-way through: progress, the next book, ticked covers.
        app.staticTexts["Sherlock Holmes"].firstMatch.tap()
        XCTAssertTrue(app.element("series.primary").waitForExistence(timeout: 5))
        capture(app, "09-SeriesDetail")
        // Start again rather than back out, as for Appearance below.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.element("home.resume").waitForExistence(timeout: 20), "Home didn't load")
        app.tab("Library").tap()
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 10))

        app.element("library.grid").buttons.element(boundBy: 2).tap()
        XCTAssertTrue(app.element("detail.play").waitForExistence(timeout: 5))
        capture(app, "05-Book")

        app.tab("Home").tap()
        app.element("home.settings").tap()
        XCTAssertTrue(app.element("settings.lockScreenControls").waitForExistence(timeout: 5) || {
            app.swipeUp(); return app.element("settings.lockScreenControls").waitForExistence(timeout: 3)
        }())
        capture(app, "06-LockScreenSettings")

        // The themes. Captured from here; every other shot keeps the
        // system look.
        app.swipeDown()
        XCTAssertTrue(app.element("settings.appearance").waitForExistence(timeout: 5))
        app.element("settings.appearance").tap()
        XCTAssertTrue(app.element("appearance.mode").waitForExistence(timeout: 5))
        capture(app, "08-Appearance")
        // Start again rather than back out: on iPhone Duo Settings is a
        // popover, with no back button to find.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.element("home.resume").waitForExistence(timeout: 20), "Home didn't load")

        app.tab("Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("sherlock")
        _ = app.staticTexts["Books"].waitForExistence(timeout: 5)
        capture(app, "07-Search")
    }
}
