import SwiftUI

struct RootView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var theme

    var body: some View {
        ZStack {
            theme.current.bg.ignoresSafeArea()
            Group {
                switch auth.state {
                case .loading:
                    ProgressView().tint(theme.current.accent)
                case .signedOut:
                    LoginView()
                case .signedIn:
                    LibraryHomeView()
                }
            }
        }
        .tint(theme.current.accent)
        .task {
            await auth.restore()
            #if DEBUG
            await auth.debugAutoLoginIfRequested()
            #endif
        }
    }
}
