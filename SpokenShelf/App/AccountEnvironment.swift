import Foundation
import ShelfCore

/// Where one account keeps what is its own, and how it reaches its server:
/// its secrets, its files, its saved choices, its network client. The app
/// model is built from one of these and asks nothing else where things
/// live, so an account is real, the built-in demo, or (in tests)
/// temporary by which of these it is given, and two accounts never share
/// a file or a secret.
struct AccountEnvironment: Sendable {
    enum Kind: Sendable, Equatable {
        case live
        /// The built-in demo library, answered in process.
        case demo
    }

    /// The first account an install has. It keeps the locations the app
    /// used before there could be more than one, so nothing of an existing
    /// listener's has to be moved.
    static let primaryID = "primary"

    let id: String
    let kind: Kind
    /// The account's secrets: tokens, address, user name, custom headers.
    let keychain: Keychain
    /// What the app remembers for this account: the library on screen,
    /// the last book, each book's speed.
    nonisolated(unsafe) let defaults: UserDefaults
    /// The listener's settings. One set for every real account on the
    /// device; the demo has its own, reset each launch.
    nonisolated(unsafe) let settingsDefaults: UserDefaults
    let databaseURL: URL
    let progressDirectory: URL
    let downloadsDirectory: URL
    /// The background download session; one per account, so a transfer
    /// that finishes while the app is closed returns to its owner.
    let downloadSessionIdentifier: String
    let clientFactory: @Sendable (ServerConfig, String?) -> APIClient
    /// Where a media URL can be read locally without the network (the
    /// demo's bundled recordings).
    let localMedia: (@Sendable (URL) -> URL?)?
    /// The session covers load with, when not the shared one.
    let coverSession: URLSession?

    var isDemo: Bool { kind == .demo }

    /// A real account. The primary one is where the app has always kept
    /// its data; any other has a folder, a Keychain service and a
    /// defaults suite named for it.
    static func live(id: String = primaryID) -> AccountEnvironment {
        if id == primaryID {
            return AccountEnvironment(
                id: id, kind: .live, keychain: Keychain(), defaults: .standard, settingsDefaults: .standard,
                databaseURL: LibraryDatabase.defaultURL(), progressDirectory: PlaybackProgressStore.defaultDirectory(),
                downloadsDirectory: DownloadStore.defaultDirectory(), downloadSessionIdentifier: DownloadManager.sessionIdentifier,
                clientFactory: APIClient.default, localMedia: nil, coverSession: nil
            )
        }
        let root = accountsDirectory.appendingPathComponent(id, isDirectory: true)
        return AccountEnvironment(
            id: id, kind: .live, keychain: Keychain(service: "tv.cruzjones.spokenshelf.account.\(id)"),
            defaults: UserDefaults(suiteName: defaultsSuite(for: id)) ?? .standard, settingsDefaults: .standard,
            databaseURL: root.appendingPathComponent("library.sqlite"),
            progressDirectory: root.appendingPathComponent("PlaybackProgress", isDirectory: true),
            downloadsDirectory: root.appendingPathComponent("Downloads", isDirectory: true),
            downloadSessionIdentifier: DownloadManager.sessionIdentifier + "." + id,
            clientFactory: APIClient.default, localMedia: nil, coverSession: nil
        )
    }

    /// The demo library: its own Keychain service, defaults and folders,
    /// and a client the in-process server answers.
    static var demo: AccountEnvironment {
        AccountEnvironment(
            id: "demo", kind: .demo, keychain: Keychain(service: "tv.cruzjones.spokenshelf.demo"),
            defaults: DemoMode.defaults, settingsDefaults: DemoMode.defaults,
            databaseURL: LibraryDatabase.defaultURL(demo: true), progressDirectory: DemoMode.progressDirectory,
            downloadsDirectory: DemoMode.downloadsDirectory, downloadSessionIdentifier: DownloadManager.sessionIdentifier + ".demo",
            clientFactory: DemoMode.clientFactory, localMedia: { @Sendable url in DemoServer.localFileURL(for: url) },
            coverSession: DemoMode.urlSession
        )
    }

    // MARK: The account's own pieces

    /// The account's sign-in: its secrets and the way to its server. The
    /// one place that pairs a Keychain with its address store and client,
    /// for the app model and for anything that reaches an account that
    /// is not on screen.
    @MainActor
    func makeAuth() -> AuthStore {
        AuthStore(keychain: keychain, serverStore: ServerConfigStore(keychain: keychain), clientFactory: clientFactory)
    }

    /// The account's library as last synced, over an open store.
    @MainActor
    func makeCache(database: LibraryDatabase, progress: PlaybackProgressStore? = nil) -> LibraryCache {
        LibraryCache(database: database, localProgress: progress ?? PlaybackProgressStore(directory: progressDirectory), defaults: defaults)
    }

    /// The account's store, if it has one yet. Nothing is created for an
    /// account that has never synced.
    func openExistingDatabase() -> LibraryDatabase? {
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return nil }
        return try? LibraryDatabase(url: databaseURL)
    }

    /// The server address saved for the account, without signing in.
    @MainActor var serverBase: URL? { ServerConfigStore(keychain: keychain).config.baseURL }

    /// True when the account holds a sign-in.
    var hasSignIn: Bool { AuthStore.bearerToken(in: keychain) != nil }

    private static var accountsDirectory: URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        return support.appendingPathComponent("Accounts", isDirectory: true)
    }

    private static func defaultsSuite(for id: String) -> String { "tv.cruzjones.spokenshelf.account.\(id)" }

    /// The keys of `defaults` that belong to the account. For the primary
    /// account they sit among the settings in the standard defaults, so
    /// erasing has to name them.
    static let accountDefaultsKeys = ["library.selectedID", "home.hiddenSeries.v2", "player.lastItemID", "account.canEditCollections",
                                      "player.pausedItem", "player.pausedAt", "watch.account.revision"]

    /// Removes everything the account has on this device: its secrets,
    /// its library, its downloads and its saved choices. For an account
    /// being removed for good.
    func eraseEverything() {
        let fm = FileManager.default
        for key in [Keychain.Key.token, Keychain.Key.accessToken, Keychain.Key.refreshToken, Keychain.Key.serverURL,
                    Keychain.Key.username, Keychain.Key.password, Keychain.Key.localURL, Keychain.Key.customHeaders] {
            keychain.delete(key)
        }
        for suffix in ["", "-wal", "-shm"] { try? fm.removeItem(atPath: databaseURL.path + suffix) }
        try? fm.removeItem(at: progressDirectory)
        try? fm.removeItem(at: downloadsDirectory)
        if id == Self.primaryID || isDemo {
            for key in Self.accountDefaultsKeys { defaults.removeObject(forKey: key) }
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("library.options.") { defaults.removeObject(forKey: key) }
        } else {
            defaults.removePersistentDomain(forName: Self.defaultsSuite(for: id))
            try? fm.removeItem(at: Self.accountsDirectory.appendingPathComponent(id, isDirectory: true))
        }
    }
}
