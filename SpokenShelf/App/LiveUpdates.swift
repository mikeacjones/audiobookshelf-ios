import Foundation
import ShelfCore

/// Applies what the server pushes (`ServerEvents`) through the same paths
/// a sync uses, so there is one way progress, bookmarks and library
/// changes reach the screens. It runs only with the app in the foreground
/// and signed in to a real server, and starts after the first sync, never
/// on the way to the first frame. The player, the listening journal and
/// the outbox know nothing of it: without a connection the app is exactly
/// what it was.
@MainActor
final class LiveUpdates {
    private let events: ServerEvents
    private weak var model: AppModel?
    private let debounce: Duration
    private var listening: Task<Void, Never>?
    private var pendingRefresh: Task<Void, Never>?
    private var address: URL?
    private var hasBeenConnected = false
    private var lastCommand: Task<Void, Never>?
    /// Tests feed events without a socket behind them.
    var isApplyingForTests = false
    /// What a library or lists change does: an incremental sync.
    var refreshLibrary: (@MainActor () async -> Void)?
    /// What reconnecting after a gap does: a full `syncNow`.
    var catchUp: (@MainActor () async -> Void)?

    init(model: AppModel, events: ServerEvents = ServerEvents(), debounce: Duration = .seconds(2)) {
        self.model = model
        self.events = events
        self.debounce = debounce
        let stream = events.events
        listening = Task { [weak self] in
            for await event in stream { self?.handle(event) }
        }
    }

    deinit { listening?.cancel() }

    /// Connects; reconnects when the server's address has changed (the
    /// local address coming into or going out of reach); and when already
    /// set on this address, nudges a connection that is waiting to retry,
    /// since being called usually means the network just came back. Safe
    /// to call whenever the app might want updates.
    func start() {
        guard let model, !model.isDemo, case .signedIn(let user) = model.auth.state, user.id != "offline" else { return stop() }
        let target = model.auth.client.baseURL
        let auth = model.auth
        let headers = auth.serverStore.customHeaders
        let token: ServerEvents.TokenSource = { rejected in
            if let rejected { return await auth.recoverToken(rejected: rejected) }
            return await auth.token
        }
        let sameAddress = target == address
        address = target
        inOrder { [events] in
            if sameAddress {
                await events.retryNow(address: target, headers: headers, token: token)
            } else {
                await events.start(address: target, headers: headers, token: token)
            }
        }
    }

    var isRunning: Bool { address != nil }

    func stop() {
        guard address != nil else { return }
        address = nil
        hasBeenConnected = false
        pendingRefresh?.cancel()
        inOrder { [events] in await events.stop() }
    }

    /// Starts and stops reach the socket in the order they were asked for.
    private func inOrder(_ work: @escaping @Sendable () async -> Void) {
        let previous = lastCommand
        lastCommand = Task {
            await previous?.value
            await work()
        }
    }

    /// One event from the server. Each case is safe to apply twice: the
    /// app's own changes come back as events too.
    func handle(_ event: ServerEvent) {
        // Stopped (signed out, in the background, another account): an
        // event still on its way is not this account's to apply.
        guard let model, isRunning || isApplyingForTests else { return }
        switch event {
        case .connected:
            // The first connection follows a sync. A later one follows a
            // gap in which anything may have changed.
            if hasBeenConnected { Task { await (catchUp ?? { await model.syncNow() })() } }
            hasBeenConnected = true
        case .disconnected:
            break
        case .progressChanged(let progress, let sessionID):
            // The echo of this device's own playback session.
            if let sessionID, sessionID == model.player.session?.id { return }
            model.cache.apply(serverProgress: [progress])
            model.player.adopt(serverProgress: progress)
        case .userChanged(let user):
            model.cache.apply(serverProgress: user.mediaProgress ?? [], replacingAll: true)
            model.apply(user: user)
            for progress in user.mediaProgress ?? [] { model.player.adopt(serverProgress: progress) }
        case .libraryChanged, .listsChanged:
            scheduleRefresh()
        }
    }

    /// A scan or an edit sends a burst of events; they become one sync.
    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        pendingRefresh = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, let self, let model = self.model else { return }
            if let refreshLibrary = self.refreshLibrary { return await refreshLibrary() }
            await model.cache.refresh(service: model.service)
            model.bookLists.refresh()
            model.preloadCovers()
        }
    }
}
