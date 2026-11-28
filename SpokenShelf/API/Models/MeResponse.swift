import Foundation

/// `/api/me` response — mirrors LoginUser but includes progress.
struct MeResponse: Decodable {
    let id: String
    let username: String
    let type: String?
    let mediaProgress: [MediaProgress]?
    var bookmarks: [Bookmark]? = nil
    /// Series the user removed from Continue Series. The server takes a
    /// series off this list when the user makes progress in it again.
    var seriesHideFromContinueListening: [String]? = nil

    var progressByItem: [String: MediaProgress] {
        Dictionary((mediaProgress ?? []).map { ($0.libraryItemId, $0) }, uniquingKeysWith: { a, _ in a })
    }
}
