import Foundation

struct LibraryService: Sendable {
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

    /// Builds the cover URL. The server serves covers without
    /// authentication, so the URL carries no token: that keeps the token out
    /// of logs and keeps the URL stable as a cache key across token refreshes.
    func coverURL(itemId: String) -> URL? {
        try? client.url("/api/items/\(itemId)/cover")
    }

    /// Absolute URL for a track's `contentUrl`. Needs an `Authorization`
    /// header to fetch.
    func contentURL(for track: AudioTrack) -> URL? {
        try? client.url(track.contentUrl)
    }

    /// Token-free URL for a direct-play track of an open playback session
    /// (`GET /public/session/:id/track/:index`, AudiobookShelf 2.22.0+). It
    /// stays valid for as long as the session is open, so a stream outlives
    /// the one-hour access token. Nil when the session can't be served this
    /// way (older server, or a transcode whose `contentUrl` is an HLS
    /// playlist).
    func publicTrackURL(for track: AudioTrack, in session: PlaybackSession) -> URL? {
        guard session.playMethod == PlaybackSession.directPlay,
              ServerVersion.isAtLeast(session.serverVersion, major: 2, minor: 22)
        else { return nil }
        return try? client.url("/public/session/\(session.id)/track/\(track.index)")
    }
}

enum ServerVersion {
    static func isAtLeast(_ version: String?, major: Int, minor: Int) -> Bool {
        guard let version else { return false }
        let parts = version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        guard parts.count >= 2 else { return false }
        return (parts[0], parts[1]) >= (major, minor)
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
