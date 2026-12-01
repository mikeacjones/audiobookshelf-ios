import SwiftUI
import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// The mark a book carries for its download: said in words for
/// VoiceOver, and drawn (a picture is written for a person to look at).
@MainActor
final class DownloadBadgeTests: XCTestCase {
    private func record(_ id: String, _ status: DownloadRecord.Status, done: Int64 = 0, of total: Int64? = 100) -> DownloadRecord {
        DownloadRecord(id: id, title: id, author: "", duration: 60, fileName: "a.m4a", remoteURL: "https://x/a", totalBytes: total,
                       downloadedBytes: done, status: status, lastError: nil, startedAt: Date(), completedAt: nil)
    }

    func test_theBadgeInWords() {
        XCTAssertNil(DownloadBadge.spoken(nil))
        XCTAssertEqual(DownloadBadge.spoken(record("a", .downloading, done: 40)), "downloading, 40 percent")
        XCTAssertEqual(DownloadBadge.spoken(record("a", .queued)), "downloading, 0 percent")
        XCTAssertEqual(DownloadBadge.spoken(record("a", .completed, done: 100)), "downloaded")
        XCTAssertEqual(DownloadBadge.spoken(record("a", .paused, done: 40)), "download paused")
        XCTAssertEqual(DownloadBadge.spoken(record("a", .failed)), "download failed")
    }

    func test_theWatchMarkInWordsFollowsTheDownload() throws {
        let book = try JSONDecoder().decode(ShelfCore.LibraryItem.self, from: Data(#"{"id":"b","libraryId":"l","mediaType":"book","addedAt":0,"media":{"id":"m","metadata":{"title":"Dune"}}}"#.utf8))
        func label(_ watch: WatchStorageOnPhone.BookState) -> String {
            BookAccessibility.label(book, progress: nil, downloaded: true, watch: watch)
        }
        XCTAssertEqual(label(.notOnWatch), "Dune, downloaded")
        XCTAssertEqual(label(.onWatch), "Dune, downloaded, on Apple Watch")
        XCTAssertEqual(label(.waiting), "Dune, downloaded, waiting for Apple Watch")
        XCTAssertEqual(label(.downloading), "Dune, downloaded, waiting for Apple Watch")
        XCTAssertEqual(label(.refused("Full")), "Dune, downloaded, not accepted by Apple Watch")
    }

        func test_theBadgeDrawsForEveryState() throws {
        let store = DownloadStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("badge-\(UUID().uuidString)"))
        store.upsert(record("queued", .queued), persist: false)
        store.upsert(record("part", .downloading, done: 40), persist: false)
        store.upsert(record("most", .downloading, done: 85), persist: false)
        store.upsert(record("done", .completed, done: 100), persist: false)
        store.upsert(record("paused", .paused, done: 40), persist: false)
        store.upsert(record("failed", .failed), persist: false)
        let watch: [WatchStorageOnPhone.BookState] = [.notOnWatch, .waiting, .downloading, .onWatch, .refused("Full"), .onWatch, .notOnWatch]
        let view = HStack(spacing: 12) {
            ForEach(Array(["none", "queued", "part", "most", "done", "paused", "failed"].enumerated()), id: \.offset) { index, id in
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.55, green: 0.35, blue: 0.5)).frame(width: 90, height: 90)
                    HStack(spacing: 4) {
                        WatchBadge(state: watch[index], onCover: true)
                        DownloadBadge(itemID: id, onCover: true)
                    }
                    .padding(6)
                }
            }
        }
        .padding(12)
        .background(Color.white)
        .environment(store)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertGreaterThan(image.size.width, 600)
        if let path = ProcessInfo.processInfo.environment["BADGE_PICTURE"] {
            try image.pngData()?.write(to: URL(fileURLWithPath: path))
        }
    }
}
