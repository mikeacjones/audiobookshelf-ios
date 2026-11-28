import XCTest

/// Smoke tests that exercise the redesigned Home, navigating through
/// book detail to playback, and the settings theme switch.
@MainActor
final class PlaybackSmokeTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func app(creds: UITestCreds.Value, autoplay: Bool = false, loadOnly: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        var env: [String: String] = [
            "SPOKENSHELF_DEBUG_URL": creds.url,
            "SPOKENSHELF_DEBUG_USER": creds.user,
            "SPOKENSHELF_DEBUG_PASS": creds.pass,
        ]
        if autoplay { env["SPOKENSHELF_DEBUG_AUTOPLAY"] = "1" }
        if loadOnly { env["SPOKENSHELF_DEBUG_LOAD_ONLY"] = "1" }
        app.launchEnvironment = env
        return app
    }

    func testHomeHeroAndLibraryTab() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds)
        app.launch()

        let whatsNext = app.staticTexts["What's next?"]
        XCTAssertTrue(whatsNext.waitForExistence(timeout: 20), "Home hero didn't render")
        attach(app.screenshot(), name: "HomeHero")

        app.tabBars.buttons["Library"].tap()
        let libraryTitle = app.staticTexts["LIBRARY"]
        XCTAssertTrue(libraryTitle.waitForExistence(timeout: 10), "Library tab didn't load")
        attach(app.screenshot(), name: "LibraryBooks")

        // Series mode switch
        let seriesButton = app.buttons["library-mode-series"]
        if seriesButton.waitForExistence(timeout: 3) {
            seriesButton.tap()
            attach(app.screenshot(), name: "LibrarySeries")
        }

        // Collections mode switch
        let collectionsButton = app.buttons["library-mode-collections"]
        if collectionsButton.waitForExistence(timeout: 3) {
            collectionsButton.tap()
            attach(app.screenshot(), name: "LibraryCollections")
        }
    }

    func testTappingBookOpensDetailNotPlayback() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds)
        app.launch()

        _ = app.staticTexts["What's next?"].waitForExistence(timeout: 20)

        // Tap into the Library tab, then the first book row.
        app.tabBars.buttons["Library"].tap()
        _ = app.staticTexts["LIBRARY"].waitForExistence(timeout: 10)

        // First book button in the list.
        let bookRow = app.buttons.containing(NSPredicate(format: "label CONTAINS[c] %@", "%")).firstMatch
        // Fallback: first button below the list header.
        let firstBook = bookRow.exists ? bookRow : app.scrollViews.firstMatch.buttons.firstMatch
        XCTAssertTrue(firstBook.waitForExistence(timeout: 5))
        firstBook.tap()

        // Detail view shows ABOUT section header or a Play button.
        let playButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Play")).firstMatch
        let resumeButton = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Resume")).firstMatch
        let found = playButton.waitForExistence(timeout: 5) || resumeButton.waitForExistence(timeout: 1)
        XCTAssertTrue(found, "Detail view didn't render a Play/Resume button")
        attach(app.screenshot(), name: "BookDetail")

        // Verify Now Playing is NOT up (playback shouldn't have auto-started).
        XCTAssertFalse(app.staticTexts["NOW PLAYING"].exists, "Playback started on tap — should require explicit button")
    }

    func testActivePlayerHeroShowsOnHome() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds, loadOnly: true)
        app.launch()

        // Home greeting swaps to "Now Playing" when player has a loaded item.
        let nowPlayingHero = app.staticTexts["Now Playing"]
        XCTAssertTrue(nowPlayingHero.waitForExistence(timeout: 20),
                      "Home hero didn't switch to Now Playing state")

        // Tab bar stays visible — playback no longer hides tabs.
        let libraryTab = app.tabBars.buttons["Library"]
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 5))
        XCTAssertTrue(libraryTab.isHittable, "Tab bar should remain visible with active playback")
        attach(app.screenshot(), name: "HomeActivePlayer")
    }

    func testStartPlaybackViaHeroResume() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds, autoplay: true)
        app.launch()

        let nowPlaying = app.staticTexts["NOW PLAYING"]
        XCTAssertTrue(nowPlaying.waitForExistence(timeout: 25), "Now Playing didn't appear")
        attach(app.screenshot(), name: "NowPlayingLoaded")
    }

    func testOpenSettingsAndSwitchTheme() throws {
        guard let creds = UITestCreds.load() else {
            throw XCTSkip("No live-server credentials configured")
        }
        let app = app(creds: creds)
        app.launch()
        _ = app.staticTexts["What's next?"].waitForExistence(timeout: 20)

        app.tabBars.buttons["Settings"].tap()
        let preferences = app.staticTexts["Preferences"]
        XCTAssertTrue(preferences.waitForExistence(timeout: 10))
        attach(app.screenshot(), name: "SettingsObsidian")

        let noir = app.buttons["theme-noir"]
        XCTAssertTrue(noir.waitForExistence(timeout: 5))
        if !noir.isHittable { app.swipeUp() }
        noir.tap()
        usleep(400_000)
        attach(app.screenshot(), name: "SettingsNoir")
    }

    private func attach(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
