import Foundation

/// `/api/me` response — mirrors LoginUser but includes progress.
public struct MeResponse: Decodable, Sendable {
    public let id: String
    public let username: String
    public let type: String?
    public let mediaProgress: [MediaProgress]?
    public var bookmarks: [Bookmark]? = nil
    /// Series the user removed from Continue Series. The server takes a
    /// series off this list when the user makes progress in it again.
    public var seriesHideFromContinueListening: [String]? = nil
    public var permissions: Permissions? = nil

    public struct Permissions: Decodable, Sendable {
        /// May edit the library's shared things, collections among them.
        public var update: Bool?
        /// May add files to the server, covers among them.
        public var upload: Bool?
    }

    public var progressByItem: [String: MediaProgress] {
        Dictionary((mediaProgress ?? []).map { ($0.libraryItemId, $0) }, uniquingKeysWith: { a, _ in a })
    }
}
