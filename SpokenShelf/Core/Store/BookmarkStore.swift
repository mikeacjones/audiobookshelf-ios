import Foundation
import Observation

/// A bookmark as the server keys it: by book and whole-second time.
struct Bookmark: Codable, Hashable, Identifiable, Sendable {
    let libraryItemId: String
    var title: String
    let time: Double
    let createdAt: Int64?

    var id: String { "\(libraryItemId)@\(Int(time))" }
}

/// Bookmarks stored locally first. Every create, edit and delete applies
/// to the local store at once and is handed to the `Outbox`, which sends
/// it or keeps it until it can.
@Observable
@MainActor
final class BookmarkStore {
    private(set) var revision = 0
    @ObservationIgnored private let database: LibraryDatabase
    @ObservationIgnored private let outbox: Outbox

    init(database: LibraryDatabase, outbox: Outbox) {
        self.database = database
        self.outbox = outbox
    }

    func bookmarks(for itemID: String) -> [Bookmark] {
        _ = revision
        return (try? database.reader.query(
            "SELECT itemId, title, time, createdAt FROM bookmarks WHERE itemId = ? ORDER BY time",
            [.text(itemID)]
        ) { Bookmark(libraryItemId: $0.text(0), title: $0.text(1), time: $0.double(2), createdAt: $0.int(3)) }) ?? []
    }

    /// The server keys bookmarks on whole seconds, so times are floored.
    static func key(_ time: Double) -> Double { max(time.rounded(.down), 0) }

    /// Adds a bookmark, or retitles the one already at that second (the
    /// server would refuse a second one there).
    @discardableResult
    func add(itemID: String, time: Double, title: String) async -> Bookmark {
        let t = Self.key(time)
        let exists = bookmarks(for: itemID).contains { $0.time == t }
        let bookmark = Bookmark(libraryItemId: itemID, title: title, time: t, createdAt: PlaybackProgressStore.nowMillis())
        write(bookmark)
        await outbox.submit(exists ? .updateBookmark(itemID: itemID, time: t, title: title) : .createBookmark(itemID: itemID, time: t, title: title))?.value
        return bookmark
    }

    func rename(_ bookmark: Bookmark, to title: String) async {
        var updated = bookmark
        updated.title = title
        write(updated)
        await outbox.submit(.updateBookmark(itemID: bookmark.libraryItemId, time: bookmark.time, title: title))?.value
    }

    func delete(_ bookmark: Bookmark) async {
        try? database.writer.run("DELETE FROM bookmarks WHERE itemId = ? AND time = ?", [.text(bookmark.libraryItemId), .double(bookmark.time)])
        revision += 1
        await outbox.submit(.deleteBookmark(itemID: bookmark.libraryItemId, time: bookmark.time))?.value
    }

    /// Replaces local bookmarks with the server's, keeping local changes
    /// that are still waiting to be sent.
    func replace(with server: [Bookmark]) {
        let queued = outbox.waiting
        try? database.writer.transaction {
            try database.writer.run("DELETE FROM bookmarks")
            try database.writer.runMany(
                "INSERT OR REPLACE INTO bookmarks (itemId, time, title, createdAt) VALUES (?, ?, ?, ?)",
                server.map { [.text($0.libraryItemId), .double(Self.key($0.time)), .text($0.title), .int($0.createdAt ?? 0)] }
            )
            for op in queued {
                switch op {
                case .createBookmark(let id, let time, let title), .updateBookmark(let id, let time, let title):
                    try database.writer.run(
                        "INSERT OR REPLACE INTO bookmarks (itemId, time, title, createdAt) VALUES (?, ?, ?, ?)",
                        [.text(id), .double(time), .text(title), .int(PlaybackProgressStore.nowMillis())]
                    )
                case .deleteBookmark(let id, let time):
                    try database.writer.run("DELETE FROM bookmarks WHERE itemId = ? AND time = ?", [.text(id), .double(time)])
                case .progress, .hideSeries:
                    break
                }
            }
        }
        revision += 1
    }

    private func write(_ bookmark: Bookmark) {
        try? database.writer.run(
            "INSERT OR REPLACE INTO bookmarks (itemId, time, title, createdAt) VALUES (?, ?, ?, ?)",
            [.text(bookmark.libraryItemId), .double(bookmark.time), .text(bookmark.title), .int(bookmark.createdAt ?? 0)]
        )
        revision += 1
    }
}
