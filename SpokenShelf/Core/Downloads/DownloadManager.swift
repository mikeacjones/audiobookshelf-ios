import Foundation
import UIKit

/// Downloads audiobook files for offline play.
///
/// A book is one transfer per audio file. At most `maxConcurrentTransfers`
/// run at once across all books; the other parts wait in the record as
/// `queued` and start as slots free. A record completes when every file is
/// in the downloads folder at the size the server reported.
///
/// Failures are sorted by kind. Network trouble, 5xx, 429 and short files
/// are retried with exponential backoff, from resume data when the
/// transfer left some, up to `maxRetries` times per file. A 401 asks
/// `refreshToken` for a new token and retries once. A 404 or any other
/// refusal fails the whole book, because one missing file makes it
/// unplayable, and removes what was downloaded.
///
/// Each transfer carries its record id and part index as a `TaskTag`,
/// which the background session persists, so after a relaunch the
/// manager reattaches running transfers to their parts, then starts the
/// parts that were still queued.
@MainActor
final class DownloadManager {
    nonisolated static let sessionIdentifier = "tv.cruzjones.spokenshelf.downloads"

    let store: DownloadStore
    private let transport: DownloadTransport

    /// Transfers allowed at once across every book.
    var maxConcurrentTransfers = 3
    /// Retries per file for transient failures before the book fails.
    var maxRetries = 5
    /// Seconds to wait before retry number `attempt` (1-based).
    var retryDelay: @MainActor (Int) -> TimeInterval
    /// Returns a fresh token after the server rejected `rejected` with a
    /// 401, or nil when there is none. The app wires this to
    /// `AuthStore.recoverToken(rejected:)`. Without it a 401 fails the book.
    var refreshToken: (@MainActor (_ rejected: String?) async -> String?)?
    /// When it returns a file URL for a part's remote URL, that file is
    /// copied into place instead of fetched (demo mode; background
    /// sessions ignore custom `URLProtocol`s).
    var localSourceProvider: (@Sendable (URL) -> URL?)?
    /// The server's custom request headers (proxies that need one).
    var extraHeaders: @MainActor () -> [String: String] = { [:] }

    private struct PartKey: Hashable {
        let recordID: String
        let partIndex: Int
    }

    /// Transfers in flight, by part. Local copies use negative ids.
    private var running: [PartKey: Int] = [:]
    /// Parts waiting out a retry's backoff or a token refresh.
    private var waitingToRetry: Set<PartKey> = []
    /// Parts whose paused transfer hasn't handed over its resume data yet.
    private var awaitingResumeData: Set<PartKey> = []
    /// Parts that already had their one token refresh.
    private var refreshedAfter401: Set<PartKey> = []
    /// Access tokens by record, in memory only. After a relaunch there is
    /// none, and the first 401 fetches one through `refreshToken`.
    private var tokens: [String: String] = [:]
    private var localTaskIDs: Set<Int> = []
    private var nextLocalTaskID = -1
    /// False until transfers from an earlier launch are reattached, so the
    /// slot count is right before anything new starts.
    private var hasAdoptedExistingTasks = false
    private let relaunchGrace: TimeInterval

    nonisolated static func defaultRetryDelay(attempt: Int) -> TimeInterval {
        min(pow(2, Double(max(attempt, 1) - 1)), 60)
    }

    /// - Parameters:
    ///   - transport: The network side; a background `URLSession` with
    ///     `identifier` by default.
    ///   - relaunchGrace: How long to wait after reattaching for events the
    ///     system delivers for transfers that ended while the app was gone,
    ///     before restarting parts that have no transfer.
    init(
        store: DownloadStore,
        identifier: String = DownloadManager.sessionIdentifier,
        transport: DownloadTransport? = nil,
        refreshToken: (@MainActor (_ rejected: String?) async -> String?)? = nil,
        localSourceProvider: (@Sendable (URL) -> URL?)? = nil,
        retryDelay: @escaping @MainActor (Int) -> TimeInterval = { DownloadManager.defaultRetryDelay(attempt: $0) },
        relaunchGrace: TimeInterval = 3
    ) {
        self.store = store
        self.transport = transport ?? URLSessionDownloadTransport(identifier: identifier)
        self.refreshToken = refreshToken
        self.localSourceProvider = localSourceProvider
        self.retryDelay = retryDelay
        self.relaunchGrace = relaunchGrace
        self.transport.onEvent = { [weak self] event in self?.handle(event) }
        adoptExistingTasks()
    }

