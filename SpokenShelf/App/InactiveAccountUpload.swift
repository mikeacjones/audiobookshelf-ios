import Foundation
import ShelfCore

/// Sends the listening of accounts that are not on screen.
///
/// A book of another account plays by switching to that account, and
/// what is listened to is saved in that account's own stores. If the
/// server was out of reach then, and the listener has since gone back to
/// another account, that listening would wait until they next switched.
/// This sends it from wherever the app is, with the account's own
/// sign-in, and touches nothing of the account on screen.
///
/// Only listening: time listened and each book's position, which the
/// server takes any number of times with the same result. An account's
/// other waiting changes (bookmarks, lists) are sent in order by its own
/// outbox when it is next on screen; a second sender here could send one
/// twice if the listener switched to the account at the same moment.
@MainActor
enum InactiveAccountUpload {
    private static var isRunning = false

    /// Every saved account but the one on screen. Costs nothing for an
    /// account with nothing waiting: its stores are read, and its server
    /// is not asked.
    static func run(_ accounts: [Accounts.Saved], activeID: String) async {
        guard !isRunning else { return }
        isRunning = true
        defer { isRunning = false }
        for account in accounts where account.id != activeID {
            await send(AccountEnvironment.live(id: account.id))
        }
    }

    /// One account. Returns true when its server was asked.
    @discardableResult
    static func send(_ environment: AccountEnvironment) async -> Bool {
        guard environment.hasSignIn, let database = environment.openExistingDatabase() else { return false }
        let auth = environment.makeAuth()
        let upload = ListeningUpload(
            service: LibraryService(client: auth.client),
            progress: PlaybackProgressStore(directory: environment.progressDirectory),
            journal: ProgressJournal(database: database),
            history: PositionHistory(database: database),
            deviceID: DeviceID.current
        )
        guard upload.hasAnything else { return false }
        await auth.restore()
        guard case .signedIn = auth.state, !auth.sessionEnded else { return false }
        await upload.send()
        return true
    }
}
