import SwiftUI

@main
struct SpokenShelfApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model, onEnterDemo: enterDemo, onLeaveDemo: leaveDemo)
                .id(ObjectIdentifier(model))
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
