import Foundation

/// How much room books may take on the watch, and what happens to a book
/// once it is finished. Chosen on the watch and kept there.
public struct WatchStoragePolicy: Codable, Equatable, Sendable {
    /// The most the watch's books may take together; nil for no limit
    /// beyond the watch's own free space.
    public var limitBytes: Int64?
    /// Take a finished book off the watch.
    public var removesFinished: Bool

    public init(limitBytes: Int64? = WatchStoragePolicy.defaultLimit, removesFinished: Bool = true) {
        self.limitBytes = limitBytes
        self.removesFinished = removesFinished
    }

    public static let gigabyte: Int64 = 1_073_741_824
    public static let defaultLimit: Int64 = 2 * gigabyte
    /// What the watch offers; nil is No Limit.
    public static let limitChoices: [Int64?] = [gigabyte, 2 * gigabyte, 4 * gigabyte, 8 * gigabyte, nil]

    /// True when a book of `bytes` would take the watch's books past the
    /// limit, given the `used` bytes already taken or reserved.
    public func refuses(adding bytes: Int64, used: Int64) -> Bool {
        guard let limitBytes else { return false }
        return used + max(bytes, 0) > limitBytes
    }

    /// Which downloaded books to take off the watch: the finished ones,
    /// except a book that is loaded in the watch's player.
    public func booksToRemove(finished: Set<String>, downloaded: [String], loaded: String?) -> [String] {
        guard removesFinished else { return [] }
        return downloaded.filter { finished.contains($0) && $0 != loaded }
    }

    // MARK: Keeping

    private static let key = "watch.storagePolicy"

    public static func saved(in defaults: UserDefaults = .standard) -> WatchStoragePolicy {
        guard let data = defaults.data(forKey: key), let policy = try? JSONDecoder().decode(WatchStoragePolicy.self, from: data) else {
            return WatchStoragePolicy()
        }
        return policy
    }

    public func save(in defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    private static let fromPhoneKey = "watch.storagePolicy.fromPhone"

    /// The policy the phone last sent, so the same one arriving again is
    /// known not to be news.
    public static func lastFromPhone(in defaults: UserDefaults) -> WatchStoragePolicy? {
        defaults.data(forKey: fromPhoneKey).flatMap { try? JSONDecoder().decode(WatchStoragePolicy.self, from: $0) }
    }

    public func rememberAsFromPhone(in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.fromPhoneKey) }
    }
}

/// What is on the watch, as the watch itself and the phone show it.
public struct WatchStorageReport: Codable, Equatable, Sendable {
    public struct Book: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public var title: String
        /// What it takes, or will take once its download is done.
        public var bytes: Int64
        public var isComplete: Bool

        public init(id: String, title: String, bytes: Int64, isComplete: Bool) {
            self.id = id
            self.title = title
            self.bytes = bytes
            self.isComplete = isComplete
        }
    }

    /// Largest first.
    public var books: [Book]
    public var policy: WatchStoragePolicy
    /// Books the phone asked for that the watch could not take, each
    /// with why in a sentence (over the limit, no room, not found).
    public var refused: [String: String]
    /// Books the phone asked for that the listener has since taken off
    /// the watch there, or that the watch removed as finished: the phone
    /// stops asking for them.
    public var dropped: [String]

    public init(books: [Book], policy: WatchStoragePolicy, refused: [String: String] = [:], dropped: [String] = []) {
        self.books = books.sorted { ($0.bytes, $1.title) > ($1.bytes, $0.title) }
        self.policy = policy
        self.refused = refused
        self.dropped = dropped.sorted()
    }

    public var usedBytes: Int64 { books.reduce(0) { $0 + $1.bytes } }

    /// "1.2 GB of 2 GB" or, with no limit, "1.2 GB".
    public var summary: String {
        let used = Self.size(usedBytes)
        guard let limit = policy.limitBytes else { return used }
        return "\(used) of \(Self.size(limit))"
    }

    public static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// "No Limit", "2 GB".
    public static func limitName(_ bytes: Int64?) -> String {
        bytes.map { "\($0 / WatchStoragePolicy.gigabyte) GB" } ?? "No Limit"
    }
}
