import CryptoKit
import Foundation
import Observation
import ShelfCore
import UIKit

/// Keeps the Apple Watch app's picture of this phone current, and carries
/// out what the watch asks of the player.
///
/// It publishes two things through `PhoneSideLink`: the watch shelf
/// (`WatchShelf.make`) and the player state (`PhonePlayerState.make`).
/// Each is rebuilt whenever something it was built from changes; the link
/// itself decides whether the result is worth sending.
/// The watch's books as the phone last heard of them, and the two things
/// the phone can ask of the watch about them.
@Observable
@MainActor
final class WatchStorageOnPhone {
    private(set) var report: WatchStorageReport?
    private(set) var heardAt: Date?
    private(set) var isWatchReachable = false
    @ObservationIgnored fileprivate var ask: () -> Void = {}
    @ObservationIgnored fileprivate var askToRemove: (String) -> Void = { _ in }

    /// Asks the watch for what is on it now.
    func refresh() { ask() }
    /// Asks the watch to take a book off itself; its next report shows it gone.
    func remove(_ id: String) { askToRemove(id) }

    fileprivate func heard(_ report: WatchStorageReport) {
        self.report = report
        heardAt = Date()
    }

    fileprivate func reachable(_ value: Bool) { isWatchReachable = value }
}

@MainActor
final class WatchBridge {
    /// Weak: a publish scheduled by an observation can run after the app
    /// has replaced its model (entering or leaving the demo library).
    private weak var model: AppModel?
    private let link: PhoneSideLink
    /// Shelf books whose cover has been asked for, so each is prepared
    /// once however often the shelf is rebuilt.
    private var coversRequested: Set<String> = []

    init(model: AppModel, link: PhoneSideLink) {
        self.model = model
        self.link = link
        let storage = model.watchStorage
        link.onStorage = { [weak storage] report in storage?.heard(report) }
        link.onReachabilityChange = { [weak storage, weak link] reachable in
            storage?.reachable(reachable)
            if reachable { link?.requestStorage() }
        }
        storage.ask = { [weak link, weak storage] in
            storage?.reachable(link?.isWatchReachable ?? false)
            link?.requestStorage()
        }
        storage.askToRemove = { [weak link] id in link?.removeWatchDownload(id: id) }
        link.onCommand = { [weak self] command in self?.perform(command) }
        link.onDeviceLog = { line in DiagnosticsLog.shared.record("Watch: \(line)") }
        link.credentials = { [weak self] in
            guard let model = self?.model else { return nil }
            return WatchAccount.credentials(auth: model.auth, isDemo: model.isDemo)
        }
        link.lendToken = { [weak self] refused in
            guard let model = self?.model else { return nil }
            return await WatchAccount.lentToken(auth: model.auth, isDemo: model.isDemo, refused: refused)
        }
    }

    func start() {
        link.start()
        publishShelf()
        publishPlayer()
        publishAccount()
    }

    // MARK: Publishing

    private func publishShelf() {
        guard let model else { return }
        let shelf = withObservationTracking {
            WatchShelf.make(
                sections: model.homeSections(),
                loaded: model.player.loadedItem,
                loadedChapters: model.player.chapters,
                progress: model.cache.progress,
                chapters: { [cache = model.cache] id in cache.details(for: id)?.chapters ?? [] },
                timeRate: { model.watchTimeRate(for: $0) }
            )
        } onChange: { [weak self] in
            Task { @MainActor in self?.publishShelf() }
        }
        link.publish(shelf: shelf)
        sendCovers(for: shelf)
    }

    /// Sends a small cover for each shelf book that has not had one: 200
    /// pixels is plenty for a watch row, and keeps each file to a few
    /// kilobytes.
    private func sendCovers(for shelf: WatchShelf) {
        guard let model else { return }
        for book in shelf.books where !coversRequested.contains(book.id) {
            guard let item = model.cache.book(id: book.id) ?? model.downloads.cachedItem(for: book.id), item.coverAvailable,
                  let url = LibraryService.coverURL(for: item) else { continue }
            coversRequested.insert(book.id)
            Task { [weak self] in
                guard let image = await CoverImageCache.shared.load(url, maxPixel: 200),
                      let data = image.jpegData(compressionQuality: 0.7) else {
                    // Not available now (offline, say): try again next time.
                    self?.coversRequested.remove(book.id)
                    return
                }
                self?.link.publish(cover: data, for: book.id)
            }
        }
    }

