import ShelfCore
import SwiftUI

/// Where transcribing a bookmark stands, as its row shows it.
enum TranscriptionState: Equatable {
    /// Waiting for the bookmark's book to download. `underWay` once the
    /// download has been seen: only then does its absence mean it was
    /// cancelled, and not that it has yet to begin.
    case awaitingDownload(underWay: Bool)
    /// Under way. `model` is how far the system has got fetching the
    /// language's speech model, from 0 to 1, while it does.
    case running(model: Double? = nil)
    /// Why it could not be done, until it is tried again or the note is
    /// edited.
    case failed(String)
}

/// Bookmarks: adding one, playing from one, and transcribing the passage
/// at one. Where a bookmark screen or shortcut asks the app to act.
extension AppModel {

    /// Bookmarks the position of the loaded book, noted with the chapter
    /// and the time unless a note is given. The one way to add a bookmark:
    /// the player, CarPlay and Shortcuts all call it. A second already
    /// bookmarked keeps its note unless a new one is given: the server
    /// holds one bookmark per second, and adding must never cost a note
    /// someone wrote.
    @discardableResult
    func addBookmarkHere(note: String? = nil) -> Bool {
        guard let item = player.loadedItem else { return false }
        let time = player.currentTime
        let given = note.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        if given == nil, bookmarks.bookmarks(for: item.id).contains(where: { $0.time == BookmarkStore.key(time) }) {
            showToast("Already bookmarked here")
            return true
        }
        let automatic = [player.currentChapter?.title, TimeFormat.clock(time)].compactMap { $0 }.joined(separator: " · ")
        // Said at once: the bookmark is made on this device now, and is
        // sent when the server can take it. Waiting for the send held the
        // confirmation for as long as a slow server took.
        bookmarks.addNow(itemID: item.id, time: time, title: given ?? automatic)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast("Bookmark added")
        return true
    }

    /// A downloaded book's files as the transcriber wants them.
    func downloadedTracks(of itemID: String) -> [PassageTranscriber.Track]? {
        downloads.localTracks(for: itemID)?.map { PassageTranscriber.Track(url: $0.url, startOffset: $0.startOffset, duration: $0.duration) }
    }

    /// Whether a bookmark's passage can be transcribed now: only from a
    /// book whose audio is on this device.
    func canTranscribeNow(_ bookmark: Bookmark) -> Bool { downloads.isComplete(bookmark.libraryItemId) }

