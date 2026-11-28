import SwiftUI

@main
struct SpokenShelfApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
                    player.onStreamingLoad = { item in autoDownloadIfEnabled(item) }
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
        player.skipInterval = Double(settings.skipInterval)
    }

    /// "Auto-Download on WiFi": a book that starts streaming is also saved
    /// for offline use. The download is always Wi-Fi only, whatever the
    /// cellular setting says about manual downloads.
    private func autoDownloadIfEnabled(_ item: LibraryItem) {
        guard settings.autoDownload, downloadStore.record(for: item.id) == nil else { return }
        let manager = downloadHolder.manager
        Task {
            do {
                try await manager.startDownload(item: item, auth: auth, allowsCellular: false)
            } catch {
                #if DEBUG
                print("[SpokenShelfApp] auto-download failed: \(error)")
                #endif
            }
        }
    }
}
