import AVFoundation
import Foundation
import Observation

/// Listening on the watch itself: books downloaded straight from the
/// server and played with the phone left behind.
///
/// It is the same download manager, player, progress store and listening
/// journal the iPhone app uses, put together for a device that holds a
/// few books rather than a library. A book is known here only by its id,
/// from the watch shelf; its details and files come from the server with
/// the watch's own session. Listening is recorded in the journal and sent
/// when the server can next be reached, as the phone does for listening
/// done offline.
@Observable
@MainActor
public final class WatchListening {
    public let downloads: DownloadStore
    public let downloadManager: DownloadManager
    public let player: PlayerEngine
    public let log: DeviceLog
    /// Why the last download or play request did not happen, for the
    /// screen that asked.
    public private(set) var lastError: String?
    /// The limit on the watch's books and what happens to finished ones.
    public var storagePolicy: WatchStoragePolicy {
        didSet {
            guard storagePolicy != oldValue else { return }
            forgetRefusals()
            storagePolicy.save(in: defaults)
            log.record("Storage: limit \(WatchStorageReport.limitName(storagePolicy.limitBytes)), finished books \(storagePolicy.removesFinished ? "removed" : "kept")")
        }
    }
    @ObservationIgnored private let defaults: UserDefaults
    /// Room set aside for downloads that have been allowed and have no
    /// record yet, by book.
    @ObservationIgnored private var reserved: [String: Int64] = [:]

    @ObservationIgnored public let auth: AuthStore
    @ObservationIgnored private let journal: ProgressJournal?
    /// When each download started and how far it had got when last
    /// logged, for the speed lines in the log.
    @ObservationIgnored private var transfers: [String: (started: Date, loggedQuarter: Int)] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    /// - Parameters:
    ///   - directory: Holds the downloads, saved positions and the journal
    ///     database, each in its own folder.
    ///   - lifecycle: The app's lifecycle notifications, so positions are
    ///     saved when it goes to the background.
    ///   - transport: The network side of downloads; a background
    ///     `URLSession` by default.
    ///   - localSourceProvider: Maps a file's address to a local file, for
    ///     the demo library.
    public init(
        auth: AuthStore,
        directory: URL,
        deviceID: String,
        lifecycle: AppLifecycle? = nil,
        sessionIdentifier: String = DownloadManager.sessionIdentifier,
        transport: DownloadTransport? = nil,
        localSourceProvider: (@Sendable (URL) -> URL?)? = nil,
        log: DeviceLog? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.auth = auth
        self.defaults = defaults
        storagePolicy = WatchStoragePolicy.saved(in: defaults)
        dropped = Set(defaults.stringArray(forKey: Self.droppedKey) ?? [])
        self.log = log ?? DeviceLog()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        downloads = DownloadStore(directory: directory.appendingPathComponent("Downloads", isDirectory: true))
        downloadManager = DownloadManager(store: downloads, identifier: sessionIdentifier, transport: transport, localSourceProvider: localSourceProvider)
        player = PlayerEngine(
            service: { LibraryService(client: auth.client) },
            tokenProvider: { auth.token },
            deviceID: deviceID,
            lifecycle: lifecycle
        )
        player.progressStore = PlaybackProgressStore(directory: directory.appendingPathComponent("PlaybackProgress", isDirectory: true))
        player.downloadStore = downloads
        player.localURLResolver = localSourceProvider
        let database = try? LibraryDatabase(url: directory.appendingPathComponent("library.sqlite"))
        journal = database.map(ProgressJournal.init(database:))
        player.journal = journal
        player.history = database.map { PositionHistory(database: $0) }
        player.extraHeaders = { auth.serverStore.customHeaders }
        downloadManager.extraHeaders = { auth.serverStore.customHeaders }
        downloadManager.refreshToken = { rejected in await auth.recoverToken(rejected: rejected) }
        observeAudioRoute()
        player.onBookFinished = { [weak self] item in self?.removeFinished([item.id], includingLoaded: true) }
    }

