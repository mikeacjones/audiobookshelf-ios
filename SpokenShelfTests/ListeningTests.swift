import XCTest
@testable import SpokenShelf
@testable import ShelfCore

@MainActor
final class PositionHistoryTests: XCTestCase {
    private func makeHistory(now: @escaping () -> Date = Date.init) throws -> PositionHistory {
        PositionHistory(database: try LibraryDatabase.temporary(), now: now)
    }

    func test_thresholdAndCauses() throws {
        let history = try makeHistory()
        XCTAssertNil(history.record(itemID: "b", from: 100, to: 130, cause: .scrub), "under a minute")
        XCTAssertNil(history.record(itemID: "b", from: 100, to: 160, cause: .skip), "exactly a minute is not more than one")
        for cause in SeekCause.allCases where cause.isRecordable {
            XCTAssertNotNil(history.record(itemID: "b", from: 0, to: 500, cause: cause), "\(cause)")
        }
        XCTAssertNil(history.record(itemID: "b", from: 0, to: 500, cause: .smartRewind))
        XCTAssertNil(history.record(itemID: "b", from: 0, to: 500, cause: .reload))
    }

    func test_offerAndUndoOfUndo() throws {
        let history = try makeHistory()
        let jump = try XCTUnwrap(history.record(itemID: "b", from: 1000, to: 5000, cause: .lockScreen))
        XCTAssertEqual(history.undoOffer, jump)
        let undo = try XCTUnwrap(history.record(itemID: "b", from: 5000, to: jump.from, cause: .undo))
        XCTAssertEqual(history.undoOffer?.from, 5000, "the undo is itself undoable")
        XCTAssertEqual(history.entries(for: "b").map(\.id), [undo.id, jump.id])
    }

    func test_capAndPerBookAndSurvivesReopen() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("h-\(UUID().uuidString).sqlite")
        var clock = Date(timeIntervalSince1970: 1000)
        let history = PositionHistory(database: try LibraryDatabase(url: url), now: { clock })
        for i in 0..<60 {
            clock = clock.addingTimeInterval(1)
            history.record(itemID: "a", from: 0, to: Double(100 + i), cause: .scrub, offerUndo: false)
        }
        history.record(itemID: "other", from: 0, to: 999, cause: .chapter, offerUndo: false)
        let reopened = PositionHistory(database: try LibraryDatabase(url: url))
        XCTAssertEqual(reopened.entries(for: "a").count, PositionHistory.capPerBook)
        XCTAssertEqual(reopened.entries(for: "a").first?.to, 159, "newest kept")
        XCTAssertEqual(reopened.entries(for: "other").count, 1)
    }
}

final class SmartRewindTests: XCTestCase {
    func test_table() {
        XCTAssertEqual(SmartRewind.amount(pausedFor: 5), 0)
        XCTAssertEqual(SmartRewind.amount(pausedFor: 30), 3)
        XCTAssertEqual(SmartRewind.amount(pausedFor: 5 * 60), 10)
        XCTAssertEqual(SmartRewind.amount(pausedFor: 30 * 60), 20)
        XCTAssertEqual(SmartRewind.amount(pausedFor: 5 * 3600), 30)
    }

    func test_neverBeforeTheChapterStart() {
        let chapters = [BookChapter(id: 0, start: 0, end: 100, title: "1"), BookChapter(id: 1, start: 100, end: 200, title: "2")]
        XCTAssertEqual(SmartRewind.resumePosition(from: 105, pausedFor: 3600 * 2, chapters: chapters), 100)
        XCTAssertEqual(SmartRewind.resumePosition(from: 150, pausedFor: 3600 * 2, chapters: chapters), 120)
        XCTAssertEqual(SmartRewind.resumePosition(from: 2, pausedFor: 120, chapters: []), 0)
    }

