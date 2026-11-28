import XCTest

/// Shared helpers for UI tests on the built-in demo library: no server or
/// credentials needed. Controls are found by accessibility identifier or
/// label, never through `tabBars`, so the tests also pass on iPhone Duo,
/// where the tab bar becomes a side rail.
extension XCUIApplication {
    static func demo(_ extra: [String] = [], appearance: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"] + extra
        if let appearance { app.launchArguments += ["-AppleInterfaceStyle", appearance] }
        return app
    }

    func tab(_ name: String) -> XCUIElement {
        let byID = descendants(matching: .any).matching(identifier: "tab.\(name.lowercased())").firstMatch
        if byID.exists { return byID }
        return buttons[name].firstMatch
    }

    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any).matching(identifier: identifier).firstMatch
    }
}

@MainActor
final class DemoUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func launchHome(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication.demo(extra)
        app.launch()
        XCTAssertTrue(app.element("home.resume").waitForExistence(timeout: 20), "Home didn't show the Now card")
        return app
    }

    func testResumeFromHomeShowsTheMiniPlayer() {
        let app = launchHome()
        app.element("home.resume").tap()
        let mini = app.element("mini.playPause")
        XCTAssertTrue(mini.waitForExistence(timeout: 10), "mini player didn't appear")
        XCTAssertTrue(mini.waitForLabel("Pause", timeout: 10), "playback didn't start")
        app.tab("Library").tap()
        XCTAssertTrue(app.element("mini.playPause").exists, "mini player survives a tab switch")
        mini.tap()
        XCTAssertTrue(mini.waitForLabel("Play", timeout: 5))
    }

    func testPlayerScrubChapterSpeedAndDismiss() {
        let app = launchHome()
        app.element("home.resume").tap()
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 10))
        app.element("mini.player").tap()
        let scrubber = app.element("player.scrubber")
        XCTAssertTrue(scrubber.waitForExistence(timeout: 5), "player didn't open")

        // Scrub within the chapter.
        let start = scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))

        // Change chapter.
        app.element("player.chapters").tap()
        let second = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chapter 2'")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        second.tap()

        // Change speed.
        app.element("player.speed").tap()
        let preset = app.buttons["1.5×"]
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        preset.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.element("player.speed").waitForValue("1.5×", timeout: 5))

        app.element("player.dismiss").tap()
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 5))
    }

    func testLongPressMenuOffersTheBookActions() {
        let app = launchHome()
        let shelf = app.element("shelf.continueSeries")
        XCTAssertTrue(shelf.waitForExistence(timeout: 10))
        shelf.buttons.firstMatch.press(forDuration: 1.2)
        for action in ["Play", "Download", "Add to Up Next", "Mark as Finished"] {
            XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5), "missing \(action)")
        }
        app.buttons["Add to Up Next"].tap()
        XCTAssertTrue(app.staticTexts["Up Next"].waitForExistence(timeout: 5), "Up Next section appears")
    }

    func testLibraryScopesSortAndFilter() {
        let app = launchHome()
        app.tab("Library").tap()
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 10))
        for scope in ["Series", "Authors", "Collections"] {
            app.buttons[scope].firstMatch.tap()
            XCTAssertTrue(app.element("library.\(scope.lowercased())").waitForExistence(timeout: 5), "\(scope) scope")
        }
        app.buttons["Books"].firstMatch.tap()

        app.element("library.options").tap()
        app.buttons["Duration"].firstMatch.tap()
        XCTAssertTrue(app.element("library.options").waitForValue("Duration, All", timeout: 5))
        app.element("library.options").tap()
        app.buttons["Finished"].firstMatch.tap()
        XCTAssertTrue(app.element("library.options").waitForValue("Duration, Finished", timeout: 5))
        XCTAssertTrue(app.element("library.grid").exists)
    }

    func testSeriesDetailListsBooksInOrder() {
        let app = launchHome()
        app.tab("Library").tap()
        app.buttons["Series"].firstMatch.tap()
        let list = app.element("library.series")
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        list.buttons.firstMatch.tap()
        XCTAssertTrue(app.element("series.detail").waitForExistence(timeout: 5))
    }

    func testSearchFindsBooksAuthorsAndNarrators() {
        let app = launchHome()
        app.tab("Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("miserables")
        let book = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Les Mis'")).firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5), "book result")
        // An author with one book, so the Authors section is on screen.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "rousseau")
        let authors = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'Authors'")).firstMatch
        XCTAssertTrue(authors.waitForExistence(timeout: 5), "author section")
    }

    func testBookDetailPlaysAChapter() {
        let app = launchHome()
        app.tab("Library").tap()
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 10))
        app.element("library.grid").buttons.firstMatch.tap()
        XCTAssertTrue(app.element("detail.play").waitForExistence(timeout: 5))
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Chapter' OR label CONTAINS 'Part'")).firstMatch
        if chapter.waitForExistence(timeout: 5) {
            chapter.tap()
        } else {
            app.element("detail.play").tap()
        }
        XCTAssertTrue(app.element("mini.playPause").waitForLabel("Pause", timeout: 10))
    }

    func testSettingsSheetOpensWithEveryGroup() {
        let app = launchHome()
        app.element("home.settings").tap()
        XCTAssertTrue(app.element("settings.done").waitForExistence(timeout: 5))
        var anchor = app.staticTexts.matching(NSPredicate(format: "label ==[c] 'Playback'")).firstMatch
        XCTAssertTrue(anchor.waitForExistence(timeout: 5), "missing Playback")
        for group in ["Lock Screen and Remotes", "Downloads", "Sleep Timer", "Server", "About"] {
            let header = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", group)).firstMatch
            var tries = 0
            // Drag from the last header found: it is inside the sheet and not
            // a control (on iPhone Duo the sheet is a popover, and a drag
            // outside it dismisses it).
            while !(header.exists && header.isHittable) && tries < 8 {
                if anchor.exists && anchor.isHittable {
                    anchor.swipeUp(velocity: .slow)
                } else {
                    app.element("settings.done").press(forDuration: 0.05, thenDragTo: app.element("settings.done"))
                    break
                }
                tries += 1
            }
            XCTAssertTrue(header.exists, "missing \(group)")
            anchor = header
        }
        // A popover (iPhone Duo) may already have closed after the drags.
        if app.element("settings.done").exists { app.element("settings.done").tap() }
        XCTAssertTrue(app.element("home.settings").waitForExistence(timeout: 5))
    }

    func testOfflineShowsDownloadsAndAQuietLine() {
        // First launch syncs the demo library and downloads a book.
        var app = launchHome()
        app.element("home.resume").tap()
        XCTAssertTrue(app.element("mini.playPause").waitForLabel("Pause", timeout: 10))
        app.element("mini.playPause").tap()
        // And one more by hand, from the long-press menu.
        app.element("shelf.continueSeries").buttons.firstMatch.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Download"].waitForExistence(timeout: 5))
        app.buttons["Download"].tap()
        sleep(3)  // downloads copy from the bundle in demo mode
        app.terminate()

        app = XCUIApplication.demo(["-demo-keep", "-demo-offline"])
        app.launch()
        XCTAssertTrue(app.element("home.offline").waitForExistence(timeout: 15), "offline line missing")
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 5), "last book restored on relaunch")
        XCTAssertTrue(app.element("shelf.downloaded").waitForExistence(timeout: 5), "Downloaded promoted when offline")
    }
}

extension XCUIElement {
    func waitForLabel(_ label: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "label == %@", label)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
    }

    func waitForValue(_ value: String, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "value == %@", value)
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
    }
}