    // MARK: Storage

    /// What is on this watch now: every download, done or under way, with
    /// the room it takes or has reserved.
    public var storageReport: WatchStorageReport {
        WatchStorageReport(
            books: downloads.records.values.map { record in
                let done = record.status == .completed
                return .init(id: record.id, title: record.title,
                             bytes: done ? record.downloadedBytes : max(record.totalBytes ?? 0, record.downloadedBytes),
                             isComplete: done)
            },
            policy: storagePolicy,
            refused: refused,
            dropped: Array(dropped)
        )
    }

    // MARK: What the phone asked for

    /// Books the phone asked for that could not be taken, with why.
    public private(set) var refused: [String: String] = [:]
    /// Books the phone asked for that were then taken off the watch here
    /// (by hand, or as finished). They are not fetched again; the phone
    /// is told, and stops asking.
    public private(set) var dropped: Set<String> = []
    @ObservationIgnored private var wantedByPhone: Set<String> = []
    @ObservationIgnored private var isCarryingOut = false
    private static let droppedKey = "watch.requests.dropped"
    /// Books seen on this watch while not finished.
    private static let seenUnfinishedKey = "watch.storage.seenUnfinished"

    /// Brings the watch into line with what the phone asked for: takes
    /// off what it wants off, and downloads what it wants on, one book at
    /// a time. A book that cannot be taken is noted with the reason and
    /// not tried again until something changes (room is made, the limit
    /// is raised, the phone asks again). Safe to call often.
    public func carryOut(_ requests: WatchRequests) async {
        wantedByPhone = Set(requests.wanted.map(\.id))
        // A policy newly set on the phone becomes this watch's. Only a
        // change of it: the same one seen again does not undo a choice
        // made here since.
        if let policy = requests.policy, policy != WatchStoragePolicy.lastFromPhone(in: defaults) {
            policy.rememberAsFromPhone(in: defaults)
            storagePolicy = policy
        }
        // What the phone no longer asks for is forgotten on both lists.
        let stillRefused = refused.filter { wantedByPhone.contains($0.key) }
        if stillRefused.count != refused.count { refused = stillRefused }
        let stillDropped = dropped.intersection(wantedByPhone)
        if stillDropped != dropped { setDropped(stillDropped) }
        guard !isCarryingOut else { return }
        isCarryingOut = true
        defer { isCarryingOut = false }
        for id in requests.unwanted where downloads.record(for: id) != nil {
            log.record("Removed, asked by the phone: \(downloads.record(for: id)?.title ?? id)")
            removeDownload(bookID: id, askedByPhone: true)
        }
        guard case .signedIn = auth.state else { return }
        for book in requests.wanted where downloads.record(for: book.id) == nil && refused[book.id] == nil && !dropped.contains(book.id) {
            log.record("Asked for by the phone: \(book.title)")
            await download(bookID: book.id)
            if downloads.record(for: book.id) == nil {
                refused[book.id] = lastError ?? "Couldn't be downloaded"
            }
        }
    }

    /// Lets refused books be tried again: room was made or the limit
    /// changed.
    private func forgetRefusals() {
        if !refused.isEmpty { refused = [:] }
    }

    private func setDropped(_ ids: Set<String>) {
        dropped = ids
        defaults.set(Array(ids).sorted(), forKey: Self.droppedKey)
    }

