import XCTest
@testable import SpokenShelf

private final class OfflineURLProtocol: URLProtocol {
    nonisolated(unsafe) static var statusCode: Int?
    nonisolated(unsafe) static var responseBody = Data()

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        if let statusCode = Self.statusCode {
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Self.responseBody)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    override func stopLoading() {}

    static func reset() {
        statusCode = nil
        responseBody = Data()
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
            completedAt: Date(timeIntervalSince1970: 2)
        )
        downloads.upsert(record)
        try Data("audio".utf8).write(to: downloads.localURL(for: record))
        let service = LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "mjones"), token: "token"))
        let store = LibraryStore(service: service, token: "token", downloadStore: downloads)

        await store.load()

        XCTAssertEqual(store.state, .loaded)
        XCTAssertEqual(store.selectedLibrary?.name, "Downloaded Books")
        XCTAssertEqual(store.allBooks.map(\.title), ["Offline Book"])
        XCTAssertEqual(store.allBooks.first?.duration, 123)
    }
}
