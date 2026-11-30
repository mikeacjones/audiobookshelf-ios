import XCTest

/// Captures the App Store screenshots from the app signed in to the local
/// screenshot server (`scripts/screenshots/server.sh`), whose library is
/// public-domain books with public-domain cover art and whose account is
/// invented, so nothing copyrighted and nobody's real library appears.
///
/// Skipped unless the server is given: `scripts/capture_screenshots.sh`
/// passes `SCREENSHOT_SERVER_URL`, `_USER` and `_PASS` (as
/// `TEST_RUNNER_…`). It only ever signs in to a server on this Mac.
///
/// Each attachment is named with a two-digit order prefix and its
/// appearance, "01-Home-light"; the script exports them to
/// `fastlane/screenshots/raw/`. The order and the three dark screenshots
/// follow `docs/listing-style.md`.
@MainActor
final class ScreenshotTests: XCTestCase {
    private struct Server {
        let url: String, user: String, password: String
    }

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func server() throws -> Server {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["SCREENSHOT_SERVER_URL"], let user = env["SCREENSHOT_SERVER_USER"], let password = env["SCREENSHOT_SERVER_PASS"] else {
            throw XCTSkip("Set SCREENSHOT_SERVER_URL/USER/PASS (scripts/screenshots/server.sh env) to capture screenshots")
        }
        // Never a real library: the screenshot server is on this machine.
        let host = URL(string: url)?.host
        guard host == "127.0.0.1" || host == "localhost" else {
            throw XCTSkip("SCREENSHOT_SERVER_URL must be the local screenshot server, not \(url)")
        }
        return Server(url: url, user: user, password: password)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        // Let covers load and animations settle.
        Thread.sleep(forTimeInterval: 2.5)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func launch(_ appearance: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = extra + ["-AppleInterfaceStyle", appearance]
        app.launch()
        return app
    }

    private func signIn(_ app: XCUIApplication, to server: Server) {
        let address = app.textFields["login.url"]
        XCTAssertTrue(address.waitForExistence(timeout: 20), "the sign-in screen (the app starts with no accounts)")
        func type(_ text: String, into field: XCUIElement) {
            field.tap()
            if let existing = field.value as? String, !existing.isEmpty, existing != field.placeholderValue {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
            }
            field.typeText(text)
        }
        type(server.url, into: address)
        type(server.user, into: app.textFields["login.username"])
        let password = app.secureTextFields["login.password"]
        password.tap()
        password.typeText(server.password)
        app.buttons["login.submit"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "signed in")
        // The system may offer to save the password, over the tab bar.
        let home = app.element("shelf.continue")
        for _ in 0..<4 where !home.waitForExistence(timeout: 8) {
            let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"]
            if notNow.exists { notNow.tap() }
            if app.buttons["Not Now"].exists { app.buttons["Not Now"].tap() }
        }
        XCTAssertTrue(home.waitForExistence(timeout: 30), "Home shows the books in progress once the library has synced")
    }

    /// A first tap on a tab bar that has only just appeared is sometimes
    /// lost: tap until the screen shows.
    private func open(_ tab: String, until identifier: String, in app: XCUIApplication) {
        let landmark = app.element(identifier)
        for _ in 0..<5 where !landmark.exists {
            app.tab(tab).tap()
            _ = landmark.waitForExistence(timeout: 6)
        }
        XCTAssertTrue(landmark.exists, "\(tab) is showing")
    }

    /// Asks for a book in a Home shelf to be downloaded, from its menu.
    private func download(_ book: XCUIElement, in app: XCUIApplication) {
        guard book.exists else { return }
        book.press(forDuration: 1.2)
        let download = app.buttons["Download"]
        if download.waitForExistence(timeout: 5) {
            download.tap()
        } else {
            // Already downloaded or on its way: close the menu.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05)).tap()
        }
    }

    private func tile(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        let tile = app.element(id)
        var tries = 0
        while !(tile.exists && tile.isHittable) && tries < 8 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        XCTAssertTrue(tile.exists, "missing \(id)")
        return tile
    }

    func testStoreScreenshots() throws {
        let server = try server()

        // MARK: Light

        var app = launch("Light", ["-resetAccounts"])
        signIn(app, to: server)
        capture(app, "01-Home-light")

        // Downloads under way: two books asked for from Home. The
        // screenshot server's proxy slows them, so they are still coming
        // in when the list is opened.
        let nextInSeries = app.element("shelf.continueSeries")
        XCTAssertTrue(nextInSeries.waitForExistence(timeout: 10), "Home shows Continue Series")
        download(nextInSeries.buttons.element(boundBy: 0), in: app)
        download(nextInSeries.buttons.element(boundBy: 1), in: app)
        let indicator = app.element("home.downloads")
        XCTAssertTrue(indicator.waitForExistence(timeout: 20), "unfinished downloads show on Home")
        // Long enough for both to have something in.
        Thread.sleep(forTimeInterval: 8)
        indicator.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "downloads.cancel").firstMatch.waitForExistence(timeout: 5), "the downloads list")
        capture(app, "03-Downloads-light")
        app.buttons["Done"].firstMatch.tap()

