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
    @Environment(SettingsStore.self) private var settings

    /// One section's shelf; nothing when the section is empty.
    @ViewBuilder
    private func shelf(_ section: HomeSection, _ sections: HomeSections) -> some View {
        switch section {
        case .downloaded:
            if !sections.downloaded.isEmpty {
                Shelf(title: section.label, items: sections.downloaded, id: "downloaded")
            }
        case .upNext:
            if !sections.upNext.isEmpty {
                UpNextShelf(items: sections.upNext)
            }
        case .continueListening:
            if !sections.continueListening.isEmpty {
                Shelf(title: section.label, items: sections.continueListening, id: "continue", removal: .continueListening)
            }
        case .continueSeries:
            if !sections.continueSeries.isEmpty {
                Shelf(title: section.label, items: sections.continueSeries, id: "continueSeries", removal: .continueSeries)
            }
        case .recentlyAdded:
            if !sections.recentlyAdded.isEmpty {
                Shelf(title: section.label, items: sections.recentlyAdded, id: "recent")
            }
        }
    }

    var body: some View {
        let sections = HomeSections(cache: cache, downloads: downloads, queue: queue, loadedID: player.loadedItem?.id,
                                    hidesFinished: !settings.homeShowsFinished)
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
                ForEach(settings.homeLayout.shown(offline: cache.isOffline)) { section in
                    shelf(section, sections)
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
        .themedScreen()
    }
}

/// A Home section the user can hide or move. The Now card is not one: it
/// is always first.
enum HomeSection: String, Codable, CaseIterable, Identifiable, Sendable {
    case upNext, continueListening, continueSeries, recentlyAdded, downloaded
    var id: String { rawValue }
    var label: String {
        switch self {
        case .upNext: "Up Next"
        case .continueListening: "Continue"
        case .continueSeries: "Continue Series"
        case .recentlyAdded: "Recently Added"
        case .downloaded: "Downloaded"
        }
    }
}

/// Which Home sections show, and in what order.
struct HomeLayout: Codable, Equatable, Sendable {
    /// Every section exactly once.
    private(set) var order: [HomeSection]
    private(set) var hidden: Set<HomeSection>

    /// The order Home has always had. Downloaded is off: online, those
    /// books are already in the other sections.
    static let standard = HomeLayout(order: HomeSection.allCases, hidden: [.downloaded])

    /// Repairs a stored layout: duplicates and unknown sections go, and a
    /// section added in a later version joins at the end.
    init(order: [HomeSection], hidden: Set<HomeSection>) {
        var seen = Set<HomeSection>()
        self.order = order.filter { seen.insert($0).inserted } + HomeSection.allCases.filter { !order.contains($0) }
        self.hidden = hidden
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Raw strings, so a section this version does not know is skipped
        // instead of failing the whole layout.
        let order = try container.decode([String].self, forKey: .order).compactMap(HomeSection.init(rawValue:))
        let hidden = try container.decode([String].self, forKey: .hidden).compactMap(HomeSection.init(rawValue:))
        self.init(order: order, hidden: Set(hidden))
    }

    func isShown(_ section: HomeSection) -> Bool { !hidden.contains(section) }

