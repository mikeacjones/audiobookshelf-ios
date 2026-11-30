import ShelfCore
import SwiftUI

/// Playlists and collections as the app acts on them: play, queue,
/// download.
extension AppModel {

    /// The books of a list this device has and that are not finished, in
    /// the list's order.
    func unfinishedBooks(of list: BookList) -> [LibraryItem] {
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

    // MARK: Lists kept on the watch

    func isKeptOnWatch(_ list: BookList) -> Bool { watchLists.listIDs.contains(list.id) }

    func keepOnWatch(_ list: BookList, _ keep: Bool) {
        var next = watchLists
        next.listIDs.removeAll { $0 == list.id }
        if keep { next.listIDs.append(list.id) }
        watchLists = next
        if keep {
            let count = min(1 + next.extra, unfinishedBooks(of: list).count)
            showToast(count == 0 ? "Nothing unfinished in it to send yet" : (count == 1 ? "Its next book will be kept on your watch" : "Its next \(count) books will be kept on your watch"))
        }
    }

    /// Tells the watch what the synced lists now call for: after a sync,
    /// when a list changes, when a book is finished, when the setting
    /// changes. Cheap when nothing differs.
    func refreshWatchLists() {
        guard !watchLists.listIDs.isEmpty || !watchStorage.fromLists.isEmpty else { return }
        let ids = watchLists.books(in: { [bookLists] in bookLists.list(id: $0)?.bookIDs },
                                   isFinished: { [cache] in cache.progress(for: $0)?.isFinished == true })
        watchStorage.setListBooks(ids.compactMap(knownBook))
    }

    /// Re-resolves whenever a list changes, here or from the server.
    func followListsForTheWatch() {
        withObservationTracking { _ = bookLists.revision } onChange: { [weak self] in
            Task { @MainActor in
                self?.refreshWatchLists()
                self?.followListsForTheWatch()
            }
        }
    }

    /// Every unfinished book of a series, in order, to the watch.
    func sendToWatch(series books: [LibraryItem]) {
        let unfinished = books.filter { cache.progress(for: $0.id)?.isFinished != true }
        for book in unfinished where watchStorage.state(of: book.id) == .notOnWatch { watchStorage.send(book) }
        showToast(unfinished.isEmpty ? "Every book in it is finished" : (unfinished.count == 1 ? "1 book sent to your watch" : "\(unfinished.count) books sent to your watch"))
    }
}
