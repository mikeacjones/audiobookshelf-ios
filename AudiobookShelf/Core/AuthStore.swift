import Foundation
import Observation

@Observable
final class AuthStore {
    enum State: Equatable {
        case loading
        case signedOut
        case signedIn(user: AuthUser)
    }

    var state: State = .loading
    var lastError: String?

    private let keychain: Keychain
    private let clientFactory: (ServerConfig, String?) -> APIClient
    private(set) var serverStore: ServerConfigStore

    init(
        keychain: Keychain = .init(),
        serverStore: ServerConfigStore = ServerConfigStore(),
        clientFactory: @escaping (ServerConfig, String?) -> APIClient = APIClient.default
    ) {
        self.keychain = keychain
        self.serverStore = serverStore
        self.clientFactory = clientFactory
    }

    var token: String? { keychain.get(Keychain.Key.token) }

    var client: APIClient {
        clientFactory(serverStore.config, token)
    }

    @MainActor
    func restore() async {
        guard let token, !token.isEmpty, serverStore.config.baseURL != nil else {
            state = .signedOut
            return
        }
        do {
            let user: AuthUser = try await client.get("/api/me")
            state = .signedIn(user: user)
        } catch {
            // Token invalid or network — land on login but keep the server/username pre-filled.
            state = .signedOut
        }
    }

    @MainActor
    func signIn(url: String, username: String, password: String) async {
        lastError = nil
        do {
            try serverStore.save(url: url, username: username, password: password)
            let tempClient = clientFactory(serverStore.config, nil)
            let resp: LoginResponse = try await tempClient.post(
                "/login",
                body: LoginRequest(username: username, password: password)
            )
            try keychain.set(resp.user.token, for: Keychain.Key.token)
            state = .signedIn(user: AuthUser(from: resp.user))
        } catch let APIError.http(status, message) {
            lastError = message ?? "Sign-in failed (\(status))"
        } catch {
            lastError = error.localizedDescription
        }
    }

    @MainActor
    func signOut() {
        keychain.delete(Keychain.Key.token)
        state = .signedOut
    }
}
