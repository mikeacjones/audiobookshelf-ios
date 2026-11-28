import SwiftUI

/// Where the listener is in a series, worked out from the cache. Pure, so
/// the rules are unit tested.
struct SeriesSummary: Equatable {
    enum State: Equatable { case notStarted, inProgress, finished }

    let total: Int
    let finished: Int
    /// Every book's length, in seconds.
    let totalDuration: Double
    /// What is left to hear: unfinished books, less what has been heard.
    let remainingDuration: Double
    /// The book to play next; nil when every book is finished.
    let nextBookID: String?
    /// True when the next book has already been started.
    let nextIsStarted: Bool
    /// The one author every book shares, or nil when they differ.
    let author: String?

    var state: State {
        if total > 0, finished == total { return .finished }
        return finished > 0 || nextIsStarted ? .inProgress : .notStarted
    }

    var fractionFinished: Double { total > 0 ? Double(finished) / Double(total) : 0 }

    /// "9 books · 104h".
    var facts: String {
        let count = total == 1 ? "1 book" : "\(total) books"
        return totalDuration >= 60 ? "\(count) · \(TimeFormat.short(totalDuration))" : count
    }

    /// "4 of 9 finished · 31h left", or "All 9 finished".
    var progressLine: String {
        switch state {
        case .finished: return total == 1 ? "Finished" : "All \(total) finished"
        case .notStarted: return "Not started"
        case .inProgress:
            let left = remainingDuration >= 60 ? " · \(TimeFormat.left(remainingDuration))" : ""
            return "\(finished) of \(total) finished\(left)"
        }
    }

    init(series: SeriesEntry, books: [LibraryItem], progress: [String: MediaProgress]) {
        total = books.count
        finished = books.filter { progress[$0.id]?.isFinished == true }.count
        totalDuration = books.reduce(0) { $0 + max($1.duration, 0) }
        remainingDuration = books.reduce(0) { sum, book in
            guard let p = progress[book.id] else { return sum + max(book.duration, 0) }
            return p.isFinished ? sum : sum + max(book.duration - p.currentTime, 0)
        }
        // Only among the books the cache still has: a member whose book
        // was removed from the server cannot be played.
        let present = Set(books.map(\.id))
        let known = SeriesEntry(id: series.id, libraryId: series.libraryId, name: series.name, nameIgnorePrefix: series.nameIgnorePrefix,
                                addedAt: series.addedAt, books: series.books.filter { present.contains($0.bookID) })
        nextBookID = SeriesProgress.nextBookID(in: known, progress: progress)
        nextIsStarted = nextBookID.flatMap { progress[$0] }.map { $0.effectiveProgress > 0 || $0.currentTime > 0 } ?? false
        let authors = Set(books.map(\.authorName).filter { !$0.isEmpty })
        author = authors.count == 1 ? authors.first : nil
    }
}

/// What the series menu acts on, in reading order. Pure, so it is unit
/// tested.
enum SeriesBulk {
    /// Books still to hear, from the next book on: the next one first,
    /// then every later unfinished book, then earlier unfinished ones
    /// (a book that was skipped is not lost, it comes last).
    static func remaining(_ books: [LibraryItem], progress: [String: MediaProgress], nextBookID: String?) -> [LibraryItem] {
        let unfinished = books.filter { progress[$0.id]?.isFinished != true }
        guard let nextBookID, let start = unfinished.firstIndex(where: { $0.id == nextBookID }) else { return unfinished }
        return Array(unfinished[start...] + unfinished[..<start])
    }

    /// The first `limit` of the remaining books that are not on the
    /// device yet (complete or already downloading).
    static func toDownload(_ remaining: [LibraryItem], limit: Int? = nil, hasDownload: (String) -> Bool) -> [LibraryItem] {
        let missing = remaining.filter { !hasDownload($0.id) }
        return limit.map { Array(missing.prefix($0)) } ?? missing
    }

    /// The remaining books not already queued, and not the one loaded in
    /// the player (it is playing, not waiting).
    static func toQueue(_ remaining: [LibraryItem], queued: (String) -> Bool, loadedID: String?) -> [LibraryItem] {
        remaining.filter { !queued($0.id) && $0.id != loadedID }
    }
}

/// A series: what it is and how far through it the listener is, one button
/// for the obvious next thing, then its books in order with each one's
/// state shown rather than spelled out.
struct SeriesDetailView: View {
    let seriesID: String
    @Environment(LibraryCache.self) private var cache
    @Environment(AppModel.self) private var model
    @Environment(DownloadStore.self) private var downloads
    @Environment(UpNextQueue.self) private var queue
    @Environment(PlayerEngine.self) private var player

    /// How many books "Download Next" takes.
    static let downloadBatch = 3

