import SwiftUI

/// What to listen to now. Sections in a fixed order, each hidden when
/// empty: Now, Up Next, Continue, Continue Series, Recently Added; and
/// Downloaded, promoted under Now when offline. Everything is computed
/// from the cache, so Home draws on the first frame.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(DownloadStore.self) private var downloads
    @Environment(UpNextQueue.self) private var queue
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let sections = HomeSections(cache: cache, downloads: downloads, queue: queue, loadedID: player.loadedItem?.id)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Spacing.xl) {
                if cache.isOffline {
                    Label("Offline: showing downloads and cached library", systemImage: "wifi.slash")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .accessibilityIdentifier("home.offline")
                }
                if let now = sections.now {
                    NowCard(item: now, inProgress: sections.nowInProgress)
                        .padding(.horizontal)
                }
                if cache.isOffline, !sections.downloaded.isEmpty {
                    Shelf(title: "Downloaded", items: sections.downloaded, id: "downloaded")
                }
                if !sections.upNext.isEmpty {
                    UpNextShelf(items: sections.upNext)
                }
                if !sections.continueListening.isEmpty {
                    Shelf(title: "Continue", items: sections.continueListening, id: "continue", removeFromContinue: true)
                }
                if !sections.continueSeries.isEmpty {
                    Shelf(title: "Continue Series", items: sections.continueSeries, id: "continueSeries")
                }
                if !sections.recentlyAdded.isEmpty {
                    Shelf(title: "Recently Added", items: sections.recentlyAdded, id: "recent")
                }
                if sections.isEmpty {
                    EmptyHome()
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Home")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.isSettingsPresented = true
                } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("home.settings")
            }
        }
        .refreshable { await model.syncNow() }
        .onAppear { PerfSignpost.endLaunch() }
    }
}

/// The Home sections as data, so the rules are testable without views.
@MainActor
struct HomeSections {
    var now: LibraryItem?
    var nowInProgress = false
    var upNext: [LibraryItem] = []
    var continueListening: [LibraryItem] = []
    var continueSeries: [LibraryItem] = []
    var recentlyAdded: [LibraryItem] = []
    var downloaded: [LibraryItem] = []

    var isEmpty: Bool {
        now == nil && upNext.isEmpty && continueListening.isEmpty && continueSeries.isEmpty && recentlyAdded.isEmpty && downloaded.isEmpty
    }

    init(cache: LibraryCache, downloads: DownloadStore, queue: UpNextQueue, loadedID: String?) {
        let books = cache.books
        let progress = cache.progress

        // In progress: started, not finished, not hidden; newest first.
        let inProgress = books
            .compactMap { book -> (LibraryItem, Int64)? in
                guard let p = progress[book.id], !p.isFinished, p.effectiveProgress > 0 || p.currentTime > 0,
                      p.hideFromContinueListening != true else { return nil }
                return (book, p.lastUpdate ?? 0)
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)

        let recent = books.sorted { $0.addedAt > $1.addedAt }

        // Now: the loaded book, else the most recent in progress, else the
        // newest book.
        if let loadedID, let loaded = cache.book(id: loadedID) ?? downloads.cachedItem(for: loadedID) {
            now = loaded
            nowInProgress = true
        } else if let first = inProgress.first {
            now = first
            nowInProgress = true
        } else {
            now = recent.first(where: { progress[$0.id]?.isFinished != true })
        }

        upNext = queue.itemIDs.compactMap { cache.book(id: $0) }.filter { $0.id != now?.id }
        continueListening = inProgress.filter { $0.id != now?.id }
        continueSeries = Self.continueSeries(cache: cache, excluding: Set(inProgress.map(\.id)) .union([now?.id].compactMap { $0 }))
        let shownSoFar = Set(([now].compactMap { $0 } + upNext + continueListening + continueSeries).map(\.id))
        recentlyAdded = Array(recent.filter { !shownSoFar.contains($0.id) }.prefix(20))
        downloaded = downloads.completed.compactMap { cache.book(id: $0.id) ?? $0.cachedItem }.filter { $0.id != now?.id }
    }

    /// The next unstarted book of every series with a finished book, most
    /// recently finished series first.
    static func continueSeries(cache: LibraryCache, excluding: Set<String>) -> [LibraryItem] {
        var result: [(LibraryItem, Int64)] = []
        for series in cache.series {
            let finishedTimes = series.books.compactMap { cache.progress(for: $0.bookID) }.filter(\.isFinished)
            guard let lastFinished = finishedTimes.compactMap({ $0.finishedAt ?? $0.lastUpdate }).max() else { continue }
            // Started books in the series appear under Continue instead.
            let next = series.books.first { member in
                let p = cache.progress(for: member.bookID)
                return p?.isFinished != true && (p?.effectiveProgress ?? 0) == 0
            }
            if let next, !excluding.contains(next.bookID), let book = cache.book(id: next.bookID),
               cache.progress(for: next.bookID)?.hideFromContinueListening != true {
                result.append((book, lastFinished))
            }
        }
        return result.sorted { $0.1 > $1.1 }.map(\.0)
    }
}

