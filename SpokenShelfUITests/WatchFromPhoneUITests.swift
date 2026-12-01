import XCTest

/// Managing the watch's books from the phone: send a book from its menu,
/// see it waiting and then on the watch in Settings, change the limit,
/// and remove it. The watch is a stand-in (`-pretendWatch`): the phone's
/// side and the link are real.
@MainActor
final class WatchFromPhoneUITests: XCTestCase {
    func testABookIsSentToTheWatchShownThereAndRemovedAllFromThePhone() {
        continueAfterFailure = false
        let app = XCUIApplication.demo(["-pretendWatch"])
        app.launch()
        let shelf = app.element("shelf.continue")
        XCTAssertTrue(shelf.waitForExistence(timeout: 15))
        shelf.buttons.firstMatch.press(forDuration: 1.2)
        let send = app.buttons["Download to Apple Watch"]
        XCTAssertTrue(send.waitForExistence(timeout: 5), "a book's menu offers the watch")
        send.tap()

        app.element("home.settings").tap()
        let row = app.element("settings.watch")
        for _ in 0..<6 where !row.waitForExistence(timeout: 1) || !row.isHittable { app.swipeUp() }
        row.tap()
        let held = app.descendants(matching: .any).matching(identifier: "watch.settings.held")
        XCTAssertTrue(held.firstMatch.waitForExistence(timeout: 10), "the book is listed as on the watch")
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !(held.firstMatch.label.contains("Downloading")) }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [done], timeout: 10), .completed, "and finishes downloading (\(held.firstMatch.label))")
        XCTAssertTrue(app.element("watch.settings.limit").exists, "the limit can be set from the phone")
        XCTAssertTrue(app.element("watch.settings.removeFinished").exists)

        // Remove it from the phone.
        held.firstMatch.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertFalse(held.firstMatch.waitForExistence(timeout: 3), "gone from the list")
    }

    /// A playlist kept on the watch: its next unfinished book goes there,
    /// the list shows under Lists Kept on Apple Watch, and turning it off
    /// takes the book back off.
    func testAListKeptOnTheWatchSendsItsNextBookAndStopsWhenTurnedOff() {
        continueAfterFailure = false
        let app = XCUIApplication.demo(["-pretendWatch"])
        app.launch()
        XCTAssertTrue(app.element("shelf.continue").waitForExistence(timeout: 15))
        app.tab("Library").tap()
        app.buttons["Lists"].firstMatch.tap()
        let list = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'list.playlist' OR identifier BEGINSWITH 'list.collection'")).firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10), "the demo has a list")
        list.tap()
        XCTAssertTrue(app.element("list.page").waitForExistence(timeout: 5))
        app.element("list.more").tap()
        let keep = app.buttons["Keep on Apple Watch"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "a list's menu offers to keep it on the watch")
        keep.tap()

        app.tab("Home").tap()
        app.element("home.settings").tap()
        let row = app.element("settings.watch")
        for _ in 0..<6 where !row.waitForExistence(timeout: 1) || !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.element("watch.settings.list").waitForExistence(timeout: 5), "the list is under Lists Kept on Apple Watch")
        XCTAssertTrue(app.element("watch.settings.listDepth").exists)
        let held = app.descendants(matching: .any).matching(identifier: "watch.settings.held")
        XCTAssertTrue(held.firstMatch.waitForExistence(timeout: 10), "its next book is on its way to the watch")
        XCTAssertEqual(held.count, 1, "the next book only, by default")

        // Stop keeping it: the book is taken off again.
        app.element("watch.settings.list").swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertFalse(app.element("watch.settings.list").waitForExistence(timeout: 2))
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in held.count == 0 }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 8), .completed, "and its book leaves the watch")
    }
}
