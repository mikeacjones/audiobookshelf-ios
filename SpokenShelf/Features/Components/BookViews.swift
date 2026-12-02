import ShelfCore
import SwiftUI

/// A cover in a grid or shelf: cover, title, author, progress and a
/// downloaded mark. Draws from the cache only; the cover is the one async
/// piece.
struct BookGridCell: View {
    let item: LibraryItem
    var showsAuthor = true

    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(\.listeningTime) private var time
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        let downloaded = downloads.isComplete(item.id)
        let progress = cache.progress(for: item.id)
        let watch = model.watchState(of: item.id)
        VStack(alignment: .leading, spacing: Spacing.xs + 2) {
            CoverImage(url: coverURL, title: item.title, dimmed: cache.isOffline && !downloaded)
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: Spacing.xs) {
                        WatchBadge(state: watch, onCover: true)
                        DownloadBadge(itemID: item.id, onCover: true)
                    }
                    .padding(Spacing.xs + 2)
                }
                .overlay(alignment: .bottom) {
                    if let progress, !progress.isFinished, progress.effectiveProgress > 0 {
                        ProgressLine(value: progress.effectiveProgress)
                            .padding(.horizontal, Spacing.s)
                            .padding(.bottom, Spacing.xs + 2)
                            // Clear of the badges, whatever they show.
                            .padding(.trailing, CGFloat((downloads.record(for: item.id) != nil ? 1 : 0) + (watch != .notOnWatch ? 1 : 0)) * 22)
                    }
                }
            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if showsAuthor, !item.authorName.isEmpty {
                Text(item.authorName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .themedText()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BookAccessibility.label(item, progress: progress, downloaded: downloaded, download: downloads.record(for: item.id),
                                                    watch: watch, time: time))
        .accessibilityAddTraits(.isButton)
    }

    private var coverURL: URL? { LibraryService.coverURL(for: item) }
}

/// A row in a list: cover, title, author, time left.
struct BookRow: View {
    let item: LibraryItem
    var subtitle: String?

    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(\.listeningTime) private var time
    @Environment(DownloadStore.self) private var downloads
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let downloaded = downloads.isComplete(item.id)
        let progress = cache.progress(for: item.id)
        let watch = model.watchState(of: item.id)
        HStack(spacing: Spacing.m) {
            CoverImage(url: LibraryService.coverURL(for: item), title: item.title, cornerRadius: 6,
                       dimmed: cache.isOffline && !downloaded)
                .frame(width: CoverSize.row, height: CoverSize.row)
            VStack(alignment: .leading, spacing: 2) {
                // At the accessibility sizes a line holds two words or so:
                // the title and author get a line more each.
                Text(item.title)
                    .font(.body.weight(.medium))
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
                Text(subtitle ?? item.authorName)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                HStack(spacing: Spacing.xs) {
                    WatchBadge(state: watch, onCover: false)
                    DownloadBadge(itemID: item.id, onCover: false)
                    Text(BookAccessibility.status(item, progress: progress, time: time))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .themedText()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BookAccessibility.label(item, progress: progress, downloaded: downloaded, download: downloads.record(for: item.id),
                                                    watch: watch, time: time))
        .accessibilityAddTraits(.isButton)
    }
}

struct ProgressLine: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.black.opacity(0.35))
                Capsule().fill(Color.white).frame(width: max(geo.size.width * value, 3))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Mark as Played and Mark as Unplayed, for any menu about a book. A
/// book that has been started gets both: marking it played only to mark
/// it unplayed straight after was the way to set it back to the start.
struct PlayedMenuItems: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache

    var body: some View {
        let progress = cache.progress(for: item.id)
        let finished = progress?.isFinished == true
        let started = (progress?.effectiveProgress ?? 0) > 0
        if !finished {
            Button("Mark as Played", systemImage: "checkmark.circle") { model.markFinished(item, true) }
        }
        if finished || started {
            Button("Mark as Unplayed", systemImage: "arrow.counterclockwise") { model.markFinished(item, false) }
        }
    }
}

/// Download to Apple Watch, or Remove from Apple Watch, for any menu about a
/// book. Only with a paired watch that has the app. The watch fetches
/// the book itself, from the server, when its app next runs.
struct WatchMenuItem: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model

    var body: some View {
        let watch = model.watchStorage
        if watch.needsWatchApp, !model.isDemo {
            // Offered all the same, and it says what is missing.
            Button("Download to Apple Watch…", systemImage: "applewatch") { model.isExplainingWatchInstall = true }
        }
        if model.showsWatchBooks {
            switch watch.state(of: item.id) {
            case .notOnWatch:
                Button("Download to Apple Watch", systemImage: "applewatch") { model.downloadToWatch(item) }
            case .refused:
                Button("Retry Download to Apple Watch", systemImage: "applewatch") { watch.send(item) }
                Button("Cancel Download to Apple Watch", systemImage: "applewatch.slash") { watch.remove(item.id) }
            case .waiting:
                // Not there yet: there is nothing to remove, only an
                // asking to take back.
                Button("Cancel Download to Apple Watch", systemImage: "applewatch.slash") { watch.remove(item.id) }
            case .downloading, .onWatch:
                Button("Remove from Apple Watch", systemImage: "applewatch.slash", role: .destructive) { model.removeFromWatch(item.id) }
            }
        }
    }
}

