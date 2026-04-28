import SwiftUI

/// Library tab — full paginated browser with a Books/Collections mode switch,
/// search + sort for Books, and a list for Collections.
struct LibraryView: View {
    let store: LibraryStore
    let onPlay: (LibraryItem) -> Void

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    @State private var mode: Mode = .books

    enum Mode: String, CaseIterable, Identifiable {
        case books, series, collections
        var id: String { rawValue }
        var label: String {
            switch self {
            case .books: return "Books"
            case .series: return "Series"
            case .collections: return "Collections"
            }
        }
    }

    private var bindableSearch: Binding<String> {
        Binding(
            get: { store.searchTerm },
            set: { store.searchTerm = $0 }
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                theme.bg.ignoresSafeArea()
                content
            }
            .navigationDestination(for: AbsCollection.self) { collection in
                CollectionDetailView(collection: collection, store: store)
            }
            .navigationDestination(for: AbsSeries.self) { series in
                SeriesDetailView(series: series, store: store, onPlay: onPlay)
            }
            .navigationDestination(for: LibraryItem.self) { item in
                BookDetailView(item: item, store: store, onPlay: onPlay)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch store.state {
        case .idle, .loading:
            ProgressView().tint(theme.accent)
        case .failed(let msg):
            Text(msg)
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
                .padding()
        case .loaded:
            loadedList
        }
    }

    private var loadedList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if !store.isOfflineMode {
                    modeSwitcher
                }
                switch effectiveMode {
                case .books: booksSection
                case .series: seriesSection
                case .collections: collectionsSection
                }
                Color.clear.frame(height: 40)
            }
            .padding(.top, 20)
        }
        .refreshable { await store.refresh() }
    }

    private var countLabel: String {
        switch effectiveMode {
        case .books: return "\(store.totalItems) books"
        case .series: return "\(store.series.count) series"
        case .collections: return "\(store.collections.count) collections"
        }
    }

    private var effectiveMode: Mode {
        store.isOfflineMode ? .books : mode
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIBRARY")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.accent)
            Text(store.isOfflineMode ? "Downloaded Books" : (store.selectedLibrary?.name ?? "All Books"))
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
            Text(countLabel)
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
            if store.isOfflineMode {
                Text("Offline Mode: only downloaded audiobooks are shown.")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textTertiary)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var modeSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(Mode.allCases) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { mode = option }
                } label: {
                    Text(option.label)
                        .font(.system(size: 13, weight: mode == option ? .semibold : .medium))
                        .foregroundStyle(mode == option ? .white : theme.textSecondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(mode == option ? theme.accent : theme.pill)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("library-mode-\(option.rawValue)")
            }
            Spacer()
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var booksSection: some View {
        VStack(alignment: .leading, spacing: 20) {
            searchBar
            sortRow
            booksList
            if store.hasMoreItems {
                footer
                    .onAppear {
                        Task { await store.loadMoreItems() }
                    }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(theme.textTertiary)
            TextField("", text: bindableSearch, prompt: Text("Search title or author").foregroundStyle(theme.textTertiary))
                .font(ABSFont.body)
                .foregroundStyle(theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !store.searchTerm.isEmpty {
                Button { store.searchTerm = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(theme.textTertiary)
                }
            }
        }
        .padding(12)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.border, lineWidth: 1)
        )
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var sortRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(LibraryStore.Sort.allCases) { option in
                    Button {
                        Task { await store.changeSort(to: option, descending: store.sortDescending) }
                    } label: {
                        Label(option.label, systemImage: store.sort == option ? "checkmark" : "")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(store.sort.label)
                        .font(ABSFont.chip)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(theme.text)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(theme.pill)
                .clipShape(Capsule())
            }
            Button {
                Task { await store.changeSort(to: store.sort, descending: !store.sortDescending) }
            } label: {
                Image(systemName: store.sortDescending ? "arrow.down" : "arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .padding(8)
                    .background(theme.pill)
                    .clipShape(Circle())
            }
            Spacer()
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var booksList: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.filteredBooks.enumerated()), id: \.element.id) { index, item in
                NavigationLink(value: item) {
                    BookRow(
                        item: item,
                        coverURL: store.coverURL(for: item),
                        progress: store.progressByItem[item.id],
                        showSeparator: index < store.filteredBooks.count - 1
                    )
                }
                .buttonStyle(.plain)
                .bookContextMenu(item: item, store: store)
            }
        }
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
        .overlay(
            RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                .stroke(theme.border, lineWidth: 1)
        )
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private var seriesSection: some View {
        VStack(spacing: 10) {
            if store.series.isEmpty {
                emptySeries
            } else {
                ForEach(store.series) { series in
                    NavigationLink(value: series) {
                        seriesCard(series)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private func seriesCard(_ series: AbsSeries) -> some View {
        HStack(spacing: 12) {
            SeriesCoverStack(series: series, store: store)
                .frame(width: 72, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(series.name)
                    .font(ABSFont.listTitle)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(seriesMeta(series))
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.textTertiary)
        }
        .padding(12)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private func seriesMeta(_ series: AbsSeries) -> String {
        let n = series.bookCount
        let booksLabel = "\(n) book\(n == 1 ? "" : "s")"
        guard let books = series.books else { return booksLabel }
        let finished = books.filter { store.progressByItem[$0.id]?.isFinished == true }.count
        if finished > 0 {
            return "\(booksLabel) · \(finished) finished"
        }
        return booksLabel
    }

    private var emptySeries: some View {
        VStack(spacing: 8) {
            Image(systemName: "books.vertical")
                .font(.system(size: 32))
                .foregroundStyle(theme.textTertiary)
            Text("No series")
                .font(ABSFont.listTitle)
                .foregroundStyle(theme.textSecondary)
            Text("Books grouped by series metadata will appear here.")
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var collectionsSection: some View {
        VStack(spacing: 10) {
            if store.collections.isEmpty {
                emptyCollections
            } else {
                ForEach(store.collections) { collection in
                    NavigationLink(value: collection) {
                        collectionRow(collection)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private func collectionRow(_ collection: AbsCollection) -> some View {
        HStack(spacing: 12) {
            CollectionCoverStack(collection: collection, store: store)
                .frame(width: 72, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(collection.name)
                    .font(ABSFont.listTitle)
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text("\(collection.bookCount) book\(collection.bookCount == 1 ? "" : "s")")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textSecondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.textTertiary)
        }
        .padding(12)
        .background(theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(theme.border, lineWidth: 1)
        )
    }

    private var emptyCollections: some View {
        VStack(spacing: 8) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 32))
                .foregroundStyle(theme.textTertiary)
            Text("No collections yet")
                .font(ABSFont.listTitle)
                .foregroundStyle(theme.textSecondary)
            Text("Create collections on the server to group books here.")
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textTertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var footer: some View {
        HStack {
            Spacer()
            if store.isLoadingMore {
                ProgressView().tint(theme.accent)
            } else {
                Text("Loading more…")
                    .font(ABSFont.listMeta)
                    .foregroundStyle(theme.textTertiary)
            }
            Spacer()
        }
        .padding(.vertical, 20)
    }
}

private struct SeriesCoverStack: View {
    let series: AbsSeries
    let store: LibraryStore

    var body: some View {
        ZStack {
            let books = Array((series.books ?? []).prefix(3))
            ForEach(Array(books.enumerated()), id: \.element.id) { idx, item in
                CoverImage(url: store.coverURL(for: item), title: item.title, cornerRadius: 6, fallbackFontSize: 8)
                    .frame(width: 48, height: 48)
                    .offset(x: CGFloat(idx) * 12, y: 0)
                    .zIndex(Double(3 - idx))
            }
            if books.isEmpty {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 48, height: 48)
                    .overlay(
                        Image(systemName: "books.vertical")
                            .foregroundStyle(.white.opacity(0.3))
                    )
            }
        }
        .frame(width: 72, height: 52, alignment: .leading)
    }
}

private struct CollectionCoverStack: View {
    let collection: AbsCollection
    let store: LibraryStore

    var body: some View {
        ZStack {
            let books = Array((collection.books ?? []).prefix(3))
            ForEach(Array(books.enumerated()), id: \.element.id) { idx, item in
                CoverImage(url: store.coverURL(for: item), title: item.title, cornerRadius: 6, fallbackFontSize: 8)
                    .frame(width: 48, height: 48)
                    .offset(x: CGFloat(idx) * 12, y: 0)
                    .zIndex(Double(3 - idx))
            }
            if books.isEmpty {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.white.opacity(0.08))
                    .frame(width: 48, height: 48)
                    .overlay(
                        Image(systemName: "rectangle.stack")
                            .foregroundStyle(.white.opacity(0.3))
                    )
            }
        }
        .frame(width: 72, height: 52, alignment: .leading)
    }
}