    /// One audio file to fetch.
    struct PartRequest {
        let index: Int
        let url: URL
        let fileName: String
        let startOffset: Double
        let duration: Double
        /// The server's size for the file, used for progress up front and
        /// to reject a short file.
        var expectedBytes: Int64? = nil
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
            let size = track.metadata?.size.flatMap { $0 > 0 ? $0 : nil }
            parts.append(PartRequest(index: track.index, url: url, fileName: fileName, startOffset: start, duration: track.duration, expectedBytes: size))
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

    /// Replaces any download of the book with a new one and queues its
    /// files.
    func start(
        item: LibraryItem,
        parts: [PartRequest],
        token: String?,
        allowsCellular: Bool,
        coverURL: URL? = nil,
        chapters: [BookChapter]? = nil
    ) {
        guard let first = parts.first else { return }
        stopTransfers(recordID: item.id)
        store.removeResumeData(recordID: item.id)
        refreshedAfter401 = refreshedAfter401.filter { $0.recordID != item.id }

        let downloadParts = parts.map {
            DownloadPart(
                index: $0.index,
                fileName: $0.fileName,
                startOffset: $0.startOffset,
                duration: $0.duration,
                totalBytes: $0.expectedBytes,
                downloadedBytes: 0,
                state: .queued,
                remoteURL: DownloadStore.removingToken(from: $0.url.absoluteString),
                expectedBytes: $0.expectedBytes
            )
        }
        var record = DownloadRecord(
            id: item.id,
            title: item.title,
            author: item.authorName,
            duration: item.duration,
            fileName: first.fileName,
            remoteURL: DownloadStore.removingToken(from: first.url.absoluteString),
            totalBytes: nil,
            downloadedBytes: 0,
            status: .queued,
            lastError: nil,
            startedAt: .now,
            completedAt: nil,
            cachedItem: item,
            chapters: chapters,
            parts: downloadParts,
            allowsCellular: allowsCellular,
            lastPlayedAt: store.record(for: item.id)?.lastPlayedAt
        )
        record.recomputeBytes()
        if let token, !token.isEmpty { tokens[item.id] = token } else { tokens.removeValue(forKey: item.id) }
        store.upsert(record)
        if let coverURL {
            Task { _ = await CoverImageCache.shared.load(coverURL) }
        }
        pump()
    }

    /// Stops the book's transfers but keeps what was downloaded: finished
    /// files stay, and running ones leave resume data so `resume(id:)`
    /// continues where they stopped.
    func pause(id: String) {
        guard var record = store.record(for: id), record.isActive else { return }
        waitingToRetry = waitingToRetry.filter { $0.recordID != id }
        for (key, taskID) in running where key.recordID == id {
            running.removeValue(forKey: key)
            if localTaskIDs.contains(taskID) {
                // A local copy finishes on its own; its result is dropped.
                localTaskIDs.remove(taskID)
                continue
            }
            awaitingResumeData.insert(key)
            transport.cancel(taskID: taskID, producingResumeData: true) { [weak self] data in
                // Nothing to keep if the book was cancelled or removed meanwhile.
                guard let self, self.awaitingResumeData.remove(key) != nil else { return }
                if let data { self.store.saveResumeData(data, recordID: key.recordID, partIndex: key.partIndex) }
                self.pump()
            }
        }
        record.parts = record.parts?.map { part in
            var part = part
            if part.state == .downloading { part.state = .queued }
            return part
        }
        record.status = .paused
        store.upsert(record)
        pump()
    }

    /// Continues a paused or failed download. Parts with resume data pick
    /// up where they stopped; a failed book starts its files afresh.
    func resume(id: String, allowsCellular: Bool? = nil) {
        guard var record = store.record(for: id), record.status == .paused || record.status == .failed else { return }
        if record.parts == nil { record.parts = record.resolvedParts }
        let wasFailed = record.status == .failed
        record.parts = record.parts?.map { part in
            var part = part
            if part.state != .complete { part.state = .queued }
            if wasFailed { part.attempts = 0 }
            return part
        }
        if let allowsCellular { record.allowsCellular = allowsCellular }
        refreshedAfter401 = refreshedAfter401.filter { $0.recordID != id }
        record.status = .queued
        record.lastError = nil
        store.upsert(record)
        pump()
    }

