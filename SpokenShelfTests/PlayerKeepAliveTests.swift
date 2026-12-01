import AVFoundation
import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// A server made of stubs that streams any book asked for, in two files.
/// Its answers come from `OfflineURLProtocol`, each playback session named
/// by the order it was opened in ("s1", "s2"), and the audio of either
/// file is the bundled demo clip, so the player really plays.
enum StubbedStream {
    /// The clip's length, and so every book's.
    static let length = 224.0
    /// Where the server says every book stands.
    static let serverPlace = 10.0

    static var sessionsOpened: Int {
        OfflineURLProtocol.receivedRequests.filter { $0.url?.lastPathComponent == "play" }.count
    }

    private static func bookJSON(_ id: String) -> Data {
        Data(#"{"id": "\#(id)", "libraryId": "lib", "mediaType": "book", "addedAt": 0, "media": {"id": "m", "metadata": {"title": "Book"}, "duration": \#(length)}}"#.utf8)
    }

    static func book(_ id: String = "book-1") -> ShelfCore.LibraryItem {
        try! JSONDecoder().decode(ShelfCore.LibraryItem.self, from: bookJSON(id))
    }

    @MainActor
    static func engine(progress: URL, address: String = "https://offline.example.com") throws -> PlayerEngine {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "demo-audio-pride-and-prejudice", withExtension: "m4a"))
        OfflineURLProtocol.handler = { request in
            let path = request.url?.pathComponents ?? []
            guard path.count > 3, path[2] == "items" else { return (200, Data("{}".utf8)) }
            guard path.last == "play" else { return (200, bookJSON(path[3])) }
            return (200, Data("""
            {"id": "s\(sessionsOpened)", "libraryItemId": "\(path[3])", "displayTitle": "Book", "duration": \(length), "playMethod": 0,
             "serverVersion": "2.38.0", "currentTime": \(serverPlace),
             "audioTracks": [{"index": 1, "duration": \(length / 2), "contentUrl": "/api/items/\(path[3])/file/1", "startOffset": 0},
                             {"index": 2, "duration": \(length / 2), "contentUrl": "/api/items/\(path[3])/file/2", "startOffset": \(length / 2)}]}
            """.utf8))
        }
        let client = offlineClient(config: ServerConfig(url: address, username: "u"), token: "access-token-value")
        let engine = PlayerEngine(service: { LibraryService(client: client) }, tokenProvider: { "access-token-value" }, deviceID: "d")
        engine.progressStore = PlaybackProgressStore(directory: progress)
        // Its own, or a pause left by another test would be rewound from.
        engine.pauseMarker = PauseMarker(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        engine.localURLResolver = { _ in clip }
        return engine
    }
}

@MainActor
private final class CountingNowPlaying: NowPlayingPublishing {
    var metadata = 0
    func bind(to player: PlayerEngine) {}
    func apply(_ policy: RemoteControlPolicy) {}
    func refreshMetadata() { metadata += 1 }
    func refreshElapsed() {}
    func clear() {}
}

