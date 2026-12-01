import ShelfCore
import SwiftUI

/// Where transcribing a bookmark stands, as its row shows it.
enum TranscriptionState: Equatable {
    /// Under way. `model` is how far the system has got fetching the
    /// language's speech model, from 0 to 1, while it has to.
    case running(model: Double? = nil)
    /// Why it could not be done, until it is tried again.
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
        if case .running = transcriptions[bookmark.id] { return }
        transcriptions[bookmark.id] = .running()
        UIAccessibility.post(notification: .announcement, argument: "Transcribing")
        let (figures, installing) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        Task { [transcriber] in
            async let heard = transcriber.transcribe(itemID: bookmark.libraryItemId, around: bookmark.time, installing: installing)
            // The figures end when the fetch does, whatever the last one
            // was: from there the row is listening, with no bar.
            for await figure in figures where !figure.isNaN {
                transcriptions[bookmark.id] = .running(model: min(max(figure, 0), 1))
            }
            transcriptions[bookmark.id] = .running()
            do {
                let text = try await heard
                defer { transcriptions[bookmark.id] = nil }
                // The note as it is now: it may have been edited meanwhile.
                guard let current = bookmarks.bookmarks(for: bookmark.libraryItemId).first(where: { $0.time == bookmark.time }) else { return }
                let automatic = current.displayTitle != current.title || current.title.isEmpty
                await bookmarks.rename(current, to: BookmarkNote.adding(transcript: text, to: current.title, automatic: automatic))
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                UIAccessibility.post(notification: .announcement, argument: "Transcribed")
            } catch {
                let why = (error as? TranscriptionFailure)?.message ?? "That passage couldn't be transcribed."
                transcriptions[bookmark.id] = .failed(why)
                UIAccessibility.post(notification: .announcement, argument: why)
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
