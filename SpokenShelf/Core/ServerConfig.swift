import Foundation
import Observation

struct ServerConfig: Equatable, Sendable {
    var url: String
    var username: String

    var baseURL: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            normalized = trimmed
        } else {
            normalized = "https://" + trimmed
        }
        return URL(string: normalized)
    }
}

@Observable
@MainActor
final class ServerConfigStore {
    private let keychain: Keychain
    var config: ServerConfig

    init(keychain: Keychain = .init()) {
        self.keychain = keychain
        self.config = ServerConfig(
            url: keychain.get(Keychain.Key.serverURL) ?? "",
            username: keychain.get(Keychain.Key.username) ?? ""
        )
    }

    func save(url: String, username: String, password: String) throws {
        try keychain.set(url, for: Keychain.Key.serverURL)
        try keychain.set(username, for: Keychain.Key.username)
        try keychain.set(password, for: Keychain.Key.password)
        self.config = ServerConfig(url: url, username: username)
    }

    func storedPassword() -> String? {
        keychain.get(Keychain.Key.password)
    }

    /// Forgets the saved password. The URL and username stay so the login
    /// form can be prefilled.
    func clear() {
        keychain.delete(Keychain.Key.password)
    }
}
