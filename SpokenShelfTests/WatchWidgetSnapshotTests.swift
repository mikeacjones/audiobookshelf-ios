import XCTest
@testable import ShelfCore

/// What the watch's widget is told to show.
final class WatchWidgetSnapshotTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func test_thePhonesBookIsShownWhereItIsNowNotWhereItWasLastHeardOf() {
        let playing = PhonePlayerState(bookID: "1", title: "Emma", author: "Jane Austen", isPlaying: true, position: 900, duration: 3600, rate: 1, asOf: t0)
        let snapshot = WatchWidgetSnapshot(phone: playing, at: t0.addingTimeInterval(900))
        XCTAssertEqual(snapshot.bookID, "1")
        XCTAssertEqual(snapshot.title, "Emma")
        XCTAssertEqual(snapshot.progress, 0.5, accuracy: 0.001, "a quarter in when heard of, and fifteen minutes on")
        XCTAssertEqual(snapshot.timeLeft, 1800, accuracy: 1)
        XCTAssertTrue(snapshot.isPlaying)
    }

    func test_withNoBookOnThePhoneOrNoWordFromItThereIsNothingToShow() {
        XCTAssertEqual(WatchWidgetSnapshot(phone: nil), .empty)
        XCTAssertEqual(WatchWidgetSnapshot(phone: PhonePlayerState(bookID: nil, title: "", isPlaying: false, position: 0, duration: 0, asOf: t0)), .empty)
        XCTAssertNil(WatchWidgetSnapshot.empty.bookID)
    }

    func test_theWatchsOwnBookAndABookThatHasRunPastItsEnd() {
        let snapshot = WatchWidgetSnapshot(bookID: "2", title: "Persuasion", author: "Jane Austen", position: 4000, duration: 3600, isPlaying: false)
        XCTAssertEqual(snapshot.progress, 1)
        XCTAssertEqual(snapshot.timeLeft, 0)
        let unknown = WatchWidgetSnapshot(bookID: "2", title: "Persuasion", author: "", position: 10, duration: 0, isPlaying: true)
        XCTAssertEqual(unknown.progress, 0, "a length not known yet is not a division by zero")
    }

    /// A widget may be redrawn only so often, and a playing book moves
    /// every second.
    func test_onlyAChangeTheListenerWouldSeeAsksForARedraw() {
        let base = WatchWidgetSnapshot(bookID: "1", title: "Emma", author: "", progress: 0.500, timeLeft: 1800, isPlaying: true)
        var next = base
        next.progress = 0.504
        next.timeLeft = 1786
        XCTAssertFalse(next.looksDifferent(from: base), "a few seconds on")
        next.progress = 0.511
        XCTAssertTrue(next.looksDifferent(from: base), "a percent on")
        var paused = base
        paused.isPlaying = false
        XCTAssertTrue(paused.looksDifferent(from: base))
        var other = base
        other.bookID = "2"
        XCTAssertTrue(other.looksDifferent(from: base))
    }

    func test_whatTheAppWritesTheWidgetReads() throws {
        let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: container) }
        XCTAssertEqual(WatchWidgetSnapshot.load(from: container), .empty, "nothing written yet")
        let snapshot = WatchWidgetSnapshot(bookID: "1", title: "Emma", author: "Jane Austen", progress: 0.25, timeLeft: 2700, isPlaying: true)
        snapshot.save(to: container)
        XCTAssertEqual(WatchWidgetSnapshot.load(from: container), snapshot)
        XCTAssertEqual(WatchWidgetSnapshot.load(from: nil), .empty, "no shared container: nothing, not a crash")
    }
}
