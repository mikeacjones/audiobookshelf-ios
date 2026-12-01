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

    /// A book's page has a button for the watch beside the iPhone's: a
    /// tap asks the watch for the book, the button follows it until it is
    /// there, and its menu takes it off again. The page's More menu no
    /// longer has the watch item.
    func testTheBookPageDownloadsToTheWatchFromItsOwnButton() {
        continueAfterFailure = false
        let app = XCUIApplication.demo(["-pretendWatch"])
        app.launch()
        let shelf = app.element("shelf.continue")
        XCTAssertTrue(shelf.waitForExistence(timeout: 15))
        shelf.buttons.firstMatch.tap()
        let watch = app.element("detail.watch")
        let phone = app.element("detail.download")
        XCTAssertTrue(watch.waitForExistence(timeout: 10), "the watch has a button on the page")
        XCTAssertEqual(watch.label, "Download to Apple Watch")
        XCTAssertEqual(phone.label, "Download to iPhone")
        XCTAssertEqual(watch.frame.midY, phone.frame.midY, accuracy: 1, "in one row with the iPhone's")

        app.element("detail.more").tap()
        XCTAssertTrue(app.buttons["Add to Playlist…"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Download to Apple Watch'")).count, 1,
                       "only the page's own button: the More menu no longer has the watch item")
        // Closes the menu; a tap outside an open menu does nothing else.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).tap()

        watch.tap()
        XCTAssertTrue(watch.waitForValue("On your watch", timeout: 10), "it downloads and is on the watch (\(watch.value ?? ""))")
        watch.tap()
        app.buttons["Remove"].tap()
        XCTAssertTrue(watch.waitForValue("Not downloaded", timeout: 10), "and it comes off again")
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

    /// A book sent to the watch is marked on its cover and in its row, and
    /// the Library's "On Apple Watch" filter lists it alone.
    func testTheBooksOnTheWatchAreMarkedAndCanBeListed() {
        continueAfterFailure = false
        let app = XCUIApplication.demo(["-pretendWatch"])
        app.launch()
        let shelf = app.element("shelf.continue")
        XCTAssertTrue(shelf.waitForExistence(timeout: 15))
        let cover = shelf.buttons.firstMatch
        let id = cover.identifier
        XCTAssertFalse(cover.label.contains("Apple Watch"), "not marked before it is sent")
        cover.press(forDuration: 1.2)
        app.buttons["Download to Apple Watch"].tap()
        let onWatch = NSPredicate(format: "label CONTAINS 'on Apple Watch'")
        let marked = XCTNSPredicateExpectation(predicate: onWatch, object: app.element(id))
        XCTAssertEqual(XCTWaiter().wait(for: [marked], timeout: 10), .completed, "the cover says it is on the watch")

        app.tab("Library").tap()
        app.element("library.options").tap()
        app.buttons["On Apple Watch"].firstMatch.tap()
        XCTAssertTrue(app.element("library.options").waitForValue("Title, On Apple Watch", timeout: 5))
        XCTAssertTrue(app.element("library.grid").waitForButtonCount(1, timeout: 5), "only the book on the watch")
        XCTAssertTrue(app.element(id).label.contains("on Apple Watch"))
        app.element("books.layout").tap()
        let row = XCTNSPredicateExpectation(predicate: onWatch, object: app.element(id))
        XCTAssertEqual(XCTWaiter().wait(for: [row], timeout: 5), .completed, "and so does its row")
    }
}
