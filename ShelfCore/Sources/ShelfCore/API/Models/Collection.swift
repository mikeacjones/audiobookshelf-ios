import Foundation

/// `/api/libraries/:id/collections` returns a paginated envelope with the
/// collections in `results`.
public struct CollectionsResponse: Decodable, Sendable {
    public let results: [AbsCollection]
    public let total: Int?
    public let limit: Int?
    public let page: Int?
}

/// Named "AbsCollection" to avoid colliding with Swift.Collection.
public struct AbsCollection: Decodable, Identifiable, Hashable, Sendable {
    public let id: String
    public let libraryId: String
    public let name: String
    public let description: String?
    public let books: [LibraryItem]?
    public let lastUpdate: Int64?
    public let createdAt: Int64?

    public var bookCount: Int { books?.count ?? 0 }
}
