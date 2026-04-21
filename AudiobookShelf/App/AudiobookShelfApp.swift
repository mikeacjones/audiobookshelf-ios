import SwiftUI

@main
struct AudiobookShelfApp: App {
    @State private var auth: AuthStore
    @State private var theme = ThemeManager()
    @State private var player: PlayerEngine
    private let nowPlaying = NowPlayingController()

    init() {
        let authStore = AuthStore()
        let engine = PlayerEngine(
            service: { LibraryService(client: authStore.client) },
            tokenProvider: { authStore.token },
            deviceID: DeviceID.current
        )
        _auth = State(initialValue: authStore)
        _player = State(initialValue: engine)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(theme)
                .environment(player)
                .onAppear { player.attach(nowPlaying: nowPlaying) }
                .preferredColorScheme(.dark)
        }
    }
}