    mutating func setShown(_ section: HomeSection, _ shown: Bool) {
        if shown { hidden.remove(section) } else { hidden.insert(section) }
    }

    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        order.move(fromOffsets: source, toOffset: destination)
    }

    /// The sections to draw, in order. Offline, Downloaded leads whatever
    /// the layout says: it is what can be played.
    func shown(offline: Bool) -> [HomeSection] {
        let chosen = order.filter { isShown($0) }
        guard offline else { return chosen }
        return [.downloaded] + chosen.filter { $0 != .downloaded }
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
    /// The series each Continue Series book stands for, by book id.
    var continueSeriesIDs: [String: String] = [:]
    var recentlyAdded: [LibraryItem] = []
    var downloaded: [LibraryItem] = []

    var isEmpty: Bool {
        now == nil && upNext.isEmpty && continueListening.isEmpty && continueSeries.isEmpty && recentlyAdded.isEmpty && downloaded.isEmpty
    }

    /// `hidesFinished` keeps finished books out of the sections Home fills
    /// by itself (Recently Added, Downloaded). Up Next is the listener's
    /// own queue and is shown as queued.
    init(cache: LibraryCache, downloads: DownloadStore, queue: UpNextQueue, loadedID: String?, hidesFinished: Bool = true) {
        let books = cache.books
        let progress = cache.progress
        func isHidden(_ id: String) -> Bool { hidesFinished && progress[id]?.isFinished == true }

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
        let nextInSeries = Self.continueSeries(cache: cache, excluding: Set(inProgress.map(\.id)) .union([now?.id].compactMap { $0 }))
        continueSeries = nextInSeries.map(\.book)
        continueSeriesIDs = Dictionary(nextInSeries.map { ($0.book.id, $0.seriesID) }, uniquingKeysWith: { first, _ in first })
        let shownSoFar = Set(([now].compactMap { $0 } + upNext + continueListening + continueSeries).map(\.id))
        recentlyAdded = Array(recent.filter { !shownSoFar.contains($0.id) && !isHidden($0.id) }.prefix(20))
        downloaded = downloads.completed.compactMap { cache.book(id: $0.id) ?? $0.cachedItem }
            .filter { $0.id != now?.id && !isHidden($0.id) }
    }

    /// The next unstarted book of every series with a finished book, most
    /// recently finished series first. Series the user removed are left
    /// out, as is a second series offering a book already listed.
    static func continueSeries(cache: LibraryCache, excluding: Set<String>) -> [(book: LibraryItem, seriesID: String)] {
        var result: [(LibraryItem, String, Int64)] = []
        for series in cache.series where !cache.hiddenSeriesIDs.contains(series.id) {
            let finishedTimes = series.books.compactMap { cache.progress(for: $0.bookID) }.filter(\.isFinished)
            guard let lastFinished = finishedTimes.compactMap({ $0.finishedAt ?? $0.lastUpdate }).max() else { continue }
            // Started books in the series appear under Continue instead.
            let next = series.books.first { member in
                let p = cache.progress(for: member.bookID)
                return p?.isFinished != true && (p?.effectiveProgress ?? 0) == 0
            }
            if let next, !excluding.contains(next.bookID), let book = cache.book(id: next.bookID),
               cache.progress(for: next.bookID)?.hideFromContinueListening != true {
                result.append((book, series.id, lastFinished))
            }
        }
        var seen = Set<String>()
        return result.sorted { $0.2 > $1.2 }.filter { seen.insert($0.0.id).inserted }.map { (book: $0.0, seriesID: $0.1) }
    }
}

/// The book in progress, as a raised panel so it leads the screen: cover,
/// title, author, the chapter, a progress line with time left, and the
/// transport. Resume starts playback without opening the player; tapping
/// the cover opens the player (or the book when it is not loaded). For the
/// loaded book the panel is a small player: skip back and forward sit
/// either side of play and pause.
private struct NowCard: View {
    let item: LibraryItem
    let inProgress: Bool

    @Environment(AppModel.self) private var model
    @Environment(PlayerEngine.self) private var player
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.theme) private var theme

    var body: some View {
        let playable = model.isPlayable(item)
        let isLoaded = player.loadedItem?.id == item.id
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Spacing.l))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Spacing.l))
        VStack(alignment: .leading, spacing: Spacing.l) {
            layout {
                Button {
                    if isLoaded { model.isPlayerPresented = true } else { model.show(.book(item.id)) }
                } label: {
                    CoverImage(url: LibraryService.coverURL(for: item), title: item.title, cornerRadius: Radius.coverLarge,
                               dimmed: !playable)
                        .frame(width: CoverSize.hero * (typeSize.isAccessibilitySize ? 1 : 0.62))
                        .shadow(color: .black.opacity(0.2), radius: 10, y: 5)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(item.title)")

                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(inProgress ? "Now" : "Start Something New")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tint)
                        .textCase(.uppercase)
                    Text(item.title)
                        .font(.title3.weight(.bold))
                        .lineLimit(3)
                    if !item.authorName.isEmpty {
                        Text(item.authorName).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                    if isLoaded { NowChapter() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home.now")
            }

            if inProgress { NowProgress(item: item) }

            HStack(spacing: Spacing.m) {
                if isLoaded {
                    NowSkipButton(forward: false)
                }
                Button {
                    model.togglePlayOrStart(item)
                } label: {
                    NowButtonLabel(item: item, inProgress: inProgress)
                        .frame(maxWidth: .infinity)
                        .onAccentLabel()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!playable)
                .accessibilityIdentifier("home.resume")
                if isLoaded {
                    NowSkipButton(forward: true)
                }
            }
            if !playable {
                Text("Not downloaded").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: 640, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: Radius.card + 4, style: .continuous)
                .fill(theme?.surface.color ?? Color(.secondarySystemBackground))
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.card + 4, style: .continuous)
                .strokeBorder(.tint.opacity(0.35), lineWidth: 1)
        }
        .themedText()
        .bookMenu(item)
    }
}

