import XCTest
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
}
