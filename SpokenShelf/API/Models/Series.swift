import Foundation

/// `/api/libraries/:id/series` returns a paginated envelope with the
/// series in `results`. Each series embeds its `books` ordered by
/// sequence on the server.
struct SeriesResponse: Decodable {
    let results: [AbsSeries]
    let total: Int?
    let limit: Int?
    let page: Int?
}

/// Named "AbsSeries" to avoid colliding with potential future generics.
struct AbsSeries: Decodable, Identifiable, Hashable {
    let id: String
    let libraryId: String?
    let name: String
    let nameIgnorePrefix: String?
    let description: String?
    let books: [LibraryItem]?
    let addedAt: Int64?
    let updatedAt: Int64?

    var bookCount: Int { books?.count ?? 0 }
}
