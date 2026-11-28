import Foundation
import ShelfCore

/// What a demo user can change: progress, bookmarks, open sessions, tokens.
/// Lives in memory for the life of the process; `DemoServer.reset()` puts
/// it back to the fixture state.
struct DemoState: Sendable {
    struct Progress: Sendable {
        var libraryItemId: String
        var duration: Double
        var currentTime: Double
        var progress: Double
        var isFinished: Bool
        var hideFromContinueListening: Bool
        var startedAt: Int64
        var lastUpdate: Int64
        var finishedAt: Int64?
    }

    struct Bookmark: Sendable {
        var libraryItemId: String
        var title: String
        var time: Double
        var createdAt: Int64
    }

    struct Session: Sendable {
        var id: String
        var libraryItemId: String
        var startedAt: Int64
    }

    var progress: [String: Progress] = [:]
    var bookmarks: [Bookmark] = []
    var sessions: [String: Session] = [:]
    var hiddenSeries: [String] = []
    var serial = 0

    init(catalog: DemoCatalog) {
        for p in catalog.initialProgress {
            guard let book = catalog.book(id: p.libraryItemId) else { continue }
            let duration = catalog.duration(of: book)
            progress[p.libraryItemId] = Progress(
                libraryItemId: p.libraryItemId,
                duration: duration,
                currentTime: p.currentTime,
                progress: p.isFinished ? 1 : (duration > 0 ? min(p.currentTime / duration, 1) : 0),
                isFinished: p.isFinished,
                hideFromContinueListening: false,
                startedAt: p.startedAt.demoMillis,
                lastUpdate: p.lastUpdate.demoMillis,
                finishedAt: p.isFinished ? p.lastUpdate.demoMillis : nil
            )
        }
        bookmarks = catalog.initialBookmarks.map {
            Bookmark(libraryItemId: $0.libraryItemId, title: $0.title, time: $0.time, createdAt: $0.createdAt.demoMillis)
        }
    }

    mutating func nextSerial() -> Int {
        serial += 1
        return serial
    }

    /// Applies a progress payload the way the server does: fields present in
    /// the payload win, progress follows the position unless given, and
    /// finishing pins progress to 1.
    mutating func applyProgress(
        itemID: String,
        bookDuration: Double,
        duration: Double?,
        currentTime: Double?,
        progress newProgress: Double?,
        isFinished: Bool?,
        hideFromContinueListening: Bool?,
        now: Int64
    ) {
        var p = progress[itemID] ?? Progress(
            libraryItemId: itemID, duration: bookDuration, currentTime: 0, progress: 0,
            isFinished: false, hideFromContinueListening: false, startedAt: now, lastUpdate: now, finishedAt: nil
        )
        if let duration, duration > 0 { p.duration = duration }
        if let currentTime { p.currentTime = max(0, currentTime) }
        if let newProgress {
            p.progress = min(max(newProgress, 0), 1)
        } else if currentTime != nil, p.duration > 0 {
            p.progress = min(p.currentTime / p.duration, 1)
        }
        if let isFinished {
            if isFinished, !p.isFinished { p.finishedAt = now }
            if !isFinished { p.finishedAt = nil }
            p.isFinished = isFinished
        }
        if p.isFinished { p.progress = 1 }
        if let hideFromContinueListening { p.hideFromContinueListening = hideFromContinueListening }
        p.lastUpdate = now
        progress[itemID] = p
    }
}

extension DemoState.Progress {
    func json(userID: String) -> [String: Any] {
        [
            "id": "mp-\(libraryItemId)",
            "userId": userID,
            "libraryItemId": libraryItemId,
            "episodeId": NSNull(),
            "mediaItemId": "media-\(libraryItemId)",
            "mediaItemType": "book",
            "duration": duration,
            "progress": progress,
            "currentTime": currentTime,
            "isFinished": isFinished,
            "hideFromContinueListening": hideFromContinueListening,
            "ebookLocation": NSNull(),
            "ebookProgress": NSNull(),
            "lastUpdate": lastUpdate,
            "startedAt": startedAt,
            "finishedAt": finishedAt.map { $0 as Any } ?? NSNull(),
        ]
    }
}

extension DemoState.Bookmark {
    var json: [String: Any] {
        ["libraryItemId": libraryItemId, "title": title, "time": time, "createdAt": createdAt]
    }
}
