import Observation
import ShelfCore

/// What the watch app's screens draw from: for now, the link to the phone.
@Observable
@MainActor
final class WatchModel {
    let link: WatchSideLink

    /// - Parameter transport: The wire to the phone; previews and tests
    ///   pass an in-memory one.
    init(transport: WatchLinkTransport? = nil) {
        link = WatchSideLink(transport: transport ?? WatchConnectivityTransport.makeIfSupported() ?? InMemoryWatchLinkTransport())
    }

    func start() {
        link.start()
    }
}
