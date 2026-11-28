import Foundation
import Observation
import SwiftUI
import UIKit
import Network

/// Typed navigation destinations, shared by every tab's stack (and later
/// by deep links and App Intents).
enum Route: Hashable {
    case book(String)
    case series(String)
    case author(String)
    case narrator(String)
    case collection(String)
}

enum AppTab: Hashable {
    case home, library, search
}

/// The composition root: owns the stores and services and the actions
/// screens call. Views read the individual stores from the environment;
/// this model holds what spans them.
@Observable
@MainActor
final class AppModel {
    let auth: AuthStore
    let settings: SettingsStore
    let cache: LibraryCache
    let player: PlayerEngine
    let downloads: DownloadStore
    @ObservationIgnored let downloadManager: DownloadManager
    let history: PositionHistory
    let queue: UpNextQueue
    let bookmarks: BookmarkStore
    let sleepTimer: SleepTimer
    @ObservationIgnored let pending: PendingOperations
    @ObservationIgnored let journal: ProgressJournal
    @ObservationIgnored let nowPlaying: NowPlayingPublishing
    @ObservationIgnored let isDemo: Bool

    // MARK: UI state

    var selectedTab: AppTab = .home
    var homePath = NavigationPath()
    var libraryPath = NavigationPath()
    var searchPath = NavigationPath()
    var isPlayerPresented = false
    var isSettingsPresented = false
    /// Player Lock: on-screen and remote controls except play/pause are
    /// disabled until unlocked with a long press.
    var isPlayerLocked = false {
        didSet { applyRemotePolicy() }
    }
    /// A one-line message shown briefly (e.g. "Not downloaded").
    var toast: String?
    /// The book Up Next will start when the countdown ends.
    private(set) var upNextCountdown: (item: LibraryItem, deadline: Date)?
    /// Why the next book can't start (offline and not downloaded).
    private(set) var upNextMessage: String?
    /// Book ids whose automatic download was refused for lack of space.
    private(set) var lowStorageBlocked: Set<String> = []
    /// Download errors already shown once.
    @ObservationIgnored private var reportedDownloadFailures: Set<String> = []
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var nextInSeriesRequested: Set<String> = []
    @ObservationIgnored private static let lastItemKey = "player.lastItemID"
    /// The running model, for CarPlay and App Intents, which the system
    /// creates outside SwiftUI.
    static weak var current: AppModel?
    @ObservationIgnored private var didLaunch = false