    /// Stops the book and removes everything downloaded for it. The record
    /// stays, paused, so the book shows as not downloaded.
    func cancel(id: String) {
        stopTransfers(recordID: id)
        store.removeResumeData(recordID: id)
        guard var record = store.record(for: id) else { return }
        store.removeFiles(for: record)
        record.parts = record.parts?.map { part in
            var part = part
            part.state = .queued
            part.downloadedBytes = 0
            part.attempts = 0
            return part
        }
        record.progressHighWater = nil
        record.recomputeBytes()
        record.status = .paused
        record.completedAt = nil
        store.upsert(record)
        pump()
    }

    /// Stops the book and deletes its record, files and resume data.
    func remove(id: String) {
        stopTransfers(recordID: id)
        tokens.removeValue(forKey: id)
        store.remove(id: id)
        pump()
    }

    /// Stops every transfer and deletes every download. Progress and
    /// library data, which live outside the downloads folder, are kept.
    func removeAll() {
        for id in Set(running.keys.map(\.recordID)) { stopTransfers(recordID: id) }
        waitingToRetry.removeAll()
        awaitingResumeData.removeAll()
        refreshedAfter401.removeAll()
        tokens.removeAll()
        store.removeAll()
    }

    /// True when downloading `bytes` more would leave less than 1 GB free.
    func isLowStorage(forBytes bytes: Int64) -> Bool {
        store.isLowStorage(forBytes: bytes)
    }

    /// Number of transfers in flight, for tests and diagnostics.
    var activeTransferCount: Int { running.count }

    private func stopTransfers(recordID: String) {
        for (key, taskID) in running where key.recordID == recordID {
            running.removeValue(forKey: key)
            if localTaskIDs.remove(taskID) == nil {
                transport.cancel(taskID: taskID, producingResumeData: false) { _ in }
            }
        }
        waitingToRetry = waitingToRetry.filter { $0.recordID != recordID }
        awaitingResumeData = awaitingResumeData.filter { $0.recordID != recordID }
    }

    // MARK: - Scheduling

    /// Starts queued parts, oldest book first and in playback order within
    /// a book, until every slot is taken.
    private func pump() {
        guard hasAdoptedExistingTasks else { return }
        let books = store.records.values
            .filter(\.isActive)
            .sorted { $0.startedAt != $1.startedAt ? $0.startedAt < $1.startedAt : $0.id < $1.id }
        for book in books {
            for part in book.resolvedParts where part.state == .queued {
                guard running.count < maxConcurrentTransfers else { break }
                let key = PartKey(recordID: book.id, partIndex: part.index)
                if waitingToRetry.contains(key) || awaitingResumeData.contains(key) || running[key] != nil { continue }
                startTransfer(key)
            }
        }
        refreshBookStatuses()
    }

    /// A book with a file in flight is `downloading`; one whose files are
    /// all waiting is `queued`.
    private func refreshBookStatuses() {
        for book in store.records.values where book.isActive {
            let busy = running.keys.contains { $0.recordID == book.id }
            let status: DownloadRecord.Status = busy ? .downloading : .queued
            if book.status != status {
                var record = book
                record.status = status
                store.upsert(record)
            }
        }
    }