extension AppModel {
    /// Asks the watch for a book, and says when it will come.
    func downloadToWatch(_ item: LibraryItem) {
        watchStorage.send(item)
        showToast(watchStorage.isWatchReachable ? "Downloading to your watch" : "It will download when SpokenShelf is next open on your watch")
    }

    func removeFromWatch(_ id: String) {
        watchStorage.remove(id)
        showToast(watchStorage.isWatchReachable ? "Removed from your watch" : "It will be removed when SpokenShelf is next open on your watch")
    }
}

/// Where a book stands as a download, in the corner of its cover or
/// beside its status: nothing when it is not on the device, a circle
/// filling as it downloads, and the arrow once it is all here. The
/// circle sits where the arrow will be.
struct DownloadBadge: View {
    let itemID: String
    /// On a cover the badge needs a ground to be seen against.
    let onCover: Bool
    @Environment(DownloadStore.self) private var downloads
    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 18

    var body: some View {
        if let record = downloads.record(for: itemID) {
            switch record.status {
            case .completed:
                if onCover {
                    Image(systemName: "arrow.down.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .tint)
                        .font(.callout)
                } else {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                }
            case .queued, .downloading:
                ZStack {
                    if onCover { Circle().fill(.white) }
                    Circle().stroke(Color.accentColor.opacity(0.3), lineWidth: 2.5).padding(2)
                    // A sliver from the start, so a download that has only
                    // been asked for is already seen to be under way.
                    Circle().trim(from: 0, to: max(record.progress, 0.03))
                        .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(2)
                        .animation(.easeOut(duration: 0.3), value: record.progress)
                }
                .frame(width: size, height: size)
                .accessibilityIdentifier("download.progress")
            case .paused, .failed:
                Image(systemName: record.status == .paused ? "pause.circle.fill" : "exclamationmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, record.status == .paused ? Color.secondary : Color.orange)
                    .font(.callout)
            }
        }
    }

    /// The same, in words.
    @MainActor
    static func spoken(_ record: DownloadRecord?) -> String? {
        guard let record else { return nil }
        switch record.status {
        case .completed: return "downloaded"
        case .queued, .downloading: return "downloading, \(Int(record.progress * 100)) percent"
        case .paused: return "download paused"
        case .failed: return "download failed"
        }
    }
}

/// Where a book stands with the Apple Watch, beside its download mark:
/// tinted once it is there, grey while it is on its way, orange when it
/// could not download there (turned down, or its download failed),
/// nothing otherwise. That last also has its own glyph: a theme's tint
/// can be orange too. No progress: the watch reports that only while a
/// book's page asks for it.
struct WatchBadge: View {
    let state: WatchStorageOnPhone.BookState
    /// On a cover the badge needs a ground to be seen against.
    let onCover: Bool
    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 18

    var body: some View {
        if let color {
            let symbol = if case .refused = state { "exclamationmark.applewatch" } else { "applewatch" }
            if onCover {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.6, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: size, height: size)
                    .background(Circle().fill(.white))
            } else {
                Image(systemName: symbol).foregroundStyle(color)
            }
        }
    }

    private var color: AnyShapeStyle? {
        switch state {
        case .notOnWatch: nil
        case .onWatch: AnyShapeStyle(.tint)
        // Grey on a cover's white ground in either appearance.
        case .waiting, .downloading: onCover ? AnyShapeStyle(Color.gray) : AnyShapeStyle(.secondary)
        case .refused: AnyShapeStyle(.orange)
        }
    }

    /// The same, in words.
    static func spoken(_ state: WatchStorageOnPhone.BookState) -> String? {
        switch state {
        case .notOnWatch: nil
        case .onWatch: "on Apple Watch"
        case .waiting, .downloading: "waiting for Apple Watch"
        case .refused: "couldn't download to Apple Watch"
        }
    }
}

enum BookAccessibility {
    @MainActor
    static func status(_ item: LibraryItem, progress: MediaProgress?, time: ListeningTime = .bookTime) -> String {
        if progress?.isFinished == true { return "Finished" }
        if let progress, progress.effectiveProgress > 0 {
            return TimeFormat.left(time.duration(max(item.duration - progress.currentTime, 0), itemID: item.id))
        }
        return item.duration > 0 ? TimeFormat.short(time.duration(item.duration, itemID: item.id)) : ""
    }

    @MainActor
    static func label(_ item: LibraryItem, progress: MediaProgress?, downloaded: Bool, download: DownloadRecord? = nil,
                      watch: WatchStorageOnPhone.BookState, time: ListeningTime = .bookTime) -> String {
        var parts = [item.title]
        if !item.authorName.isEmpty { parts.append("by \(item.authorName)") }
        if progress?.isFinished == true {
            parts.append("finished")
        } else if let progress, progress.effectiveProgress > 0 {
            parts.append("\(Int(progress.effectiveProgress * 100)) percent, \(TimeFormat.spoken(time.duration(max(item.duration - progress.currentTime, 0), itemID: item.id))) left")
        }
        // "downloading, 40 percent" while it is on its way.
        if let state = DownloadBadge.spoken(download) { parts.append(state) } else if downloaded { parts.append("downloaded") }
        if let state = WatchBadge.spoken(watch) { parts.append(state) }
        return parts.joined(separator: ", ")
    }
}

extension LibraryService {
    /// The cover URL for a book, from the signed-in server. Set once by
    /// the app; covers need no token.
    @MainActor static var coverBase: URL?

