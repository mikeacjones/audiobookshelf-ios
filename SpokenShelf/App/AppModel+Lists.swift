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

}