    /// Download the next few or all of what is left, or queue it.
    @ViewBuilder
    private func bulkMenu(books: [LibraryItem], nextBookID: String?) -> some View {
        let remaining = SeriesBulk.remaining(books, progress: cache.progress, nextBookID: nextBookID)
        let hasDownload: (String) -> Bool = { downloads.record(for: $0) != nil }
        let nextFew = SeriesBulk.toDownload(remaining, limit: Self.downloadBatch, hasDownload: hasDownload)
        let allMissing = SeriesBulk.toDownload(remaining, hasDownload: hasDownload)
        let toQueue = SeriesBulk.toQueue(remaining, queued: { queue.contains($0) }, loadedID: player.loadedItem?.id)
        Menu {
            Section {
                Button(nextFew.count == 1 ? "Download Next Book" : "Download Next \(nextFew.count) Books", systemImage: "arrow.down.circle") {
                    nextFew.forEach { model.download($0) }
                    model.showToast(nextFew.count == 1 ? "Downloading 1 book" : "Downloading \(nextFew.count) books")
                }
                .disabled(nextFew.isEmpty || cache.isOffline)
                if allMissing.count > nextFew.count {
                    Button("Download All \(allMissing.count) Remaining", systemImage: "arrow.down.circle.fill") {
                        allMissing.forEach { model.download($0) }
                        model.showToast("Downloading \(allMissing.count) books")
                    }
                    .disabled(cache.isOffline)
                }
            }
            Section {
                Button(toQueue.count == 1 ? "Add Remaining Book to Up Next" : "Add \(toQueue.count) Remaining to Up Next", systemImage: "text.badge.plus") {
                    toQueue.forEach { queue.append($0.id) }
                    model.showToast(toQueue.count == 1 ? "Added 1 book to Up Next" : "Added \(toQueue.count) books to Up Next")
                }
                .disabled(toQueue.isEmpty)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Series actions")
        .accessibilityIdentifier("series.more")
    }

    var body: some View {
        if let series = cache.series.first(where: { $0.id == seriesID }) {
            let members = series.books.compactMap { member in cache.book(id: member.bookID).map { (member: member, item: $0) } }
            let books = members.map(\.item)
            let summary = SeriesSummary(series: series, books: books, progress: cache.progress)
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    SeriesHeader(name: series.name, books: books, summary: summary)
                    SeriesPrimaryAction(summary: summary, members: members)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(members.enumerated()), id: \.element.item.id) { index, entry in
                            if index > 0 { Divider().padding(.leading, SeriesBookRow.numeralWidth + Spacing.m) }
                            BookLink(item: entry.item) {
                                SeriesBookRow(item: entry.item, sequence: entry.member.sequence ?? "\(index + 1)",
                                              isNext: summary.nextBookID == entry.item.id && summary.state != .finished)
                            }
                            .bookMenu(entry.item)
                        }
                    }
                    .card(padding: Spacing.m)
                }
                .padding()
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .themedScreen()
            .navigationTitle(series.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { bulkMenu(books: books, nextBookID: summary.nextBookID) }
            }
            .accessibilityIdentifier("series.detail")
        } else {
            ContentUnavailableView("Series Not Found", systemImage: "square.stack")
        }
    }
}

/// The first covers fanned out, the name, who wrote it, how big it is, and
/// a bar for how much of it is finished.
private struct SeriesHeader: View {
    let name: String
    let books: [LibraryItem]
    let summary: SeriesSummary

    var body: some View {
        VStack(spacing: Spacing.m) {
            CoverFan(items: Array(books.prefix(4)))
                .padding(.vertical, Spacing.s)
            Text(name)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: Spacing.xs) {
                if let author = summary.author {
                    Text(author).font(.subheadline)
                }
                Text(summary.facts).font(.footnote).foregroundStyle(.secondary)
            }
            VStack(spacing: Spacing.xs + 2) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.25))
                        Capsule().fill(.tint).frame(width: max(geo.size.width * summary.fractionFinished, summary.finished > 0 ? 6 : 0))
                    }
                }
                .frame(height: 6)
                HStack(spacing: Spacing.xs) {
                    if summary.state == .finished {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(.tint)
                    }
                    Text(summary.progressLine)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Series progress")
            .accessibilityValue(summary.progressLine)
            .accessibilityIdentifier("series.progress")
        }
        .frame(maxWidth: .infinity)
        .themedText()
    }
}

/// Up to four covers overlapping left to right, the first on top.
private struct CoverFan: View {
    let items: [LibraryItem]
    private let size: CGFloat = 104
    private let step: CGFloat = 58

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(items.enumerated().reversed()), id: \.element.id) { index, item in
                CoverImage(url: LibraryService.coverURL(for: item), title: item.title, cornerRadius: Radius.cover)
                    .frame(width: size, height: size)
                    .scaleEffect(1 - CGFloat(index) * 0.06, anchor: .center)
                    .offset(x: CGFloat(index) * step)
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            }
        }
        .frame(width: size + CGFloat(max(items.count - 1, 0)) * step, height: size, alignment: .leading)
        // One image with the titles as its description: the covers show
        // text, and hidden text is text VoiceOver users never get.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Covers: " + items.map(\.title).joined(separator: ", "))
        .accessibilityAddTraits(.isImage)
    }
}