    @MainActor static func coverURL(for item: LibraryItem) -> URL? {
        guard let base = coverBase else { return nil }
        let url = base.appendingPathComponent("api/items/\(item.id)/cover")
        // A cover this app replaced has a new address, so that no copy
        // of the old one, in memory or on disk, is shown for it.
        guard let revision = coverRevisions[item.id], var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.queryItems = [URLQueryItem(name: "ts", value: String(revision))]
        return parts.url ?? url
    }

    /// Books whose cover this app has replaced, and how many times.
    @MainActor private(set) static var coverRevisions: [String: Int] = [:]
    private static let coverRevisionsKey = "covers.revisions"

    @MainActor static func loadCoverRevisions(from defaults: UserDefaults) {
        coverRevisions = defaults.dictionary(forKey: coverRevisionsKey) as? [String: Int] ?? [:]
    }

    @MainActor static func coverChanged(for itemID: String, in defaults: UserDefaults) {
        coverRevisions[itemID, default: 0] += 1
        defaults.set(coverRevisions, forKey: coverRevisionsKey)
    }
}

/// The long-press menu and VoiceOver actions for a book, everywhere.
struct BookMenu: ViewModifier {
    let item: LibraryItem
    /// The shelf-specific "remove from this shelf" action, if any.
    enum Removal { case continueListening, continueSeries }
    var removal: Removal?

    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(DownloadStore.self) private var downloads
    @Environment(UpNextQueue.self) private var queue

    func body(content: Content) -> some View {
        let finished = cache.progress(for: item.id)?.isFinished == true
        let record = downloads.record(for: item.id)
        content
            .contextMenu {
                Section {
                    Button("Play", systemImage: "play.fill") { model.play(item) }
                    if queue.contains(item.id) {
                        Button("Remove from Up Next", systemImage: "text.badge.minus") { queue.remove(item.id) }
                    } else {
                        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { queue.playNext(item.id) }
                        Button("Add to Up Next", systemImage: "text.badge.plus") { queue.append(item.id) }
                    }
                    Button("Add to Playlist…", systemImage: "text.badge.star") { model.addingToList = item }
                }
                Section {
                    if record == nil || record?.status == .failed || (record?.status == .paused) {
                        Button("Download", systemImage: "arrow.down.circle") { model.download(item) }
                    } else {
                        Button("Remove Download", systemImage: "trash", role: .destructive) { model.removeDownload(item) }
                    }
                    WatchMenuItem(item: item)
                }
                Section {
                    PlayedMenuItems(item: item)
                    FixMatchMenuItem(item: item)
                    switch removal {
                    case .continueListening:
                        Button("Remove from Continue", systemImage: "eye.slash") { model.removeFromContinue(item) }
                    case .continueSeries:
                        Button("Remove from Continue Series", systemImage: "eye.slash") { model.removeFromContinueSeries(item) }
                    case nil:
                        EmptyView()
                    }
                }
            }
            .accessibilityAction(named: "Play") { model.play(item) }
            .accessibilityAction(named: record == nil ? "Download" : "Remove download") {
                record == nil ? model.download(item) : model.removeDownload(item)
            }
            .accessibilityAction(named: "Add to Up Next") { queue.append(item.id) }
            .accessibilityAction(named: "Add to Playlist") { model.addingToList = item }
            .accessibilityActions {
                switch removal {
                case .continueListening: Button("Remove from Continue") { model.removeFromContinue(item) }
                case .continueSeries: Button("Remove from Continue Series") { model.removeFromContinueSeries(item) }
                case nil: EmptyView()
                }
            }
    }
}

extension View {
    func bookMenu(_ item: LibraryItem, removal: BookMenu.Removal? = nil) -> some View {
        modifier(BookMenu(item: item, removal: removal))
    }
}

/// A book cover that opens detail, or explains it can't while offline.
struct BookLink<Label: View>: View {
    let item: LibraryItem
    @ViewBuilder let label: () -> Label

    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.show(.book(item.id))
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("book.\(item.id)")
    }
}

/// Switches a screen of books between covers and a list. The one control
/// for it, wherever books are shown as covers: Home, the Library's books,
/// an author's or narrator's books, the downloads.
struct BookLayoutToggle: View {
    /// True when the screen shows a list.
    @Binding var showsList: Bool

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showsList.toggle() }
        } label: {
            // The icon is what a tap gives, as on the system's own screens.
            Image(systemName: showsList ? "square.grid.2x2" : "list.bullet")
        }
        .accessibilityLabel(showsList ? "Show as covers" : "Show as list")
        .accessibilityIdentifier("books.layout")
    }
}
