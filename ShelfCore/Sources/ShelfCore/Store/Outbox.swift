import Foundation

/// Carries one change to the server. The seam between the outbox's rules
/// and the network: `LibraryServiceTransport` in the app, an in-memory
/// one in tests.
public protocol OutboxTransport: Sendable {
    func perform(_ op: PendingOperation) async throws
}

/// The app's transport: each operation as its Audiobookshelf request.
public struct LibraryServiceTransport: OutboxTransport {
    public let service: LibraryService
    /// Where list operations look their list up; without it they are
    /// not sent.
    public let database: LibraryDatabase?

    public init(service: LibraryService, database: LibraryDatabase? = nil) {
        self.service = service
        self.database = database
    }

    public func perform(_ op: PendingOperation) async throws {
        switch op {
        case .createBookmark(let id, let time, let title):
            try await service.createBookmark(itemID: id, time: time, title: title)
        case .updateBookmark(let id, let time, let title):
            try await service.updateBookmark(itemID: id, time: time, title: title)
        case .deleteBookmark(let id, let time):
            try await service.deleteBookmark(itemID: id, time: time)
        case .progress(let id, let patch):
            try await service.updateProgress(itemId: id, update: patch.update)
        case .hideSeries(let id):
            try await service.removeSeriesFromContinueListening(seriesId: id)
        case .listCreate, .listRename, .listSetBooks, .listDelete:
            guard let database else { throw APIError.missingBaseURL }
            try await perform(list: op, database: database)
        }
    }
}

/// Every change the listener makes that the server must hear about goes
/// through here: `submit` it and forget it. The outbox sends it now when
/// it can, keeps it across launches when it cannot, and `flush` sends what
/// is waiting.
///
/// The rules it keeps, so no caller has to:
/// - the server sees changes in the order they were made: while anything
///   is waiting, a new change waits behind it;
/// - a change the server rejects outright (4xx other than 401, 408, 429)
///   is dropped, since sending it again cannot succeed;
/// - anything else that fails is kept, and a flush stops at the first
///   change that cannot be delivered so order is preserved.
@MainActor
public final class Outbox {
    private let queue: PendingOperations
    /// The way to the server; nil while signed out, when nothing can be
    /// sent at all.
    public var transport: @MainActor () -> OutboxTransport?
    /// True while the app believes the server is out of reach. A new
    /// change then waits instead of being tried and timing out, but
    /// `flush` still tries: a flush is how being back online is found out.
    public var believesOffline: @MainActor () -> Bool

    public init(queue: PendingOperations, transport: @escaping @MainActor () -> OutboxTransport? = { nil },
         believesOffline: @escaping @MainActor () -> Bool = { false }) {
        self.queue = queue
        self.transport = transport
        self.believesOffline = believesOffline
    }

    /// Changes waiting to be sent, oldest first.
    public var waiting: [PendingOperation] { queue.all().map(\.op) }
    public var waitingCount: Int { queue.count }

    /// Sends the change, or queues it. A change that has to wait is queued
    /// before this returns; one that can go now is sent from the returned
    /// task, which finishes when it has been delivered, dropped or queued.
    @discardableResult
    public func submit(_ op: PendingOperation) -> Task<Void, Never>? {
        guard queue.count == 0, !believesOffline(), let transport = transport() else {
            queue.enqueue(op)
            return nil
        }
        let queue = queue
        return Task {
            do {
                try await transport.perform(op)
            } catch let error where Self.isRejection(error) {
                DiagnosticsLog.shared.record("\(op.kind) rejected: \(Self.describe(error))")
            } catch {
                queue.enqueue(op)
            }
        }
    }

    /// Sends what is waiting, in order. Does nothing while signed out; it
    /// does try while the app believes it is offline.
    public func flush() async {
        guard let transport = transport() else { return }
        for (id, op) in queue.all() {
            do {
                try await transport.perform(op)
                queue.remove(id)
            } catch let error where Self.isRejection(error) {
                DiagnosticsLog.shared.record("Dropped pending \(op.kind): \(Self.describe(error))")
                queue.remove(id)
            } catch {
                return
            }
        }
    }

    /// The server understood and said no; trying again cannot help.
    private static func isRejection(_ error: Error) -> Bool {
        guard case APIError.http(let status, _) = error else { return false }
        return (400..<500).contains(status) && ![401, 408, 429].contains(status)
    }

    private static func describe(_ error: Error) -> String {
        if case APIError.http(let status, _) = error { return "HTTP \(status)" }
        return error.localizedDescription
    }
}
