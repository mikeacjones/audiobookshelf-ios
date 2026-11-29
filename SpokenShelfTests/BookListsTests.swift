import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// A server's playlists and collections in memory, answering the requests
/// captured from Audiobookshelf 2.38.0 (see ss-6nh.1).
final class FakeListServer: @unchecked Sendable {
    struct Stored {
        var id: String
        var kind: String          // "playlists" or "collections"
        var name: String
        var books: [String]
        var createdAt: Int64
    }

    private let lock = NSLock()
    private var stored: [Stored] = []
    private var log: [String] = []
    private var serial = 0
    /// Status codes for the next creates, oldest first; nil lets one through.
    private var createOutcomes: [Int?] = []
    /// When true the next create is carried out but answered with 502, as
    /// when the answer is lost on the way back.
    private var loseNextCreateAnswer = false

    /// A status for the next request whose line ("POST /api/…") contains
    /// the text, instead of carrying it out.
    private var failures: [(text: String, status: Int)] = []
    func failNext(_ text: String, status: Int = 502) { lock.withLock { failures.append((text, status)) } }

    var lists: [Stored] { lock.withLock { stored } }
    var requests: [String] { lock.withLock { log } }
    func refuseNextCreate(_ status: Int) { lock.withLock { createOutcomes.append(status) } }
    func loseTheNextCreateAnswer() { lock.withLock { loseNextCreateAnswer = true } }
    func add(kind: String, name: String, books: [String]) -> String {
        lock.withLock {
            serial += 1
            stored.append(Stored(id: "srv-\(serial)", kind: kind, name: name, books: books, createdAt: PlaybackProgressStore.nowMillis()))
            return "srv-\(serial)"
        }
    }

    private func json(_ list: Stored) -> [String: Any] {
        var object: [String: Any] = ["id": list.id, "libraryId": "lib", "name": list.name, "createdAt": list.createdAt, "lastUpdate": list.createdAt]
        if list.kind == "playlists" {
            object["items"] = list.books.map { ["libraryItemId": $0] }
        } else {
            object["books"] = list.books.map { ["id": $0, "libraryId": "lib", "mediaType": "book", "addedAt": 0, "media": ["id": "m", "metadata": ["title": $0]]] }
        }
        return object
    }

    private func books(in body: [String: Any], kind: String) -> [String]? {
        kind == "playlists" ? (body["items"] as? [[String: Any]])?.compactMap { $0["libraryItemId"] as? String } : body["books"] as? [String]
    }

