import XCTest
@testable import ShelfCore

/// The phone-watch link through its two ends, joined by an in-memory
/// transport: what the watch ends up knowing, and what the phone is asked
/// to do.
@MainActor
final class WatchLinkTests: XCTestCase {
    private var phoneWire: InMemoryWatchLinkTransport!
    private var watchWire: InMemoryWatchLinkTransport!
    private var phone: PhoneSideLink!
    private var watch: WatchSideLink!
    private var commands: [WatchCommand] = []
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() async throws {
        (phoneWire, watchWire) = InMemoryWatchLinkTransport.pair()
        phone = PhoneSideLink(transport: phoneWire)
        watch = WatchSideLink(transport: watchWire)
        commands = []
        phone.onCommand = { [unowned self] in self.commands.append($0) }
    }

    private func startBoth() {
        phone.start()
        watch.start()
    }

    private func book(_ id: String, place: WatchShelfBook.Place = .inProgress, chapters: Int = 2) -> WatchShelfBook {
        WatchShelfBook(id: id, title: "Book \(id)", author: "Author", duration: 3600, position: 120, isFinished: false, place: place,
                       chapters: (0..<chapters).map { BookChapter(id: $0, start: Double($0) * 100, end: Double($0 + 1) * 100, title: "Chapter \($0 + 1)") })
    }

    private func playing(_ position: Double, at date: Date, rate: Float = 1) -> PhonePlayerState {
        PhonePlayerState(bookID: "1", title: "Book 1", author: "Author", isPlaying: true, position: position, duration: 3600, rate: rate, asOf: date)
    }

    /// Lets the messages the phone sends from a task arrive.
    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    // MARK: Shelf

    func test_theWatchReceivesTheShelfThePhonePublishes() {
        startBoth()
        let shelf = WatchShelf(books: [book("1", place: .current), book("2", place: .upNext)])
        phone.publish(shelf: shelf)
        XCTAssertEqual(watch.shelf, shelf)
    }

    func test_aWatchAppOpenedLaterStartsFromTheLatestShelfAndPlayerState() {
        phone.start()
        phone.publish(shelf: WatchShelf(books: [book("1")]))
        phone.publish(shelf: WatchShelf(books: [book("1"), book("2")]))
        phone.publish(player: PhonePlayerState(bookID: "1", title: "Book 1", isPlaying: false, position: 50, duration: 3600, asOf: t0))
        XCTAssertTrue(watch.shelf.books.isEmpty, "the watch app is not running yet")

        watch.start()
        XCTAssertEqual(watch.shelf.books.map(\.id), ["1", "2"], "only the latest shelf is delivered")
        XCTAssertEqual(watch.player?.position, 50)
    }

    func test_publishingTheSameShelfAgainSendsNothing() {
        startBoth()
        let shelf = WatchShelf(books: [book("1")])
        phone.publish(shelf: shelf)
        phone.publish(shelf: shelf)
        XCTAssertEqual(phoneWire.sentContexts.count, 1)
    }

    func test_aShelfTooBigForTheLinkLosesChaptersFromTheEndThenBooks() throws {
        let big = WatchShelf(books: (1...6).map { book("\($0)", place: $0 == 1 ? .current : .inProgress, chapters: 300) })
        XCTAssertGreaterThan(try JSONEncoder().encode(big).count, WatchShelf.byteBudget)

        let fitted = big.fitting()
        XCTAssertLessThanOrEqual(try JSONEncoder().encode(fitted).count, WatchShelf.byteBudget)
        XCTAssertEqual(fitted.books.map(\.id), big.books.map(\.id), "chapters go before books do")
        XCTAssertEqual(fitted.books.first?.chapters.count, 300, "the current book keeps its chapters longest")
        XCTAssertTrue(fitted.books.last!.chapters.isEmpty)

        let tiny = big.fitting(bytes: 200)
        XCTAssertEqual(tiny.books.map(\.id), ["1"], "the first book is never dropped")
        XCTAssertEqual(WatchShelf(books: [book("1")]).fitting(), WatchShelf(books: [book("1")]), "a small shelf is untouched")
    }

    // MARK: Player state

    func test_playAndPauseReachTheWatch() async {
        startBoth()
        phone.publish(player: playing(100, at: t0))
        await settle()
        XCTAssertEqual(watch.player?.isPlaying, true)

        var paused = playing(130, at: t0.addingTimeInterval(30))
        paused.isPlaying = false
        phone.publish(player: paused)
        await settle()
        XCTAssertEqual(watch.player?.isPlaying, false)
        XCTAssertEqual(watch.player?.position, 130)
        XCTAssertEqual(phoneWire.sentMessages.count, 2, "each change is also sent live")
    }

