import XCTest
@testable import SpokenShelf

private final class OfflineURLProtocol: URLProtocol {
    nonisolated(unsafe) static var statusCode: Int?
    nonisolated(unsafe) static var responseBody = Data()
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var receivedRequests: [URLRequest] = []
    nonisolated(unsafe) static var receivedBodies: [Data] = []

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.receivedRequests.append(request)
        if let body = request.capturedBody {
            Self.receivedBodies.append(body)
        }

        if let handler = Self.handler {
            let (statusCode, data) = handler(request)
            send(statusCode: statusCode, data: data)
        } else if let statusCode = Self.statusCode {
            send(statusCode: statusCode, data: Self.responseBody)
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    private func send(statusCode: Int, data: Data) {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func reset() {
        statusCode = nil
        responseBody = Data()
        handler = nil
        receivedRequests = []
        receivedBodies = []
    }
}

private extension URLRequest {
    var capturedBody: Data? {
        if let httpBody { return httpBody }
        guard let stream = httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }

        var data = Data()
        let bufferSize = 1_024
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }
}

private func offlineClient(config: ServerConfig, token: String?) -> APIClient {
    let sessionConfig = URLSessionConfiguration.ephemeral
    sessionConfig.protocolClasses = [OfflineURLProtocol.self]
    return APIClient(
        baseURL: config.baseURL ?? URL(string: "https://offline.example.com")!,
        token: token,
        session: URLSession(configuration: sessionConfig),
        decoder: JSONDecoder(),
        encoder: JSONEncoder()
    )
}

@MainActor
final class OfflineAuthTests: XCTestCase {
    override func tearDown() {
        OfflineURLProtocol.reset()
        super.tearDown()
    }

    func test_restoreKeepsSavedSessionOnTransportFailure() async throws {
        let keychain = Keychain(service: "tv.cruzjones.spokenshelf.tests.\(UUID().uuidString)")
        try keychain.set("saved-token", for: Keychain.Key.token)
        try keychain.set("https://offline.example.com", for: Keychain.Key.serverURL)
        try keychain.set("mjones", for: Keychain.Key.username)
        let serverStore = ServerConfigStore(keychain: keychain)
        let auth = AuthStore(keychain: keychain, serverStore: serverStore, clientFactory: offlineClient)

        await auth.restore()

        guard case .signedIn(let user) = auth.state else {
            return XCTFail("Expected saved session to remain signed in while offline")
        }
        XCTAssertEqual(user.username, "mjones")
    }

    func test_restoreSignsOutWhenServerRejectsToken() async throws {
        OfflineURLProtocol.statusCode = 401
        OfflineURLProtocol.responseBody = Data("Unauthorized".utf8)
        let keychain = Keychain(service: "tv.cruzjones.spokenshelf.tests.\(UUID().uuidString)")
        try keychain.set("expired-token", for: Keychain.Key.token)
        try keychain.set("https://offline.example.com", for: Keychain.Key.serverURL)
        try keychain.set("mjones", for: Keychain.Key.username)
        let serverStore = ServerConfigStore(keychain: keychain)
        let auth = AuthStore(keychain: keychain, serverStore: serverStore, clientFactory: offlineClient)

        await auth.restore()

        XCTAssertEqual(auth.state, .signedOut)
    }
}

@MainActor
final class OfflineLibraryStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        OfflineURLProtocol.reset()
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_loadFallsBackToDownloadedBooksWhenServerIsOffline() async throws {
        let downloads = DownloadStore(directory: tempDir)
        let cachedItem = LibraryItem(
            id: "book-1",
            libraryId: "lib1",
            mediaType: "book",
            addedAt: 1,
            updatedAt: 2,
            media: Media(
                id: "media-1",
                metadata: MediaMetadata(
                    title: "Offline Book",
                    subtitle: "Cached Subtitle",
                    authorName: "Offline Author",
                    narratorName: "Narrator",
                    seriesName: "Series",
                    genres: ["Fiction"],
                    publishedYear: "2024",
                    description: "Cached full description.",
                    isbn: nil,
                    asin: nil,
                    language: "English",
                    explicit: nil,
                    abridged: nil
                ),
                coverPath: "/metadata/items/book-1/cover.jpg",
                tags: nil,
                numTracks: 1,
                numAudioFiles: 1,
                numChapters: 1,
                duration: 123,
                size: 42
            ),
            numFiles: 1,
            size: 42
        )
        let record = DownloadRecord(
            id: "book-1",
            title: "Offline Book",
            author: "Offline Author",
            duration: 123,
            fileName: "book-1.m4b",
            remoteURL: "https://offline.example.com/audio/book-1",
            totalBytes: 42,
            downloadedBytes: 42,
            status: .completed,
            lastError: nil,
            startedAt: Date(timeIntervalSince1970: 1),
            completedAt: Date(timeIntervalSince1970: 2),
            cachedItem: cachedItem,
            chapters: [BookChapter(id: 0, start: 0, end: 123, title: "Cached Chapter")]
        )
        downloads.upsert(record)
        try Data("audio".utf8).write(to: downloads.localURL(for: record))
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let progress = PlaybackProgressStore(directory: tempDir.appendingPathComponent("progress"))
        progress.save(
            itemId: "book-1",
            duration: 123,
            currentTime: 55,
            isFinished: false,
            pendingSync: true,
            updatedAt: 3_000
        )
        let store = LibraryStore(
            service: service,
            token: "token",
            downloadStore: downloads,
            progressStore: progress
        )

        await store.load()

        XCTAssertEqual(store.state, .loaded)
        XCTAssertTrue(store.isOfflineMode)
        XCTAssertEqual(store.selectedLibrary?.name, "Downloaded Books")
        XCTAssertEqual(store.allBooks.map(\.title), ["Offline Book"])
        XCTAssertEqual(store.allBooks.first?.duration, 123)
        XCTAssertEqual(store.allBooks.first?.description, "Cached full description.")
        XCTAssertEqual(store.allBooks.first?.narratorName, "Narrator")
        XCTAssertTrue(store.allBooks.first?.coverAvailable == true)
        XCTAssertEqual(store.progressByItem["book-1"]?.currentTime, 55)
        XCTAssertEqual(downloads.chapters(for: "book-1").first?.title, "Cached Chapter")
    }