    /// Takes finished books off the watch when the policy says to. A book
    /// loaded in the watch's player stays unless it has just played to
    /// its end (`includingLoaded`).
    ///
    /// Only a book that became finished while it was on the watch. One
    /// that was already finished when it was put here (sent from the
    /// phone to hear again, say) was put here on purpose and stays: the
    /// watch must have seen it here and unfinished before a finish
    /// counts. A book played to its end on the watch itself always does.
    public func removeFinished(_ finished: Set<String>, includingLoaded: Bool = false) {
        let records = downloads.records.values
        var seen = Set(defaults.stringArray(forKey: Self.seenUnfinishedKey) ?? []).intersection(records.map(\.id))
        if includingLoaded { seen.formUnion(finished) }
        let downloaded = records.filter { $0.status == .completed && seen.contains($0.id) }.map(\.id)
        // Noted after choosing: a book seen unfinished at this check can
        // be removed at a later one, once it has been finished.
        seen.formUnion(records.map(\.id).filter { !finished.contains($0) })
        defaults.set(Array(seen).sorted(), forKey: Self.seenUnfinishedKey)
        let loaded = includingLoaded ? nil : player.loadedItem?.id
        for id in storagePolicy.booksToRemove(finished: finished, downloaded: downloaded, loaded: loaded) {
            log.record("Removed, finished: \(downloads.record(for: id)?.title ?? id)")
            removeDownload(bookID: id)
        }
    }

    // MARK: Downloads

    public enum BookState: Equatable, Sendable {
        case notDownloaded
        /// 0 to 1.
        case downloading(progress: Double)
        case paused
        case failed(String)
        case downloaded
    }

    public func state(of bookID: String) -> BookState {
        guard let record = downloads.record(for: bookID) else { return .notDownloaded }
        switch record.status {
        case .completed: return .downloaded
        case .paused: return .paused
        case .failed: return .failed(record.lastError ?? "The download failed")
        default:
            let total = record.totalBytes ?? 0
            return .downloading(progress: total > 0 ? min(Double(record.downloadedBytes) / Double(total), 1) : 0)
        }
    }

    /// Downloads a shelf book to this watch. Needs the watch's own
    /// sign-in; the phone is not involved.
    public func download(bookID: String, allowsCellular: Bool = false) async {
        lastError = nil
        if let record = downloads.record(for: bookID), record.status == .paused || record.status == .failed {
            log.record("Download resumed: \(record.title)")
            transfers[bookID] = (Date(), 0)
            downloadManager.resume(id: bookID, allowsCellular: allowsCellular)
            return
        }
        guard downloads.record(for: bookID) == nil else { return }
        do {
            // The expanded form: the plain one leaves out the book's length
            // and size, and a book with no length never reports progress.
            let item = try await LibraryService(client: auth.client).item(id: bookID, expanded: true)
            let size = item.size ?? item.media.size ?? 0
            if size > 0, downloads.isLowStorage(forBytes: size) {
                lastError = "Not enough space on this watch"
                log.record("Download refused, low storage: \(item.title) needs \(Self.megabytes(size))")
                return
            }
            // Room is set aside here, with no wait between the check and
            // the note of it, so two downloads started together cannot
            // each see room that only one of them can have.
            let aside = reserved.filter { downloads.record(for: $0.key) == nil }.values.reduce(0, +)
            if storagePolicy.refuses(adding: size, used: storageReport.usedBytes + aside) {
                lastError = "Over this watch's limit of \(WatchStorageReport.limitName(storagePolicy.limitBytes)). Remove a book or raise the limit in Storage."
                log.record("Download refused, over the limit: \(item.title) needs \(Self.megabytes(size)), \(storageReport.summary) used")
                return
            }
            reserved[bookID] = size
            defer { reserved[bookID] = nil }
            log.record("Download started: \(item.title), \(size > 0 ? Self.megabytes(size) : "size unknown")")
            transfers[bookID] = (Date(), 0)
            try await downloadManager.startDownload(item: item, auth: auth, allowsCellular: allowsCellular)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            log.record("Download could not start: \(lastError ?? "")")
        }
    }

    /// - Parameter askedByPhone: false when the watch itself decided
    ///   (the listener removed it here, or it was finished): if the phone
    ///   had asked for the book, it is then not fetched again.
    public func removeDownload(bookID: String, askedByPhone: Bool = false) {
        if player.loadedItem?.id == bookID {
            player.pause()
            player.teardown()
        }
        downloadManager.remove(id: bookID)
        transfers[bookID] = nil
        if !askedByPhone, wantedByPhone.contains(bookID) { setDropped(dropped.union([bookID])) }
        // Room has been made: a book refused for want of it may fit now.
        forgetRefusals()
    }

