import SwiftUI

/// Home tab — curated personalized shelves from the server, plus collections.
struct HomeView: View {
    let store: LibraryStore
    let onTap: (LibraryItem) -> Void

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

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
            VStack(alignment: .leading, spacing: ABSSpacing.sectionGap) {
                header

                ForEach(store.bookShelves) { shelf in
                    shelfSection(shelf)
                }

                if !store.collections.isEmpty {
                    collectionsSection(collections: store.collections)
                }

                Color.clear.frame(height: 40)
            }
            .padding(.top, 70)
        }
        .refreshable { await store.refresh() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AUDIOBOOKSHELF")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.accent)
            Text(store.selectedLibrary?.name ?? "My Library")
                .font(ABSFont.pageTitle)
                .foregroundStyle(theme.text)
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private func shelfSection(_ shelf: PersonalizedShelf) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(shelf.label.uppercased())
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, ABSSpacing.screenHorizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(shelf.entities ?? []) { item in
                        Button {
                            onTap(item)
                        } label: {
                            BookCard(
                                item: item,
                                coverURL: store.coverURL(for: item),
                                progress: store.progressByItem[item.id]
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, ABSSpacing.screenHorizontal)
            }
        }
    }

    private func collectionsSection(collections: [AbsCollection]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("COLLECTIONS")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, ABSSpacing.screenHorizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(collections) { collection in
                        NavigationLink(value: collection) {
                            CollectionChip(collection: collection)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, ABSSpacing.screenHorizontal)
            }
        }
    }
}
