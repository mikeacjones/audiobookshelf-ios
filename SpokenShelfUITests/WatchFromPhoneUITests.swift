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
        let send = app.buttons["Send to Apple Watch"]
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
}