    func test_pauseMarkerPersists() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let date = Date(timeIntervalSince1970: 12345)
        PauseMarker(defaults: defaults).set(itemID: "b", at: date)
        XCTAssertEqual(PauseMarker(defaults: defaults).pausedAt(itemID: "b"), date, "survives a relaunch")
        XCTAssertNil(PauseMarker(defaults: defaults).pausedAt(itemID: "other"))
        PauseMarker(defaults: defaults).clear()
        XCTAssertNil(PauseMarker(defaults: defaults).pausedAt(itemID: "b"))
    }
}

final class ProgressJournalTests: XCTestCase {
    func test_appendAndMarkSyncedOnlyThoseSent() throws {
        let journal = ProgressJournal(database: try LibraryDatabase.temporary())
        let a = journal.append(itemID: "b", position: 10, duration: 100, listened: 10, sessionID: nil, sessionOpen: false)
        let b = journal.append(itemID: "b", position: 20, duration: 100, listened: 10, sessionID: nil, sessionOpen: false)
        journal.markSynced([a])
        XCTAssertEqual(journal.unsynced().map(\.seq), [b])
        journal.compact()
        XCTAssertEqual(journal.all().map(\.seq), [b], "synced entries go; unsynced ones stay")
        journal.markSynced([b])
        journal.compact()
        XCTAssertEqual(journal.all().map(\.seq), [b])
    }

    func test_stretchesSplitOnGapsAndBooks() {
        func e(_ seq: Int64, _ item: String, _ minute: Int64, listened: Double = 60) -> JournalEntry {
            JournalEntry(seq: seq, itemID: item, position: Double(minute * 60), duration: 9999, wallTime: minute * 60_000,
                         listened: listened, sessionID: nil, sessionOpen: false, isFinished: false, synced: false)
        }
        let stretches = ProgressJournal.stretches(from: [e(1, "x", 0), e(2, "x", 1), e(3, "y", 2), e(4, "x", 30), e(5, "x", 31)])
        XCTAssertEqual(stretches.map { $0.map(\.seq) }, [[1, 2], [3], [4, 5]])
        let payload = ProgressJournal.payload(for: stretches[0], item: nil, deviceID: "d")
        XCTAssertEqual(payload?.timeListening, 120)
        XCTAssertEqual(payload?.currentTime, 60)
        XCTAssertEqual(payload?.playMethod, 3)
        XCTAssertEqual(payload?.id, ProgressJournal.payload(for: stretches[0], item: nil, deviceID: "d")?.id, "stable id for retries")
    }
}

/// Offline listening is uploaded as local sessions and entries are marked
/// synced only on a 2xx for the request that carried them.
@MainActor
final class OfflineListeningUploadTests: XCTestCase {
    private var engine: PlayerEngine!
    private var journal: ProgressJournal!