    private func startTransfer(_ key: PartKey) {
        guard var record = store.record(for: key.recordID), record.isActive else { return }
        if record.parts == nil { record.parts = record.resolvedParts }
        guard let position = record.parts?.firstIndex(where: { $0.index == key.partIndex }),
              let part = record.parts?[position], part.state == .queued
        else { return }
        guard let urlString = part.remoteURL ?? (position == 0 ? record.remoteURL : nil),
              let url = URL(string: urlString)
        else {
            failBook(key.recordID, message: "This download is missing its file address; download the book again")
            return
        }
        record.parts?[position].state = .downloading
        record.status = .downloading
        store.upsert(record)

        let tag = TaskTag(recordID: key.recordID, partIndex: key.partIndex).encoded
        if let source = localSourceProvider?(url), source.isFileURL {
            copyLocalSource(source, key: key, tag: tag)
            return
        }

        var request = URLRequest(url: url)
        request.allowsCellularAccess = record.allowsCellular ?? false
        for (name, value) in extraHeaders() { request.setValue(value, forHTTPHeaderField: name) }
        if let token = tokens[key.recordID], !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let resumeData = store.resumeData(recordID: key.recordID, partIndex: key.partIndex)
        if resumeData != nil {
            // Consumed: the new transfer leaves fresh resume data if it
            // fails again.
            store.removeResumeData(recordID: key.recordID, partIndex: key.partIndex)
        }
        running[key] = transport.start(request, resumeData: resumeData, tag: tag)
    }

    private func copyLocalSource(_ source: URL, key: PartKey, tag: String) {
        let taskID = nextLocalTaskID
        nextLocalTaskID -= 1
        running[key] = taskID
        localTaskIDs.insert(taskID)
        Task { @MainActor [weak self] in
            let staged = await Self.stageCopy(of: source)
            guard let self else {
                if let staged { try? FileManager.default.removeItem(at: staged.url) }
                return
            }
            if let staged {
                self.handle(.finished(taskID: taskID, tag: tag, file: staged.url, statusCode: nil, expectedBytes: staged.size))
            } else {
                self.handle(.failed(
                    taskID: taskID,
                    tag: tag,
                    failure: DownloadTransportFailure(domain: NSCocoaErrorDomain, code: NSFileReadUnknownError, message: "Couldn't copy the local audio file"),
                    resumeData: nil
                ))
            }
        }
    }

    /// Copies off the main actor into a staging file, like a transfer's.
    private nonisolated static func stageCopy(of source: URL) async -> (url: URL, size: Int64)? {
        let fm = FileManager.default
        let staged = fm.temporaryDirectory.appendingPathComponent("download-\(UUID().uuidString)")
        guard (try? fm.copyItem(at: source, to: staged)) != nil else { return nil }
        let size = (try? fm.attributesOfItem(atPath: staged.path)[.size] as? NSNumber)?.int64Value ?? 0
        return (staged, size)
    }

    // MARK: - Relaunch

