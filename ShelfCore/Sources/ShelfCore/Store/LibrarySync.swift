import Foundation
import os

/// Refreshes the on-device library from the server. Runs off the main
/// actor; the cache reloads from the database when a sync finishes.
///
/// Per book library:
/// - First sync: a full paged load, newest-updated first.
/// - Later syncs: pages sorted by `updatedAt` descending until an item is
///   no newer than the cursor, so only changes travel.
/// - At most once a day, a full id pass removes books deleted on the
///   server.
/// - Series and author ids come from `/filterdata`; series membership and
///   order come from each book's series field, so no endpoint that embeds
///   whole books is needed.
/// - Progress is replaced from `/api/me/progress` on every sync.
public actor LibrarySync {
    public struct Report: Sendable, Equatable {
        public var librariesSynced = 0
        public var booksUpserted = 0
        public var booksDeleted = 0
        public var progressEntries = 0
    }

    private let database: LibraryDatabase
    private let pageSize: Int
    private let now: @Sendable () -> Date
    private static let log = Logger(subsystem: "tv.cruzjones.spokenshelf", category: "sync")
    public static let signposter = OSSignposter(subsystem: "tv.cruzjones.spokenshelf", category: .pointsOfInterest)

    public init(database: LibraryDatabase, pageSize: Int = 200, now: @escaping @Sendable () -> Date = Date.init) {
        self.database = database
        self.pageSize = pageSize
        self.now = now
    }

    /// Syncs every book library. `onProgress` reports the share of a first
    /// full load done, from 0 to 1; incremental syncs report nothing.
    public func sync(service: LibraryService, onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> Report {
        let signpost = Self.signposter.beginInterval("Library sync")
        defer { Self.signposter.endInterval("Library sync", signpost) }

        var report = Report()
        let libraries = try await service.libraries()
        try database.replaceLibraries(libraries)

        for library in libraries where !library.isPodcast {
            try Task.checkCancellation()
            try await syncBooks(libraryID: library.id, service: service, report: &report, onProgress: onProgress)
            try await syncGroups(libraryID: library.id, service: service)
            report.librariesSynced += 1
        }

        let progress = try await service.allProgress()
        try database.upsertProgress(progress, replacingAll: true)
        report.progressEntries = progress.count
        return report
    }

    // MARK: - Books

    private func syncBooks(libraryID: String, service: LibraryService, report: inout Report, onProgress: @Sendable (Double) -> Void) async throws {
        var state = try database.syncState(libraryID: libraryID)
            ?? LibrarySyncState(libraryId: libraryID, cursor: 0, lastFullReconcile: nil, isComplete: false)

        let needsFullPass = !state.isComplete
            || state.lastFullReconcile.map { now().timeIntervalSince($0) > 24 * 3600 } ?? true

        var newestSeen = state.cursor
        var seenIDs = Set<String>()
        var page = 0
        var total = 0
        pages: while true {
            try Task.checkCancellation()
            let response = try await service.itemsPage(libraryId: libraryID, limit: pageSize, page: page)
            total = response.total
            let items = response.results.filter { $0.mediaType == "book" }
            for item in response.results { seenIDs.insert(item.id) }
            newestSeen = max(newestSeen, items.compactMap(\.updatedAt).max() ?? 0)

            if state.isComplete && !needsFullPass {
                // Incremental: keep the items newer than the cursor and
                // stop at the first one that isn't.
                let fresh = items.filter { ($0.updatedAt ?? $0.addedAt) > state.cursor }
                try database.upsertBooks(fresh)
                report.booksUpserted += fresh.count
                if fresh.count < items.count { break pages }
            } else {
                try database.upsertBooks(items)
                report.booksUpserted += items.count
                if !state.isComplete, total > 0 {
                    onProgress(min(Double(seenIDs.count) / Double(total), 1))
                }
            }

            page += 1
            if response.results.count < pageSize || page * pageSize >= total { break }
        }

        if needsFullPass {
            // Every id the server has was seen above; the rest are gone.
            let local = try database.bookIDs(libraryID: libraryID)
            let removed = Array(local.subtracting(seenIDs))
            try database.deleteBooks(ids: removed)
            report.booksDeleted += removed.count
            state.lastFullReconcile = now()
        }
        state.cursor = newestSeen
        state.isComplete = true
        try database.save(state)
        if needsFullPass { onProgress(1) }
    }

    // MARK: - Series, authors, collections

    private func syncGroups(libraryID: String, service: LibraryService) async throws {
        let listMark = try database.listEditMark()
        async let filterCall = service.filterData(libraryId: libraryID)
        async let collectionsCall = service.lists(.collection, libraryID: libraryID)
        async let playlistsCall = service.lists(.playlist, libraryID: libraryID)
        let filter = try await filterCall
        // A kind that could not be fetched is left as it was, not emptied.
        let collections = try? await collectionsCall
        let playlists = try? await playlistsCall

        let books = try database.books(libraryID: libraryID)
        try database.replaceSeries(libraryID: libraryID, Self.series(from: filter.series ?? [], books: books, libraryID: libraryID))
        try database.replaceAuthors(libraryID: libraryID, Self.authors(from: filter.authors ?? [], books: books, libraryID: libraryID))
        // A list edited here since the server was asked is newer than the
        // answer and is kept; every other list is taken from it.
        let stale = database.listsChanged(since: listMark)
        if let collections { try database.replaceServerLists(libraryID: libraryID, kind: .collection, collections, keeping: stale) }
        if let playlists { try database.replaceServerLists(libraryID: libraryID, kind: .playlist, playlists, keeping: stale) }
    }

    /// Builds series from their names and the books that name them, in
    /// sequence order.
    public static func series(from named: [LibraryFilterData.Named], books: [LibraryItem], libraryID: String) -> [SeriesEntry] {
        var members: [String: [SeriesBook]] = [:]
        var firstAdded: [String: Int64] = [:]
        for book in books {
            for membership in book.seriesMemberships {
                let key = membership.name.lowercased()
                members[key, default: []].append(SeriesBook(bookID: book.id, sequence: membership.sequence))
                firstAdded[key] = min(firstAdded[key] ?? .max, book.addedAt)
            }
        }
        return named.compactMap { ref in
            let key = ref.name.lowercased()
            guard let list = members[key], !list.isEmpty else { return nil }
            let ordered = list.sorted { lhs, rhs in
                if lhs.sequence == rhs.sequence { return lhs.bookID < rhs.bookID }
                return SeriesNameParser.precedes(lhs.sequence, rhs.sequence)
            }
            return SeriesEntry(id: ref.id, libraryId: libraryID, name: ref.name,
                               nameIgnorePrefix: SortKey.ignoringArticle(ref.name),
                               addedAt: firstAdded[key], books: ordered)
        }
    }

    public static func authors(from named: [LibraryFilterData.Named], books: [LibraryItem], libraryID: String) -> [AuthorEntry] {
        var counts: [String: Int] = [:]
        var lastFirst: [String: String] = [:]
        for book in books {
            let names = book.authorName.components(separatedBy: ", ").filter { !$0.isEmpty }
            let lf = book.media.metadata.authorNameLF?.components(separatedBy: ", ")
            for (index, name) in names.enumerated() {
                counts[name.lowercased(), default: 0] += 1
                // "Last, First" pairs line up with the names when every
                // author has both parts.
                if let lf, lf.count == names.count * 2 {
                    lastFirst[name.lowercased()] = "\(lf[index * 2]), \(lf[index * 2 + 1])"
                }
            }
        }
        return named.compactMap { ref in
            let count = counts[ref.name.lowercased()] ?? 0
            guard count > 0 else { return nil }
            return AuthorEntry(id: ref.id, libraryId: libraryID, name: ref.name,
                               lastFirst: lastFirst[ref.name.lowercased()] ?? SortKey.lastFirst(ref.name), numBooks: count)
        }
    }
}

public enum SortKey {
    /// "The Hobbit" sorts as "Hobbit, The", like the server's
    /// `titleIgnorePrefix`.
    public static func ignoringArticle(_ value: String) -> String {
        for article in ["The ", "A ", "An "] where value.hasPrefix(article) && value.count > article.count {
            return String(value.dropFirst(article.count)) + ", " + article.trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    /// "Arthur Conan Doyle" → "Doyle, Arthur Conan".
    public static func lastFirst(_ name: String) -> String {
        let parts = name.split(separator: " ")
        guard parts.count > 1, let last = parts.last else { return name }
        return "\(last), \(parts.dropLast().joined(separator: " "))"
    }
}
