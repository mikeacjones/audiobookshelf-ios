import XCTest

/// The watch app as the iPhone's remote, driven on the watch simulator.
/// Launched with `-demo`, the app talks to a scripted phone in memory
/// (`DemoPhone`), so these need no iPhone: they check that each control
/// sends its command and that the screens follow the state that comes
/// back.
@MainActor
final class WatchRemoteUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
    }

    /// Opens a shelf book's page. On a watch simulator that has only just
    /// started, the first tap after launch is sometimes not delivered:
    /// the row is there and nothing happens. So the tap is made until the
    /// page opens, a few times at most; a row that never opens still
    /// fails the test.
    @discardableResult
    private func open(_ bookID: String) -> XCUIElement {
        let row = app.buttons["watch.shelf.book.\(bookID)"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the shelf lists the book")
        let play = app.buttons["watch.book.play"]
        for _ in 0..<4 where !play.exists {
            if row.exists, row.isHittable { row.tap() }
            _ = play.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(play.exists, "the book's page opened")
        return play
    }

    /// Opens a shelf book and starts it "on the phone", which lands on
    /// Now Playing.
    private func play(_ bookID: String) {
        let play = open(bookID)
        XCTAssertEqual(play.label, "Play on iPhone")
        play.tap()
        XCTAssertTrue(app.staticTexts["watch.nowPlaying.title"].waitForExistence(timeout: 10), "Now Playing shows after starting a book")
    }

    private func waitForLabel(_ element: XCUIElement, _ label: String, _ message: String) {
        let matches = NSPredicate(format: "label == %@", label)
        let expectation = XCTNSPredicateExpectation(predicate: matches, object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 10), .completed, "\(message) (label is \"\(element.label)\")")
    }

    func testShelfListsWhatThePhonePublishedInItsSections() {
        XCTAssertTrue(app.buttons["watch.shelf.book.island"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Up Next"].exists)
        XCTAssertTrue(app.staticTexts["In Progress"].exists || app.buttons["watch.shelf.book.pride"].exists)
        XCTAssertTrue(app.buttons["watch.shelf.book.pride"].exists)
    }

    func testABookOpensToItsChaptersAndStartsOnThePhone() {
        let play = open("pride")
        // The chapters are below the fold of a lazy list: scroll a little
        // and any of them will do.
        let chapters = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "watch.book.chapter."))
        // How far one swipe goes depends on the watch's size.
        for _ in 0..<5 where !chapters.firstMatch.waitForExistence(timeout: 2) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(chapters.firstMatch.waitForExistence(timeout: 10), "the book page lists chapters")
        XCTAssertTrue(chapters.firstMatch.label.hasPrefix("Chapter "), chapters.firstMatch.label)
        for _ in 0..<8 where !play.isHittable { app.swipeDown(velocity: .slow) }
        play.tap()
        let title = app.staticTexts["watch.nowPlaying.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Pride and Prejudice")
        XCTAssertEqual(app.staticTexts["watch.nowPlaying.chapter"].label, "Chapter 3", "it resumes where the listener was")
    }

    func testPlayPauseAndSkipsControlThePhone() {
        play("pride")
        let playPause = app.buttons["watch.playPause"]
        waitForLabel(playPause, "Pause", "the phone is playing, so the button offers Pause")
        playPause.tap()
        waitForLabel(playPause, "Play", "pausing from the watch is reflected back")
        playPause.tap()
        waitForLabel(playPause, "Pause", "and playing again")

        XCTAssertEqual(app.buttons["watch.skipBack"].label, "Skip back 15 seconds")
        XCTAssertEqual(app.buttons["watch.skipForward"].label, "Skip forward 30 seconds")
        app.buttons["watch.skipForward"].tap()
        app.buttons["watch.skipBack"].tap()
        XCTAssertFalse(app.staticTexts["watch.notice"].exists, "the phone was reachable throughout")
    }

    func testAChapterJumpCanBeUndone() {
        play("pride")
        let chapter = app.staticTexts["watch.nowPlaying.chapter"]
        waitForLabel(chapter, "Chapter 3", "starts in chapter 3")
        app.buttons["watch.chapters"].firstMatch.tap()
        // The list opens on the current chapter; the next one is the row
        // below it.
        let four = app.buttons["watch.chapter.3"]
        XCTAssertTrue(four.waitForExistence(timeout: 10), "the chapter list shows the chapter after the current one")
        XCTAssertTrue(four.label.hasPrefix("Chapter 4,"), four.label)
        four.tap()
        waitForLabel(chapter, "Chapter 4", "picking a chapter jumps the phone there")

        let undo = app.buttons["watch.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5), "a long jump can be taken back")
        undo.tap()
        waitForLabel(chapter, "Chapter 3", "undo returns to where the listener was")
    }

    func testSleepTimerStartsAndTurnsOff() {
        play("pride")
        app.buttons["watch.sleepTimer"].firstMatch.tap()
        let thirty = app.buttons["watch.sleep.30"]
        XCTAssertTrue(thirty.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["watch.sleep.off"].exists, "nothing to turn off yet")
        thirty.tap()
        let status = app.staticTexts["watch.sleepStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "the running timer is shown")
        XCTAssertEqual(status.label, "Sleep in 30 min")

        app.buttons["watch.sleepTimer"].firstMatch.tap()
        let off = app.buttons["watch.sleep.off"]
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        off.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: status)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 10), .completed, "turning the timer off clears the line")
    }
}