    private func publishPlayer() {
        guard let model else { return }
        let state = withObservationTracking {
            PhonePlayerState.make(player: model.player, sleepTimer: model.sleepTimer, history: model.history,
                                  scope: model.settings.scrubberScope,
                                  timeRate: model.watchTimeRate(for: model.player.loadedItem?.id), now: .now)
        } onChange: { [weak self] in
            Task { @MainActor in self?.publishPlayer() }
        }
        link.publish(player: state)
    }

    private func publishAccount() {
        guard let model else { return }
        let marker = withObservationTracking {
            WatchAccount.marker(auth: model.auth, isDemo: model.isDemo)
        } onChange: { [weak self] in
            Task { @MainActor in self?.publishAccount() }
        }
        link.publish(account: marker)
    }

    // MARK: Commands

    func perform(_ command: WatchCommand) {
        guard let model else { return }
        let player = model.player
        switch command {
        case .play:
            Task { try? await model.intentResume() }
        case .pause:
            player.pause()
        case .skipBackward:
            player.skipBackward(cause: .watch)
        case .skipForward:
            player.skipForward(cause: .watch)
        case .seek(let position):
            guard player.loadedItem != nil, position.isFinite else { return }
            player.seek(to: position, cause: .watch)
        case .startSleepTimer(let minutes):
            guard minutes > 0 else { return }
            model.sleepTimer.start(minutes: minutes)
        case .sleepAtEndOfChapter:
            model.sleepTimer.startEndOfChapter()
        case .cancelSleepTimer:
            model.sleepTimer.cancel()
        case .undoJump:
            if let offer = model.history.undoOffer { player.undo(offer) }
        case .playBook(let id):
            Task {
                await model.launchIfNeeded()
                guard let item = model.cache.book(id: id), model.isPlayable(item) else { return }
                model.play(item, cause: .watch)
            }
        }
    }
}

extension AppModel {
    /// The speed the watch should show a book's time left at, or nil for
    /// book time: the phone's time setting and that book's speed.
    func watchTimeRate(for itemID: String?) -> Double? {
        let rate = Double(listeningTime.rate(for: itemID))
        return abs(rate - 1) < 0.005 ? nil : rate
    }
}

extension WatchShelf {
    /// The most books the watch shelf holds.
    static let bookLimit = 12

    /// The watch shelf from what Home shows: the loaded book, then Up
    /// Next, then the books in progress, each book once.
    ///
    /// Positions are whole minutes. The shelf is resent whenever it
    /// changes, and a position to the second would change it on every
    /// save while a book plays; the exact position of the playing book
    /// travels in `PhonePlayerState` instead.
    @MainActor
    static func make(
        sections: HomeSections,
        loaded: LibraryItem?,
        loadedChapters: [BookChapter],
        progress: [String: MediaProgress],
        chapters: (String) -> [BookChapter],
        timeRate: (String) -> Double? = { _ in nil }
    ) -> WatchShelf {
        var seen = Set<String>()
        var books: [WatchShelfBook] = []
        func add(_ item: LibraryItem, _ place: WatchShelfBook.Place) {
            guard books.count < bookLimit, seen.insert(item.id).inserted else { return }
            let saved = progress[item.id]
            books.append(WatchShelfBook(
                id: item.id,
                title: item.title,
                author: item.authorName,
                duration: item.duration,
                position: ((saved?.currentTime ?? 0) / 60).rounded(.down) * 60,
                isFinished: saved?.isFinished ?? false,
                place: place,
                chapters: place == .current && !loadedChapters.isEmpty ? loadedChapters : chapters(item.id),
                timeRate: timeRate(item.id)
            ))
        }
        if let loaded { add(loaded, .current) }
        sections.upNext.forEach { add($0, .upNext) }
        sections.continueListening.forEach { add($0, .inProgress) }
        return WatchShelf(books: books)
    }
}

