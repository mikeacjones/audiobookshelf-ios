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

    func series(libraryId: String) async throws -> [AbsSeries] {
        let resp: SeriesResponse = try await client.get(
            "/api/libraries/\(libraryId)/series",
            query: [URLQueryItem(name: "limit", value: "500")]
        )
        return resp.results
    }

    func item(id: String, expanded: Bool = true) async throws -> LibraryItem {
        try await client.get("/api/items/\(id)", query: expanded ? [URLQueryItem(name: "expanded", value: "1")] : [])
    }

    func expandedItem(id: String) async throws -> ExpandedItemResponse {
        try await client.get(
            "/api/items/\(id)",
            query: [URLQueryItem(name: "expanded", value: "1")]
        )
    }

    func chapters(itemId: String) async throws -> [BookChapter] {
        let resp = try await expandedItem(id: itemId)
        return resp.media.chapters ?? []
    }

    func startPlaybackSession(itemId: String, deviceId: String) async throws -> PlaybackSession {
        try await client.post("/api/items/\(itemId)/play", body: StartSessionRequest.ios(deviceId: deviceId))
    }

    func updateProgress(itemId: String, update: MediaProgressUpdate) async throws {
        _ = try await client.patch("/api/me/progress/\(itemId)", body: update) as EmptyResponse
    }

    /// Hides an entire series from the Continue Series shelf for the current
    /// user. Returns the updated user (we ignore the body).
    func removeSeriesFromContinueListening(seriesId: String) async throws {
        _ = try await client.get("/api/me/series/\(seriesId)/remove-from-continue-listening") as EmptyResponse
    }

    func closeSession(sessionId: String, body: SessionCloseBody) async throws {
        _ = try await client.post("/api/session/\(sessionId)/close", body: body) as EmptyResponse
    }

    func syncSession(sessionId: String, body: SessionSyncBody) async throws {
        _ = try await client.post("/api/session/\(sessionId)/sync", body: body) as EmptyResponse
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

struct SessionSyncBody: Encodable {
    let currentTime: Double
    let timeListened: Double
    let duration: Double
}

struct SessionCloseBody: Encodable {
    let currentTime: Double
    let timeListened: Double
    let duration: Double
}
