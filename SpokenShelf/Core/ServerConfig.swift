import Foundation
import Observation

struct ServerConfig: Equatable, Sendable {
    var url: String
    var username: String
    /// Optional second address tried first, typically on the home network.
    var localURL: String = ""
    /// True while the local address answers as the same server.
    var useLocal = false
    /// Extra headers every request carries (for proxies). Values are
    /// secrets: kept in the Keychain and never logged.
    var customHeaders: [String: String] = [:]

    var primaryURL: URL? { Self.normalize(url) }
    var localBaseURL: URL? { Self.normalize(localURL) }

    /// The address requests go to now.
    var baseURL: URL? {
        if useLocal, let local = localBaseURL { return local }
        return primaryURL
    }

    static func normalize(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: normalized), url.host?.isEmpty == false else { return nil }
        return url
    }
}

@Observable
@MainActor
final class ServerConfigStore {
    private let keychain: Keychain
    var config: ServerConfig

    init(keychain: Keychain = .init()) {
        self.keychain = keychain
        var headers: [String: String] = [:]
        if let raw = keychain.get(Keychain.Key.customHeaders), let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            headers = decoded
        }
        self.config = ServerConfig(
            url: keychain.get(Keychain.Key.serverURL) ?? "",
            username: keychain.get(Keychain.Key.username) ?? "",
            localURL: keychain.get(Keychain.Key.localURL) ?? "",
            useLocal: false,
            customHeaders: headers
        )
    }

    var customHeaders: [String: String] { config.customHeaders }

    func save(url: String, username: String, password: String) throws {
        try keychain.set(url, for: Keychain.Key.serverURL)
        try keychain.set(username, for: Keychain.Key.username)
        try keychain.set(password, for: Keychain.Key.password)
        config.url = url
        config.username = username
        config.useLocal = false
    }

    /// Saves the address and user without a password (single sign-on).
    func save(url: String, username: String) throws {
        try keychain.set(url, for: Keychain.Key.serverURL)
        try keychain.set(username, for: Keychain.Key.username)
        keychain.delete(Keychain.Key.password)
        config.url = url
        config.username = username
        config.useLocal = false
    }

    func setLocalURL(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { keychain.delete(Keychain.Key.localURL) } else { try? keychain.set(trimmed, for: Keychain.Key.localURL) }
        config.localURL = trimmed
        config.useLocal = false
    }

    func setUseLocal(_ useLocal: Bool) {
        if config.useLocal != useLocal { config.useLocal = useLocal }
    }

    func setCustomHeaders(_ headers: [String: String]) {
        let cleaned = headers.filter { Self.isValidHeaderName($0.key) && !$0.value.contains("\n") }
        if cleaned.isEmpty {
            keychain.delete(Keychain.Key.customHeaders)
        } else if let data = try? JSONEncoder().encode(cleaned), let raw = String(data: data, encoding: .utf8) {
            try? keychain.set(raw, for: Keychain.Key.customHeaders)
        }
        config.customHeaders = cleaned
    }

    /// RFC 9110 token characters; and never a header the app sets itself.
    static func isValidHeaderName(_ name: String) -> Bool {
        let reserved: Set<String> = ["authorization", "content-type", "accept", "host", "content-length", "x-refresh-token", "x-return-tokens"]
        guard !name.isEmpty, !reserved.contains(name.lowercased()) else { return false }
        let allowed = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~").union(.alphanumerics)
        return name.unicodeScalars.allSatisfy { $0.isASCII && allowed.contains($0) }
    }

    func storedPassword() -> String? {
        keychain.get(Keychain.Key.password)
    }

    /// Forgets the saved password. The URL and username stay so the login
    /// form can be prefilled.
    func clear() {
        keychain.delete(Keychain.Key.password)
        config.useLocal = false
    }
}

/// Chooses between the primary and the local address. On launch and on
/// each network change it asks the local address for the signed-in user
/// (1.5-second timeout); when that answers with the same user id the
/// server is the same one, and requests go there.
actor ServerAddressResolver {
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 1.5
            cfg.timeoutIntervalForResource = 1.5
            cfg.waitsForConnectivity = false
            self.session = URLSession(configuration: cfg)
        }
    }

    func localAddressAnswers(_ local: URL, token: String?, userID: String, headers: [String: String]) async -> Bool {
        guard let token, !token.isEmpty else { return false }
        let client = APIClient(baseURL: local, token: token, session: session, decoder: JSONDecoder(), encoder: JSONEncoder(), extraHeaders: headers)
        guard let me: AuthUser = try? await client.get("/api/me") else { return false }
        return me.id == userID
    }
}
