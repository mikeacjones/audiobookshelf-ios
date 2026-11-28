import Foundation
import Observation

/// The watch's end of the link to the phone: the shelf and the phone's
/// player as last heard, and a way to send the player commands.
@Observable
@MainActor
public final class WatchSideLink {
    /// The shelf the phone last published; empty until it has.
    public private(set) var shelf = WatchShelf()
    /// The phone's player as last heard; nil until the phone has said.
    public private(set) var player: PhonePlayerState?
    public private(set) var isPhoneReachable = false

    @ObservationIgnored private let transport: WatchLinkTransport
    @ObservationIgnored private let encoder = JSONEncoder()
    @ObservationIgnored private let decoder = JSONDecoder()

    public init(transport: WatchLinkTransport) {
        self.transport = transport
        transport.onContext = { [weak self] context in self?.apply(context) }
        transport.onMessage = { [weak self] data in self?.receive(data) }
        transport.onReachabilityChange = { [weak self] in
            guard let self else { return }
            self.isPhoneReachable = self.transport.isReachable
        }
    }

    public func start() {
        transport.activate()
        apply(transport.receivedContext)
        isPhoneReachable = transport.isReachable
    }

    /// Sends `command` to the phone's player. Throws
    /// `WatchLinkError.notReachable` when the phone is out of reach;
    /// commands are not queued, because a "pause" that arrives an hour
    /// late is worse than one that never does.
    public func send(_ command: WatchCommand) async throws {
        try await transport.send(try encoder.encode(WatchLinkMessage.command(command)))
    }

    private func apply(_ context: [String: Data]) {
        if let data = context[WatchLinkContextKey.shelf], let decoded = try? decoder.decode(WatchShelf.self, from: data), decoded != shelf {
            shelf = decoded
        }
        if let data = context[WatchLinkContextKey.player], let decoded = try? decoder.decode(PhonePlayerState.self, from: data) {
            take(decoded)
        }
    }

    private func receive(_ data: Data) {
        guard case .player(let state)? = try? decoder.decode(WatchLinkMessage.self, from: data) else { return }
        take(state)
    }

    /// Keeps the newer of what is held and what arrived: a context can be
    /// delivered after a message that was sent later.
    private func take(_ state: PhonePlayerState) {
        if let player, player.asOf > state.asOf { return }
        if state != player { player = state }
    }
}
