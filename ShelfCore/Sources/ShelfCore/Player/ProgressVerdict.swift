import Foundation

/// Whose place in a book stands where the server's copy of it meets
/// this device's, and what may be sent. The library's screens, the
/// upload of what was heard here and the player all ask here; none of
/// them compares the two copies itself.
///
/// Each copy is as of the clock that wrote it: this device's for its
/// record, the server's for its copy, and for a session just opened the
/// moment it opened.
public enum ProgressVerdict: Equatable, Sendable {
    /// Nothing stands yet: the player is at a place it made up while the
    /// server has still to say where the book is. It is neither recorded
    /// nor sent.
    case wait
    /// This device's place stands. `send`: the server does not have it.
    case ours(send: Bool)
    /// The server's place stands and is taken here. A finished copy
    /// stands at the end of the book; the player stays where it is,
    /// marked played, rather than going there.
    case theirs

    /// - Parameters:
    ///   - ours: what this device has saved of the book.
    ///   - theirs: the server's copy.
    ///   - isLateWord: `theirs` is this device's own earlier word, arrived
    ///     late (`PlaybackProgressStore.isLateWord`).
    ///   - sending: asked as the record goes to the server. A place not
    ///     sent stands until then; then a later copy is the newer word.
    ///   - playing: the book plays here from a place that stands. What is
    ///     heard is the newest word, saved and sent as it goes.
    ///   - sessionOutstanding: the player's place is one it made up, the
    ///     server's word on where the book stands still to come.
    ///   - listenerChose: the listener put the book at a place of their
    ///     choosing while that word was awaited.
    public init(ours: PlaybackProgressRecord?, theirs: MediaProgress?, isLateWord: Bool = false, sending: Bool = false,
                playing: Bool = false, sessionOutstanding: Bool = false, listenerChose: Bool = false) {
        let unsent = ours?.pendingSync == true
        if sessionOutstanding {
            self = .wait
        } else if let theirs, !playing, !listenerChose, !isLateWord {
            let later = ours.map { (theirs.lastUpdate ?? .min) > $0.updatedAt } ?? true
            self = later && (!unsent || sending) ? .theirs : .ours(send: unsent)
        } else {
            self = .ours(send: unsent || isLateWord || listenerChose)
        }
    }
}
