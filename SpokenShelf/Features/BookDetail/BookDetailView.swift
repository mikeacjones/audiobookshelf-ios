import ShelfCore
import SwiftUI

/// Everything visible on first appearance comes from the cache; the
/// expanded item fills chapters and file details and is then cached.
/// Sections that depend on it reserve no space until they have content,
/// below the fold, so nothing above shifts.
struct BookDetailView: View {
    let itemID: String

    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(PlayerEngine.self) private var player
    @Environment(UpNextQueue.self) private var queue
    @State private var details: ItemDetails?
    @State private var descriptionExpanded = false

    var body: some View {
        if let item = cache.book(id: itemID) ?? model.downloads.cachedItem(for: itemID) {
            content(item)
                .task(id: itemID) { await loadDetails(item) }
        } else {
            ContentUnavailableView("Book Not Found", systemImage: "book.closed",
                                   description: Text("It may have been removed from the server."))
        }
    }

    private func content(_ item: LibraryItem) -> some View {
        let finished = cache.progress(for: item.id)?.isFinished == true
        return ScrollView {
            // Each kind of thing is its own panel, so the page reads as a
            // few blocks instead of one run of text.
            VStack(alignment: .leading, spacing: Spacing.l) {
                Header(item: item)
                PrimaryActions(item: item)
                if let description = item.description?.htmlStripped, !description.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        SectionHeader(title: "About")
                        Text(description)
                            .font(.subheadline)
                            .themedText()
                            .lineLimit(descriptionExpanded ? nil : 4)
                        Button(descriptionExpanded ? "Less" : "More") {
                            withAnimation { descriptionExpanded.toggle() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel(descriptionExpanded ? "Show less of the description" : "Show the full description")
                    }
                    .card()
                }
                ChapterSection(item: item, chapters: chapters(for: item))
                BookmarkSection(item: item)
                SeriesSection(item: item)
                DetailsFooter(item: item, details: details)
            }
            .padding()
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(finished ? "Mark as Unfinished" : "Mark as Finished",
                           systemImage: finished ? "arrow.counterclockwise" : "checkmark.circle") {
                        model.markFinished(item, !finished)
                    }
                    if queue.contains(item.id) {
                        Button("Remove from Up Next", systemImage: "text.badge.minus") { queue.remove(item.id) }
                    } else {
                        Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { queue.playNext(item.id) }
                        Button("Add to Up Next", systemImage: "text.badge.plus") { queue.append(item.id) }
                    }
                    Button("Add to Playlist…", systemImage: "text.badge.star") { model.addingToList = item }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("detail.more")
            }
        }
    }

    private func chapters(for item: LibraryItem) -> [BookChapter] {
        if player.loadedItem?.id == item.id, !player.chapters.isEmpty { return player.chapters }
        if let details, !details.chapters.isEmpty { return details.chapters }
        return model.downloads.chapters(for: item.id)
    }

    private func loadDetails(_ item: LibraryItem) async {
        details = cache.details(for: item.id)
        guard !cache.isOffline, details == nil || details!.fetchedAt.timeIntervalSinceNow < -6 * 3600 else { return }
        guard let expanded = try? await model.service.expandedItem(id: item.id) else { return }
        let fresh = ItemDetails(itemId: item.id, chapters: expanded.media.chapters ?? [], tracks: expanded.media.tracks ?? [], fetchedAt: Date())
        cache.save(details: fresh)
        details = fresh
    }
}

