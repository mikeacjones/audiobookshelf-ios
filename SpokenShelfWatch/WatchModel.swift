import Observation
import ShelfCore
import WatchKit

/// What the watch app's screens draw from: the link to the phone, and one
/// place to send a command from with the same feedback everywhere.
@Observable
@MainActor
final class WatchModel {
    let link: WatchSideLink
    /// A short message when a command could not be sent; cleared by the
    /// next one that goes through.
    private(set) var notice: String?
    /// The watch's own sign-in, kept in step with the phone's account. Nil
    /// in demo mode, which has no server.
    let account: WatchAccountSession?
    /// Keeps the stand-in phone alive in demo mode.
    @ObservationIgnored private let demoPhone: DemoPhone?

    /// The app's model: the real link, or with `-demo` a scripted phone in
    /// memory, so the screens can be shown and tested with no iPhone.
    init() {
        if ProcessInfo.processInfo.arguments.contains(DemoPhone.launchArgument) {
            let (phoneWire, watchWire) = InMemoryWatchLinkTransport.pair()
            demoPhone = DemoPhone(transport: phoneWire)
            link = WatchSideLink(transport: watchWire, coverDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("DemoShelfCovers"))
            account = nil
        } else {
            demoPhone = nil
            link = WatchSideLink(transport: WatchConnectivityTransport.makeIfSupported() ?? InMemoryWatchLinkTransport())
            account = WatchAccountSession(link: link, auth: AuthStore())
        }
    }

    func start() async {
        link.start()
        demoPhone?.start()
        await account?.start()
    }

    /// The phone's loaded book joined with its chapters, or nil.
    var nowPlaying: RemoteNowPlaying? {
        RemoteNowPlaying(player: link.player, shelf: link.shelf)
    }

    /// Sends a command to the phone's player, with a tap you can feel when
    /// it goes and a notice when the phone cannot be reached.
    func send(_ command: WatchCommand) {
        Task {
            do {
                try await link.send(command)
                notice = nil
                WKInterfaceDevice.current().play(.click)
            } catch {
                notice = "iPhone not reachable"
                WKInterfaceDevice.current().play(.failure)
            }
        }
    }
}
