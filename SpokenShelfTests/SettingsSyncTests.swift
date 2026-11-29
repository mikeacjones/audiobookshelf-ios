import XCTest
@testable import SpokenShelf
@testable import ShelfCore

/// Two devices on one iCloud account: two defaults suites, two cloud
/// stores made from one in-memory account.
@MainActor
final class SettingsSyncTests: XCTestCase {
    private var account: InMemoryCloudStore.Account!
    private var suites: [String] = []
    private var clock = Date(timeIntervalSince1970: 3_000_000)

    override func setUp() async throws {
        account = InMemoryCloudStore.Account()
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
    }

    private func device(keys: [String] = SettingsStore.syncedKeys + [SpeedStore.speedKey, SpeedStore.boostKey],
                        prefixes: [String] = ["library.options."]) -> (UserDefaults, SettingsSync) {
        let suite = "settings-sync-test-\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let sync = SettingsSync(defaults: defaults, cloud: account.device(), keys: keys, prefixes: prefixes, perEntry: [SpeedStore.speedKey], perEntryLists: [SpeedStore.boostKey], now: { [unowned self] in
            self.clock = self.clock.addingTimeInterval(1)
            return self.clock
        })
        return (defaults, sync)
    }

    /// UserDefaults posts its change notification on the main queue.
    private func settle() async {
        for _ in 0..<3 { await Task.yield(); try? await Task.sleep(for: .milliseconds(15)) }
    }

    func test_aChangeOnOneDeviceReachesTheOther() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        var pulledOnPad: [String] = []
        padSync.onPulled = { pulledOnPad += $0 }
        phoneSync.start()
        padSync.start()

        phone.set(45, forKey: SettingsStore.Key.skipForward)
        await settle()
        XCTAssertEqual(pad.integer(forKey: SettingsStore.Key.skipForward), 45)
        XCTAssertEqual(pulledOnPad, [SettingsStore.Key.skipForward], "the app is told which settings to re-read")

        pad.set("gruvbox-dark", forKey: SettingsStore.Key.darkTheme)
        await settle()
        XCTAssertEqual(phone.string(forKey: SettingsStore.Key.darkTheme), "gruvbox-dark", "and the other way")
    }

    func test_aNewDevicePicksUpWhatIsInTheCloud() async {
        let (phone, phoneSync) = device()
        phone.set(10, forKey: SettingsStore.Key.skipBack)
        phone.set(["book": 1.5], forKey: SpeedStore.speedKey)
        phoneSync.start()

        let (pad, padSync) = device()
        pad.set(60, forKey: SettingsStore.Key.skipBack)   // its own untouched default, as far as the cloud knows
        padSync.start()
        XCTAssertEqual(pad.integer(forKey: SettingsStore.Key.skipBack), 10, "what is already in the cloud wins on a device that has never synced")
        XCTAssertEqual(pad.dictionary(forKey: SpeedStore.speedKey) as? [String: Double], ["book": 1.5], "each book's speed comes too")
        await settle()
        XCTAssertEqual(phone.integer(forKey: SettingsStore.Key.skipBack), 10, "and the first device is not changed by the newcomer")
    }

    func test_theFirstDeviceUploadsItsSettings() {
        let (phone, phoneSync) = device()
        phone.set(false, forKey: SettingsStore.Key.smartRewind)
        phoneSync.start()
        let (pad, padSync) = device()
        padSync.start()
        XCTAssertEqual(pad.object(forKey: SettingsStore.Key.smartRewind) as? Bool, false)
    }

    func test_settingsThatBelongToADeviceNeverLeaveIt() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phoneSync.start()
        padSync.start()
        phone.set(true, forKey: SettingsStore.Key.downloadCellular)
        phone.set("secret", forKey: "server.password")
        phone.set("abc", forKey: "player.lastItemID")
        phone.set(Data([1]), forKey: "library.options.lib-1")
        await settle()
        XCTAssertNil(pad.object(forKey: SettingsStore.Key.downloadCellular), "download over cellular is this device's business")
        XCTAssertNil(pad.object(forKey: "server.password"))
        XCTAssertNil(pad.object(forKey: "player.lastItemID"))
        XCTAssertEqual(pad.data(forKey: "library.options.lib-1"), Data([1]), "a library's sort and filter do travel")
        XCTAssertFalse(SettingsStore.syncedKeys.contains(SettingsStore.Key.downloadCellular))
    }

    func test_theLaterOfTwoOfflineChangesWins() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phoneSync.start()
        padSync.start()
        account.isReachable = false
        phone.set(5, forKey: SettingsStore.Key.skipBack)
        await settle()
        pad.set(90, forKey: SettingsStore.Key.skipBack)     // changed later
        await settle()
        account.deliver()
        await settle()
        XCTAssertEqual(phone.integer(forKey: SettingsStore.Key.skipBack), 90)
        XCTAssertEqual(pad.integer(forKey: SettingsStore.Key.skipBack), 90)
    }

    func test_turnedOffNothingMovesEitherWayAndBothCopiesStay() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phoneSync.start()
        padSync.start()
        phone.set(20, forKey: SettingsStore.Key.sleepMinutes)
        await settle()
        padSync.isEnabled = false
        phone.set(40, forKey: SettingsStore.Key.sleepMinutes)
        pad.set(60, forKey: SettingsStore.Key.sleepMinutes)
        await settle()
        XCTAssertEqual(pad.integer(forKey: SettingsStore.Key.sleepMinutes), 60)
        XCTAssertEqual(phone.integer(forKey: SettingsStore.Key.sleepMinutes), 40)
        XCTAssertNil(pad.object(forKey: SettingsSync.enabledKey).flatMap { _ in phone.object(forKey: SettingsSync.enabledKey) }, "the switch itself stays on its device")
    }

    func test_aChangeMadeWhileSyncWasOffWinsWhenItComesBackOn() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phoneSync.start()
        padSync.start()
        phone.set(20, forKey: SettingsStore.Key.sleepMinutes)
        await settle()
        padSync.isEnabled = false
        phone.set(40, forKey: SettingsStore.Key.sleepMinutes)
        await settle()
        pad.set(60, forKey: SettingsStore.Key.sleepMinutes)     // later, and deliberate
        pad.set(45, forKey: SettingsStore.Key.skipForward)
        await settle()
        phone.set(10, forKey: SettingsStore.Key.skipBack)       // not touched on the pad
        await settle()
        padSync.isEnabled = true
        await settle()
        XCTAssertEqual(pad.integer(forKey: SettingsStore.Key.sleepMinutes), 60, "what was changed here while off is kept")
        XCTAssertEqual(phone.integer(forKey: SettingsStore.Key.sleepMinutes), 60, "and sent")
        XCTAssertEqual(phone.integer(forKey: SettingsStore.Key.skipForward), 45)
        XCTAssertEqual(pad.integer(forKey: SettingsStore.Key.skipBack), 10, "what was not touched here takes the cloud's value")
    }

    func test_twoDevicesEachSettingADifferentBooksSpeedBothKeepBoth() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phone.set(["shared": 1.0], forKey: SpeedStore.speedKey)
        phoneSync.start()
        padSync.start()
        account.isReachable = false
        phone.set(["shared": 1.0, "book1": 1.5], forKey: SpeedStore.speedKey)
        await settle()
        pad.set(["shared": 1.25, "book2": 2.0], forKey: SpeedStore.speedKey)      // later
        await settle()
        account.deliver()
        await settle()
        let onPhone = phone.dictionary(forKey: SpeedStore.speedKey) as? [String: Double] ?? [:]
        let onPad = pad.dictionary(forKey: SpeedStore.speedKey) as? [String: Double] ?? [:]
        XCTAssertEqual(onPhone["book1"], 1.5, "neither device's book is lost")
        XCTAssertEqual(onPhone["book2"], 2.0)
        XCTAssertEqual(onPhone, onPad, "and the two devices end up the same")
        XCTAssertEqual(onPhone["shared"], 1.25, "only the pad changed that book, so its speed is the pad's")
    }

    /// Voice boost is a list of books under one key. Each device turning
    /// it on for a different book while apart used to leave only one.
    func test_twoDevicesEachBoostingADifferentBookBothKeepBoth() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phone.set(["shared", "old"], forKey: SpeedStore.boostKey)
        phoneSync.start()
        padSync.start()
        await settle()
        XCTAssertEqual(Set(pad.stringArray(forKey: SpeedStore.boostKey) ?? []), ["shared", "old"])

        account.isReachable = false
        phone.set(["old", "shared", "book1"], forKey: SpeedStore.boostKey)     // added one, in another order
        await settle()
        pad.set(["shared", "book2"], forKey: SpeedStore.boostKey)              // added one and turned "old" off
        await settle()
        account.deliver()
        await settle()
        let onPhone = Set(phone.stringArray(forKey: SpeedStore.boostKey) ?? [])
        let onPad = Set(pad.stringArray(forKey: SpeedStore.boostKey) ?? [])
        XCTAssertEqual(onPhone, ["shared", "book1", "book2"], "both additions, and the one turned off stays off")
        XCTAssertEqual(onPad, onPhone)
    }

    func test_aSpeedRemovedOnOneDeviceStaysRemovedWhenTheOtherAddsAnother() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phone.set(["a": 1.5, "b": 2.0], forKey: SpeedStore.speedKey)
        phoneSync.start()
        padSync.start()
        await settle()
        account.isReachable = false
        phone.set(["b": 2.0], forKey: SpeedStore.speedKey)                      // "a" back to the default
        await settle()
        pad.set(["a": 1.5, "b": 2.0, "c": 1.25], forKey: SpeedStore.speedKey)
        await settle()
        account.deliver()
        await settle()
        let onPhone = phone.dictionary(forKey: SpeedStore.speedKey) as? [String: Double] ?? [:]
        XCTAssertEqual(onPhone, ["b": 2.0, "c": 1.25])
        XCTAssertEqual(pad.dictionary(forKey: SpeedStore.speedKey) as? [String: Double], onPhone)
    }

    func test_downloadSettingsNeverLeaveTheDevice() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phoneSync.start()
        padSync.start()
        for key in [SettingsStore.Key.autoDownload, SettingsStore.Key.nextInSeriesDownload, SettingsStore.Key.removeFinished, SettingsStore.Key.downloadCellular] {
            XCTAssertFalse(SettingsStore.syncedKeys.contains(key), "\(key) is about this device's storage and data")
            phone.set("changed", forKey: key)
        }
        await settle()
        XCTAssertNil(pad.object(forKey: SettingsStore.Key.autoDownload))
        XCTAssertNil(pad.object(forKey: SettingsStore.Key.removeFinished))
    }

    func test_aCloudCopyFromANewerBuildIsLeftAlone() async {
        let (phone, phoneSync) = device()
        phone.set(10, forKey: SettingsStore.Key.skipBack)
        phoneSync.start()
        let newer = account.device()
        newer.set(SettingsSync.layoutVersion + 1, forKey: SettingsSync.versionKey)
        newer.set("something this build does not understand", forKey: SettingsStore.Key.skipBack)
        newer.set(clock.timeIntervalSince1970 + 1000, forKey: "at." + SettingsStore.Key.skipBack)
        newer.synchronize()
        await settle()
        XCTAssertEqual(phone.integer(forKey: SettingsStore.Key.skipBack), 10)
    }

    func test_aValueTooLargeForTheStoreIsNotSent() async {
        let (phone, phoneSync) = device()
        let (pad, padSync) = device()
        phoneSync.start()
        padSync.start()
        let huge = Dictionary(uniqueKeysWithValues: (0..<20_000).map { ("book-\($0)-with-a-long-identifier", 1.25) })
        phone.set(huge, forKey: SpeedStore.speedKey)
        await settle()
        XCTAssertNil(pad.object(forKey: SpeedStore.speedKey))
    }

    /// Settings arriving from another device are applied to the running
    /// app: the store re-reads every property, and says so once.
    func test_settingsStoreReloadsEveryPropertyAndAppliesOnce() throws {
        let suite = "settings-sync-test-\(UUID().uuidString)"
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let store = SettingsStore(defaults: defaults)
        var applied = 0
        store.onChange = { applied += 1 }

        defaults.set(45, forKey: SettingsStore.Key.skipForward)
        defaults.set(false, forKey: SettingsStore.Key.smartRewind)
        defaults.set(1.75, forKey: SettingsStore.Key.defaultSpeed)
        defaults.set(ScrubberScope.book.rawValue, forKey: SettingsStore.Key.scrubberScope)
        defaults.set(300, forKey: SettingsStore.Key.sleepRewind)
        defaults.set(true, forKey: SettingsStore.Key.sleepChime)
        store.reload()
        XCTAssertEqual(applied, 1)
        XCTAssertEqual(store.skipForwardInterval, 45)
        XCTAssertFalse(store.smartRewind)
        XCTAssertEqual(store.defaultSpeed, 1.75)
        XCTAssertEqual(store.scrubberScope, .book)
        XCTAssertEqual(store.sleepRewind, 300)
        XCTAssertTrue(store.sleepChime)

        // Nothing was written back, and a store read afresh agrees on
        // every property: reload has not forgotten one.
        let fresh = SettingsStore(defaults: defaults)
        let mine = Mirror(reflecting: store).children.compactMap { child in child.label.map { ($0, "\(child.value)") } }
        let theirs = Dictionary(uniqueKeysWithValues: Mirror(reflecting: fresh).children.compactMap { child in child.label.map { ($0, "\(child.value)") } })
        for (label, value) in mine where !label.contains("onChange") && !label.contains("defaults") && !label.contains("Registrar") && !label.contains("isReloading") {
            XCTAssertEqual(value, theirs[label], "reload missed \(label)")
        }
    }
}
