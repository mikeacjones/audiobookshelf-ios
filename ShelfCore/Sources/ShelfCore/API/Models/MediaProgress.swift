import Foundation

public struct MediaProgress: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let libraryItemId: String
    public let episodeId: String?
    public var duration: Double
    public var progress: Double
    public var currentTime: Double
    public var isFinished: Bool
    public var hideFromContinueListening: Bool?
    public var lastUpdate: Int64?
    public var startedAt: Int64?
    public var finishedAt: Int64?

    public init(
        id: String,
        libraryItemId: String,
        episodeId: String?,
        duration: Double,
        progress: Double,
        currentTime: Double,
        isFinished: Bool,
        hideFromContinueListening: Bool? = nil,
        lastUpdate: Int64? = nil,
        startedAt: Int64? = nil,
        finishedAt: Int64? = nil
    ) {
        self.id = id
        self.libraryItemId = libraryItemId
        self.episodeId = episodeId
        self.duration = duration
        self.progress = progress
        self.currentTime = currentTime
        self.isFinished = isFinished
        self.hideFromContinueListening = hideFromContinueListening
        self.lastUpdate = lastUpdate
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }

    /// AudiobookShelf sometimes reports `progress = 0` even when `currentTime`
    /// has advanced into the book (e.g. on items first synced from another
    /// client). Derive progress from time/duration as a fallback so the UI
    /// doesn't claim a book is unstarted when it isn't.
    public var effectiveProgress: Double {
        if isFinished { return 1 }
        if progress > 0 { return min(max(progress, 0), 1) }
        if duration > 0, currentTime > 0 {
            return min(max(currentTime / duration, 0), 1)
        }
        return 0
    }
}

/// Payload to PATCH /api/me/progress/:libraryItemId
public struct MediaProgressUpdate: Encodable, Sendable {
    public var duration: Double?
    public var currentTime: Double?
    public var progress: Double?
    public var isFinished: Bool?
    public var hideFromContinueListening: Bool?

    public init(
        duration: Double? = nil,
        currentTime: Double? = nil,
        progress: Double? = nil,
        isFinished: Bool? = nil,
        hideFromContinueListening: Bool? = nil
    ) {
        self.duration = duration
        self.currentTime = currentTime
        self.progress = progress
        self.isFinished = isFinished
        self.hideFromContinueListening = hideFromContinueListening
    }
}