    override func setUp() async throws {
        journal = ProgressJournal(database: try LibraryDatabase.temporary())
        let client = offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "u"), token: "t")
        engine = PlayerEngine(service: { LibraryService(client: client) }, tokenProvider: { "t" }, deviceID: "d")
        engine.journal = journal
        engine.progressStore = PlaybackProgressStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        journal.append(itemID: "b", position: 60, duration: 600, listened: 60, sessionID: nil, sessionOpen: false, wallTime: 1_000)
        journal.append(itemID: "b", position: 120, duration: 600, listened: 60, sessionID: nil, sessionOpen: false, wallTime: 61_000)
        journal.append(itemID: "b", position: 400, duration: 600, listened: 30, sessionID: nil, sessionOpen: false, wallTime: 3_600_000)
    }

    override func tearDown() async throws { OfflineURLProtocol.reset() }

    func test_serverErrorLeavesEntriesUnsynced() async {
        OfflineURLProtocol.statusCode = 500
        await engine.uploadOfflineListening()
        XCTAssertEqual(journal.unsynced().count, 3)
    }

    func test_droppedConnectionLeavesEntriesUnsynced() async {
        await engine.uploadOfflineListening()
        XCTAssertEqual(journal.unsynced().count, 3)
    }

    func test_successSendsEachStretchWithItsListeningTime() async throws {
        OfflineURLProtocol.handler = { request in
            let body = request.capturedBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let sessions = body?["sessions"] as? [[String: Any]] ?? []
            let results = sessions.map { ["id": $0["id"]!, "success": true] }
            return (200, try! JSONSerialization.data(withJSONObject: ["results": results]))
        }
        await engine.uploadOfflineListening()
        XCTAssertTrue(journal.unsynced().isEmpty)
        let index = try XCTUnwrap(OfflineURLProtocol.receivedRequests.firstIndex { $0.url?.path == "/api/session/local-all" })
        let withBodies = OfflineURLProtocol.receivedRequests.prefix(index).filter { $0.capturedBody != nil }.count
        let body = OfflineURLProtocol.receivedBodies[withBodies]
        let sessions = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["sessions"] as? [[String: Any]])
        XCTAssertEqual(sessions.count, 2, "two stretches an hour apart")
        XCTAssertEqual(sessions.map { $0["timeListening"] as? Double }, [120, 30])
        XCTAssertEqual(OfflineURLProtocol.receivedRequests.last?.url?.path, "/api/me/progress/batch/update", "then the final position")
    }

    func test_partialSuccessMarksOnlyAcknowledgedStretches() async {
        OfflineURLProtocol.handler = { request in
            let body = request.capturedBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let sessions = body?["sessions"] as? [[String: Any]] ?? []
            let results = sessions.enumerated().map { ["id": $0.element["id"]!, "success": $0.offset == 0] }
            return (200, try! JSONSerialization.data(withJSONObject: ["results": results]))
        }
        await engine.uploadOfflineListening()
        XCTAssertEqual(journal.unsynced().map(\.position), [400])
    }
}

/// A fake player for the sleep timer.
@MainActor
final class FakeSleepHost: SleepTimerHost {
    var currentTime: Double = 0
    var duration: Double = 10_000
    var isPlaying = true
    var playbackRate: Float = 1
    var currentChapterEnd: Double? = 600
    var volume: Float = 1
    var seeks: [(Double, SeekCause)] = []
    var pauses = 0
    var resumes = 0

    func sleepTimerPause() { isPlaying = false; pauses += 1 }
    func sleepTimerResume() { isPlaying = true; resumes += 1 }
    func setFadeVolume(_ volume: Float) { self.volume = volume }
    func seek(to seconds: Double, cause: SeekCause) { seeks.append((seconds, cause)); currentTime = seconds }
}

@MainActor
final class FakeShake: ShakeDetecting {
    var onShake: (() -> Void)?
    var running = false
    func start() { running = true }
    func stop() { running = false }
}

@MainActor
final class SleepTimerTests: XCTestCase {
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var host: FakeSleepHost!
    private var shake: FakeShake!
    private var timer: SleepTimer!

    override func setUp() async throws {
        host = FakeSleepHost()
        shake = FakeShake()
        timer = SleepTimer(shake: shake, now: { [unowned self] in self.clock })
        timer.host = host
    }

