import XCTest
@testable import SpokenShelf
@testable import ShelfCore

@MainActor
final class DownloadStorageTests: XCTestCase {
    private var tempDir: URL!
    private var store: DownloadStore!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = DownloadStore(directory: tempDir.appendingPathComponent("Downloads"))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// Adds a completed book whose files are `sizes` bytes long.
    @discardableResult
    private func seedBook(_ id: String, sizes: [Int], downloadedAt: Date = Date(timeIntervalSince1970: 0), status: DownloadRecord.Status = .completed, writeFiles: Bool = true) throws -> DownloadRecord {
        let parts = sizes.enumerated().map { n, size in
            DownloadPart(
                index: n + 1,
                fileName: "\(id) - \(n + 1).mp3",
                startOffset: Double(n) * 10,
                duration: 10,
                totalBytes: Int64(size),
                downloadedBytes: status == .completed ? Int64(size) : 0,
                state: status == .completed ? .complete : .queued,
                remoteURL: "https://example.com/\(id)/\(n + 1)",
                expectedBytes: Int64(size)
            )
        }
        var record = DownloadRecord(
            id: id,
            title: "Title \(id)",
            author: "Author",
            duration: Double(sizes.count) * 10,
            fileName: parts[0].fileName,
            remoteURL: parts[0].remoteURL ?? "",
            totalBytes: nil,
            downloadedBytes: 0,
            status: status,
            lastError: nil,
            // Downloaded long before any finish these tests use.
            startedAt: downloadedAt,
            completedAt: status == .completed ? .now : nil,
            parts: parts
        )
        record.recomputeBytes()
        store.upsert(record)
        if writeFiles {
            for (part, size) in zip(parts, sizes) {
                try Data(repeating: 0x5A, count: size).write(to: store.localURL(for: part))
            }
        }
        return record
    }

