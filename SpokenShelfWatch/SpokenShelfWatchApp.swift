import ShelfCore
import SwiftUI

/// The Apple Watch app. In this phase it is the iPhone's remote: Now
/// Playing controls the phone's player, and the Shelf lists what the phone
/// published.
@main
struct SpokenShelfWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var appDelegate
    @State private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .task { await model.start() }
                // A tap on the widget.
                .onOpenURL { url in
                    guard url == WatchWidgetSnapshot.resumeURL else { return }
                    Task { await model.resumeFromWidget() }
                }
        }
    }
}
