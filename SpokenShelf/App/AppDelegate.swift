import ShelfCore
import UIKit

/// Receives the background URLSession relaunch callback, which SwiftUI's
/// `App` has no equivalent for.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        BackgroundDownloadEvents.store(completionHandler, for: identifier)
    }
}
