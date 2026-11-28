import Foundation

struct DownloadRecord: Codable, Identifiable, Hashable {
    enum Status: String, Codable {
        case queued, downloading, paused, completed, failed
    }

    let id: String               // LibraryItem id
    var title: String
    var author: String
    var duration: Double
    var fileName: String         // first (or only) audio file, relative to downloads dir
    var remoteURL: String        // URL the first file was pulled from; never carries a token
    var totalBytes: Int64?
    var downloadedBytes: Int64
    var status: Status
    var lastError: String?
    var startedAt: Date
    var completedAt: Date?
    var cachedItem: LibraryItem?
    var chapters: [BookChapter]?
    /// One entry per audio file for books made of several files. Nil for a
    /// single-file book, including every record written before multi-file
    /// downloads existed.
    var parts: [DownloadPart]?

    init(
        id: String,
        title: String,
        author: String,
        duration: Double,
        fileName: String,
        remoteURL: String,
        totalBytes: Int64?,
        downloadedBytes: Int64,
        status: Status,
        lastError: String?,
        startedAt: Date,
        completedAt: Date?,
        cachedItem: LibraryItem? = nil,
        chapters: [BookChapter]? = nil,
        parts: [DownloadPart]? = nil
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.duration = duration
        self.fileName = fileName
        self.remoteURL = remoteURL
        self.totalBytes = totalBytes
        self.downloadedBytes = downloadedBytes
        self.status = status
        self.lastError = lastError
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.cachedItem = cachedItem
        self.chapters = chapters
        self.parts = parts
    }

    /// Every audio file of the book in playback order. A single-file record
    /// is one part spanning the whole duration.
    var resolvedParts: [DownloadPart] {
        if let parts, !parts.isEmpty { return parts.sorted { $0.startOffset < $1.startOffset } }
        return [
            DownloadPart(
                index: 0,
                fileName: fileName,
                startOffset: 0,
                duration: duration,
                totalBytes: totalBytes,
                downloadedBytes: downloadedBytes,
                isComplete: status == .completed
            )
        ]
    }

    /// Recomputes the byte totals from the parts. The total stays nil until
    /// every part has reported its size, so progress is never overstated.
    mutating func recomputeBytes() {
        guard let parts, !parts.isEmpty else { return }
        downloadedBytes = parts.reduce(0) { $0 + $1.downloadedBytes }
        let totals = parts.compactMap(\.totalBytes)
        totalBytes = totals.count == parts.count ? totals.reduce(0, +) : nil
    }

    var progress: Double {
        if let total = totalBytes, total > 0 {
            return min(max(Double(downloadedBytes) / Double(total), 0), 1)
        }
        if let parts, !parts.isEmpty {
            return Double(parts.filter(\.isComplete).count) / Double(parts.count)
        }
        return 0
    }
}

struct DownloadPart: Codable, Hashable {
    /// The server's track index, used to match a finished task to its part.
    let index: Int
    var fileName: String
    /// Where this file starts on the book's timeline, in seconds.
    var startOffset: Double
    var duration: Double
    var totalBytes: Int64?
    var downloadedBytes: Int64
    var isComplete: Bool
}

/// A downloaded audio file positioned on the book's timeline.
struct LocalTrack: Hashable {
    let url: URL
    let startOffset: Double
    let duration: Double
}