    /// Puts the words spoken around a bookmark into its note. Its row
    /// shows how that stands, and why when it cannot be done; VoiceOver
    /// is told the start and the outcome.
    func transcribe(_ bookmark: Bookmark) {
        if case .running = transcriptions[bookmark.id]?.state { return }
        transcriptions[bookmark.id] = (bookmark, .running())
        UIAccessibility.post(notification: .announcement, argument: "Transcribing")
        let (figures, installing) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        Task { [transcriber] in
            async let heard = transcriber.transcribe(itemID: bookmark.libraryItemId, around: bookmark.time, installing: installing)
            // The figures end when the fetch does, whatever the last one
            // was: from there the row is listening, with no bar.
            for await figure in figures where !figure.isNaN {
                transcriptions[bookmark.id]?.state = .running(model: min(max(figure, 0), 1))
            }
            transcriptions[bookmark.id]?.state = .running()
            let outcome: Result<String, Error>
            do { outcome = .success(try await heard) } catch { outcome = .failure(error) }
            // The bookmark as it is now: its note may have been edited
            // meanwhile. One deleted meanwhile is left alone, and unsaid.
            guard let current = bookmarks.bookmarks(for: bookmark.libraryItemId).first(where: { $0.time == bookmark.time }) else {
                transcriptions[bookmark.id] = nil
                return
            }
            switch outcome {
            case .success(let text):
                let automatic = current.displayTitle != current.title || current.title.isEmpty
                await bookmarks.rename(current, to: BookmarkNote.adding(transcript: text, to: current.title, automatic: automatic))
                transcriptions[bookmark.id] = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: "Transcribed")
            case .failure(let error):
                let why = (error as? TranscriptionFailure)?.message ?? "That passage couldn't be transcribed."
                transcriptions[bookmark.id] = (current, .failed(why))
                UIAccessibility.post(notification: .announcement, argument: why)
            }
        }
    }

    /// Transcribes a bookmark as soon as its book is on this device: now,
    /// or when its download ends, which is asked for unless it is already
    /// on its way (asking again would start it over).
    func transcribeWhenDownloaded(_ bookmark: Bookmark) {
        guard !canTranscribeNow(bookmark) else { return transcribe(bookmark) }
        guard let item = knownBook(id: bookmark.libraryItemId) else { return }
        let underWay = downloads.active.contains { $0.id == item.id }
        transcriptions[bookmark.id] = (bookmark, .awaitingDownload(underWay: underWay))
        if !underWay { download(item) }
    }

    /// Nothing waits for a download any more: the list that asked closed.
    func stopAwaitingDownloads() {
        transcriptions = transcriptions.filter { if case .awaitingDownload = $0.value.state { false } else { true } }
    }

    private static let bookNotDownloaded = "The book couldn't be downloaded."

    /// A book's download could not begin: the bookmarks waiting for it
    /// say so.
    func failTranscriptions(awaiting itemID: String) {
        for (id, entry) in transcriptions where entry.bookmark.libraryItemId == itemID {
            if case .awaitingDownload = entry.state { transcriptions[id]?.state = .failed(Self.bookNotDownloaded) }
        }
    }

    /// Keeps what the rows show in step with the bookmarks and with their
    /// books' downloads; called when either changes. A wait ends with the
    /// passage when the book arrives; with the reason when its download
    /// fails; and without a word when the download is paused or
    /// cancelled, or the bookmark deleted. A failure lasts for as long as
    /// its bookmark has the note it had.
    func settleTranscriptions() {
        for (id, entry) in transcriptions {
            let now = bookmarks.bookmarks(for: entry.bookmark.libraryItemId).first { $0.time == entry.bookmark.time }
            switch entry.state {
            case .running:
                break       // It looks for its bookmark itself when it ends.
            case .failed:
                // By its note: a sync gives a bookmark the server's date.
                if now?.title != entry.bookmark.title { transcriptions[id] = nil }
            case .awaitingDownload(let underWay):
                guard let now else {
                    transcriptions[id] = nil
                    continue
                }
                switch downloads.record(for: now.libraryItemId)?.status {
                case .completed: transcribe(now)
                case .queued, .downloading: if !underWay { transcriptions[id]?.state = .awaitingDownload(underWay: true) }
                case .failed: transcriptions[id] = (now, .failed(Self.bookNotDownloaded))
                case .paused: transcriptions[id] = nil
                case nil: if underWay { transcriptions[id] = nil }
                }
            }
        }
    }

    /// Settles them whenever a bookmark changes, here or from the server.
    func followBookmarksForTranscriptions() {
        withObservationTracking { _ = bookmarks.revision } onChange: { [weak self] in
            Task { @MainActor in
                self?.settleTranscriptions()
                self?.followBookmarksForTranscriptions()
            }
        }
    }

    /// Plays a book from one of its bookmarks, wherever the bookmark was
    /// listed. False, saying why, when the bookmark has since been deleted
    /// or its book is not one this device has.
    @discardableResult
    func play(bookmark: Bookmark) -> Bool {
        guard bookmarks.bookmarks(for: bookmark.libraryItemId).contains(where: { $0.time == bookmark.time }) else {
            showToast("That bookmark was removed")
            return false
        }
        guard let item = knownBook(id: bookmark.libraryItemId) else {
            showToast("That book is no longer in your library")
            return false
        }
        play(item, at: bookmark.time, cause: .bookmark)
        return true
    }

}