private struct Header: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache

    var body: some View {
        VStack(alignment: .center, spacing: Spacing.l) {
            CoverImage(url: LibraryService.coverURL(for: item), title: item.title, cornerRadius: Radius.coverLarge)
                .frame(maxWidth: CoverSize.hero)
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            // The links are 44 points tall to be tappable; no extra space
            // between them, or the three lines drift apart.
            VStack(spacing: 0) {
                Text(item.title)
                    .font(.title2.weight(.bold))
                    .themedText()
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilitySortPriority(10)
                if let subtitle = item.subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(.top, Spacing.xs)
                }
                PeopleLinks(names: item.authorName, prefix: "", route: Route.author)
                    .accessibilitySortPriority(9)
                if let narrator = item.narratorName {
                    PeopleLinks(names: narrator, prefix: "Narrated by ", route: Route.narrator)
                        .accessibilitySortPriority(8)
                }
                ForEach(seriesLinks, id: \.0.id) { series, sequence in
                    Button {
                        model.show(.series(series.id))
                    } label: {
                        Text(sequence.map { "\(series.name), book \($0)" } ?? series.name)
                            .font(.subheadline)
                    }
                    .accessibilitySortPriority(7)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var seriesLinks: [(SeriesEntry, String?)] {
        cache.series.compactMap { series in
            series.books.first { $0.bookID == item.id }.map { (series, $0.sequence) }
        }
    }
}

/// "A, B" as separate links into the Library stack.
private struct PeopleLinks: View {
    let names: String
    let prefix: String
    let route: (String) -> Route
    @Environment(AppModel.self) private var model
    @State private var showsAll = false

    /// Names shown before "and N more": a full-cast recording can list a
    /// dozen narrators.
    static let collapsedCount = 3

    var body: some View {
        let list = names.components(separatedBy: ", ").filter { !$0.isEmpty }
        // One more than the limit is shown as itself, not as "and 1 more".
        let collapses = list.count > Self.collapsedCount + 1 && !showsAll
        let shown = collapses ? Array(list.prefix(Self.collapsedCount)) : list
        // Wraps onto as many centred lines as the names need; a name is
        // never cut short to fit beside the others.
        CenteredFlow(spacing: Spacing.s) {
            if !prefix.isEmpty { Text(prefix).foregroundStyle(.secondary).frame(minHeight: 44) }
            ForEach(shown, id: \.self) { name in
                Button(name) { model.show(route(name)) }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("\(prefix)\(name)")
            }
            if collapses {
                Button("and \(list.count - shown.count) more") {
                    withAnimation { showsAll = true }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .foregroundStyle(.secondary)
                .accessibilityLabel("Show \(list.count - shown.count) more")
                .accessibilityIdentifier("detail.morePeople")
            }
        }
        .font(.subheadline)
        .lineLimit(1)
    }
}

/// Lays children out left to right at their own widths, wrapping to a new
/// line when the next one does not fit, with each line centred.
private struct CenteredFlow: Layout {
    var spacing: CGFloat

    private func rows(_ subviews: Subviews, width: CGFloat) -> [(items: [(index: Int, size: CGSize)], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [(index: Int, size: CGSize)], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            // A child wider than the line is given the line's width and truncates.
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if let last = rows.indices.last, rows[last].width + spacing + size.width <= width {
                rows[last].items.append((index, size))
                rows[last].width += spacing + size.width
                rows[last].height = max(rows[last].height, size.height)
            } else {
                rows.append(([(index, size)], size.width, size.height))
            }
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = rows(subviews, width: width)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height
        }
    }
}

/// One primary button (Play, Resume with time left, Play Again) and the
/// download control. Reflects player progress live.
private struct PrimaryActions: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let playable = model.isPlayable(item)
        VStack(spacing: Spacing.m) {
            Button {
                primaryAction()
            } label: {
                PrimaryLabel(item: item).frame(maxWidth: .infinity).onAccentLabel()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!playable)
            .accessibilityIdentifier("detail.play")
            .accessibilitySortPriority(6)
            if !playable {
                Text("Not downloaded. You can play it when you're back online.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            DownloadControl(item: item)
                .card(padding: Spacing.m)
        }
    }

    private func primaryAction() {
        let isLoaded = player.loadedItem?.id == item.id
        if isLoaded, player.isPlaying {
            model.togglePlayPause()
        } else if cache.progress(for: item.id)?.isFinished == true {
            model.play(item, at: 0, cause: .reload)
            model.markFinishedLocallyCleared(item)
        } else {
            model.play(item)
        }
    }
}

private struct PrimaryLabel: View {
    let item: LibraryItem
    @Environment(\.listeningTime) private var time
    @Environment(LibraryCache.self) private var cache
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let isLoaded = player.loadedItem?.id == item.id
        let progress = cache.progress(for: item.id)
        if isLoaded, player.isPlaying {
            Label("Pause", systemImage: "pause.fill")
        } else if progress?.isFinished == true {
            Label("Play Again", systemImage: "arrow.counterclockwise")
        } else if isLoaded || (progress?.currentTime ?? 0) > 0 {
            let left = isLoaded ? player.bookTimeLeft : max(item.duration - (progress?.currentTime ?? 0), 0)
            Label("Resume · \(TimeFormat.left(time.duration(left, itemID: item.id)))", systemImage: "play.fill")
        } else {
            Label("Play · \(TimeFormat.short(time.duration(item.duration, itemID: item.id)))", systemImage: "play.fill")
        }
    }
}

/// Not downloaded, queued, downloading with progress, paused, downloaded,
/// failed with retry, or blocked for lack of space.
struct DownloadControl: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(DownloadStore.self) private var downloads

    var body: some View {
        let record = downloads.record(for: item.id)
        HStack(spacing: Spacing.m) {
            switch record?.status {
            case .completed? where downloads.isComplete(item.id):
                Label("Downloaded", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
                Spacer()
                Button("Remove", role: .destructive) { model.removeDownload(item) }
                    .accessibilityLabel("Remove download")
            case .downloading?, .queued?:
                ProgressView(value: record?.progress ?? 0)
                    .accessibilityLabel("Downloading")
                    .accessibilityValue("\(Int((record?.progress ?? 0) * 100)) percent")
                Text("\(Int((record?.progress ?? 0) * 100))%").font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                Button { model.pauseDownload(item) } label: { Image(systemName: "pause.circle") }
                    .accessibilityLabel("Pause download")
                    .hitTarget()
                Button { model.removeDownload(item) } label: { Image(systemName: "xmark.circle") }
                    .accessibilityLabel("Cancel download")
                    .hitTarget()
            case .paused?:
                ProgressView(value: record?.progress ?? 0)
                Button("Resume") { model.download(item) }
                    .accessibilityLabel("Resume download")
            case .failed?:
                Label(record?.lastError ?? "Download failed", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("Retry") { model.download(item) }
                    .accessibilityLabel("Retry download")
            default:
                if model.lowStorageBlocked.contains(item.id) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Label("Not enough space to download automatically", systemImage: "externaldrive.badge.exclamationmark")
                            .font(.footnote).foregroundStyle(.secondary)
                        let cleanup = DownloadCleanup(store: downloads)
                        let reclaimable = cleanup.reclaimableBytes(finishedAt: model.finishedDownloadTimes(), loadedItemID: model.player.loadedItem?.id)
                        if reclaimable > 0 {
                            Button("Remove Finished Books (\(StorageView.bytes(reclaimable)))") {
                                cleanup.removeFinishedFirst(finishedAt: model.finishedDownloadTimes(), loadedItemID: model.player.loadedItem?.id)
                                model.download(item)
                            }
                            .font(.footnote.weight(.semibold))
                        }
                    }
                    Spacer()
                }
                Button {
                    model.download(item)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                .disabled(model.cache.isOffline)
                .accessibilityIdentifier("detail.download")
            }
        }
        .font(.subheadline)
        .frame(minHeight: 44)
        .animation(.default, value: record?.status)
    }
}

private struct ChapterSection: View {
    let item: LibraryItem
    let chapters: [BookChapter]
    @Environment(AppModel.self) private var model
    @Environment(PlayerEngine.self) private var player
    @State private var showAll = false

    var body: some View {
        if !chapters.isEmpty {
            let current = player.loadedItem?.id == item.id ? player.currentChapterIndex : nil
            let shown = showAll ? chapters : Array(chapters.prefix(8))
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Chapters", detail: "\(chapters.count)")
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, chapter in
                    Divider()
                    Button {
                        model.play(item, at: chapter.start, cause: .chapter)
                    } label: {
                        HStack(spacing: Spacing.m) {
                            // The position in the book, or a speaker on
                            // the chapter that is playing.
                            Group {
                                if index == current {
                                    Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                                } else {
                                    Text("\(index + 1)").foregroundStyle(.secondary)
                                }
                            }
                            .font(.footnote.monospacedDigit())
                            .frame(width: 30, alignment: .leading)
                            Text(chapter.title).lineLimit(2)
                                .font(.subheadline)
                                .fontWeight(index == current ? .semibold : .regular)
                                .foregroundStyle(index == current ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                            Spacer()
                            Text(TimeFormat.clock(chapter.duration)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .themedText()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(chapter.title), \(TimeFormat.spoken(chapter.duration))\(index == current ? ", current chapter" : "")")
                    .accessibilityHint("Plays from this chapter")
                }
                if chapters.count > 8 {
                    Divider()
                    Button(showAll ? "Show Fewer" : "Show All \(chapters.count) Chapters") { showAll.toggle() }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            .card()
        }
    }
}

/// A panel's heading: its title, and optionally a count or note at the
/// trailing edge.
private struct SectionHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline).themedText().accessibilityAddTraits(.isHeader)
            Spacer()
            if let detail { Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary) }
        }
        .padding(.bottom, Spacing.s)
    }
}

private struct BookmarkSection: View {
    let item: LibraryItem
    @Environment(AppModel.self) private var model
    @Environment(BookmarkStore.self) private var bookmarks

    var body: some View {
        let list = bookmarks.bookmarks(for: item.id)
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: "Bookmarks", detail: "\(list.count)")
                ForEach(list) { bookmark in
                    Divider()
                    Button {
                        model.play(item, at: bookmark.time, cause: .bookmark)
                    } label: {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "bookmark.fill").foregroundStyle(.tint)
                                .font(.footnote)
                                .frame(width: 30, alignment: .leading)
                            Text(bookmark.title).font(.subheadline).lineLimit(2)
                            Spacer()
                            Text(TimeFormat.clock(bookmark.time)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .themedText()
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plays from this bookmark")
                }
            }
            .card()
        }
    }
}