/// The book in progress: large cover, title, author, time left and one
/// button. Resume starts playback without opening the player; tapping
/// the card opens it.
private struct NowCard: View {
    let item: LibraryItem
    let inProgress: Bool

    @Environment(AppModel.self) private var model
    @Environment(LibraryCache.self) private var cache
    @Environment(DownloadStore.self) private var downloads
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let playable = model.isPlayable(item)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.l))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.l))
        layout {
            Button {
                if player.loadedItem?.id == item.id { model.isPlayerPresented = true } else { model.show(.book(item.id)) }
            } label: {
                CoverImage(url: LibraryService.coverURL(for: item), title: item.title, cornerRadius: Radius.coverLarge,
                           dimmed: !playable)
                    .frame(width: CoverSize.hero * (typeSize.isAccessibilitySize ? 1 : 0.62))
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(item.title)")

            VStack(alignment: .leading, spacing: Spacing.s) {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(inProgress ? "Now" : "Start Something New")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    Text(item.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(3)
                    if !item.authorName.isEmpty {
                        Text(item.authorName).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    NowTimeLeft(item: item)
                }
                .accessibilityElement(children: .combine)
                Button {
                    model.togglePlayOrStart(item)
                } label: {
                    NowButtonLabel(item: item, inProgress: inProgress)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!playable)
                .accessibilityIdentifier("home.resume")
                if !playable {
                    Text("Not downloaded").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: 640, alignment: .leading)
        .bookMenu(item)
    }
}

private struct NowButtonLabel: View {
    let item: LibraryItem
    let inProgress: Bool
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let isThis = player.loadedItem?.id == item.id
        if isThis && player.isPlaying {
            Label("Pause", systemImage: "pause.fill")
        } else {
            Label(inProgress ? "Resume" : "Play", systemImage: "play.fill")
        }
    }
}

/// Time left in the book at the current speed; the loaded book's updates
/// live from the player.
private struct NowTimeLeft: View {
    let item: LibraryItem
    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryCache.self) private var cache

    var body: some View {
        let left: Double? = player.loadedItem?.id == item.id
            ? player.timeLeftInBook
            : cache.progress(for: item.id).map { max(item.duration - $0.currentTime, 0) } ?? (item.duration > 0 ? item.duration : nil)
        if let left {
            Text(TimeFormat.left(left))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

struct Shelf: View {
    let title: String
    let items: [LibraryItem]
    let id: String
    var removeFromContinue = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(title)
                .font(.sectionTitle)
                .padding(.horizontal)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Spacing.l) {
                    ForEach(items) { item in
                        BookLink(item: item) {
                            BookGridCell(item: item)
                                .frame(width: CoverSize.shelf)
                        }
                        .bookMenu(item, removeFromContinue: removeFromContinue)
                    }
                }
                .padding(.horizontal)
            }
            .accessibilityIdentifier("shelf.\(id)")
        }
    }
}

private struct UpNextShelf: View {
    let items: [LibraryItem]
    @Environment(UpNextQueue.self) private var queue
    @State private var isEditing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text("Up Next").font(.sectionTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Edit") { isEditing = true }
                    .accessibilityLabel("Edit Up Next")
            }
            .padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Spacing.l) {
                    ForEach(items) { item in
                        BookLink(item: item) {
                            BookGridCell(item: item).frame(width: CoverSize.shelf)
                        }
                        .bookMenu(item)
                    }
                }
                .padding(.horizontal)
            }
        }
        .sheet(isPresented: $isEditing) { UpNextEditor() }
    }
}

/// Reorder and remove Up Next.
struct UpNextEditor: View {
    @Environment(UpNextQueue.self) private var queue
    @Environment(LibraryCache.self) private var cache
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(queue.itemIDs, id: \.self) { id in
                    if let item = cache.book(id: id) {
                        BookRow(item: item)
                    }
                }
                .onMove { queue.move(from: $0, to: $1) }
                .onDelete { queue.remove(atOffsets: $0) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Up Next")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Clear", role: .destructive) { queue.removeAll() }.disabled(queue.itemIDs.isEmpty)
                }
            }
        }
    }
}

private struct EmptyHome: View {
    @Environment(LibraryCache.self) private var cache

    var body: some View {
        Group {
            if case .initialLoad(let fraction) = cache.syncStatus {
                VStack(spacing: Spacing.m) {
                    ProgressView(value: fraction)
                    Text("Loading your library…").font(.subheadline).foregroundStyle(.secondary)
                }
            } else if cache.isOffline {
                ContentUnavailableView("You're Offline", systemImage: "wifi.slash",
                                       description: Text("Books you download will be here when you're offline."))
            } else {
                ContentUnavailableView("Nothing Here Yet", systemImage: "books.vertical",
                                       description: Text("Books added to your server will appear here."))
            }
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

extension AppModel {
    /// The Now card's button: pause the loaded book, or start this one.
    func togglePlayOrStart(_ item: LibraryItem) {
        if player.loadedItem?.id == item.id, player.isPlaying {
            togglePlayPause()
        } else {
            play(item)
        }
    }
}
