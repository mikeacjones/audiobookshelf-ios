import Foundation
import Observation

/// When the next book of a series is downloaded while listening to
/// the one before it.
public enum NextInSeriesDownload: String, CaseIterable, Identifiable, Sendable {
    case off, atStart, atHalf, atEighty
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .off: "Off"
        case .atStart: "When I Start a Book"
        case .atHalf: "Halfway Through"
        case .atEighty: "80% Through"
        }
    }

    /// How far through the current book playback must be; nil is never.
    public var threshold: Double? {
        switch self {
        case .off: nil
        case .atStart: 0
        case .atHalf: 0.5
        case .atEighty: 0.8
        }
    }

    public func isDue(progress: Double) -> Bool {
        guard let threshold, progress.isFinite else { return false }
        return progress >= threshold
    }
}

/// The downloads nobody asks for one at a time: a book is saved when it
/// starts playing, the next book in its series follows once the listener
/// is far enough in, neither starts when it would leave the device short
/// of space, and a finished book's files are removed after a delay.
///
/// The rules decide; they do not transfer anything. A download they want
/// is handed to `start`, which the app points at its download manager.
/// What counts as short of space is the `DownloadStore`'s to say, so a
/// device with a tighter budget gives its store a different free-space
/// provider.
@Observable
@MainActor
public final class AutomaticDownloads {
    public struct Rules: Equatable, Sendable {
        /// "Download books when I start them."
        public var onPlay: Bool
        public var nextInSeries: NextInSeriesDownload
        public var removeFinished: RemoveFinished

        public init(onPlay: Bool = true, nextInSeries: NextInSeriesDownload = .off, removeFinished: RemoveFinished = .default) {
            self.onPlay = onPlay
            self.nextInSeries = nextInSeries
            self.removeFinished = removeFinished
        }
    }

    @ObservationIgnored public var rules = Rules()
    /// Starts the transfer of a book the rules chose.
    @ObservationIgnored public var start: ((LibraryItem) -> Void)?
    /// Books whose automatic download was skipped for lack of space, so
    /// the book's page can say why and offer to make room.
    public private(set) var blockedByLowStorage: Set<String> = []

    @ObservationIgnored private let store: DownloadStore
    @ObservationIgnored private let cache: LibraryCache
    /// Books whose next-in-series download has been decided, so each is
    /// asked once however many times playback reports in.
    @ObservationIgnored private var nextInSeriesDecided: Set<String> = []

    public init(store: DownloadStore, cache: LibraryCache) {
        self.store = store
        self.cache = cache
    }

    // MARK: Starting downloads

    /// A book began playing from the server rather than from its files.
    public func bookStartedStreaming(_ item: LibraryItem) {
        guard rules.onPlay, store.record(for: item.id) == nil else { return }
        request(item)
    }

    /// Playback of `item` is at `progress` (0 to 1). Cheap enough to call
    /// on every player tick, which is what lets a change to the setting
    /// take effect in the book that is playing.
    public func playbackAdvanced(in item: LibraryItem, progress: Double) {
        guard rules.nextInSeries.isDue(progress: progress), !nextInSeriesDecided.contains(item.id) else { return }
        nextInSeriesDecided.insert(item.id)
        guard let next = cache.nextInSeries(after: item.id), store.record(for: next.id) == nil else { return }
        request(next)
    }

    /// Starts an automatic download of `item` unless it would leave the
    /// device short of space, in which case the book is remembered in
    /// `blockedByLowStorage` instead.
    public func request(_ item: LibraryItem) {
        let size = item.size ?? item.media.size ?? 0
        if size > 0, store.isLowStorage(forBytes: size) {
            blockedByLowStorage.insert(item.id)
            return
        }
        blockedByLowStorage.remove(item.id)
        start?(item)
    }

    /// The listener started this download themselves: that is theirs to
    /// decide, so the book is no longer shown as blocked.
    public func listenerRequested(_ itemID: String) {
        blockedByLowStorage.remove(itemID)
    }

    // MARK: Removing finished books

    /// When each finished book was finished, from the cache's progress.
    public var finishedAt: [String: Date] {
        var finished: [String: Date] = [:]
        for (id, p) in cache.progress where p.isFinished {
            finished[id] = Date(timeIntervalSince1970: Double(p.finishedAt ?? p.lastUpdate ?? 0) / 1000)
        }
        return finished
    }

    /// Removes the downloads of finished books whose delay has passed,
    /// never the book loaded in the player. Returns the removed ids.
    @discardableResult
    public func removeFinished(loadedItemID: String?, now: Date = .now) -> [String] {
        DownloadCleanup(store: store, policy: rules.removeFinished)
            .sweep(finishedAt: finishedAt, loadedItemID: loadedItemID, now: now)
    }
}
