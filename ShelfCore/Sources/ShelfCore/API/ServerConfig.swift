import Foundation

public struct ServerConfig: Equatable, Sendable {
    public var url: String
    public var username: String
    /// Optional second address tried first, typically on the home network.
    public var localURL: String = ""
    /// True while the local address answers as the same server.
    public var useLocal = false
    /// Extra headers every request carries (for proxies). Values are
    /// secrets: kept in the Keychain and never logged.
    public var customHeaders: [String: String] = [:]

    public init(
        url: String,
        username: String,
        localURL: String = "",
        useLocal: Bool = false,
        customHeaders: [String: String] = [:]
    ) {
        self.url = url
        self.username = username
        self.localURL = localURL
        self.useLocal = useLocal
        self.customHeaders = customHeaders
    }

    public var primaryURL: URL? { Self.normalize(url) }
    public var localBaseURL: URL? { Self.normalize(localURL) }

    /// The address requests go to now.
    public var baseURL: URL? {
        if useLocal, let local = localBaseURL { return local }
        return primaryURL
    }

    public static func normalize(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") ? trimmed : "https://" + trimmed
        guard let url = URL(string: normalized), url.host?.isEmpty == false else { return nil }
        return url
    }
}
