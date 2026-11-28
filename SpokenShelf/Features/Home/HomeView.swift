import SwiftUI

/// Home — greeting + a single hero that doubles as the "small player" when
/// something is loaded, a Continue Listening strip, and the personalized
/// shelves the server exposes (user-configurable).
struct HomeView: View {
    let store: LibraryStore
    let onSelect: (LibraryItem) -> Void
    let onResumeInline: (LibraryItem) -> Void
    let onOpenNowPlaying: () -> Void

    @Environment(ThemeManager.self) private var themeManager
    @Environment(PlayerEngine.self) private var player
    @Environment(HomePreferences.self) private var homePrefs

    @State private var showingCustomize = false

    private var theme: Theme { themeManager.current }

    /// The player is the hero source whenever an item is loaded (even if
    /// paused), so dismissing the full-screen player lands on a Home that
    /// still knows what you were on. Falls back to Continue Listening.
    private var heroItem: LibraryItem? {
        if let loaded = player.loadedItem { return loaded }
        return store.continueListening.first ?? store.allBooks.first
    }

    /// Continue-listening queue excluding whatever's shown in the hero.
    private var continueStrip: [LibraryItem] {
        let all = store.continueListening
        guard let hero = heroItem else { return all }
        return all.filter { $0.id != hero.id }
    }

    /// Identify which shelf a given shelf ID maps onto for context menus.
    private func shelfContext(for shelfID: String) -> BookShelfContext {
        switch shelfID {
        case "continue-listening": return .continueListening
        case "continue-series": return .continueSeries
        default: return .none
        }
    }

