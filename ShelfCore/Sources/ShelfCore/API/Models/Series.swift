import Foundation

/// `/api/libraries/:id/series` returns a paginated envelope with the
/// series in `results`. Each series embeds its `books` ordered by
/// sequence on the server.
public struct SeriesResponse: Decodable, Sendable {
    public let results: [AbsSeries]
    public let total: Int?
    public let limit: Int?
    public let page: Int?
}

/// Named "AbsSeries" to avoid colliding with potential future generics.
public struct AbsSeries: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let libraryId: String?
    public let name: String
    public let nameIgnorePrefix: String?
    public let description: String?
    public let books: [LibraryItem]?
    public let addedAt: Int64?
    public let updatedAt: Int64?

    public var bookCount: Int { books?.count ?? 0 }
}
