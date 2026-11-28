import Foundation

/// `/api/me` response — mirrors LoginUser but includes progress.
struct MeResponse: Decodable {
    let id: String
    let username: String
    let type: String?
    let mediaProgress: [MediaProgress]?
    var bookmarks: [Bookmark]? = nil

    var progressByItem: [String: MediaProgress] {
        Dictionary((mediaProgress ?? []).map { ($0.libraryItemId, $0) }, uniquingKeysWith: { a, _ in a })
    }
}
