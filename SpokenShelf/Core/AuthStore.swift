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
    @ObservationIgnored private var refreshTask: Task<String?, Never>?

    init(
        keychain: Keychain = .init(),
        serverStore: ServerConfigStore = ServerConfigStore(),
        clientFactory: @escaping (ServerConfig, String?) -> APIClient = APIClient.default
    ) {
        self.keychain = keychain
        self.serverStore = serverStore
        self.clientFactory = clientFactory
    }

    /// The bearer token for API requests: the current access token, or the
    /// legacy token on servers (or installs) that predate refresh tokens.
    var token: String? {
        if let access = keychain.get(Keychain.Key.accessToken), !access.isEmpty { return access }
        return keychain.get(Keychain.Key.token)
    }

    private var refreshToken: String? {
        let value = keychain.get(Keychain.Key.refreshToken)
        return value?.isEmpty == false ? value : nil
    }

    /// A client that always sends the current token and transparently
    /// refreshes it when the server answers 401.
    var client: APIClient {
        var client = clientFactory(serverStore.config, token)
        client.currentToken = { [weak self] in self?.token }
        client.authRecovery = { [weak self] rejected in
            await self?.recoverToken(rejected: rejected)
        }
        return client
    }

    /// A client with no token and no recovery, for the auth endpoints.
    private var bareClient: APIClient {
        clientFactory(serverStore.config, nil)
    }

    @MainActor
    func restore() async {
        guard let token, !token.isEmpty, serverStore.config.baseURL != nil else {
            state = .signedOut
            return
        }
        if refreshToken == nil {
            // Signed in before the app used refresh tokens. Swap the legacy
            // token for an access/refresh pair while the saved password can
            // still do it silently. Failure is fine: the legacy token keeps
            // working until the server stops accepting it.
            _ = await reauthenticateWithSavedPassword()
        }
        do {
            let user: AuthUser = try await client.get("/api/me")
            state = .signedIn(user: user)
        } catch APIError.http(let status, _) where status == 401 || status == 403 {
            state = .signedOut
        } catch APIError.transport {
            state = .signedIn(user: offlineUser)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            state = .signedOut
        }
    }

    private var offlineUser: AuthUser {
        let username = serverStore.config.username.trimmingCharacters(in: .whitespacesAndNewlines)
        return AuthUser(id: "offline", username: username.isEmpty ? "Offline" : username, type: nil)
    }

    @MainActor
    func signIn(url: String, username: String, password: String) async {
        lastError = nil
        do {
            try serverStore.save(url: url, username: username, password: password)
            let user = try await login(username: username, password: password)
            state = .signedIn(user: AuthUser(from: user))
        } catch let APIError.http(status, message) {
            lastError = message ?? "Sign-in failed (\(status))"
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @MainActor
    func signOut() {
        let refresh = refreshToken
        let client = bareClient
        clearTokens()
        serverStore.clear()
        state = .signedOut
        if let refresh {
            // Best effort: invalidate the session server-side so the refresh
            // token can't be used again.
            Task {
                _ = try? await client.post("/logout", body: EmptyBody(), headers: ["x-refresh-token": refresh]) as EmptyResponse
            }
        }
    }

    // MARK: - Tokens

    /// POST /login asking for the refresh token in the body
    /// (`x-return-tokens`), then stores whatever tokens the server returned.
    private func login(username: String, password: String) async throws -> LoginUser {
        let resp: LoginResponse = try await bareClient.post(
            "/login",
            body: LoginRequest(username: username, password: password),
            headers: ["x-return-tokens": "true"]
        )
        try store(resp.user)
        return resp.user
    }

    private func store(_ user: LoginUser) throws {
        guard let bearer = user.bearerToken else { throw AuthError.noTokenInResponse }
        if let access = user.accessToken, !access.isEmpty {
            try keychain.set(access, for: Keychain.Key.accessToken)
            keychain.delete(Keychain.Key.token)
        } else {
            // Server older than 2.26: only the legacy token exists.
            try keychain.set(bearer, for: Keychain.Key.token)
            keychain.delete(Keychain.Key.accessToken)
        }
        if let refresh = user.refreshToken, !refresh.isEmpty {
            try keychain.set(refresh, for: Keychain.Key.refreshToken)
        }
    }

    private func clearTokens() {
        keychain.delete(Keychain.Key.token)
        keychain.delete(Keychain.Key.accessToken)
        keychain.delete(Keychain.Key.refreshToken)
    }

    /// Returns a token to retry a 401'd request with. Concurrent callers
    /// share one refresh, because the server rotates the refresh token on
    /// every use and a second parallel refresh would present a stale one.
    @MainActor
    func recoverToken(rejected: String?) async -> String? {
        if let current = token, current != rejected { return current }
        if let refreshTask { return await refreshTask.value }
        let task = Task { @MainActor [weak self] in
            await self?.refreshOrReauthenticate()
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result
    }

    private enum RefreshOutcome {
        case token(String)
        case rejected
        case unavailable
    }

    @MainActor
    private func refreshOrReauthenticate() async -> String? {
        var definitive = false
        if let refresh = refreshToken {
            switch await exchange(refreshToken: refresh) {
            case .token(let token): return token
            case .unavailable: return nil
            case .rejected: definitive = true
            }
        }
        switch await reauthenticateWithSavedPassword() {
        case .token(let token): return token
        case .rejected: definitive = true
        case .unavailable: break
        }
        if definitive {
            // The server has refused both the refresh token and the saved
            // password: the session is over.
            clearTokens()
            state = .signedOut
        }
        return nil
    }

    private func exchange(refreshToken: String) async -> RefreshOutcome {
        do {
            let resp: LoginResponse = try await bareClient.post(
                "/auth/refresh",
                body: EmptyBody(),
                headers: ["x-refresh-token": refreshToken]
            )
            try store(resp.user)
            return resp.user.bearerToken.map(RefreshOutcome.token) ?? .unavailable
        } catch APIError.http(let status, _) where status == 401 || status == 403 {
            return .rejected
        } catch {
            return .unavailable
        }
    }

    private func reauthenticateWithSavedPassword() async -> RefreshOutcome {
        let username = serverStore.config.username
        guard let password = serverStore.storedPassword(), !password.isEmpty, !username.isEmpty else {
            return .unavailable
        }
        do {
            let user = try await login(username: username, password: password)
            return user.bearerToken.map(RefreshOutcome.token) ?? .unavailable
        } catch APIError.http(let status, _) where status == 401 || status == 403 {
            return .rejected
        } catch {
            return .unavailable
        }
    }

    #if DEBUG
    /// Auto-signs-in using env vars if present. For simulator smoke tests only.
    /// Launch via: SIMCTL_CHILD_SPOKENSHELF_DEBUG_URL=... SIMCTL_CHILD_SPOKENSHELF_DEBUG_USER=...
    /// SIMCTL_CHILD_SPOKENSHELF_DEBUG_PASS=... xcrun simctl launch booted <bundle>
    @MainActor
    func debugAutoLoginIfRequested() async {
        guard case .signedOut = state else { return }
        let env = ProcessInfo.processInfo.environment
        guard let url = env["SPOKENSHELF_DEBUG_URL"],
              let user = env["SPOKENSHELF_DEBUG_USER"],
              let pass = env["SPOKENSHELF_DEBUG_PASS"]
        else { return }
        await signIn(url: url, username: user, password: pass)
    }
    #endif
}

enum AuthError: LocalizedError {
    case noTokenInResponse

    var errorDescription: String? {
        switch self {
        case .noTokenInResponse: return "The server's sign-in response did not include a token"
        }
    }
}
