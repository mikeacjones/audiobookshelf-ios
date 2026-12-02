import XCTest

/// Runs the system accessibility audit on every main screen of the demo
/// library, in light and dark.
@MainActor
final class AccessibilityAuditTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = true
    }

    func testAuditLight() throws { try auditAllScreens(appearance: "Light") }
    func testAuditDark() throws { try auditAllScreens(appearance: "Dark") }

    /// Every audit type except Dynamic Type and text clipping: those flag
    /// deliberate line limits (the four-line description, one-line rows)
    /// and system Form rows, so the largest text size is checked by
    /// `testLargestTextSizeScreens` instead, by screenshot.
    static let auditTypes: XCUIAccessibilityAuditType = [.contrast, .elementDetection, .hitRegion, .sufficientElementDescription, .trait]

    /// Whether the tabs, toolbar and clock are a rail at the side (iPhone
    /// Duo's outer display) rather than bars.
    private var sideRail = false

    /// `clockAlone`: a screen with none of its own controls in the side
    /// rail, which leaves the system clock there by itself.
    private func audit(_ app: XCUIApplication, _ screen: String, clockAlone: Bool = false) throws {
        var unplaced: [String] = []
        try app.performAccessibilityAudit(for: Self.auditTypes) { issue in
            // Ignore issues in system-drawn views we don't control (the
            // tab bar, search field and AirPlay button).
            if let element = issue.element, element.elementType == .tabBar || element.elementType == .searchField
                || element.identifier == "AirPlay" {
                return true
            }
            // The search field's own clear button is 20 points square;
            // it is the system's, inside the field ignored above.
            if issue.auditType == .hitRegion, issue.element?.elementType == .button, issue.element?.label == "Clear text" {
                return true
            }
            // "Nearly passed" is the system's own secondary label colour;
            // and text sliding under the translucent tab bar and mini
            // player is measured against the bar, not the page.
            // A row scrolled half under the tab bar has a small visible
            // hit area; it is full size once scrolled into view.
            if issue.auditType == .hitRegion, let frame = issue.element?.frame, frame.maxY > app.frame.height - 170 { return true }
            if issue.auditType == .contrast {
                if issue.compactDescription.localizedCaseInsensitiveContains("nearly") { return true }
                if let frame = issue.element?.frame, frame.maxY > app.frame.height - 170 || frame.minY < 130 { return true }
            }
            // "Potentially inaccessible text" with no element is the audit
            // reading the screen's pixels: a heading cut in half by the
            // translucent tab bar reads as text with nothing behind it.
            // Looked at again below, with the page moved a little.
            if issue.auditType == .elementDetection, issue.element == nil {
                unplaced.append(issue.compactDescription)
                return true
            }
            XCTFail("\(screen): \(issue.compactDescription) — \(issue.element?.debugDescription.prefix(200) ?? "")")
            return true
        }
        guard !unplaced.isEmpty else { return }
        // Text that really is not exposed is still there after a nudge;
        // text that was only half under the bar is not.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -90)))
        let clockInRail = sideRail && clockAlone
        try app.performAccessibilityAudit(for: .elementDetection) { issue in
            // Alone in the rail, the system clock reads to the audit as
            // the app's text with nothing behind it; with the status bar
            // hidden the player passes.
            if issue.element == nil, !clockInRail {
                XCTFail("\(screen): \(issue.compactDescription), also with the page moved")
            }
            return true
        }
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: 90)))
    }

    private func auditAllScreens(appearance: String) throws {
        let app = XCUIApplication.demo(appearance: appearance)
        app.launch()
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 20))
        try audit(app, "Home")
        sideRail = app.tab("Home").frame.minX > app.frame.midX

        app.tab("Library").tap()
        if !app.element("library.grid").waitForExistence(timeout: 5) { app.tab("Library").tap() }
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 10))
        try audit(app, "Library")

        app.element("library.grid").buttons.firstMatch.tap()
        XCTAssertTrue(app.element("detail.play").waitForExistence(timeout: 5))
        try audit(app, "Book detail")

        app.element("detail.play").tap()
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 10))
        app.element("mini.playPause").tap()
        app.element("mini.player").tap()
        XCTAssertTrue(app.element("player.scrubber").waitForExistence(timeout: 5))
        try audit(app, "Player", clockAlone: true)
        app.element("player.bookmark").tap()
        XCTAssertTrue(app.element("bookmarks.add").waitForExistence(timeout: 5))
        try audit(app, "Bookmarks sheet", clockAlone: true)
        app.element("bookmarks.close").tap()
        app.element("player.dismiss").tap()

        app.tab("Search").tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("doyle\n")
        _ = app.staticTexts["Books"].waitForExistence(timeout: 5)
        try audit(app, "Search")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.element("home.settings").waitForExistence(timeout: 20))
        app.element("home.settings").tap()
        XCTAssertTrue(app.element("settings.done").waitForExistence(timeout: 5))
        try audit(app, "Settings")

        app.element("settings.appearance").tap()
        XCTAssertTrue(app.element("appearance.mode").waitForExistence(timeout: 5))
        try audit(app, "Appearance")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 20))
        app.tab("Library").tap()
        app.element("library.bookmarksButton").tap()
        XCTAssertTrue(app.element("library.bookmarks").waitForExistence(timeout: 5))
        try audit(app, "Bookmarks")
        // Back by the tab: on iPhone Duo's outer display the back button
        // is in the side rail, not the navigation bar.
        app.tab("Library").tap()
        // Lists, a list's page, and the Add to Playlist sheet.
        app.buttons["Lists"].firstMatch.tap()
        XCTAssertTrue(app.element("library.collections").waitForExistence(timeout: 5))
        try audit(app, "Lists")
        let aList = app.descendants(matching: .any).matching(identifier: "list.collection").firstMatch
        if aList.waitForExistence(timeout: 3) {
            aList.tap()
            XCTAssertTrue(app.element("list.play").waitForExistence(timeout: 5))
            try audit(app, "List page")
            app.tab("Library").tap()
        }
        app.buttons["Books"].firstMatch.tap()
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 5))
        app.element("library.grid").buttons.firstMatch.press(forDuration: 1.2)
        if app.buttons["Add to Playlist…"].firstMatch.waitForExistence(timeout: 5) {
            app.buttons["Add to Playlist…"].firstMatch.tap()
            XCTAssertTrue(app.element("addToList.new").waitForExistence(timeout: 5))
            try audit(app, "Add to Playlist")
            app.element("addToList.close").tap()
        }
        app.buttons["Series"].firstMatch.tap()
        XCTAssertTrue(app.element("library.series").waitForExistence(timeout: 5))
        app.staticTexts["Sherlock Holmes"].firstMatch.tap()
        XCTAssertTrue(app.element("series.primary").waitForExistence(timeout: 5))
        try audit(app, "Series")
    }

    /// The largest accessibility text size on each screen, attached as
    /// screenshots for review (ss-19u.29).
    func testLargestTextSizeScreens() {
        let app = XCUIApplication.demo(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL", "-pretendWatch"])
        app.launch()
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 20))
        attach(app, "XXXL-Home")
        app.playFromHome()
        XCTAssertTrue(app.element("mini.player").waitForExistence(timeout: 10))
        app.element("mini.playPause").tap()
        app.element("mini.player").tap()
        XCTAssertTrue(app.element("player.scrubber").waitForExistence(timeout: 5))
        attach(app, "XXXL-Player")
        app.swipeUp()
        attach(app, "XXXL-Player-Controls")
        app.element("player.dismiss").tap()
        app.tab("Library").tap()
        XCTAssertTrue(app.element("library.grid").waitForExistence(timeout: 10))
        attach(app, "XXXL-Library")
        app.element("library.grid").buttons.firstMatch.tap()
        XCTAssertTrue(app.element("detail.play").waitForExistence(timeout: 5))
        attach(app, "XXXL-Book")
        // A toast of several lines, inside its glass (ss-zh7).
        app.tab("Library").tap()
        app.buttons["Series"].firstMatch.tap()
        app.element("library.series").buttons.firstMatch.tap()
        XCTAssertTrue(app.element("series.more").waitForExistence(timeout: 5))
        for _ in 0..<2 {
            app.element("series.more").tap()
            app.buttons["Download Unplayed to Apple Watch"].tap()
        }
        XCTAssertTrue(app.staticTexts["Its unplayed books are already on your watch or on their way"].waitForExistence(timeout: 2))
        attach(app, "XXXL-Toast", settle: 0)
        app.tab("Home").tap()
        app.element("home.settings").tap()
        XCTAssertTrue(app.element("settings.done").waitForExistence(timeout: 5))
        attach(app, "XXXL-Settings")
    }

    /// `settle`: 0 for a toast, which is gone after three seconds.
    private func attach(_ app: XCUIApplication, _ name: String, settle: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: settle)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
