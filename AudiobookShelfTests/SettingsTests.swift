import XCTest
@testable import AudiobookShelf

@MainActor
final class SettingsStoreTests: XCTestCase {
    private var suiteDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        let name = "abs.tests.\(UUID().uuidString)"
        suiteDefaults = UserDefaults(suiteName: name)!
    }

    func test_defaults_when_unset() {
        let store = SettingsStore(defaults: suiteDefaults)
        XCTAssertFalse(store.disableScrubbing)
        XCTAssertFalse(store.disableSkipButtons)
        XCTAssertEqual(store.defaultSpeed, 1.0, accuracy: 0.001)
        XCTAssertEqual(store.skipInterval, 30)
        XCTAssertFalse(store.autoDownload)
        XCTAssertFalse(store.downloadCellular)
    }

    func test_persists_changes() {
        let store = SettingsStore(defaults: suiteDefaults)
        store.disableScrubbing = true
        store.defaultSpeed = 1.5
        store.skipInterval = 15

        let restored = SettingsStore(defaults: suiteDefaults)
        XCTAssertTrue(restored.disableScrubbing)
        XCTAssertEqual(restored.defaultSpeed, 1.5, accuracy: 0.001)
        XCTAssertEqual(restored.skipInterval, 15)
    }

    func test_onChange_fires() {
        let store = SettingsStore(defaults: suiteDefaults)
        var called = 0
        store.onChange = { called += 1 }
        store.disableScrubbing = true
        store.skipInterval = 15
        XCTAssertEqual(called, 2)
    }
}

final class ThemeTests: XCTestCase {
    func test_all_themes_enumerated() {
        let kinds = Theme.Kind.allCases
        XCTAssertEqual(kinds.count, 3)
        XCTAssertTrue(kinds.contains(.obsidian))
        XCTAssertTrue(kinds.contains(.noir))
        XCTAssertTrue(kinds.contains(.carbon))
    }

    func test_themes_have_distinct_accents() {
        let accents = Theme.Kind.allCases.map { Theme.of($0).accent }
        XCTAssertEqual(Set(accents.map { "\($0)" }).count, 3)
    }
}
