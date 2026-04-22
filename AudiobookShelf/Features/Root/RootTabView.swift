import SwiftUI

enum RootTab: Hashable {
    case home, library, settings
}

struct RootTabView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager
    @Environment(PlayerEngine.self) private var player

    @State private var tab: RootTab = .home
    @State private var store: LibraryStore?
    @State private var playingItem: LibraryItem?

    private var theme: Theme { themeManager.current }

    private var hasActivePlayback: Bool {
        player.loadedItem != nil && player.state != .idle
    }

    var body: some View {
        TabView(selection: $tab) {
            Group {
                if let store {
                    HomeView(store: store, onSelect: startPlayback)
                        .tabItem { Label("Home", systemImage: "square.stack") }
                        .tag(RootTab.home)

                    LibraryView(store: store, onPlay: startPlayback)
                        .tabItem { Label("Library", systemImage: "books.vertical") }
                        .tag(RootTab.library)
                } else {
                    ProgressView()
                        .tint(theme.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bg)
                        .tabItem { Label("Home", systemImage: "square.stack") }
                        .tag(RootTab.home)
                }
                SettingsTabView()
                    .tabItem { Label("Settings", systemImage: "gear") }
                    .tag(RootTab.settings)
            }
            .toolbar(hasActivePlayback ? .hidden : .visible, for: .tabBar)
            .toolbarBackground(theme.card, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .toolbarColorScheme(.dark, for: .tabBar)
        }
        .tint(theme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if hasActivePlayback {
                MiniPlayer {
                    if let item = player.loadedItem { playingItem = item }
                }
                .padding(.horizontal, ABSSpacing.screenHorizontal)
                .padding(.top, 6)
                .padding(.bottom, 8)
                .background(
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .ignoresSafeArea(edges: .bottom)
                )
            }
        }
        .fullScreenCover(item: $playingItem) { item in
            NowPlayingView(item: item)
                .environment(player)
                .environment(themeManager)
        }
        .task { await loadIfNeeded() }
        .onChange(of: auth.state) { _, newValue in
            if case .signedIn = newValue {
                Task { await loadIfNeeded() }
            }
        }
    }

    /// Called when the user explicitly taps "Play" (hero button, detail Play,
    /// series row, etc). Loads the item and opens Now Playing.
    func startPlayback(_ item: LibraryItem) {
        playingItem = item
    }

    private func loadIfNeeded() async {
        if store == nil {
            let service = LibraryService(client: auth.client)
            store = LibraryStore(service: service, token: auth.token)
        }
        if case .idle = store?.state { await store?.load() }

        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["ABS_DEBUG_AUTOPLAY"] == "1",
           let store, case .loaded = store.state,
           let first = store.continueListening.first ?? store.allBooks.first {
            startPlayback(first)
        }
        if env["ABS_DEBUG_LOAD_ONLY"] == "1",
           let store, case .loaded = store.state,
           let first = store.continueListening.first ?? store.allBooks.first {
            Task { await player.load(item: first) }
        }
        if let target = env["ABS_DEBUG_START_AT"] {
            switch target {
            case "settings": tab = .settings
            case "library": tab = .library
            default: break
            }
        }
        #endif
    }
}

/// Wraps the existing SettingsView in a NavigationStack for the tab.
private struct SettingsTabView: View {
    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    var body: some View {
        NavigationStack {
            SettingsView()
                .toolbar(.hidden, for: .navigationBar)
        }
    }
}
