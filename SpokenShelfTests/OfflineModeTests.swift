import XCTest
@testable import SpokenShelf

final class OfflineURLProtocol: URLProtocol {
    nonisolated(unsafe) static var statusCode: Int?
    nonisolated(unsafe) static var responseBody = Data()
    /// `@Sendable` because it runs on a URL-loading thread: a handler that
    /// inherited a test's main-actor isolation would trap in Swift 6.
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (Int, Data))?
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

extension URLRequest {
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

func offlineClient(config: ServerConfig, token: String?) -> APIClient {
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

    private func makeAuth(password: String? = nil) throws -> (AuthStore, Keychain) {
        let keychain = Keychain(service: "tv.cruzjones.spokenshelf.tests.\(UUID().uuidString)")
        try keychain.set("https://offline.example.com", for: Keychain.Key.serverURL)
        try keychain.set("mjones", for: Keychain.Key.username)
        if let password { try keychain.set(password, for: Keychain.Key.password) }
        let auth = AuthStore(keychain: keychain, serverStore: ServerConfigStore(keychain: keychain), clientFactory: offlineClient)
        return (auth, keychain)
    }

    private nonisolated static func loginJSON(access: String, refresh: String?) -> Data {
        let refreshJSON = refresh.map { "\"\($0)\"" } ?? "null"
        return Data("""
        {"user": {"id": "user-1", "username": "mjones", "type": "root", "token": "legacy", "accessToken": "\(access)", "refreshToken": \(refreshJSON)}}
        """.utf8)
    }

    private nonisolated static let meJSON = Data(#"{"id": "user-1", "username": "mjones", "type": "root"}"#.utf8)

    func test_signInAsksForRefreshTokenAndStoresBothTokens() async throws {
        OfflineURLProtocol.handler = { _ in (200, Self.loginJSON(access: "access-1", refresh: "refresh-1")) }
        let (auth, keychain) = try makeAuth()

        await auth.signIn(url: "https://offline.example.com", username: "mjones", password: "hunter2")

        guard case .signedIn = auth.state else { return XCTFail("Expected sign-in to succeed: \(auth.lastError ?? "")") }
        let login = try XCTUnwrap(OfflineURLProtocol.receivedRequests.first)
        XCTAssertEqual(login.url?.path, "/login")
        XCTAssertEqual(login.value(forHTTPHeaderField: "x-return-tokens"), "true")
        XCTAssertEqual(auth.token, "access-1")
        XCTAssertEqual(keychain.get(Keychain.Key.refreshToken), "refresh-1")
        XCTAssertNil(keychain.get(Keychain.Key.token), "the legacy token is not kept once an access token exists")
    }

    func test_expiredAccessTokenIsRefreshedAndTheRequestRetried() async throws {
        let (auth, keychain) = try makeAuth()
        try keychain.set("access-old", for: Keychain.Key.accessToken)
        try keychain.set("refresh-1", for: Keychain.Key.refreshToken)
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/auth/refresh":
                guard request.value(forHTTPHeaderField: "x-refresh-token") == "refresh-1" else { return (401, Data()) }
                return (200, Self.loginJSON(access: "access-new", refresh: "refresh-2"))
            case "/api/me":
                let ok = request.value(forHTTPHeaderField: "Authorization") == "Bearer access-new"
                return ok ? (200, Self.meJSON) : (401, Data("Unauthorized".utf8))
            default:
                return (404, Data())
            }
        }

        await auth.restore()

        guard case .signedIn = auth.state else { return XCTFail("Expected the session to survive an expired access token") }
        XCTAssertEqual(OfflineURLProtocol.receivedRequests.compactMap { $0.url?.path }, ["/api/me", "/auth/refresh", "/api/me"])
        XCTAssertEqual(auth.token, "access-new")
        XCTAssertEqual(keychain.get(Keychain.Key.refreshToken), "refresh-2", "the rotated refresh token replaces the used one")
    }