    func test_offlineFallbackWithoutCachedMetadataDoesNotShowPlaceholderDescription() async throws {
        let downloads = DownloadStore(directory: tempDir)
        let record = DownloadRecord(
            id: "legacy-book",
            title: "Legacy Download",
            author: "Author",
            duration: 100,
            fileName: "legacy-book.m4b",
            remoteURL: "https://offline.example.com/audio/legacy-book",
            totalBytes: 42,
            downloadedBytes: 42,
            status: .completed,
            lastError: nil,
            startedAt: Date(timeIntervalSince1970: 1),
            completedAt: Date(timeIntervalSince1970: 2)
        )
        downloads.upsert(record)
        try Data("audio".utf8).write(to: downloads.localURL(for: record))
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let store = LibraryStore(service: service, token: "token", downloadStore: downloads)

        await store.load()

        XCTAssertEqual(store.state, .loaded)
        XCTAssertTrue(store.isOfflineMode)
        XCTAssertNil(store.allBooks.first?.description)
    }

    func test_onlineLoadCachesServerProgressForLaterOfflineResume() async throws {
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/me":
                return (200, Data("""
                {
                  "id": "user-1",
                  "username": "mjones",
                  "type": "root",
                  "mediaProgress": [
                    {
                      "id": "progress-1",
                      "libraryItemId": "book-1",
                      "episodeId": null,
                      "duration": 28800,
                      "progress": 0.5,
                      "currentTime": 14400,
                      "isFinished": false,
                      "hideFromContinueListening": null,
                      "lastUpdate": 4000,
                      "startedAt": 1000,
                      "finishedAt": null
                    }
                  ]
                }
                """.utf8))
            case "/api/libraries":
                return (200, Data("""
                {"libraries": [{"id": "lib1", "name": "Audiobooks", "mediaType": "book", "icon": "books", "displayOrder": 0, "settings": null, "createdAt": 1}]}
                """.utf8))
            case "/api/libraries/lib1/personalized":
                return (200, Data("[]".utf8))
            case "/api/libraries/lib1/items":
                return (200, Data("""
                {
                  "results": [{
                    "id": "book-1",
                    "libraryId": "lib1",
                    "mediaType": "book",
                    "addedAt": 1,
                    "updatedAt": 2,
                    "media": {
                      "id": "media-1",
                      "metadata": {
                        "title": "Long Book",
                        "subtitle": null,
                        "authorName": "Author",
                        "narratorName": null,
                        "seriesName": null,
                        "genres": null,
                        "publishedYear": null,
                        "description": null,
                        "isbn": null,
                        "asin": null,
                        "language": null,
                        "explicit": null,
                        "abridged": null
                      },
                      "coverPath": null,
                      "tags": null,
                      "numTracks": 1,
                      "numAudioFiles": 1,
                      "numChapters": 0,
                      "duration": 28800,
                      "size": 42
                    },
                    "numFiles": 1,
                    "size": 42
                  }],
                  "total": 1,
                  "limit": 60,
                  "page": 0
                }
                """.utf8))
            case "/api/libraries/lib1/collections":
                return (200, Data("{\"results\": [], \"total\": 0, \"limit\": 100, \"page\": 0}".utf8))
            case "/api/libraries/lib1/series":
                return (200, Data("{\"results\": [], \"total\": 0, \"limit\": 500, \"page\": 0}".utf8))
            default:
                return (404, Data("Not found".utf8))
            }
        }
        let progress = PlaybackProgressStore(directory: tempDir.appendingPathComponent("progress-online"))
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let store = LibraryStore(service: service, token: "token", progressStore: progress)

        await store.load()

        XCTAssertFalse(store.isOfflineMode)
        XCTAssertEqual(progress.record(for: "book-1")?.currentTime, 14_400)
        XCTAssertEqual(progress.record(for: "book-1")?.pendingSync, false)
        XCTAssertEqual(store.progressByItem["book-1"]?.currentTime, 14_400)
    }
}

