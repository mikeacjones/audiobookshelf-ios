import Foundation

/// When a finished book's download is removed automatically.
public enum RemoveFinished: String, CaseIterable, Codable, Sendable {
    case never
    case immediately
    case afterOneDay
    case afterSevenDays

    public static let `default`: RemoveFinished = .afterOneDay

    /// How long after the book was finished its files are kept, or nil to
    /// keep them until the user removes them.
    public var delay: TimeInterval? {
        switch self {
        case .never: return nil
        case .immediately: return 0
        case .afterOneDay: return 24 * 60 * 60
        case .afterSevenDays: return 7 * 24 * 60 * 60
        }
    }
}

/// Removes downloads of books finished since they were downloaded. The
/// app runs `sweep` on launch and
/// on returning to the foreground, passing when each book was finished
/// (from server or local progress) and the book loaded in the player,
/// which is never removed.
///
/// Books still downloading are skipped: their transfers belong to the
/// `DownloadManager`, and a later sweep removes them once they finish.
@MainActor
public struct DownloadCleanup {
    public let store: DownloadStore
    public var policy: RemoveFinished

    public init(store: DownloadStore, policy: RemoveFinished = .default) {
        self.store = store
        self.policy = policy
    }

    /// Removes each finished book whose delay has passed, record and files
    /// together. Returns the removed ids.
    @discardableResult
    public func sweep(finishedAt: [String: Date], loadedItemID: String?, now: Date = .now) -> [String] {
        guard let delay = policy.delay else { return [] }
        let due = removable(finishedAt: finishedAt, loadedItemID: loadedItemID, onlyFinishedSinceDownloaded: true)
            .filter { now.timeIntervalSince($0.finished) >= delay }
            .map(\.id)
        for id in due { store.remove(id: id) }
        return due
    }

    /// For a low-disk-space prompt: removes finished books regardless of
    /// the policy's delay, longest-finished first, until `bytesNeeded` is
    /// freed (or every finished book when nil). Returns the removed ids.
    @discardableResult
    public func removeFinishedFirst(finishedAt: [String: Date], loadedItemID: String?, bytesNeeded: Int64? = nil) -> [String] {
        var freed: Int64 = 0
        var removed: [String] = []
        for candidate in removable(finishedAt: finishedAt, loadedItemID: loadedItemID) {
            if let bytesNeeded, freed >= bytesNeeded { break }
            if let record = store.record(for: candidate.id) {
                freed &+= store.bytesOnDisk(for: record)
            }
            store.remove(id: candidate.id)
            removed.append(candidate.id)
        }
        return removed
    }

    /// Bytes `removeFinishedFirst` could free, for the prompt's wording.
    public func reclaimableBytes(finishedAt: [String: Date], loadedItemID: String?) -> Int64 {
        removable(finishedAt: finishedAt, loadedItemID: loadedItemID).reduce(0) { total, candidate in
            guard let record = store.record(for: candidate.id) else { return total }
            return total &+ store.bytesOnDisk(for: record)
        }
    }

    /// - Parameter onlyFinishedSinceDownloaded: for the automatic sweep.
    ///   Freeing space when the disk is low takes every finished book.
    private func removable(finishedAt: [String: Date], loadedItemID: String?,
                           onlyFinishedSinceDownloaded: Bool = false) -> [(id: String, finished: Date)] {
        finishedAt
            .compactMap { id, finished -> (id: String, finished: Date)? in
                guard id != loadedItemID, let record = store.record(for: id), !record.isActive else { return nil }
                // Only a book finished since it was downloaded. One that
                // was already finished when the listener asked for it
                // (a whole series, to hear again) was downloaded to be
                // kept, not to be cleared away at the next sweep.
                if onlyFinishedSinceDownloaded, finished <= record.startedAt { return nil }
                return (id, finished)
            }
            .sorted { $0.finished != $1.finished ? $0.finished < $1.finished : $0.id < $1.id }
    }
}
