import Foundation

/// `GET /api/libraries/:id/filterdata`: the names behind a library's
/// filters. Lighter than `/series` and `/authors`, which embed books.
struct LibraryFilterData: Decodable {
    struct Named: Decodable, Hashable {
        let id: String
        let name: String
    }

    let authors: [Named]?
    let series: [Named]?
    let narrators: [String]?
    let bookCount: Int?
}

struct MediaProgressListResponse: Decodable {
    let mediaProgress: [MediaProgress]
}

/// `GET /api/libraries/:id/search`. Only the parts the app shows are
/// decoded; unknown keys are ignored.
struct LibrarySearchResponse: Decodable {
    struct BookHit: Decodable {
        let libraryItem: LibraryItem
    }

    struct SeriesHit: Decodable {
        struct SeriesRef: Decodable {
            let id: String
            let name: String
        }

        let series: SeriesRef
        let books: [LibraryItem]?
    }

    struct NarratorHit: Decodable {
        let name: String
        let numBooks: Int?
    }

    struct AuthorHit: Decodable {
        let id: String
        let name: String
    }

    let book: [BookHit]?
    let series: [SeriesHit]?
    let narrators: [NarratorHit]?
    let authors: [AuthorHit]?
}

/// One element of `PATCH /api/me/progress/batch/update`.
struct MediaProgressBatchUpdate: Encodable {
    let libraryItemId: String
    var duration: Double?
    var currentTime: Double?
    var progress: Double?
    var isFinished: Bool?
    var hideFromContinueListening: Bool?
}