    private func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
        host.currentTime += seconds
        timer.tick()
    }

    func test_stopsAtTheDeadlineEvenAfterSuspension() {
        timer.start(minutes: 5)
        clock = clock.addingTimeInterval(5 * 60 + 30)   // suspended past the deadline
        timer.tick()
        XCTAssertEqual(host.pauses, 1)
        XCTAssertFalse(timer.isActive)
    }

    func test_fadesOverTheLastThirtySecondsRewindsAndRestoresVolume() {
        host.currentTime = 1000
        timer.start(minutes: 1)
        advance(29)
        XCTAssertEqual(host.volume, 1)
        advance(1)          // 30 s left: fade starts here
        let fadeStart = host.currentTime
        advance(15)
        XCTAssertEqual(host.volume, 0.5, accuracy: 0.05)
        advance(15)
        XCTAssertEqual(host.pauses, 1)
        XCTAssertEqual(host.volume, 1, "next play is at full volume")
        XCTAssertEqual(host.seeks.last?.0, fadeStart, "resumes where the fade began")
    }

    func test_shakeExtendsOnlyInTheWindow() {
        timer.start(minutes: 10)
        XCTAssertTrue(shake.running)
        shake.onShake?()
        XCTAssertEqual(timer.mode, .duration(deadline: clock.addingTimeInterval(600), minutes: 10), "too early: nothing")
        advance(9 * 60 + 10)
        shake.onShake?()
        XCTAssertEqual(timer.remaining ?? 0, 600, accuracy: 1, "in the last minute: the default is added again")
    }

    func test_shakeAfterStopResumesWithinTwoMinutes() {
        timer.start(minutes: 1)
        advance(61)
        XCTAssertEqual(host.pauses, 1)
        clock = clock.addingTimeInterval(60)
        shake.onShake?()
        XCTAssertEqual(host.resumes, 1)
        XCTAssertTrue(timer.isActive)
    }

    func test_shakeLongAfterStopDoesNothing() {
        timer.start(minutes: 1)
        advance(61)
        clock = clock.addingTimeInterval(200)
        shake.onShake?()
        XCTAssertEqual(host.resumes, 0)
    }

    func test_endOfChapterStopsAtTheBoundaryIncludingAFileBoundary() {
        host.currentTime = 590
        host.currentChapterEnd = 600
        timer.startEndOfChapter()
        XCTAssertTrue(timer.shouldStop(atBookTime: 600))
        XCTAssertFalse(timer.shouldStop(atBookTime: 300))
        advance(10)
        XCTAssertEqual(host.pauses, 1)
    }

    func test_remainingAccountsForSpeed() {
        host.currentTime = 0
        host.currentChapterEnd = 600
        host.playbackRate = 2
        timer.startEndOfChapter()
        XCTAssertEqual(timer.remaining ?? 0, 300, accuracy: 0.01)
    }

    func test_automaticStartOnlyInsideTheWindow() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        clock = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23))!
        timer.armIfInWindow(enabled: true, startMinute: 22 * 60, endMinute: 6 * 60, defaultMinutes: 20, calendar: calendar)
        XCTAssertTrue(timer.isActive)
        timer.cancel()
        clock = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12))!
        timer.armIfInWindow(enabled: true, startMinute: 22 * 60, endMinute: 6 * 60, defaultMinutes: 20, calendar: calendar)
        XCTAssertFalse(timer.isActive)
        XCTAssertTrue(SleepTimer.isInWindow(calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 3))!, start: 1320, end: 360, calendar: calendar))
    }

    func test_endedPlaybackRecentlyBlocksUpNext() {
        timer.start(minutes: 1)
        advance(61)
        XCTAssertTrue(timer.endedPlaybackRecently())
    }
}

final class ScrubberRangeTests: XCTestCase {
    let chapter = BookChapter(id: 1, start: 600, end: 1200, title: "Two")

    func test_chapterScopeNeverLeavesTheChapter() {
        let range = ScrubberRange.make(scope: .chapter, chapter: chapter, duration: 5000)
        XCTAssertEqual(range.time(at: -1), 600)
        XCTAssertEqual(range.time(at: 2), 1199.5)
        XCTAssertEqual(range.time(at: 0.5), 900)
        XCTAssertEqual(range.clamp(5000), 1199.5)
        XCTAssertEqual(range.clamp(0), 600)
    }

    func test_wholeBookWhenSetOrWithoutChapters() {
        XCTAssertEqual(ScrubberRange.make(scope: .book, chapter: chapter, duration: 5000), ScrubberRange(start: 0, end: 5000))
        XCTAssertEqual(ScrubberRange.make(scope: .chapter, chapter: nil, duration: 5000), ScrubberRange(start: 0, end: 5000))
    }

