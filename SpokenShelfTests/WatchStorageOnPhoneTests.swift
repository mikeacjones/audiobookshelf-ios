import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// The phone's side of managing the watch's books: what it asks for, and
/// how the watch's reports settle it.
@MainActor
final class WatchStorageOnPhoneTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""
    private var storage: WatchStorageOnPhone!
    private var published: [WatchRequests] = []
    private var asked: [String] = []

    override func setUp() async throws {
        suite = "watch-on-phone-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        published = []
        storage = make()
    }

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    private func make() -> WatchStorageOnPhone {
        let storage = WatchStorageOnPhone(defaults: defaults)
        storage.publish = { [unowned self] in self.published.append($0) }
        return storage
    }

    private func item(_ id: String) -> ShelfCore.LibraryItem {
        let object: [String: Any] = [
            "id": id, "libraryId": "lib", "mediaType": "book", "addedAt": 0,
            "media": ["id": "m-\(id)", "metadata": ["title": "Book \(id)", "authorName": "An Author"]],
        ]
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(ShelfCore.LibraryItem.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func report(_ books: [(String, Bool)], refused: [String: String] = [:], dropped: [String] = []) -> WatchStorageReport {
        WatchStorageReport(books: books.map { .init(id: $0.0, title: "Book \($0.0)", bytes: 100, isComplete: $0.1) },
                           policy: WatchStoragePolicy(), refused: refused, dropped: dropped)
    }

    func test_aBookSentGoesFromWaitingToDownloadingToOnTheWatch() {
        XCTAssertEqual(storage.state(of: "a"), .notOnWatch)
        storage.send(item("a"))
        XCTAssertEqual(storage.state(of: "a"), .waiting, "asked for; the watch has not said anything yet")
        XCTAssertEqual(published.last?.wanted.map(\.id), ["a"])
        XCTAssertEqual(storage.waiting.map(\.id), ["a"])
        storage.heard(report([("a", false)]))
        XCTAssertEqual(storage.state(of: "a"), .downloading)
        storage.heard(report([("a", true)]))
        XCTAssertEqual(storage.state(of: "a"), .onWatch)
        XCTAssertTrue(storage.waiting.isEmpty)
    }

    func test_whatWasAskedForIsKeptAcrossLaunches() {
        storage.send(item("a"))
        storage.setPolicy(WatchStoragePolicy(limitBytes: nil, removesFinished: false))
        let relaunched = make()
        XCTAssertEqual(relaunched.requests.wanted.map(\.id), ["a"])
        XCTAssertEqual(relaunched.policy, WatchStoragePolicy(limitBytes: nil, removesFinished: false))
    }

    func test_removingABookAsksUntilTheWatchNoLongerHasIt() {
        storage.send(item("a"))
        storage.heard(report([("a", true)]))
        storage.remove("a")
        XCTAssertEqual(storage.requests.unwanted, ["a"])
        XCTAssertTrue(storage.requests.wanted.isEmpty)
        XCTAssertEqual(storage.state(of: "a"), .notOnWatch, "shown as gone at once")
        storage.heard(report([("a", true)]))          // the watch has not acted yet
        XCTAssertEqual(storage.requests.unwanted, ["a"], "still asked")
        storage.heard(report([]))
        XCTAssertTrue(storage.requests.unwanted.isEmpty, "done: nothing left to ask")
    }

    func test_withdrawingABookTheWatchNeverFetchedLeavesNothingBehind() {
        storage.heard(report([]))
        storage.send(item("a"))
        storage.remove("a")
        XCTAssertTrue(storage.requests.isEmpty || (storage.requests.wanted.isEmpty && storage.requests.unwanted.isEmpty))
    }

    func test_aBookTheWatchTurnedDownSaysWhyAndCanBeSentAgain() {
        storage.send(item("big"))
        storage.heard(report([], refused: ["big": "Over this watch's limit of 2 GB."]))
        XCTAssertEqual(storage.state(of: "big"), .refused("Over this watch's limit of 2 GB."))
        XCTAssertEqual(storage.waiting.map(\.id), ["big"], "still listed, with its reason")
    }

    func test_aBookRemovedOnTheWatchItselfIsNoLongerAskedFor() {
        storage.send(item("a"))
        storage.heard(report([("a", true)]))
        storage.heard(report([], dropped: ["a"]))
        XCTAssertTrue(storage.requests.wanted.isEmpty, "the listener took it off on the watch: the phone stops asking")
        XCTAssertEqual(storage.state(of: "a"), .notOnWatch)
    }

    func test_thePolicyShownIsThePhonesChoiceElseTheWatchs() {
        XCTAssertEqual(storage.policy, WatchStoragePolicy())
        storage.heard(WatchStorageReport(books: [], policy: WatchStoragePolicy(limitBytes: nil, removesFinished: false)))
        XCTAssertNil(storage.policy.limitBytes, "what the watch reports, until the phone sets one")
        storage.setPolicy(WatchStoragePolicy(limitBytes: WatchStoragePolicy.gigabyte, removesFinished: true))
        XCTAssertEqual(storage.policy.limitBytes, WatchStoragePolicy.gigabyte)
        XCTAssertEqual(published.last?.policy?.limitBytes, WatchStoragePolicy.gigabyte)
    }
}
