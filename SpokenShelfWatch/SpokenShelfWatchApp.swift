import SwiftUI

/// The Apple Watch app. For now it is only a placeholder that proves the
/// target builds, embeds in the iPhone app and links ShelfCore; the
/// screens (Now Playing, Shelf, Book) arrive with the phone link.
@main
struct SpokenShelfWatchApp: App {
    var body: some Scene {
        WindowGroup {
            PlaceholderView()
        }
    }
}