    /// The mini player's line and the player's bar both draw this fraction,
    /// so they agree in either scope.
    func test_fractionFollowsTheScope() {
        let inChapter = ScrubberRange.make(scope: .chapter, chapter: chapter, duration: 5000)
        XCTAssertEqual(inChapter.fraction(of: 900), 0.5)
        XCTAssertTrue(inChapter.isPartOfBook(duration: 5000))
        let inBook = ScrubberRange.make(scope: .book, chapter: chapter, duration: 5000)
        XCTAssertEqual(inBook.fraction(of: 900), 0.18)
        XCTAssertFalse(inBook.isPartOfBook(duration: 5000))
        XCTAssertEqual(ScrubberRange.make(scope: .chapter, chapter: nil, duration: 0).fraction(of: 10), 0)
    }
}

@MainActor
final class UpNextQueueTests: XCTestCase {
    func test_orderPersistsAcrossRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("q-\(UUID().uuidString).sqlite")
        let queue = UpNextQueue(database: try LibraryDatabase(url: url))
        queue.append("a"); queue.append("b"); queue.append("c"); queue.append("a")
        queue.playNext("c")
        queue.move(from: [2], to: 0)
        queue.remove("a")
        let reopened = UpNextQueue(database: try LibraryDatabase(url: url))
        XCTAssertEqual(reopened.itemIDs, ["b", "c"])
        XCTAssertEqual(reopened.popFirst(), "b")
        XCTAssertEqual(UpNextQueue(database: try LibraryDatabase(url: url)).itemIDs, ["c"])
    }
}

@MainActor
final class BookmarkStoreTests: XCTestCase {
    override func tearDown() async throws { OfflineURLProtocol.reset() }

    /// A store whose outbox reaches the stubbed server only while `online`
    /// is true, as the app's does only while signed in and connected.
    private var online = false

    private func makeStore(online: Bool) throws -> (BookmarkStore, Outbox) {
        self.online = online
        let database = try LibraryDatabase.temporary()
        let client = offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "u"), token: "t")
        let outbox = Outbox(queue: PendingOperations(database: database), transport: { [unowned self] in
            self.online ? LibraryServiceTransport(service: LibraryService(client: client)) : nil
        })
        return (BookmarkStore(database: database, outbox: outbox), outbox)
    }

    func test_offlineChangesQueueAndFlushInOrder() async throws {
        let (store, outbox) = try makeStore(online: false)
        let first = await store.add(itemID: "b", time: 61.7, title: "One")
        await store.add(itemID: "b", time: 61.2, title: "Same second")
        await store.delete(first)
        XCTAssertTrue(store.bookmarks(for: "b").isEmpty)
        XCTAssertEqual(outbox.waiting, [
            .createBookmark(itemID: "b", time: 61, title: "One"),
            .updateBookmark(itemID: "b", time: 61, title: "Same second"),
            .deleteBookmark(itemID: "b", time: 61),
        ])

        OfflineURLProtocol.statusCode = 200
        OfflineURLProtocol.responseBody = Data("{}".utf8)
        online = true
        await outbox.flush()
        XCTAssertEqual(outbox.waitingCount, 0)
        // Only this test's requests: the stub is shared, and a request left
        // in flight by an earlier test class can land here late.
        let requests = OfflineURLProtocol.receivedRequests.filter { $0.url?.path.contains("/bookmark") == true }
        XCTAssertEqual(requests.map(\.httpMethod), ["POST", "PATCH", "DELETE"])
        XCTAssertEqual(requests.last?.url?.path, "/api/me/item/b/bookmark/61")
    }

    func test_secondBookmarkAtTheSameSecondEditsTheFirst() async throws {
        let (store, _) = try makeStore(online: false)
        await store.add(itemID: "b", time: 10.1, title: "First")
        await store.add(itemID: "b", time: 10.9, title: "Second")
        XCTAssertEqual(store.bookmarks(for: "b").map(\.title), ["Second"])
    }

    func test_serverReplaceKeepsQueuedLocalChanges() async throws {
        let (store, _) = try makeStore(online: false)
        await store.add(itemID: "b", time: 5, title: "Local")
        store.replace(with: [Bookmark(libraryItemId: "b", title: "Web", time: 99, createdAt: 1)])
        XCTAssertEqual(store.bookmarks(for: "b").map(\.title), ["Local", "Web"])
    }
}