    init(isDemo: Bool = DemoMode.isActive) {
        self.isDemo = isDemo
        PerfSignpost.beginLaunch()
        let keychain = isDemo ? Keychain(service: "tv.cruzjones.spokenshelf.demo") : Keychain()
        if isDemo, !DemoMode.keepsState { DemoMode.resetLocalState(keychain: keychain) }
        let auth = AuthStore(
            keychain: keychain,
            serverStore: ServerConfigStore(keychain: keychain),
            clientFactory: isDemo ? DemoMode.clientFactory : APIClient.default
        )
        let settings = SettingsStore(defaults: isDemo ? DemoMode.defaults : .standard)
        let database: LibraryDatabase
        do {
            database = try LibraryDatabase(url: LibraryDatabase.defaultURL(demo: isDemo))
        } catch {
            // A damaged store must not keep the app from opening: start a
            // fresh one; the next sync refills it.
            DiagnosticsLog.shared.record("Library database open failed, recreating: \(error)")
            try? FileManager.default.removeItem(at: LibraryDatabase.defaultURL(demo: isDemo))
            database = (try? LibraryDatabase(url: LibraryDatabase.defaultURL(demo: isDemo))) ?? (try! LibraryDatabase.temporary())
        }
        let progressStore = PlaybackProgressStore(directory: isDemo ? DemoMode.progressDirectory : PlaybackProgressStore.defaultDirectory())
        let cache = LibraryCache(database: database, localProgress: progressStore, defaults: isDemo ? DemoMode.defaults : .standard)
        let downloads = DownloadStore(directory: isDemo ? DemoMode.downloadsDirectory : DownloadStore.defaultDirectory())
        let demoSource: (@Sendable (URL) -> URL?)? = isDemo ? { @Sendable url in DemoServer.localFileURL(for: url) } : nil
        let manager = DownloadManager(
            store: downloads,
            identifier: isDemo ? DownloadManager.sessionIdentifier + ".demo" : DownloadManager.sessionIdentifier,
            localSourceProvider: demoSource
        )
        let engine = PlayerEngine(
            service: { LibraryService(client: auth.client) },
            tokenProvider: { auth.token },
            deviceID: DeviceID.current
        )
        let pending = PendingOperations(database: database)
        let history = PositionHistory(database: database)
        let journal = ProgressJournal(database: database)
        let sleepTimer = SleepTimer(shake: MotionShakeDetector())

        self.auth = auth
        self.settings = settings
        self.cache = cache
        self.player = engine
        self.downloads = downloads
        self.downloadManager = manager
        self.history = history
        self.queue = UpNextQueue(database: database)
        self.pending = pending
        self.journal = journal
        self.sleepTimer = sleepTimer
        self.nowPlaying = NowPlayingPublisherFactory.make()
        self.bookmarks = BookmarkStore(database: database, pending: pending, service: { nil })

        engine.progressStore = progressStore
        engine.downloadStore = downloads
        engine.journal = journal
        engine.history = history
        engine.speeds = SpeedStore(defaults: isDemo ? DemoMode.defaults : .standard)
        engine.sleepTimer = sleepTimer
        if isDemo { engine.localURLResolver = { @Sendable url in DemoServer.localFileURL(for: url) } }
        engine.attach(nowPlaying: nowPlaying)
        wire()
        AppModel.current = self
        PlaybackIntentRouter.handler = self
    }

    var service: LibraryService { LibraryService(client: auth.client) }

    /// Defaults for UI preferences: the demo keeps its own, reset each
    /// launch.
    var defaults: UserDefaults { isDemo ? DemoMode.defaults : .standard }

    private var isSignedIn: Bool {
        if case .signedIn = auth.state { return true }
        return false
    }

    // MARK: Wiring

    private func wire() {
        let headers: @MainActor () -> [String: String] = { [weak self] in self?.auth.serverStore.customHeaders ?? [:] }
        player.extraHeaders = headers
        downloadManager.extraHeaders = headers
        CoverImageCache.shared.extraHeaders = { [weak self] in self?.auth.serverStore.customHeaders ?? [:] }
        if isDemo { CoverImageCache.shared.session = DemoMode.urlSession }

        downloadManager.refreshToken = { [weak self] rejected in await self?.auth.recoverToken(rejected: rejected) }
        bookmarks.service = { [weak self] in
            guard let self, self.isSignedIn, !self.cache.isOffline else { return nil }
            return self.service
        }
        player.cachedChapters = { [weak self] id in self?.cache.details(for: id)?.chapters.nonEmpty }
        player.onStreamingLoad = { [weak self] item in self?.autoDownloadOnPlay(item) }
        player.onPositionSaved = { [weak self] id in
            self?.cache.refreshLocalProgress()
            self?.downloads.markPlayed(id: id)
            self?.publishWidgetSnapshot()
        }
        player.onBookFinished = { [weak self] item in self?.bookFinished(item) }
        player.onTick = { [weak self] in self?.checkNextInSeriesDownload() }
        sleepTimer.onExtended = { [weak self] in self?.showToast("Sleep timer extended") }
        settings.onChange = { [weak self] in self?.applySettings() }
        applySettings()
    }

    func applySettings() {
        player.skipBackInterval = Double(settings.skipBackInterval)
        player.skipForwardInterval = Double(settings.skipForwardInterval)
        player.smartRewindEnabled = settings.smartRewind
        player.rememberSpeedPerBook = settings.rememberSpeedPerBook
        player.defaultSpeed = Float(settings.defaultSpeed)
        sleepTimer.fadeEnabled = settings.sleepTimerFade
        sleepTimer.shakeEnabled = settings.shakeToExtend
        sleepTimer.setDefaultMinutes(settings.sleepTimerMinutes)
        applyRemotePolicy()
    }

