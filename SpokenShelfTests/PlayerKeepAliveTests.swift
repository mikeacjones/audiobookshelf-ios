import AVFoundation
import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// A server made of stubs that streams any book in two files, its playback
/// sessions named in the order they were opened ("s1", "s2"). The audio of
/// either file is the bundled demo clip, so the player really plays.
enum StubbedStream {
    private static func bookJSON(_ id: String) -> Data {
        Data(#"{"id": "\#(id)", "libraryId": "lib", "mediaType": "book", "addedAt": 0, "media": {"id": "m", "metadata": {"title": "Book"}, "duration": 224}}"#.utf8)
    }

    static func book() -> ShelfCore.LibraryItem {
        try! JSONDecoder().decode(ShelfCore.LibraryItem.self, from: bookJSON("book-1"))
    }

    @MainActor
    static func engine(progress: URL, address: String = "https://offline.example.com") throws -> PlayerEngine {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "demo-audio-pride-and-prejudice", withExtension: "m4a"))
        OfflineURLProtocol.handler = { request in
            let path = request.url?.pathComponents ?? []
            guard path.count > 3, path[2] == "items" else { return (200, Data("{}".utf8)) }
            guard path.last == "play" else { return (200, bookJSON(path[3])) }
            let opened = OfflineURLProtocol.receivedRequests.filter { $0.url?.lastPathComponent == "play" }.count
            return (200, Data("""
            {"id": "s\(opened)", "libraryItemId": "\(path[3])", "displayTitle": "Book", "duration": 224, "playMethod": 0,
             "serverVersion": "2.38.0", "currentTime": 10,
             "audioTracks": [{"index": 1, "duration": 112, "contentUrl": "/api/items/\(path[3])/file/1", "startOffset": 0},
                             {"index": 2, "duration": 112, "contentUrl": "/api/items/\(path[3])/file/2", "startOffset": 112}]}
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
/// a session gone stale or dropped.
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
    private func play() async {
        await engine.load(item: StubbedStream.book())
        engine.seek(to: 40)
        engine.play()
        await eventually("the book is heard") { engine.isPlaying && engine.currentTime > 41 }
    }

    func test_headphonesGoingAwayPausesAndSavesThePlaceReached() async {
        await play()
        NotificationCenter.default.post(name: AVAudioSession.routeChangeNotification, object: nil,
                                        userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
        await eventually("playback stops") { engine.state == .paused }
        await engine.waitForPendingServerCalls()

        let saved = engine.progressStore.record(for: "book-1")?.currentTime ?? 0
        XCTAssertGreaterThan(saved, 41, "the place playback had reached, not the one it started from")
        XCTAssertEqual(saved, engine.currentTime, accuracy: 1)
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

    /// The server closes a session nobody has used for a day and a half,
    /// and the address the audio came from dies with it.
    func test_aStreamLeftForHalfADayOpensANewSessionOnPlayAndCarriesOnFromTheSamePlace() async {
        await play()
        engine.pause()
        await engine.waitForPendingServerCalls()
        let place = engine.currentTime
        engine.sessionOpenedAt = Date().addingTimeInterval(-13 * 3600)

        engine.play()
        await eventually("it is heard again") { engine.isPlaying && engine.currentTime > place + 1 }
        XCTAssertEqual(engine.session?.id, "s2")
        XCTAssertLessThan(engine.currentTime, place + 15, "from where it was left, not from the server's place")
        XCTAssertNil(engine.lastError)
    }

    /// Left for half a day, in which another device moved the book on:
    /// the place saved here before went up again as the newer one.
    func test_aStreamLeftForHalfADayGoesWhereAnotherDeviceTookItMeanwhile() async throws {
        let server = OneBookServer(stub: OfflineURLProtocol.handler)
        OfflineURLProtocol.handler = { server.respond($0) }
        await play()
        engine.pause()
        await engine.waitForPendingServerCalls()
        engine.sessionOpenedAt = Date().addingTimeInterval(-13 * 3600)
        try await Task.sleep(for: .milliseconds(20))
        server.place = 150

        engine.play()
        await eventually("it plays in a new session") { engine.isPlaying && engine.session?.id == "s2" }
        await engine.waitForPendingServerCalls()
        XCTAssertEqual(engine.currentTime, 150, accuracy: 3)
    }

    /// A server that has let a session go (it restarted, say) refuses
    /// the next file asked of it.
    private func refuseTheSecondFileOfTheFirstSession() {
        engine.localURLResolver = { [resolve = engine.localURLResolver] url in
            url.path.hasSuffix("/s1/track/2") ? URL(fileURLWithPath: "/nowhere.m4a") : resolve?(url)
        }
    }

    func test_aFileRefusedWhilePlayingOpensANewSessionAndPlaysOn() async {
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
        XCTAssertEqual(engine.session?.id, "s1", "nothing is done about it while it stands paused")

        engine.play()
        await eventually("the second file is heard, in a new session") { engine.session?.id == "s2" && engine.currentTime > 151 }
        XCTAssertLessThan(engine.currentTime, 165)
        XCTAssertNil(engine.lastError)
    }
}

/// The stubbed stream with one place for the book, which a report sets
/// and a session starts at, stamped when it is set.
private final class OneBookServer: @unchecked Sendable {
    private let lock = NSLock()
    private let stub: (@Sendable (URLRequest) -> (Int, Data))?
    private var _place = 10.0, stamp = PlaybackProgressStore.nowMillis()

    init(stub: (@Sendable (URLRequest) -> (Int, Data))?) { self.stub = stub }

    var place: Double {
        get { lock.withLock { _place } }
        set { lock.withLock { (_place, stamp) = (newValue, PlaybackProgressStore.nowMillis()) } }
    }

    func respond(_ request: URLRequest) -> (Int, Data) {
        let path = request.url?.path ?? ""
        if path == "/api/me" {
            let (place, stamp) = lock.withLock { (_place, stamp) }
            return (200, Data(#"{"id":"u","username":"u","mediaProgress":[{"id":"p","libraryItemId":"book-1","duration":224,"progress":0,"currentTime":\#(place),"isFinished":false,"lastUpdate":\#(stamp)}]}"#.utf8))
        }
        if path.hasSuffix("/sync") || path == "/api/me/progress/book-1",
           let body = request.capturedBody.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
           let time = body["currentTime"] as? Double {
            place = time
        }
        let (status, data) = stub?(request) ?? (404, Data())
        guard path.hasSuffix("/play") else { return (status, data) }
        return (status, Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""currentTime": 10,"#, with: #""currentTime": \#(place),"#).utf8))
    }
}
