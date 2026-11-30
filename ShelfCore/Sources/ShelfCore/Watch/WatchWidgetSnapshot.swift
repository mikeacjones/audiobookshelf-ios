import Foundation

/// What the watch's widget shows: the book being listened to and how far
/// in it is. The watch app writes it to the app group it shares with its
/// widget extension; the widget only reads. Nothing else lives there.
///
/// Whichever player the watch's Now Playing is showing is the one in the
/// widget: the watch's own when a book is playing from the watch, else
/// the phone's.
public struct WatchWidgetSnapshot: Codable, Equatable, Sendable {
    /// Nil when nothing is loaded anywhere.
    public var bookID: String?
    public var title: String
    public var author: String
    /// Through the whole book, 0 to 1.
    public var progress: Double
    /// Seconds of the book left, at the listener's chosen time setting.
    public var timeLeft: Double
    public var isPlaying: Bool

    public static let appGroup = "group.tv.cruzjones.spokenshelf"
    public static let kind = "tv.cruzjones.spokenshelf.watch.nowlistening"
    /// What a tap on the widget opens the app with: carry on listening.
    public static let resumeURL = URL(string: "spokenshelf-watch://resume")!

    public static let empty = WatchWidgetSnapshot(bookID: nil, title: "", author: "", progress: 0, timeLeft: 0, isPlaying: false)

    public init(bookID: String?, title: String, author: String, progress: Double, timeLeft: Double, isPlaying: Bool) {
        self.bookID = bookID
        self.title = title
        self.author = author
        self.progress = progress
        self.timeLeft = timeLeft
        self.isPlaying = isPlaying
    }

    /// The phone's player, as the watch last heard of it.
    public init(phone: PhonePlayerState?, at now: Date = Date()) {
        guard let phone, let bookID = phone.bookID, phone.duration > 0 else {
            self = .empty
            return
        }
        let position = min(max(phone.position(at: now), 0), phone.duration)
        self.init(bookID: bookID, title: phone.title, author: phone.author, progress: position / phone.duration,
                  timeLeft: PhonePlayerState.shown(phone.duration - position, at: phone.timeRate), isPlaying: phone.isPlaying)
    }

    /// The watch's own player.
    public init(bookID: String, title: String, author: String, position: Double, duration: Double, isPlaying: Bool) {
        let duration = max(duration, 0)
        let position = min(max(position, 0), duration)
        self.init(bookID: bookID, title: title, author: author, progress: duration > 0 ? position / duration : 0,
                  timeLeft: duration - position, isPlaying: isPlaying)
    }

    /// True when the widget would look different: another book, playing
    /// or not, or a percent further on. A widget may only be redrawn so
    /// often, and a book moves every second.
    public func looksDifferent(from other: WatchWidgetSnapshot) -> Bool {
        bookID != other.bookID || title != other.title || isPlaying != other.isPlaying
            || Int(progress * 100) != Int(other.progress * 100)
    }

    // MARK: The shared file

    public static func fileURL(in container: URL?) -> URL? { container?.appendingPathComponent("watch-widget.json") }

    public static var sharedContainer: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }

    public static func load(from container: URL? = sharedContainer) -> WatchWidgetSnapshot {
        guard let url = fileURL(in: container), let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(WatchWidgetSnapshot.self, from: data) else { return .empty }
        return snapshot
    }

    public func save(to container: URL? = sharedContainer) {
        guard let url = Self.fileURL(in: container), let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