    func handle(_ request: URLRequest) -> (Int, Data) {
        lock.lock()
        defer { lock.unlock() }
        let method = request.httpMethod ?? "GET"
        let parts = (request.url?.path ?? "").split(separator: "/").map(String.init)
        log.append("\(method) /\(parts.joined(separator: "/"))")
        if let index = failures.firstIndex(where: { log.last?.contains($0.text) == true }) {
            return (failures.remove(at: index).status, Data("Failed".utf8))
        }
        let body = request.capturedBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        func data(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

        // GET /api/libraries/lib/(playlists|collections)
        if method == "GET", parts.count == 4, parts[1] == "libraries" {
            return (200, data(["results": stored.filter { $0.kind == parts[3] }.map(json)]))
        }
        guard parts.count >= 2, parts[0] == "api", ["playlists", "collections"].contains(parts[1]) else { return (404, Data("Not found".utf8)) }
        let kind = parts[1]
        if method == "POST", parts.count == 2 {
            if !createOutcomes.isEmpty, let status = createOutcomes.removeFirst() { return (status, Data("Refused".utf8)) }
            let books = books(in: body, kind: kind) ?? []
            if kind == "collections", books.isEmpty { return (400, Data("Invalid collection data. No books".utf8)) }
            serial += 1
            let list = Stored(id: "srv-\(serial)", kind: kind, name: body["name"] as? String ?? "", books: books, createdAt: PlaybackProgressStore.nowMillis())
            stored.append(list)
            if loseNextCreateAnswer {
                loseNextCreateAnswer = false
                return (502, Data("Bad gateway".utf8))
            }
            return (200, data(json(list)))
        }
        guard parts.count >= 3, let index = stored.firstIndex(where: { $0.id == parts[2] && $0.kind == kind }) else {
            return (404, Data("Not found".utf8))
        }
        // POST /api/<kind>/:id/batch/(add|remove)
        if method == "POST", parts.count == 5, parts[3] == "batch" {
            let named = books(in: body, kind: kind) ?? []
            if parts[4] == "remove" { stored[index].books.removeAll { named.contains($0) } }
            if parts[4] == "add" { stored[index].books += named.filter { !stored[index].books.contains($0) } }
            // The real server deletes a playlist with its last book.
            if kind == "playlists", stored[index].books.isEmpty { stored.remove(at: index); return (200, Data("{}".utf8)) }
            return (200, data(json(stored[index])))
        }
        guard parts.count == 3 else { return (404, Data("Not found".utf8)) }
        switch method {
        case "PATCH":
            if let name = body["name"] as? String { stored[index].name = name }
            // As the real server does: the books named are put in this
            // order, and a book left out is NOT removed.
            if let named = books(in: body, kind: kind) {
                let left = stored[index].books.filter { !named.contains($0) }
                stored[index].books = named.filter { stored[index].books.contains($0) } + left
            }
            return (200, data(json(stored[index])))
        case "DELETE":
            stored.remove(at: index)
            return (200, Data("{}".utf8))
        default:
            return (404, Data())
        }
    }
}

@MainActor
final class BookListsTests: XCTestCase {
    private var server: FakeListServer!
    private var database: LibraryDatabase!
    private var outbox: Outbox!
    private var lists: BookLists!
    private var online = false