    func applyRemotePolicy() {
        nowPlaying.apply(RemoteControlPolicy(
            scrubbing: settings.lockScreenScrubbing,
            buttons: settings.lockScreenButtons,
            headphonePresses: settings.headphonePresses,
            playPauseOnly: settings.limitLockScreenControls || isPlayerLocked,
            skipBack: Double(settings.skipBackInterval),
            skipForward: Double(settings.skipForwardInterval)
        ))
    }

    // MARK: Lifecycle

    /// Launch: nothing here touches the network before the first frame.
    /// The cache was read in `init`; the last book is restored paused.
    func launch() {
        guard !didLaunch else { return }
        didLaunch = true
        updateCoverBase()
        _ = downloads.sweepOrphans()
        restoreLastBook()
        removeFinishedDownloads()
        preloadCovers()
        DiagnosticsLog.shared.startMetricKit()
    }

    /// After sign-in is known: sync, flush queued changes, upload offline
    /// listening.
    /// For an intent or CarPlay that starts the app with no window: do what
    /// the first frame would have done.
    func launchIfNeeded() async {
        launch()
        if auth.state == .loading { await auth.restore() }
    }

    func didSignIn() async {
        updateCoverBase()
        startNetworkMonitor()
        await resolveServerAddress()
        await syncNow()
    }

    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var lastPathStatus: NWPath.Status?

    /// On each network change: re-pick the server address, and sync when
    /// the connection comes back.
    private func startNetworkMonitor() {
        guard pathMonitor == nil, !isDemo else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { @Sendable [weak self] path in
            let status = path.status
            Task { @MainActor in self?.networkChanged(status) }
        }
        monitor.start(queue: DispatchQueue(label: "spokenshelf.network"))
        pathMonitor = monitor
    }

    private func networkChanged(_ status: NWPath.Status) {
        defer { lastPathStatus = status }
        guard lastPathStatus != nil, isSignedIn else { return }
        Task {
            await resolveServerAddress()
            if status == .satisfied { await syncNow() } else { cache.noteConnectivity(online: false) }
        }
    }

    func willEnterForeground() async {
        guard isSignedIn else { return }
        removeFinishedDownloads()
        await syncNow()
    }

    func syncNow() async {
        guard isSignedIn else { return }
        let svc = service
        await pending.flush { op in try await BookmarkStore.perform(op, service: svc) }
        await cache.refresh(service: svc)
        preloadCovers()
        guard !cache.isOffline else { return }
        if let me = try? await svc.me() {
            bookmarks.replace(with: me.bookmarks ?? [])
            // Only with nothing queued: a removal still waiting to be sent
            // is not in the server's list yet.
            if pending.count == 0, let hidden = me.seriesHideFromContinueListening { cache.setHiddenSeries(Set(hidden)) }
        }
        await player.syncPendingProgress()
        cache.refreshLocalProgress()
        removeFinishedDownloads()
    }

    private func restoreLastBook() {
        let defaults = isDemo ? DemoMode.defaults : UserDefaults.standard
        guard let id = defaults.string(forKey: Self.lastItemKey),
              let item = cache.book(id: id) ?? downloads.cachedItem(for: id) else { return }
        player.restore(item: item, chapters: cache.details(for: id)?.chapters ?? [])
    }

    private func rememberLoaded(_ item: LibraryItem) {
        (isDemo ? DemoMode.defaults : UserDefaults.standard).set(item.id, forKey: Self.lastItemKey)
    }

    func signOut() {
        player.teardown()
        (isDemo ? DemoMode.defaults : UserDefaults.standard).removeObject(forKey: Self.lastItemKey)
        cache.eraseAll()
        queue.removeAll()
        history.eraseAll()
        isPlayerPresented = false
        isSettingsPresented = false
        homePath = NavigationPath()
        libraryPath = NavigationPath()
        searchPath = NavigationPath()
        auth.signOut()
    }

    // MARK: Playback actions

    /// Whether a book can be played right now: downloaded, or online.
    func isPlayable(_ item: LibraryItem) -> Bool {
        downloads.isComplete(item.id) || !cache.isOffline
    }

