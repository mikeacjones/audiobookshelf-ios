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
        link.onCommand = { [weak self] command in self?.perform(command) }
    }

    func start() {
        link.start()
        publishShelf()
        publishPlayer()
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
                chapters: { [cache = model.cache] id in cache.details(for: id)?.chapters ?? [] }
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
            PhonePlayerState.make(player: model.player, sleepTimer: model.sleepTimer, history: model.history, now: .now)
        } onChange: { [weak self] in
            Task { @MainActor in self?.publishPlayer() }
        }
        link.publish(player: state)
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
        chapters: (String) -> [BookChapter]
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
                chapters: place == .current && !loadedChapters.isEmpty ? loadedChapters : chapters(item.id)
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
    static func make(player: PlayerEngine, sleepTimer: ShelfCore.SleepTimer, history: PositionHistory, now: Date) -> PhonePlayerState {
        guard let item = player.loadedItem else { return PhonePlayerState(asOf: now) }
        let timer: PhonePlayerState.SleepTimer = switch sleepTimer.mode {
        case .off: .off
        case .duration(let deadline, _): .until(deadline)
        case .endOfChapter: .endOfChapter
        case .endOfBook: .endOfBook
        }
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
            undo: undo
        )
    }
}
