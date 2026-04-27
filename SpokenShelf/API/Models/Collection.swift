import Foundation

/// `/api/libraries/:id/collections` returns a paginated envelope with the
/// collections in `results`.
struct CollectionsResponse: Decodable {
    let results: [AbsCollection]
    let total: Int?
    let limit: Int?
    let page: Int?
}

/// Named "AbsCollection" to avoid colliding with Swift.Collection.
struct AbsCollection: Decodable, Identifiable, Hashable {
    let id: String
    let libraryId: String
    let name: String
    let description: String?
    let books: [LibraryItem]?
    let lastUpdate: Int64?
    let createdAt: Int64?

    var bookCount: Int { books?.count ?? 0 }
}
