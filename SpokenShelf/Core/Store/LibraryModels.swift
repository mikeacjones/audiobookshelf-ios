import Foundation
import ShelfCore

/// A series as the cache holds it: its books in reading order.
struct SeriesEntry: Identifiable, Hashable, Sendable {
    let id: String
    let libraryId: String
    let name: String
    let nameIgnorePrefix: String?
    let addedAt: Int64?
    var books: [SeriesBook]

    var sortName: String { nameIgnorePrefix ?? name }
}

struct SeriesBook: Hashable, Sendable {
    let bookID: String
    let sequence: String?
}

struct AuthorEntry: Identifiable, Hashable, Sendable {
    let id: String
    let libraryId: String
    let name: String
    let lastFirst: String?
    let numBooks: Int
}

struct CollectionEntry: Identifiable, Hashable, Sendable {
    let id: String
    let libraryId: String
    let name: String
    let description: String?
    let bookIDs: [String]
}

/// Narrators aren't server entities; they are derived from the books.
struct NarratorEntry: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let bookIDs: [String]
}

/// The parts of the expanded item the list endpoints leave out.
struct ItemDetails: Codable, Hashable, Sendable {
    let itemId: String
    let chapters: [BookChapter]
    let tracks: [AudioTrack]
    let fetchedAt: Date
}

/// Where a library's incremental sync has got to.
struct LibrarySyncState: Hashable, Sendable {
    let libraryId: String
    /// The newest `updatedAt` seen in a completed sync.
    var cursor: Int64
    /// When every item id was last compared against the server.
    var lastFullReconcile: Date?
    /// False until the first full load finishes.
    var isComplete: Bool
}

/// Everything the screens draw from, read in one go at launch.
struct LibrarySnapshot: Sendable {
    var libraries: [Library] = []
    var books: [LibraryItem] = []
    var series: [SeriesEntry] = []
    var authors: [AuthorEntry] = []
    var collections: [CollectionEntry] = []
    var progress: [String: MediaProgress] = [:]
    var syncStates: [String: LibrarySyncState] = [:]
}

extension Library {
    init(id: String, name: String, mediaType: String, displayOrder: Int?) {
        self.init(id: id, name: name, mediaType: mediaType, icon: nil, displayOrder: displayOrder, settings: nil, createdAt: nil)
    }
}
