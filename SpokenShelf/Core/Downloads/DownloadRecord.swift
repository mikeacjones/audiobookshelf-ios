import Foundation

struct DownloadRecord: Codable, Identifiable, Hashable {
    enum Status: String, Codable {
        case queued, downloading, paused, completed, failed
    }

    let id: String               // LibraryItem id
    var title: String
    var author: String
    var duration: Double
    var fileName: String         // final on-disk file name relative to downloads dir
    var remoteURL: String        // absolute URL the file was pulled from (with token)
    var totalBytes: Int64?
    var downloadedBytes: Int64
    var status: Status
    var lastError: String?
    var startedAt: Date
    var completedAt: Date?
    var cachedItem: LibraryItem?
    var chapters: [BookChapter]?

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
        chapters: [BookChapter]? = nil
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
    }

    var progress: Double {
        guard let total = totalBytes, total > 0 else { return 0 }
        return min(max(Double(downloadedBytes) / Double(total), 0), 1)
    }
}
