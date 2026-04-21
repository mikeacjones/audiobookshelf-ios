import XCTest

/// Smoke tests that exercise login → browse → play and theme switching.
/// Credentials resolve from `UITestCreds` (env vars or `/tmp/abs-uitest.env`);
/// tests skip when credentials aren't available.
final class PlaybackSmokeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func app(creds: UITestCreds.Value, autoplay: Bool = false, startAt: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        var env: [String: String] = [
            "ABS_DEBUG_URL": creds.url,
            "ABS_DEBUG_USER": creds.user,
            "ABS_DEBUG_PASS": creds.pass,
        ]
        if autoplay { env["ABS_DEBUG_AUTOPLAY"] = "1" }
        if let startAt { env["ABS_DEBUG_START_AT"] = startAt }
        app.launchEnvironment = env
        return app
    }

    func testLoginAndBrowse() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured; see UITestCreds.swift")
        }
        let app = app(creds: creds)
        app.launch()

        let continueLabel = app.staticTexts["CONTINUE LISTENING"]
        XCTAssertTrue(continueLabel.waitForExistence(timeout: 20), "Library didn't load")

        let allBooks = app.staticTexts["ALL BOOKS"]
        XCTAssertTrue(allBooks.waitForExistence(timeout: 5))

        attach(app.screenshot(), name: "LibraryHome")
    }

    func testStartPlaybackAndOpenChapters() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds, autoplay: true)
        app.launch()

        let nowPlaying = app.staticTexts["NOW PLAYING"]
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 25), "Now Playing didn't appear")
        attach(app.screenshot(), name: "NowPlayingLoaded")

        let chaptersButton = app.buttons["Chapters"]
        if chaptersButton.isHittable {
            chaptersButton.tap()
            let chaptersTitle = app.staticTexts["Chapters"]
            _ = chaptersTitle.waitForExistence(timeout: 5)
            attach(app.screenshot(), name: "ChapterList")
        }
    }

    func testOpenSettingsAndSwitchTheme() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds, startAt: "settings")
        app.launch()

        let preferences = app.staticTexts["Preferences"]
        XCTAssertTrue(preferences.waitForExistence(timeout: 15), "Settings didn't appear")
        attach(app.screenshot(), name: "SettingsObsidian")

        let noir = app.buttons["theme-noir"]
        XCTAssertTrue(noir.waitForExistence(timeout: 5), "theme-noir button missing")
        // Scroll to the appearance section if needed
        if !noir.isHittable {
            app.swipeUp()
        }
        noir.tap()
        usleep(400_000)
        attach(app.screenshot(), name: "SettingsNoir")

        let carbon = app.buttons["theme-carbon"]
        XCTAssertTrue(carbon.waitForExistence(timeout: 5))
        if !carbon.isHittable { app.swipeUp() }
        carbon.tap()
        usleep(400_000)
        attach(app.screenshot(), name: "SettingsCarbon")
    }

    private func attach(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
