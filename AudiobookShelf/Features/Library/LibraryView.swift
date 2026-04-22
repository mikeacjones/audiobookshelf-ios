import SwiftUI

/// Library tab — full paginated browser with search + sort.
struct LibraryView: View {
    let store: LibraryStore
    let onTap: (LibraryItem) -> Void

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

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
                CollectionDetailView(collection: collection, store: store, onTap: onTap)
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
            list
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                searchBar
                sortRow
                booksList
                if store.hasMoreItems {
                    footer
                        .onAppear {
                            Task { await store.loadMoreItems() }
                        }
                }
                Color.clear.frame(height: 40)
            }
            .padding(.top, 20)
        }
        .refreshable { await store.refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIBRARY")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.accent)
            Text(store.selectedLibrary?.name ?? "All Books")
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
            Text("\(store.totalItems) books")
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textSecondary)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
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
                Button {
                    onTap(item)
                } label: {
                    BookRow(
                        item: item,
                        coverURL: store.coverURL(for: item),
                        progress: store.progressByItem[item.id],
                        showSeparator: index < store.filteredBooks.count - 1
                    )
                }
                .buttonStyle(.plain)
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
