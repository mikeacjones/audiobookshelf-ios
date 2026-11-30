import Foundation

public struct PlaybackProgressRecord: Codable, Hashable {
    public let itemId: String
    public var duration: Double
    public var currentTime: Double
    public var progress: Double
    public var isFinished: Bool
    public var updatedAt: Int64
    public var pendingSync: Bool

    /// The record as the server is told of it. A place in a book that
    /// is not finished is sent without saying "not finished": the
    /// server takes those words, for a book it has as finished, as
    /// "start it over", and puts it at nought whatever place comes with
    /// them. Sent the place alone, it takes the book as in progress
    /// there. Only a book at its very start says so outright.
    public var update: MediaProgressUpdate {
        MediaProgressUpdate(
            duration: duration,
            currentTime: currentTime,
            progress: progress,
            isFinished: isFinished ? true : (currentTime > 0 ? nil : false)
        )
    }

    public var mediaProgress: MediaProgress {
        MediaProgress(
            id: "local-\(itemId)",
            libraryItemId: itemId,
            episodeId: nil,
            duration: duration,
            progress: progress,
            currentTime: currentTime,
            isFinished: isFinished,
            hideFromContinueListening: nil,
            lastUpdate: updatedAt,
            startedAt: updatedAt,
            finishedAt: isFinished ? updatedAt : nil
        )
    }
}

@MainActor
public final class PlaybackProgressStore {
    public private(set) var records: [String: PlaybackProgressRecord] = [:]
    private let directory: URL
    private let metadataURL: URL

    public init(directory: URL = PlaybackProgressStore.defaultDirectory()) {
        self.directory = directory
        self.metadataURL = directory.appendingPathComponent("playback-progress.json")
        load()
    }

    public nonisolated static func defaultDirectory() -> URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return support.appendingPathComponent("PlaybackProgress", isDirectory: true)
    }

    public func record(for itemId: String) -> PlaybackProgressRecord? {
        records[itemId]
    }

    public var pendingRecords: [PlaybackProgressRecord] {
        records.values.filter(\.pendingSync).sorted { $0.updatedAt < $1.updatedAt }
    }

    @discardableResult
    public func save(
        itemId: String,
        duration: Double,
        currentTime: Double,
        isFinished: Bool,
        pendingSync: Bool,
        updatedAt: Int64 = PlaybackProgressStore.nowMillis()
    ) -> PlaybackProgressRecord {
        let safeDuration = max(duration, 0)
        let lowerBoundTime = max(currentTime, 0)
        let safeTime = safeDuration > 0 ? min(lowerBoundTime, safeDuration) : lowerBoundTime
        let progress = safeDuration > 0 ? min(max(safeTime / safeDuration, 0), 1) : 0
        let record = PlaybackProgressRecord(
            itemId: itemId,
            duration: safeDuration,
            currentTime: safeTime,
            progress: isFinished ? 1 : progress,
            isFinished: isFinished,
            updatedAt: updatedAt,
            pendingSync: pendingSync
        )
        records[itemId] = record
        persist()
        return record
    }

    public func save(serverProgress: MediaProgress) {
        records[serverProgress.libraryItemId] = PlaybackProgressRecord(
            itemId: serverProgress.libraryItemId,
            duration: serverProgress.duration,
            currentTime: serverProgress.currentTime,
            progress: serverProgress.effectiveProgress,
            isFinished: serverProgress.isFinished,
            updatedAt: serverProgress.lastUpdate ?? PlaybackProgressStore.nowMillis(),
            pendingSync: false
        )
        persist()
    }

    public func merge(serverProgress: [String: MediaProgress]) {
        var changed = false
        for progress in serverProgress.values {
            let serverUpdatedAt = progress.lastUpdate ?? PlaybackProgressStore.nowMillis()
            if let local = records[progress.libraryItemId],
               local.pendingSync || local.updatedAt > serverUpdatedAt {
                continue
            }
            records[progress.libraryItemId] = PlaybackProgressRecord(
                itemId: progress.libraryItemId,
                duration: progress.duration,
                currentTime: progress.currentTime,
                progress: progress.effectiveProgress,
                isFinished: progress.isFinished,
                updatedAt: serverUpdatedAt,
                pendingSync: false
            )
            changed = true
        }
        if changed { persist() }
    }

    public func markSynced(itemId: String) {
        guard var record = records[itemId] else { return }
        record.pendingSync = false
        records[itemId] = record
        persist()
    }

    public nonisolated static func nowMillis() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(Array(records.values))
            // Made when there is something to keep, not when the store is.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: metadataURL, options: .atomic)
        } catch {
            #if DEBUG
            print("[PlaybackProgressStore] persist failed: \(error)")
            #endif
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL) else { return }
        do {
            let list = try JSONDecoder().decode([PlaybackProgressRecord].self, from: data)
            records = Dictionary(uniqueKeysWithValues: list.map { ($0.itemId, $0) })
        } catch {
            #if DEBUG
            print("[PlaybackProgressStore] load failed: \(error)")
            #endif
        }
    }
}
