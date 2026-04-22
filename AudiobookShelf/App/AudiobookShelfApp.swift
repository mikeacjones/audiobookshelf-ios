import SwiftUI

@main
struct AudiobookShelfApp: App {
    @State private var auth: AuthStore
    @State private var theme = ThemeManager()
    @State private var settings = SettingsStore()
    @State private var homePrefs = HomePreferences()
    @State private var player: PlayerEngine
    @State private var downloadStore = DownloadStore()
    @State private var downloadHolder: DownloadManagerHolder
    private let nowPlaying = NowPlayingController()

    init() {
        let authStore = AuthStore()
        let engine = PlayerEngine(
            service: { LibraryService(client: authStore.client) },
            tokenProvider: { authStore.token },
            deviceID: DeviceID.current
        )
        let store = DownloadStore()
        let manager = DownloadManager(store: store)
        engine.downloadStore = store
        _auth = State(initialValue: authStore)
        _player = State(initialValue: engine)
        _downloadStore = State(initialValue: store)
        _downloadHolder = State(initialValue: DownloadManagerHolder(manager: manager))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(theme)
                .environment(settings)
                .environment(homePrefs)
                .environment(player)
                .environment(downloadStore)
                .environment(downloadHolder)
                .onAppear {
                    player.attach(nowPlaying: nowPlaying)
                    applySettingsToNowPlaying()
                    settings.onChange = { applySettingsToNowPlaying() }
                }
                .preferredColorScheme(.dark)
        }
    }

    private func applySettingsToNowPlaying() {
        nowPlaying.allowScrubbing = !settings.disableScrubbing
        nowPlaying.allowSkip = !settings.disableSkipButtons
        player.setRate(Float(settings.defaultSpeed))
    }
}
