import XCTest
@testable import SpokenShelf

@MainActor
final class SettingsTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "settings-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func test_everySettingHasTheDesignDefault() {
        let s = SettingsStore(defaults: defaults)
        XCTAssertEqual(s.skipBackInterval, 15)
        XCTAssertEqual(s.skipForwardInterval, 30)
        XCTAssertTrue(s.smartRewind)
        XCTAssertTrue(s.rememberSpeedPerBook)
        XCTAssertEqual(s.defaultSpeed, 1.0)
        XCTAssertEqual(s.scrubberScope, .chapter)
        XCTAssertTrue(s.continueToNextInSeries)
        XCTAssertFalse(s.lockScreenScrubbing)
        XCTAssertEqual(s.lockScreenButtons, .skip)
        XCTAssertEqual(s.headphonePresses, .skip)
        XCTAssertFalse(s.limitLockScreenControls)
        XCTAssertTrue(s.autoDownload)
        XCTAssertFalse(s.autoDownloadNextInSeries)
        XCTAssertFalse(s.downloadOverCellular)
        XCTAssertEqual(s.removeFinished, .afterOneDay)
        XCTAssertEqual(s.sleepTimerMinutes, 30)
        XCTAssertTrue(s.sleepTimerFade)
        XCTAssertTrue(s.shakeToExtend)
        XCTAssertFalse(s.autoSleepTimer)
        XCTAssertEqual(s.autoSleepStart, 22 * 60)
        XCTAssertEqual(s.autoSleepEnd, 6 * 60)
    }

    func test_changesPersistAndNotify() {
        let s = SettingsStore(defaults: defaults)
        var notified = 0
        s.onChange = { notified += 1 }
        s.skipBackInterval = 10
        s.lockScreenButtons = .chapters
        s.removeFinished = .never
        XCTAssertEqual(notified, 3)
        let reloaded = SettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.skipBackInterval, 10)
        XCTAssertEqual(reloaded.lockScreenButtons, .chapters)
        XCTAssertEqual(reloaded.removeFinished, .never)
    }

    func test_migrationFromTheOldKeys() {
        defaults.set(60, forKey: "abs.settings.skipInterval")
        defaults.set(true, forKey: "abs.settings.disableScrubbing")
        defaults.set(true, forKey: "abs.settings.disableSkipButtons")
        defaults.set(false, forKey: "abs.settings.autoDownload")
        defaults.set(1.5, forKey: "abs.settings.defaultSpeed")
        defaults.set(true, forKey: "abs.settings.downloadCellular")
        defaults.set("midnight", forKey: "abs.themeKind")

        let s = SettingsStore(defaults: defaults)
        XCTAssertEqual(s.skipForwardInterval, 60, "the old interval becomes the forward interval")
        XCTAssertEqual(s.skipBackInterval, 15, "back defaults to 15")
        XCTAssertFalse(s.lockScreenScrubbing)
        XCTAssertEqual(s.lockScreenButtons, .none)
        XCTAssertFalse(s.autoDownload, "an explicit choice is kept")
        XCTAssertEqual(s.defaultSpeed, 1.5)
        XCTAssertTrue(s.downloadOverCellular)
        XCTAssertNil(defaults.object(forKey: "abs.themeKind"), "the theme key is dropped")
        XCTAssertNil(defaults.object(forKey: "abs.settings.skipInterval"))
    }

    func test_migrationTurnsAutoDownloadOnWhenNeverSet() {
        defaults.set(30, forKey: "abs.settings.skipInterval")
        let s = SettingsStore(defaults: defaults)
        XCTAssertTrue(s.autoDownload)
    }

    func test_userWhoAllowedScrubbingKeepsIt() {
        defaults.set(false, forKey: "abs.settings.disableScrubbing")
        XCTAssertTrue(SettingsStore(defaults: defaults).lockScreenScrubbing)
    }

    func test_migrationRunsOnceAndLaterChangesStick() {
        defaults.set(60, forKey: "abs.settings.skipInterval")
        let first = SettingsStore(defaults: defaults)
        first.skipForwardInterval = 45
        defaults.set(90, forKey: "abs.settings.skipInterval")
        XCTAssertEqual(SettingsStore(defaults: defaults).skipForwardInterval, 45)
    }

    func test_speedIsClampedToTheRangeAndStep() {
        XCTAssertEqual(SettingsStore.clampSpeed(5), 3.0)
        XCTAssertEqual(SettingsStore.clampSpeed(0.1), 0.5)
        XCTAssertEqual(SettingsStore.clampSpeed(1.27), 1.25, accuracy: 0.0001)
        XCTAssertEqual(SettingsStore.clampSpeed(.nan), 1)
    }
}

@MainActor
final class DiagnosticsExportTests: XCTestCase {
    func test_exportContainsNoSecrets() throws {
        let model = AppModel(isDemo: true)
        let secrets = ["sekrit-token-value-123", "hunter2-password", "Bearer abc.def.ghi", "header-secret-XYZ",
                       "private.example.org", "mjones-the-user", "192.168.77.12"]
        try Keychain(service: "tv.cruzjones.spokenshelf.demo").set(secrets[0], for: Keychain.Key.accessToken)
        try model.auth.serverStore.save(url: "https://private.example.org", username: secrets[5], password: secrets[1])
        model.auth.serverStore.setCustomHeaders(["X-Proxy-Key": secrets[3]])
        model.auth.serverStore.setLocalURL("http://192.168.77.12:13378")
        DiagnosticsLog.shared.record("Sync failed for https://private.example.org/api/me with Bearer abc.def.ghi as mjones-the-user")
        DiagnosticsLog.shared.record("token sekrit-token-value-123 and header-secret-XYZ hunter2-password")

        let text = DiagnosticsExport.text(model: model)
        for secret in secrets {
            XCTAssertFalse(text.contains(secret), "diagnostics leaked \(secret)")
        }
        XCTAssertTrue(text.contains("skipForward="), "settings are included")
        model.auth.serverStore.setCustomHeaders([:])
        model.auth.serverStore.setLocalURL("")
    }

    func test_redactRemovesURLsEmailsAndTokens() {
        let text = DiagnosticsLog.redact("see https://a.b/c?token=x, mail me@x.io, Bearer q.w.e, jwt eyJa.eyJb.sig")
        XCTAssertFalse(text.contains("a.b/c"))
        XCTAssertFalse(text.contains("me@x.io"))
        XCTAssertFalse(text.contains("q.w.e"))
        XCTAssertFalse(text.contains("eyJa"))
    }
}
