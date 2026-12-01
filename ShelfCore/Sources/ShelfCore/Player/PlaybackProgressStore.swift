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
    public let directory: URL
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

    // MARK: A late word of this device's own

    /// A place this device sent to the server, and when.
    private struct SentPlace: Codable {
        let itemId: String
        let place: Double
        let at: Int64
    }

    /// The places sent lately, kept beside the records so that another
    /// store on the same folder (the account coming back on screen, the
    /// app after a relaunch) knows them too.
    private var sentPlaces: [SentPlace] = []
    private var sentPlacesURL: URL { directory.appendingPathComponent("sent-places.json") }

    /// How far the server's stamp on a place may be from when this
    /// device sent it for the copy to be taken for this device's own.
    /// A request held up on the way arrives within its time-outs; the
    /// rest allows for the two clocks not being one clock.
    static let lateWordWindow: Int64 = 5 * 60_000

    /// This device is about to tell the server that the book stands at
    /// `place`. Noted before the request goes, because what happens to
    /// the request cannot be known from here: given up on after its
    /// time-out, or called off because the listener came back to the
    /// account, it may reach the server all the same, later, after the
    /// player has moved on and said so. The server then stands at the
    /// old place with the newer stamp, and the app would take that for
    /// another device's move and go back to it.
    public func noteSent(itemId: String, place: Double, now: Int64 = PlaybackProgressStore.nowMillis()) {
        sentPlaces.removeAll { now - $0.at > Self.lateWordWindow || ($0.itemId == itemId && abs($0.place - place) < 0.01) }
        sentPlaces.append(SentPlace(itemId: itemId, place: place, at: now))
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(sentPlaces).write(to: sentPlacesURL, options: .atomic)
    }

    /// Whether the server's copy is this device's own earlier word,
    /// arrived late: a place it sent, stamped about when it sent it,
    /// while the book has since moved on here.
    ///
    /// It cannot be told from another device putting the book at that
    /// very place within those minutes; this device's place then wins.
    public func isLateWord(_ server: MediaProgress) -> Bool {
        guard let stamp = server.lastUpdate, let local = records[server.libraryItemId] else { return false }
        return sentPlaces.contains { sent in
            sent.itemId == server.libraryItemId && abs(server.currentTime - sent.place) < 0.01
                && abs(stamp - sent.at) <= Self.lateWordWindow && abs(local.currentTime - sent.place) > 1
        }
    }

    /// Marks this device's place as still to be sent wherever the
    /// server's copy is such a late word, so that it is shown, kept and
    /// sent again over it.
    public func standOverLateWords(_ server: some Sequence<MediaProgress>) {
        var changed = false
        for copy in server where isLateWord(copy) {
            guard var record = records[copy.libraryItemId], !record.pendingSync else { continue }
            record.pendingSync = true
            records[copy.libraryItemId] = record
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
            if let sent = try? JSONDecoder().decode([SentPlace].self, from: Data(contentsOf: sentPlacesURL)) { sentPlaces = sent }
        } catch {
            #if DEBUG
            print("[PlaybackProgressStore] load failed: \(error)")
            #endif
        }
    }
}