extension PhonePlayerState {
    /// The player as the watch should see it at `now`.
    @MainActor
    static func make(player: PlayerEngine, sleepTimer: ShelfCore.SleepTimer, history: PositionHistory,
                     scope: ScrubberScope = .chapter, timeRate: Double? = nil, now: Date) -> PhonePlayerState {
        guard let item = player.loadedItem else { return PhonePlayerState(asOf: now) }
        let timer: PhonePlayerState.SleepTimer = switch sleepTimer.mode {
        case .off: .off
        case .duration(let deadline, _): .until(deadline)
        case .chapters: .endOfChapter
        case .endOfBook: .endOfBook
        }
        let chaptersLeft = sleepTimer.chaptersLeft.flatMap { $0 > 1 ? $0 : nil }
        // An offer for another book is not this book's to undo.
        let undo = history.undoOffer.flatMap { offer in
            offer.itemID == item.id
                ? PhonePlayerState.Undo(position: offer.from, expires: offer.at.addingTimeInterval(PositionHistory.offerDuration))
                : nil
        }
        return PhonePlayerState(
            bookID: item.id,
            title: item.title,
            author: item.authorName,
            isPlaying: player.isPlaying,
            position: player.currentTime,
            duration: player.duration > 0 ? player.duration : item.duration,
            rate: player.rate,
            asOf: now,
            skipBack: player.skipBackInterval,
            skipForward: player.skipForwardInterval,
            sleepTimer: timer,
            sleepChaptersLeft: chaptersLeft,
            progressScope: scope,
            timeRate: timeRate,
            undo: undo
        )
    }
}

/// The phone's account as the watch is told about it.
@MainActor
enum WatchAccount {
    /// Which account the phone is on. The demo library counts as signed
    /// out: it lives inside the phone app, and a watch cannot sign in to
    /// it.
    static func marker(auth: AuthStore, isDemo: Bool, defaults: UserDefaults = .standard) -> WatchAccountMarker {
        guard !isDemo, case .signedIn(let user) = auth.state, auth.serverStore.config.primaryURL != nil else { return .signedOut }
        let config = auth.serverStore.config
        let password = auth.serverStore.storedPassword() ?? ""
        return WatchAccountMarker(
            kind: password.isEmpty ? .singleSignOn : .password,
            username: user.username,
            revision: revision(of: [config.url, config.localURL, config.username, password] + config.customHeaders.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] },
                               defaults: defaults)
        )
    }

    /// What the watch needs to sign in, or nil when there is no password
    /// to hand over.
    static func credentials(auth: AuthStore, isDemo: Bool, defaults: UserDefaults = .standard) -> WatchCredentials? {
        let marker = marker(auth: auth, isDemo: isDemo, defaults: defaults)
        guard marker.kind == .password, let password = auth.serverStore.storedPassword() else { return nil }
        let config = auth.serverStore.config
        return WatchCredentials(serverURL: config.url, localURL: config.localURL, username: config.username, password: password,
                                customHeaders: config.customHeaders, revision: marker.revision)
    }

    /// The phone's access token for the watch to borrow, when the account
    /// is one with no password to hand over. `refused` is the fingerprint
    /// of a token the server turned the watch away with: if that is still
    /// the phone's token, the phone renews it first (only the phone may),
    /// and nil comes back when it could not.
    static func lentToken(auth: AuthStore, isDemo: Bool, refused: String?, defaults: UserDefaults = .standard) async -> WatchLentToken? {
        let marker = marker(auth: auth, isDemo: isDemo, defaults: defaults)
        guard marker.kind == .singleSignOn, var token = auth.token, !token.isEmpty else { return nil }
        if let refused, WatchLentToken.fingerprint(of: token) == refused {
            guard let renewed = await auth.recoverToken(rejected: token), renewed != token else { return nil }
            token = renewed
        }
        // The account may have changed while the token was renewed.
        guard WatchAccount.marker(auth: auth, isDemo: isDemo, defaults: defaults).revision == marker.revision else { return nil }
        let config = auth.serverStore.config
        return WatchLentToken(serverURL: config.url, localURL: config.localURL, username: config.username, accessToken: token,
                              customHeaders: config.customHeaders, revision: marker.revision)
    }

    /// A keyed hash of the account's details: it changes when any of them
    /// does, and without the key, which never leaves this phone, it says
    /// nothing about them.
    static func revision(of fields: [String], defaults: UserDefaults) -> String {
        let keyName = "watch.account.revisionKey"
        let keyData: Data
        if let stored = defaults.data(forKey: keyName), stored.count == 32 {
            keyData = stored
        } else {
            keyData = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            defaults.set(keyData, forKey: keyName)
        }
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: keyData))
        for field in fields {
            // Length-prefixed, so ["ab", "c"] and ["a", "bc"] differ.
            hmac.update(data: Data("\(field.utf8.count):".utf8))
            hmac.update(data: Data(field.utf8))
        }
        return Data(hmac.finalize()).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}
