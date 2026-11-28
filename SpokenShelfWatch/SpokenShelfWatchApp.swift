import SwiftUI

/// The Apple Watch app. So far it shows what the phone tells it: the
/// phone's player and the watch shelf. The real screens (Now Playing,
/// Shelf, Book) replace `PlaceholderView`.
@main
struct SpokenShelfWatchApp: App {
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            PlaceholderView(model: model)
                .task { model.start() }
        }
    }
}
