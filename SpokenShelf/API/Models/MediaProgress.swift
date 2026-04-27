import Foundation

struct MediaProgress: Decodable, Hashable, Identifiable {
    let id: String
    let libraryItemId: String
    let episodeId: String?
    let duration: Double
    let progress: Double
    let currentTime: Double
    let isFinished: Bool
    let hideFromContinueListening: Bool?
    let lastUpdate: Int64?
    let startedAt: Int64?
    let finishedAt: Int64?

    /// AudiobookShelf sometimes reports `progress = 0` even when `currentTime`
    /// has advanced into the book (e.g. on items first synced from another
    /// client). Derive progress from time/duration as a fallback so the UI
    /// doesn't claim a book is unstarted when it isn't.
    var effectiveProgress: Double {
        if isFinished { return 1 }
        if progress > 0 { return min(max(progress, 0), 1) }
        if duration > 0, currentTime > 0 {
            return min(max(currentTime / duration, 0), 1)
        }
        return 0
    }
}

/// Payload to PATCH /api/me/progress/:libraryItemId
struct MediaProgressUpdate: Encodable {
    var duration: Double?
    var currentTime: Double?
    var progress: Double?
    var isFinished: Bool?
    var hideFromContinueListening: Bool?
}
