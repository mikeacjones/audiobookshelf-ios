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
/// to the local store at once and is sent to the server, or queued in
/// `PendingOperations` when it can't be.
@Observable
@MainActor
final class BookmarkStore {
    private(set) var revision = 0
    @ObservationIgnored private let database: LibraryDatabase
    @ObservationIgnored private let pending: PendingOperations
    @ObservationIgnored var service: @MainActor () -> LibraryService?

    init(database: LibraryDatabase, pending: PendingOperations, service: @escaping @MainActor () -> LibraryService?) {
        self.database = database
        self.pending = pending
        self.service = service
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
        await send(exists ? .updateBookmark(itemID: itemID, time: t, title: title) : .createBookmark(itemID: itemID, time: t, title: title))
        return bookmark
    }

    func rename(_ bookmark: Bookmark, to title: String) async {
        var updated = bookmark
        updated.title = title
        write(updated)
        await send(.updateBookmark(itemID: bookmark.libraryItemId, time: bookmark.time, title: title))
    }

    func delete(_ bookmark: Bookmark) async {
        try? database.writer.run("DELETE FROM bookmarks WHERE itemId = ? AND time = ?", [.text(bookmark.libraryItemId), .double(bookmark.time)])
        revision += 1
        await send(.deleteBookmark(itemID: bookmark.libraryItemId, time: bookmark.time))
    }

    /// Replaces local bookmarks with the server's, keeping local changes
    /// that are still waiting to be sent.
    func replace(with server: [Bookmark]) {
        let queued = pending.all().map(\.op)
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

    private func send(_ op: PendingOperation) async {
        // Anything already queued goes first, so the server sees changes
        // in the order they were made.
        guard pending.count == 0, let service = service() else { return pending.enqueue(op) }
        do {
            try await Self.perform(op, service: service)
        } catch APIError.http(let status, _) where (400..<500).contains(status) && ![401, 408, 429].contains(status) {
            DiagnosticsLog.shared.record("Bookmark \(op.kind) rejected: HTTP \(status)")
        } catch {
            pending.enqueue(op)
        }
    }

    static func perform(_ op: PendingOperation, service: LibraryService) async throws {
        switch op {
        case .createBookmark(let id, let time, let title):
            try await service.createBookmark(itemID: id, time: time, title: title)
        case .updateBookmark(let id, let time, let title):
            try await service.updateBookmark(itemID: id, time: time, title: title)
        case .deleteBookmark(let id, let time):
            try await service.deleteBookmark(itemID: id, time: time)
        case .progress(let id, let patch):
            try await service.updateProgress(itemId: id, update: patch.update)
        case .hideSeries(let id):
            try await service.removeSeriesFromContinueListening(seriesId: id)
        }
    }
}
