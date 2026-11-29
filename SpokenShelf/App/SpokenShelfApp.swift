import ShelfCore
import SwiftUI

@main
struct SpokenShelfApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var accounts = Accounts()
    @State private var model: AppModel? = SpokenShelfApp.isHostingUnitTests ? nil : SpokenShelfApp.launchModel()

    /// The demo when it was asked for, else the account last on screen.
    private static func launchModel() -> AppModel {
        #if DEBUG
        // UI tests that sign in to real servers start from no accounts.
        if ProcessInfo.processInfo.arguments.contains("-resetAccounts") {
            let accounts = Accounts()
            for account in accounts.saved { accounts.remove(account.id) }
            AccountEnvironment.live().eraseEverything()
        }
        #endif
        return AppModel(environment: DemoMode.isActive ? .demo : Accounts().activeEnvironment)
    }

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
                    .environment(accounts)
                    .environment(\.accountActions, AccountActions(switchTo: switchAccount, add: addAccount, remove: removeAccount))
                    .onChange(of: model.accountLabel, initial: true) { _, label in
                        if let label, !model.isDemo { accounts.setLabel(label, for: model.environment.id) }
                    }
            } else {
                Text("Running unit tests")
            }
        }
    }

    /// "Try the demo library": rebuild the app around the demo server.
    private func enterDemo() {
        DemoMode.setActive(true)
        rebuild(around: .demo)
    }

    private func leaveDemo() {
        DemoMode.setActive(false)
        rebuild(around: accounts.activeEnvironment)
    }

    // MARK: Accounts

    /// The app is one account's world at a time: changing account stops
    /// what the old one was doing and builds a new model around the other.
    private func rebuild(around environment: AccountEnvironment) {
        model?.prepareToBeReplaced()
        model = AppModel(environment: environment)
    }

    private func switchAccount(_ id: String) {
        guard id != accounts.activeID || model?.isDemo == true else { return }
        accounts.activate(id)
        rebuild(around: accounts.activeEnvironment)
    }

    private func addAccount() {
        switchAccount(accounts.add().id)
    }

    private func removeAccount(_ id: String) {
        let wasActive = id == accounts.activeID
        if wasActive { model?.prepareToBeReplaced() }
        accounts.remove(id)
        if wasActive { model = AppModel(environment: accounts.activeEnvironment) }
    }
}
