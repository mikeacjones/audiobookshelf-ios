import Foundation

/// One saved position, with the listening time since the previous one.
struct JournalEntry: Hashable, Sendable {
    let seq: Int64
    let itemID: String
    let position: Double
    let duration: Double
    /// Milliseconds since 1970, like the server's timestamps.
    let wallTime: Int64
    /// Seconds of audio heard since the previous entry for this book.
    let listened: Double
    /// The server playback session the entry was recorded in, if one was
    /// open.
    let sessionID: String?
    let sessionOpen: Bool
    let isFinished: Bool
    let synced: Bool
}

/// A stretch of listening recorded without a live server session, in the
/// shape `POST /api/session/local-all` accepts.
struct LocalSessionPayload: Codable, Equatable, Sendable {
    let id: String
    let libraryId: String?
    let libraryItemId: String
    let episodeId: String?
    let mediaType: String
    let displayTitle: String
    let displayAuthor: String
    let duration: Double
    let playMethod: Int
    let mediaPlayer: String
    let deviceInfo: DeviceInfoPayload
    let timeListening: Double
    let startTime: Double
    let currentTime: Double
    let startedAt: Int64
    let updatedAt: Int64
    let date: String
    let dayOfWeek: String

    struct DeviceInfoPayload: Codable, Equatable, Sendable {
        let deviceId: String
        let clientName: String
        let clientVersion: String
        let manufacturer: String
        let model: String
    }

    /// The server's "local" play method.
    static let localPlayMethod = 3
}

struct LocalSessionsRequest: Encodable {
    let sessions: [LocalSessionPayload]
}

struct LocalSessionsResponse: Decodable {
    struct Result: Decodable {
        let id: String
        let success: Bool
        let error: String?
    }
    let results: [Result]
}

/// Append-only record of every position save. This is what makes progress
/// impossible to lose: an entry is marked synced only by a 2xx answer to
/// the request that carried it, so a failed, interrupted or rejected sync
/// leaves it to be sent again.
final class ProgressJournal: Sendable {
    private let database: LibraryDatabase

    /// A gap this long between entries starts a new offline stretch.
    static let stretchGap: Int64 = 10 * 60 * 1000

    init(database: LibraryDatabase) {
        self.database = database
    }

    @discardableResult
    func append(itemID: String, position: Double, duration: Double, listened: Double,
                sessionID: String?, sessionOpen: Bool, isFinished: Bool = false,
                wallTime: Int64 = PlaybackProgressStore.nowMillis()) -> Int64 {
        do {
            try database.writer.run(
                """
                INSERT INTO journal (itemId, position, duration, wallTime, listened, sessionId, sessionOpen, isFinished, synced)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0)
                """,
                [.text(itemID), .double(position), .double(duration), .int(wallTime), .double(max(listened, 0)),
                 SQLValue(sessionID), SQLValue(sessionOpen), SQLValue(isFinished)]
            )
            return database.writer.lastInsertRowID
        } catch {
            DiagnosticsLog.shared.record("Journal append failed: \(error)")
            return -1
        }
    }

    func unsynced(itemID: String? = nil) -> [JournalEntry] {
        let sql = "SELECT seq, itemId, position, duration, wallTime, listened, sessionId, sessionOpen, isFinished, synced FROM journal WHERE synced = 0"
            + (itemID == nil ? "" : " AND itemId = ?") + " ORDER BY seq"
        return (try? database.writer.query(sql, itemID.map { [.text($0)] } ?? [], Self.entry(from:))) ?? []
    }

    func latest(itemID: String) -> JournalEntry? {
        try? database.writer.query(
            "SELECT seq, itemId, position, duration, wallTime, listened, sessionId, sessionOpen, isFinished, synced FROM journal WHERE itemId = ? ORDER BY seq DESC LIMIT 1",
            [.text(itemID)], Self.entry(from:)
        ).first
    }

    func all() -> [JournalEntry] {
        (try? database.writer.query(
            "SELECT seq, itemId, position, duration, wallTime, listened, sessionId, sessionOpen, isFinished, synced FROM journal ORDER BY seq",
            [], Self.entry(from:)
        )) ?? []
    }

    func markSynced(_ seqs: [Int64]) {
        guard !seqs.isEmpty else { return }
        try? database.writer.transaction {
            try database.writer.runMany("UPDATE journal SET synced = 1 WHERE seq = ?", seqs.map { [.int($0)] })
        }
    }

    /// Drops synced entries except the newest per book, which is kept as
    /// the record of where the book was left.
    func compact() {
        try? database.writer.run(
            "DELETE FROM journal WHERE synced = 1 AND seq NOT IN (SELECT MAX(seq) FROM journal GROUP BY itemId)"
        )
    }