/// What keeps a book in the player through the things the system and the
/// server do to it: headphones going away, the media server restarting,
/// a session gone stale, a stream that dies.
@MainActor
final class PlayerKeepAliveTests: XCTestCase {
    private var tempDir: URL!
    private var engine: PlayerEngine!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        engine = try StubbedStream.engine(progress: tempDir)
    }

    override func tearDown() async throws {
        engine.teardown()
        await engine.waitForPendingServerCalls()
        engine = nil
        OfflineURLProtocol.reset()
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func eventually(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(20)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    /// The book streaming and heard, well away from the server's place.
    private func play(from place: Double = 40) async {
        await engine.load(item: StubbedStream.book())
        engine.seek(to: place)
        engine.play()
        await eventually("the book is heard") { engine.isPlaying && engine.currentTime > place + 1 }
    }

    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason) {
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil,
                                        userInfo: [AVAudioSessionRouteChangeReasonKey: reason.rawValue])
    }

    func test_headphonesGoingAwayPausesAndSavesThePlaceReached() async {
        await play(from: 40)
        routeChanged(.oldDeviceUnavailable)
        await eventually("playback stops") { engine.state == .paused }
        await engine.waitForPendingServerCalls()

        let saved = engine.progressStore.record(for: "book-1")?.currentTime ?? 0
        XCTAssertGreaterThan(saved, 41, "the place playback had reached, not the one it started from")
        XCTAssertEqual(saved, engine.currentTime, accuracy: 1)
        XCTAssertNil(engine.pausedByListenerAt, "and it is not taken for a pause the listener made")
    }

    func test_headphonesArrivingDoNotStopTheBook() async {
        await play()
        routeChanged(.newDeviceAvailable)
        let place = engine.currentTime
        await eventually("it plays on") { engine.currentTime > place + 1 }
        XCTAssertTrue(engine.isPlaying)
    }

    func test_afterTheMediaServerRestartsTheBookPlaysOnFromWhereItWas() async {
        await play()
        let lockScreen = CountingNowPlaying()
        engine.attach(nowPlaying: lockScreen)
        let place = engine.currentTime

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        await eventually("the lock screen is given the book again") { lockScreen.metadata > 0 }
        XCTAssertTrue(engine.isPlaying)
        await eventually("it plays on") { engine.currentTime > place + 1 }
        XCTAssertLessThan(engine.currentTime, place + 15, "from the same place")
    }

    func test_aPausedBookIsStillThereAfterTheMediaServerRestartsAndPlaysWhenAsked() async {
        await engine.load(item: StubbedStream.book())
        engine.seek(to: 40)
        let lockScreen = CountingNowPlaying()
        engine.attach(nowPlaying: lockScreen)

        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        await eventually("the lock screen is given the book again") { lockScreen.metadata > 0 }
        XCTAssertEqual(engine.state, .paused)
        XCTAssertEqual(engine.currentTime, 40, accuracy: 0.5)

        engine.play()
        await eventually("it plays from there") { engine.currentTime > 41 }
        XCTAssertLessThan(engine.currentTime, 55)
    }

    /// The server closes a session nobody has used for a day and a half,
    /// and the address the audio came from dies with it.
    func test_aStreamLeftForHalfADayOpensANewSessionOnPlayAndCarriesOnFromTheSamePlace() async {
        await play()
        engine.pause()
        await engine.waitForPendingServerCalls()
        XCTAssertEqual(StubbedStream.sessionsOpened, 1, "a session this young was played as it is")
        let place = engine.currentTime
        engine.sessionOpenedAt = Date().addingTimeInterval(-13 * 3600)

        engine.play()
        await eventually("it is heard again") { engine.isPlaying && engine.currentTime > place + 1 }
        XCTAssertEqual(engine.session?.id, "s2")
        XCTAssertLessThan(engine.currentTime, place + 15, "from where it was left, not from the server's place")
        XCTAssertNil(engine.lastError)
    }

    func test_aStreamThatDiesIsOpenedAgainAndPlaysOnFromTheSamePlace() async {
        await play()
        let place = engine.currentTime

        await engine.recoverFromPlaybackFailure()
        XCTAssertEqual(engine.session?.id, "s2")
        await eventually("it is heard again") { engine.isPlaying && engine.currentTime > place + 1 }
        XCTAssertLessThan(engine.currentTime, place + 15, "from where it died, not from the server's place")
        XCTAssertNil(engine.lastError)
    }

    /// A server that has let a session go (it restarted, say) refuses
    /// the next file asked of it.
    private func refuseTheSecondFileOfTheFirstSession() {
        engine.localURLResolver = { [resolve = engine.localURLResolver] url in
            url.path.hasSuffix("/s1/track/2") ? URL(fileURLWithPath: "/nowhere.m4a") : resolve?(url)
        }
    }

    func test_aFileRefusedWhilePlayingIsAStreamThatDied() async {
        refuseTheSecondFileOfTheFirstSession()
        await play()

        engine.seek(to: 150)
        await eventually("the second file is heard, in a new session") { engine.session?.id == "s2" && engine.currentTime > 151 }
        XCTAssertTrue(engine.isPlaying)
        XCTAssertLessThan(engine.currentTime, 165)
        XCTAssertNil(engine.lastError)
    }

    func test_aFileRefusedWhilePausedIsOpenedAgainOnPlay() async throws {
        refuseTheSecondFileOfTheFirstSession()
        await engine.load(item: StubbedStream.book())
        engine.seek(to: 150)
        // Long enough for the player to have found the file missing.
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(StubbedStream.sessionsOpened, 1, "nothing is done about it while it stands paused")

        engine.play()
        await eventually("the second file is heard, in a new session") { engine.session?.id == "s2" && engine.currentTime > 151 }
        XCTAssertLessThan(engine.currentTime, 165)
        XCTAssertNil(engine.lastError)
    }

    func test_aStreamThatDiesAgainAtOnceStopsWithAnErrorAndTheServerIsNotAskedAgain() async {
        await play()
        await engine.recoverFromPlaybackFailure()
        await engine.recoverFromPlaybackFailure()

        guard case .failed = engine.state else { return XCTFail("still \(engine.state)") }
        XCTAssertNotNil(engine.lastError)
        XCTAssertEqual(StubbedStream.sessionsOpened, 2, "the first session and one more")
    }
}