    private func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: store.directory.appendingPathComponent(name).path)
    }

    // MARK: Remove finished

    func test_finishedBookIsRemovedAfterTheDelayWithItsRecord() throws {
        let finished = Date(timeIntervalSince1970: 1_000_000)
        try seedBook("done", sizes: [1000, 2000])
        try seedBook("other", sizes: [500])
        let cleanup = DownloadCleanup(store: store)
        XCTAssertEqual(cleanup.policy, .afterOneDay, "one day is the default")

        let early = cleanup.sweep(finishedAt: ["done": finished], loadedItemID: nil, now: finished.addingTimeInterval(23 * 3600))
        XCTAssertEqual(early, [])
        XCTAssertNotNil(store.record(for: "done"))

        let removed = cleanup.sweep(finishedAt: ["done": finished], loadedItemID: nil, now: finished.addingTimeInterval(24 * 3600 + 1))
        XCTAssertEqual(removed, ["done"])
        XCTAssertNil(store.record(for: "done"), "the record goes with the files")
        XCTAssertFalse(exists("done - 1.mp3"))
        XCTAssertFalse(exists("done - 2.mp3"))
        XCTAssertTrue(store.isComplete("other"), "unfinished books stay")
    }

    /// A whole series downloaded to hear again: its books were finished
    /// long ago, and must not be cleared away at the next sweep.
    func test_aBookAlreadyFinishedWhenItWasDownloadedIsKept() throws {
        let finished = Date(timeIntervalSince1970: 1_000_000)
        let downloaded = finished.addingTimeInterval(90 * 24 * 3600)
        try seedBook("again", sizes: [1000], downloadedAt: downloaded)
        for policy in [RemoveFinished.immediately, .afterOneDay, .afterSevenDays] {
            let cleanup = DownloadCleanup(store: store, policy: policy)
            XCTAssertEqual(cleanup.sweep(finishedAt: ["again": finished], loadedItemID: nil, now: downloaded.addingTimeInterval(30 * 24 * 3600)), [], "\(policy)")
        }
        XCTAssertTrue(store.isComplete("again"))

        // Finished again after it was downloaded: now the delay runs.
        let again = downloaded.addingTimeInterval(3600)
        let cleanup = DownloadCleanup(store: store)
        XCTAssertEqual(cleanup.sweep(finishedAt: ["again": again], loadedItemID: nil, now: again.addingTimeInterval(23 * 3600)), [])
        XCTAssertEqual(cleanup.sweep(finishedAt: ["again": again], loadedItemID: nil, now: again.addingTimeInterval(25 * 3600)), ["again"])
    }

    /// Freeing space when the disk is low is the listener's own asking:
    /// it takes every finished book, whenever it was downloaded.
    func test_freeingSpaceStillTakesBooksFinishedBeforeTheyWereDownloaded() throws {
        let finished = Date(timeIntervalSince1970: 1_000_000)
        try seedBook("again", sizes: [1000], downloadedAt: finished.addingTimeInterval(1000))
        let cleanup = DownloadCleanup(store: store)
        XCTAssertGreaterThan(cleanup.reclaimableBytes(finishedAt: ["again": finished], loadedItemID: nil), 0)
        XCTAssertEqual(cleanup.removeFinishedFirst(finishedAt: ["again": finished], loadedItemID: nil), ["again"])
    }

    /// One record that cannot be read used to cost every download its
    /// record, and then, at the sweep for unclaimed files, its audio.
    func test_oneUnreadableRecordDoesNotLoseTheOthersOrTheirFiles() throws {
        try seedBook("good", sizes: [1000])
        try seedBook("other", sizes: [2000])
        let file = store.directory.appendingPathComponent(DownloadStore.metadataFileName)
        var list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        list.append(["id": "broken", "title": 7])       // not a record
        try JSONSerialization.data(withJSONObject: list).write(to: file)
        try Data("audio".utf8).write(to: store.directory.appendingPathComponent("broken - 1.mp3"))

        let reopened = DownloadStore(directory: store.directory)
        XCTAssertEqual(Set(reopened.records.keys), ["good", "other"], "the readable records are kept")
        XCTAssertTrue(reopened.couldNotReadRecords)
        reopened.sweepOrphans()
        XCTAssertTrue(exists("good - 1.mp3"))
        XCTAssertTrue(exists("broken - 1.mp3"), "a file that may belong to the unreadable record is left alone")
    }

    func test_aFileThatIsNotAListOfRecordsLeavesTheAudioAlone() throws {
        try seedBook("good", sizes: [1000])
        try Data("not json".utf8).write(to: store.directory.appendingPathComponent(DownloadStore.metadataFileName))
        let reopened = DownloadStore(directory: store.directory)
        XCTAssertTrue(reopened.records.isEmpty)
        reopened.sweepOrphans()
        XCTAssertTrue(exists("good - 1.mp3"), "nothing is deleted on the evidence of a file that could not be read")
    }

    /// Storage's Delete on a long list saves the records once, not once a
    /// book: 200 books saved book by book held the app for 1.4 s. Timed
    /// against deleting the other 200 one at a time, from a smaller list,
    /// so a loaded machine slows both alike.
    func test_deletingManyBooksTogetherSavesOnceNotOnceABook() async throws {
        for n in 0..<400 { try seedBook("book\(n)", sizes: [1, 1, 1, 1], writeFiles: false) }
        let manager = DownloadManager(store: store, transport: FakeDownloadTransport(staging: tempDir.appendingPathComponent("staging")),
                                      retryDelay: { _ in 0 }, relaunchGrace: 0)
        for _ in 0..<20 { await Task.yield() }
        var start = Date()
        manager.remove(ids: Set((0..<200).map { "book\($0)" }))
        let together = Date().timeIntervalSince(start)
        start = Date()
        for n in 200..<400 { manager.remove(id: "book\(n)") }
        XCTAssertLessThan(together, Date().timeIntervalSince(start))
        XCTAssertTrue(store.records.isEmpty)
    }

    func test_aFailedOrPausedDownloadIsNotCountedAsHereOrComing() throws {
        try seedBook("done", sizes: [10])
        try seedBook("failed", sizes: [10], status: .failed)
        try seedBook("paused", sizes: [10], status: .paused)
        try seedBook("going", sizes: [10], status: .downloading)
        XCTAssertEqual(store.record(for: "done")?.isHereOrComing, true)
        XCTAssertEqual(store.record(for: "going")?.isHereOrComing, true)
        XCTAssertEqual(store.record(for: "failed")?.isHereOrComing, false, "so a series menu offers it again")
        XCTAssertEqual(store.record(for: "paused")?.isHereOrComing, false)
    }

    func test_loadedBookIsNeverRemoved() throws {
        let finished = Date(timeIntervalSince1970: 1_000_000)
        try seedBook("playing", sizes: [100])
        let cleanup = DownloadCleanup(store: store, policy: .immediately)
        XCTAssertEqual(cleanup.sweep(finishedAt: ["playing": finished], loadedItemID: "playing", now: finished.addingTimeInterval(1e7)), [])
        XCTAssertTrue(store.isComplete("playing"))
        XCTAssertEqual(cleanup.removeFinishedFirst(finishedAt: ["playing": finished], loadedItemID: "playing"), [])
        XCTAssertTrue(store.isComplete("playing"))
    }

    func test_policies() throws {
        let finished = Date(timeIntervalSince1970: 1_000_000)
        try seedBook("a", sizes: [100])
        XCTAssertEqual(DownloadCleanup(store: store, policy: .never).sweep(finishedAt: ["a": finished], loadedItemID: nil, now: finished.addingTimeInterval(1e8)), [])
        XCTAssertEqual(DownloadCleanup(store: store, policy: .afterSevenDays).sweep(finishedAt: ["a": finished], loadedItemID: nil, now: finished.addingTimeInterval(6 * 86400)), [])
        XCTAssertEqual(DownloadCleanup(store: store, policy: .afterSevenDays).sweep(finishedAt: ["a": finished], loadedItemID: nil, now: finished.addingTimeInterval(7 * 86400)), ["a"])
        try seedBook("b", sizes: [100])
        XCTAssertEqual(DownloadCleanup(store: store, policy: .immediately).sweep(finishedAt: ["b": finished], loadedItemID: nil, now: finished), ["b"])
    }

    func test_activeDownloadsAreLeftToTheManager() throws {
        try seedBook("busy", sizes: [100], status: .downloading, writeFiles: false)
        let result = DownloadCleanup(store: store, policy: .immediately).sweep(finishedAt: ["busy": .distantPast], loadedItemID: nil, now: .now)
        XCTAssertEqual(result, [])
        XCTAssertNotNil(store.record(for: "busy"))
    }

    func test_removeFinishedFirstFreesOldestFinishedUntilEnough() throws {
        try seedBook("old", sizes: [40_000])
        try seedBook("newer", sizes: [40_000])
        try seedBook("unfinished", sizes: [40_000])
        let cleanup = DownloadCleanup(store: store, policy: .never)
        let finishedAt = ["old": Date(timeIntervalSince1970: 100), "newer": Date(timeIntervalSince1970: 200)]
        XCTAssertGreaterThanOrEqual(cleanup.reclaimableBytes(finishedAt: finishedAt, loadedItemID: nil), 80_000)
        XCTAssertEqual(cleanup.removeFinishedFirst(finishedAt: finishedAt, loadedItemID: nil, bytesNeeded: 10_000), ["old"])
        XCTAssertNotNil(store.record(for: "newer"))
        XCTAssertEqual(cleanup.removeFinishedFirst(finishedAt: finishedAt, loadedItemID: nil), ["newer"])
        XCTAssertTrue(store.isComplete("unfinished"))
    }

    // MARK: Orphans

    func test_orphanSweepRemovesUnreferencedFilesAndDanglingRecords() throws {
        try seedBook("good", sizes: [100, 100])
        let broken = try seedBook("broken", sizes: [100, 100])
        try FileManager.default.removeItem(at: store.localURL(for: broken.resolvedParts[1]))
        try seedBook("partial", sizes: [100, 100], status: .paused, writeFiles: false)
        try Data("x".utf8).write(to: store.localURL(for: try XCTUnwrap(store.record(for: "partial")).resolvedParts[0]))
        store.saveResumeData(Data("r".utf8), recordID: "partial", partIndex: 2)
        store.saveResumeData(Data("r".utf8), recordID: "gone", partIndex: 1)
        let resumeKept = store.resumeDataURL(recordID: "partial", partIndex: 2)
        let resumeStale = store.resumeDataURL(recordID: "gone", partIndex: 1)
        try Data("orphan".utf8).write(to: store.directory.appendingPathComponent("Old Book - 1234.m4b"))
        try Data("orphan".utf8).write(to: store.directory.appendingPathComponent("leftover.mp3"))
        let folder = store.directory.appendingPathComponent("User Folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let result = store.sweepOrphans()

        XCTAssertEqual(result.removedRecords, ["broken"])
        XCTAssertEqual(result.removedFiles, ["Old Book - 1234.m4b", "leftover.mp3"])
        XCTAssertNil(store.record(for: "broken"))
        XCTAssertFalse(exists("broken - 1.mp3"), "a dangling record's remaining files go too")
        XCTAssertTrue(store.isComplete("good"))
        XCTAssertTrue(exists("partial - 1.mp3"), "a paused book's finished file is referenced")
        XCTAssertTrue(exists("downloads.json"))
        XCTAssertTrue(exists("User Folder"), "folders are left alone")
        XCTAssertTrue(FileManager.default.fileExists(atPath: resumeKept.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: resumeStale.path))

        let reloaded = DownloadStore(directory: store.directory)
        XCTAssertNil(reloaded.record(for: "broken"), "the removal is persisted")
        XCTAssertEqual(reloaded.sweepOrphans(), OrphanSweepResult(), "a second sweep finds nothing")
    }

    // MARK: Accounting

    func test_totalMatchesFolderSizeWithinOnePercent() throws {
        try seedBook("a", sizes: [1_048_576, 2_097_152])
        try seedBook("b", sizes: [524_288 + 123])
        store.saveResumeData(Data(repeating: 1, count: 10_000), recordID: "b", partIndex: 9)
        store.markPlayed(id: "a", at: Date(timeIntervalSince1970: 5_000))

        let summary = store.storageSummary()

        // The folder's size measured independently: every file's length.
        var folderBytes: Int64 = 0
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: store.directory, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey]))
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if values.isDirectory != true { folderBytes += Int64(values.fileSize ?? 0) }
        }
        XCTAssertEqual(Double(summary.totalBytes), Double(folderBytes), accuracy: Double(folderBytes) * 0.01)
        XCTAssertEqual(summary.books.map(\.id), ["a", "b"], "largest first")
        XCTAssertEqual(Double(summary.books[0].bytes), Double(3_145_728), accuracy: 3_145_728 * 0.01)
        XCTAssertEqual(summary.books[0].lastPlayedAt, Date(timeIntervalSince1970: 5_000))
        XCTAssertNil(summary.books[1].lastPlayedAt)
        XCTAssertEqual(DownloadStore(directory: store.directory).record(for: "a")?.lastPlayedAt, Date(timeIntervalSince1970: 5_000), "last played is persisted")
        XCTAssertNotNil(summary.freeBytes)
    }

    func test_removeAllFreesTheSpaceAndTouchesNothingElse() throws {
        try seedBook("a", sizes: [200_000])
        try seedBook("b", sizes: [300_000, 100])
        store.saveResumeData(Data("r".utf8), recordID: "b", partIndex: 3)
        let outside = tempDir.appendingPathComponent("playback-progress.json")
        try Data("progress".utf8).write(to: outside)
        let before = store.totalBytesOnDisk

        store.removeAll()

        XCTAssertTrue(store.records.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.directory.path), ["downloads.json"])
        XCTAssertLessThan(store.totalBytesOnDisk, before / 100)
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "progress", "data outside the downloads folder is kept")
        XCTAssertTrue(DownloadStore(directory: store.directory).records.isEmpty)
    }

    func test_managerRemoveAllStopsTransfers() async throws {
        let transport = FakeDownloadTransport(staging: tempDir.appendingPathComponent("staging"))
        let manager = DownloadManager(store: store, transport: transport, retryDelay: { _ in 0 }, relaunchGrace: 0)
        for _ in 0..<20 { await Task.yield() }
        let item = try JSONDecoder().decode(
            ShelfCore.LibraryItem.self,
            from: JSONSerialization.data(withJSONObject: ["id": "x", "libraryId": "l", "mediaType": "book", "addedAt": 0, "media": ["id": "m", "metadata": ["title": "T"]]] as [String: Any])
        )
        manager.start(item: item, parts: [.init(index: 1, url: URL(string: "https://e.com/1")!, fileName: "x.mp3", startOffset: 0, duration: 1)], token: nil, allowsCellular: true)
        XCTAssertEqual(transport.active.count, 1)
        manager.removeAll()
        XCTAssertEqual(transport.active.count, 0)
        XCTAssertNil(store.record(for: "x"))
    }
}
