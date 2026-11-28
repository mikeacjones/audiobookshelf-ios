import Foundation

/// A server change made while offline (or that failed to send), replayed
/// in order on the next sync.
enum PendingOperation: Codable, Equatable, Sendable {
    case progress(itemID: String, update: ProgressPatch)
    case createBookmark(itemID: String, time: Double, title: String)
    case updateBookmark(itemID: String, time: Double, title: String)
    case deleteBookmark(itemID: String, time: Double)
    /// `itemID` is the series id.
    case hideSeries(itemID: String)

    var itemID: String {
        switch self {
        case .progress(let id, _), .createBookmark(let id, _, _), .updateBookmark(let id, _, _), .deleteBookmark(let id, _), .hideSeries(let id): id
        }
    }

    var kind: String {
        switch self {
        case .progress: "progress"
        case .createBookmark: "createBookmark"
        case .updateBookmark: "updateBookmark"
        case .deleteBookmark: "deleteBookmark"
        case .hideSeries: "hideSeries"
        }
    }
}

/// `MediaProgressUpdate` as a stored value.
struct ProgressPatch: Codable, Equatable, Sendable {
    var duration: Double?
    var currentTime: Double?
    var progress: Double?
    var isFinished: Bool?
    var hideFromContinueListening: Bool?

    var update: MediaProgressUpdate {
        MediaProgressUpdate(duration: duration, currentTime: currentTime, progress: progress,
                            isFinished: isFinished, hideFromContinueListening: hideFromContinueListening)
    }
}

/// The durable queue of pending operations.
final class PendingOperations: Sendable {
    private let database: LibraryDatabase

    init(database: LibraryDatabase) {
        self.database = database
    }

    func enqueue(_ op: PendingOperation) {
        guard let data = try? JSONEncoder().encode(op) else { return }
        try? database.writer.run(
            "INSERT INTO pending_ops (kind, itemId, payload, createdAt) VALUES (?, ?, ?, ?)",
            [.text(op.kind), .text(op.itemID), .blob(data), .double(Date().timeIntervalSince1970)]
        )
    }

    func all() -> [(id: Int64, op: PendingOperation)] {
        (try? database.writer.query("SELECT id, payload FROM pending_ops ORDER BY id") { row -> (Int64, PendingOperation)? in
            guard let data = row.blob(1), let op = try? JSONDecoder().decode(PendingOperation.self, from: data) else { return nil }
            return (row.int(0), op)
        })?.compactMap { $0.map { (id: $0.0, op: $0.1) } } ?? []
    }

    var count: Int { all().count }

    func remove(_ id: Int64) {
        try? database.writer.run("DELETE FROM pending_ops WHERE id = ?", [.int(id)])
    }

    /// Sends each operation in order. Stops at the first that fails to
    /// reach the server (it and the rest stay queued); drops one the server
    /// rejects outright (4xx other than 401, 408 and 429), since sending it
    /// again can't succeed.
    func flush(using perform: @Sendable (PendingOperation) async throws -> Void) async {
        for (id, op) in all() {
            do {
                try await perform(op)
                remove(id)
            } catch APIError.http(let status, _) where (400..<500).contains(status) && ![401, 408, 429].contains(status) {
                DiagnosticsLog.shared.record("Dropped pending \(op.kind): HTTP \(status)")
                remove(id)
            } catch {
                return
            }
        }
    }
}