/// The loaded book's chapter. Reads `currentTime` through the chapter, so
/// it is its own leaf.
private struct NowChapter: View {
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        if let title = player.currentChapter?.title, !title.isEmpty {
            Text(title).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// How far through the book, and the time left at the current speed. The
/// loaded book updates live from the player, so this is its own leaf.
private struct NowProgress: View {
    let item: LibraryItem
    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryCache.self) private var cache

    var body: some View {
        let isLoaded = player.loadedItem?.id == item.id
        let stored = cache.progress(for: item.id)
        let fraction = isLoaded ? player.progress : (stored?.effectiveProgress ?? 0)
        let left: Double? = isLoaded ? player.timeLeftInBook
            : stored.map { max(item.duration - $0.currentTime, 0) } ?? (item.duration > 0 ? item.duration : nil)
        VStack(alignment: .leading, spacing: Spacing.xs + 2) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.25))
                    Capsule().fill(.tint).frame(width: max(geo.size.width * min(max(fraction, 0), 1), 4))
                }
            }
            .frame(height: 5)
            HStack {
                Text("\(Int((min(max(fraction, 0), 1) * 100).rounded()))%")
                Spacer()
                if let left { Text(TimeFormat.left(left)) }
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Progress")
        .accessibilityValue("\(Int((min(max(fraction, 0), 1) * 100).rounded())) percent\(left.map { ", \(TimeFormat.spoken($0)) left" } ?? "")")
    }
}

/// Skip back or forward by the configured interval, for the loaded book.
private struct NowSkipButton: View {
    let forward: Bool
    @Environment(PlayerEngine.self) private var player

    var body: some View {
        let seconds = Int(forward ? player.skipForwardInterval : player.skipBackInterval)
        Button {
            if forward { player.skipForward() } else { player.skipBackward() }
        } label: {
            Image(systemName: Self.symbol(forward ? "goforward" : "gobackward", seconds))
                .font(.title2.weight(.medium))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel("Skip \(forward ? "forward" : "back") \(seconds) seconds")
        .accessibilityIdentifier(forward ? "home.skipForward" : "home.skipBack")
    }

    /// The numbered symbol when SF Symbols has one for the interval.
    static func symbol(_ base: String, _ seconds: Int) -> String {
        [5, 10, 15, 30, 45, 60, 75, 90].contains(seconds) ? "\(base).\(seconds)" : base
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

struct Shelf: View {
    let title: String
    let items: [LibraryItem]
    let id: String
    var removal: BookMenu.Removal?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(title)
                .font(.sectionTitle)
                .themedText()
                .padding(.horizontal)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Spacing.l) {
                    ForEach(items) { item in
                        BookLink(item: item) {
                            BookGridCell(item: item)
                                .frame(width: CoverSize.shelf)
                        }
                        .bookMenu(item, removal: removal)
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
                Text("Up Next").font(.sectionTitle).themedText().accessibilityAddTraits(.isHeader)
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
        .sheet(isPresented: $isEditing) { UpNextEditor().themed() }
    }
}

/// Reorder and remove Up Next.
struct UpNextEditor: View {
    @Environment(UpNextQueue.self) private var queue
    @Environment(LibraryCache.self) private var cache
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ThemedList {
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
