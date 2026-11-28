import Foundation
import ShelfCore

struct PlaybackProgressRecord: Codable, Hashable {
    let itemId: String
    var duration: Double
    var currentTime: Double
    var progress: Double
    var isFinished: Bool
    var updatedAt: Int64
    var pendingSync: Bool

    var update: MediaProgressUpdate {
        MediaProgressUpdate(
            duration: duration,
            currentTime: currentTime,
            progress: progress,
            isFinished: isFinished
        )
    }

    var mediaProgress: MediaProgress {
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
final class PlaybackProgressStore {
    private(set) var records: [String: PlaybackProgressRecord] = [:]
    private let directory: URL
    private let metadataURL: URL

    init(directory: URL = PlaybackProgressStore.defaultDirectory()) {
        self.directory = directory
        self.metadataURL = directory.appendingPathComponent("playback-progress.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
    }

    nonisolated static func defaultDirectory() -> URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        return support.appendingPathComponent("PlaybackProgress", isDirectory: true)
    }

    func record(for itemId: String) -> PlaybackProgressRecord? {
        records[itemId]
    }

    var pendingRecords: [PlaybackProgressRecord] {
        records.values.filter(\.pendingSync).sorted { $0.updatedAt < $1.updatedAt }
    }

    @discardableResult
    func save(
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

    func save(serverProgress: MediaProgress) {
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

    func merge(serverProgress: [String: MediaProgress]) {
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

    func markSynced(itemId: String) {
        guard var record = records[itemId] else { return }
        record.pendingSync = false
        records[itemId] = record
        persist()
    }

    nonisolated static func nowMillis() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(Array(records.values))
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