private struct SeriesSection: View {
    let item: LibraryItem
    @Environment(LibraryCache.self) private var cache

    var body: some View {
        let others = cache.series
            .filter { $0.books.contains { $0.bookID == item.id } }
            .flatMap { $0.books.map(\.bookID) }
            .filter { $0 != item.id }
            .compactMap { cache.book(id: $0) }
        if !others.isEmpty {
            Shelf(title: "More in the Series", items: others, id: "series")
                .padding(.horizontal, -Spacing.l)
        }
    }
}

private struct DetailsFooter: View {
    let item: LibraryItem
    let details: ItemDetails?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            SectionHeader(title: "Details").padding(.bottom, -Spacing.s)
            if item.duration > 0 { row("Length", TimeFormat.short(item.duration)) }
            if let year = item.publishedYear { row("Published", year) }
            if let publisher = item.media.metadata.publisher { row("Publisher", publisher) }
            if let files = details?.tracks.count ?? item.media.numAudioFiles, files > 1 { row("Files", "\(files)") }
            if let size = item.size ?? item.media.size, size > 0 {
                row("Size", ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            }
        }
        .font(.footnote)
        .themedText()
        .card()
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
        .accessibilityElement(children: .combine)
    }
}

extension AppModel {
    /// "Play Again" on a finished book: it is no longer finished here.
    func markFinishedLocallyCleared(_ item: LibraryItem) {
        cache.applyProgressEdit(itemID: item.id) {
            $0.isFinished = false
            $0.progress = 0
            $0.currentTime = 0
            $0.lastUpdate = PlaybackProgressStore.nowMillis()
        }
    }
}