    /// Call when the download store changes: writes transfer milestones
    /// to the log (each quarter, the finish with its average speed, a
    /// failure with its reason).
    public func downloadsChanged() {
        for (id, transfer) in transfers {
            guard let record = downloads.record(for: id) else { transfers[id] = nil; continue }
            let elapsed = max(Date().timeIntervalSince(transfer.started), 0.001)
            switch record.status {
            case .completed:
                let bytes = record.downloadedBytes
                log.record("Download finished: \(record.title), \(Self.megabytes(bytes)) in \(Int(elapsed)) s, \(String(format: "%.1f", Double(bytes) / 1_048_576 / elapsed)) MB/s")
                transfers[id] = nil
            case .failed:
                log.record("Download failed: \(record.title): \(record.lastError ?? "no reason given")")
                transfers[id] = nil
            default:
                guard let total = record.totalBytes, total > 0 else { continue }
                let quarter = Int(Double(record.downloadedBytes) / Double(total) * 4)
                if quarter > transfer.loggedQuarter, quarter < 4 {
                    transfers[id]?.loggedQuarter = quarter
                    log.record("Download \(quarter * 25)%: \(record.title), \(Int(elapsed)) s in")
                }
            }
        }
    }

    // MARK: Playback

    public func canPlay(bookID: String) -> Bool {
        downloads.isComplete(bookID)
    }

    /// Plays a downloaded book on this watch. Returns false, with
    /// `lastError` set, when it cannot: the book is not here, or the
    /// listener cancelled when asked where to play.
    @discardableResult
    public func play(bookID: String) async -> Bool {
        lastError = nil
        guard downloads.isComplete(bookID), let item = downloads.cachedItem(for: bookID) else {
            lastError = "This book isn't on the watch"
            return false
        }
        guard await AudioSession.activate() else {
            lastError = "No headphones connected"
            log.record("Playback not started: the audio session did not activate")
            return false
        }
        if player.loadedItem?.id != bookID { await player.load(item: item) }
        player.play()
        log.record("Playing \(item.title) at \(TimeFormat.clock(player.currentTime)) through \(Self.route())")
        return true
    }

    public func pause() {
        guard player.isPlaying else { return }
        player.pause()
        log.record("Paused at \(TimeFormat.clock(player.currentTime))")
    }

    /// Sends listening recorded on the watch to the server, when it can
    /// be reached. Safe to call often.
    public func syncListening() async {
        guard auth.hasStoredSession else { return }
        await player.uploadOfflineListening()
        await player.syncPendingProgress()
    }

    // MARK: Audio route

    private func observeAudioRoute() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { @Sendable [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            Task { @MainActor in
                guard let self, self.player.loadedItem != nil else { return }
                self.log.record("Audio route changed (\(Self.describe(reason))): now \(Self.route()); \(self.player.isPlaying ? "playing" : "not playing")")
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { @Sendable [weak self] note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in
                guard let self, self.player.loadedItem != nil else { return }
                self.log.record("Audio interruption \(began ? "began" : "ended")")
            }
        })
    }

    private static func route() -> String {
        let names = AudioSession.outputNames
        return names.isEmpty ? "no output" : names.joined(separator: ", ")
    }

    private static func describe(_ reason: AVAudioSession.RouteChangeReason?) -> String {
        switch reason {
        case .newDeviceAvailable: "new device"
        case .oldDeviceUnavailable: "device gone"
        case .categoryChange: "category change"
        case .override: "override"
        case .wakeFromSleep: "wake from sleep"
        case .noSuitableRouteForCategory: "no suitable route"
        case .routeConfigurationChange: "configuration change"
        default: "unknown"
        }
    }

    static func megabytes(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