@MainActor
final class PlaybackProgressStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_persistsPendingProgressForRestart() {
        let store = PlaybackProgressStore(directory: tempDir)
        store.save(itemId: "book-1", duration: 100, currentTime: 40, isFinished: false, pendingSync: true, updatedAt: 10)

        let reloaded = PlaybackProgressStore(directory: tempDir)

        XCTAssertEqual(reloaded.record(for: "book-1")?.currentTime, 40)
        XCTAssertEqual(reloaded.pendingRecords.map(\.itemId), ["book-1"])
    }

    func test_mergeServerProgressDoesNotReplaceNewerPendingLocalProgress() {
        let store = PlaybackProgressStore(directory: tempDir)
        store.save(itemId: "book-1", duration: 100, currentTime: 80, isFinished: false, pendingSync: true, updatedAt: 20)
        let olderServer = MediaProgress(
            id: "server",
            libraryItemId: "book-1",
            episodeId: nil,
            duration: 100,
            progress: 0.4,
            currentTime: 40,
            isFinished: false,
            hideFromContinueListening: nil,
            lastUpdate: 10,
            startedAt: nil,
            finishedAt: nil
        )

        store.merge(serverProgress: ["book-1": olderServer])

        XCTAssertEqual(store.record(for: "book-1")?.currentTime, 80)
        XCTAssertEqual(store.record(for: "book-1")?.pendingSync, true)
    }
}

@MainActor
final class PendingProgressSyncTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        OfflineURLProtocol.reset()
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_syncPendingProgressUploadsLocalProgressWhenServerIsOlder() async throws {
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/me":
                return (200, Data("""
                {
                  "id": "user-1",
                  "username": "mjones",
                  "type": "root",
                  "mediaProgress": [
                    {
                      "id": "server-progress",
                      "libraryItemId": "book-1",
                      "episodeId": null,
                      "duration": 100,
                      "progress": 0.1,
                      "currentTime": 10,
                      "isFinished": false,
                      "hideFromContinueListening": null,
                      "lastUpdate": 1000,
                      "startedAt": 1000,
                      "finishedAt": null
                    }
                  ]
                }
                """.utf8))
            case "/api/me/progress/book-1":
                return (200, Data("{}".utf8))
            default:
                return (404, Data("Not found".utf8))
            }
        }
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let engine = PlayerEngine(service: { service }, tokenProvider: { "token" }, deviceID: "device")
        engine.progressStore = PlaybackProgressStore(directory: tempDir.appendingPathComponent("progress"))
        engine.progressStore.save(
            itemId: "book-1",
            duration: 100,
            currentTime: 40,
            isFinished: false,
            pendingSync: true,
            updatedAt: 2_000
        )

        await engine.syncPendingProgress()

        XCTAssertEqual(OfflineURLProtocol.receivedRequests.compactMap { $0.url?.path }, ["/api/me", "/api/me/progress/book-1"])
        XCTAssertEqual(engine.progressStore.record(for: "book-1")?.pendingSync, false)
        let body = try XCTUnwrap(OfflineURLProtocol.receivedBodies.last)
        let json = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(json?["currentTime"] as? Double, 40)
    }

    func test_syncPendingProgressDoesNotOverwriteNewerServerProgress() async throws {
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/me":
                return (200, Data("""
                {
                  "id": "user-1",
                  "username": "mjones",
                  "type": "root",
                  "mediaProgress": [
                    {
                      "id": "server-progress",
                      "libraryItemId": "book-1",
                      "episodeId": null,
                      "duration": 100,
                      "progress": 0.7,
                      "currentTime": 70,
                      "isFinished": false,
                      "hideFromContinueListening": null,
                      "lastUpdate": 3000,
                      "startedAt": 1000,
                      "finishedAt": null
                    }
                  ]
                }
                """.utf8))
            default:
                return (500, Data("Unexpected request".utf8))
            }
        }
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let engine = PlayerEngine(service: { service }, tokenProvider: { "token" }, deviceID: "device")
        engine.progressStore = PlaybackProgressStore(directory: tempDir.appendingPathComponent("progress-newer-server"))
        engine.progressStore.save(
            itemId: "book-1",
            duration: 100,
            currentTime: 40,
            isFinished: false,
            pendingSync: true,
            updatedAt: 2_000
        )

        await engine.syncPendingProgress()

        XCTAssertEqual(OfflineURLProtocol.receivedRequests.compactMap { $0.url?.path }, ["/api/me"])
        XCTAssertEqual(engine.progressStore.record(for: "book-1")?.pendingSync, false)
        XCTAssertEqual(engine.progressStore.record(for: "book-1")?.currentTime, 70)
    }
}
