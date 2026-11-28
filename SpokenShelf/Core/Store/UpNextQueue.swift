import Foundation
import Observation

/// Up Next: an ordered, device-local list of books to play after the
/// current one. Persisted in the library database.
@Observable
@MainActor
final class UpNextQueue {
    private(set) var itemIDs: [String] = []
    @ObservationIgnored private let database: LibraryDatabase

    init(database: LibraryDatabase) {
        self.database = database
        itemIDs = (try? database.reader.query("SELECT itemId FROM queue ORDER BY position") { $0.text(0) }) ?? []
    }

    func contains(_ id: String) -> Bool { itemIDs.contains(id) }

    /// Adds to the end; a book already queued keeps its place.
    func append(_ id: String) {
        guard !itemIDs.contains(id) else { return }
        itemIDs.append(id)
        persist()
    }

    /// Puts the book first.
    func playNext(_ id: String) {
        itemIDs.removeAll { $0 == id }
        itemIDs.insert(id, at: 0)
        persist()
    }

    func remove(_ id: String) {
        itemIDs.removeAll { $0 == id }
        persist()
    }

    func move(from source: IndexSet, to destination: Int) {
        itemIDs.move(fromOffsets: source, toOffset: destination)
        persist()
    }

    func remove(atOffsets offsets: IndexSet) {
        itemIDs.remove(atOffsets: offsets)
        persist()
    }

    /// Takes the first book off the queue.
    func popFirst() -> String? {
        guard !itemIDs.isEmpty else { return nil }
        let first = itemIDs.removeFirst()
        persist()
        return first
    }

    func removeAll() {
        itemIDs = []
        persist()
    }

    private func persist() {
        let ids = itemIDs
        try? database.writer.transaction {
            try database.writer.run("DELETE FROM queue")
            try database.writer.runMany(
                "INSERT INTO queue (itemId, position) VALUES (?, ?)",
                ids.enumerated().map { [.text($0.element), .int(Int64($0.offset))] }
            )
        }
    }
}
