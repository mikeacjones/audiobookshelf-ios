import Foundation
import UIKit

/// Manages URLSession download tasks for audiobook files. Uses a background
/// session so downloads continue while the app is suspended or terminated.
/// A book is one task per audio file; the record completes when every file
/// has been moved into the downloads directory.
///
/// Each task carries its record id and part index in `taskDescription`,
/// which the system persists with the task. That is what lets a download
/// that finishes after the app was killed find its record again.
@MainActor
final class DownloadManager: NSObject {
    nonisolated static let sessionIdentifier = "tv.cruzjones.spokenshelf.downloads"

    let store: DownloadStore
    private let identifier: String
    private var session: URLSession!
    private var tasks: [String: [URLSessionDownloadTask]] = [:]

    init(store: DownloadStore, identifier: String = DownloadManager.sessionIdentifier) {
        self.store = store
        self.identifier = identifier
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true // narrowed per request in `start`
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        adoptExistingTasks()
    }

    /// One audio file to fetch.
    struct PartRequest {
        let index: Int
        let url: URL
        let fileName: String
        let startOffset: Double
        let duration: Double
    }

    /// Looks up the book's audio files and starts downloading them.
    ///
    /// The files come from the expanded item, so no playback session is
    /// opened just to learn their URLs. The token travels in the
    /// `Authorization` header, never in the URL, so it is not written to
    /// `downloads.json`.
    func startDownload(item: LibraryItem, auth: AuthStore, allowsCellular: Bool) async throws {
        let service = LibraryService(client: auth.client)
        let expanded = try await service.expandedItem(id: item.id)
        let tracks = (expanded.media.tracks ?? []).sorted { $0.index < $1.index }
        guard !tracks.isEmpty else { throw DownloadError.noAudioFiles }

        var offset = 0.0
        var parts: [PartRequest] = []
        for (position, track) in tracks.enumerated() {
            guard let url = service.contentURL(for: track) else { throw DownloadError.invalidTrackURL }
            let fileName = tracks.count == 1
                ? Self.makeFileName(for: item, ext: track.fileExtension)
                : Self.makeFileName(for: item, ext: track.fileExtension, part: position + 1)
            let start = track.startOffset ?? offset
            parts.append(PartRequest(index: track.index, url: url, fileName: fileName, startOffset: start, duration: track.duration))
            offset = start + track.duration
        }

        start(
            item: item,
            parts: parts,
            // Read after the request above, which refreshes an expired token.
            token: auth.token,
            allowsCellular: allowsCellular,
            coverURL: service.coverURL(itemId: item.id),
            chapters: expanded.media.chapters
        )
    }

    func start(
        item: LibraryItem,
        parts: [PartRequest],
        token: String?,
        allowsCellular: Bool,
        coverURL: URL? = nil,
        chapters: [BookChapter]? = nil
    ) {
        guard let first = parts.first else { return }
        cancelTasks(id: item.id)

        let record = DownloadRecord(
            id: item.id,
            title: item.title,
            author: item.authorName,
            duration: item.duration,
            fileName: first.fileName,
            remoteURL: first.url.absoluteString,
            totalBytes: nil,
            downloadedBytes: 0,
            status: .downloading,
            lastError: nil,
            startedAt: .now,
            completedAt: nil,
            cachedItem: item,
            chapters: chapters,
            parts: parts.count > 1
                ? parts.map {
                    DownloadPart(
                        index: $0.index,
                        fileName: $0.fileName,
                        startOffset: $0.startOffset,
                        duration: $0.duration,
                        totalBytes: nil,
                        downloadedBytes: 0,
                        isComplete: false
                    )
                }
                : nil
        )
        store.upsert(record)
        if let coverURL {
            Task { _ = await CoverImageCache.shared.load(coverURL) }
        }

        var started: [URLSessionDownloadTask] = []
        for part in parts {
            var request = URLRequest(url: part.url)
            request.allowsCellularAccess = allowsCellular
            if let token, !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            let task = session.downloadTask(with: request)
            task.taskDescription = TaskTag(recordID: item.id, partIndex: part.index).encoded
            started.append(task)
            task.resume()
        }
        tasks[item.id] = started
    }

    func cancel(id: String) {
        cancelTasks(id: id)
        if var rec = store.record(for: id) {
            // Partial books can't be resumed, so don't leave their files
            // behind in the user-visible folder.
            store.removeFiles(for: rec)
            rec.status = .paused
            store.upsert(rec)
        }
    }

    func remove(id: String) {
        cancelTasks(id: id)
        store.remove(id: id)
    }

    private func cancelTasks(id: String) {
        tasks.removeValue(forKey: id)?.forEach { $0.cancel() }
    }

    // MARK: - Relaunch

