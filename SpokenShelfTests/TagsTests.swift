import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// The rules about tags as values, through the Tags module's interface.
final class TagsTests: XCTestCase {
    private func book(_ id: String, tags: [String]?) -> ShelfCore.LibraryItem {
        var media: [String: Any] = ["id": "m\(id)", "metadata": ["title": "Book \(id)"]]
        if let tags { media["tags"] = tags }
        let json: [String: Any] = ["id": id, "libraryId": "l", "mediaType": "book", "addedAt": 1, "media": media]
        return try! JSONDecoder().decode(ShelfCore.LibraryItem.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func test_shownTagsKeepTheServersOrderWithoutBlanksOrRepeats() {
        let shown = book("1", tags: ["Sci-Fi", "", "Kids", "  ", "kids", " Kids ", "Kids"]).shownTags
        XCTAssertEqual(shown, ["Sci-Fi", "Kids", "kids", " Kids "])
        XCTAssertEqual(book("2", tags: nil).shownTags, [])
    }

    func test_theIndexListsEachTagOnceInOrderAndMatchesExactly() {
        let index = TagIndex(books: [book("1", tags: ["Road Trip", "kids", "Kids", ""]), book("2", tags: ["Kids", "  "]),
                                     book("3", tags: nil), book("4", tags: ["Book 10", "Book 9"])])
        XCTAssertEqual(index.names, ["Book 9", "Book 10", "kids", "Kids", "Road Trip"])
        XCTAssertTrue(index.contains("Kids"))
        XCTAssertFalse(index.contains("KIDS"))
        XCTAssertFalse(index.contains(""))
        XCTAssertEqual(TagIndex(books: [book("1", tags: ["Kids", "kids"])]), TagIndex(books: [book("2", tags: ["kids", "Kids"])]))
    }

    func test_aTypedTagIsTrimmedAndTakesAKnownSpelling() {
        let index = TagIndex(books: [book("1", tags: ["Kids", "kids", "Road Trip"])])
        XCTAssertEqual(index.spelling(for: "  KIDS "), index.names.first { $0.lowercased() == "kids" }, "the first known spelling in list order")
        XCTAssertEqual(TagIndex(books: [book("2", tags: ["Kids"])]).spelling(for: "kids"), "Kids")
        XCTAssertEqual(index.spelling(for: "road trip"), "Road Trip")
        XCTAssertEqual(index.spelling(for: " To Listen "), "To Listen", "a new tag as typed, trimmed")
        XCTAssertNil(index.spelling(for: "   "))
    }

    /// The sheet's choices: what is on the book, added and taken off.
    func test_anEditAddsAndRemovesAgainstTheBooksTags() {
        let current = ["Kids", "Road Trip"]
        var edit = TagEdit()
        edit.add("Kids", to: current)
        XCTAssertTrue(edit.isEmpty, "already on the book")
        edit.add("New", to: current)
        edit.add("Book Club", to: current)
        edit.remove("Kids")
        XCTAssertEqual(edit.chosen(from: current), ["Road Trip", "New", "Book Club"])
        edit.remove("New")
        edit.add("Kids", to: current)
        XCTAssertEqual(edit.chosen(from: current), ["Kids", "Road Trip", "Book Club"])
        XCTAssertEqual(edit.added, ["Book Club"])
        XCTAssertEqual(edit.removed, [])
    }

    /// Saving puts the changes onto the tags the server has now, keeping
    /// what the sheet never saw.
    func test_anEditMergesOntoTheTagsAsTheyAreNow() {
        var edit = TagEdit()
        edit.add("Book Club", to: ["Kids", "Road Trip"])
        edit.add("Bedtime", to: ["Kids", "Road Trip"])
        edit.remove("Kids")
        let fresh = ["Kids", "Added Elsewhere", "", "Kids", "Road Trip", "Road Trip", "Bedtime"]
        XCTAssertEqual(edit.merged(onto: fresh), ["Added Elsewhere", "", "Road Trip", "Road Trip", "Bedtime", "Book Club"])
        XCTAssertEqual(TagEdit().merged(onto: fresh), fresh)
    }

    // MARK: Saving, on the stub server

    private func service(tags: [String], readStatus: Int = 200) -> LibraryService {
        OfflineURLProtocol.reset()
        OfflineURLProtocol.handler = { request in
            if request.httpMethod == "GET" {
                let media: [String: Any] = ["id": "m1", "metadata": ["title": "One"], "tags": tags]
                let item: [String: Any] = ["id": "b1", "libraryId": "l", "mediaType": "book", "addedAt": 1, "media": media]
                return (readStatus, try! JSONSerialization.data(withJSONObject: item))
            }
            return (200, Data(#"{"updated":true}"#.utf8))
        }
        return LibraryService(client: offlineClient(config: ServerConfig(url: "https://offline.example.com", username: "u"), token: "t"))
    }

    override func tearDown() {
        OfflineURLProtocol.reset()
        super.tearDown()
    }

    func test_savingReadsTheBookThenSendsTheMergedTagsOnce() async throws {
        var edit = TagEdit()
        edit.add("Book Club", to: ["Kids"])
        try await service(tags: ["Kids", "Added Elsewhere"]).saveTags(itemID: "b1", edit)
        XCTAssertEqual(OfflineURLProtocol.receivedRequests.map { "\($0.httpMethod!) \($0.url!.path)" },
                       ["GET /api/items/b1", "PATCH /api/items/b1/media"])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(OfflineURLProtocol.receivedBodies.last)) as? [String: Any])
        XCTAssertEqual(body.keys.sorted(), ["tags"], "nothing but the tags")
        XCTAssertEqual(body["tags"] as? [String], ["Kids", "Added Elsewhere", "Book Club"])
    }

    func test_nothingIsSentWhenTheBookCannotBeReadOrWouldNotChange() async throws {
        var edit = TagEdit()
        edit.add("Book Club", to: [])
        do {
            try await service(tags: [], readStatus: 500).saveTags(itemID: "b1", edit)
            XCTFail("a failed read is a failed save")
        } catch {}
        XCTAssertEqual(OfflineURLProtocol.receivedRequests.map(\.httpMethod), ["GET"])

        try await service(tags: ["Book Club"]).saveTags(itemID: "b1", edit)
        XCTAssertEqual(OfflineURLProtocol.receivedRequests.map(\.httpMethod), ["GET"], "already there")
    }
}