    func test_thePhoneStaysQuietWhileABookSimplyPlays() async {
        startBoth()
        phone.publish(player: playing(100, at: t0))
        // Ten seconds on, the phone is where the watch has counted to.
        phone.publish(player: playing(110, at: t0.addingTimeInterval(10)))
        phone.publish(player: playing(125, at: t0.addingTimeInterval(25)))
        await settle()
        XCTAssertEqual(phoneWire.sentContexts.count, 1)
        XCTAssertEqual(watch.player?.position(at: t0.addingTimeInterval(25)), 125)
    }

    func test_aSeekOrASpeedChangeIsSent() async {
        startBoth()
        phone.publish(player: playing(100, at: t0))
        phone.publish(player: playing(900, at: t0.addingTimeInterval(1)))
        await settle()
        XCTAssertEqual(watch.player?.position, 900, "a jump is not what the watch would have counted to")

        phone.publish(player: playing(901, at: t0.addingTimeInterval(2), rate: 1.5))
        await settle()
        XCTAssertEqual(watch.player?.rate, 1.5)
    }

    func test_theWatchCountsForwardAtThePlaybackRateAndStopsAtTheEnd() {
        let state = playing(100, at: t0, rate: 2)
        XCTAssertEqual(state.position(at: t0.addingTimeInterval(10)), 120)
        XCTAssertEqual(state.position(at: t0.addingTimeInterval(-5)), 100, "a clock behind the phone's does not rewind")
        XCTAssertEqual(state.position(at: t0.addingTimeInterval(100_000)), 3600)
        var paused = state
        paused.isPlaying = false
        XCTAssertEqual(paused.position(at: t0.addingTimeInterval(10)), 100)
    }

    func test_anOlderStateArrivingLateDoesNotReplaceANewerOne() async {
        startBoth()
        phone.publish(player: playing(500, at: t0.addingTimeInterval(60)))
        await settle()
        // The context delivered late still holds an earlier state.
        let stale = try! JSONEncoder().encode(playing(100, at: t0))
        try! phoneWire.updateContext(["player": stale])
        XCTAssertEqual(watch.player?.position, 500)
    }

    func test_outOfReachTheStateStillArrivesThroughTheContext() async {
        startBoth()
        phoneWire.setReachable(false)
        XCTAssertFalse(watch.isPhoneReachable)
        phone.publish(player: playing(100, at: t0))
        await settle()
        XCTAssertTrue(phoneWire.sentMessages.isEmpty, "no live message without reach")
        XCTAssertEqual(watch.player?.position, 100)
    }

    func test_comingBackIntoReachSendsTheCurrentState() async {
        startBoth()
        phone.publish(player: playing(100, at: t0))
        await settle()
        phoneWire.setReachable(false)
        let before = phoneWire.sentMessages.count
        phoneWire.setReachable(true)
        await settle()
        XCTAssertEqual(phoneWire.sentMessages.count, before + 1)
        XCTAssertTrue(watch.isPhoneReachable)
    }

    // MARK: Commands

    func test_commandsFromTheWatchReachThePhoneInOrder() async throws {
        startBoth()
        let sent: [WatchCommand] = [.play, .skipForward, .seek(to: 300), .startSleepTimer(minutes: 20), .sleepAtEndOfChapter,
                                    .cancelSleepTimer, .undoJump, .playBook(id: "2"), .skipBackward, .pause]
        for command in sent { try await watch.send(command) }
        XCTAssertEqual(commands, sent)
    }

    func test_aCommandSentOutOfReachFailsAndIsNotDeliveredLater() async {
        startBoth()
        watchWire.setReachable(false)
        do {
            try await watch.send(.pause)
            XCTFail("sending out of reach must throw")
        } catch {
            XCTAssertEqual(error as? WatchLinkError, .notReachable)
        }
        watchWire.setReachable(true)
        await settle()
        XCTAssertTrue(commands.isEmpty, "a pause that arrives late is worse than none")
    }

    func test_garbageOnTheWireIsIgnored() {
        startBoth()
        phone.publish(shelf: WatchShelf(books: [book("1")]))
        try! phoneWire.updateContext(["shelf": Data("not json".utf8), "player": Data([0, 1, 2])])
        watchWire.onMessage?(Data("nope".utf8))
        phoneWire.onMessage?(Data("nope".utf8))
        XCTAssertEqual(watch.shelf.books.map(\.id), ["1"], "the last good shelf stays")
        XCTAssertNil(watch.player)
        XCTAssertTrue(commands.isEmpty)
    }
}