    /// Reattaches to tasks the system kept running while the app was gone,
    /// then fails any record still marked as downloading with nothing
    /// behind it. The check waits a moment because completions that
    /// happened while the app was dead are delivered to the delegate just
    /// after the session is created.
    private func adoptExistingTasks() {
        session.getAllTasks { @Sendable [weak self] existing in
            let downloads = existing.compactMap { $0 as? URLSessionDownloadTask }
            Task { @MainActor [weak self] in
                guard let self else { return }
                for task in downloads {
                    guard let tag = TaskTag(task.taskDescription), task.state != .completed else { continue }
                    if !(self.tasks[tag.recordID]?.contains(task) ?? false) {
                        self.tasks[tag.recordID, default: []].append(task)
                    }
                }
                try? await Task.sleep(nanoseconds: 3 * 1_000_000_000)
                self.failOrphanedRecords()
            }
        }
    }

    private func failOrphanedRecords() {
        for record in store.active where tasks[record.id]?.isEmpty ?? true {
            var rec = record
            rec.status = .failed
            rec.lastError = "Download was interrupted"
            store.upsert(rec)
        }
    }

    // MARK: - File names

    /// Build a Files-app-friendly filename and include a short item id so
    /// same-title books cannot overwrite each other's downloaded audio.
    /// `part` numbers the files of a multi-file book.
    ///
    /// The title, id and extension all come from the server, so each is
    /// reduced to characters that cannot leave the downloads folder, hide
    /// the file, or exceed the file system's 255-byte name limit.
    nonisolated static func makeFileName(for item: LibraryItem, ext: String, part: Int? = nil) -> String {
        let suffix = FileNameSanitizer.token(item.id, maxLength: 8, fallback: "book")
        let title = FileNameSanitizer.title(item.title, maxBytes: 150)
        let base = title.isEmpty ? "Audiobook" : title
        let safeExt = FileNameSanitizer.fileExtension(ext) ?? "m4b"
        if let part {
            return "\(base) - \(suffix) - \(String(format: "%03d", part)).\(safeExt)"
        }
        return "\(base) - \(suffix).\(safeExt)"
    }
}

/// Reduces server- or file-supplied strings to safe file name pieces.
enum FileNameSanitizer {
    private static let disallowed = CharacterSet(charactersIn: "/\\:*?\"<>|")
        .union(.controlCharacters)
        .union(.illegalCharacters)
        .union(.newlines)
        // Format characters include the bidi overrides that can disguise an
        // extension ("exe.mp3" shown as "3pm.exe").
        .union(CharacterSet(charactersIn: "\u{200B}"..."\u{200F}"))
        .union(CharacterSet(charactersIn: "\u{202A}"..."\u{202E}"))
        .union(CharacterSet(charactersIn: "\u{2066}"..."\u{2069}"))
        .union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// A readable title with path separators and control characters turned
    /// into spaces, no leading dots, cut to `maxBytes` of UTF-8 on a
    /// character boundary.
    static func title(_ raw: String, maxBytes: Int) -> String {
        let cleaned = raw.unicodeScalars
            .map { disallowed.contains($0) ? " " : String($0) }
            .joined()
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        var trimmed = Substring(cleaned)
        while let first = trimmed.first, first == "." || first == " " { trimmed = trimmed.dropFirst() }
        var result = ""
        var bytes = 0
        for character in trimmed {
            let size = String(character).utf8.count
            if bytes + size > maxBytes { break }
            result.append(character)
            bytes += size
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// ASCII letters, digits, `-` and `_` only.
    static func token(_ raw: String, maxLength: Int, fallback: String) -> String {
        let kept = raw.unicodeScalars.filter {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_")
        }
        let token = String(String.UnicodeScalarView(kept.prefix(maxLength)))
        return token.isEmpty ? fallback : token
    }

    /// A lowercase ASCII alphanumeric extension of at most 8 characters, or
    /// nil when nothing usable is left.
    static func fileExtension(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let kept = raw.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
        let ext = String(String.UnicodeScalarView(kept.prefix(8))).lowercased()
        return ext.isEmpty ? nil : ext
    }

    /// The name a stored file name may resolve to inside the downloads
    /// folder: its last path component, never a traversal, never the
    /// metadata file. Stored names are untrusted because `downloads.json`
    /// lives in a folder the user can edit from the Files app.
    static func storedName(_ raw: String) -> String {
        let last = (raw as NSString).lastPathComponent
        let cleaned = String(last.unicodeScalars.filter { $0 != "/" && $0 != "\0" }.map(Character.init))
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." || cleaned == "downloads.json" {
            return "invalid-download-name"
        }
        return cleaned
    }
}

/// Identifies which record and part a download task belongs to.
struct TaskTag {
    let recordID: String
    let partIndex: Int

    init(recordID: String, partIndex: Int) {
        self.recordID = recordID
        self.partIndex = partIndex
    }

    init?(_ encoded: String?) {
        guard let encoded, let separator = encoded.lastIndex(of: "|"),
              separator != encoded.startIndex,
              let index = Int(encoded[encoded.index(after: separator)...])
        else { return nil }
        self.recordID = String(encoded[..<separator])
        self.partIndex = index
    }