    /// Starts a book (or resumes the loaded one) without opening the
    /// player.
    func play(_ item: LibraryItem, at position: Double? = nil, cause: SeekCause = .chapter) {
        guard isPlayable(item) else {
            showToast("Not downloaded — available when you're back online")
            return
        }
        PerfSignpost.beginResume()
        cancelUpNextCountdown()
        rememberLoaded(item)
        if player.loadedItem?.id == item.id, player.state != .idle, !isFailed {
            if let position { player.seek(to: position, cause: cause) }
            if !player.isPlaying { startPlayback() }
            return
        }
        Task {
            await player.load(item: item)
            guard player.loadedItem?.id == item.id, player.state == .ready else {
                if let error = player.lastError { showToast(error) }
                return
            }
            if let position { player.seek(to: position, cause: cause) }
            startPlayback()
        }
    }

    private var isFailed: Bool {
        if case .failed = player.state { return true }
        return false
    }

    private func startPlayback() {
        sleepTimer.armIfInWindow(
            enabled: settings.autoSleepTimer, startMinute: settings.autoSleepStart,
            endMinute: settings.autoSleepEnd, defaultMinutes: settings.sleepTimerMinutes
        )
        player.play()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func togglePlayPause() {
        if player.isPlaying {
            player.pause()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else if let item = player.loadedItem {
            play(item)
        }
    }

    func openPlayer(_ item: LibraryItem? = nil) {
        if let item, player.loadedItem?.id != item.id { play(item) }
        isPlayerPresented = true
    }

    func show(_ route: Route) {
        switch selectedTab {
        case .home: homePath.append(route)
        case .library: libraryPath.append(route)
        case .search: searchPath.append(route)
        }
    }

    /// From the player's "Go to Book": close the player and open detail.
    func goToBook(_ id: String) {
        isPlayerPresented = false
        show(.book(id))
    }

    // MARK: Up Next

    private func bookFinished(_ item: LibraryItem) {
        cache.applyProgressEdit(itemID: item.id) {
            $0.isFinished = true
            $0.progress = 1
            $0.currentTime = item.duration
            $0.lastUpdate = PlaybackProgressStore.nowMillis()
        }
        removeFinishedDownloads()
        // A sleep timer that ended playback means the listener is asleep.
        guard !sleepTimer.endedPlaybackRecently(within: 10) else { return }
        guard let next = nextBook(after: item) else { return }
        guard isPlayable(next) else {
            upNextMessage = "Up next: \(next.title) isn't downloaded. It will play when you're back online."
            return
        }
        upNextCountdown = (next, Date().addingTimeInterval(10))
        countdownTask?.cancel()
        countdownTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, !Task.isCancelled, self.upNextCountdown?.item.id == next.id else { return }
            self.upNextCountdown = nil
            if self.queue.itemIDs.first == next.id { _ = self.queue.popFirst() }
            self.play(next, cause: .queue)
        }
    }

    /// Up Next first; otherwise the next book in the series, when that
    /// setting is on.
    func nextBook(after item: LibraryItem) -> LibraryItem? {
        if let id = queue.itemIDs.first(where: { $0 != item.id }), let next = cache.book(id: id) {
            return next
        }
        guard settings.continueToNextInSeries else { return nil }
        return nextInSeries(after: item)
    }

    func nextInSeries(after item: LibraryItem) -> LibraryItem? {
        for entry in cache.series where entry.books.contains(where: { $0.bookID == item.id }) {
            guard let index = entry.books.firstIndex(where: { $0.bookID == item.id }) else { continue }
            for candidate in entry.books.dropFirst(index + 1) {
                if let book = cache.book(id: candidate.bookID), cache.progress(for: book.id)?.isFinished != true {
                    return book
                }
            }
        }
        return nil
    }

    func cancelUpNextCountdown() {
        countdownTask?.cancel()
        upNextCountdown = nil
        upNextMessage = nil
    }

    func playUpNextNow() {
        guard let next = upNextCountdown?.item else { return }
        cancelUpNextCountdown()
        if queue.itemIDs.first == next.id { _ = queue.popFirst() }
        play(next, cause: .queue)
    }

    // MARK: Library actions

    func markFinished(_ item: LibraryItem, _ finished: Bool) {
        let now = PlaybackProgressStore.nowMillis()
        cache.applyProgressEdit(itemID: item.id) {
            $0.isFinished = finished
            $0.progress = finished ? 1 : 0
            $0.currentTime = finished ? item.duration : 0
            $0.lastUpdate = now
            $0.finishedAt = finished ? now : nil
        }
        player.progressStore.save(itemId: item.id, duration: item.duration, currentTime: finished ? item.duration : 0,
                                  isFinished: finished, pendingSync: false, updatedAt: now)
        if player.loadedItem?.id == item.id, !finished, !player.isPlaying { player.seek(to: 0, cause: .reload) }
        cache.refreshLocalProgress()
        send(.progress(itemID: item.id, update: ProgressPatch(
            duration: item.duration > 0 ? item.duration : nil,
            currentTime: finished ? item.duration : 0, progress: finished ? 1 : 0, isFinished: finished
        )))
        if finished { removeFinishedDownloads() }
    }

    func removeFromContinue(_ item: LibraryItem) {
        cache.applyProgressEdit(itemID: item.id) { $0.hideFromContinueListening = true }
        send(.progress(itemID: item.id, update: ProgressPatch(hideFromContinueListening: true)))
    }

    /// Takes the series this book stands for off Home's Continue Series
    /// shelf. It comes back when a book in the series is played again.
    func removeFromContinueSeries(_ item: LibraryItem) {
        let shown = HomeSections(cache: cache, downloads: downloads, queue: queue, loadedID: player.loadedItem?.id)
        guard let seriesID = shown.continueSeriesIDs[item.id] else { return }
        cache.hideSeries(seriesID)
        send(.hideSeries(itemID: seriesID))
    }

    private func send(_ op: PendingOperation) {
        guard isSignedIn, !cache.isOffline, pending.count == 0 else { return pending.enqueue(op) }
        let svc = service
        let pending = pending
        Task {
            do {
                try await BookmarkStore.perform(op, service: svc)
            } catch APIError.http(let status, _) where (400..<500).contains(status) && ![401, 408, 429].contains(status) {
                DiagnosticsLog.shared.record("\(op.kind) rejected: HTTP \(status)")
            } catch {
                pending.enqueue(op)
            }
        }
    }

    // MARK: Downloads

    func download(_ item: LibraryItem, automatic: Bool = false) {
        let size = item.size ?? item.media.size ?? 0
        if automatic, size > 0, downloads.isLowStorage(forBytes: size) {
            lowStorageBlocked.insert(item.id)
            return
        }
        lowStorageBlocked.remove(item.id)
        reportedDownloadFailures.remove(item.id)
        if let record = downloads.record(for: item.id), record.status == .paused || record.status == .failed {
            // Paused or failed: carry on from what is already on disk.
            downloadManager.resume(id: item.id, allowsCellular: settings.downloadOverCellular)
            return
        }
        let manager = downloadManager
        let auth = auth
        let cellular = settings.downloadOverCellular
        Task {
            do {
                try await manager.startDownload(item: item, auth: auth, allowsCellular: cellular)
            } catch {
                DiagnosticsLog.shared.record("Download start failed: \(error.localizedDescription)")
                if !automatic { showToast("Couldn't start the download") }
            }
        }
    }

    func removeDownload(_ item: LibraryItem) {
        // The book playing from its files keeps them until it is paused.
        if player.loadedItem?.id == item.id, player.isPlaying, !player.isStreaming {
            return showToast("Pause the book before removing its download")
        }
        downloadManager.remove(id: item.id)
    }

    func pauseDownload(_ item: LibraryItem) {
        downloadManager.pause(id: item.id)
    }

    /// "Download books when I start them": a book that starts streaming is
    /// saved for offline use, on Wi-Fi unless cellular is allowed.
    private func autoDownloadOnPlay(_ item: LibraryItem) {
        // "When I Start a Book" should not wait for the first player tick.
        checkNextInSeriesDownload()
        guard settings.autoDownload, downloads.record(for: item.id) == nil else { return }
        download(item, automatic: true)
    }

    /// "Also download the next book in the series", once the current book
    /// passes 80%.
    /// "Download the Next in Series": asked once per book, when playback
    /// reaches the point the setting names (the start, half or 80%).
    /// Checked on every player tick, so a change to the setting takes
    /// effect in the book that is playing.
    func checkNextInSeriesDownload() {
        guard let item = player.loadedItem, settings.nextInSeriesDownload.isDue(progress: player.progress),
              !nextInSeriesRequested.contains(item.id) else { return }
        nextInSeriesRequested.insert(item.id)
        guard let next = nextInSeries(after: item), downloads.record(for: next.id) == nil else { return }
        download(next, automatic: true)
    }

    /// Called when the download store changes: switch the player onto a
    /// finished download, and report a failure once.
    func downloadsChanged() {
        player.switchToDownloadedFilesIfAvailable()
        for record in downloads.records.values where record.status == .failed && !reportedDownloadFailures.contains(record.id) {
            reportedDownloadFailures.insert(record.id)
            if record.id == player.loadedItem?.id { showToast("Download failed. Retry from the book's page.") }
        }
    }

    /// Removes downloads of finished books after the configured delay,
    /// never the loaded book.
    func removeFinishedDownloads() {
        var finished: [String: Date] = [:]
        for (id, p) in cache.progress where p.isFinished {
            finished[id] = Date(timeIntervalSince1970: Double(p.finishedAt ?? p.lastUpdate ?? 0) / 1000)
        }
        DownloadCleanup(store: downloads, policy: settings.removeFinished)
            .sweep(finishedAt: finished, loadedItemID: player.loadedItem?.id)
    }

    func finishedDownloadTimes() -> [String: Date] {
        var finished: [String: Date] = [:]
        for (id, p) in cache.progress where p.isFinished {
            finished[id] = Date(timeIntervalSince1970: Double(p.finishedAt ?? p.lastUpdate ?? 0) / 1000)
        }
        return finished
    }

    // MARK: Server address

    @ObservationIgnored private let addressResolver = ServerAddressResolver()

    /// Uses the local address when it answers as the same server, else the
    /// primary. Silent; a downloaded book keeps playing either way.
    func resolveServerAddress() async {
        guard !isDemo, case .signedIn(let user) = auth.state, user.id != "offline" else { return }
        let config = auth.serverStore.config
        guard let local = config.localBaseURL else {
            auth.serverStore.setUseLocal(false)
            return updateCoverBase()
        }
        let answers = await addressResolver.localAddressAnswers(local, token: auth.token, userID: user.id, headers: config.customHeaders)
        auth.serverStore.setUseLocal(answers)
        updateCoverBase()
    }

    /// Starts loading the covers Home and the top of the Library will
    /// show, in the Library's saved order. Called at launch (from the
    /// cache, before any sync) and after each sync brings new books.
    func preloadCovers() {
        guard LibraryService.coverBase != nil, !cache.books.isEmpty else { return }
        let options = LibraryOptions.load(libraryID: cache.selectedLibraryID, defaults: defaults)
        let library = options.scope == .books
            ? LibraryQuery.books(cache.books, sort: options.sort, filter: options.filter, progress: cache.progress,
                                 isDownloaded: { self.downloads.isComplete($0) })
            : []
        let home = HomeSections(cache: cache, downloads: downloads, queue: queue, loadedID: player.loadedItem?.id,
                                hidesFinished: !settings.homeShowsFinished)
        CoverImageCache.shared.preload(CoverPreloader.requests(
            now: home.now, shelves: [home.upNext, home.continueListening, home.continueSeries, home.recentlyAdded],
            library: library, libraryIsGrid: options.grid,
            gridWidth: CoverPreloader.gridCellWidth(), scale: CoverPreloader.screenScale))
    }

    func updateCoverBase() {
        LibraryService.coverBase = auth.serverStore.config.baseURL
    }

    // MARK: Toast

    func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }
}
