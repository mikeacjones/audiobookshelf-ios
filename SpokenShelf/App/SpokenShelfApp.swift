import ShelfCore
import SwiftUI

@main
struct SpokenShelfApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel? = SpokenShelfApp.isHostingUnitTests ? nil : AppModel()

    /// True when this process was launched only to host the unit tests.
    /// (UI tests launch the app as its own process, without this variable,
    /// and get the real app.)
    ///
    /// The tests build every object they need themselves. Without this the
    /// host also started the real app beside them: the sign-in screen with
    /// its keyboard, an app session on the simulator's real Keychain, a
    /// network monitor, and a sync if that simulator happened to be signed
    /// in. That slowed the run, filled the log with keyboard warnings, and
    /// let the app's own activity leak into tests through shared state.
    static let isHostingUnitTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if let model {
                RootView(model: model, onEnterDemo: enterDemo, onLeaveDemo: leaveDemo)
                    .id(ObjectIdentifier(model))
            } else {
                Text("Running unit tests")
            }
        }
    }

    /// "Try the demo library": rebuild the app around the demo server.
    private func enterDemo() {
        DemoMode.setActive(true)
        model = AppModel(isDemo: true)
    }

    private func leaveDemo() {
        DemoMode.setActive(false)
        model = AppModel(isDemo: false)
    }
}