    var encoded: String { "\(recordID)|\(partIndex)" }
}

enum DownloadError: LocalizedError {
    case noAudioFiles
    case invalidTrackURL

    var errorDescription: String? {
        switch self {
        case .noAudioFiles: return "This book has no audio files to download"
        case .invalidTrackURL: return "Audio file URL is invalid"
        }
    }
}

/// Holds the completion handler iOS hands over when it relaunches the app
/// to deliver background download events. Calling it tells the system the
/// events have been processed.
@MainActor
enum BackgroundDownloadEvents {
    private static var handlers: [String: () -> Void] = [:]

    static func store(_ handler: @escaping () -> Void, for identifier: String) {
        handlers[identifier] = handler
    }

    static func finish(_ identifier: String) {
        handlers.removeValue(forKey: identifier)?()
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let tag = TaskTag(downloadTask.taskDescription) else { return }
        Task { @MainActor in
            guard var rec = self.store.record(for: tag.recordID), rec.status == .downloading else { return }
            let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil
            if var parts = rec.parts, let i = parts.firstIndex(where: { $0.index == tag.partIndex }) {
                parts[i].downloadedBytes = totalBytesWritten
                parts[i].totalBytes = expected ?? parts[i].totalBytes
                rec.parts = parts
                rec.recomputeBytes()
            } else {
                rec.downloadedBytes = totalBytesWritten
                rec.totalBytes = expected ?? rec.totalBytes
            }
            self.store.upsert(rec, persist: false)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let tag = TaskTag(downloadTask.taskDescription) else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
        // Move synchronously on the delegate queue (the temp file is deleted
        // when this callback returns).
        let tempCopy: URL?
        do {
            let fm = FileManager.default
            let copy = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try fm.moveItem(at: location, to: copy)
            tempCopy = copy
        } catch {
            tempCopy = nil
        }

        Task { @MainActor in
            let fm = FileManager.default
            // No record, or one the user cancelled while this was in flight.
            guard var rec = self.store.record(for: tag.recordID), rec.status != .paused else {
                if let tempCopy { try? fm.removeItem(at: tempCopy) }
                return
            }
            // A download task "succeeds" on any HTTP response, so an error
            // page would otherwise be saved as the audio file.
            if let status, !(200..<300).contains(status) {
                if let tempCopy { try? fm.removeItem(at: tempCopy) }
                self.fail(&rec, message: status == 401 || status == 403 ? "Server rejected the download (HTTP \(status))" : "Server returned HTTP \(status)")
                return
            }
            guard let tempCopy else {
                self.fail(&rec, message: "Couldn't stage downloaded file")
                return
            }
            let partPosition = rec.parts?.firstIndex(where: { $0.index == tag.partIndex })
            let dest = partPosition.flatMap { rec.parts?[$0] }.map { self.store.localURL(for: $0) } ?? self.store.localURL(for: rec)
            try? fm.removeItem(at: dest)
            do {
                try fm.moveItem(at: tempCopy, to: dest)
            } catch {
                self.fail(&rec, message: error.localizedDescription)
                return
            }
            if let partPosition {
                rec.parts?[partPosition].isComplete = true
                if let total = rec.parts?[partPosition].totalBytes {
                    rec.parts?[partPosition].downloadedBytes = total
                }
                rec.recomputeBytes()
            }
            if rec.parts?.allSatisfy(\.isComplete) ?? true {
                rec.status = .completed
                rec.completedAt = .now
                rec.lastError = nil
                rec.downloadedBytes = rec.totalBytes ?? rec.downloadedBytes
                self.tasks.removeValue(forKey: rec.id)
            }
            self.store.upsert(rec)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let tag = TaskTag(task.taskDescription) else { return }
        // Cancellation is ours (`cancel`, `remove`, or a restart), and the
        // caller has already put the record in its new state.
        if (error as NSError).code == NSURLErrorCancelled { return }
        Task { @MainActor in
            guard var rec = self.store.record(for: tag.recordID), rec.status != .completed else { return }
            self.fail(&rec, message: error.localizedDescription)
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard let identifier = session.configuration.identifier else { return }
        Task { @MainActor in
            BackgroundDownloadEvents.finish(identifier)
        }
    }

    /// Fails the whole book: one missing file makes it unplayable, so the
    /// remaining tasks are cancelled and the partial files removed.
    private func fail(_ rec: inout DownloadRecord, message: String) {
        cancelTasks(id: rec.id)
        store.removeFiles(for: rec)
        rec.status = .failed
        rec.lastError = message
        store.upsert(rec)
    }
}

/// Receives the background URLSession relaunch callback, which SwiftUI's
/// `App` has no equivalent for.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        BackgroundDownloadEvents.store(completionHandler, for: identifier)
    }
}
