import XCTest
@testable import AudiobookShelf

@MainActor
final class DownloadStoreTests: XCTestCase {
    private var tempDir: URL!
    private var store: DownloadStore!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = DownloadStore(directory: tempDir)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_upsert_and_lookup() {
        let record = DownloadRecord(
            id: "abc",
            title: "Book",
            author: "Author",
            duration: 100,
            fileName: "abc.m4b",
            remoteURL: "https://example.com/abc",
            totalBytes: 1000,
            downloadedBytes: 250,
            status: .downloading,
            lastError: nil,
            startedAt: .now,
            completedAt: nil
        )
        store.upsert(record)
        XCTAssertEqual(store.record(for: "abc")?.status, .downloading)
        XCTAssertEqual(store.record(for: "abc")?.progress ?? -1, 0.25, accuracy: 0.001)
    }

    func test_completed_only_when_file_exists() {
        var record = DownloadRecord(
            id: "abc",
            title: "Book",
            author: "Author",
            duration: 100,
            fileName: "abc.m4b",
            remoteURL: "https://example.com/abc",
            totalBytes: 1000,
            downloadedBytes: 1000,
            status: .completed,
            lastError: nil,
            startedAt: .now,
            completedAt: .now
        )
        store.upsert(record)
        XCTAssertFalse(store.isComplete("abc"), "no file written yet")
        // Create the file
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        try? Data("hi".utf8).write(to: store.localURL(for: record))
        XCTAssertTrue(store.isComplete("abc"))
        XCTAssertNotNil(store.localURL(for: "abc"))

        record.status = .downloading
        store.upsert(record)
        XCTAssertNil(store.localURL(for: "abc"), "not yet completed")
    }

    func test_persistence_roundtrip() {
        let record = DownloadRecord(
            id: "abc",
            title: "Book",
            author: "Author",
            duration: 100,
            fileName: "abc.m4b",
            remoteURL: "https://example.com/abc",
            totalBytes: 1000,
            downloadedBytes: 1000,
            status: .completed,
            lastError: nil,
            startedAt: .now,
            completedAt: .now
        )
        store.upsert(record)

        let reloaded = DownloadStore(directory: tempDir)
        XCTAssertEqual(reloaded.record(for: "abc")?.title, "Book")
        XCTAssertEqual(reloaded.record(for: "abc")?.downloadedBytes, 1000)
    }

    func test_remove_deletes_file_and_record() throws {
        let record = DownloadRecord(
            id: "abc",
            title: "Book",
            author: "Author",
            duration: 100,
            fileName: "abc.m4b",
            remoteURL: "https://example.com/abc",
            totalBytes: 1000,
            downloadedBytes: 1000,
            status: .completed,
            lastError: nil,
            startedAt: .now,
            completedAt: .now
        )
        store.upsert(record)
        try Data("hi".utf8).write(to: store.localURL(for: record))
        store.remove(id: "abc")
        XCTAssertNil(store.record(for: "abc"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.localURL(for: record).path))
    }
}
