import XCTest
@testable import AudiobookShelf

final class ModelDecodingTests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, from json: String, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let data = try XCTUnwrap(json.data(using: .utf8), file: file, line: line)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func test_libraries_response_decodes() throws {
        let json = """
        {
          "libraries": [{
            "id": "lib1", "name": "Audiobooks", "mediaType": "book",
            "icon": "audiobookshelf", "displayOrder": 1,
            "settings": {"coverAspectRatio": 1, "audiobooksOnly": true, "hideSingleBookSeries": false},
            "createdAt": 1711322981657
          }]
        }
        """
        let resp = try decode(LibrariesResponse.self, from: json)
        XCTAssertEqual(resp.libraries.count, 1)
        XCTAssertEqual(resp.libraries[0].name, "Audiobooks")
        XCTAssertEqual(resp.libraries[0].mediaType, "book")
        XCTAssertFalse(resp.libraries[0].isPodcast)
    }

    func test_library_item_decodes_real_shape() throws {
        let json = """
        {
          "id": "abc",
          "libraryId": "lib1",
          "mediaType": "book",
          "addedAt": 1711324512862,
          "updatedAt": 1711394878150,
          "media": {
            "id": "m1",
            "metadata": {
              "title": "What If?",
              "subtitle": "Serious Scientific Answers",
              "authorName": "Randall Munroe",
              "narratorName": "Wil Wheaton",
              "seriesName": "",
              "genres": ["Science"],
              "publishedYear": "2014",
              "publishedDate": null,
              "description": "From the creator of xkcd...",
              "isbn": null,
              "asin": "B00LV6V4UW",
              "language": "English",
              "explicit": false,
              "abridged": false
            },
            "coverPath": "/metadata/items/abc/cover.jpg",
            "tags": ["Science"],
            "numTracks": 1, "numAudioFiles": 1, "numChapters": 0,
            "duration": 23813.68, "size": 335719847
          },
          "numFiles": 1,
          "size": 335719847
        }
        """
        let item = try decode(LibraryItem.self, from: json)
        XCTAssertEqual(item.id, "abc")
        XCTAssertEqual(item.title, "What If?")
        XCTAssertEqual(item.authorName, "Randall Munroe")
        XCTAssertEqual(item.narratorName, "Wil Wheaton")
        XCTAssertNil(item.seriesName, "Empty seriesName should be nil")
        XCTAssertEqual(item.duration, 23813.68, accuracy: 0.01)
        XCTAssertTrue(item.coverAvailable)
    }

    func test_paged_response_decodes() throws {
        let json = """
        {"results": [], "total": 195, "limit": 2, "page": 0}
        """
        let resp = try decode(PagedLibraryItemsResponse.self, from: json)
        XCTAssertEqual(resp.total, 195)
        XCTAssertEqual(resp.page, 0)
    }

    func test_media_progress_decodes() throws {
        let json = """
        {
          "id": "p1",
          "libraryItemId": "abc",
          "episodeId": null,
          "duration": 68946.53,
          "progress": 0.5,
          "currentTime": 34473.26,
          "isFinished": false,
          "hideFromContinueListening": false,
          "lastUpdate": 1713189242894,
          "startedAt": 1713189242894,
          "finishedAt": null
        }
        """
        let progress = try decode(MediaProgress.self, from: json)
        XCTAssertEqual(progress.libraryItemId, "abc")
        XCTAssertEqual(progress.progress, 0.5, accuracy: 0.001)
        XCTAssertFalse(progress.isFinished)
    }

    func test_me_response_builds_progress_map() throws {
        let json = """
        {
          "id": "u1", "username": "mjones", "type": "root",
          "mediaProgress": [
            {"id": "p1", "libraryItemId": "abc", "episodeId": null,
             "duration": 100, "progress": 0.5, "currentTime": 50,
             "isFinished": false, "lastUpdate": 1},
            {"id": "p2", "libraryItemId": "def", "episodeId": null,
             "duration": 200, "progress": 1.0, "currentTime": 200,
             "isFinished": true, "lastUpdate": 2}
          ]
        }
        """
        let me = try decode(MeResponse.self, from: json)
        XCTAssertEqual(me.progressByItem.count, 2)
        XCTAssertEqual(me.progressByItem["abc"]?.progress, 0.5)
        XCTAssertEqual(me.progressByItem["def"]?.isFinished, true)
    }

    func test_personalized_shelf_decodes() throws {
        let json = """
        {
          "id": "continue-listening",
          "label": "Continue Listening",
          "labelStringKey": "LabelContinueListening",
          "type": "book",
          "entities": []
        }
        """
        let shelf = try decode(PersonalizedShelf.self, from: json)
        XCTAssertEqual(shelf.label, "Continue Listening")
        XCTAssertTrue(shelf.isBookShelf)
        XCTAssertNotNil(shelf.entities)
    }

    func test_collections_response_decodes_paginated_envelope() throws {
        let json = """
        {"results": [{
          "id": "c1", "libraryId": "lib1", "name": "Sci-Fi Epics",
          "description": null, "books": [], "lastUpdate": 1, "createdAt": 0
        }], "total": 1, "limit": 100, "page": 0}
        """
        let resp = try decode(CollectionsResponse.self, from: json)
        XCTAssertEqual(resp.results.first?.name, "Sci-Fi Epics")
        XCTAssertEqual(resp.results.first?.bookCount, 0)
        XCTAssertEqual(resp.total, 1)
    }

    func test_personalized_shelf_skips_non_book_entities() throws {
        let json = """
        {
          "id": "newest-authors",
          "label": "Newest Authors",
          "type": "authors",
          "total": 1,
          "entities": [{"id": "a1", "name": "Some Author"}]
        }
        """
        let shelf = try decode(PersonalizedShelf.self, from: json)
        XCTAssertEqual(shelf.type, "authors")
        XCTAssertFalse(shelf.isBookShelf)
        XCTAssertNil(shelf.entities, "Non-book shelves should not expose entities")
    }
}

final class CoverURLTests: XCTestCase {
    func test_cover_url_includes_token() {
        let client = APIClient.default(
            config: ServerConfig(url: "audiobooks.example.com", username: "u"),
            token: "tok"
        )
        let service = LibraryService(client: client)
        let url = service.coverURL(itemId: "abc", token: "tok")
        XCTAssertEqual(url?.absoluteString, "https://audiobooks.example.com/api/items/abc/cover?token=tok")
    }

    func test_cover_url_without_token_has_no_query() {
        let client = APIClient.default(
            config: ServerConfig(url: "audiobooks.example.com", username: "u"),
            token: nil
        )
        let service = LibraryService(client: client)
        let url = service.coverURL(itemId: "abc", token: nil)
        XCTAssertEqual(url?.absoluteString, "https://audiobooks.example.com/api/items/abc/cover")
    }
}