    private static func entry(from row: SQLRow) -> JournalEntry {
        JournalEntry(
            seq: row.int(0), itemID: row.text(1), position: row.double(2), duration: row.double(3),
            wallTime: row.int(4), listened: row.double(5), sessionID: row.optionalText(6),
            sessionOpen: row.bool(7), isFinished: row.bool(8), synced: row.bool(9)
        )
    }

    // MARK: - Offline stretches

    /// Groups unsynced entries into listening stretches per book: entries
    /// closer together than `stretchGap`. Each stretch becomes one local
    /// session whose listening time is the sum of its entries'.
    static func stretches(from entries: [JournalEntry]) -> [[JournalEntry]] {
        var result: [[JournalEntry]] = []
        var open: [String: Int] = [:]
        for entry in entries.sorted(by: { $0.seq < $1.seq }) {
            if let index = open[entry.itemID], let last = result[index].last, entry.wallTime - last.wallTime <= stretchGap {
                result[index].append(entry)
            } else {
                open[entry.itemID] = result.count
                result.append([entry])
            }
        }
        return result
    }

    static func payload(for stretch: [JournalEntry], item: LibraryItem?, deviceID: String, calendar: Calendar = .current) -> LocalSessionPayload? {
        guard let first = stretch.first, let last = stretch.last else { return nil }
        let listened = stretch.reduce(0) { $0 + $1.listened }
        let startedAt = first.wallTime - Int64(first.listened * 1000)
        let start = Date(timeIntervalSince1970: Double(startedAt) / 1000)
        let day = DateFormatter()
        day.calendar = calendar
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let weekday = DateFormatter()
        weekday.locale = Locale(identifier: "en_US_POSIX")
        weekday.dateFormat = "EEEE"
        // A stable id per stretch, so a retried upload updates the same
        // session on the server instead of adding a second one.
        let id = "local-\(first.itemID.prefix(36))-\(first.seq)"
        return LocalSessionPayload(
            id: id,
            libraryId: item?.libraryId,
            libraryItemId: first.itemID,
            episodeId: nil,
            mediaType: "book",
            displayTitle: item?.title ?? "",
            displayAuthor: item?.authorName ?? "",
            duration: last.duration,
            playMethod: LocalSessionPayload.localPlayMethod,
            mediaPlayer: "avfoundation",
            deviceInfo: .init(deviceId: deviceID, clientName: "SpokenShelf", clientVersion: StartSessionRequest.appVersion,
                              manufacturer: "Apple", model: "iPhone"),
            timeListening: listened,
            startTime: max(first.position - first.listened, 0),
            currentTime: last.position,
            startedAt: startedAt,
            updatedAt: last.wallTime,
            date: day.string(from: start),
            dayOfWeek: weekday.string(from: start)
        )
    }
}

/// How far to rewind when playback resumes after a pause, so the listener
/// picks the thread back up.
enum SmartRewind {
    /// Under 10 s: nothing; to 1 min: 3 s; to 10 min: 10 s; to 1 h: 20 s;
    /// beyond: 30 s.
    static func amount(pausedFor seconds: TimeInterval) -> Double {
        switch seconds {
        case ..<10: 0
        case ..<60: 3
        case ..<600: 10
        case ..<3600: 20
        default: 30
        }
    }

    /// The position to resume at: rewound by the table, never before the
    /// start of the chapter `position` is in.
    static func resumePosition(from position: Double, pausedFor seconds: TimeInterval, chapters: [BookChapter]) -> Double {
        let rewind = amount(pausedFor: seconds)
        guard rewind > 0 else { return position }
        let floor = PlayerEngine.chapter(at: position, in: chapters)?.start ?? 0
        return max(position - rewind, floor, 0)
    }
}

/// The moment playback last paused, persisted so smart rewind also applies
/// after a relaunch. Cleared when a seek or chapter change caused the
/// pause, or when playback resumes.
struct PauseMarker {
    private let defaults: UserDefaults
    private static let timeKey = "player.pausedAt"
    private static let itemKey = "player.pausedItem"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func set(itemID: String, at date: Date) {
        defaults.set(date.timeIntervalSince1970, forKey: Self.timeKey)
        defaults.set(itemID, forKey: Self.itemKey)
    }

    func pausedAt(itemID: String) -> Date? {
        guard defaults.string(forKey: Self.itemKey) == itemID,
              let t = defaults.object(forKey: Self.timeKey) as? Double else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    func clear() {
        defaults.removeObject(forKey: Self.timeKey)
        defaults.removeObject(forKey: Self.itemKey)
    }
}
