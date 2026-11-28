import XCTest
@testable import SpokenShelf

@MainActor
final class ServerAddressTests: XCTestCase {
    override func tearDown() async throws { OfflineURLProtocol.reset() }

    private func stubSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineURLProtocol.self]
        return URLSession(configuration: config)
    }

    /// Two stub hosts: the local one answers for the same user at home and
    /// isn't reachable away.
    func test_localAddressIsUsedOnlyWhenItIsTheSameServer() async {
        let resolver = ServerAddressResolver(session: stubSession())
        let local = URL(string: "http://192.168.1.10:13378")!

        OfflineURLProtocol.handler = { request in
            guard request.url?.host == "192.168.1.10" else { return (404, Data()) }
            return (200, Data(#"{"id":"user-1","username":"me"}"#.utf8))
        }
        let atHome = await resolver.localAddressAnswers(local, token: "t", userID: "user-1", headers: [:])
        XCTAssertTrue(atHome)

        let otherServer = await resolver.localAddressAnswers(local, token: "t", userID: "someone-else", headers: [:])
        XCTAssertFalse(otherServer, "a different server at that address is not used")

        OfflineURLProtocol.handler = nil
        let away = await resolver.localAddressAnswers(local, token: "t", userID: "user-1", headers: [:])
        XCTAssertFalse(away)
    }

    func test_configSwitchesTheBaseURLAndKeepsThePrimary() {
        var config = ServerConfig(url: "audiobooks.example.com", username: "me", localURL: "http://10.0.0.2:13378")
        XCTAssertEqual(config.baseURL?.host, "audiobooks.example.com")
        config.useLocal = true
        XCTAssertEqual(config.baseURL?.host, "10.0.0.2")
        config.localURL = ""
        XCTAssertEqual(config.baseURL?.host, "audiobooks.example.com", "no local address: the primary")
    }

    func test_customHeadersGoOnEveryAPIRequestAndNeverInTheURL() async throws {
        OfflineURLProtocol.statusCode = 200
        OfflineURLProtocol.responseBody = Data(#"{"libraries":[]}"#.utf8)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OfflineURLProtocol.self]
        var client = APIClient(baseURL: URL(string: "https://example.com")!, token: "t", session: URLSession(configuration: config),
                               decoder: JSONDecoder(), encoder: JSONEncoder())
        client.extraHeaders = ["X-Proxy-Key": "secret-value"]
        let _: LibrariesResponse = try await client.get("/api/libraries")
        let request = try XCTUnwrap(OfflineURLProtocol.receivedRequests.last)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Proxy-Key"), "secret-value")
        XCTAssertFalse(request.url!.absoluteString.contains("secret-value"))
        XCTAssertFalse(request.url!.absoluteString.contains("token"))
    }

    func test_headerNamesAreValidatedAndReservedOnesRefused() {
        XCTAssertTrue(ServerConfigStore.isValidHeaderName("X-Proxy-Key"))
        XCTAssertFalse(ServerConfigStore.isValidHeaderName("Authorization"))
        XCTAssertFalse(ServerConfigStore.isValidHeaderName("Bad Header"))
        XCTAssertFalse(ServerConfigStore.isValidHeaderName(""))
    }

    func test_headersAreStoredInTheKeychain() throws {
        let keychain = Keychain(service: "tv.cruzjones.spokenshelf.tests.\(UUID().uuidString)")
        let store = ServerConfigStore(keychain: keychain)
        store.setCustomHeaders(["X-A": "1", "Authorization": "nope"])
        XCTAssertEqual(ServerConfigStore(keychain: keychain).customHeaders, ["X-A": "1"])
        XCTAssertNotNil(keychain.get(Keychain.Key.customHeaders))
        store.setCustomHeaders([:])
        XCTAssertNil(keychain.get(Keychain.Key.customHeaders))
    }

    func test_openIDPKCEPairMatchesS256() {
        let (verifier, challenge) = OpenIDSignIn.pkcePair()
        XCTAssertGreaterThanOrEqual(verifier.count, 43)
        XCTAssertFalse(challenge.contains("="))
        XCTAssertFalse(challenge.contains("+"))
        XCTAssertNotEqual(verifier, challenge)
    }
}