    override func setUp() async throws {
        server = FakeListServer()
        let server = self.server!
        OfflineURLProtocol.handler = { request in server.handle(request) }
        OfflineURLProtocol.receivedRequests = []
        database = try LibraryDatabase.temporary()
        let database = self.database!
        let client = offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "u"), token: "t")
        outbox = Outbox(queue: PendingOperations(database: database), transport: { [unowned self] in
            self.online ? LibraryServiceTransport(service: LibraryService(client: client), database: database) : nil
        })
        lists = BookLists(database: database, outbox: outbox)
        lists.canEditCollections = true
        online = false
    }

    override func tearDown() async throws {
        OfflineURLProtocol.handler = nil
        OfflineURLProtocol.receivedRequests = []
    }

    private func goOnline() async {
        online = true
        await outbox.flush()
        lists.refresh()
    }

    private var creates: [String] { server.requests.filter { $0.hasPrefix("POST") } }

    /// Sends the queue, holding the create request at the server until
    /// `meanwhile` has run: what happens to a list while its create is
    /// on its way.
    private func goOnlineHoldingTheCreate(_ meanwhile: () -> Void) async {
        let arrived = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let server = self.server!
        let held = HeldOnce()
        OfflineURLProtocol.handler = { request in
            if request.httpMethod == "POST", request.url?.path == "/api/playlists", held.take() {
                arrived.signal()
                release.wait()
            }
            return server.handle(request)
        }
        online = true
        let sending = Task { await outbox.flush() }
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { arrived.wait(); continuation.resume() }
        }
        meanwhile()
        release.signal()
        await sending.value
        lists.refresh()
    }

    private final class HeldOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var taken = false
        func take() -> Bool { lock.withLock { defer { taken = true }; return !taken } }
    }

    func test_aListDeletedWhileItsCreateIsOnItsWayDoesNotComeBack() async throws {
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Brief", libraryID: "lib", bookIDs: ["a"]))
        await goOnlineHoldingTheCreate { lists.delete(made) }
        XCTAssertNil(lists.list(id: made.id))
        XCTAssertTrue(server.lists.isEmpty, "the server's copy was deleted too, so a sync cannot bring it back")
        XCTAssertEqual(outbox.waitingCount, 0)
    }

    func test_anEditMadeWhileTheCreateIsOnItsWayIsNotLostWhenItsRequestFails() async throws {
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Growing", libraryID: "lib", bookIDs: ["a"]))
        server.failNext("batch/add")
        await goOnlineHoldingTheCreate { lists.add(bookIDs: ["b"], to: made) }
        XCTAssertEqual(server.lists.first?.books, ["a"], "the create went; the added book's request failed")
        XCTAssertEqual(lists.list(id: made.id)?.bookIDs, ["a", "b"])
        XCTAssertEqual(outbox.waitingCount, 1, "so the create is kept, to finish the job")
        // A sync now must not take the server's shorter copy.
        let stored = try XCTUnwrap(server.lists.first)
        try database.replaceServerLists(libraryID: "lib", kind: .playlist, [ServerList(id: stored.id, name: stored.name, bookIDs: stored.books, createdAt: stored.createdAt)])
        XCTAssertEqual(lists.list(id: made.id)?.bookIDs, ["a", "b"])

        await outbox.flush()
        lists.refresh()
        XCTAssertEqual(server.lists.map(\.books), [["a", "b"]])
        XCTAssertEqual(creates.filter { $0 == "POST /api/playlists" }.count, 1, "and no second list was made")
        XCTAssertEqual(lists.list(id: made.id)?.state, .saved)
        XCTAssertEqual(outbox.waitingCount, 0)
    }

    func test_twoListsMadeAlikeOfflineStayTwoLists() async throws {
        let first = try XCTUnwrap(lists.create(kind: .playlist, name: "Mix", libraryID: "lib", bookIDs: ["a"]))
        let second = try XCTUnwrap(lists.create(kind: .playlist, name: "Mix", libraryID: "lib", bookIDs: ["a"]))
        await goOnline()
        XCTAssertEqual(server.lists.count, 2)
        XCTAssertNotEqual(lists.list(id: first.id)?.serverID, lists.list(id: second.id)?.serverID)
        lists.delete(try XCTUnwrap(lists.list(id: first.id)))
        await outbox.flush()
        XCTAssertEqual(server.lists.map(\.id), [try XCTUnwrap(lists.list(id: second.id)?.serverID)], "deleting one leaves the other")
    }

    func test_aListThatOnlyLooksTheSameOnTheServerIsNotTakenOver() async throws {
        let theirs = server.add(kind: "playlists", name: "Mix", books: ["a"])
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Mix", libraryID: "lib", bookIDs: ["a"]))
        await goOnline()
        XCTAssertEqual(server.lists.count, 2, "a first attempt makes its own list")
        XCTAssertNotEqual(lists.list(id: made.id)?.serverID, theirs)
    }

    func test_aListMadeAndEditedOfflineArrivesAsOneCreateWithItsFinalContents() async throws {
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Road Trip", libraryID: "lib", bookIDs: ["a"]))
        XCTAssertEqual(made.state, .waiting)
        XCTAssertNil(made.serverID)
        lists.add(bookIDs: ["b", "c"], to: made)
        lists.rename(made, to: "Long Road Trip")
        lists.move(in: made, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(outbox.waiting, [.listCreate(itemID: made.id)], "edits to a list the server does not have queue nothing")

        await goOnline()
        XCTAssertEqual(creates, ["POST /api/playlists"], "one request")
        XCTAssertEqual(server.lists.map(\.name), ["Long Road Trip"])
        XCTAssertEqual(server.lists.first?.books, ["c", "a", "b"])
        let saved = try XCTUnwrap(lists.list(id: made.id), "the key a screen holds still finds the list")
        XCTAssertEqual(saved.state, .saved)
        XCTAssertEqual(saved.serverID, server.lists.first?.id)
        XCTAssertEqual(outbox.waitingCount, 0)
    }

    func test_aListDeletedBeforeItWasSentSendsNothing() async throws {
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Never Mind", libraryID: "lib", bookIDs: ["a"]))
        lists.delete(made)
        XCTAssertNil(lists.list(id: made.id))
        await goOnline()
        XCTAssertTrue(creates.isEmpty)
        XCTAssertTrue(server.lists.isEmpty)
        XCTAssertEqual(outbox.waitingCount, 0)
    }

    func test_aRefusedCreateLeavesTheListMarkedAndRetryCanSaveIt() async throws {
        let made = try XCTUnwrap(lists.create(kind: .collection, name: "Favourites", libraryID: "lib", bookIDs: ["a"]))
        server.refuseNextCreate(403)
        await goOnline()
        let refused = try XCTUnwrap(lists.list(id: made.id), "never silently lost")
        XCTAssertEqual(refused.state, .refused)
        XCTAssertEqual(outbox.waitingCount, 0, "the outbox drops what the server refuses")

        lists.retry(refused)
        await outbox.flush()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(lists.list(id: made.id)?.state, .saved)
        XCTAssertEqual(server.lists.map(\.name), ["Favourites"])
    }

    func test_aLostAnswerDoesNotMakeASecondList() async throws {
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Once Only", libraryID: "lib", bookIDs: ["a", "b"]))
        server.loseTheNextCreateAnswer()
        await goOnline()
        XCTAssertEqual(server.lists.count, 1, "the server made it")
        XCTAssertNil(lists.list(id: made.id)?.serverID, "but this device never heard")
        XCTAssertEqual(outbox.waitingCount, 1, "so it is kept to try again")

        await outbox.flush()
        XCTAssertEqual(creates.count, 1, "the retry finds the list it already made")
        XCTAssertEqual(server.lists.count, 1)
        XCTAssertEqual(lists.list(id: made.id)?.serverID, server.lists.first?.id)
        XCTAssertEqual(outbox.waitingCount, 0)
    }

    func test_aSyncThatImportedTheTwinFirstIsMergedNotDuplicated() async throws {
        let made = try XCTUnwrap(lists.create(kind: .playlist, name: "Once Only", libraryID: "lib", bookIDs: ["a"]))
        server.loseTheNextCreateAnswer()
        await goOnline()
        // A sync brings the server's copy in as a list of its own.
        let twin = try XCTUnwrap(server.lists.first)
        try database.replaceServerLists(libraryID: "lib", kind: .playlist, [ServerList(id: twin.id, name: twin.name, bookIDs: twin.books, createdAt: twin.createdAt)])
        XCTAssertEqual(lists.lists(libraryID: "lib").count, 2, "for a moment there are two")
        await outbox.flush()
        lists.refresh()
        XCTAssertEqual(lists.lists(libraryID: "lib").map(\.id), [made.id], "and then one, under the key the screen holds")
    }

    func test_editsToASavedListAreSentInOrderAndOfflineOnesWait() async throws {
        let id = server.add(kind: "playlists", name: "Evening", books: ["a", "b", "c"])
        try database.replaceServerLists(libraryID: "lib", kind: .playlist, [ServerList(id: id, name: "Evening", bookIDs: ["a", "b", "c"])])
        let list = try XCTUnwrap(lists.list(id: id))

        lists.remove(bookID: "b", from: list)
        lists.rename(list, to: "Late Evening")
        lists.add(bookIDs: ["d", "a"], to: list)
        XCTAssertEqual(lists.list(id: id)?.bookIDs, ["a", "c", "d"], "applied here at once; a book is in a list once")
        XCTAssertEqual(outbox.waiting.count, 3)
        XCTAssertEqual(server.lists.first?.books, ["a", "b", "c"], "nothing has reached the server")

        await goOnline()
        XCTAssertEqual(server.lists.first?.name, "Late Evening")
        XCTAssertEqual(server.lists.first?.books, ["a", "c", "d"])
        XCTAssertEqual(server.requests.filter { $0.contains("/batch/remove") }.count, 1, "the book taken out is removed by its own request")
        XCTAssertEqual(server.requests.filter { $0.contains("/batch/add") }.count, 1)
    }

    func test_removingTheLastBookDeletesTheListHereAndOnTheServer() async throws {
        let id = server.add(kind: "collections", name: "One Book", books: ["a"])
        try database.replaceServerLists(libraryID: "lib", kind: .collection, [ServerList(id: id, name: "One Book", bookIDs: ["a"])])
        lists.remove(bookID: "a", from: try XCTUnwrap(lists.list(id: id)))
        XCTAssertNil(lists.list(id: id))
        await goOnline()
        XCTAssertTrue(server.lists.isEmpty)
        XCTAssertEqual(server.requests.last, "DELETE /api/collections/\(id)")
    }

    func test_aSyncKeepsListsTheServerDoesNotHaveYetAndListsWithChangesWaiting() async throws {
        let kept = server.add(kind: "playlists", name: "Kept", books: ["a"])
        let gone = "srv-gone"
        try database.replaceServerLists(libraryID: "lib", kind: .playlist, [
            ServerList(id: kept, name: "Kept", bookIDs: ["a"]), ServerList(id: gone, name: "Gone", bookIDs: ["a"]),
        ])
        let local = try XCTUnwrap(lists.create(kind: .playlist, name: "Made Offline", libraryID: "lib", bookIDs: ["z"]))
        lists.rename(try XCTUnwrap(lists.list(id: kept)), to: "Kept, Renamed Here")

        // The server's view: "Gone" was deleted elsewhere, "Kept" has its old name.
        try database.replaceServerLists(libraryID: "lib", kind: .playlist, [ServerList(id: kept, name: "Kept", bookIDs: ["a", "b"])])
        lists.refresh()
        let after = lists.lists(libraryID: "lib")
        XCTAssertEqual(Set(after.map(\.name)), ["Kept, Renamed Here", "Made Offline"])
        XCTAssertEqual(after.first { $0.id == kept }?.bookIDs, ["a"], "a list with a change waiting is not overwritten")
        XCTAssertNotNil(after.first { $0.id == local.id })

        // Collections are replaced separately and do not disturb playlists.
        try database.replaceServerLists(libraryID: "lib", kind: .collection, [ServerList(id: "c1", name: "Shared", bookIDs: ["a"])])
        lists.refresh()
        XCTAssertEqual(lists.lists(libraryID: "lib").map(\.name), ["Kept, Renamed Here", "Made Offline", "Shared"], "playlists first, then collections")
    }

    func test_collectionsNeedPermissionAndEveryListNeedsABook() throws {
        lists.canEditCollections = false
        XCTAssertNil(lists.create(kind: .collection, name: "Not Allowed", libraryID: "lib", bookIDs: ["a"]))
        XCTAssertNil(lists.create(kind: .playlist, name: "Empty", libraryID: "lib", bookIDs: []))
        XCTAssertNil(lists.create(kind: .playlist, name: "   ", libraryID: "lib", bookIDs: ["a"]))
        try database.replaceServerLists(libraryID: "lib", kind: .collection, [ServerList(id: "c1", name: "Shared", bookIDs: ["a", "b"])])
        let shared = try XCTUnwrap(lists.list(id: "c1"))
        XCTAssertFalse(lists.canEdit(shared))
        lists.rename(shared, to: "Mine Now")
        lists.remove(bookID: "a", from: shared)
        lists.delete(shared)
        XCTAssertEqual(lists.list(id: "c1")?.name, "Shared")
        XCTAssertEqual(lists.list(id: "c1")?.bookIDs, ["a", "b"])
        XCTAssertEqual(outbox.waitingCount, 0)
        XCTAssertNotNil(lists.create(kind: .playlist, name: "Always Allowed", libraryID: "lib", bookIDs: ["a"]))
    }

    func test_movingBooksWithinAList() throws {
        try database.replaceServerLists(libraryID: "lib", kind: .playlist, [ServerList(id: "p", name: "P", bookIDs: ["a", "b", "c", "d"])])
        let list = try XCTUnwrap(lists.list(id: "p"))
        lists.move(in: list, from: IndexSet(integer: 0), to: 4)
        XCTAssertEqual(lists.list(id: "p")?.bookIDs, ["b", "c", "d", "a"])
        lists.move(in: list, from: IndexSet([2, 3]), to: 0)
        XCTAssertEqual(lists.list(id: "p")?.bookIDs, ["d", "a", "b", "c"])
        lists.move(in: list, from: IndexSet(integer: 1), to: 1)
        XCTAssertEqual(lists.list(id: "p")?.bookIDs, ["d", "a", "b", "c"], "a move to where it is changes nothing")
    }

    /// A store from before lists (schema 1) opens with its collections
    /// carried over and everything else intact.
    func test_aVersionOneStoreMigratesItsCollectionsToLists() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("v1-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let old = try SQLiteConnection(path: url.path)
            try old.execute(LibraryDatabase.schemaV1)
            try old.execute("PRAGMA user_version = 1")
            try old.run("INSERT INTO collections (id, libraryId, name, description) VALUES ('c1', 'lib', 'Classics', 'Old books')")
            try old.runMany("INSERT INTO collection_books (collectionId, bookId, position) VALUES (?, ?, ?)",
                            [[.text("c1"), .text("b2"), .int(0)], [.text("c1"), .text("b1"), .int(1)]])
            try old.run("INSERT INTO bookmarks (itemId, time, title, createdAt) VALUES ('b1', 10, 'kept', 5)")
            try old.run("INSERT INTO queue (itemId, position) VALUES ('b1', 0)")
            try old.run("INSERT INTO pending_ops (kind, itemId, payload, createdAt) VALUES ('hideSeries', 's', x'00', 1)")
        }
        let migrated = try LibraryDatabase(url: url)
        let lists = try migrated.lists(libraryID: "lib")
        XCTAssertEqual(lists.map(\.name), ["Classics"])
        XCTAssertEqual(lists.first?.kind, .collection)
        XCTAssertEqual(lists.first?.id, "c1")
        XCTAssertEqual(lists.first?.serverID, "c1")
        XCTAssertEqual(lists.first?.state, .saved)
        XCTAssertEqual(lists.first?.description, "Old books")
        XCTAssertEqual(lists.first?.bookIDs, ["b2", "b1"], "in order")
        XCTAssertEqual(try migrated.collections(libraryID: "lib").map(\.name), ["Classics"])
        XCTAssertEqual(try migrated.writer.scalarInt("SELECT COUNT(*) FROM bookmarks"), 1)
        XCTAssertEqual(try migrated.writer.scalarInt("SELECT COUNT(*) FROM queue"), 1)
        XCTAssertEqual(try migrated.writer.scalarInt("SELECT COUNT(*) FROM pending_ops"), 1)
        XCTAssertEqual(try migrated.writer.scalarInt("PRAGMA user_version"), 2)
        // Opening it again changes nothing.
        XCTAssertEqual(try LibraryDatabase(url: url).lists(libraryID: "lib").count, 1)
    }

    func test_operationsQueuedByAnOlderAppStillDecode() throws {
        let old = try JSONEncoder().encode(PendingOperation.createBookmark(itemID: "b", time: 5, title: "t"))
        XCTAssertEqual(try JSONDecoder().decode(PendingOperation.self, from: old), .createBookmark(itemID: "b", time: 5, title: "t"))
        let new = PendingOperation.listDelete(itemID: "k", serverID: "s", kind: .playlist)
        XCTAssertEqual(try JSONDecoder().decode(PendingOperation.self, from: JSONEncoder().encode(new)), new)
        XCTAssertEqual(new.itemID, "k")
        XCTAssertEqual(new.kind, "listDelete")
    }
}
