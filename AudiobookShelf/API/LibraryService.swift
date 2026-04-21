import Foundation

struct LibraryService {
    let client: APIClient

    func me() async throws -> MeResponse {
        try await client.get("/api/me")
    }

    func libraries() async throws -> [Library] {
        let resp: LibrariesResponse = try await client.get("/api/libraries")
        return resp.libraries.sorted { ($0.displayOrder ?? 0) < ($1.displayOrder ?? 0) }
    }

    func personalized(libraryId: String) async throws -> [PersonalizedShelf] {
        try await client.get("/api/libraries/\(libraryId)/personalized")
    }

    func items(libraryId: String, limit: Int = 100, page: Int = 0, sort: String = "media.metadata.title", desc: Bool = false) async throws -> PagedLibraryItemsResponse {
        try await client.get(
            "/api/libraries/\(libraryId)/items",
            query: [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "sort", value: sort),
                URLQueryItem(name: "desc", value: desc ? "1" : "0"),
            ]
        )
    }

    func collections(libraryId: String) async throws -> [AbsCollection] {
        let resp: CollectionsResponse = try await client.get("/api/libraries/\(libraryId)/collections")
        return resp.results
    }

    func item(id: String, expanded: Bool = true) async throws -> LibraryItem {
        try await client.get("/api/items/\(id)", query: expanded ? [URLQueryItem(name: "expanded", value: "1")] : [])
    }

    /// Builds the cover URL. Token is passed via query param because iOS
    /// image loaders (`AsyncImage`, `URLSession` image caching) don't let us
    /// easily attach auth headers to cache keys.
    func coverURL(itemId: String, token: String?) -> URL? {
        var comps = URLComponents(url: client.baseURL, resolvingAgainstBaseURL: false)
        comps?.path = "/api/items/\(itemId)/cover"
        if let token, !token.isEmpty {
            comps?.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        return comps?.url
    }
}
