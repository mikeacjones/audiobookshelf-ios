import Foundation

/// Manages URLSession download tasks for audiobook files. Uses a background-
/// friendly configuration so downloads can continue while the app is
/// suspended. On completion, moves the temp file into the downloads directory
/// and updates the DownloadStore.
@MainActor
final class DownloadManager: NSObject {
    let store: DownloadStore
    private var session: URLSession!
    private var tasks: [String: URLSessionDownloadTask] = [:]
    private var taskRecordIDs: [Int: String] = [:]

    init(store: DownloadStore, identifier: String = "tv.cruzjones.spokenshelf.downloads") {
        self.store = store
        super.init()
        let config = URLSessionConfiguration.background(withIdentifier: identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsCellularAccess = true
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func start(item: LibraryItem, audioURL: URL, fileName: String, coverURL: URL? = nil, chapters: [BookChapter]? = nil) {
        let record = DownloadRecord(
            id: item.id,
            title: item.title,
            author: item.authorName,
            duration: item.duration,
            fileName: fileName,
            remoteURL: audioURL.absoluteString,
            totalBytes: nil,
            downloadedBytes: 0,
            status: .queued,
            lastError: nil,
            startedAt: .now,
            completedAt: nil,
            cachedItem: item,
            chapters: chapters
        )
        store.upsert(record)
        if let coverURL {
            Task { _ = await CoverImageCache.shared.load(coverURL) }
        }

        let task = session.downloadTask(with: audioURL)
        tasks[item.id] = task
        taskRecordIDs[task.taskIdentifier] = item.id
        task.resume()
        var inProgress = record
        inProgress.status = .downloading
        store.upsert(inProgress)
    }

    func cancel(id: String) {
        tasks[id]?.cancel()
        tasks.removeValue(forKey: id)
        if var rec = store.record(for: id) {
            rec.status = .paused
            store.upsert(rec)
        }
    }

    func remove(id: String) {
        cancel(id: id)
        store.remove(id: id)
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let taskID = downloadTask.taskIdentifier
        Task { @MainActor in
            guard let recordID = self.taskRecordIDs[taskID], var rec = self.store.record(for: recordID) else { return }
            rec.downloadedBytes = totalBytesWritten
            rec.totalBytes = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : rec.totalBytes
            self.store.upsert(rec)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let taskID = downloadTask.taskIdentifier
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
            guard let recordID = self.taskRecordIDs[taskID], var rec = self.store.record(for: recordID) else { return }
            guard let tempCopy else {
                rec.status = .failed
                rec.lastError = "Couldn't stage downloaded file"
                self.store.upsert(rec)
                self.cleanupTask(recordID: recordID, taskID: taskID)
                return
            }
            let dest = self.store.localURL(for: rec)
            let fm = FileManager.default
            try? fm.removeItem(at: dest)
            do {
                try fm.moveItem(at: tempCopy, to: dest)
                rec.status = .completed
                rec.completedAt = .now
                rec.downloadedBytes = rec.totalBytes ?? rec.downloadedBytes
            } catch {
                rec.status = .failed
                rec.lastError = error.localizedDescription
            }
            self.store.upsert(rec)
            self.cleanupTask(recordID: recordID, taskID: taskID)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let taskID = task.taskIdentifier
        Task { @MainActor in
            guard let recordID = self.taskRecordIDs[taskID], var rec = self.store.record(for: recordID), rec.status != .completed else { return }
            rec.status = .failed
            rec.lastError = error.localizedDescription
            self.store.upsert(rec)
            self.cleanupTask(recordID: recordID, taskID: taskID)
        }
    }

    private func cleanupTask(recordID: String, taskID: Int) {
        tasks.removeValue(forKey: recordID)
        taskRecordIDs.removeValue(forKey: taskID)
    }
}