    /// Non-hero shelves in server order, filtered by user preferences and
    /// the "continue listening" shelf (already the hero + strip).
    private var orderedShelves: [PersonalizedShelf] {
        guard !store.isOfflineMode else { return [] }
        return store.shelves.filter { shelf in
            guard !HomePreferences.heroShelfIDs.contains(shelf.id) else { return false }
            guard homePrefs.isVisible(shelf.id) else { return false }
            if shelf.isBookShelf { return !(shelf.bookEntities?.isEmpty ?? true) }
            if shelf.isSeriesShelf { return !(shelf.seriesEntities?.isEmpty ?? true) }
            return false
        }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                theme.bg.ignoresSafeArea()
                content
            }
            .navigationDestination(for: LibraryItem.self) { item in
                BookDetailView(item: item, store: store, onPlay: onSelect)
            }
            .navigationDestination(for: AbsSeries.self) { series in
                SeriesDetailView(series: series, store: store, onPlay: onSelect)
            }
            .sheet(isPresented: $showingCustomize) {
                HomeCustomizeSheet()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .idle, .loading:
            ProgressView().tint(theme.accent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let msg):
            errorView(msg)
        case .loaded:
            loadedView
        }
    }

    private func errorView(_ msg: String) -> some View {
        VStack(spacing: 16) {
            Text("Couldn't load library")
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
            Text(msg)
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Retry") { Task { await store.refresh() } }
                .font(ABSFont.button)
                .foregroundStyle(theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var loadedView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                greeting
                    .padding(.horizontal, ABSSpacing.screenHorizontal)

                if let item = heroItem {
                    heroCard(for: item)
                        .padding(.horizontal, ABSSpacing.screenHorizontal)
                }

                if !continueStrip.isEmpty {
                    continueListeningStrip
                }

                ForEach(orderedShelves) { shelf in
                    shelfSection(for: shelf)
                }

                Color.clear.frame(height: 40)
            }
            .padding(.top, 24)
        }
        .refreshable { await store.refresh() }
    }

    private var greeting: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.isOfflineMode ? "OFFLINE MODE" : Self.timeOfDayGreeting().uppercased())
                    .font(ABSFont.sectionLabel)
                    .foregroundStyle(theme.accent)
                Text(greetingTitle)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(theme.text)
                if store.isOfflineMode {
                    Text("Showing downloaded audiobooks only.")
                        .font(ABSFont.listMeta)
                        .foregroundStyle(theme.textSecondary)
                        .padding(.top, 4)
                }
            }
            Spacer()
            if !store.isOfflineMode {
                Button {
                    showingCustomize = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                        .padding(10)
                        .background(theme.pill)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Customize Home")
                .accessibilityIdentifier("home-customize")
            }
        }
    }

    private var greetingTitle: String {
        if store.isOfflineMode { return "Downloaded Books" }
        return player.loadedItem != nil ? "Now Playing" : "What's next?"
    }

    // MARK: - Hero

    @ViewBuilder
    private func heroCard(for item: LibraryItem) -> some View {
        let content: AnyView = player.loadedItem?.id == item.id
            ? AnyView(activePlayerHero(for: item))
            : AnyView(resumeHero(for: item))
        content.bookContextMenu(item: item, store: store, context: .continueListening)
    }

    /// Hero when the player has this item loaded. Acts as the "small player":
    /// shows live progress, play/pause, and opens full-screen on tap.
    private func activePlayerHero(for item: LibraryItem) -> some View {
        let engineProgress = player.progress
        let elapsed = player.currentTime
        let remaining = max(0, player.duration - elapsed)
        return VStack(spacing: 0) {
            Button {
                onOpenNowPlaying()
            } label: {
                HStack(alignment: .top, spacing: 14) {
                    CoverImage(url: store.coverURL(for: item), title: item.title, cornerRadius: ABSSpacing.coverRadiusMedium, fallbackFontSize: 14)
                        .frame(width: ABSSpacing.posterCardWidth, height: ABSSpacing.posterCardHeight)
                        .shadow(color: .black.opacity(0.6), radius: 12, x: 0, y: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(statusLabel.uppercased())
                            .font(ABSFont.sectionLabel)
                            .foregroundStyle(theme.accent)
                        Text(item.title)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(theme.text)
                            .lineLimit(3)
                        Text(item.authorName)
                            .font(ABSFont.nowMetaSecondary)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        ProgressBar(progress: engineProgress, height: 3)
                        HStack {
                            Text(DurationFormatter.clock(seconds: elapsed))
                            Spacer()
                            Text("-" + DurationFormatter.clock(seconds: remaining))
                        }
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(theme.textTertiary)
                    }
                    .frame(height: ABSSpacing.posterCardHeight, alignment: .topLeading)
                }
                .padding(16)
            }
            .buttonStyle(.plain)

            HStack(spacing: 0) {
                transportButton(systemName: "gobackward.\(Int(player.skipInterval))") { player.skipBackward() }
                Divider().frame(width: 1).background(theme.border)
                Button {
                    player.togglePlay()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                        Text(player.isPlaying ? "Pause" : (player.currentTime > 0 ? "Resume" : "Play"))
                            .font(ABSFont.button)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.accent)
                }
                .buttonStyle(.plain)
                Divider().frame(width: 1).background(theme.border)
                transportButton(systemName: "goforward.\(Int(player.skipInterval))") { player.skipForward() }
            }
        }
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius)
                .stroke(theme.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 18, x: 0, y: 10)
    }

    private var statusLabel: String {
        switch player.state {
        case .playing: return "Now Playing"
        case .loading: return "Loading"
        case .failed: return "Error"
        default: return "Paused"
        }
    }

    private func transportButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.text)
                .frame(width: 64, height: 48)
                .background(theme.card)
        }
        .buttonStyle(.plain)
    }

    /// Hero when no playback is active — tap card goes to detail, Play button
    /// starts playback.
    private func resumeHero(for item: LibraryItem) -> some View {
        let progress = store.progressByItem[item.id]
        return VStack(spacing: 0) {
            NavigationLink(value: item) {
                HStack(alignment: .top, spacing: 14) {
                    CoverImage(url: store.coverURL(for: item), title: item.title, cornerRadius: ABSSpacing.coverRadiusMedium, fallbackFontSize: 14)
                        .frame(width: ABSSpacing.posterCardWidth, height: ABSSpacing.posterCardHeight)
                        .shadow(color: .black.opacity(0.6), radius: 12, x: 0, y: 6)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(progress == nil ? "START LISTENING" : "JUMP BACK IN")
                            .font(ABSFont.sectionLabel)
                            .foregroundStyle(theme.accent)
                        Text(item.title)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(theme.text)
                            .lineLimit(3)
                        Text(item.authorName)
                            .font(ABSFont.nowMetaSecondary)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let progress {
                            ProgressBar(progress: progress.effectiveProgress, height: 3)
                            Text(DurationFormatter.shortRemaining(seconds: max(0, item.duration - progress.currentTime)))
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textTertiary)
                        } else if item.duration > 0 {
                            Text(DurationFormatter.compact(seconds: item.duration))
                                .font(.system(size: 11))
                                .foregroundStyle(theme.textTertiary)
                        }
                    }
                    .frame(height: ABSSpacing.posterCardHeight, alignment: .topLeading)
                }
                .padding(16)
            }
            .buttonStyle(.plain)

            Button {
                onResumeInline(item)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text(progress == nil ? "Play" : "Resume")
                        .font(ABSFont.button)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(theme.accent)
            }
            .buttonStyle(.plain)
        }
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: ABSSpacing.largeCardRadius)
                .stroke(theme.border, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.3), radius: 18, x: 0, y: 10)
    }

    // MARK: - Strips

    private var continueListeningStrip: some View {
        shelfHeader(title: "CONTINUE LISTENING", count: continueStrip.count) {
            bookHStrip(items: continueStrip, context: .continueListening)
        }
    }

    @ViewBuilder
    private func shelfSection(for shelf: PersonalizedShelf) -> some View {
        if shelf.isBookShelf {
            // Continue Series goes through the store so optimistic
            // "remove series" filters apply without a round-trip.
            let books = shelf.id == "continue-series" ? store.continueSeries : (shelf.bookEntities ?? [])
            if !books.isEmpty {
                shelfHeader(title: shelf.label.uppercased(), count: books.count) {
                    bookHStrip(items: books, context: shelfContext(for: shelf.id))
                }
            }
        } else if shelf.isSeriesShelf, let series = shelf.seriesEntities, !series.isEmpty {
            shelfHeader(title: shelf.label.uppercased(), count: series.count) {
                seriesHStrip(items: series)
            }
        }
    }

    @ViewBuilder
    private func shelfHeader<Content: View>(title: String, count: Int, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline) {
                Text(title)
                    .font(ABSFont.sectionLabel)
                    .foregroundStyle(theme.textSecondary)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.textTertiary)
            }
            .padding(.horizontal, ABSSpacing.screenHorizontal)
            content()
        }
    }

    private func bookHStrip(items: [LibraryItem], context: BookShelfContext = .none) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(items) { item in
                    NavigationLink(value: item) {
                        bookPoster(item)
                    }
                    .buttonStyle(.plain)
                    .bookContextMenu(item: item, store: store, context: context)
                }
            }
            .padding(.horizontal, ABSSpacing.screenHorizontal)
        }
    }

    private func bookPoster(_ item: LibraryItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                CoverImage(url: store.coverURL(for: item), title: item.title, cornerRadius: ABSSpacing.coverRadiusMedium, fallbackFontSize: 12)
                    .frame(width: ABSSpacing.posterCardWidth, height: ABSSpacing.posterCardHeight)
                    .shadow(color: .black.opacity(0.4), radius: 8, x: 0, y: 4)
                if let p = store.progressByItem[item.id], p.effectiveProgress > 0, !p.isFinished {
                    ProgressBar(progress: p.effectiveProgress, height: 2)
                        .frame(width: ABSSpacing.posterCardWidth)
                        .padding(.bottom, 4)
                }
            }
            Text(item.title)
                .font(ABSFont.listTitle)
                .foregroundStyle(theme.text)
                .lineLimit(2, reservesSpace: true)
                .frame(width: ABSSpacing.posterCardWidth, alignment: .leading)
            Text(item.authorName)
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
                .lineLimit(1)
                .frame(width: ABSSpacing.posterCardWidth, alignment: .leading)
        }
    }

    private func seriesHStrip(items: [AbsSeries]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(items) { series in
                    NavigationLink(value: series) {
                        seriesPoster(series)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, ABSSpacing.screenHorizontal)
        }
    }

    private func seriesPoster(_ series: AbsSeries) -> some View {
        let primary = (series.books ?? []).first
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                if let primary {
                    CoverImage(url: store.coverURL(for: primary), title: primary.title, cornerRadius: ABSSpacing.coverRadiusMedium, fallbackFontSize: 12)
                        .frame(width: ABSSpacing.posterCardWidth, height: ABSSpacing.posterCardHeight)
                        .shadow(color: .black.opacity(0.4), radius: 8, x: 0, y: 4)
                } else {
                    RoundedRectangle(cornerRadius: ABSSpacing.coverRadiusMedium)
                        .fill(theme.card)
                        .frame(width: ABSSpacing.posterCardWidth, height: ABSSpacing.posterCardHeight)
                        .overlay(
                            Image(systemName: "books.vertical")
                                .foregroundStyle(theme.textTertiary)
                        )
                }
                Text("\(series.bookCount)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(6)
            }
            Text(series.name)
                .font(ABSFont.listTitle)
                .foregroundStyle(theme.text)
                .lineLimit(2, reservesSpace: true)
                .frame(width: ABSSpacing.posterCardWidth, alignment: .leading)
            Text("\(series.bookCount) book\(series.bookCount == 1 ? "" : "s")")
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
                .frame(width: ABSSpacing.posterCardWidth, alignment: .leading)
        }
    }

    private static func timeOfDayGreeting() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        case 17..<22: return "Good evening"
        default: return "Late night"
        }
    }
}