    /// Reattaches transfers the system kept running while the app was
    /// gone and starts parts that were queued. Parts marked downloading
    /// with no transfer behind them are requeued after `relaunchGrace`, by
    /// which time the system has delivered any completion that happened
    /// while the app was dead.
    private func adoptExistingTasks() {
        transport.existingTasks { [weak self] existing in
            guard let self else { return }
            for task in existing {
                guard let tag = TaskTag(task.tag) else { continue }
                let key = PartKey(recordID: tag.recordID, partIndex: tag.partIndex)
                guard var record = self.store.record(for: tag.recordID), record.isActive, self.running[key] == nil else {
                    self.transport.cancel(taskID: task.id, producingResumeData: false) { _ in }
                    continue
                }
                if record.parts == nil { record.parts = record.resolvedParts }
                guard let position = record.parts?.firstIndex(where: { $0.index == tag.partIndex }),
                      record.parts?[position].state != .complete
                else {
                    self.transport.cancel(taskID: task.id, producingResumeData: false) { _ in }
                    continue
                }
                record.parts?[position].state = .downloading
                self.store.upsert(record)
                self.running[key] = task.id
            }
            self.hasAdoptedExistingTasks = true
            self.pump()
            Task { @MainActor [weak self] in
                guard let grace = self?.relaunchGrace else { return }
                if grace > 0 { try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000)) }
                self?.requeueStrandedParts()
            }
        }
    }

    private func requeueStrandedParts() {
        for book in store.records.values where book.isActive {
            var record = book
            if record.parts == nil { record.parts = record.resolvedParts }
            var changed = book.parts == nil
            for position in record.parts?.indices ?? (0..<0) {
                guard let part = record.parts?[position], part.state == .downloading else { continue }
                if running[PartKey(recordID: book.id, partIndex: part.index)] == nil {
                    record.parts?[position].state = .queued
                    changed = true
                }
            }
            if changed { store.upsert(record) }
        }
        pump()
    }

    // MARK: - Transfer events

    private func handle(_ event: DownloadTransportEvent) {
        switch event {
        case let .progress(taskID, tag, written, expected):
            guard let (key, _) = accept(taskID: taskID, tag: tag) else { return }
            updateProgress(key, written: written, expected: expected)
        case let .finished(taskID, tag, file, statusCode, expectedBytes):
            guard let (key, isLocal) = accept(taskID: taskID, tag: tag) else {
                if let file { try? FileManager.default.removeItem(at: file) }
                return
            }
            running.removeValue(forKey: key)
            finish(key, file: file, statusCode: statusCode, responseBytes: expectedBytes, isLocal: isLocal)
            pump()
        case let .failed(taskID, tag, failure, resumeData):
            guard let (key, _) = accept(taskID: taskID, tag: tag) else { return }
            running.removeValue(forKey: key)
            if let resumeData { store.saveResumeData(resumeData, recordID: key.recordID, partIndex: key.partIndex) }
            if failure.isTransient {
                retry(key, reason: failure.message)
            } else {
                failBook(key.recordID, message: failure.message)
            }
            pump()
        }
    }

    /// The part an event belongs to, or nil for a stale event: one from a
    /// transfer that was cancelled, replaced by a retry, or whose book is
    /// no longer downloading. A transfer from an earlier launch is adopted
    /// when its part is still marked downloading with nothing running.
    private func accept(taskID: Int, tag: String) -> (PartKey, isLocal: Bool)? {
        guard let tag = TaskTag(tag), let record = store.record(for: tag.recordID), record.isActive else { return nil }
        let key = PartKey(recordID: tag.recordID, partIndex: tag.partIndex)
        guard let part = record.resolvedParts.first(where: { $0.index == tag.partIndex }) else { return nil }
        if let current = running[key] {
            guard current == taskID else { return nil }
        } else {
            guard part.state == .downloading, taskID >= 0 else { return nil }
            running[key] = taskID
        }
        return (key, localTaskIDs.remove(taskID) != nil)
    }

    private func updateProgress(_ key: PartKey, written: Int64, expected: Int64?) {
        guard var record = store.record(for: key.recordID) else { return }
        if record.parts == nil { record.parts = record.resolvedParts }
        guard let position = record.parts?.firstIndex(where: { $0.index == key.partIndex }),
              var part = record.parts?[position]
        else { return }
        if part.totalBytes == nil, let expected, expected > 0 { part.totalBytes = expected }
        let capped = part.totalBytes.map { min(written, $0) } ?? written
        // Bytes shown only grow: a retry that starts over from zero leaves
        // the bar where it was until it catches up.
        part.downloadedBytes = max(part.downloadedBytes, max(capped, 0))
        record.parts?[position] = part
        record.recomputeBytes()
        store.upsert(record, persist: false)
    }

    private func finish(_ key: PartKey, file: URL?, statusCode: Int?, responseBytes: Int64?, isLocal: Bool) {
        let fm = FileManager.default
        guard var record = store.record(for: key.recordID) else {
            if let file { try? fm.removeItem(at: file) }
            return
        }
        if record.parts == nil { record.parts = record.resolvedParts }
        guard let partPosition = record.parts?.firstIndex(where: { $0.index == key.partIndex }),
              let part = record.parts?[partPosition]
        else {
            if let file { try? fm.removeItem(at: file) }
            return
        }

        // A download task "succeeds" on any HTTP response, so an error
        // page would otherwise be saved as the audio file.
        if let statusCode, !(200..<300).contains(statusCode) {
            if let file { try? fm.removeItem(at: file) }
            store.removeResumeData(recordID: key.recordID, partIndex: key.partIndex)
            switch statusCode {
            case 401:
                handleUnauthorized(key)
            case 404:
                failBook(key.recordID, message: "An audio file of this book is no longer on the server (HTTP 404)")
            case 403:
                failBook(key.recordID, message: "Server rejected the download (HTTP 403)")
            case 408, 429, 500...599:
                retry(key, reason: "Server returned HTTP \(statusCode)")
            default:
                failBook(key.recordID, message: "Server returned HTTP \(statusCode)")
            }
            return
        }
        guard let file else {
            retry(key, reason: "Couldn't stage the downloaded file")
            return
        }
        let received = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        // A local copy is checked against its source, not the server's size.
        let expected = isLocal ? responseBytes : (part.expectedBytes ?? responseBytes)
        if let expected, received != expected {
            try? fm.removeItem(at: file)
            retry(key, reason: "Received \(received) of \(expected) bytes")
            return
        }
        let dest = store.localURL(for: part)
        try? fm.removeItem(at: dest)
        do {
            try fm.moveItem(at: file, to: dest)
        } catch {
            try? fm.removeItem(at: file)
            failBook(key.recordID, message: "Couldn't save the downloaded file: \(error.localizedDescription)")
            return
        }
        store.removeResumeData(recordID: key.recordID, partIndex: key.partIndex)
        record.parts?[partPosition].state = .complete
        record.parts?[partPosition].totalBytes = received
        record.parts?[partPosition].downloadedBytes = received
        record.parts?[partPosition].attempts = 0
        record.recomputeBytes()
        if record.parts?.allSatisfy(\.isComplete) ?? false {
            record.status = .completed
            record.completedAt = .now
            record.lastError = nil
            record.downloadedBytes = record.totalBytes ?? record.downloadedBytes
            record.progressHighWater = 1
            tokens.removeValue(forKey: record.id)
        }
        store.upsert(record)
    }

    /// Refreshes the token once per file, then retries straight away.
    private func handleUnauthorized(_ key: PartKey) {
        guard let refreshToken, !refreshedAfter401.contains(key) else {
            failBook(key.recordID, message: "Server rejected the download (HTTP 401); sign in again")
            return
        }
        refreshedAfter401.insert(key)
        setPartState(key, .queued)
        waitingToRetry.insert(key)
        let rejected = tokens[key.recordID]
        Task { @MainActor [weak self] in
            let fresh = await refreshToken(rejected)
            guard let self, self.waitingToRetry.remove(key) != nil else { return }
            guard let fresh, !fresh.isEmpty else {
                self.failBook(key.recordID, message: "Server rejected the download (HTTP 401); sign in again")
                return
            }
            self.tokens[key.recordID] = fresh
            self.pump()
        }
    }

    /// Requeues the part after a backoff, or fails the book once the part
    /// has used its retries.
    private func retry(_ key: PartKey, reason: String) {
        guard var record = store.record(for: key.recordID),
              let position = record.parts?.firstIndex(where: { $0.index == key.partIndex })
        else {
            failBook(key.recordID, message: reason)
            return
        }
        let attempt = (record.parts?[position].attempts ?? 0) + 1
        guard attempt <= maxRetries else {
            failBook(key.recordID, message: "\(reason); gave up after \(maxRetries) retries")
            return
        }
        record.parts?[position].attempts = attempt
        record.parts?[position].state = .queued
        record.lastError = "\(reason); retrying"
        store.upsert(record)
        waitingToRetry.insert(key)
        let delay = max(retryDelay(attempt), 0)
        Task { @MainActor [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard let self, self.waitingToRetry.remove(key) != nil else { return }
            self.pump()
        }
    }

    private func setPartState(_ key: PartKey, _ state: DownloadPart.State) {
        guard var record = store.record(for: key.recordID),
              let position = record.parts?.firstIndex(where: { $0.index == key.partIndex })
        else { return }
        record.parts?[position].state = state
        store.upsert(record)
    }

    /// Fails the whole book: one missing file makes it unplayable, so the
    /// remaining transfers stop and the files and resume data go.
    private func failBook(_ recordID: String, message: String) {
        stopTransfers(recordID: recordID)
        store.removeResumeData(recordID: recordID)
        guard var record = store.record(for: recordID) else { return }
        store.removeFiles(for: record)
        if record.parts == nil { record.parts = record.resolvedParts }
        record.parts = record.parts?.map { part in
            var part = part
            part.state = .failed
            part.downloadedBytes = 0
            return part
        }
        record.progressHighWater = nil
        record.recomputeBytes()
        record.status = .failed
        record.lastError = message
        record.completedAt = nil
        store.upsert(record)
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
