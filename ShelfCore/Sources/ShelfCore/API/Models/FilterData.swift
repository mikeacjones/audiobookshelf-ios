import Foundation

/// `GET /api/libraries/:id/filterdata`: the names behind a library's
/// filters. Lighter than `/series` and `/authors`, which embed books.
public struct LibraryFilterData: Decodable, Sendable {
    public struct Named: Decodable, Hashable, Sendable {
        public let id: String
        public let name: String
    }

    public let authors: [Named]?
    public let series: [Named]?
    public let narrators: [String]?
    public let bookCount: Int?
}

public struct MediaProgressListResponse: Decodable, Sendable {
    public let mediaProgress: [MediaProgress]
}

/// `GET /api/libraries/:id/search`. Only the parts the app shows are
/// decoded; unknown keys are ignored.
public struct LibrarySearchResponse: Decodable, Sendable {
    public struct BookHit: Decodable, Sendable {
        public let libraryItem: LibraryItem
    }

    public struct SeriesHit: Decodable, Sendable {
        public struct SeriesRef: Decodable, Sendable {
            public let id: String
            public let name: String
        }

        public let series: SeriesRef
        public let books: [LibraryItem]?
    }

    public struct NarratorHit: Decodable, Sendable {
        public let name: String
        public let numBooks: Int?
    }

    public struct AuthorHit: Decodable, Sendable {
        public let id: String
        public let name: String
    }

    public let book: [BookHit]?
    public let series: [SeriesHit]?
    public let narrators: [NarratorHit]?
    public let authors: [AuthorHit]?
}

/// One element of `PATCH /api/me/progress/batch/update`.
public struct MediaProgressBatchUpdate: Encodable, Sendable {
    public let libraryItemId: String
    public var duration: Double?
    public var currentTime: Double?
    public var progress: Double?
    public var isFinished: Bool?
    public var hideFromContinueListening: Bool?

    public init(
        libraryItemId: String,
        duration: Double? = nil,
        currentTime: Double? = nil,
        progress: Double? = nil,
        isFinished: Bool? = nil,
        hideFromContinueListening: Bool? = nil
    ) {
        self.libraryItemId = libraryItemId
        self.duration = duration
        self.currentTime = currentTime
        self.progress = progress
        self.isFinished = isFinished
        self.hideFromContinueListening = hideFromContinueListening
    }
}