/// Sheet for toggling which personalized shelves appear on Home.
private struct HomeCustomizeSheet: View {
    @Environment(HomePreferences.self) private var homePrefs
    @Environment(ThemeManager.self) private var themeManager
    @Environment(\.dismiss) private var dismiss

    private var theme: Theme { themeManager.current }

    fileprivate struct Row: Identifiable {
        let id: String
        let label: String
        let subtitle: String
        let editable: Bool
    }

    private var rows: [Row] {
        [
            Row(id: "continue-listening", label: "Continue Listening", subtitle: "Hero card + strip (always on)", editable: false),
            Row(id: "continue-series", label: "Continue Series", subtitle: "Next books in series you're reading", editable: true),
            Row(id: "recently-added", label: "Recently Added", subtitle: "Latest additions to your library", editable: true),
            Row(id: "recent-series", label: "Recent Series", subtitle: "Series recently updated", editable: true),
            Row(id: "discover", label: "Discover", subtitle: "Books you haven't started", editable: true),
            Row(id: "listen-again", label: "Listen Again", subtitle: "Books you've finished", editable: true),
        ]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(rows) { row in
                        row.view(theme: theme, homePrefs: homePrefs)
                    }
                } footer: {
                    Text("Shelves appear in the order your server provides them.")
                        .font(ABSFont.listMeta)
                        .foregroundStyle(theme.textTertiary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.bg.ignoresSafeArea())
            .navigationTitle("Customize Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(theme.accent)
                }
            }
        }
    }
}

@MainActor
private extension HomeCustomizeSheet.Row {
    func view(theme: Theme, homePrefs: HomePreferences) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(ABSFont.listTitle)
                    .foregroundStyle(theme.text)
                Text(subtitle)
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer()
            if editable {
                Toggle("", isOn: Binding(
                    get: { homePrefs.isVisible(id) },
                    set: { homePrefs.setVisible(id, $0) }
                ))
                .labelsHidden()
                .tint(theme.accent)
            } else {
                Text("ON")
                    .font(ABSFont.sectionLabel)
                    .foregroundStyle(theme.textTertiary)
            }
        }
        .listRowBackground(theme.card)
    }
}
