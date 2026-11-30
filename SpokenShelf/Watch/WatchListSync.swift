import Foundation
import ShelfCore

/// Which lists the listener keeps on the watch, and how much of each.
///
/// A watch has little room, so a synced list is not held whole: of each
/// list the watch holds the book on deck (the first one not finished, in
/// the list's order) and as many after it as the listener chose. When a
/// book is finished the next one takes its place; when the list changes,
/// on this phone or anywhere else, what the watch holds changes with it.
struct WatchListSync: Codable, Equatable, Sendable {
    /// The synced lists, in the order they were chosen.
    var listIDs: [String] = []
    /// How many books to hold beyond the one on deck.
    var extra = 0

    static let extraChoices = [0, 1, 2, 3, 5]
    private static let key = "watch.syncedLists"

    static func load(from defaults: UserDefaults) -> WatchListSync {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(WatchListSync.self, from: $0) } ?? WatchListSync()
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    /// "Next Book Only", "Next 2 Books".
    static func name(extra: Int) -> String {
        extra == 0 ? "Next Book Only" : "Next \(extra + 1) Books"
    }

    /// The books the watch should hold for the synced lists, in order
    /// and without repeats: for each list, its first unfinished books,
    /// one plus `extra` of them.
    ///
    /// - Parameters:
    ///   - books: a list's book ids in its order, or nil when the list no
    ///     longer exists.
    ///   - isFinished: whether the listener has finished a book.
    func books(in books: (String) -> [String]?, isFinished: (String) -> Bool) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for list in listIDs {
            guard let ids = books(list) else { continue }
            var taken = 0
            for id in ids where !isFinished(id) {
                guard taken < 1 + max(extra, 0) else { break }
                taken += 1
                if seen.insert(id).inserted { result.append(id) }
            }
        }
        return result
    }
}
