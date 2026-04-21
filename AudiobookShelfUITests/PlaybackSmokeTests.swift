import XCTest

/// Smoke test that exercises the full login → browse → play flow.
/// Gated behind `ABS_UITEST_URL/USER/PASS` env vars so it's a no-op in CI
/// unless those are explicitly provided by the test harness.
final class PlaybackSmokeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testLoginAndStartPlayback() throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["ABS_UITEST_URL"],
              let user = env["ABS_UITEST_USER"],
              let pass = env["ABS_UITEST_PASS"]
        else {
            throw XCTSkip("Set ABS_UITEST_URL/USER/PASS to run the live smoke test")
        }

        let app = XCUIApplication()
        app.launchEnvironment = [
            "ABS_DEBUG_URL": url,
            "ABS_DEBUG_USER": user,
            "ABS_DEBUG_PASS": pass,
        ]
        app.launch()

        // Wait for library to load (Continue Listening row appears).
        let continueLabel = app.staticTexts["CONTINUE LISTENING"]
        XCTAssertTrue(continueLabel.waitForExistence(timeout: 15), "Library didn't load")

        // Tap the first book in All Books for a deterministic target.
        let allBooks = app.staticTexts["ALL BOOKS"]
        XCTAssertTrue(allBooks.waitForExistence(timeout: 5))

        // Find the first book button under ALL BOOKS by tapping the first
        // button whose frame lives below the "ALL BOOKS" label.
        let buttons = app.buttons.allElementsBoundByIndex
        let allBooksFrame = allBooks.frame
        let firstBookButton = buttons.first { button in
            button.isHittable && button.frame.minY > allBooksFrame.maxY
        }
        guard let target = firstBookButton else {
            XCTFail("Could not find a book row to tap")
            return
        }
        target.tap()

        // Now Playing screen appears with "NOW PLAYING" caption.
        let nowPlaying = app.staticTexts["NOW PLAYING"]
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 15), "Now Playing didn't appear")

        // Snapshot for review.
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "NowPlayingLoaded"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
