import SwiftUI

enum NavRoute: Hashable {
    case settings
}

struct LibraryHomeView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager
    @Environment(PlayerEngine.self) private var player

    @State private var store: LibraryStore?
    @State private var playingItem: LibraryItem?
    @State private var path: [NavRoute] = []

    private var theme: Theme { themeManager.current }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack(alignment: .bottom) {
                theme.bg.ignoresSafeArea()
                content
                MiniPlayer {
                    if let item = player.loadedItem { playingItem = item }
                }
                .padding(.bottom, 8)
            }
            .navigationDestination(for: AbsCollection.self) { collection in
                CollectionDetailView(collection: collection, store: store, onTap: handleItemTap)
            }
            .navigationDestination(for: NavRoute.self) { route in
                switch route {
                case .settings: SettingsView()
                }
            }
            .fullScreenCover(item: $playingItem) { item in
                NowPlayingView(item: item)
                    .environment(player)
                    .environment(themeManager)
            }
        }
        .task { await loadIfNeeded() }
    }

    @ViewBuilder
    private var content: some View {
        if let store {
            switch store.state {
            case .loading, .idle:
                ProgressView().tint(theme.accent)
            case .failed(let msg):
                errorView(msg)
            case .loaded:
                loadedView(store: store)
            }
        } else {
            ProgressView().tint(theme.accent)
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
            Button("Retry") { Task { await store?.refresh() } }
                .font(ABSFont.button)
                .foregroundStyle(theme.accent)
            Button("Sign Out") { auth.signOut() }
                .font(ABSFont.listMeta)
                .foregroundStyle(theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadedView(store: LibraryStore) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ABSSpacing.sectionGap) {
                header(libraryName: store.selectedLibrary?.name ?? "My Library")

                if !store.continueListening.isEmpty {
                    continueListeningSection(items: store.continueListening, store: store)
                }

                if !store.allBooks.isEmpty {
                    allBooksSection(items: store.allBooks, store: store)
                }

                if !store.collections.isEmpty {
                    collectionsSection(collections: store.collections)
                }

                Color.clear.frame(height: 96)
            }
            .padding(.top, 70)
        }
        .refreshable { await store.refresh() }
    }

    private func header(libraryName: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text("AUDIOBOOKSHELF")
                        .font(ABSFont.sectionLabel)
                        .foregroundStyle(theme.accent)
                    Text(libraryName)
                        .font(ABSFont.pageTitle)
                        .foregroundStyle(theme.text)
                }
                Spacer()
                NavigationLink(value: NavRoute.settings) {
                    Image(systemName: "gear")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(theme.textSecondary)
                }
            }
        }
        .padding(.horizontal, ABSSpacing.screenHorizontal)
    }

    private func continueListeningSection(items: [LibraryItem], store: LibraryStore) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("CONTINUE LISTENING")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, ABSSpacing.screenHorizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(items) { item in
                        Button {
                            handleItemTap(item)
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

    private func allBooksSection(items: [LibraryItem], store: LibraryStore) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ALL BOOKS")
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, ABSSpacing.screenHorizontal)

            VStack(spacing: 0) {
                ForEach(Array(items.prefix(30).enumerated()), id: \.element.id) { index, item in
                    Button {
                        handleItemTap(item)
                    } label: {
                        BookRow(
                            item: item,
                            coverURL: store.coverURL(for: item),
                            progress: store.progressByItem[item.id],
                            showSeparator: index < min(29, items.count - 1)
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

    private func handleItemTap(_ item: LibraryItem) {
        playingItem = item
    }

    private func loadIfNeeded() async {
        if store == nil {
            let service = LibraryService(client: auth.client)
            store = LibraryStore(service: service, token: auth.token)
        }
        if case .idle = store?.state { await store?.load() }
        #if DEBUG
        if ProcessInfo.processInfo.environment["ABS_DEBUG_AUTOPLAY"] == "1",
           let store, case .loaded = store.state,
           let first = store.continueListening.first ?? store.allBooks.first {
            handleItemTap(first)
        }
        if ProcessInfo.processInfo.environment["ABS_DEBUG_START_AT"] == "settings" {
            path = [.settings]
        }
        #endif
    }
}