        open("Library", until: "library.grid", in: app)
        capture(app, "04-Library-light")

        // A playlist, with its books.
        app.buttons["Lists"].firstMatch.tap()
        XCTAssertTrue(app.element("library.collections").waitForExistence(timeout: 10))
        let playlist = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Winter Evenings'")).firstMatch
        XCTAssertTrue(playlist.waitForExistence(timeout: 10), "the playlist the server script made")
        playlist.tap()
        XCTAssertTrue(app.element("list.play").waitForExistence(timeout: 10))
        capture(app, "06-Playlist-light")

        // Start again rather than back out, as below: on iPhone Duo some
        // of these screens have no back button to find.
        app.terminate()
        app = launch("Light")
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 30), "Home didn't load")
        open("Library", until: "library.grid", in: app)
        app.element("library.bookmarksButton").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "bookmark.row").firstMatch.waitForExistence(timeout: 10), "bookmarks from the server")
        capture(app, "07-Bookmarks-light")
        app.terminate()

        // MARK: Dark

        app = launch("Dark")
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 30), "Home didn't load")
        // The book last listened to, playing: the cover is at its full
        // size only while it plays.
        app.playFromHome()
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 20))
        XCTAssertTrue(app.element("mini.playPause").waitForLabel("Pause", timeout: 30), "the book is playing")
        app.element("mini.player").tap()
        XCTAssertTrue(app.element("player.scrubber").waitForExistence(timeout: 10))
        capture(app, "02-Player-dark")
        app.element("player.dismiss").tap()
        XCTAssertTrue(app.element("mini.playPause").waitForExistence(timeout: 10))
        app.element("mini.playPause").tap()

        // A series part-way through: progress, the next book, ticked covers.
        open("Library", until: "library.grid", in: app)
        app.buttons["Series"].firstMatch.tap()
        XCTAssertTrue(app.element("library.series").waitForExistence(timeout: 10))
        app.staticTexts["Sherlock Holmes"].firstMatch.tap()
        XCTAssertTrue(app.element("series.primary").waitForExistence(timeout: 10))
        capture(app, "05-Series-dark")
        app.terminate()

        // The themes, with a dark one chosen.
        app = launch("Dark")
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 30), "Home didn't load")
        app.element("home.settings").tap()
        XCTAssertTrue(app.element("settings.appearance").waitForExistence(timeout: 10))
        app.element("settings.appearance").tap()
        XCTAssertTrue(app.element("appearance.mode").waitForExistence(timeout: 10))
        // Forced dark, so that only the dark themes are listed.
        app.element("appearance.mode").buttons["Dark"].tap()
        tile(app, "theme.dark.tokyoNight").tap()
        capture(app, "08-Appearance-dark")
        // Settings are shared by every account on this simulator: put the
        // system look back for whatever runs next.
        tile(app, "theme.dark.system").tap()
        let mode = app.element("appearance.mode")
        for _ in 0..<6 where !(mode.exists && mode.isHittable) { app.swipeDown() }
        if mode.exists, mode.isHittable { mode.buttons["System"].tap() }
    }
}
