import Foundation
import Observation
import ShelfCore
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
    /// Every saved account's library, side by side.
    case allAccounts
    /// Every bookmark in the library.
    case bookmarks
    /// The books downloaded to this device.
    case downloaded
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
    /// Download on play, next in series, the low-storage block and the
    /// removal of finished books.
    let automaticDownloads: AutomaticDownloads
    let history: PositionHistory
    let queue: UpNextQueue
    let bookmarks: BookmarkStore
    let bookLists: BookLists
    let sleepTimer: SleepTimer
    @ObservationIgnored let outbox: Outbox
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
    /// The book being added to a playlist, while that sheet is up.
    var addingToList: LibraryItem?
    /// Bumped to ask the Search tab to put the cursor in its field.
    private(set) var searchFocusRequests = 0
    /// The book Up Next will start when the countdown ends.
    private(set) var upNextCountdown: (item: LibraryItem, deadline: Date)?
    /// Why the next book can't start (offline and not downloaded).
    private(set) var upNextMessage: String?
    /// Book ids whose automatic download was refused for lack of space.
    var lowStorageBlocked: Set<String> { automaticDownloads.blockedByLowStorage }
    /// Download errors already shown once.
    @ObservationIgnored private var reportedDownloadFailures: Set<String> = []
    @ObservationIgnored private var watchBridge: WatchBridge?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private static let lastItemKey = "player.lastItemID"
    /// The running model, for CarPlay and App Intents, which the system
    /// creates outside SwiftUI.
    static weak var current: AppModel?
    @ObservationIgnored private var didLaunch = false

    /// The account this model is built around.
    @ObservationIgnored let environment: AccountEnvironment

    convenience init(isDemo: Bool) {
        self.init(environment: isDemo ? .demo : .live())
    }

    init(environment: AccountEnvironment = DemoMode.isActive ? .demo : .live()) {
        self.environment = environment
        self.isDemo = environment.isDemo
        PerfSignpost.beginLaunch()
        let keychain = environment.keychain
        if environment.isDemo, !DemoMode.keepsState { DemoMode.resetLocalState(keychain: keychain) }
        let auth = AuthStore(
            keychain: keychain,
            serverStore: ServerConfigStore(keychain: keychain),
            clientFactory: environment.clientFactory
        )
        let settings = SettingsStore(defaults: environment.settingsDefaults)
        let database: LibraryDatabase
        do {
            database = try LibraryDatabase(url: environment.databaseURL)
        } catch {
            // A damaged store must not keep the app from opening: start a
            // fresh one; the next sync refills it.
            DiagnosticsLog.shared.record("Library database open failed, recreating: \(error)")
            try? FileManager.default.removeItem(at: environment.databaseURL)
            database = (try? LibraryDatabase(url: environment.databaseURL)) ?? (try! LibraryDatabase.temporary())
        }
        let progressStore = PlaybackProgressStore(directory: environment.progressDirectory)
        let cache = LibraryCache(database: database, localProgress: progressStore, defaults: environment.defaults)
        let downloads = DownloadStore(directory: environment.downloadsDirectory)
        let manager = DownloadManager(
            store: downloads,
            identifier: environment.downloadSessionIdentifier,
            localSourceProvider: environment.localMedia
        )
        manager.prefetchCover = { url in Task { _ = await CoverImageCache.shared.load(url) } }
        let engine = PlayerEngine(
            service: { LibraryService(client: auth.client) },
            tokenProvider: { auth.token },
            deviceID: DeviceID.current,
            lifecycle: .iPhone
        )
        let outbox = Outbox(queue: PendingOperations(database: database))
        let history = PositionHistory(database: database)
        let journal = ProgressJournal(database: database)
        let sleepTimer = SleepTimer(shake: MotionShakeDetector())

        self.auth = auth
        self.settings = settings
        self.cache = cache
        self.player = engine
        self.downloads = downloads
        self.downloadManager = manager
        self.automaticDownloads = AutomaticDownloads(store: downloads, cache: cache)
        self.history = history
        self.queue = UpNextQueue(database: database)
        self.outbox = outbox
        self.journal = journal
        self.sleepTimer = sleepTimer
        self.nowPlaying = NowPlayingPublisherFactory.make()
        self.bookmarks = BookmarkStore(database: database, outbox: outbox)
        self.bookLists = BookLists(database: database, outbox: outbox)
        // Known offline too, from the last time the server said.
        self.bookLists.canEditCollections = environment.defaults.bool(forKey: Self.canEditCollectionsKey)

        engine.progressStore = progressStore
        engine.downloadStore = downloads
        engine.journal = journal
        engine.history = history
        engine.speeds = SpeedStore(defaults: environment.defaults)
        engine.sleepTimer = sleepTimer
        engine.sleepChimeURL = Bundle.main.url(forResource: "sleep-chime", withExtension: "m4a")
        if let localMedia = environment.localMedia { engine.localURLResolver = localMedia }
        engine.attach(nowPlaying: nowPlaying)
        wire()
        AppModel.current = self
        PlaybackIntentRouter.handler = self
    }

    var service: LibraryService { LibraryService(client: auth.client) }

    /// Settings kept in step across the listener's devices through
    /// iCloud. Nil in the demo, which has no settings of its own to keep.
    @ObservationIgnored private(set) lazy var settingsSync: SettingsSync? = {
        guard !isDemo else { return nil }
        let sync = SettingsSync(
            defaults: environment.settingsDefaults, cloud: UbiquitousCloudStore(),
            keys: SettingsStore.syncedKeys + [SpeedStore.speedKey, SpeedStore.boostKey, "bookmarks.sort"],
            prefixes: ["library.options."]
        )
        sync.onPulled = { [weak self] _ in
            self?.settings.reload()
            self?.player.speeds?.reload()
        }
        return sync
    }()

    /// Whether books are in Spotlight: off until asked for.
    @ObservationIgnored private(set) lazy var systemSearch = SystemSearch(defaults: defaults)

    /// Changes pushed by the server while the app is open.
    @ObservationIgnored private(set) lazy var liveUpdates = LiveUpdates(model: self)

    /// Durations as the listener will hear them, by the setting: the
    /// player's rate for the loaded book, the remembered speed for another.
    @ObservationIgnored private(set) lazy var listeningTime = ListeningTime(
        isOn: { [settings] in settings.speedAdjustedTime },
        speed: { [weak self] itemID in
            guard let self else { return 1 }
            if let itemID, itemID == self.player.loadedItem?.id { return self.player.rate }
            if self.settings.rememberSpeedPerBook, let itemID, let remembered = self.player.speeds?.speed(for: itemID) { return remembered }
            return Float(self.settings.defaultSpeed)
        }
    )

    /// Defaults for UI preferences: the demo keeps its own, reset each
    /// launch.
    var defaults: UserDefaults { environment.defaults }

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
        if let session = environment.coverSession { CoverImageCache.shared.session = session }

        downloadManager.refreshToken = { [weak self] rejected in await self?.auth.recoverToken(rejected: rejected) }
        // One rule for when the server can be reached, for every change
        // the listener makes.
        outbox.transport = { [weak self] in
            guard let self, self.isSignedIn else { return nil }
            return LibraryServiceTransport(service: self.service, database: self.cache.database)
        }
        outbox.believesOffline = { [weak self] in self?.cache.isOffline ?? true }
        player.cachedChapters = { [weak self] id in self?.cache.details(for: id)?.chapters.nonEmpty }
        player.onStreamingLoad = { [weak self] item in self?.autoDownloadOnPlay(item) }
        player.onPositionSaved = { [weak self] id in
            self?.cache.refreshLocalProgress()
            self?.downloads.markPlayed(id: id)
            self?.publishWidgetSnapshot()
        }
        player.onBookFinished = { [weak self] item in self?.bookFinished(item) }
        player.onTick = { [weak self] in self?.checkNextInSeriesDownload() }
        automaticDownloads.start = { [weak self] item in self?.beginDownload(item, automatic: true) }
        sleepTimer.onExtended = { [weak self] in
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            self?.showToast("Sleep timer extended")
        }
        settings.onChange = { [weak self] in
            self?.applySettings()
            // The widget's time left follows the time setting.
            self?.publishWidgetSnapshot()
        }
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
        sleepTimer.chimeEnabled = settings.sleepChime
        sleepTimer.rewindAfterSleep = TimeInterval(settings.sleepRewind)
        sleepTimer.setDefaultMinutes(settings.sleepTimerMinutes)
        automaticDownloads.rules = .init(
            onPlay: settings.autoDownload,
            nextInSeries: settings.nextInSeriesDownload,
            removeFinished: settings.removeFinished
        )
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
        MetricKitReporter.shared.start()
        startWatchBridge()
    }

    /// The Apple Watch app's link to this phone, when the device can pair
    /// with a watch at all.
    private func startWatchBridge() {
        // The unit tests build app models of their own; none of them should
        // take over the simulator's real session with a watch.
        guard watchBridge == nil, !SpokenShelfApp.isHostingUnitTests,
              let transport = WatchConnectivityTransport.makeIfSupported() else { return }
        let bridge = WatchBridge(model: self, link: PhoneSideLink(transport: transport))
        watchBridge = bridge
        bridge.start()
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
        // Only now, with the first sync done: never on the way to the
        // first frame.
        liveUpdates.start()
        settingsSync?.start()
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
        liveUpdates.start()
    }

    /// The app left the foreground: no socket is kept open behind it.
    func didEnterBackground() {
        player.saveNow()
        liveUpdates.stop()
    }

    func syncNow() async {
        guard isSignedIn else { return }
        let svc = service
        await outbox.flush()
        await cache.refresh(service: svc)
        preloadCovers()
        guard !cache.isOffline else { return }
        if let me = try? await svc.me() { apply(user: me) }
        await player.syncPendingProgress()
        cache.refreshLocalProgress()
        bookLists.refresh()
        systemSearch.update(books: cache.books)
        removeFinishedDownloads()
    }

    /// "user · server" for the signed-in account, as the list of accounts
    /// shows it; nil while signed out.
    var accountLabel: String? {
        guard case .signedIn(let user) = auth.state, user.id != "offline" else { return nil }
        // With the port when there is one: two servers on one host are
        // two different accounts.
        let url = auth.serverStore.config.primaryURL
        let host = url?.host().map { name in url?.port.map { "\(name):\($0)" } ?? name } ?? auth.serverStore.config.url
        return host.isEmpty ? user.username : "\(user.username) · \(host)"
    }

    /// Another account is about to take this one's place on screen: save
    /// where playback is and let go of what only one model may hold.
    func prepareToBeReplaced() {
        liveUpdates.stop()
        player.saveNow()
        player.teardown()
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    /// The user as the server has them: bookmarks and the series hidden
    /// from Continue Series. Called by a sync and by a pushed change.
    func apply(user me: MeResponse) {
        bookmarks.replace(with: me.bookmarks ?? [])
        // Only with nothing queued: a removal still waiting to be sent
        // is not in the server's list yet.
        if outbox.waitingCount == 0, let hidden = me.seriesHideFromContinueListening { cache.setHiddenSeries(Set(hidden)) }
        if let mayEdit = me.permissions?.update {
            bookLists.canEditCollections = mayEdit
            defaults.set(mayEdit, forKey: Self.canEditCollectionsKey)
        }
    }

    private static let canEditCollectionsKey = "account.canEditCollections"

    // MARK: Lists

    /// The books of a list this device has and that are not finished, in
    /// the list's order.
    private func unfinishedBooks(of list: BookList) -> [LibraryItem] {
        list.bookIDs.compactMap(knownBook).filter { cache.progress(for: $0.id)?.isFinished != true }
    }

    /// Plays a list: its first unfinished book now, the rest next in Up
    /// Next, in order. Up Next already carries on from one book to the
    /// next, so a list needs no queue of its own.
    func play(list: BookList) {
        let books = unfinishedBooks(of: list)
        guard let first = books.first else {
            showToast("Every book in this list is finished")
            return
        }
        for book in books.dropFirst().reversed() { queue.playNext(book.id) }
        queue.remove(first.id)
        play(first)
    }

    func addToUpNext(list: BookList) {
        let books = unfinishedBooks(of: list).filter { $0.id != player.loadedItem?.id }
        for book in books { queue.append(book.id) }
        showToast(books.isEmpty ? "Nothing to add" : (books.count == 1 ? "1 book added to Up Next" : "\(books.count) books added to Up Next"))
    }

    func download(list: BookList) {
        for book in list.bookIDs.compactMap(knownBook) where downloads.record(for: book.id) == nil { download(book) }
    }

    private func restoreLastBook() {
        guard let id = defaults.string(forKey: Self.lastItemKey),
              let item = cache.book(id: id) ?? downloads.cachedItem(for: id) else { return }
        player.restore(item: item, chapters: cache.details(for: id)?.chapters ?? [])
    }

    private func rememberLoaded(_ item: LibraryItem) {
        defaults.set(item.id, forKey: Self.lastItemKey)
    }

    func signOut() {
        liveUpdates.stop()
        player.teardown()
        defaults.removeObject(forKey: Self.lastItemKey)
        cache.eraseAll()
        queue.removeAll()
        history.eraseAll()
        isPlayerPresented = false
        isSettingsPresented = false
        homePath = NavigationPath()
        libraryPath = NavigationPath()
        searchPath = NavigationPath()
        auth.signOut()
        systemSearch.forget()
        bookLists.canEditCollections = false
        defaults.removeObject(forKey: Self.canEditCollectionsKey)
        bookLists.refresh()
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

    // MARK: Bookmarks

    /// Bookmarks the position of the loaded book, noted with the chapter
    /// and the time unless a note is given. The one way to add a bookmark:
    /// the player, CarPlay and Shortcuts all call it. A second already
    /// bookmarked keeps its note unless a new one is given: the server
    /// holds one bookmark per second, and adding must never cost a note
    /// someone wrote.
    @discardableResult
    func addBookmarkHere(note: String? = nil) -> Bool {
        guard let item = player.loadedItem else { return false }
        let time = player.currentTime
        let given = note.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if given == nil, bookmarks.bookmarks(for: item.id).contains(where: { $0.time == BookmarkStore.key(time) }) {
            showToast("Already bookmarked here")
            return true
        }
        let automatic = [player.currentChapter?.title, TimeFormat.clock(time)].compactMap { $0 }.joined(separator: " · ")
        Task {
            await bookmarks.add(itemID: item.id, time: time, title: given ?? automatic)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast("Bookmark added")
        }
        return true
    }

    /// Bookmarks whose passage is being transcribed now (`Bookmark.id`).
    private(set) var transcribing: Set<String> = []

    /// Whether this device can turn audio into text at all.
    var canTranscribe: Bool { Self.usesScriptedSpeech || SystemSpeechEngine.isAvailable }

    /// UI tests run where there is no speech model (the simulator has
    /// none): `-scriptedSpeech` swaps in a recogniser that always hears
    /// the same sentence. Debug builds only.
    private static var usesScriptedSpeech: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-scriptedSpeech")
        #else
        false
        #endif
    }

    @ObservationIgnored private(set) lazy var transcriber = PassageTranscriber(
        tracks: { [weak self] itemID in await self?.downloadedTracks(of: itemID) },
        language: { [weak self] itemID in await self?.knownBook(id: itemID)?.media.metadata.language },
        engine: Self.usesScriptedSpeech ? ScriptedSpeechEngine() : SystemSpeechEngine()
    )

    /// A downloaded book's files as the transcriber wants them.
    private func downloadedTracks(of itemID: String) -> [PassageTranscriber.Track]? {
        downloads.localTracks(for: itemID)?.map { PassageTranscriber.Track(url: $0.url, startOffset: $0.startOffset, duration: $0.duration) }
    }

    /// Whether a bookmark's passage can be transcribed now: only from a
    /// book whose audio is on this device.
    func canTranscribeNow(_ bookmark: Bookmark) -> Bool { downloads.isComplete(bookmark.libraryItemId) }

    /// Puts the words spoken around a bookmark into its note. Says in
    /// plain words when it cannot.
    func transcribe(_ bookmark: Bookmark) {
        guard !transcribing.contains(bookmark.id) else { return }
        transcribing.insert(bookmark.id)
        Task {
            defer { transcribing.remove(bookmark.id) }
            do {
                let text = try await transcriber.transcribe(itemID: bookmark.libraryItemId, around: bookmark.time)
                // The note as it is now: it may have been edited meanwhile.
                guard let current = bookmarks.bookmarks(for: bookmark.libraryItemId).first(where: { $0.time == bookmark.time }) else { return }
                let automatic = current.displayTitle != current.title || current.title.isEmpty
                await bookmarks.rename(current, to: BookmarkNote.adding(transcript: text, to: current.title, automatic: automatic))
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch let failure as TranscriptionFailure {
                showToast(failure.message)
            } catch {
                showToast("That passage couldn't be transcribed.")
            }
        }
    }

    /// A book this device can show and play: in the library on screen, or
    /// downloaded.
    func knownBook(id: String) -> LibraryItem? {
        cache.book(id: id) ?? downloads.cachedItem(for: id)
    }

    /// Plays a book from one of its bookmarks, wherever the bookmark was
    /// listed. False, saying why, when the bookmark has since been deleted
    /// or its book is not one this device has.
    @discardableResult
    func play(bookmark: Bookmark) -> Bool {
        guard bookmarks.bookmarks(for: bookmark.libraryItemId).contains(where: { $0.time == bookmark.time }) else {
            showToast("That bookmark was removed")
            return false
        }
        guard let item = knownBook(id: bookmark.libraryItemId) else {
            showToast("That book is no longer in your library")
            return false
        }
        play(item, at: bookmark.time, cause: .bookmark)
        return true
    }

    /// Opens the Search tab with the field ready to type in.
    func showSearch() {
        isPlayerPresented = false
        searchPath = NavigationPath()
        selectedTab = .search
        searchFocusRequests += 1
    }

    /// Opens the books downloaded to this device, in the Library tab.
    func showDownloads() {
        isPlayerPresented = false
        selectedTab = .library
        libraryPath = NavigationPath([Route.downloaded])
    }

    /// Opens every account's library side by side, in the Library tab.
    func showAllAccounts() {
        isPlayerPresented = false
        isSettingsPresented = false
        selectedTab = .library
        libraryPath = NavigationPath([Route.allAccounts])
    }

    /// Opens the list of every bookmark, in the Library tab (Home Screen
    /// quick actions and deep links).
    func showBookmarks() {
        isPlayerPresented = false
        selectedTab = .library
        libraryPath = NavigationPath([Route.bookmarks])
    }

    /// From the player's "Go to Book": close the player and open detail.
    func goToBook(_ id: String) {
        isPlayerPresented = false
        show(.book(id))
    }

    /// What Home shows now, by the listener's settings. Home, CarPlay,
    /// Siri suggestions and cover preloading all ask here, so they agree.
    func homeSections() -> HomeSections {
        HomeSections(cache: cache, downloads: downloads, queue: queue, loadedID: player.loadedItem?.id,
                     hidesFinished: !settings.homeShowsFinished)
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

    /// The first series that has something after this book decides.
    func nextInSeries(after item: LibraryItem) -> LibraryItem? {
        cache.nextInSeries(after: item.id)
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
        outbox.submit(.progress(itemID: item.id, update: ProgressPatch(
            duration: item.duration > 0 ? item.duration : nil,
            currentTime: finished ? item.duration : 0, progress: finished ? 1 : 0, isFinished: finished
        )))
        if finished { removeFinishedDownloads() }
    }

    func removeFromContinue(_ item: LibraryItem) {
        cache.applyProgressEdit(itemID: item.id) { $0.hideFromContinueListening = true }
        outbox.submit(.progress(itemID: item.id, update: ProgressPatch(hideFromContinueListening: true)))
    }

    /// Takes the series this book stands for off Home's Continue Series
    /// shelf. It comes back when a book in the series is played again.
    func removeFromContinueSeries(_ item: LibraryItem) {
        guard let seriesID = homeSections().continueSeriesIDs[item.id] else { return }
        cache.hideSeries(seriesID)
        outbox.submit(.hideSeries(itemID: seriesID))
    }

    // MARK: Downloads

    func download(_ item: LibraryItem, automatic: Bool = false) {
        if automatic { return automaticDownloads.request(item) }
        automaticDownloads.listenerRequested(item.id)
        beginDownload(item, automatic: false)
    }

    /// Starts or resumes the transfer; the rules have already had their say.
    private func beginDownload(_ item: LibraryItem, automatic: Bool) {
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

    /// A book started streaming: the automatic download rules decide
    /// whether to save it, and whether the next in its series is due.
    private func autoDownloadOnPlay(_ item: LibraryItem) {
        // "When I Start a Book" should not wait for the first player tick.
        checkNextInSeriesDownload()
        automaticDownloads.bookStartedStreaming(item)
    }

    /// Called on every player tick.
    func checkNextInSeriesDownload() {
        guard let item = player.loadedItem else { return }
        automaticDownloads.playbackAdvanced(in: item, progress: player.progress)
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
        automaticDownloads.removeFinished(loadedItemID: player.loadedItem?.id)
    }

    func finishedDownloadTimes() -> [String: Date] { automaticDownloads.finishedAt }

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
        // Follows the address if it is running; does not start it early.
        if liveUpdates.isRunning { liveUpdates.start() }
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
        let home = homeSections()
        CoverImageCache.shared.preload(CoverPreloader.requests(
            shelves: [home.upNext, home.continueListening, home.continueSeries, home.recentlyAdded],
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