/// The one thing to do next: carry on, start, or go round again.
private struct SeriesPrimaryAction: View {
    let summary: SeriesSummary
    let members: [(member: SeriesBook, item: LibraryItem)]
    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(PlayerEngine.self) private var player

    /// The book the button plays, and its place in the series.
    private var target: (item: LibraryItem, sequence: String)? {
        let id = summary.state == .finished ? members.first?.item.id : summary.nextBookID
        guard let index = members.firstIndex(where: { $0.item.id == id }) else { return nil }
        return (members[index].item, members[index].member.sequence ?? "\(index + 1)")
    }

    var body: some View {
        if let target {
            let playable = model.isPlayable(target.item)
            let isPlayingIt = player.loadedItem?.id == target.item.id && player.isPlaying
            VStack(spacing: Spacing.s) {
                Button {
                    act(on: target.item)
                } label: {
                    VStack(spacing: 2) {
                        Label(title(sequence: target.sequence, isPlaying: isPlayingIt),
                              systemImage: isPlayingIt ? "pause.fill" : (summary.state == .finished ? "arrow.counterclockwise" : "play.fill"))
                            .font(.headline)
                        Text(target.item.title).font(.footnote).lineLimit(1).opacity(0.85)
                    }
                    .frame(maxWidth: .infinity)
                    .onAccentLabel()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!playable)
                .accessibilityIdentifier("series.primary")
                if !playable {
                    Text("Not downloaded. You can play it when you're back online.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func title(sequence: String, isPlaying: Bool) -> String {
        if isPlaying { return "Pause" }
        switch summary.state {
        case .finished: return "Listen Again from Book \(sequence)"
        case .notStarted: return "Start Book \(sequence)"
        case .inProgress: return summary.nextIsStarted ? "Continue Book \(sequence)" : "Start Book \(sequence)"
        }
    }

    private func act(on item: LibraryItem) {
        if player.loadedItem?.id == item.id, player.isPlaying {
            model.togglePlayPause()
        } else if summary.state == .finished {
            // As "Play Again" on the book: from the start, no longer finished here.
            model.play(item, at: 0, cause: .reload)
            model.markFinishedLocallyCleared(item)
        } else {
            model.play(item)
        }
    }
}

/// One book of a series: its number as a numeral, the cover (ticked and
/// dimmed once finished), and one line for where it stands: time left with
/// a bar, an "Up next" tag, or its length.
private struct SeriesBookRow: View {
    let item: LibraryItem
    let sequence: String
    let isNext: Bool

    static let numeralWidth: CGFloat = 34
    private static let coverSize: CGFloat = 72

    @Environment(LibraryCache.self) private var cache
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        let progress = cache.progress(for: item.id)
        let finished = progress?.isFinished == true
        let started = !finished && (progress?.effectiveProgress ?? 0) > 0
        let downloaded = downloads.isComplete(item.id)
        HStack(spacing: Spacing.m) {
            Text(sequence)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(isNext ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: Self.numeralWidth, alignment: .center)
            CoverImage(url: LibraryService.coverURL(for: item), title: item.title, cornerRadius: Radius.cover,
                       dimmed: cache.isOffline && !downloaded)
                .frame(width: Self.coverSize, height: Self.coverSize)
                .opacity(finished ? 0.6 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if finished {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .tint)
                            .font(.title3)
                            .padding(Spacing.xs)
                    }
                }
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(item.title)
                    .font(.body.weight(isNext ? .semibold : .medium))
                    .foregroundStyle(finished ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                    .lineLimit(2)
                if started, let progress {
                    ProgressView(value: progress.effectiveProgress)
                        .frame(maxWidth: 160)
                        .accessibilityHidden(true)
                }
                HStack(spacing: Spacing.s) {
                    if isNext && !started {
                        Text("Up next")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.tint.opacity(0.2)))
                            .foregroundStyle(.tint)
                    }
                    if downloaded {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
                    }
                    Text(detail(progress: progress, finished: finished, started: started))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.s)
        .contentShape(Rectangle())
        .themedText()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Book \(sequence), \(BookAccessibility.label(item, progress: progress, downloaded: downloaded))\(isNext ? ", up next" : "")")
        .accessibilityAddTraits(.isButton)
    }

    private func detail(progress: MediaProgress?, finished: Bool, started: Bool) -> String {
        if started, let progress { return TimeFormat.left(max(item.duration - progress.currentTime, 0)) }
        return item.duration > 0 ? TimeFormat.short(item.duration) : (finished ? "Finished" : "")
    }
}
