import SwiftUI

enum RootTab: Hashable {
    case home, library, settings
}

struct RootTabView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager
    @Environment(PlayerEngine.self) private var player
    @Environment(DownloadStore.self) private var downloadStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: RootTab = .home
    @State private var store: LibraryStore?
    @State private var playingItem: LibraryItem?

    private var theme: Theme { themeManager.current }

    var body: some View {
        TabView(selection: $tab) {
            Group {
                if let store {
                    HomeView(store: store, onSelect: startPlayback, onResumeInline: resumeInline, onOpenNowPlaying: openNowPlaying)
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
            .toolbarBackground(theme.card, for: .tabBar)
            .toolbarBackground(.visible, for: .tabBar)
            .toolbarColorScheme(.dark, for: .tabBar)
        }
        .tint(theme.accent)
        .fullScreenCover(item: $playingItem, onDismiss: { tab = .home }) { item in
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
        .onChange(of: scenePhase) { _, newValue in
            guard newValue == .active, let store else { return }
            Task {
                await player.syncPendingProgress()
                await store.refresh()
            }
        }
    }

    /// Called when the user explicitly taps "Play" (hero button, detail Play,
    /// series row, etc). Loads the item and opens Now Playing.
    func startPlayback(_ item: LibraryItem) {
        playingItem = item
    }

    /// Re-opens the full-screen Now Playing view for the item the engine
    /// already has loaded. No-op if nothing is loaded.
    func openNowPlaying() {
        if let item = player.loadedItem { playingItem = item }
    }

    /// Loads the item and starts playback without presenting the full-screen
    /// player — used by the Home hero's Resume button so the user stays on
    /// Home and the hero flips to the active-player layout inline.
    func resumeInline(_ item: LibraryItem) {
        Task {
            if player.loadedItem?.id != item.id {
                await player.load(item: item)
            }
            player.play()
        }
    }

    private func loadIfNeeded() async {
        if store == nil {
            let service = LibraryService(client: auth.client)
            store = LibraryStore(
                service: service,
                token: auth.token,
                downloadStore: downloadStore,
                progressStore: player.progressStore
            )
        }
        await player.syncPendingProgress()
        if case .idle = store?.state { await store?.load() }

        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["SPOKENSHELF_DEBUG_AUTOPLAY"] == "1",
           let store, case .loaded = store.state,
           let first = store.continueListening.first ?? store.allBooks.first {
            startPlayback(first)
        }
        if env["SPOKENSHELF_DEBUG_LOAD_ONLY"] == "1",
           let store, case .loaded = store.state,
           let first = store.continueListening.first ?? store.allBooks.first {
            Task { await player.load(item: first) }
        }
        if let target = env["SPOKENSHELF_DEBUG_START_AT"] {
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
