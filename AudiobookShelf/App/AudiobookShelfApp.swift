import SwiftUI

@main
struct AudiobookShelfApp: App {
    @State private var auth = AuthStore()
    @State private var theme = ThemeManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(theme)
                .preferredColorScheme(.dark)
        }
    }
}