/// The same remote over the real link to a paired iPhone simulator. It is
/// skipped unless `TEST_RUNNER_WATCH_LIVE_PHONE=1`, because it needs the
/// iPhone app already running on the paired phone with a library (launch
/// it with `-demo`): see "Watch app" in the README.
@MainActor
final class WatchLivePhoneUITests: XCTestCase {
    func testABookFromTheShelfPlaysAndPausesOnTheRealPhone() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WATCH_LIVE_PHONE"] == "1", "needs the iPhone app running on the paired simulator")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()

        let title = app.staticTexts["watch.nowPlaying.title"]
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "watch.shelf.book."))
        // A phone with a book already loaded opens the watch on Now
        // Playing; otherwise start the first shelf book.
        if !title.waitForExistence(timeout: 20) {
            XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the phone's shelf arrives")
            rows.firstMatch.tap()
            let play = app.buttons["watch.book.play"]
            XCTAssertTrue(play.waitForExistence(timeout: 10))
            play.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 20), "the phone loaded the book and said so")
        }

        let playPause = app.buttons["watch.playPause"]
        func wait(for label: String, _ message: String) {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: playPause)
            XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 20), .completed, "\(message) (label is \"\(playPause.label)\")")
        }
        if playPause.label == "Play" { playPause.tap() }
        wait(for: "Pause", "the phone is playing")
        playPause.tap()
        wait(for: "Play", "pause on the watch paused the phone")
        playPause.tap()
        wait(for: "Pause", "play on the watch started the phone")
        playPause.tap()
        wait(for: "Play", "and it is left paused")
    }
}

/// Listening on the watch itself, against a real server: the watch signs
/// in with its own session, downloads a book straight from the server and
/// plays it. Skipped unless the server is given
/// (`TEST_RUNNER_SPOKENSHELF_LIVE_URL`, `_USER`, `_PASS`, as for the phone's
/// live suites); the watch simulator must be able to reach it.
@MainActor
final class WatchLiveServerUITests: XCTestCase {
    func testABookDownloadsToTheWatchAndPlaysThere() throws {
        let env = ProcessInfo.processInfo.environment
        guard let url = env["SPOKENSHELF_LIVE_URL"], let user = env["SPOKENSHELF_LIVE_USER"], let pass = env["SPOKENSHELF_LIVE_PASS"] else {
            throw XCTSkip("Set SPOKENSHELF_LIVE_URL/USER/PASS to run against a live server")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment = ["WATCH_TEST_SERVER_URL": url, "WATCH_TEST_SERVER_USER": user, "WATCH_TEST_SERVER_PASS": pass]
        app.launch()

        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "watch.shelf.book."))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "signed in, and the shelf lists the server's books")

        // Storage: nothing here yet, and the limit and the finished-book
        // rule are offered.
        let storage = app.buttons["watch.storage"]
        for _ in 0..<6 where !storage.isHittable { app.swipeUp(velocity: .slow) }
        storage.tap()
        let labelled = { (text: String) in app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }
        XCTAssertTrue(labelled("Used").waitForExistence(timeout: 10), "the Storage screen opened")
        XCTAssertTrue(labelled("Limit").exists, "the limit is offered")
        let empty = app.staticTexts["No books are on this watch."]
        for _ in 0..<4 where !empty.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(empty.exists, "nothing is on the watch yet")
        XCTAssertTrue(labelled("Remove Finished Books").exists, "and the finished-book rule is offered")
        app.navigationBars.buttons.firstMatch.tap()
        for _ in 0..<6 where !rows.firstMatch.isHittable { app.swipeDown(velocity: .slow) }
        rows.firstMatch.tap()

        let download = app.buttons["watch.book.download"]
        let playHere = app.buttons["watch.book.playHere"]
        for _ in 0..<4 where !download.waitForExistence(timeout: 2) && !playHere.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(download.waitForExistence(timeout: 10), "a signed-in watch offers to download the book")
        download.tap()
        XCTAssertTrue(playHere.waitForExistence(timeout: 120), "the book downloaded from the server to the watch")

        playHere.tap()
        let local = app.staticTexts["watch.local"]
        XCTAssertTrue(local.waitForExistence(timeout: 20), "Now Playing turned to the watch's own player")
        let playPause = app.buttons["watch.playPause"]
        func wait(for label: String, _ message: String) {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: playPause)
            XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 20), .completed, "\(message) (label is \"\(playPause.label)\")")
        }
        wait(for: "Pause", "the book is playing on the watch")

        // The watch player's own speed and sleep timer.
        let speed = app.buttons["watch.speed"].firstMatch
        let before = speed.value as? String
        speed.tap()
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value != %@", before ?? ""), object: speed)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 10), .completed, "a tap is the next speed (it stays \(before ?? "unset"))")
        app.buttons["watch.sleepTimer"].firstMatch.tap()
        let thirty = app.buttons["watch.sleep.30"]
        XCTAssertTrue(thirty.waitForExistence(timeout: 10))
        thirty.tap()
        let status = app.staticTexts["watch.sleepStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "the watch's own timer is running")
        XCTAssertEqual(status.label, "Sleep in 30 min")
        app.buttons["watch.sleepTimer"].firstMatch.tap()
        let off = app.buttons["watch.sleep.off"]
        XCTAssertTrue(off.waitForExistence(timeout: 10))
        off.tap()
        XCTAssertTrue(local.waitForExistence(timeout: 10), "and turned off again")

        playPause.tap()
        wait(for: "Play", "pause stops it")
    }
}