    func test_clientCreatedBeforeARefreshSendsTheCurrentToken() async throws {
        let (auth, keychain) = try makeAuth()
        try keychain.set("access-old", for: Keychain.Key.accessToken)
        let client = auth.client
        try keychain.set("access-new", for: Keychain.Key.accessToken)
        OfflineURLProtocol.handler = { _ in (200, Self.meJSON) }

        let _: AuthUser = try await client.get("/api/me")

        XCTAssertEqual(OfflineURLProtocol.receivedRequests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer access-new")
    }

    func test_rejectedRefreshTokenFallsBackToSavedPassword() async throws {
        let (auth, keychain) = try makeAuth(password: "hunter2")
        try keychain.set("access-old", for: Keychain.Key.accessToken)
        try keychain.set("refresh-expired", for: Keychain.Key.refreshToken)
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/auth/refresh": return (401, Data())
            case "/login": return (200, Self.loginJSON(access: "access-new", refresh: "refresh-new"))
            case "/api/me":
                let ok = request.value(forHTTPHeaderField: "Authorization") == "Bearer access-new"
                return ok ? (200, Self.meJSON) : (401, Data())
            default: return (404, Data())
            }
        }

        await auth.restore()

        guard case .signedIn = auth.state else { return XCTFail("Expected re-login with the saved password") }
        XCTAssertEqual(keychain.get(Keychain.Key.refreshToken), "refresh-new")
    }

    func test_rejectedRefreshTokenWithoutPasswordSignsOutAndClearsTokens() async throws {
        let (auth, keychain) = try makeAuth()
        try keychain.set("access-old", for: Keychain.Key.accessToken)
        try keychain.set("refresh-expired", for: Keychain.Key.refreshToken)
        OfflineURLProtocol.statusCode = 401

        await auth.restore()

        XCTAssertEqual(auth.state, .signedOut)
        XCTAssertNil(auth.token)
        XCTAssertNil(keychain.get(Keychain.Key.refreshToken))
    }

    func test_legacyTokenIsUpgradedOnRestoreWhenPasswordIsSaved() async throws {
        let (auth, keychain) = try makeAuth(password: "hunter2")
        try keychain.set("legacy-token", for: Keychain.Key.token)
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/login": return (200, Self.loginJSON(access: "access-1", refresh: "refresh-1"))
            case "/api/me": return (200, Self.meJSON)
            default: return (404, Data())
            }
        }

        await auth.restore()

        guard case .signedIn = auth.state else { return XCTFail("Expected restore to succeed") }
        XCTAssertEqual(auth.token, "access-1")
        XCTAssertNil(keychain.get(Keychain.Key.token))
        XCTAssertEqual(
            OfflineURLProtocol.receivedRequests.last?.value(forHTTPHeaderField: "Authorization"),
            "Bearer access-1"
        )
    }

    func test_signOutForgetsTokensAndPasswordAndEndsTheServerSession() async throws {
        let (auth, keychain) = try makeAuth(password: "hunter2")
        try keychain.set("access-1", for: Keychain.Key.accessToken)
        try keychain.set("refresh-1", for: Keychain.Key.refreshToken)
        let loggedOut = expectation(description: "logout request")
        OfflineURLProtocol.handler = { request in
            if request.url?.path == "/logout", request.value(forHTTPHeaderField: "x-refresh-token") == "refresh-1" {
                loggedOut.fulfill()
            }
            return (200, Data("{}".utf8))
        }

        auth.signOut()

        XCTAssertEqual(auth.state, .signedOut)
        XCTAssertNil(auth.token)
        XCTAssertNil(keychain.get(Keychain.Key.refreshToken))
        XCTAssertNil(keychain.get(Keychain.Key.password))
        XCTAssertEqual(keychain.get(Keychain.Key.username), "mjones", "kept to prefill the login form")
        await fulfillment(of: [loggedOut], timeout: 2)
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
        let store = LibraryStore(service: service, downloadStore: downloads)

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
        let store = LibraryStore(service: service, progressStore: progress)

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

    private nonisolated static let multiFileSessionJSON = Data("""
    {
      "id": "sess-1",
      "libraryItemId": "book-1",
      "displayTitle": "Book",
      "duration": 100,
      "playMethod": 0,
      "serverVersion": "2.38.0",
      "currentTime": 10,
      "audioTracks": [
        {"index": 1, "duration": 60, "contentUrl": "/api/items/book-1/file/11", "mimeType": "audio/mpeg", "startOffset": 0},
        {"index": 2, "duration": 40, "contentUrl": "/api/items/book-1/file/12", "mimeType": "audio/mpeg", "startOffset": 60}
      ]
    }
    """.utf8)

    private nonisolated static let bookJSON = Data("""
    {
      "id": "book-1", "libraryId": "lib", "mediaType": "book", "addedAt": 0,
      "media": {"id": "m1", "metadata": {"title": "Book"}, "duration": 100, "chapters": []}
    }
    """.utf8)

    /// Loads a two-file book against a fake server and returns the engine.
    private func loadMultiFileBook(sync: @escaping @Sendable (URLRequest) -> (Int, Data)) async throws -> PlayerEngine {
        OfflineURLProtocol.handler = { request in
            switch request.url?.path {
            case "/api/items/book-1": return (200, Self.bookJSON)
            case "/api/items/book-1/play": return (200, Self.multiFileSessionJSON)
            default: return sync(request)
            }
        }
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let engine = PlayerEngine(service: { service }, tokenProvider: { "token" }, deviceID: "device")
        engine.progressStore = PlaybackProgressStore(directory: tempDir.appendingPathComponent(UUID().uuidString))
        let item = try JSONDecoder().decode(LibraryItem.self, from: Self.bookJSON)
        await engine.load(item: item)
        XCTAssertEqual(engine.state, .ready)
        XCTAssertEqual(engine.currentTime, 10)
        return engine
    }

    private func waitForRequest(path: String) async throws {
        for _ in 0..<100 {
            if OfflineURLProtocol.receivedRequests.contains(where: { $0.url?.path == path }) { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTFail("No request to \(path)")
    }

    private func lastBody(path: String) throws -> [String: Any] {
        let index = try XCTUnwrap(OfflineURLProtocol.receivedRequests.lastIndex(where: { $0.url?.path == path }))
        let bodied = OfflineURLProtocol.receivedRequests[...index].filter { $0.httpMethod != "GET" }
        let body = OfflineURLProtocol.receivedBodies[bodied.count - 1]
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    func test_seekIntoSecondFileKeepsBookTimeAndSyncsThroughTheSession() async throws {
        let engine = try await loadMultiFileBook { request in
            request.url?.path == "/api/session/sess-1/sync" ? (200, Data("{}".utf8)) : (404, Data())
        }

        engine.seek(to: 75)

        XCTAssertEqual(engine.currentTime, 75, "position is in book time, not time inside the second file")
        try await waitForRequest(path: "/api/session/sess-1/sync")
        let body = try lastBody(path: "/api/session/sess-1/sync")
        XCTAssertEqual(body["currentTime"] as? Double, 75)
        XCTAssertEqual(body["duration"] as? Double, 100)
        XCTAssertNotNil(body["timeListened"])
        XCTAssertFalse(
            OfflineURLProtocol.receivedRequests.contains { $0.url?.path == "/api/me/progress/book-1" },
            "an open session carries the progress; no separate progress update"
        )
    }

    func test_syncFallsBackToProgressUpdateWhenServerDroppedTheSession() async throws {
        let engine = try await loadMultiFileBook { request in
            request.url?.path == "/api/me/progress/book-1" ? (200, Data("{}".utf8)) : (404, Data())
        }

        engine.seek(to: 30)

        try await waitForRequest(path: "/api/me/progress/book-1")
        let body = try lastBody(path: "/api/me/progress/book-1")
        XCTAssertEqual(body["currentTime"] as? Double, 30)
        for _ in 0..<50 where engine.progressStore.record(for: "book-1")?.pendingSync != false {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(engine.progressStore.record(for: "book-1")?.pendingSync, false)
    }

    func test_teardownClosesTheSessionWithTheFinalPosition() async throws {
        let engine = try await loadMultiFileBook { _ in (200, Data("{}".utf8)) }

        engine.teardown()

        try await waitForRequest(path: "/api/session/sess-1/close")
        let body = try lastBody(path: "/api/session/sess-1/close")
        XCTAssertEqual(body["currentTime"] as? Double, 10)
    }

    func test_seekStormIsCoalescedAndTheCloseIsTheLastRequest() async throws {
        let engine = try await loadMultiFileBook { _ in
            Thread.sleep(forTimeInterval: 0.02)
            return (200, Data("{}".utf8))
        }

        for step in 0..<200 {
            engine.seek(to: Double(step % 100))
        }
        engine.seek(to: 77)
        engine.teardown()
        await engine.waitForPendingServerCalls()

        let paths = OfflineURLProtocol.receivedRequests.compactMap { $0.url?.path }
        let syncs = paths.filter { $0 == "/api/session/sess-1/sync" }
        XCTAssertLessThanOrEqual(syncs.count, 3, "201 seeks must not become 201 requests")
        XCTAssertEqual(paths.last, "/api/session/sess-1/close")
        XCTAssertEqual(try lastBody(path: "/api/session/sess-1/close")["currentTime"] as? Double, 77)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(OfflineURLProtocol.receivedRequests.compactMap { $0.url?.path }.last, "/api/session/sess-1/close", "nothing trails in after the close")
    }
}
